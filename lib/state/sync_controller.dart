import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/file_entry.dart';
import '../models/sync_config.dart';
import '../models/sync_plan.dart';
import '../models/sync_progress.dart';
import '../services/auth/auth_service.dart';
import '../services/auth/platform_auth_factory.dart';
import '../services/drive/drive_service.dart';
import '../services/drive/google_drive_service.dart';
import '../services/local/android_saf_service.dart';
import '../services/local/ignore_matcher.dart';
import '../services/local/local_fs_service.dart';
import '../services/local/permission_service.dart';
import '../services/settings_service.dart';
import '../services/sync/diff_engine.dart';
import '../services/sync/sync_executor.dart';

typedef DriveServiceFactory = DriveStorageService Function(
  GoogleAuthService authService,
);

/// Top-level application state orchestrating auth, folder selection,
/// diff previewing, and Push/Pull execution.
class SyncController extends ChangeNotifier {
  SyncController({
    SettingsService? settingsService,
    GoogleAuthService? authService,
    LocalFsService? localFs,
    AndroidSafBridge? safBridge,
    StoragePermissionService? permissionService,
    MirrorDiffEngine? diffEngine,
    DriveServiceFactory? driveServiceFactory,
  })  : _settingsService = settingsService ?? SettingsService(),
        _authServiceOverride = authService,
        _safBridge = safBridge ?? const AndroidSafBridge(),
        _localFs = localFs ??
            LocalFsService(safBridge: safBridge ?? const AndroidSafBridge()),
        _permissionService = permissionService ??
            StoragePermissionService(
              safBridge: safBridge ?? const AndroidSafBridge(),
            ),
        _diffEngine = diffEngine ?? const MirrorDiffEngine(),
        _driveServiceFactory = driveServiceFactory ?? _defaultDriveFactory;

  static DriveStorageService _defaultDriveFactory(GoogleAuthService auth) {
    return GoogleDriveService(
      authenticatedClient: auth.createAuthenticatedClient(),
    );
  }

  final SettingsService _settingsService;
  final GoogleAuthService? _authServiceOverride;
  final AndroidSafBridge _safBridge;
  final LocalFsService _localFs;
  final StoragePermissionService _permissionService;
  final MirrorDiffEngine _diffEngine;
  final DriveServiceFactory _driveServiceFactory;

  GoogleAuthService? _authService;
  DriveStorageService? _driveService;

  SyncConfig _config = const SyncConfig();
  AuthUser? _user;
  SyncProgress _progress = const SyncProgress();
  SyncPlan? _pendingPlan;
  Map<String, FileEntry> _lastRemoteSnapshot = const <String, FileEntry>{};
  SyncResult? _lastResult;
  String? _errorBanner;
  bool _initialized = false;
  bool _authBusy = false;
  bool _hasStoragePermission = true;
  SyncCancelToken? _cancelToken;

  SyncConfig get config => _config;
  AuthUser? get user => _user;
  bool get isSignedIn => _user != null;
  SyncProgress get progress => _progress;
  SyncPlan? get pendingPlan => _pendingPlan;
  SyncResult? get lastResult => _lastResult;
  String? get errorBanner => _errorBanner;
  bool get initialized => _initialized;
  bool get authBusy => _authBusy;
  bool get hasStoragePermission => _hasStoragePermission;

  bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  bool get needsDesktopOAuthConfig =>
      isDesktopPlatform && _config.desktopClientId.trim().isEmpty;

  bool get canSync =>
      isSignedIn &&
      _config.isReadyToSync &&
      _hasStoragePermission &&
      !_progress.isBusy &&
      !_authBusy;

  Future<void> initialize() async {
    try {
      _config = await _settingsService.load();
      _authService = _authServiceOverride ??
          createPlatformAuthService(
            desktopClientId: _config.desktopClientId,
            desktopClientSecret: _config.desktopClientSecret,
            androidServerClientId: _config.androidServerClientId,
          );

      _hasStoragePermission = await _permissionService.hasFolderAccess(
        folderPath: _config.localFolderPath,
      );

      final restored = await _authService!.restoreSession();
      if (restored != null) {
        _user = restored;
        _rebuildDriveService();
      }
    } catch (e) {
      _errorBanner = 'Startup warning: $e';
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  void _rebuildDriveService() {
    _driveService?.dispose();
    if (_authService != null && _user != null) {
      _driveService = _driveServiceFactory(_authService!);
    } else {
      _driveService = null;
    }
  }

  void clearError() {
    if (_errorBanner != null) {
      _errorBanner = null;
      notifyListeners();
    }
  }

  Future<void> signIn() async {
    final auth = _authService;
    if (auth == null || _authBusy) return;
    _authBusy = true;
    _errorBanner = null;
    notifyListeners();

    try {
      auth.updateCredentials(
        desktopClientId: _config.desktopClientId,
        desktopClientSecret: _config.desktopClientSecret,
        androidServerClientId: _config.androidServerClientId,
      );
      _user = await auth.signIn();
      _rebuildDriveService();
    } catch (e) {
      _errorBanner = e.toString();
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    final auth = _authService;
    if (auth == null || _authBusy) return;
    _authBusy = true;
    _errorBanner = null;
    notifyListeners();

    try {
      await auth.signOut();
      _user = null;
      _pendingPlan = null;
      _lastRemoteSnapshot = const <String, FileEntry>{};
      _rebuildDriveService();
    } catch (e) {
      _errorBanner = 'Sign-out failed: $e';
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<void> pickLocalFolder() async {
    _errorBanner = null;
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final picked = await _safBridge.pickTree();
        if (picked == null) return;
        await setLocalFolder(picked.uri, label: picked.label);
        return;
      }

      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: 'Select Local Sync Folder',
        initialDirectory: _config.localFolderPath,
      );
      if (pickedUri == null) return;

      final resolvedPath = resolvePickedDirectoryUri(pickedUri);
      if (resolvedPath == null || resolvedPath.trim().isEmpty) {
        _errorBanner =
            'Could not resolve a local folder path from the selected location ($pickedUri).';
        notifyListeners();
        return;
      }

      await setLocalFolder(resolvedPath);
    } catch (e) {
      _errorBanner = 'Failed to select local folder: $e';
      notifyListeners();
    }
  }

  /// Resolves a [Uri] returned by `FilePicker.pickDirectory()` to a local
  /// filesystem path on desktop (`file://`) or external storage tree URIs.
  static String? resolvePickedDirectoryUri(Uri uri) {
    if (uri.scheme == 'file') {
      return uri.toFilePath();
    }
    if (uri.scheme == 'content') {
      final decodedPath = Uri.decodeComponent(uri.path);
      const treeMarker = '/tree/';
      final idx = decodedPath.indexOf(treeMarker);
      if (idx != -1) {
        final docId = decodedPath.substring(idx + treeMarker.length);
        final colonIdx = docId.indexOf(':');
        if (colonIdx != -1) {
          final volume = docId.substring(0, colonIdx);
          final rel = docId.substring(colonIdx + 1);
          final base = volume == 'primary'
              ? '/storage/emulated/0'
              : '/storage/$volume';
          return rel.isEmpty ? base : '$base/$rel';
        }
      }
    }
    return null;
  }

  Future<void> setLocalFolder(String path, {String? label}) async {
    final trimmed = path.trim();
    _config = _config.copyWith(
      localFolderPath: trimmed,
      localFolderLabel: label ?? trimmed,
    );
    _hasStoragePermission = await _permissionService.hasFolderAccess(
      folderPath: trimmed,
    );
    await _settingsService.save(_config);
    notifyListeners();
  }

  Future<List<DriveFolderItem>> listDriveFolders({
    String parentFolderId = 'root',
  }) async {
    final drive = _driveService;
    if (drive == null) {
      throw const AuthException('Sign in with Google first.');
    }
    return drive.listFolders(parentFolderId: parentFolderId);
  }

  Future<DriveFolderItem> createDriveFolder({
    required String name,
    required String parentFolderId,
  }) async {
    final drive = _driveService;
    if (drive == null) {
      throw const AuthException('Sign in with Google first.');
    }
    return drive.createFolder(name: name, parentFolderId: parentFolderId);
  }

  Future<void> selectDriveFolder({
    required String folderId,
    required String folderName,
  }) async {
    _config = _config.copyWith(
      driveFolderId: folderId,
      driveFolderName: folderName,
    );
    await _settingsService.save(_config);
    notifyListeners();
  }

  Future<void> updateSettings({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
    bool? trashOnDriveDelete,
    List<String>? ignorePatterns,
  }) async {
    _config = _config.copyWith(
      desktopClientId: desktopClientId,
      desktopClientSecret: desktopClientSecret,
      androidServerClientId: androidServerClientId,
      trashOnDriveDelete: trashOnDriveDelete,
      ignorePatterns: ignorePatterns,
    );
    _authService?.updateCredentials(
      desktopClientId: _config.desktopClientId,
      desktopClientSecret: _config.desktopClientSecret,
      androidServerClientId: _config.androidServerClientId,
    );
    await _settingsService.save(_config);
    notifyListeners();
  }

  /// Scans local folder + Google Drive folder and computes a mirror [SyncPlan]
  /// without modifying any files yet.
  Future<SyncPlan?> prepareSyncPlan(SyncDirection direction) async {
    if (!canSync) return null;
    final drive = _driveService;
    if (drive == null) return null;

    _errorBanner = null;
    _pendingPlan = null;

    _hasStoragePermission = await _permissionService.hasFolderAccess(
      folderPath: _config.localFolderPath,
    );
    if (!_hasStoragePermission) {
      _errorBanner =
          'Folder access expired or needs re-selecting. Tap "Change" on Local Folder and choose your sync folder again.';
      notifyListeners();
      return null;
    }

    final matcher = IgnoreMatcher(_config.ignorePatterns);

    try {
      _progress = SyncProgress(
        phase: SyncPhase.scanningLocal,
        direction: direction,
        statusMessage: 'Scanning local folder...',
      );
      notifyListeners();

      final localEntries = await _localFs.scanDirectory(
        _config.localFolderPath!,
        ignorePatterns: _config.ignorePatterns,
        shouldIgnore: matcher.shouldIgnore,
        onStatus: (status) {
          _progress = _progress.copyWith(statusMessage: status);
          notifyListeners();
        },
      );

      _progress = SyncProgress(
        phase: SyncPhase.scanningDrive,
        direction: direction,
        statusMessage: 'Scanning Google Drive folder...',
      );
      notifyListeners();

      final remoteScan = await drive.listTree(
        _config.driveFolderId!,
        shouldIgnore: matcher.shouldIgnore,
        onStatus: (status) {
          _progress = _progress.copyWith(statusMessage: status);
          notifyListeners();
        },
      );

      _progress = SyncProgress(
        phase: SyncPhase.diffing,
        direction: direction,
        statusMessage: 'Computing mirror diff...',
      );
      notifyListeners();

      final plan = direction == SyncDirection.push
          ? _diffEngine.computePushPlan(
              localEntries: localEntries,
              remoteEntries: remoteScan.entries,
              warnings: remoteScan.warnings,
            )
          : _diffEngine.computePullPlan(
              localEntries: localEntries,
              remoteEntries: remoteScan.entries,
              warnings: remoteScan.warnings,
            );

      _lastRemoteSnapshot = remoteScan.entries;
      _pendingPlan = plan;
      _progress = const SyncProgress(phase: SyncPhase.idle);
      notifyListeners();
      return plan;
    } catch (e) {
      _errorBanner = 'Failed to prepare sync preview: $e';
      _progress = SyncProgress(
        phase: SyncPhase.failed,
        direction: direction,
        statusMessage: 'Scan failed',
        errors: <String>[e.toString()],
      );
      notifyListeners();
      return null;
    }
  }

  /// Executes the previously computed [pendingPlan].
  Future<SyncResult?> executePendingPlan() async {
    final plan = _pendingPlan;
    final drive = _driveService;
    if (plan == null || drive == null || !_config.isReadyToSync) {
      return null;
    }

    _errorBanner = null;
    _cancelToken = SyncCancelToken();

    final executor = SyncExecutor(
      localFs: _localFs,
      driveService: drive,
    );

    try {
      final result = await executor.execute(
        plan: plan,
        localRootPath: _config.localFolderPath!,
        driveRootFolderId: _config.driveFolderId!,
        remoteEntries: _lastRemoteSnapshot,
        trashOnDriveDelete: _config.trashOnDriveDelete,
        cancelToken: _cancelToken,
        onProgress: (p) {
          _progress = p;
          notifyListeners();
        },
      );

      _lastResult = result;
      _pendingPlan = null;
      _config = _config.copyWith(
        lastSyncAt: DateTime.now(),
        lastSyncSummary: result.toSummaryString(),
      );
      await _settingsService.save(_config);

      if (result.errors.isNotEmpty) {
        _errorBanner =
            'Completed with ${result.errors.length} error(s). Expand the sync log for details.';
      }
      notifyListeners();
      return result;
    } catch (e) {
      _errorBanner = 'Sync failed unexpectedly: $e';
      _progress = _progress.copyWith(
        phase: SyncPhase.failed,
        statusMessage: 'Sync failed',
      );
      notifyListeners();
      return null;
    } finally {
      _cancelToken = null;
    }
  }

  void cancelActiveSync() {
    _cancelToken?.cancel();
  }

  void discardPendingPlan() {
    _pendingPlan = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _driveService?.dispose();
    super.dispose();
  }
}
