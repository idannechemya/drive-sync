import '../../models/file_entry.dart';
import '../../models/sync_baseline.dart';
import '../../models/sync_plan.dart';

/// Pure, deterministic 3-way sync engine comparing:
/// - [baseline] (last converged sync state)
/// - [localEntries] (current local folder)
/// - [remoteEntries] (current Google Drive folder)
///
/// Detects offline edits, deletions, and conflicts on both sides cleanly.
class ThreeWayDiffEngine {
  const ThreeWayDiffEngine();

  SyncPlan computeSyncPlan({
    required SyncBaseline baseline,
    required Map<String, FileEntry> localEntries,
    required Map<String, FileEntry> remoteEntries,
    ConflictStrategy strategy = ConflictStrategy.keepBoth,
    String deviceTag = 'device',
    DateTime? now,
    List<String> warnings = const <String>[],
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    final allPaths = <String>{
      ...baseline.entries.keys,
      ...localEntries.keys,
      ...remoteEntries.keys,
    };

    final createLocalDirs = <SyncAction>[];
    final createRemoteDirs = <SyncAction>[];
    final fileActions = <SyncAction>[];
    final deleteLocalFiles = <SyncAction>[];
    final deleteRemoteFiles = <SyncAction>[];
    final deleteLocalDirs = <SyncAction>[];
    final deleteRemoteDirs = <SyncAction>[];

    var unchangedFiles = 0;

    // Track paths where a file is being kept or added so we never prune a
    // parent directory that still has live children on either side.
    final activePaths = <String>{};

    for (final path in allPaths) {
      final base = baseline.entries[path];
      final local = localEntries[path];
      final remote = remoteEntries[path];

      // Handle directories in a second pass after we know active file paths.
      final isAnyDir =
          (local?.isDirectory ?? false) ||
          (remote?.isDirectory ?? false) ||
          (base?.isDirectory ?? false);

      if (isAnyDir) {
        // Rare file <-> dir type mismatch: treat non-dir as conflict or replace.
        if (local != null &&
            remote != null &&
            local.isDirectory != remote.isDirectory) {
          // Preserve non-directory file via conflict copy and keep directory.
          if (!local.isDirectory) {
            final copyPath = buildConflictCopyPath(
              path,
              deviceTag: deviceTag,
              timestamp: timestamp,
            );
            fileActions.add(
              SyncAction(
                type: SyncActionType.uploadNewFile,
                relativePath: copyPath,
                sourceEntry: local,
                conflictKind: ConflictKind.bothModified,
                conflictCopyPath: copyPath,
              ),
            );
            deleteLocalFiles.add(
              SyncAction(
                type: SyncActionType.deleteLocalFile,
                relativePath: path,
                targetEntry: local,
              ),
            );
            createLocalDirs.add(
              SyncAction(
                type: SyncActionType.createLocalDir,
                relativePath: path,
                sourceEntry: remote,
              ),
            );
            activePaths.add(path);
          } else {
            final copyPath = buildConflictCopyPath(
              path,
              deviceTag: 'drive',
              timestamp: timestamp,
            );
            fileActions.add(
              SyncAction(
                type: SyncActionType.downloadNewFile,
                relativePath: copyPath,
                sourceEntry: remote,
                conflictKind: ConflictKind.bothModified,
                conflictCopyPath: copyPath,
              ),
            );
            deleteRemoteFiles.add(
              SyncAction(
                type: SyncActionType.deleteRemoteFile,
                relativePath: path,
                targetEntry: remote,
              ),
            );
            createRemoteDirs.add(
              SyncAction(
                type: SyncActionType.createRemoteDir,
                relativePath: path,
                sourceEntry: local,
              ),
            );
            activePaths.add(path);
          }
        }
        continue;
      }

      // --- Regular file 3-way resolution ---
      if (local != null && remote != null) {
        activePaths.add(path);
        if (local.contentEquals(remote)) {
          unchangedFiles++;
          continue;
        }

        final localUnchanged = base != null && base.matchesFileEntry(local);
        final remoteUnchanged = base != null && base.matchesFileEntry(remote);

        if (localUnchanged && !remoteUnchanged) {
          fileActions.add(
            SyncAction(
              type: SyncActionType.downloadUpdateFile,
              relativePath: path,
              sourceEntry: remote,
              targetEntry: local,
            ),
          );
        } else if (remoteUnchanged && !localUnchanged) {
          fileActions.add(
            SyncAction(
              type: SyncActionType.uploadUpdateFile,
              relativePath: path,
              sourceEntry: local,
              targetEntry: remote,
            ),
          );
        } else {
          // True offline conflict!
          final kind =
              base == null ? ConflictKind.bothAdded : ConflictKind.bothModified;
          fileActions.add(
            _resolveContentConflict(
              path: path,
              local: local,
              remote: remote,
              kind: kind,
              strategy: strategy,
              deviceTag: deviceTag,
              timestamp: timestamp,
            ),
          );
        }
      } else if (local != null && remote == null) {
        if (base == null) {
          // Newly added locally.
          activePaths.add(path);
          fileActions.add(
            SyncAction(
              type: SyncActionType.uploadNewFile,
              relativePath: path,
              sourceEntry: local,
            ),
          );
        } else if (base.matchesFileEntry(local)) {
          // Unchanged locally, deleted on Drive -> propagate delete locally.
          deleteLocalFiles.add(
            SyncAction(
              type: SyncActionType.deleteLocalFile,
              relativePath: path,
              targetEntry: local,
            ),
          );
        } else {
          // Local modified offline while Drive deleted -> conflict!
          if (strategy == ConflictStrategy.preferRemote) {
            deleteLocalFiles.add(
              SyncAction(
                type: SyncActionType.deleteLocalFile,
                relativePath: path,
                targetEntry: local,
                conflictKind: ConflictKind.localModifiedRemoteDeleted,
              ),
            );
          } else {
            // keepBoth / preferNewest / preferLocal: preserve the offline edit!
            activePaths.add(path);
            fileActions.add(
              SyncAction(
                type: SyncActionType.uploadNewFile,
                relativePath: path,
                sourceEntry: local,
                conflictKind: ConflictKind.localModifiedRemoteDeleted,
              ),
            );
          }
        }
      } else if (local == null && remote != null) {
        if (base == null) {
          // Newly added on Drive.
          activePaths.add(path);
          fileActions.add(
            SyncAction(
              type: SyncActionType.downloadNewFile,
              relativePath: path,
              sourceEntry: remote,
            ),
          );
        } else if (base.matchesFileEntry(remote)) {
          // Unchanged on Drive, deleted locally -> propagate delete to Drive.
          deleteRemoteFiles.add(
            SyncAction(
              type: SyncActionType.deleteRemoteFile,
              relativePath: path,
              targetEntry: remote,
            ),
          );
        } else {
          // Drive modified while Local deleted -> conflict!
          if (strategy == ConflictStrategy.preferLocal) {
            deleteRemoteFiles.add(
              SyncAction(
                type: SyncActionType.deleteRemoteFile,
                relativePath: path,
                targetEntry: remote,
                conflictKind: ConflictKind.remoteModifiedLocalDeleted,
              ),
            );
          } else {
            // keepBoth / preferNewest / preferRemote: preserve the Drive edit!
            activePaths.add(path);
            fileActions.add(
              SyncAction(
                type: SyncActionType.downloadNewFile,
                relativePath: path,
                sourceEntry: remote,
                conflictKind: ConflictKind.remoteModifiedLocalDeleted,
              ),
            );
          }
        }
      }
    }

    // Collect all ancestor directories needed by active files so we never delete
    // a directory that still holds synced files.
    final neededDirs = <String>{};
    for (final filePath in activePaths) {
      var parent = _parentOf(filePath);
      while (parent.isNotEmpty) {
        neededDirs.add(parent);
        parent = _parentOf(parent);
      }
    }

    // Second pass: resolve directories cleanly.
    for (final path in allPaths) {
      final base = baseline.entries[path];
      final local = localEntries[path];
      final remote = remoteEntries[path];

      final isPureDir = (local == null || local.isDirectory) &&
          (remote == null || remote.isDirectory) &&
          (base == null || base.isDirectory);
      if (!isPureDir) continue;
      if (local == null && remote == null) continue;

      if (local != null && remote != null) {
        continue; // Exists on both sides.
      } else if (local != null && remote == null) {
        if (base == null || neededDirs.contains(path)) {
          createRemoteDirs.add(
            SyncAction(
              type: SyncActionType.createRemoteDir,
              relativePath: path,
              sourceEntry: local,
            ),
          );
        } else {
          deleteLocalDirs.add(
            SyncAction(
              type: SyncActionType.deleteLocalDir,
              relativePath: path,
              targetEntry: local,
            ),
          );
        }
      } else if (local == null && remote != null) {
        if (base == null || neededDirs.contains(path)) {
          createLocalDirs.add(
            SyncAction(
              type: SyncActionType.createLocalDir,
              relativePath: path,
              sourceEntry: remote,
            ),
          );
        } else {
          deleteRemoteDirs.add(
            SyncAction(
              type: SyncActionType.deleteRemoteDir,
              relativePath: path,
              targetEntry: remote,
            ),
          );
        }
      }
    }

    // Deterministic execution ordering:
    // 1. Create dirs top-down (shallowest first)
    int byDepthAsc(SyncAction a, SyncAction b) {
      final cmp = (a.sourceEntry?.depth ?? 0).compareTo(b.sourceEntry?.depth ?? 0);
      return cmp != 0 ? cmp : a.relativePath.compareTo(b.relativePath);
    }

    int byDepthDesc(SyncAction a, SyncAction b) {
      final cmp = (b.targetEntry?.depth ?? 0).compareTo(a.targetEntry?.depth ?? 0);
      return cmp != 0 ? cmp : a.relativePath.compareTo(b.relativePath);
    }

    createLocalDirs.sort(byDepthAsc);
    createRemoteDirs.sort(byDepthAsc);
    fileActions.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    deleteLocalFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    deleteRemoteFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    deleteLocalDirs.sort(byDepthDesc);
    deleteRemoteDirs.sort(byDepthDesc);

    final ordered = <SyncAction>[
      ...createLocalDirs,
      ...createRemoteDirs,
      ...fileActions,
      ...deleteLocalFiles,
      ...deleteRemoteFiles,
      ...deleteLocalDirs,
      ...deleteRemoteDirs,
    ];

    final localFiles = localEntries.values.where((e) => !e.isDirectory).length;
    final remoteFiles = remoteEntries.values.where((e) => !e.isDirectory).length;

    return SyncPlan(
      direction: SyncDirection.bidirectional,
      actions: ordered,
      unchangedFileCount: unchangedFiles,
      localFileCount: localFiles,
      remoteFileCount: remoteFiles,
      warnings: warnings,
    );
  }

  SyncAction _resolveContentConflict({
    required String path,
    required FileEntry local,
    required FileEntry remote,
    required ConflictKind kind,
    required ConflictStrategy strategy,
    required String deviceTag,
    required DateTime timestamp,
  }) {
    switch (strategy) {
      case ConflictStrategy.keepBoth:
        final copyPath = buildConflictCopyPath(
          path,
          deviceTag: deviceTag,
          timestamp: timestamp,
        );
        return SyncAction(
          type: SyncActionType.resolveConflictKeepBoth,
          relativePath: path,
          sourceEntry: remote,
          targetEntry: local,
          conflictKind: kind,
          conflictCopyPath: copyPath,
        );

      case ConflictStrategy.preferLocal:
        return SyncAction(
          type: SyncActionType.uploadUpdateFile,
          relativePath: path,
          sourceEntry: local,
          targetEntry: remote,
          conflictKind: kind,
        );

      case ConflictStrategy.preferRemote:
        return SyncAction(
          type: SyncActionType.downloadUpdateFile,
          relativePath: path,
          sourceEntry: remote,
          targetEntry: local,
          conflictKind: kind,
        );

      case ConflictStrategy.preferNewest:
        final localMod = local.modifiedTime;
        final remoteMod = remote.modifiedTime;
        final localIsNewer = localMod != null &&
            (remoteMod == null || localMod.isAfter(remoteMod));
        if (localIsNewer) {
          return SyncAction(
            type: SyncActionType.uploadUpdateFile,
            relativePath: path,
            sourceEntry: local,
            targetEntry: remote,
            conflictKind: kind,
          );
        }
        return SyncAction(
          type: SyncActionType.downloadUpdateFile,
          relativePath: path,
          sourceEntry: remote,
          targetEntry: local,
          conflictKind: kind,
        );
    }
  }

  /// Generates a clean conflict copy path preserving extension, e.g.:
  /// `notes/Daily.md` -> `notes/Daily.conflict-android-20270102-1430.md`
  static String buildConflictCopyPath(
    String relativePath, {
    required String deviceTag,
    required DateTime timestamp,
  }) {
    final stamp =
        '${timestamp.year}${_two(timestamp.month)}${_two(timestamp.day)}-'
        '${_two(timestamp.hour)}${_two(timestamp.minute)}';
    final safeTag = deviceTag.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final suffix = '.conflict-${safeTag.isEmpty ? 'local' : safeTag}-$stamp';

    final slashIdx = relativePath.lastIndexOf('/');
    final dir = slashIdx == -1 ? '' : relativePath.substring(0, slashIdx + 1);
    final name =
        slashIdx == -1 ? relativePath : relativePath.substring(slashIdx + 1);

    final dotIdx = name.lastIndexOf('.');
    // Don't split leading dot of dotfiles like `.gitignore`.
    if (dotIdx > 0) {
      final stem = name.substring(0, dotIdx);
      final ext = name.substring(dotIdx);
      return '$dir$stem$suffix$ext';
    }
    return '$dir$name$suffix';
  }

  static String _parentOf(String relativePath) {
    final idx = relativePath.lastIndexOf('/');
    return idx == -1 ? '' : relativePath.substring(0, idx);
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
