import 'sync_plan.dart';

/// Core configuration persisted across sessions.
class SyncConfig {
  const SyncConfig({
    this.localFolderPath,
    this.localFolderLabel,
    this.driveFolderId,
    this.driveFolderName,
    this.desktopClientId = '',
    this.desktopClientSecret = '',
    this.androidServerClientId = '',
    this.trashOnDriveDelete = true,
    this.ignorePatterns = defaultIgnorePatterns,
    this.autoSyncEnabled = false,
    this.autoSyncIntervalMinutes = 15,
    this.autoSyncWifiOnly = true,
    this.conflictStrategy = ConflictStrategy.keepBoth,
    this.lastSyncAt,
    this.lastSyncSummary,
  });

  static const List<String> defaultIgnorePatterns = <String>[
    '.DS_Store',
    'Thumbs.db',
    'desktop.ini',
    '.Trash-*',
    '.drivesync_tmp_*',
  ];

  final String? localFolderPath;
  final String? localFolderLabel;
  final String? driveFolderId;
  final String? driveFolderName;

  /// Google Cloud Desktop OAuth 2.0 Client ID (used on both Windows and Android
  /// via Browser loopback PKCE + saved refresh token).
  final String desktopClientId;

  /// Google Cloud Desktop OAuth 2.0 Client Secret.
  final String desktopClientSecret;

  /// Legacy optional field kept for backward compatibility.
  final String androidServerClientId;

  /// If true, Drive deletions move items to Trash instead of deleting permanently.
  final bool trashOnDriveDelete;

  /// Glob-like filename / segment patterns ignored during scanning & diffing.
  final List<String> ignorePatterns;

  /// Enables automatic 3-way background sync (file watcher + timer on Windows;
  /// periodic WorkManager + sync-on-open on Android).
  final bool autoSyncEnabled;

  /// Polling interval in minutes (minimum 15m on Android WorkManager).
  final int autoSyncIntervalMinutes;

  /// If true on Android, background auto-sync only runs on unmetered Wi-Fi.
  final bool autoSyncWifiOnly;

  /// How offline edit conflicts are resolved during 3-way sync.
  final ConflictStrategy conflictStrategy;

  final DateTime? lastSyncAt;
  final String? lastSyncSummary;

  bool get hasLocalFolder =>
      localFolderPath != null && localFolderPath!.trim().isNotEmpty;

  String get localFolderDisplayName {
    if (localFolderLabel != null && localFolderLabel!.trim().isNotEmpty) {
      return localFolderLabel!;
    }
    return localFolderPath ?? '';
  }

  bool get hasDriveFolder =>
      driveFolderId != null && driveFolderId!.trim().isNotEmpty;

  bool get isReadyToSync => hasLocalFolder && hasDriveFolder;

  SyncConfig copyWith({
    String? localFolderPath,
    String? localFolderLabel,
    bool clearLocalFolder = false,
    String? driveFolderId,
    String? driveFolderName,
    bool clearDriveFolder = false,
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
    bool? trashOnDriveDelete,
    List<String>? ignorePatterns,
    bool? autoSyncEnabled,
    int? autoSyncIntervalMinutes,
    bool? autoSyncWifiOnly,
    ConflictStrategy? conflictStrategy,
    DateTime? lastSyncAt,
    String? lastSyncSummary,
  }) {
    return SyncConfig(
      localFolderPath:
          clearLocalFolder ? null : (localFolderPath ?? this.localFolderPath),
      localFolderLabel:
          clearLocalFolder ? null : (localFolderLabel ?? this.localFolderLabel),
      driveFolderId:
          clearDriveFolder ? null : (driveFolderId ?? this.driveFolderId),
      driveFolderName:
          clearDriveFolder ? null : (driveFolderName ?? this.driveFolderName),
      desktopClientId: desktopClientId ?? this.desktopClientId,
      desktopClientSecret: desktopClientSecret ?? this.desktopClientSecret,
      androidServerClientId:
          androidServerClientId ?? this.androidServerClientId,
      trashOnDriveDelete: trashOnDriveDelete ?? this.trashOnDriveDelete,
      ignorePatterns: ignorePatterns ?? this.ignorePatterns,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      autoSyncIntervalMinutes:
          autoSyncIntervalMinutes ?? this.autoSyncIntervalMinutes,
      autoSyncWifiOnly: autoSyncWifiOnly ?? this.autoSyncWifiOnly,
      conflictStrategy: conflictStrategy ?? this.conflictStrategy,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastSyncSummary: lastSyncSummary ?? this.lastSyncSummary,
    );
  }
}
