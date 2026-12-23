import 'dart:io';

import '../../models/file_entry.dart';

class DriveScanResult {
  const DriveScanResult({
    required this.entries,
    this.warnings = const <String>[],
  });

  /// Map of normalized POSIX relativePath -> [FileEntry] (files & folders).
  final Map<String, FileEntry> entries;

  /// Non-fatal warnings (for example, skipped Google Docs native files).
  final List<String> warnings;
}

/// Abstract Google Drive storage backend (mockable for unit & integration tests).
abstract class DriveStorageService {
  /// Lists visible non-trashed subfolders inside [parentFolderId] (defaults to `'root'`).
  Future<List<DriveFolderItem>> listFolders({String parentFolderId = 'root'});

  /// Creates a new folder named [name] inside [parentFolderId] and returns it.
  Future<DriveFolderItem> createFolder({
    required String name,
    required String parentFolderId,
  });

  /// Recursively indexes every file and subfolder beneath [rootFolderId].
  Future<DriveScanResult> listTree(
    String rootFolderId, {
    bool Function(String relativePath)? shouldIgnore,
    void Function(String status)? onStatus,
  });

  /// Uploads a brand-new file [localFile] named [fileName] into [parentFolderId].
  /// Returns the created Google Drive file ID.
  Future<String> uploadNewFile({
    required File localFile,
    required String fileName,
    required String parentFolderId,
  });

  /// Overwrites an existing Drive file [fileId] with the contents of [localFile].
  Future<void> updateFile({
    required String fileId,
    required File localFile,
  });

  /// Downloads [fileId] from Google Drive directly into [sink].
  Future<void> downloadFile({
    required String fileId,
    required IOSink sink,
  });

  /// Removes [fileId] from Drive (either moves to Trash or deletes permanently).
  Future<void> deleteItem({
    required String fileId,
    bool moveToTrash = true,
  });

  void dispose();
}
