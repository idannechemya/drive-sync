import 'dart:io';
import 'dart:math';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../models/file_entry.dart';
import 'android_saf_service.dart';
import 'ignore_matcher.dart';

/// Unified local storage service supporting direct `dart:io` filesystem access
/// (Windows / tests) and Android Storage Access Framework (`content://` tree
/// URIs) transparently.
class LocalFsService {
  const LocalFsService({AndroidSafBridge? safBridge})
      : _saf = safBridge ?? const AndroidSafBridge();

  final AndroidSafBridge _saf;

  static bool isSafUri(String rootPath) => rootPath.startsWith('content://');

  /// Recursively scans [rootPath] and computes streaming MD5 checksums for files.
  Future<Map<String, FileEntry>> scanDirectory(
    String rootPath, {
    List<String> ignorePatterns = const <String>[],
    bool Function(String relativePath)? shouldIgnore,
    void Function(String status)? onStatus,
  }) async {
    if (isSafUri(rootPath)) {
      onStatus?.call('Scanning Android folder via SAF...');
      final entries = await _saf.scanTree(
        rootPath,
        ignorePatterns: ignorePatterns,
      );
      if (shouldIgnore != null) {
        entries.removeWhere((relPath, _) => shouldIgnore(relPath));
      }
      return entries;
    }

    final rootDir = Directory(rootPath);
    if (!await rootDir.exists()) {
      throw FileSystemException(
        'Selected local folder does not exist.',
        rootPath,
      );
    }

    final normalizedRoot = p.normalize(rootDir.path);
    final entries = <String, FileEntry>{};
    var scannedFiles = 0;

    Future<void> walk(Directory currentDir) async {
      final entities = await currentDir.list(followLinks: false).toList();
      for (final entity in entities) {
        final relNative = p.relative(entity.path, from: normalizedRoot);
        final relPosix = _toPosixRelative(relNative);
        if (relPosix.isEmpty || relPosix == '.') continue;

        if (shouldIgnore != null && shouldIgnore(relPosix)) {
          continue;
        }

        final stat = await entity.stat();
        if (stat.type == FileSystemEntityType.directory) {
          entries[relPosix] = FileEntry(
            relativePath: relPosix,
            isDirectory: true,
            modifiedTime: stat.modified.toUtc(),
          );
          await walk(Directory(entity.path));
        } else if (stat.type == FileSystemEntityType.file) {
          scannedFiles++;
          if (scannedFiles == 1 || scannedFiles % 10 == 0) {
            onStatus?.call('Scanning local files ($scannedFiles)...');
          }
          final digest = await computeFileMd5(File(entity.path));
          entries[relPosix] = FileEntry(
            relativePath: relPosix,
            isDirectory: false,
            size: stat.size,
            md5: digest,
            modifiedTime: stat.modified.toUtc(),
          );
        }
      }
    }

    await walk(rootDir);
    return entries;
  }

  /// Streams file bytes through MD5 so large files never load fully into RAM.
  Future<String> computeFileMd5(File file) async {
    final output = AccumulatorSink<Digest>();
    final input = md5.startChunkedConversion(output);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return output.events.single.toString();
  }

  /// Resolves a normalized POSIX [relativePath] under [rootPath] safely.
  String resolvePath(String rootPath, String relativePath) {
    final segments = relativePath.split('/').where((s) => s.isNotEmpty).toList();
    final fullPath = p.normalize(p.joinAll(<String>[rootPath, ...segments]));
    final normalizedRoot = p.normalize(rootPath);
    if (fullPath != normalizedRoot && !p.isWithin(normalizedRoot, fullPath)) {
      throw ArgumentError('Refusing path outside sync root: $relativePath');
    }
    return fullPath;
  }

  /// Provides a readable [File] for uploading to Drive. On Windows this points
  /// directly to the file on disk; on Android SAF it stages to app cache and
  /// cleans up automatically when [action] finishes.
  Future<T> withReadableFile<T>(
    String rootPath,
    String relativePath,
    Future<T> Function(File file) action,
  ) async {
    if (!isSafUri(rootPath)) {
      return action(File(resolvePath(rootPath, relativePath)));
    }

    final tempFile = _createTempFile('up');
    try {
      await _saf.copyFromTreeToTemp(
        treeUri: rootPath,
        relativePath: relativePath,
        destPath: tempFile.path,
      );
      return await action(tempFile);
    } finally {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> ensureDirectory(String rootPath, String relativePath) async {
    if (isSafUri(rootPath)) {
      await _saf.createDir(rootPath, relativePath);
      return;
    }
    final fullPath = resolvePath(rootPath, relativePath);
    await Directory(fullPath).create(recursive: true);
  }

  /// Downloads into a temporary file first, then atomically commits to target.
  Future<void> writeAtomically({
    required String rootPath,
    required String relativePath,
    required Future<void> Function(IOSink sink) writeToSink,
    DateTime? modifiedTime,
  }) async {
    if (isSafUri(rootPath)) {
      final tempFile = _createTempFile('dl');
      final sink = tempFile.openWrite();
      try {
        await writeToSink(sink);
        await sink.flush();
        await sink.close();
        await _saf.writeFileToTree(
          treeUri: rootPath,
          relativePath: relativePath,
          srcPath: tempFile.path,
        );
      } finally {
        try {
          await sink.close();
        } catch (_) {}
        if (await tempFile.exists()) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
      }
      return;
    }

    final targetPath = resolvePath(rootPath, relativePath);
    final parentDir = Directory(p.dirname(targetPath));
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    final rand = Random.secure().nextInt(1 << 30);
    final tempName =
        '${IgnoreMatcher.tempPrefix}${DateTime.now().microsecondsSinceEpoch}_$rand';
    final tempFile = File(p.join(parentDir.path, tempName));

    final sink = tempFile.openWrite();
    try {
      await writeToSink(sink);
      await sink.flush();
      await sink.close();

      final targetFile = File(targetPath);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tempFile.rename(targetPath);

      if (modifiedTime != null) {
        try {
          await File(targetPath).setLastModified(modifiedTime.toLocal());
        } catch (_) {}
      }
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> deleteFile(String rootPath, String relativePath) async {
    if (isSafUri(rootPath)) {
      await _saf.deletePath(rootPath, relativePath);
      return;
    }
    final fullPath = resolvePath(rootPath, relativePath);
    final file = File(fullPath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> deleteDirectory(String rootPath, String relativePath) async {
    if (isSafUri(rootPath)) {
      await _saf.deletePath(rootPath, relativePath);
      return;
    }
    final fullPath = resolvePath(rootPath, relativePath);
    final dir = Directory(fullPath);
    if (await dir.exists()) {
      final contents = await dir.list().toList();
      if (contents.isEmpty) {
        await dir.delete();
      } else {
        await dir.delete(recursive: true);
      }
    }
  }

  File _createTempFile(String tag) {
    final rand = Random.secure().nextInt(1 << 30);
    final name =
        '${IgnoreMatcher.tempPrefix}${tag}_${DateTime.now().microsecondsSinceEpoch}_$rand';
    return File(p.join(Directory.systemTemp.path, name));
  }

  String _toPosixRelative(String relativeNativePath) {
    final parts = p.split(relativeNativePath);
    return p.posix.joinAll(parts);
  }
}
