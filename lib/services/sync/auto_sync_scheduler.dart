import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:workmanager/workmanager.dart';

import '../../models/sync_config.dart';
import '../local/ignore_matcher.dart';
import 'background_sync_runner.dart';

/// Coordinates automatic 3-way background sync on both Windows (debounced live
/// filesystem watcher + periodic poll timer) and Android (WorkManager periodic
/// background task + foreground timer).
class AutoSyncScheduler {
  AutoSyncScheduler({
    required this.onTriggerAutoSync,
    this.enablePlatformWorkmanager = true,
  });

  final Future<void> Function({required String reason}) onTriggerAutoSync;
  final bool enablePlatformWorkmanager;

  StreamSubscription<FileSystemEvent>? _watcherSub;
  Timer? _debounceTimer;
  Timer? _periodicTimer;
  bool _paused = false;

  /// Temporarily pauses local watcher events while DriveSync itself is writing
  /// files so downloads never re-trigger an infinite sync loop.
  void setPaused(bool paused) {
    _paused = paused;
    if (paused) {
      _debounceTimer?.cancel();
    }
  }

  Future<void> configure(SyncConfig config, {required bool isSignedIn}) async {
    await stopAll(cancelAndroidWorkmanager: !config.autoSyncEnabled);

    if (!config.autoSyncEnabled || !isSignedIn || !config.isReadyToSync) {
      if (enablePlatformWorkmanager && !kIsWeb && Platform.isAndroid) {
        try {
          await Workmanager().cancelByUniqueName(kBackgroundSyncUniqueName);
        } catch (_) {}
      }
      return;
    }

    final intervalMinutes = config.autoSyncIntervalMinutes.clamp(1, 1440);

    // 1. Android: schedule OS-level WorkManager periodic background sync.
    if (enablePlatformWorkmanager && !kIsWeb && Platform.isAndroid) {
      final androidMinutes = intervalMinutes < 15 ? 15 : intervalMinutes;
      try {
        await Workmanager().registerPeriodicTask(
          kBackgroundSyncUniqueName,
          kBackgroundSyncTaskName,
          frequency: Duration(minutes: androidMinutes),
          constraints: Constraints(
            networkType: config.autoSyncWifiOnly
                ? NetworkType.unmetered
                : NetworkType.connected,
          ),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        );
      } catch (_) {
        // Ignore if WorkManager isn't initialized in tests.
      }
    }

    // 2. Desktop (Windows/Linux/macOS): live recursive local folder watcher.
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
        config.hasLocalFolder) {
      _startDesktopWatcher(
        config.localFolderPath!,
        IgnoreMatcher(config.ignorePatterns),
      );
    }

    // 3. In-app periodic polling timer (checks Drive for remote changes).
    _periodicTimer = Timer.periodic(
      Duration(minutes: intervalMinutes),
      (_) {
        if (!_paused) {
          onTriggerAutoSync(reason: 'scheduled');
        }
      },
    );
  }

  void _startDesktopWatcher(String localRoot, IgnoreMatcher matcher) {
    try {
      final dir = Directory(localRoot);
      if (!dir.existsSync()) return;
      final normalizedRoot = p.normalize(dir.path);

      _watcherSub = dir.watch(recursive: true).listen(
        (event) {
          if (_paused) return;
          final relNative = p.relative(event.path, from: normalizedRoot);
          final relPosix = p.posix.joinAll(p.split(relNative));
          if (relPosix.isEmpty ||
              relPosix == '.' ||
              matcher.shouldIgnore(relPosix)) {
            return;
          }
          // Debounce rapid bursts of saves (e.g. Obsidian editing).
          _debounceTimer?.cancel();
          _debounceTimer = Timer(const Duration(seconds: 5), () {
            if (!_paused) {
              onTriggerAutoSync(reason: 'local change');
            }
          });
        },
        onError: (_) {
          // Ignore transient watcher errors on removable drives.
        },
      );
    } catch (_) {
      // Watcher is best-effort; periodic timer still runs.
    }
  }

  Future<void> stopAll({bool cancelAndroidWorkmanager = false}) async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _periodicTimer?.cancel();
    _periodicTimer = null;
    await _watcherSub?.cancel();
    _watcherSub = null;

    if (cancelAndroidWorkmanager &&
        enablePlatformWorkmanager &&
        !kIsWeb &&
        Platform.isAndroid) {
      try {
        await Workmanager().cancelByUniqueName(kBackgroundSyncUniqueName);
      } catch (_) {}
    }
  }

  void dispose() {
    _debounceTimer?.cancel();
    _periodicTimer?.cancel();
    _watcherSub?.cancel();
  }
}
