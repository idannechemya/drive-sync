import 'package:material_ui/material_ui.dart';

import '../../models/sync_plan.dart';
import '../../utils/formatters.dart';
import '../theme/app_theme.dart';
import '../widgets/diff_item_tile.dart';

enum _DiffFilter { all, add, update, delete }

/// Full mirror diff preview shown before any Push or Pull writes happen.
class SyncPreviewScreen extends StatefulWidget {
  const SyncPreviewScreen({
    super.key,
    required this.plan,
    required this.localFolderPath,
    required this.driveFolderName,
    required this.trashOnDriveDelete,
  });

  final SyncPlan plan;
  final String localFolderPath;
  final String driveFolderName;
  final bool trashOnDriveDelete;

  @override
  State<SyncPreviewScreen> createState() => _SyncPreviewScreenState();
}

class _SyncPreviewScreenState extends State<SyncPreviewScreen> {
  _DiffFilter _filter = _DiffFilter.all;

  List<SyncAction> get _filteredActions {
    switch (_filter) {
      case _DiffFilter.all:
        return widget.plan.actions;
      case _DiffFilter.add:
        return widget.plan.actions
            .where((a) =>
                a.type == SyncActionType.addFile ||
                a.type == SyncActionType.createDir)
            .toList();
      case _DiffFilter.update:
        return widget.plan.actions
            .where((a) => a.type == SyncActionType.updateFile)
            .toList();
      case _DiffFilter.delete:
        return widget.plan.actions.where((a) => a.isDeletion).toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final theme = Theme.of(context);
    final isPush = plan.direction == SyncDirection.push;
    final accent = isPush ? AppTheme.pushAccent : AppTheme.pullAccent;
    final filtered = _filteredActions;

    return Scaffold(
      appBar: AppBar(
        title: Text(isPush ? 'Push Preview' : 'Pull Preview'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            children: [
              // Direction & summary header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isPush
                                        ? Icons.cloud_upload_rounded
                                        : Icons.cloud_download_rounded,
                                    size: 16,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    isPush
                                        ? 'LOCAL → GOOGLE DRIVE'
                                        : 'GOOGLE DRIVE → LOCAL',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            if (plan.totalTransferBytes > 0)
                              Text(
                                formatBytes(plan.totalTransferBytes),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          isPush
                              ? 'Google Drive ("${widget.driveFolderName}") will be mirrored to match your local folder.'
                              : 'Your local folder will be mirrored to match Google Drive ("${widget.driveFolderName}").',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _StatChip(
                              label:
                                  '+${plan.addCount} ${isPush ? 'upload' : 'download'}',
                              color: AppTheme.addColor,
                            ),
                            _StatChip(
                              label: '~${plan.updateCount} update',
                              color: AppTheme.updateColor,
                            ),
                            _StatChip(
                              label: '-${plan.totalDeleteCount} delete',
                              color: AppTheme.deleteColor,
                            ),
                            _StatChip(
                              label: '=${plan.unchangedFileCount} unchanged',
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (plan.totalDeleteCount > 0) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                size: 17,
                                color: AppTheme.deleteColor,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  isPush
                                      ? (widget.trashOnDriveDelete
                                          ? '${plan.totalDeleteCount} item(s) on Drive will be moved to Google Drive Trash.'
                                          : '${plan.totalDeleteCount} item(s) on Drive will be permanently deleted.')
                                      : '${plan.totalDeleteCount} local item(s) not on Drive will be permanently deleted from disk.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: AppTheme.deleteColor,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              if (plan.warnings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Card(
                    color: AppTheme.updateColor.withValues(alpha: 0.1),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Skipped items (${plan.warnings.length})',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: AppTheme.updateColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          ...plan.warnings.take(5).map(
                                (w) => Text(
                                  '• $w',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                          if (plan.warnings.length > 5)
                            Text(
                              '...and ${plan.warnings.length - 5} more',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),

              if (!plan.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<_DiffFilter>(
                      selected: <_DiffFilter>{_filter},
                      onSelectionChanged: (selection) {
                        setState(() => _filter = selection.first);
                      },
                      segments: [
                        ButtonSegment(
                          value: _DiffFilter.all,
                          label: Text('All (${plan.actions.length})'),
                        ),
                        ButtonSegment(
                          value: _DiffFilter.add,
                          label: Text(
                            'Add (${plan.addCount + plan.createDirCount})',
                          ),
                        ),
                        ButtonSegment(
                          value: _DiffFilter.update,
                          label: Text('Update (${plan.updateCount})'),
                        ),
                        ButtonSegment(
                          value: _DiffFilter.delete,
                          label: Text('Delete (${plan.totalDeleteCount})'),
                        ),
                      ],
                    ),
                  ),
                ),

              Expanded(
                child: plan.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.verified_rounded,
                              size: 56,
                              color: AppTheme.addColor,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Already in sync!',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${plan.unchangedFileCount} file(s) match by size & MD5 checksum.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    : filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No changes in this filter.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, indent: 56),
                            itemBuilder: (context, index) => DiffItemTile(
                              action: filtered[index],
                              direction: plan.direction,
                            ),
                          ),
              ),

              SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: theme.dividerColor.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(false),
                          child: Text(plan.isEmpty ? 'Close' : 'Cancel'),
                        ),
                      ),
                      if (!plan.isEmpty) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: plan.totalDeleteCount > 0
                                  ? AppTheme.deleteColor
                                  : accent,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: () => Navigator.of(context).pop(true),
                            icon: Icon(
                              isPush
                                  ? Icons.cloud_upload_rounded
                                  : Icons.cloud_download_rounded,
                            ),
                            label: Text(
                              isPush
                                  ? 'Confirm Push (${plan.actions.length})'
                                  : 'Confirm Pull (${plan.actions.length})',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
