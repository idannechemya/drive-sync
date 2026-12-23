import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drive_sync/models/file_entry.dart';
import 'package:drive_sync/services/drive/drive_service.dart';
import 'package:drive_sync/services/local/local_fs_service.dart';
import 'package:drive_sync/services/sync/diff_engine.dart';
import 'package:drive_sync/services/sync/sync_executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class FakeDriveNode {
  FakeDriveNode({
    required this.id,
    required this.name,
    required this.parentId,
    required this.isDirectory,
    this.bytes = const <int>[],
  });

  final String id;
  final String name;
  final String parentId;
  final bool isDirectory;
  List<int> bytes;
  bool trashed = false;

  String get md5Hex => md5.convert(bytes).toString();
}

/// Faithful in-memory DriveStorageService for end-to-end sync tests.
class InMemoryDriveService implements DriveStorageService {
  InMemoryDriveService({this.rootId = 'drive_root'});

  final String rootId;
  final Map<String, FakeDriveNode> nodes = <String, FakeDriveNode>{};
  int _nextId = 1;

  String _allocId() => 'id_${_nextId++}';

  @override
  Future<List<DriveFolderItem>> listFolders({
    String parentFolderId = 'root',
  }) async {
    final targetParent = parentFolderId == 'root' ? rootId : parentFolderId;
    return nodes.values
        .where((n) => !n.trashed && n.isDirectory && n.parentId == targetParent)
        .map((n) => DriveFolderItem(id: n.id, name: n.name))
        .toList();
  }

  @override
  Future<DriveFolderItem> createFolder({
    required String name,
    required String parentFolderId,
  }) async {
    final id = _allocId();
    nodes[id] = FakeDriveNode(
      id: id,
      name: name,
      parentId: parentFolderId,
      isDirectory: true,
    );
    return DriveFolderItem(id: id, name: name);
  }

  @override
  Future<DriveScanResult> listTree(
    String rootFolderId, {
    bool Function(String relativePath)? shouldIgnore,
    void Function(String status)? onStatus,
  }) async {
    final result = <String, FileEntry>{};

    void walk(String parentId, String prefix) {
      final children =
          nodes.values.where((n) => !n.trashed && n.parentId == parentId);
      for (final node in children) {
        final rel = prefix.isEmpty ? node.name : '$prefix/${node.name}';
        if (shouldIgnore != null && shouldIgnore(rel)) continue;

        if (node.isDirectory) {
          result[rel] = FileEntry(
            relativePath: rel,
            isDirectory: true,
            driveId: node.id,
            parentDriveId: parentId,
          );
          walk(node.id, rel);
        } else {
          result[rel] = FileEntry(
            relativePath: rel,
            isDirectory: false,
            size: node.bytes.length,
            md5: node.md5Hex,
            driveId: node.id,
            parentDriveId: parentId,
          );
        }
      }
    }

    walk(rootFolderId, '');
    return DriveScanResult(entries: result);
  }

  @override
  Future<String> uploadNewFile({
    required File localFile,
    required String fileName,
    required String parentFolderId,
  }) async {
    final id = _allocId();
    final bytes = await localFile.readAsBytes();
    nodes[id] = FakeDriveNode(
      id: id,
      name: fileName,
      parentId: parentFolderId,
      isDirectory: false,
      bytes: bytes,
    );
    return id;
  }

  @override
  Future<void> updateFile({
    required String fileId,
    required File localFile,
  }) async {
    final node = nodes[fileId]!;
    node.bytes = await localFile.readAsBytes();
  }

  @override
  Future<void> downloadFile({
    required String fileId,
    required IOSink sink,
  }) async {
    final node = nodes[fileId]!;
    sink.add(node.bytes);
  }

  @override
  Future<void> deleteItem({
    required String fileId,
    bool moveToTrash = true,
  }) async {
    if (moveToTrash) {
      nodes[fileId]?.trashed = true;
    } else {
      nodes.remove(fileId);
    }
  }

  @override
  void dispose() {}
}

void main() {
  const localFs = LocalFsService();
  const diffEngine = MirrorDiffEngine();

  late Directory tempDir;
  late InMemoryDriveService drive;
  late SyncExecutor executor;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drivesync_test_');
    drive = InMemoryDriveService();
    executor = SyncExecutor(localFs: localFs, driveService: drive);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> writeLocal(String relPath, String content) async {
    final full = p.joinAll(<String>[tempDir.path, ...relPath.split('/')]);
    final file = File(full);
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  test('Push mirrors local folder to Drive, and second Push is a no-op',
      () async {
    await writeLocal('hello.txt', 'Hello Windows & Android!');
    await writeLocal('nested/sub/data.json', '{"version":1}');

    final local1 = await localFs.scanDirectory(tempDir.path);
    final remote1 = await drive.listTree(drive.rootId);
    final plan1 = diffEngine.computePushPlan(
      localEntries: local1,
      remoteEntries: remote1.entries,
    );

    expect(plan1.createDirCount, 2);
    expect(plan1.addCount, 2);

    final res1 = await executor.execute(
      plan: plan1,
      localRootPath: tempDir.path,
      driveRootFolderId: drive.rootId,
      remoteEntries: remote1.entries,
    );
    expect(res1.isSuccess, isTrue);
    expect(res1.succeededActions, 4);

    // Second Push should find 0 changes!
    final local2 = await localFs.scanDirectory(tempDir.path);
    final remote2 = await drive.listTree(drive.rootId);
    final plan2 = diffEngine.computePushPlan(
      localEntries: local2,
      remoteEntries: remote2.entries,
    );
    expect(plan2.isEmpty, isTrue);
    expect(plan2.unchangedFileCount, 2);

    // Modify one file and delete the nested directory locally, then Push.
    await writeLocal('hello.txt', 'Updated content v2');
    await Directory(p.join(tempDir.path, 'nested')).delete(recursive: true);

    final local3 = await localFs.scanDirectory(tempDir.path);
    final remote3 = await drive.listTree(drive.rootId);
    final plan3 = diffEngine.computePushPlan(
      localEntries: local3,
      remoteEntries: remote3.entries,
    );
    expect(plan3.updateCount, 1);
    expect(plan3.deleteFileCount, 1);
    expect(plan3.deleteDirCount, 2);

    final res3 = await executor.execute(
      plan: plan3,
      localRootPath: tempDir.path,
      driveRootFolderId: drive.rootId,
      remoteEntries: remote3.entries,
      trashOnDriveDelete: true,
    );
    expect(res3.isSuccess, isTrue);

    final remoteAfter = await drive.listTree(drive.rootId);
    expect(remoteAfter.entries.keys, <String>{'hello.txt'});
    // Deleted items were moved to Trash, not erased from memory.
    expect(drive.nodes.values.where((n) => n.trashed).length, 3);
  });

  test('Pull mirrors Drive folder to local folder accurately', () async {
    // Seed Drive with two files inside a subfolder.
    final folder = await drive.createFolder(
      name: 'reports',
      parentFolderId: drive.rootId,
    );
    final tmpSeed = File(p.join(tempDir.path, '_seed.tmp'));
    await tmpSeed.writeAsBytes(utf8.encode('remote report body'));
    await drive.uploadNewFile(
      localFile: tmpSeed,
      fileName: 'q4.txt',
      parentFolderId: folder.id,
    );
    await tmpSeed.delete();

    // Seed an extra local file that should be removed by mirror Pull.
    await writeLocal('stale_local.txt', 'should be deleted');

    final localBefore = await localFs.scanDirectory(tempDir.path);
    final remoteBefore = await drive.listTree(drive.rootId);
    final pullPlan = diffEngine.computePullPlan(
      localEntries: localBefore,
      remoteEntries: remoteBefore.entries,
    );

    expect(pullPlan.createDirCount, 1);
    expect(pullPlan.addCount, 1);
    expect(pullPlan.deleteFileCount, 1);

    final result = await executor.execute(
      plan: pullPlan,
      localRootPath: tempDir.path,
      driveRootFolderId: drive.rootId,
      remoteEntries: remoteBefore.entries,
    );
    expect(result.isSuccess, isTrue);

    expect(
      await File(p.join(tempDir.path, 'stale_local.txt')).exists(),
      isFalse,
    );
    expect(
      await File(p.join(tempDir.path, 'reports', 'q4.txt')).readAsString(),
      'remote report body',
    );
  });

  test('SyncCancelToken stops execution cleanly', () async {
    await writeLocal('a.txt', 'aaa');
    await writeLocal('b.txt', 'bbb');

    final local = await localFs.scanDirectory(tempDir.path);
    final remote = await drive.listTree(drive.rootId);
    final plan = diffEngine.computePushPlan(
      localEntries: local,
      remoteEntries: remote.entries,
    );

    final token = SyncCancelToken()..cancel();
    final result = await executor.execute(
      plan: plan,
      localRootPath: tempDir.path,
      driveRootFolderId: drive.rootId,
      remoteEntries: remote.entries,
      cancelToken: token,
    );

    expect(result.cancelled, isTrue);
    expect(result.succeededActions, 0);
  });
}
