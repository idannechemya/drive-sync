import 'package:drive_sync/models/file_entry.dart';
import 'package:drive_sync/services/local/ignore_matcher.dart';
import 'package:drive_sync/services/sync/diff_engine.dart';
import 'package:drive_sync/state/sync_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const engine = MirrorDiffEngine();

  group('MirrorDiffEngine', () {
    test('reports empty plan when local and remote match by size and MD5', () {
      final local = <String, FileEntry>{
        'docs': const FileEntry(relativePath: 'docs', isDirectory: true),
        'docs/notes.txt': const FileEntry(
          relativePath: 'docs/notes.txt',
          isDirectory: false,
          size: 120,
          md5: 'abcdef123456',
        ),
      };
      final remote = <String, FileEntry>{
        'docs': const FileEntry(
          relativePath: 'docs',
          isDirectory: true,
          driveId: 'dir_1',
        ),
        'docs/notes.txt': const FileEntry(
          relativePath: 'docs/notes.txt',
          isDirectory: false,
          size: 120,
          md5: 'ABCDEF123456', // Case-insensitive match
          driveId: 'file_1',
        ),
      };

      final pushPlan = engine.computePushPlan(
        localEntries: local,
        remoteEntries: remote,
      );
      final pullPlan = engine.computePullPlan(
        localEntries: local,
        remoteEntries: remote,
      );

      expect(pushPlan.isEmpty, isTrue);
      expect(pushPlan.unchangedFileCount, 1);
      expect(pullPlan.isEmpty, isTrue);
      expect(pullPlan.unchangedFileCount, 1);
    });

    test('orders Push directory creations top-down and deletions bottom-up', () {
      final local = <String, FileEntry>{
        'new_a': const FileEntry(relativePath: 'new_a', isDirectory: true),
        'new_a/new_b': const FileEntry(
          relativePath: 'new_a/new_b',
          isDirectory: true,
        ),
        'new_a/new_b/file.txt': const FileEntry(
          relativePath: 'new_a/new_b/file.txt',
          isDirectory: false,
          size: 42,
          md5: 'hash1',
        ),
        'shared.txt': const FileEntry(
          relativePath: 'shared.txt',
          isDirectory: false,
          size: 50,
          md5: 'hash_new',
        ),
      };

      final remote = <String, FileEntry>{
        'shared.txt': const FileEntry(
          relativePath: 'shared.txt',
          isDirectory: false,
          size: 50,
          md5: 'hash_old',
          driveId: 'f_shared',
        ),
        'old_x': const FileEntry(
          relativePath: 'old_x',
          isDirectory: true,
          driveId: 'd_x',
        ),
        'old_x/old_y': const FileEntry(
          relativePath: 'old_x/old_y',
          isDirectory: true,
          driveId: 'd_y',
        ),
        'old_x/old_y/obsolete.txt': const FileEntry(
          relativePath: 'old_x/old_y/obsolete.txt',
          isDirectory: false,
          size: 10,
          md5: 'hash_old_file',
          driveId: 'f_obs',
        ),
      };

      final plan = engine.computePushPlan(
        localEntries: local,
        remoteEntries: remote,
      );

      expect(plan.addCount, 1);
      expect(plan.updateCount, 1);
      expect(plan.createDirCount, 2);
      expect(plan.deleteFileCount, 1);
      expect(plan.deleteDirCount, 2);
      expect(plan.totalTransferBytes, 92);

      // Verify strict execution order:
      // 1. createDir top-down -> new_a before new_a/new_b
      // 2. addFile / updateFile
      // 3. deleteFile
      // 4. deleteDir bottom-up -> old_x/old_y before old_x
      expect(
        plan.actions.map((a) => '${a.type.name}:${a.relativePath}').toList(),
        <String>[
          'createDir:new_a',
          'createDir:new_a/new_b',
          'addFile:new_a/new_b/file.txt',
          'updateFile:shared.txt',
          'deleteFile:old_x/old_y/obsolete.txt',
          'deleteDir:old_x/old_y',
          'deleteDir:old_x',
        ],
      );
    });

    test('handles file-to-directory type flip cleanly', () {
      final local = <String, FileEntry>{
        'item': const FileEntry(relativePath: 'item', isDirectory: true),
        'item/child.txt': const FileEntry(
          relativePath: 'item/child.txt',
          isDirectory: false,
          size: 5,
          md5: 'abc',
        ),
      };
      final remote = <String, FileEntry>{
        'item': const FileEntry(
          relativePath: 'item',
          isDirectory: false,
          size: 10,
          md5: 'def',
          driveId: 'f_item',
        ),
      };

      final plan = engine.computePushPlan(
        localEntries: local,
        remoteEntries: remote,
      );

      expect(
        plan.actions.map((a) => '${a.type.name}:${a.relativePath}').toList(),
        <String>[
          'deleteFile:item',
          'createDir:item',
          'addFile:item/child.txt',
        ],
      );
    });
  });

  group('IgnoreMatcher', () {
    test('ignores default OS clutter, globs, and internal temp files', () {
      final matcher = IgnoreMatcher(const <String>[
        '.DS_Store',
        'Thumbs.db',
        '*.tmp',
        '.git',
      ]);

      expect(matcher.shouldIgnore('.DS_Store'), isTrue);
      expect(matcher.shouldIgnore('photos/.DS_Store'), isTrue);
      expect(matcher.shouldIgnore('thumbs.db'), isTrue);
      expect(matcher.shouldIgnore('drafts/work.tmp'), isTrue);
      expect(matcher.shouldIgnore('.git/HEAD'), isTrue);
      expect(matcher.shouldIgnore('sub/.drivesync_tmp_12345'), isTrue);

      expect(matcher.shouldIgnore('photos/vacation.jpg'), isFalse);
      expect(matcher.shouldIgnore('notes/readme.md'), isFalse);
    });
  });

  group('SyncController.resolvePickedDirectoryUri', () {
    test('resolves Android primary external storage tree URI', () {
      final uri = Uri.parse(
        'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FDriveSync',
      );
      expect(
        SyncController.resolvePickedDirectoryUri(uri),
        '/storage/emulated/0/Documents/DriveSync',
      );
    });

    test('resolves file URI cleanly', () {
      final uri = Uri.directory('/tmp/sync_folder');
      expect(
        SyncController.resolvePickedDirectoryUri(uri),
        '/tmp/sync_folder/',
      );
    });
  });
}
