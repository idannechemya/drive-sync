import 'sync_baseline.dart';
import 'sync_plan.dart';

enum SyncPhase {
  idle,
  scanningLocal,
  scanningDrive,
  diffing,
  executing,
  completed,
  cancelled,
  failed,
}

class SyncLogEntry {
  SyncLogEntry({
    required this.timestamp,
    required this.message,
    this.isError = false,
  });

  final DateTime timestamp;
  final String message;
  final bool isError;
}

class SyncProgress {
  const SyncProgress({
    this.phase = SyncPhase.idle,
    this.direction,
    this.statusMessage = '',
    this.currentPath,
    this.completedActions = 0,
    this.totalActions = 0,
    this.transferredBytes = 0,
    this.totalBytes = 0,
    this.errors = const <String>[],
    this.logs = const <SyncLogEntry>[],
  });

  final SyncPhase phase;
  final SyncDirection? direction;
  final String statusMessage;
  final String? currentPath;
  final int completedActions;
  final int totalActions;
  final int transferredBytes;
  final int totalBytes;
  final List<String> errors;
  final List<SyncLogEntry> logs;

  bool get isBusy =>
      phase == SyncPhase.scanningLocal ||
      phase == SyncPhase.scanningDrive ||
      phase == SyncPhase.diffing ||
      phase == SyncPhase.executing;

  double? get fraction {
    if (phase != SyncPhase.executing || totalActions <= 0) return null;
    if (totalBytes > 0) {
      return (transferredBytes / totalBytes).clamp(0.0, 1.0);
    }
    return (completedActions / totalActions).clamp(0.0, 1.0);
  }

  SyncProgress copyWith({
    SyncPhase? phase,
    SyncDirection? direction,
    String? statusMessage,
    String? currentPath,
    bool clearCurrentPath = false,
    int? completedActions,
    int? totalActions,
    int? transferredBytes,
    int? totalBytes,
    List<String>? errors,
    List<SyncLogEntry>? logs,
  }) {
    return SyncProgress(
      phase: phase ?? this.phase,
      direction: direction ?? this.direction,
      statusMessage: statusMessage ?? this.statusMessage,
      currentPath: clearCurrentPath ? null : (currentPath ?? this.currentPath),
      completedActions: completedActions ?? this.completedActions,
      totalActions: totalActions ?? this.totalActions,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      errors: errors ?? this.errors,
      logs: logs ?? this.logs,
    );
  }
}

class SyncResult {
  const SyncResult({
    required this.direction,
    required this.succeededActions,
    required this.failedActions,
    required this.conflictsResolved,
    required this.totalBytesTransferred,
    required this.cancelled,
    required this.errors,
    required this.duration,
    this.updatedBaseline,
  });

  final SyncDirection direction;
  final int succeededActions;
  final int failedActions;
  final int conflictsResolved;
  final int totalBytesTransferred;
  final bool cancelled;
  final List<String> errors;
  final Duration duration;
  final SyncBaseline? updatedBaseline;

  bool get isSuccess => !cancelled && errors.isEmpty;

  String toSummaryString() {
    final verb = switch (direction) {
      SyncDirection.push => 'Pushed',
      SyncDirection.pull => 'Pulled',
      SyncDirection.bidirectional => 'Synced',
    };
    if (cancelled) {
      return '$verb cancelled after $succeededActions changes';
    }
    if (errors.isNotEmpty) {
      return '$verb with ${errors.length} error(s) ($succeededActions completed)';
    }
    if (succeededActions == 0) {
      return 'Already in sync';
    }
    final conflictSuffix = conflictsResolved > 0
        ? ' ($conflictsResolved conflict${conflictsResolved == 1 ? '' : 's'} kept)'
        : '';
    return '$verb $succeededActions change${succeededActions == 1 ? '' : 's'}$conflictSuffix';
  }
}
