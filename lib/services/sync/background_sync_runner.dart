import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/platform_auth_factory.dart';
import '../drive/google_drive_service.dart';
import '../local/ignore_matcher.dart';
import '../local/local_fs_service.dart';
import '../local/permission_service.dart';
import '../settings_service.dart';
import 'baseline_store.dart';
import 'sync_executor.dart';
import 'three_way_diff_engine.dart';

const String kBackgroundSyncUniqueName = 'drivesync_periodic_auto_sync';
const String kBackgroundSyncTaskName = 'drivesync_auto_sync_task';

/// Top-level entry point invoked by Android WorkManager in a headless isolate.
@pragma('vm:entry-point')
void driveSyncBackgroundDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await runHeadlessThreeWaySync();
      return true;
    } catch (_) {
      // Return true so WorkManager doesn't aggressively spin battery on offline
      // intervals; the next scheduled periodic run will pick up cleanly.
      return true;
    }
  });
}

/// Runs a complete, non-interactive 3-way sync with offline conflict handling.
Future<void> runHeadlessThreeWaySync() async {
  final settings = SettingsService();
  final config = await settings.load();
  if (!config.autoSyncEnabled || !config.isReadyToSync) return;

  final permService = const StoragePermissionService();
  final hasAccess = await permService.hasFolderAccess(
    folderPath: config.localFolderPath,
  );
  if (!hasAccess) return;

  final auth = createPlatformAuthService(
    desktopClientId: config.desktopClientId,
    desktopClientSecret: config.desktopClientSecret,
  );
  final user = await auth.restoreSession();
  if (user == null) return;

  final drive = GoogleDriveService(
    authenticatedClient: auth.createAuthenticatedClient(),
  );
  const localFs = LocalFsService();
  const baselineStore = BaselineStore();
  const diffEngine = ThreeWayDiffEngine();
  final matcher = IgnoreMatcher(config.ignorePatterns);

  try {
    final baseline = await baselineStore.load(
      localRoot: config.localFolderPath!,
      driveFolderId: config.driveFolderId!,
    );

    final localEntries = await localFs.scanDirectory(
      config.localFolderPath!,
      ignorePatterns: config.ignorePatterns,
      shouldIgnore: matcher.shouldIgnore,
    );

    final remoteScan = await drive.listTree(
      config.driveFolderId!,
      shouldIgnore: matcher.shouldIgnore,
    );

    final plan = diffEngine.computeSyncPlan(
      baseline: baseline,
      localEntries: localEntries,
      remoteEntries: remoteScan.entries,
      strategy: config.conflictStrategy,
      deviceTag: Platform.isAndroid ? 'android' : 'windows',
      warnings: remoteScan.warnings,
    );

    if (plan.isEmpty) {
      // Still refresh baseline if this was the first converged run.
      if (baseline.isEmpty && localEntries.isNotEmpty) {
        final executor = SyncExecutor(localFs: localFs, driveService: drive);
        final res = await executor.execute(
          plan: plan,
          localRootPath: config.localFolderPath!,
          driveRootFolderId: config.driveFolderId!,
          remoteEntries: remoteScan.entries,
          localEntries: localEntries,
          previousBaseline: baseline,
          trashOnDriveDelete: config.trashOnDriveDelete,
        );
        if (res.updatedBaseline != null) {
          await baselineStore.save(res.updatedBaseline!);
        }
      }
      return;
    }

    final executor = SyncExecutor(localFs: localFs, driveService: drive);
    final result = await executor.execute(
      plan: plan,
      localRootPath: config.localFolderPath!,
      driveRootFolderId: config.driveFolderId!,
      remoteEntries: remoteScan.entries,
      localEntries: localEntries,
      previousBaseline: baseline,
      trashOnDriveDelete: config.trashOnDriveDelete,
    );

    if (result.updatedBaseline != null) {
      await baselineStore.save(result.updatedBaseline!);
    }

    await settings.save(
      config.copyWith(
        lastSyncAt: DateTime.now(),
        lastSyncSummary: 'Auto: ${result.toSummaryString()}',
      ),
    );
  } finally {
    drive.dispose();
  }
}
