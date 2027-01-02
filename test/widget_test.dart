import 'dart:io';

import 'package:drive_sync/app.dart';
import 'package:drive_sync/models/file_entry.dart';
import 'package:drive_sync/models/sync_baseline.dart';
import 'package:drive_sync/models/sync_config.dart';
import 'package:drive_sync/services/auth/auth_service.dart';
import 'package:drive_sync/services/local/local_fs_service.dart';
import 'package:drive_sync/services/local/permission_service.dart';
import 'package:drive_sync/services/settings_service.dart';
import 'package:drive_sync/services/sync/baseline_store.dart';
import 'package:drive_sync/state/sync_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_executor_test.dart';

class _InMemorySettingsService extends SettingsService {
  SyncConfig _stored = const SyncConfig();

  @override
  Future<SyncConfig> load() async => _stored;

  @override
  Future<void> save(SyncConfig config) async {
    _stored = config;
  }
}

class _InMemoryBaselineStore extends BaselineStore {
  SyncBaseline? _stored;

  @override
  Future<SyncBaseline> load({
    required String localRoot,
    required String driveFolderId,
  }) async {
    return _stored ??
        SyncBaseline.empty(
          localRoot: localRoot,
          driveFolderId: driveFolderId,
        );
  }

  @override
  Future<void> save(SyncBaseline baseline) async {
    _stored = baseline;
  }
}

class _FakeAuthService extends GoogleAuthService {
  AuthUser? _user;

  @override
  AuthUser? get currentUser => _user;

  @override
  Future<AuthUser?> restoreSession() async => _user;

  @override
  Future<AuthUser> signIn() async {
    _user = const AuthUser(
      email: 'tester@example.com',
      displayName: 'Test User',
    );
    return _user!;
  }

  @override
  Future<void> signOut() async {
    _user = null;
  }

  @override
  Future<String> getAccessToken({bool forceRefresh = false}) async =>
      'fake_token';

  @override
  void updateCredentials({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
  }) {}
}

class _AlwaysGrantedPermissions extends StoragePermissionService {
  const _AlwaysGrantedPermissions();

  @override
  Future<bool> hasFolderAccess({String? folderPath}) async => true;

  @override
  Future<bool> requestFolderAccess() async => true;
}

class _FakeLocalFsService extends LocalFsService {
  _FakeLocalFsService(this.entries);

  final Map<String, FileEntry> entries;

  @override
  Future<Map<String, FileEntry>> scanDirectory(
    String rootPath, {
    List<String> ignorePatterns = const <String>[],
    bool Function(String relativePath)? shouldIgnore,
    void Function(String status)? onStatus,
  }) async {
    return Map<String, FileEntry>.from(entries);
  }

  @override
  Future<T> withReadableFile<T>(
    String rootPath,
    String relativePath,
    Future<T> Function(File file) action,
  ) async {
    return action(File(relativePath));
  }
}

class _UiFakeDriveService extends InMemoryDriveService {
  int uploadedCount = 0;

  @override
  Future<String> uploadNewFile({
    required File localFile,
    required String fileName,
    required String parentFolderId,
  }) async {
    uploadedCount++;
    final id = 'uploaded_$uploadedCount';
    nodes[id] = FakeDriveNode(
      id: id,
      name: fileName,
      parentId: parentFolderId,
      isDirectory: false,
      bytes: const <int>[1, 2, 3],
    );
    return id;
  }
}

void main() {
  testWidgets('Full 2-way Smart Sync preview and confirmation flow works in UI',
      (WidgetTester tester) async {
    final fakeAuth = _FakeAuthService();
    final fakeDrive = _UiFakeDriveService();
    final fakeLocalFs = _FakeLocalFsService(<String, FileEntry>{
      'notes.txt': const FileEntry(
        relativePath: 'notes.txt',
        isDirectory: false,
        size: 9,
        md5: 'abc123',
      ),
    });

    final controller = SyncController(
      settingsService: _InMemorySettingsService(),
      authService: fakeAuth,
      localFs: fakeLocalFs,
      baselineStore: _InMemoryBaselineStore(),
      permissionService: const _AlwaysGrantedPermissions(),
      driveServiceFactory: (_) => fakeDrive,
      enableAutoSyncScheduler: false,
    );

    await tester.pumpWidget(DriveSyncApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('DriveSync'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);

    // Sign in via UI
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('tester@example.com'), findsOneWidget);

    // Configure local & Drive folders
    await controller.setLocalFolder('/mock/sync_folder');
    await controller.selectDriveFolder(
      folderId: fakeDrive.rootId,
      folderName: 'My Drive / SyncBox',
    );
    await tester.pumpAndSettle();

    expect(find.text('My Drive / SyncBox'), findsOneWidget);

    // Tap Sync Now (2-Way) -> opens Smart Sync Preview
    await tester.scrollUntilVisible(find.text('Sync Now (2-Way)'), 200);
    await tester.tap(find.text('Sync Now (2-Way)'));
    await tester.pumpAndSettle();

    expect(find.text('Smart Sync Preview'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('Confirm Sync (1)'), findsOneWidget);

    // Confirm Sync -> executes and returns to HomeScreen with summary
    await tester.tap(find.text('Confirm Sync (1)'));
    await tester.pumpAndSettle();

    expect(fakeDrive.uploadedCount, 1);
    expect(controller.config.lastSyncSummary, 'Synced 1 change');
    await tester.scrollUntilVisible(find.text('Synced 1 change'), 200);
    expect(find.text('Synced 1 change'), findsOneWidget);
  });
}
