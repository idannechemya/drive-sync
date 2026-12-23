import 'dart:async';
import 'dart:io';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import '../../models/file_entry.dart';
import 'drive_service.dart';

/// Concrete Google Drive API v3 implementation using `package:googleapis`.
class GoogleDriveService implements DriveStorageService {
  GoogleDriveService({required http.Client authenticatedClient})
      : _client = authenticatedClient,
        _api = drive.DriveApi(authenticatedClient);

  static const String folderMimeType = 'application/vnd.google-apps.folder';
  static const String _googleAppsPrefix = 'application/vnd.google-apps.';

  final http.Client _client;
  final drive.DriveApi _api;

  @override
  Future<List<DriveFolderItem>> listFolders({
    String parentFolderId = 'root',
  }) async {
    final safeParent = _escapeQueryValue(parentFolderId);
    final query =
        "'$safeParent' in parents and mimeType = '$folderMimeType' and trashed = false";

    final folders = <DriveFolderItem>[];
    String? pageToken;

    do {
      final response = await _withRetry(
        () => _api.files.list(
          q: query,
          spaces: 'drive',
          orderBy: 'name_natural',
          pageSize: 200,
          pageToken: pageToken,
          $fields: 'nextPageToken, files(id, name, modifiedTime)',
        ),
      );
      for (final file in response.files ?? const <drive.File>[]) {
        if (file.id != null && file.name != null) {
          folders.add(
            DriveFolderItem(
              id: file.id!,
              name: file.name!,
              modifiedTime: file.modifiedTime,
            ),
          );
        }
      }
      pageToken = response.nextPageToken;
    } while (pageToken != null && pageToken.isNotEmpty);

    return folders;
  }

  @override
  Future<DriveFolderItem> createFolder({
    required String name,
    required String parentFolderId,
  }) async {
    final metadata = drive.File()
      ..name = name
      ..mimeType = folderMimeType
      ..parents = <String>[parentFolderId];

    final created = await _withRetry(
      () => _api.files.create(
        metadata,
        $fields: 'id, name, modifiedTime',
      ),
    );

    if (created.id == null) {
      throw Exception('Google Drive did not return an ID for folder "$name".');
    }

    return DriveFolderItem(
      id: created.id!,
      name: created.name ?? name,
      modifiedTime: created.modifiedTime,
    );
  }

  @override
  Future<DriveScanResult> listTree(
    String rootFolderId, {
    bool Function(String relativePath)? shouldIgnore,
    void Function(String status)? onStatus,
  }) async {
    final entries = <String, FileEntry>{};
    final warnings = <String>[];
    var scannedFolders = 0;

    Future<void> walk(String folderId, String prefix) async {
      scannedFolders++;
      onStatus?.call(
        prefix.isEmpty
            ? 'Scanning Google Drive root...'
            : 'Scanning Drive: $prefix ($scannedFolders folders)',
      );

      final safeId = _escapeQueryValue(folderId);
      final query = "'$safeId' in parents and trashed = false";
      String? pageToken;

      final subfolders = <(String id, String relPath)>[];

      do {
        final response = await _withRetry(
          () => _api.files.list(
            q: query,
            spaces: 'drive',
            pageSize: 1000,
            pageToken: pageToken,
            $fields:
                'nextPageToken, files(id, name, mimeType, size, md5Checksum, modifiedTime)',
          ),
        );

        for (final item in response.files ?? const <drive.File>[]) {
          final id = item.id;
          final name = item.name;
          if (id == null || name == null || name.isEmpty) continue;

          // Sanitize any unexpected forward slashes in Drive names.
          final safeName = name.replaceAll('/', '_');
          final relPath = prefix.isEmpty ? safeName : '$prefix/$safeName';

          if (shouldIgnore != null && shouldIgnore(relPath)) {
            continue;
          }

          final mime = item.mimeType ?? '';
          if (mime == folderMimeType) {
            if (entries.containsKey(relPath)) {
              warnings.add(
                'Duplicate folder name on Drive skipped: "$relPath"',
              );
              continue;
            }
            entries[relPath] = FileEntry(
              relativePath: relPath,
              isDirectory: true,
              modifiedTime: item.modifiedTime,
              driveId: id,
              parentDriveId: folderId,
              mimeType: mime,
            );
            subfolders.add((id, relPath));
          } else if (mime.startsWith(_googleAppsPrefix)) {
            // Native Google Docs / Sheets / Slides / Shortcuts have no binary MD5.
            warnings.add(
              'Skipped Google Workspace native item (cannot mirror as binary): "$relPath"',
            );
          } else {
            if (entries.containsKey(relPath)) {
              warnings.add(
                'Duplicate filename on Drive skipped (kept first): "$relPath"',
              );
              continue;
            }
            entries[relPath] = FileEntry(
              relativePath: relPath,
              isDirectory: false,
              size: int.tryParse(item.size ?? '0') ?? 0,
              md5: item.md5Checksum,
              modifiedTime: item.modifiedTime,
              driveId: id,
              parentDriveId: folderId,
              mimeType: mime,
            );
          }
        }

        pageToken = response.nextPageToken;
      } while (pageToken != null && pageToken.isNotEmpty);

      for (final (subId, subRelPath) in subfolders) {
        await walk(subId, subRelPath);
      }
    }

    await walk(rootFolderId, '');
    return DriveScanResult(entries: entries, warnings: warnings);
  }

  @override
  Future<String> uploadNewFile({
    required File localFile,
    required String fileName,
    required String parentFolderId,
  }) async {
    final stat = await localFile.stat();
    final created = await _withRetry(() async {
      final metadata = drive.File()
        ..name = fileName
        ..parents = <String>[parentFolderId]
        ..modifiedTime = stat.modified.toUtc();
      final media = drive.Media(localFile.openRead(), stat.size);
      return _api.files.create(
        metadata,
        uploadMedia: media,
        $fields: 'id',
      );
    });

    if (created.id == null) {
      throw Exception('Failed to upload "$fileName": missing Drive file ID.');
    }
    return created.id!;
  }

  @override
  Future<void> updateFile({
    required String fileId,
    required File localFile,
  }) async {
    final stat = await localFile.stat();
    await _withRetry(() async {
      final metadata = drive.File()..modifiedTime = stat.modified.toUtc();
      final media = drive.Media(localFile.openRead(), stat.size);
      return _api.files.update(
        metadata,
        fileId,
        uploadMedia: media,
        $fields: 'id',
      );
    });
  }

  @override
  Future<void> downloadFile({
    required String fileId,
    required IOSink sink,
  }) async {
    final result = await _withRetry(
      () => _api.files.get(
        fileId,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ),
    );
    if (result is! drive.Media) {
      throw Exception('Unexpected non-media response downloading $fileId');
    }
    await sink.addStream(result.stream);
  }

  @override
  Future<void> deleteItem({
    required String fileId,
    bool moveToTrash = true,
  }) async {
    if (moveToTrash) {
      final metadata = drive.File()..trashed = true;
      await _withRetry(() => _api.files.update(metadata, fileId));
    } else {
      await _withRetry(() => _api.files.delete(fileId));
    }
  }

  Future<T> _withRetry<T>(Future<T> Function() operation) async {
    const maxAttempts = 4;
    var delayMs = 500;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await operation();
      } on drive.DetailedApiRequestError catch (e) {
        final status = e.status ?? 0;
        final isRetryable =
            status == 429 || status == 500 || status == 502 || status == 503 || status == 504;
        if (!isRetryable || attempt == maxAttempts) {
          rethrow;
        }
      } on SocketException {
        if (attempt == maxAttempts) rethrow;
      } on TimeoutException {
        if (attempt == maxAttempts) rethrow;
      }

      await Future<void>.delayed(Duration(milliseconds: delayMs));
      delayMs *= 2;
    }
    throw StateError('Unreachable retry state');
  }

  String _escapeQueryValue(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  @override
  void dispose() {
    _client.close();
  }
}
