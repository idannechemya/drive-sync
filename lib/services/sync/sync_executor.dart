import '../../models/file_entry.dart';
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

/// Executes a pre-computed [SyncPlan] against local storage and Google Drive.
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

    var completedActions = 0;
    var succeededActions = 0;
    var failedActions = 0;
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

    final verb = plan.direction == SyncDirection.push ? 'Pushing' : 'Pulling';
    emit(
      phase: SyncPhase.executing,
      statusMessage: '$verb $totalActions change(s)...',
      logMessage: 'Started ${plan.direction.name.toUpperCase()} ($totalActions actions)',
    );

    var wasCancelled = false;

    for (final action in plan.actions) {
      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
        emit(
          phase: SyncPhase.cancelled,
          statusMessage: 'Sync cancelled by user.',
          logMessage: 'Cancelled by user after $completedActions/$totalActions actions.',
        );
        break;
      }

      emit(
        phase: SyncPhase.executing,
        statusMessage: _describeAction(plan.direction, action),
        currentPath: action.relativePath,
      );

      try {
        if (plan.direction == SyncDirection.push) {
          await _executePushAction(
            action: action,
            localRootPath: localRootPath,
            driveFolderIds: driveFolderIds,
            trashOnDriveDelete: trashOnDriveDelete,
          );
        } else {
          await _executePullAction(
            action: action,
            localRootPath: localRootPath,
          );
        }

        succeededActions++;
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

    return SyncResult(
      direction: plan.direction,
      succeededActions: succeededActions,
      failedActions: failedActions,
      totalBytesTransferred: transferredBytes,
      cancelled: wasCancelled,
      errors: errors,
      duration: stopwatch.elapsed,
    );
  }

  Future<void> _executePushAction({
    required SyncAction action,
    required String localRootPath,
    required Map<String, String> driveFolderIds,
    required bool trashOnDriveDelete,
  }) async {
    switch (action.type) {
      case SyncActionType.createDir:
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

      case SyncActionType.addFile:
        final parentPath = _parentPathOf(action.relativePath);
        final parentId = await _ensureDriveFolderChain(
          parentPath,
          driveFolderIds,
        );
        await localFs.withReadableFile(
          localRootPath,
          action.relativePath,
          (localFile) => driveService.uploadNewFile(
            localFile: localFile,
            fileName: _nameOf(action.relativePath),
            parentFolderId: parentId,
          ),
        );

      case SyncActionType.updateFile:
        final targetId = action.targetEntry?.driveId;
        if (targetId == null) {
          throw StateError('Missing target Drive ID for ${action.relativePath}');
        }
        await localFs.withReadableFile(
          localRootPath,
          action.relativePath,
          (localFile) => driveService.updateFile(
            fileId: targetId,
            localFile: localFile,
          ),
        );

      case SyncActionType.deleteFile:
        final targetId = action.targetEntry?.driveId;
        if (targetId == null) return;
        await driveService.deleteItem(
          fileId: targetId,
          moveToTrash: trashOnDriveDelete,
        );

      case SyncActionType.deleteDir:
        final targetId = action.targetEntry?.driveId;
        if (targetId == null) return;
        await driveService.deleteItem(
          fileId: targetId,
          moveToTrash: trashOnDriveDelete,
        );
        driveFolderIds.remove(action.relativePath);
    }
  }

  Future<void> _executePullAction({
    required SyncAction action,
    required String localRootPath,
  }) async {
    switch (action.type) {
      case SyncActionType.createDir:
        await localFs.ensureDirectory(localRootPath, action.relativePath);

      case SyncActionType.addFile:
      case SyncActionType.updateFile:
        final sourceId = action.sourceEntry?.driveId;
        if (sourceId == null) {
          throw StateError('Missing source Drive ID for ${action.relativePath}');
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

      case SyncActionType.deleteFile:
        await localFs.deleteFile(localRootPath, action.relativePath);

      case SyncActionType.deleteDir:
        await localFs.deleteDirectory(localRootPath, action.relativePath);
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
    final isPush = direction == SyncDirection.push;
    switch (action.type) {
      case SyncActionType.createDir:
        return isPush
            ? 'Creating Drive folder ${action.relativePath}'
            : 'Creating local folder ${action.relativePath}';
      case SyncActionType.addFile:
        return isPush
            ? 'Uploading ${action.relativePath}'
            : 'Downloading ${action.relativePath}';
      case SyncActionType.updateFile:
        return isPush
            ? 'Updating ${action.relativePath}'
            : 'Overwriting ${action.relativePath}';
      case SyncActionType.deleteFile:
      case SyncActionType.deleteDir:
        return isPush
            ? 'Removing from Drive: ${action.relativePath}'
            : 'Deleting locally: ${action.relativePath}';
    }
  }

  String _shortActionLabel(SyncDirection direction, SyncAction action) {
    final isPush = direction == SyncDirection.push;
    switch (action.type) {
      case SyncActionType.createDir:
        return 'MKDIR ${action.relativePath}';
      case SyncActionType.addFile:
        return '${isPush ? 'UPLOAD' : 'DOWNLOAD'} ${action.relativePath}';
      case SyncActionType.updateFile:
        return '${isPush ? 'UPDATE' : 'OVERWRITE'} ${action.relativePath}';
      case SyncActionType.deleteFile:
        return 'DELETE ${action.relativePath}';
      case SyncActionType.deleteDir:
        return 'RMDIR ${action.relativePath}';
    }
  }
}
