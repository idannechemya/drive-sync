import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/sync_config.dart';
import 'auth/oauth_config.dart';

/// Persists non-sensitive sync preferences in [SharedPreferences] and OAuth
/// secrets in [FlutterSecureStorage].
class SettingsService {
  SettingsService({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _kLocalFolder = 'drivesync_local_folder';
  static const _kLocalFolderLabel = 'drivesync_local_folder_label';
  static const _kDriveFolderId = 'drivesync_drive_folder_id';
  static const _kDriveFolderName = 'drivesync_drive_folder_name';
  static const _kDesktopClientId = 'drivesync_desktop_client_id';
  static const _kDesktopClientSecret = 'drivesync_desktop_client_secret';
  static const _kAndroidServerClientId = 'drivesync_android_server_client_id';
  static const _kTrashOnDelete = 'drivesync_trash_on_delete';
  static const _kIgnorePatterns = 'drivesync_ignore_patterns';
  static const _kLastSyncAt = 'drivesync_last_sync_at';
  static const _kLastSyncSummary = 'drivesync_last_sync_summary';

  final FlutterSecureStorage _secureStorage;

  Future<SyncConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    String desktopSecret = OAuthDefaults.desktopClientSecret;
    try {
      final storedSecret = await _secureStorage.read(key: _kDesktopClientSecret);
      if (storedSecret != null && storedSecret.isNotEmpty) {
        desktopSecret = storedSecret;
      }
    } catch (_) {
      // Fallback to compile-time default if secure storage is unavailable.
    }

    final storedClientId = prefs.getString(_kDesktopClientId);
    final storedAndroidId = prefs.getString(_kAndroidServerClientId);
    final lastSyncMs = prefs.getInt(_kLastSyncAt);

    return SyncConfig(
      localFolderPath: prefs.getString(_kLocalFolder),
      localFolderLabel: prefs.getString(_kLocalFolderLabel),
      driveFolderId: prefs.getString(_kDriveFolderId),
      driveFolderName: prefs.getString(_kDriveFolderName),
      desktopClientId: (storedClientId != null && storedClientId.isNotEmpty)
          ? storedClientId
          : OAuthDefaults.desktopClientId,
      desktopClientSecret: desktopSecret,
      androidServerClientId:
          (storedAndroidId != null && storedAndroidId.isNotEmpty)
              ? storedAndroidId
              : OAuthDefaults.androidServerClientId,
      trashOnDriveDelete: prefs.getBool(_kTrashOnDelete) ?? true,
      ignorePatterns:
          prefs.getStringList(_kIgnorePatterns) ?? SyncConfig.defaultIgnorePatterns,
      lastSyncAt: lastSyncMs != null
          ? DateTime.fromMillisecondsSinceEpoch(lastSyncMs)
          : null,
      lastSyncSummary: prefs.getString(_kLastSyncSummary),
    );
  }

  Future<void> save(SyncConfig config) async {
    final prefs = await SharedPreferences.getInstance();

    if (config.localFolderPath != null) {
      await prefs.setString(_kLocalFolder, config.localFolderPath!);
    } else {
      await prefs.remove(_kLocalFolder);
    }

    if (config.localFolderLabel != null) {
      await prefs.setString(_kLocalFolderLabel, config.localFolderLabel!);
    } else {
      await prefs.remove(_kLocalFolderLabel);
    }

    if (config.driveFolderId != null) {
      await prefs.setString(_kDriveFolderId, config.driveFolderId!);
    } else {
      await prefs.remove(_kDriveFolderId);
    }

    if (config.driveFolderName != null) {
      await prefs.setString(_kDriveFolderName, config.driveFolderName!);
    } else {
      await prefs.remove(_kDriveFolderName);
    }

    await prefs.setString(_kDesktopClientId, config.desktopClientId);
    await prefs.setString(_kAndroidServerClientId, config.androidServerClientId);
    await prefs.setBool(_kTrashOnDelete, config.trashOnDriveDelete);
    await prefs.setStringList(_kIgnorePatterns, config.ignorePatterns);

    if (config.lastSyncAt != null) {
      await prefs.setInt(_kLastSyncAt, config.lastSyncAt!.millisecondsSinceEpoch);
    }
    if (config.lastSyncSummary != null) {
      await prefs.setString(_kLastSyncSummary, config.lastSyncSummary!);
    }

    try {
      if (config.desktopClientSecret.isNotEmpty) {
        await _secureStorage.write(
          key: _kDesktopClientSecret,
          value: config.desktopClientSecret,
        );
      } else {
        await _secureStorage.delete(key: _kDesktopClientSecret);
      }
    } catch (_) {
      // Ignore secure storage write failure in headless test environments.
    }
  }
}
