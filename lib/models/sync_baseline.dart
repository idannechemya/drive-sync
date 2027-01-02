import 'file_entry.dart';

/// Snapshot of a single file or directory at the last converged sync point.
class BaselineEntry {
  const BaselineEntry({
    required this.relativePath,
    required this.isDirectory,
    this.size = 0,
    this.md5,
    this.driveId,
    this.modifiedTime,
  });

  final String relativePath;
  final bool isDirectory;
  final int size;
  final String? md5;
  final String? driveId;
  final DateTime? modifiedTime;

  bool matchesFileEntry(FileEntry entry) {
    if (isDirectory != entry.isDirectory) return false;
    if (isDirectory) return true;
    if (size != entry.size) return false;
    if (md5 != null && entry.md5 != null) {
      return md5!.toLowerCase() == entry.md5!.toLowerCase();
    }
    return false;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'isDirectory': isDirectory,
        'size': size,
        'md5': md5,
        'driveId': driveId,
        'modifiedMs': modifiedTime?.toUtc().millisecondsSinceEpoch,
      };

  static BaselineEntry fromJson(String relativePath, Map<String, dynamic> map) {
    final modMs = (map['modifiedMs'] as num?)?.toInt();
    return BaselineEntry(
      relativePath: relativePath,
      isDirectory: map['isDirectory'] as bool? ?? false,
      size: (map['size'] as num?)?.toInt() ?? 0,
      md5: map['md5'] as String?,
      driveId: map['driveId'] as String?,
      modifiedTime: modMs != null
          ? DateTime.fromMillisecondsSinceEpoch(modMs, isUtc: true)
          : null,
    );
  }
}

/// Complete 3-way sync baseline for a specific `(localRoot, driveFolderId)` pair.
class SyncBaseline {
  const SyncBaseline({
    required this.localRoot,
    required this.driveFolderId,
    required this.updatedAt,
    required this.entries,
  });

  factory SyncBaseline.empty({
    required String localRoot,
    required String driveFolderId,
  }) {
    return SyncBaseline(
      localRoot: localRoot,
      driveFolderId: driveFolderId,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      entries: const <String, BaselineEntry>{},
    );
  }

  final String localRoot;
  final String driveFolderId;
  final DateTime updatedAt;
  final Map<String, BaselineEntry> entries;

  bool get isEmpty => entries.isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'localRoot': localRoot,
        'driveFolderId': driveFolderId,
        'updatedAtMs': updatedAt.toUtc().millisecondsSinceEpoch,
        'entries': <String, dynamic>{
          for (final e in entries.entries) e.key: e.value.toJson(),
        },
      };

  static SyncBaseline fromJson(Map<String, dynamic> map) {
    final rawEntries = map['entries'] as Map<String, dynamic>? ??
        const <String, dynamic>{};
    final entries = <String, BaselineEntry>{};
    for (final entry in rawEntries.entries) {
      entries[entry.key] = BaselineEntry.fromJson(
        entry.key,
        Map<String, dynamic>.from(entry.value as Map),
      );
    }
    final updatedMs = (map['updatedAtMs'] as num?)?.toInt() ?? 0;
    return SyncBaseline(
      localRoot: (map['localRoot'] as String?) ?? '',
      driveFolderId: (map['driveFolderId'] as String?) ?? '',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedMs, isUtc: true),
      entries: entries,
    );
  }
}
