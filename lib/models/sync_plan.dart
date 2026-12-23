import 'file_entry.dart';

enum SyncDirection {
  /// Local folder -> Google Drive (Drive becomes a mirror of Local).
  push,

  /// Google Drive -> Local folder (Local becomes a mirror of Drive).
  pull,
}

enum SyncActionType {
  /// Create a new directory on target.
  createDir,

  /// Upload (Push) or Download (Pull) a new file that doesn't exist on target.
  addFile,

  /// Upload (Push) or Download (Pull) a modified file, overwriting target.
  updateFile,

  /// Delete a file on target that no longer exists on source.
  deleteFile,

  /// Delete an empty directory on target that no longer exists on source.
  deleteDir,
}

/// A single atomic change inside a [SyncPlan].
class SyncAction {
  const SyncAction({
    required this.type,
    required this.relativePath,
    this.sourceEntry,
    this.targetEntry,
  });

  final SyncActionType type;
  final String relativePath;
  final FileEntry? sourceEntry;
  final FileEntry? targetEntry;

  int get transferBytes {
    switch (type) {
      case SyncActionType.addFile:
      case SyncActionType.updateFile:
        return sourceEntry?.size ?? 0;
      case SyncActionType.createDir:
      case SyncActionType.deleteFile:
      case SyncActionType.deleteDir:
        return 0;
    }
  }

  bool get isFileTransfer =>
      type == SyncActionType.addFile || type == SyncActionType.updateFile;

  bool get isDeletion =>
      type == SyncActionType.deleteFile || type == SyncActionType.deleteDir;
}

/// Deterministic mirror plan computed before making any remote or local writes.
class SyncPlan {
  const SyncPlan({
    required this.direction,
    required this.actions,
    required this.unchangedFileCount,
    required this.localFileCount,
    required this.remoteFileCount,
    this.warnings = const <String>[],
  });

  final SyncDirection direction;

  /// Ordered actions safe for direct execution:
  /// 1. createDir (top-down by depth)
  /// 2. addFile & updateFile
  /// 3. deleteFile
  /// 4. deleteDir (bottom-up by depth)
  final List<SyncAction> actions;

  final int unchangedFileCount;
  final int localFileCount;
  final int remoteFileCount;

  /// Non-fatal warnings (e.g., Google Docs native files skipped on Drive).
  final List<String> warnings;

  bool get isEmpty => actions.isEmpty;

  int get addCount =>
      actions.where((a) => a.type == SyncActionType.addFile).length;

  int get updateCount =>
      actions.where((a) => a.type == SyncActionType.updateFile).length;

  int get deleteFileCount =>
      actions.where((a) => a.type == SyncActionType.deleteFile).length;

  int get createDirCount =>
      actions.where((a) => a.type == SyncActionType.createDir).length;

  int get deleteDirCount =>
      actions.where((a) => a.type == SyncActionType.deleteDir).length;

  int get totalDeleteCount => deleteFileCount + deleteDirCount;

  int get totalTransferBytes =>
      actions.fold<int>(0, (sum, a) => sum + a.transferBytes);
}
