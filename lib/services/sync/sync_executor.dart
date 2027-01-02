import '../../models/file_entry.dart';
import '../../models/sync_baseline.dart';
import '../../models/sync_plan.dart';
import '../../models/sync_progress.dart';
import '../drive/drive_service.dart';
import '../local/local_fs_service.dart';

/// Cooperative cancellation token checked between sync operations.
class SyncCancelToken {
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() {
    _isCancelled = true;
  }
}

/// Executes a pre-computed [SyncPlan] (Push, Pull, or Bidirectional 3-Way)
/// against local storage and Google Drive, returning an updated [SyncBaseline].
class SyncExecutor {
  const SyncExecutor({
    required this.localFs,
    required this.driveService,
  });

  final LocalFsService localFs;
  final DriveStorageService driveService;

  Future<SyncResult> execute({
    required SyncPlan plan,
    required String localRootPath,
    required String driveRootFolderId,
    required Map<String, FileEntry> remoteEntries,
    Map<String, FileEntry> localEntries = const <String, FileEntry>{},
    SyncBaseline? previousBaseline,
    bool trashOnDriveDelete = true,
    SyncCancelToken? cancelToken,
    void Function(SyncProgress progress)? onProgress,
  }) async {
    final stopwatch = Stopwatch()..start();
    final errors = <String>[];
    final logs = <SyncLogEntry>[];

    // Map of normalized POSIX folder path -> Google Drive folder ID.
    final driveFolderIds = <String, String>{
      '': driveRootFolderId,
      for (final entry in remoteEntries.entries)
        if (entry.value.isDirectory && entry.value.driveId != null)
          entry.key: entry.value.driveId!,
    };

    // Start next baseline from previous baseline, refreshing converged entries.
    final nextBaselineEntries = <String, BaselineEntry>{
      if (previousBaseline != null) ...previousBaseline.entries,
    };

    // Refresh baseline for any paths already identical on local and remote.
    for (final entry in localEntries.entries) {
      final remote = remoteEntries[entry.key];
      if (remote != null && entry.value.contentEquals(remote)) {
        nextBaselineEntries[entry.key] = BaselineEntry(
          relativePath: entry.key,
          isDirectory: entry.value.isDirectory,
          size: entry.value.size,
          md5: entry.value.md5 ?? remote.md5,
          driveId: remote.driveId,
          modifiedTime: entry.value.modifiedTime ?? remote.modifiedTime,
        );
      }
    }
    // Remove baseline entries that no longer exist on either side.
    nextBaselineEntries.removeWhere(
      (path, _) =>
          !localEntries.containsKey(path) && !remoteEntries.containsKey(path),
    );

    var completedActions = 0;
    var succeededActions = 0;
    var failedActions = 0;
    var conflictsResolved = 0;
    var transferredBytes = 0;
    final totalActions = plan.actions.length;
    final totalBytes = plan.totalTransferBytes;

    void emit({
      required SyncPhase phase,
      required String statusMessage,
      String? currentPath,
      String? logMessage,
      bool isError = false,
    }) {
      if (logMessage != null) {
        logs.add(
          SyncLogEntry(
            timestamp: DateTime.now(),
            message: logMessage,
            isError: isError,
          ),
        );
      }
      onProgress?.call(
        SyncProgress(
          phase: phase,
          direction: plan.direction,
          statusMessage: statusMessage,
          currentPath: currentPath,
          completedActions: completedActions,
          totalActions: totalActions,
          transferredBytes: transferredBytes,
          totalBytes: totalBytes,
          errors: List<String>.unmodifiable(errors),
          logs: List<SyncLogEntry>.unmodifiable(logs),
        ),
      );
    }

    final verb = switch (plan.direction) {
      SyncDirection.push => 'Pushing',
      SyncDirection.pull => 'Pulling',
      SyncDirection.bidirectional => 'Syncing',
    };
    emit(
      phase: SyncPhase.executing,
      statusMessage: '$verb $totalActions change(s)...',
      logMessage:
          'Started ${plan.direction.name.toUpperCase()} ($totalActions actions)',
    );

    var wasCancelled = false;

    for (final action in plan.actions) {
      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
        emit(
          phase: SyncPhase.cancelled,
          statusMessage: 'Sync cancelled by user.',
          logMessage:
              'Cancelled by user after $completedActions/$totalActions actions.',
        );
        break;
      }

      emit(
        phase: SyncPhase.executing,
        statusMessage: _describeAction(plan.direction, action),
        currentPath: action.relativePath,
      );

      try {
        await _executeAction(
          direction: plan.direction,
          action: action,
          localRootPath: localRootPath,
          driveFolderIds: driveFolderIds,
          nextBaseline: nextBaselineEntries,
          trashOnDriveDelete: trashOnDriveDelete,
        );

        succeededActions++;
        if (action.isConflict) conflictsResolved++;
        transferredBytes += action.transferBytes;
        completedActions++;
        emit(
          phase: SyncPhase.executing,
          statusMessage: _describeAction(plan.direction, action),
          currentPath: action.relativePath,
          logMessage: 'OK: ${_shortActionLabel(plan.direction, action)}',
        );
      } catch (e) {
        failedActions++;
        completedActions++;
        final msg = '${_shortActionLabel(plan.direction, action)} failed: $e';
        errors.add(msg);
        emit(
          phase: SyncPhase.executing,
          statusMessage: 'Error on ${action.relativePath}',
          currentPath: action.relativePath,
          logMessage: msg,
          isError: true,
        );
      }
    }

    stopwatch.stop();

    if (!wasCancelled) {
      final finalPhase =
          errors.isEmpty ? SyncPhase.completed : SyncPhase.failed;
      emit(
        phase: finalPhase,
        statusMessage: errors.isEmpty
            ? 'Sync completed ($succeededActions change(s)).'
            : 'Sync finished with ${errors.length} error(s).',
        logMessage:
            'Finished in ${stopwatch.elapsed.inSeconds}s — $succeededActions succeeded, $failedActions failed.',
        isError: errors.isNotEmpty,
      );
    }

    final updatedBaseline = SyncBaseline(
      localRoot: localRootPath,
      driveFolderId: driveRootFolderId,
      updatedAt: DateTime.now().toUtc(),
      entries: nextBaselineEntries,
    );

    return SyncResult(
      direction: plan.direction,
      succeededActions: succeededActions,
      failedActions: failedActions,
      conflictsResolved: conflictsResolved,
      totalBytesTransferred: transferredBytes,
      cancelled: wasCancelled,
      errors: errors,
      duration: stopwatch.elapsed,
      updatedBaseline: updatedBaseline,
    );
  }

  Future<void> _executeAction({
    required SyncDirection direction,
    required SyncAction action,
    required String localRootPath,
    required Map<String, String> driveFolderIds,
    required Map<String, BaselineEntry> nextBaseline,
    required bool trashOnDriveDelete,
  }) async {
    // Normalize legacy mirror Push/Pull actions onto unified execution cases.
    final effectiveType = _resolveEffectiveType(direction, action.type);

    switch (effectiveType) {
      case SyncActionType.createRemoteDir:
        final parentPath = _parentPathOf(action.relativePath);
        final parentId = await _ensureDriveFolderChain(
          parentPath,
          driveFolderIds,
        );
        final created = await driveService.createFolder(
          name: _nameOf(action.relativePath),
          parentFolderId: parentId,
        );
        driveFolderIds[action.relativePath] = created.id;
        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: true,
          driveId: created.id,
        );

      case SyncActionType.createLocalDir:
        await localFs.ensureDirectory(localRootPath, action.relativePath);
        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: true,
          driveId: action.sourceEntry?.driveId,
        );

      case SyncActionType.uploadNewFile:
        final parentPath = _parentPathOf(action.relativePath);
        final parentId = await _ensureDriveFolderChain(
          parentPath,
          driveFolderIds,
        );
        final sourceRelPath =
            action.sourceEntry?.relativePath ?? action.relativePath;
        final createdId = await localFs.withReadableFile(
          localRootPath,
          sourceRelPath,
          (localFile) => driveService.uploadNewFile(
            localFile: localFile,
            fileName: _nameOf(action.relativePath),
            parentFolderId: parentId,
          ),
        );
        final src = action.sourceEntry;
        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: false,
          size: src?.size ?? 0,
          md5: src?.md5,
          driveId: createdId,
          modifiedTime: src?.modifiedTime,
        );

      case SyncActionType.uploadUpdateFile:
        final targetId = action.targetEntry?.driveId;
        if (targetId == null) {
          throw StateError(
            'Missing target Drive ID for ${action.relativePath}',
          );
        }
        await localFs.withReadableFile(
          localRootPath,
          action.relativePath,
          (localFile) => driveService.updateFile(
            fileId: targetId,
            localFile: localFile,
          ),
        );
        final src = action.sourceEntry;
        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: false,
          size: src?.size ?? 0,
          md5: src?.md5,
          driveId: targetId,
          modifiedTime: src?.modifiedTime,
        );

      case SyncActionType.downloadNewFile:
      case SyncActionType.downloadUpdateFile:
        final sourceId = action.sourceEntry?.driveId;
        if (sourceId == null) {
          throw StateError(
            'Missing source Drive ID for ${action.relativePath}',
          );
        }
        await localFs.writeAtomically(
          rootPath: localRootPath,
          relativePath: action.relativePath,
          modifiedTime: action.sourceEntry?.modifiedTime,
          writeToSink: (sink) => driveService.downloadFile(
            fileId: sourceId,
            sink: sink,
          ),
        );
        final src = action.sourceEntry;
        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: false,
          size: src?.size ?? 0,
          md5: src?.md5,
          driveId: sourceId,
          modifiedTime: src?.modifiedTime,
        );

      case SyncActionType.deleteRemoteFile:
        final targetId = action.targetEntry?.driveId;
        if (targetId != null) {
          await driveService.deleteItem(
            fileId: targetId,
            moveToTrash: trashOnDriveDelete,
          );
        }
        nextBaseline.remove(action.relativePath);

      case SyncActionType.deleteRemoteDir:
        final targetId = action.targetEntry?.driveId;
        if (targetId != null) {
          await driveService.deleteItem(
            fileId: targetId,
            moveToTrash: trashOnDriveDelete,
          );
        }
        driveFolderIds.remove(action.relativePath);
        nextBaseline.remove(action.relativePath);

      case SyncActionType.deleteLocalFile:
        await localFs.deleteFile(localRootPath, action.relativePath);
        nextBaseline.remove(action.relativePath);

      case SyncActionType.deleteLocalDir:
        await localFs.deleteDirectory(localRootPath, action.relativePath);
        nextBaseline.remove(action.relativePath);

      case SyncActionType.resolveConflictKeepBoth:
        final remoteEntry = action.sourceEntry;
        final localEntry = action.targetEntry;
        final copyPath = action.conflictCopyPath;
        if (remoteEntry?.driveId == null ||
            localEntry == null ||
            copyPath == null) {
          throw StateError(
            'Incomplete conflict action metadata for ${action.relativePath}',
          );
        }

        // Step 1: Preserve local copy BOTH on Drive and locally BEFORE
        // overwriting the original path with the remote copy.
        final parentPath = _parentPathOf(copyPath);
        final parentId = await _ensureDriveFolderChain(
          parentPath,
          driveFolderIds,
        );

        final conflictDriveId = await localFs.withReadableFile(
          localRootPath,
          action.relativePath,
          (localFile) async {
            final uploadedId = await driveService.uploadNewFile(
              localFile: localFile,
              fileName: _nameOf(copyPath),
              parentFolderId: parentId,
            );
            await localFs.writeAtomically(
              rootPath: localRootPath,
              relativePath: copyPath,
              modifiedTime: localEntry.modifiedTime,
              writeToSink: (sink) => sink.addStream(localFile.openRead()),
            );
            return uploadedId;
          },
        );

        // Step 2: Download remote version to the original path.
        await localFs.writeAtomically(
          rootPath: localRootPath,
          relativePath: action.relativePath,
          modifiedTime: remoteEntry!.modifiedTime,
          writeToSink: (sink) => driveService.downloadFile(
            fileId: remoteEntry.driveId!,
            sink: sink,
          ),
        );

        nextBaseline[action.relativePath] = BaselineEntry(
          relativePath: action.relativePath,
          isDirectory: false,
          size: remoteEntry.size,
          md5: remoteEntry.md5,
          driveId: remoteEntry.driveId,
          modifiedTime: remoteEntry.modifiedTime,
        );
        nextBaseline[copyPath] = BaselineEntry(
          relativePath: copyPath,
          isDirectory: false,
          size: localEntry.size,
          md5: localEntry.md5,
          driveId: conflictDriveId,
          modifiedTime: localEntry.modifiedTime,
        );

      case SyncActionType.createDir:
      case SyncActionType.addFile:
      case SyncActionType.updateFile:
      case SyncActionType.deleteFile:
      case SyncActionType.deleteDir:
        throw StateError('Unresolved mirror action type: $effectiveType');
    }
  }

  SyncActionType _resolveEffectiveType(
    SyncDirection direction,
    SyncActionType type,
  ) {
    final isPush = direction == SyncDirection.push;
    switch (type) {
      case SyncActionType.createDir:
        return isPush
            ? SyncActionType.createRemoteDir
            : SyncActionType.createLocalDir;
      case SyncActionType.addFile:
        return isPush
            ? SyncActionType.uploadNewFile
            : SyncActionType.downloadNewFile;
      case SyncActionType.updateFile:
        return isPush
            ? SyncActionType.uploadUpdateFile
            : SyncActionType.downloadUpdateFile;
      case SyncActionType.deleteFile:
        return isPush
            ? SyncActionType.deleteRemoteFile
            : SyncActionType.deleteLocalFile;
      case SyncActionType.deleteDir:
        return isPush
            ? SyncActionType.deleteRemoteDir
            : SyncActionType.deleteLocalDir;
      default:
        return type;
    }
  }

  Future<String> _ensureDriveFolderChain(
    String relativeFolderPath,
    Map<String, String> driveFolderIds,
  ) async {
    if (driveFolderIds.containsKey(relativeFolderPath)) {
      return driveFolderIds[relativeFolderPath]!;
    }
    final parentPath = _parentPathOf(relativeFolderPath);
    final parentId = await _ensureDriveFolderChain(parentPath, driveFolderIds);
    final created = await driveService.createFolder(
      name: _nameOf(relativeFolderPath),
      parentFolderId: parentId,
    );
    driveFolderIds[relativeFolderPath] = created.id;
    return created.id;
  }

  String _parentPathOf(String relativePath) {
    final idx = relativePath.lastIndexOf('/');
    return idx == -1 ? '' : relativePath.substring(0, idx);
  }

  String _nameOf(String relativePath) {
    final idx = relativePath.lastIndexOf('/');
    return idx == -1 ? relativePath : relativePath.substring(idx + 1);
  }

  String _describeAction(SyncDirection direction, SyncAction action) {
    final effective = _resolveEffectiveType(direction, action.type);
    switch (effective) {
      case SyncActionType.createRemoteDir:
        return 'Creating Drive folder ${action.relativePath}';
      case SyncActionType.createLocalDir:
        return 'Creating local folder ${action.relativePath}';
      case SyncActionType.uploadNewFile:
        return 'Uploading ${action.relativePath}';
      case SyncActionType.uploadUpdateFile:
        return 'Updating on Drive: ${action.relativePath}';
      case SyncActionType.downloadNewFile:
        return 'Downloading ${action.relativePath}';
      case SyncActionType.downloadUpdateFile:
        return 'Updating locally: ${action.relativePath}';
      case SyncActionType.deleteRemoteFile:
      case SyncActionType.deleteRemoteDir:
        return 'Removing from Drive: ${action.relativePath}';
      case SyncActionType.deleteLocalFile:
      case SyncActionType.deleteLocalDir:
        return 'Deleting locally: ${action.relativePath}';
      case SyncActionType.resolveConflictKeepBoth:
        return 'Keeping both copies for ${action.relativePath}';
      default:
        return action.relativePath;
    }
  }

  String _shortActionLabel(SyncDirection direction, SyncAction action) {
    final effective = _resolveEffectiveType(direction, action.type);
    switch (effective) {
      case SyncActionType.createRemoteDir:
        return 'MKDIR(DRIVE) ${action.relativePath}';
      case SyncActionType.createLocalDir:
        return 'MKDIR(LOCAL) ${action.relativePath}';
      case SyncActionType.uploadNewFile:
        return 'UPLOAD ${action.relativePath}';
      case SyncActionType.uploadUpdateFile:
        return 'UPDATE(DRIVE) ${action.relativePath}';
      case SyncActionType.downloadNewFile:
        return 'DOWNLOAD ${action.relativePath}';
      case SyncActionType.downloadUpdateFile:
        return 'UPDATE(LOCAL) ${action.relativePath}';
      case SyncActionType.deleteRemoteFile:
        return 'DELETE(DRIVE) ${action.relativePath}';
      case SyncActionType.deleteRemoteDir:
        return 'RMDIR(DRIVE) ${action.relativePath}';
      case SyncActionType.deleteLocalFile:
        return 'DELETE(LOCAL) ${action.relativePath}';
      case SyncActionType.deleteLocalDir:
        return 'RMDIR(LOCAL) ${action.relativePath}';
      case SyncActionType.resolveConflictKeepBoth:
        return 'CONFLICT(KEEP BOTH) ${action.relativePath} -> ${action.conflictCopyPath}';
      default:
        return action.relativePath;
    }
  }
}
