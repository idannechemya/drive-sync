import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/sync_baseline.dart';

/// Persists 3-way sync baselines locally per `(localRoot, driveFolderId)` pair.
class BaselineStore {
  const BaselineStore({this.baseDirectoryOverride});

  final Directory? baseDirectoryOverride;

  Future<File> _fileFor(String localRoot, String driveFolderId) async {
    final rootDir =
        baseDirectoryOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(rootDir.path, 'baselines'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final keyHash = sha256
        .convert(utf8.encode('$localRoot||$driveFolderId'))
        .toString()
        .substring(0, 24);
    return File(p.join(dir.path, 'baseline_$keyHash.json'));
  }

  Future<SyncBaseline> load({
    required String localRoot,
    required String driveFolderId,
  }) async {
    try {
      final file = await _fileFor(localRoot, driveFolderId);
      if (!await file.exists()) {
        return SyncBaseline.empty(
          localRoot: localRoot,
          driveFolderId: driveFolderId,
        );
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return SyncBaseline.fromJson(decoded);
    } catch (_) {
      return SyncBaseline.empty(
        localRoot: localRoot,
        driveFolderId: driveFolderId,
      );
    }
  }

  Future<void> save(SyncBaseline baseline) async {
    final file = await _fileFor(baseline.localRoot, baseline.driveFolderId);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(baseline.toJson()));
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }

  Future<void> clear({
    required String localRoot,
    required String driveFolderId,
  }) async {
    try {
      final file = await _fileFor(localRoot, driveFolderId);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
