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

  /// Desktop OAuth 2.0 Client ID (used on Windows via loopback PKCE).
  final String desktopClientId;

  /// Desktop OAuth 2.0 Client Secret (Google Desktop clients require this
  /// alongside PKCE during token exchange).
  final String desktopClientSecret;

  /// Web OAuth 2.0 Client ID used as `serverClientId` for Android
  /// Credential Manager.
  final String androidServerClientId;

  /// If true, Push deletions move Drive items to Trash instead of permanently
  /// deleting them.
  final bool trashOnDriveDelete;

  /// Glob-like filename / segment patterns ignored during scanning & diffing.
  final List<String> ignorePatterns;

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
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastSyncSummary: lastSyncSummary ?? this.lastSyncSummary,
    );
  }
}
