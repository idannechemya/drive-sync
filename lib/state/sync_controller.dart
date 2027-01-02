import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/file_entry.dart';
import '../models/sync_baseline.dart';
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
import '../services/sync/auto_sync_scheduler.dart';
import '../services/sync/baseline_store.dart';
import '../services/sync/diff_engine.dart';
import '../services/sync/sync_executor.dart';
import '../services/sync/three_way_diff_engine.dart';

typedef DriveServiceFactory = DriveStorageService Function(
  GoogleAuthService authService,
);

/// Top-level application state orchestrating Browser OAuth, folder selection,
/// 3-way sync + offline conflict preview, manual Push/Pull, and Auto Sync.
class SyncController extends ChangeNotifier {
  SyncController({
    SettingsService? settingsService,
    GoogleAuthService? authService,
    LocalFsService? localFs,
    AndroidSafBridge? safBridge,
    StoragePermissionService? permissionService,
    MirrorDiffEngine? diffEngine,
    ThreeWayDiffEngine? threeWayDiffEngine,
    BaselineStore? baselineStore,
    DriveServiceFactory? driveServiceFactory,
    bool enableAutoSyncScheduler = true,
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
        _threeWayDiffEngine = threeWayDiffEngine ?? const ThreeWayDiffEngine(),
        _baselineStore = baselineStore ?? const BaselineStore(),
        _driveServiceFactory = driveServiceFactory ?? _defaultDriveFactory {
    _autoSyncScheduler = AutoSyncScheduler(
      onTriggerAutoSync: runAutoSyncNow,
      enablePlatformWorkmanager: enableAutoSyncScheduler,
    );
  }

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
  final ThreeWayDiffEngine _threeWayDiffEngine;
  final BaselineStore _baselineStore;
  final DriveServiceFactory _driveServiceFactory;

  late final AutoSyncScheduler _autoSyncScheduler;

  GoogleAuthService? _authService;
  DriveStorageService? _driveService;

  SyncConfig _config = const SyncConfig();
  AuthUser? _user;
  SyncProgress _progress = const SyncProgress();
  SyncPlan? _pendingPlan;
  Map<String, FileEntry> _lastLocalSnapshot = const <String, FileEntry>{};
  Map<String, FileEntry> _lastRemoteSnapshot = const <String, FileEntry>{};
  SyncBaseline? _lastLoadedBaseline;
  SyncResult? _lastResult;
  String? _errorBanner;
  String? _autoSyncNote;
  bool _initialized = false;
  bool _authBusy = false;
  bool _hasStoragePermission = true;
  bool _autoSyncRunning = false;
  DateTime? _lastAutoSyncAttemptAt;
  SyncCancelToken? _cancelToken;

  SyncConfig get config => _config;
  AuthUser? get user => _user;
  bool get isSignedIn => _user != null;
  SyncProgress get progress => _progress;
  SyncPlan? get pendingPlan => _pendingPlan;
  SyncResult? get lastResult => _lastResult;
  String? get errorBanner => _errorBanner;
  String? get autoSyncNote => _autoSyncNote;
  bool get initialized => _initialized;
  bool get authBusy => _authBusy;
  bool get hasStoragePermission => _hasStoragePermission;

  bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  String get deviceTag {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'device';
  }

  /// Browser OAuth (loopback PKCE + refresh token) uses the Desktop OAuth
  /// Client ID & Secret on both Windows and Android.
  bool get needsOAuthConfig => _config.desktopClientId.trim().isEmpty;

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
          );

      _hasStoragePermission = await _permissionService.hasFolderAccess(
        folderPath: _config.localFolderPath,
      );

      final restored = await _authService!.restoreSession();
      if (restored != null) {
        _user = restored;
        _rebuildDriveService();
      }
      await _reconfigureAutoSync();
    } catch (e) {
      _errorBanner = 'Startup warning: $e';
    } finally {
      _initialized = true;
      notifyListeners();
    }

    // Trigger an initial quiet sync on launch if Auto Sync is enabled.
    if (_config.autoSyncEnabled && canSync) {
      runAutoSyncNow(reason: 'app startup');
    }
  }

  /// Called when the app returns to the foreground (e.g. switching back from
  /// Obsidian on Android).
  void onAppResumed() {
    if (!_initialized || !_config.autoSyncEnabled || !canSync) return;
    final lastAttempt = _lastAutoSyncAttemptAt;
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) < const Duration(seconds: 45)) {
      return;
    }
    runAutoSyncNow(reason: 'app resume');
  }

  void _rebuildDriveService() {
    _driveService?.dispose();
    if (_authService != null && _user != null) {
      _driveService = _driveServiceFactory(_authService!);
    } else {
      _driveService = null;
    }
  }

  Future<void> _reconfigureAutoSync() async {
    await _autoSyncScheduler.configure(_config, isSignedIn: isSignedIn);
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
      );
      _user = await auth.signIn();
      _rebuildDriveService();
      await _reconfigureAutoSync();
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
      _lastLocalSnapshot = const <String, FileEntry>{};
      _lastRemoteSnapshot = const <String, FileEntry>{};
      _rebuildDriveService();
      await _reconfigureAutoSync();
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
    await _reconfigureAutoSync();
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
    await _reconfigureAutoSync();
    notifyListeners();
  }

  Future<void> toggleAutoSync(bool enabled) async {
    await updateSettings(autoSyncEnabled: enabled);
    if (enabled && canSync) {
      runAutoSyncNow(reason: 'enabled');
    }
  }

  Future<void> updateSettings({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
    bool? trashOnDriveDelete,
    List<String>? ignorePatterns,
    bool? autoSyncEnabled,
    int? autoSyncIntervalMinutes,
    bool? autoSyncWifiOnly,
    ConflictStrategy? conflictStrategy,
  }) async {
    _config = _config.copyWith(
      desktopClientId: desktopClientId,
      desktopClientSecret: desktopClientSecret,
      androidServerClientId: androidServerClientId,
      trashOnDriveDelete: trashOnDriveDelete,
      ignorePatterns: ignorePatterns,
      autoSyncEnabled: autoSyncEnabled,
      autoSyncIntervalMinutes: autoSyncIntervalMinutes,
      autoSyncWifiOnly: autoSyncWifiOnly,
      conflictStrategy: conflictStrategy,
    );
    _authService?.updateCredentials(
      desktopClientId: _config.desktopClientId,
      desktopClientSecret: _config.desktopClientSecret,
    );
    await _settingsService.save(_config);
    await _reconfigureAutoSync();
    notifyListeners();
  }

  /// Scans local folder + Google Drive folder and computes a [SyncPlan]
  /// (Bidirectional 3-way sync, Push mirror, or Pull mirror) without modifying
  /// any files yet.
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
        statusMessage: direction == SyncDirection.bidirectional
            ? 'Computing 3-way sync & checking conflicts...'
            : 'Computing mirror diff...',
      );
      notifyListeners();

      final baseline = await _baselineStore.load(
        localRoot: _config.localFolderPath!,
        driveFolderId: _config.driveFolderId!,
      );

      final plan = switch (direction) {
        SyncDirection.bidirectional => _threeWayDiffEngine.computeSyncPlan(
            baseline: baseline,
            localEntries: localEntries,
            remoteEntries: remoteScan.entries,
            strategy: _config.conflictStrategy,
            deviceTag: deviceTag,
            warnings: remoteScan.warnings,
          ),
        SyncDirection.push => _diffEngine.computePushPlan(
            localEntries: localEntries,
            remoteEntries: remoteScan.entries,
            warnings: remoteScan.warnings,
          ),
        SyncDirection.pull => _diffEngine.computePullPlan(
            localEntries: localEntries,
            remoteEntries: remoteScan.entries,
            warnings: remoteScan.warnings,
          ),
      };

      _lastLocalSnapshot = localEntries;
      _lastRemoteSnapshot = remoteScan.entries;
      _lastLoadedBaseline = baseline;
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

  /// Executes the previously computed [pendingPlan] and saves the updated
  /// 3-way sync baseline.
  Future<SyncResult?> executePendingPlan() async {
    final plan = _pendingPlan;
    final drive = _driveService;
    if (plan == null || drive == null || !_config.isReadyToSync) {
      return null;
    }

    _errorBanner = null;
    _cancelToken = SyncCancelToken();
    _autoSyncScheduler.setPaused(true);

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
        localEntries: _lastLocalSnapshot,
        previousBaseline: _lastLoadedBaseline,
        trashOnDriveDelete: _config.trashOnDriveDelete,
        cancelToken: _cancelToken,
        onProgress: (p) {
          _progress = p;
          notifyListeners();
        },
      );

      if (result.updatedBaseline != null) {
        await _baselineStore.save(result.updatedBaseline!);
      }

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
      _autoSyncScheduler.setPaused(false);
    }
  }

  /// Runs a non-interactive background 3-way sync (used by desktop watcher,
  /// periodic poll timer, and app-resume auto sync).
  Future<void> runAutoSyncNow({required String reason}) async {
    if (_autoSyncRunning || !canSync) return;
    final drive = _driveService;
    if (drive == null) return;

    _autoSyncRunning = true;
    _lastAutoSyncAttemptAt = DateTime.now();
    _autoSyncScheduler.setPaused(true);
    _autoSyncNote = 'Auto-syncing ($reason)...';
    notifyListeners();

    final matcher = IgnoreMatcher(_config.ignorePatterns);
    try {
      final baseline = await _baselineStore.load(
        localRoot: _config.localFolderPath!,
        driveFolderId: _config.driveFolderId!,
      );
      final localEntries = await _localFs.scanDirectory(
        _config.localFolderPath!,
        ignorePatterns: _config.ignorePatterns,
        shouldIgnore: matcher.shouldIgnore,
      );
      final remoteScan = await drive.listTree(
        _config.driveFolderId!,
        shouldIgnore: matcher.shouldIgnore,
      );

      final plan = _threeWayDiffEngine.computeSyncPlan(
        baseline: baseline,
        localEntries: localEntries,
        remoteEntries: remoteScan.entries,
        strategy: _config.conflictStrategy,
        deviceTag: deviceTag,
        warnings: remoteScan.warnings,
      );

      final executor = SyncExecutor(localFs: _localFs, driveService: drive);
      if (plan.isEmpty) {
        if (baseline.isEmpty && localEntries.isNotEmpty) {
          final res = await executor.execute(
            plan: plan,
            localRootPath: _config.localFolderPath!,
            driveRootFolderId: _config.driveFolderId!,
            remoteEntries: remoteScan.entries,
            localEntries: localEntries,
            previousBaseline: baseline,
            trashOnDriveDelete: _config.trashOnDriveDelete,
          );
          if (res.updatedBaseline != null) {
            await _baselineStore.save(res.updatedBaseline!);
          }
        }
        _autoSyncNote = 'Up to date ($reason)';
        notifyListeners();
        return;
      }

      final result = await executor.execute(
        plan: plan,
        localRootPath: _config.localFolderPath!,
        driveRootFolderId: _config.driveFolderId!,
        remoteEntries: remoteScan.entries,
        localEntries: localEntries,
        previousBaseline: baseline,
        trashOnDriveDelete: _config.trashOnDriveDelete,
        onProgress: (p) {
          _progress = p;
          notifyListeners();
        },
      );

      if (result.updatedBaseline != null) {
        await _baselineStore.save(result.updatedBaseline!);
      }

      _lastResult = result;
      _autoSyncNote = 'Auto: ${result.toSummaryString()}';
      _config = _config.copyWith(
        lastSyncAt: DateTime.now(),
        lastSyncSummary: 'Auto: ${result.toSummaryString()}',
      );
      await _settingsService.save(_config);
      notifyListeners();
    } on SocketException {
      _autoSyncNote = 'Offline — will auto-sync when back online';
      notifyListeners();
    } catch (e) {
      _autoSyncNote = 'Auto-sync paused ($e)';
      notifyListeners();
    } finally {
      _autoSyncRunning = false;
      _autoSyncScheduler.setPaused(false);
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
    _autoSyncScheduler.dispose();
    _driveService?.dispose();
    super.dispose();
  }
}
