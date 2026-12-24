import 'dart:io';

import 'android_saf_service.dart';
import 'local_fs_service.dart';

/// Checks whether the selected sync folder is accessible.
///
/// On Android (including GrapheneOS), access is granted per-folder via the
/// native Storage Access Framework (SAF) folder picker — no "All files access"
/// or Storage Scopes configuration is required.
class StoragePermissionService {
  const StoragePermissionService({AndroidSafBridge? safBridge})
      : _saf = safBridge ?? const AndroidSafBridge();

  final AndroidSafBridge _saf;

  Future<bool> hasFolderAccess({String? folderPath}) async {
    if (!Platform.isAndroid) return true;
    if (folderPath == null || folderPath.trim().isEmpty) return true;
    if (!LocalFsService.isSafUri(folderPath)) {
      // Legacy /storage/emulated/0/... path from v1.0.0 needs re-picking via SAF.
      return false;
    }
    return _saf.hasTreePermission(folderPath);
  }

  Future<bool> requestFolderAccess() async {
    return true;
  }
}
