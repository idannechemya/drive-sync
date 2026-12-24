import 'dart:io';

import 'package:flutter/services.dart';

import '../../models/file_entry.dart';

class PickedSafFolder {
  const PickedSafFolder({required this.uri, required this.label});

  final String uri;
  final String label;
}

/// Dart bridge to the native Android Storage Access Framework (SAF) channel in
/// `MainActivity.kt`. Requires zero All Files Access or GrapheneOS Storage Scopes.
class AndroidSafBridge {
  const AndroidSafBridge();

  static const MethodChannel _channel =
      MethodChannel('com.drivesync.drive_sync/saf');

  Future<PickedSafFolder?> pickTree() async {
    if (!Platform.isAndroid) return null;
    final raw = await _channel.invokeMapMethod<String, dynamic>('pickTree');
    if (raw == null) return null;
    final uri = raw['uri'] as String?;
    final label = raw['label'] as String?;
    if (uri == null || uri.isEmpty) return null;
    return PickedSafFolder(uri: uri, label: label ?? uri);
  }

  Future<bool> hasTreePermission(String treeUri) async {
    if (!Platform.isAndroid) return true;
    final granted = await _channel.invokeMethod<bool>(
      'hasTreePermission',
      <String, dynamic>{'treeUri': treeUri},
    );
    return granted ?? false;
  }

  Future<Map<String, FileEntry>> scanTree(
    String treeUri, {
    List<String> ignorePatterns = const <String>[],
  }) async {
    final rawList = await _channel.invokeListMethod<dynamic>(
      'scanTree',
      <String, dynamic>{
        'treeUri': treeUri,
        'ignorePatterns': ignorePatterns,
      },
    );

    final entries = <String, FileEntry>{};
    for (final item in rawList ?? const <dynamic>[]) {
      final map = Map<String, dynamic>.from(item as Map);
      final relPath = map['relativePath'] as String;
      final isDir = map['isDirectory'] as bool? ?? false;
      final size = (map['size'] as num?)?.toInt() ?? 0;
      final md5 = map['md5'] as String?;
      final modMs = (map['modifiedMs'] as num?)?.toInt();
      entries[relPath] = FileEntry(
        relativePath: relPath,
        isDirectory: isDir,
        size: size,
        md5: md5,
        modifiedTime: modMs != null
            ? DateTime.fromMillisecondsSinceEpoch(modMs, isUtc: true)
            : null,
      );
    }
    return entries;
  }

  Future<void> createDir(String treeUri, String relativePath) async {
    await _channel.invokeMethod<void>(
      'createDir',
      <String, dynamic>{
        'treeUri': treeUri,
        'relativePath': relativePath,
      },
    );
  }

  Future<void> copyFromTreeToTemp({
    required String treeUri,
    required String relativePath,
    required String destPath,
  }) async {
    await _channel.invokeMethod<void>(
      'copyFromTreeToTemp',
      <String, dynamic>{
        'treeUri': treeUri,
        'relativePath': relativePath,
        'destPath': destPath,
      },
    );
  }

  Future<void> writeFileToTree({
    required String treeUri,
    required String relativePath,
    required String srcPath,
  }) async {
    await _channel.invokeMethod<void>(
      'writeFileToTree',
      <String, dynamic>{
        'treeUri': treeUri,
        'relativePath': relativePath,
        'srcPath': srcPath,
      },
    );
  }

  Future<void> deletePath(String treeUri, String relativePath) async {
    await _channel.invokeMethod<void>(
      'deletePath',
      <String, dynamic>{
        'treeUri': treeUri,
        'relativePath': relativePath,
      },
    );
  }
}
