import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

/// Handles storage permissions required on Android 11+ to mirror arbitrary
/// user folders via direct filesystem access. No-op on Windows.
class StoragePermissionService {
  const StoragePermissionService();

  Future<bool> hasFolderAccess() async {
    if (!Platform.isAndroid) return true;
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;
    final legacy = await Permission.storage.status;
    return legacy.isGranted;
  }

  Future<bool> requestFolderAccess() async {
    if (!Platform.isAndroid) return true;

    // Android 11+ (API 30+): request All Files Access for arbitrary folders.
    final manageStatus = await Permission.manageExternalStorage.request();
    if (manageStatus.isGranted) return true;

    // Fallback for Android 10 and earlier.
    final storageStatus = await Permission.storage.request();
    return storageStatus.isGranted;
  }

  Future<void> openSystemSettings() async {
    if (!Platform.isAndroid) return;
    await openAppSettings();
  }
}
