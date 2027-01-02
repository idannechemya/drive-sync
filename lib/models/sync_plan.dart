import 'file_entry.dart';

enum SyncDirection {
  /// Force Local -> Google Drive (Drive becomes an exact mirror of Local).
  push,

  /// Force Google Drive -> Local (Local becomes an exact mirror of Drive).
  pull,

  /// Smart 3-way bidirectional sync with offline conflict detection & resolution.
  bidirectional,
}

enum ConflictStrategy {
  /// Zero data loss: keep remote at original path and save local version as
  /// `<name>.conflict-<device>-<timestamp>.<ext>` on both Local and Drive.
  keepBoth,

  /// Automatically keep whichever side has the newer modified timestamp.
  preferNewest,

  /// Always prefer the local copy on conflict.
  preferLocal,

  /// Always prefer the Google Drive copy on conflict.
  preferRemote,
}

enum ConflictKind {
  /// Both local and Drive modified the file since the last sync.
  bothModified,

  /// Both local and Drive created different files at the same path.
  bothAdded,

  /// Local modified the file while Drive deleted it.
  localModifiedRemoteDeleted,

  /// Drive modified the file while Local deleted it.
  remoteModifiedLocalDeleted,
}

enum SyncActionType {
  // --- Mirror Push/Pull actions (interpreted according to SyncPlan.direction) ---
  createDir,
  addFile,
  updateFile,
  deleteFile,
  deleteDir,

  // --- Explicit Bidirectional 3-way sync actions ---
  createLocalDir,
  createRemoteDir,
  uploadNewFile,
  uploadUpdateFile,
  downloadNewFile,
  downloadUpdateFile,
  deleteLocalFile,
  deleteLocalDir,
  deleteRemoteFile,
  deleteRemoteDir,

  /// Resolves a conflict with zero data loss: preserves local bytes under
  /// [conflictCopyPath] (both locally and on Drive) and downloads the remote
  /// file to [relativePath].
  resolveConflictKeepBoth,
}

/// A single atomic change inside a [SyncPlan].
class SyncAction {
  const SyncAction({
    required this.type,
    required this.relativePath,
    this.sourceEntry,
    this.targetEntry,
    this.conflictKind,
    this.conflictCopyPath,
  });

  final SyncActionType type;
  final String relativePath;
  final FileEntry? sourceEntry;
  final FileEntry? targetEntry;
  final ConflictKind? conflictKind;
  final String? conflictCopyPath;

  bool get isConflict => conflictKind != null;

  int get transferBytes {
    switch (type) {
      case SyncActionType.addFile:
      case SyncActionType.updateFile:
      case SyncActionType.uploadNewFile:
      case SyncActionType.uploadUpdateFile:
      case SyncActionType.downloadNewFile:
      case SyncActionType.downloadUpdateFile:
        return sourceEntry?.size ?? 0;
      case SyncActionType.resolveConflictKeepBoth:
        return (sourceEntry?.size ?? 0) + (targetEntry?.size ?? 0);
      case SyncActionType.createDir:
      case SyncActionType.deleteFile:
      case SyncActionType.deleteDir:
      case SyncActionType.createLocalDir:
      case SyncActionType.createRemoteDir:
      case SyncActionType.deleteLocalFile:
      case SyncActionType.deleteLocalDir:
      case SyncActionType.deleteRemoteFile:
      case SyncActionType.deleteRemoteDir:
        return 0;
    }
  }

  bool get isAddition =>
      type == SyncActionType.addFile ||
      type == SyncActionType.createDir ||
      type == SyncActionType.createLocalDir ||
      type == SyncActionType.createRemoteDir ||
      type == SyncActionType.uploadNewFile ||
      type == SyncActionType.downloadNewFile;

  bool get isUpdate =>
      type == SyncActionType.updateFile ||
      type == SyncActionType.uploadUpdateFile ||
      type == SyncActionType.downloadUpdateFile ||
      type == SyncActionType.resolveConflictKeepBoth;

  bool get isDeletion =>
      type == SyncActionType.deleteFile ||
      type == SyncActionType.deleteDir ||
      type == SyncActionType.deleteLocalFile ||
      type == SyncActionType.deleteLocalDir ||
      type == SyncActionType.deleteRemoteFile ||
      type == SyncActionType.deleteRemoteDir;
}

/// Deterministic sync plan computed before modifying any remote or local files.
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
  final List<SyncAction> actions;
  final int unchangedFileCount;
  final int localFileCount;
  final int remoteFileCount;
  final List<String> warnings;

  bool get isEmpty => actions.isEmpty;

  int get addCount => actions
      .where((a) =>
          a.type == SyncActionType.addFile ||
          a.type == SyncActionType.uploadNewFile ||
          a.type == SyncActionType.downloadNewFile)
      .length;

  int get updateCount => actions
      .where((a) =>
          a.type == SyncActionType.updateFile ||
          a.type == SyncActionType.uploadUpdateFile ||
          a.type == SyncActionType.downloadUpdateFile)
      .length;

  int get conflictCount => actions.where((a) => a.isConflict).length;

  int get deleteFileCount => actions
      .where((a) =>
          a.type == SyncActionType.deleteFile ||
          a.type == SyncActionType.deleteLocalFile ||
          a.type == SyncActionType.deleteRemoteFile)
      .length;

  int get createDirCount => actions
      .where((a) =>
          a.type == SyncActionType.createDir ||
          a.type == SyncActionType.createLocalDir ||
          a.type == SyncActionType.createRemoteDir)
      .length;

  int get deleteDirCount => actions
      .where((a) =>
          a.type == SyncActionType.deleteDir ||
          a.type == SyncActionType.deleteLocalDir ||
          a.type == SyncActionType.deleteRemoteDir)
      .length;

  int get totalDeleteCount => deleteFileCount + deleteDirCount;

  int get uploadCount => actions
      .where((a) =>
          a.type == SyncActionType.uploadNewFile ||
          a.type == SyncActionType.uploadUpdateFile ||
          a.type == SyncActionType.resolveConflictKeepBoth ||
          (direction == SyncDirection.push &&
              (a.type == SyncActionType.addFile ||
                  a.type == SyncActionType.updateFile)))
      .length;

  int get downloadCount => actions
      .where((a) =>
          a.type == SyncActionType.downloadNewFile ||
          a.type == SyncActionType.downloadUpdateFile ||
          a.type == SyncActionType.resolveConflictKeepBoth ||
          (direction == SyncDirection.pull &&
              (a.type == SyncActionType.addFile ||
                  a.type == SyncActionType.updateFile)))
      .length;

  int get totalTransferBytes =>
      actions.fold<int>(0, (sum, a) => sum + a.transferBytes);
}
