import '../../models/file_entry.dart';
import '../../models/sync_plan.dart';

/// Pure, deterministic mirror diff engine for Push (Local -> Drive) and
/// Pull (Drive -> Local).
///
/// No offline conflict resolution or auto-sync: the source side is always
/// authoritative and the target side is updated to mirror it exactly.
class MirrorDiffEngine {
  const MirrorDiffEngine();

  /// Computes a Push plan: Google Drive will mirror the Local folder.
  SyncPlan computePushPlan({
    required Map<String, FileEntry> localEntries,
    required Map<String, FileEntry> remoteEntries,
    List<String> warnings = const <String>[],
  }) {
    return _computeMirrorPlan(
      direction: SyncDirection.push,
      sourceEntries: localEntries,
      targetEntries: remoteEntries,
      localEntries: localEntries,
      remoteEntries: remoteEntries,
      warnings: warnings,
    );
  }

  /// Computes a Pull plan: the Local folder will mirror Google Drive.
  SyncPlan computePullPlan({
    required Map<String, FileEntry> localEntries,
    required Map<String, FileEntry> remoteEntries,
    List<String> warnings = const <String>[],
  }) {
    return _computeMirrorPlan(
      direction: SyncDirection.pull,
      sourceEntries: remoteEntries,
      targetEntries: localEntries,
      localEntries: localEntries,
      remoteEntries: remoteEntries,
      warnings: warnings,
    );
  }

  SyncPlan _computeMirrorPlan({
    required SyncDirection direction,
    required Map<String, FileEntry> sourceEntries,
    required Map<String, FileEntry> targetEntries,
    required Map<String, FileEntry> localEntries,
    required Map<String, FileEntry> remoteEntries,
    required List<String> warnings,
  }) {
    final typeFlipDeletes = <SyncAction>[];
    final createDirs = <SyncAction>[];
    final addAndUpdateFiles = <SyncAction>[];
    final deleteFiles = <SyncAction>[];
    final deleteDirs = <SyncAction>[];

    var unchangedFiles = 0;

    // 1. Inspect everything that exists on SOURCE.
    for (final entry in sourceEntries.entries) {
      final path = entry.key;
      final source = entry.value;
      final target = targetEntries[path];

      if (target != null && target.isDirectory != source.isDirectory) {
        // Rare case: path changed from file -> folder or folder -> file.
        typeFlipDeletes.add(
          SyncAction(
            type: target.isDirectory
                ? SyncActionType.deleteDir
                : SyncActionType.deleteFile,
            relativePath: path,
            targetEntry: target,
          ),
        );
        if (source.isDirectory) {
          createDirs.add(
            SyncAction(
              type: SyncActionType.createDir,
              relativePath: path,
              sourceEntry: source,
            ),
          );
        } else {
          addAndUpdateFiles.add(
            SyncAction(
              type: SyncActionType.addFile,
              relativePath: path,
              sourceEntry: source,
            ),
          );
        }
        continue;
      }

      if (source.isDirectory) {
        if (target == null) {
          createDirs.add(
            SyncAction(
              type: SyncActionType.createDir,
              relativePath: path,
              sourceEntry: source,
            ),
          );
        }
      } else {
        if (target == null) {
          addAndUpdateFiles.add(
            SyncAction(
              type: SyncActionType.addFile,
              relativePath: path,
              sourceEntry: source,
            ),
          );
        } else if (source.contentEquals(target)) {
          unchangedFiles++;
        } else {
          addAndUpdateFiles.add(
            SyncAction(
              type: SyncActionType.updateFile,
              relativePath: path,
              sourceEntry: source,
              targetEntry: target,
            ),
          );
        }
      }
    }

    // 2. Inspect everything on TARGET that no longer exists on SOURCE.
    for (final entry in targetEntries.entries) {
      final path = entry.key;
      if (sourceEntries.containsKey(path)) continue;

      final target = entry.value;
      if (target.isDirectory) {
        deleteDirs.add(
          SyncAction(
            type: SyncActionType.deleteDir,
            relativePath: path,
            targetEntry: target,
          ),
        );
      } else {
        deleteFiles.add(
          SyncAction(
            type: SyncActionType.deleteFile,
            relativePath: path,
            targetEntry: target,
          ),
        );
      }
    }

    // Sort deterministically:
    // - createDirs top-down (shallowest first so parent exists before child)
    createDirs.sort((a, b) {
      final depthCmp =
          (a.sourceEntry?.depth ?? 0).compareTo(b.sourceEntry?.depth ?? 0);
      return depthCmp != 0 ? depthCmp : a.relativePath.compareTo(b.relativePath);
    });

    // - file adds/updates alphabetically
    addAndUpdateFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));

    // - file deletes alphabetically
    deleteFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));

    // - dir deletes bottom-up (deepest first so children are removed before parents)
    deleteDirs.sort((a, b) {
      final depthCmp =
          (b.targetEntry?.depth ?? 0).compareTo(a.targetEntry?.depth ?? 0);
      return depthCmp != 0 ? depthCmp : a.relativePath.compareTo(b.relativePath);
    });

    // Type-flip deletes: delete files before dirs, deepest dirs first.
    typeFlipDeletes.sort((a, b) {
      if (a.type != b.type) {
        return a.type == SyncActionType.deleteFile ? -1 : 1;
      }
      return (b.targetEntry?.depth ?? 0).compareTo(a.targetEntry?.depth ?? 0);
    });

    final orderedActions = <SyncAction>[
      ...typeFlipDeletes,
      ...createDirs,
      ...addAndUpdateFiles,
      ...deleteFiles,
      ...deleteDirs,
    ];

    final localFiles = localEntries.values.where((e) => !e.isDirectory).length;
    final remoteFiles = remoteEntries.values.where((e) => !e.isDirectory).length;

    return SyncPlan(
      direction: direction,
      actions: orderedActions,
      unchangedFileCount: unchangedFiles,
      localFileCount: localFiles,
      remoteFileCount: remoteFiles,
      warnings: warnings,
    );
  }
}
