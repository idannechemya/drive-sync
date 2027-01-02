import 'dart:convert';
import 'dart:io';

import 'package:drive_sync/models/sync_baseline.dart';
import 'package:drive_sync/models/sync_plan.dart';
import 'package:drive_sync/services/local/local_fs_service.dart';
import 'package:drive_sync/services/sync/baseline_store.dart';
import 'package:drive_sync/services/sync/sync_executor.dart';
import 'package:drive_sync/services/sync/three_way_diff_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'sync_executor_test.dart';

void main() {
  const localFs = LocalFsService();
  const diffEngine = ThreeWayDiffEngine();

  late Directory localDir;
  late Directory baselineDir;
  late BaselineStore baselineStore;
  late InMemoryDriveService drive;
  late SyncExecutor executor;

  setUp(() async {
    localDir = await Directory.systemTemp.createTemp('drivesync_3way_local_');
    baselineDir = await Directory.systemTemp.createTemp('drivesync_3way_base_');
    baselineStore = BaselineStore(baseDirectoryOverride: baselineDir);
    drive = InMemoryDriveService();
    executor = SyncExecutor(localFs: localFs, driveService: drive);
  });

  tearDown(() async {
    if (await localDir.exists()) await localDir.delete(recursive: true);
    if (await baselineDir.exists()) await baselineDir.delete(recursive: true);
  });

  Future<void> writeLocal(String relPath, String content) async {
    final full = p.joinAll(<String>[localDir.path, ...relPath.split('/')]);
    final file = File(full);
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  Future<String> readLocal(String relPath) async {
    final full = p.joinAll(<String>[localDir.path, ...relPath.split('/')]);
    return File(full).readAsString();
  }

  Future<SyncBaseline> runThreeWaySync({
    ConflictStrategy strategy = ConflictStrategy.keepBoth,
    DateTime? now,
  }) async {
    final baseline = await baselineStore.load(
      localRoot: localDir.path,
      driveFolderId: drive.rootId,
    );
    final local = await localFs.scanDirectory(localDir.path);
    final remote = await drive.listTree(drive.rootId);
    final plan = diffEngine.computeSyncPlan(
      baseline: baseline,
      localEntries: local,
      remoteEntries: remote.entries,
      strategy: strategy,
      deviceTag: 'android',
      now: now ?? DateTime.utc(2027, 1, 2, 14, 30),
    );
    final result = await executor.execute(
      plan: plan,
      localRootPath: localDir.path,
      driveRootFolderId: drive.rootId,
      remoteEntries: remote.entries,
      localEntries: local,
      previousBaseline: baseline,
    );
    expect(result.isSuccess, isTrue);
    await baselineStore.save(result.updatedBaseline!);
    return result.updatedBaseline!;
  }

  test('3-way sync merges offline edits & deletions from both sides cleanly',
      () async {
    // Initial seed & baseline convergence
    await writeLocal('shared.md', 'v1');
    await writeLocal('delete_locally.md', 'bye from phone');
    await writeLocal('delete_remotely.md', 'bye from pc');
    await runThreeWaySync();

    // Offline changes:
    // 1. Phone edits shared.md -> v2 and deletes delete_locally.md
    await writeLocal('shared.md', 'v2 from phone');
    await File(p.join(localDir.path, 'delete_locally.md')).delete();
    await writeLocal('new_phone.md', 'created offline on phone');

    // 2. PC (Drive) deletes delete_remotely.md and adds new_pc.md
    final remoteBefore = await drive.listTree(drive.rootId);
    await drive.deleteItem(
      fileId: remoteBefore.entries['delete_remotely.md']!.driveId!,
    );
    final tmp = File(p.join(baselineDir.path, 'seed.tmp'));
    await tmp.writeAsString('created on pc');
    await drive.uploadNewFile(
      localFile: tmp,
      fileName: 'new_pc.md',
      parentFolderId: drive.rootId,
    );

    await runThreeWaySync();

    // Verify both sides converged identically!
    expect(await readLocal('shared.md'), 'v2 from phone');
    expect(await readLocal('new_phone.md'), 'created offline on phone');
    expect(await readLocal('new_pc.md'), 'created on pc');
    expect(
      await File(p.join(localDir.path, 'delete_remotely.md')).exists(),
      isFalse,
    );

    final remoteAfter = await drive.listTree(drive.rootId);
    expect(
      remoteAfter.entries.keys.toSet(),
      <String>{'shared.md', 'new_phone.md', 'new_pc.md'},
    );

    // Subsequent sync must be a complete no-op!
    final baseline = await baselineStore.load(
      localRoot: localDir.path,
      driveFolderId: drive.rootId,
    );
    final local2 = await localFs.scanDirectory(localDir.path);
    final plan2 = diffEngine.computeSyncPlan(
      baseline: baseline,
      localEntries: local2,
      remoteEntries: remoteAfter.entries,
    );
    expect(plan2.isEmpty, isTrue);
  });

  test(
      'offline conflict (bothModified) keeps both copies cleanly with zero data loss',
      () async {
    await writeLocal('notes/daily.md', 'original note');
    await runThreeWaySync();

    // Edit offline on BOTH phone and Drive!
    await writeLocal('notes/daily.md', 'phone offline edit');
    final remoteMap = await drive.listTree(drive.rootId);
    final driveNode = drive.nodes[remoteMap.entries['notes/daily.md']!.driveId!]!;
    driveNode.bytes = utf8.encode('pc offline edit');

    await runThreeWaySync(
      strategy: ConflictStrategy.keepBoth,
      now: DateTime.utc(2027, 1, 2, 14, 30),
    );

    const expectedConflictPath =
        'notes/daily.conflict-android-20270102-1430.md';
    expect(await readLocal('notes/daily.md'), 'pc offline edit');
    expect(await readLocal(expectedConflictPath), 'phone offline edit');

    // Both files must also exist on Google Drive!
    final remoteAfter = await drive.listTree(drive.rootId);
    expect(remoteAfter.entries.containsKey('notes/daily.md'), isTrue);
    expect(remoteAfter.entries.containsKey(expectedConflictPath), isTrue);

    // Next sync must report 0 changes (fully converged!)
    final baseline = await baselineStore.load(
      localRoot: localDir.path,
      driveFolderId: drive.rootId,
    );
    final localAfter = await localFs.scanDirectory(localDir.path);
    final nextPlan = diffEngine.computeSyncPlan(
      baseline: baseline,
      localEntries: localAfter,
      remoteEntries: remoteAfter.entries,
    );
    expect(nextPlan.isEmpty, isTrue);
  });

  test('offline edit vs remote delete preserves the edited file', () async {
    await writeLocal('important.md', 'v1');
    await runThreeWaySync();

    // Local edits offline while Drive deletes it
    await writeLocal('important.md', 'v2 important offline edit');
    final remoteBefore = await drive.listTree(drive.rootId);
    await drive.deleteItem(
      fileId: remoteBefore.entries['important.md']!.driveId!,
    );

    await runThreeWaySync(strategy: ConflictStrategy.keepBoth);

    expect(await readLocal('important.md'), 'v2 important offline edit');
    final remoteAfter = await drive.listTree(drive.rootId);
    expect(remoteAfter.entries.containsKey('important.md'), isTrue);
  });
}
