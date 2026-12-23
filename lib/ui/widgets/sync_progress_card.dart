import 'package:material_ui/material_ui.dart';

import '../../models/sync_plan.dart';
import '../../models/sync_progress.dart';
import '../../utils/formatters.dart';
import '../theme/app_theme.dart';

class SyncProgressCard extends StatefulWidget {
  const SyncProgressCard({
    super.key,
    required this.progress,
    required this.onCancel,
  });

  final SyncProgress progress;
  final VoidCallback onCancel;

  @override
  State<SyncProgressCard> createState() => _SyncProgressCardState();
}

class _SyncProgressCardState extends State<SyncProgressCard> {
  bool _showLogs = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.progress;
    final theme = Theme.of(context);
    final accent = p.direction == SyncDirection.pull
        ? AppTheme.pullAccent
        : AppTheme.pushAccent;

    final statusColor = switch (p.phase) {
      SyncPhase.completed => AppTheme.addColor,
      SyncPhase.failed => AppTheme.deleteColor,
      SyncPhase.cancelled => AppTheme.updateColor,
      _ => accent,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (p.isBusy)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: statusColor,
                    ),
                  )
                else
                  Icon(
                    p.phase == SyncPhase.completed
                        ? Icons.check_circle_rounded
                        : p.phase == SyncPhase.cancelled
                            ? Icons.cancel_outlined
                            : Icons.error_outline_rounded,
                    size: 20,
                    color: statusColor,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    p.statusMessage.isEmpty ? 'Working...' : p.statusMessage,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (p.phase == SyncPhase.executing)
                  TextButton.icon(
                    onPressed: widget.onCancel,
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: const Text('Cancel'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.deleteColor,
                    ),
                  ),
              ],
            ),
            if (p.currentPath != null && p.isBusy) ...[
              const SizedBox(height: 6),
              Text(
                p.currentPath!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (p.isBusy) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: p.fraction,
                  minHeight: 7,
                  color: statusColor,
                ),
              ),
            ],
            if (p.totalActions > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${p.completedActions} / ${p.totalActions} actions',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (p.totalBytes > 0)
                    Text(
                      '${formatBytes(p.transferredBytes)} / ${formatBytes(p.totalBytes)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
            if (p.logs.isNotEmpty) ...[
              const SizedBox(height: 8),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _showLogs = !_showLogs),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _showLogs
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _showLogs
                            ? 'Hide activity log (${p.logs.length})'
                            : 'Show activity log (${p.logs.length})',
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showLogs)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  constraints: const BoxConstraints(maxHeight: 200),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(10),
                    itemCount: p.logs.length,
                    itemBuilder: (context, index) {
                      final entry = p.logs[p.logs.length - 1 - index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          entry.message,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: entry.isError
                                ? AppTheme.deleteColor
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
