import 'package:material_ui/material_ui.dart';

import '../../models/sync_plan.dart';
import '../../utils/formatters.dart';
import '../theme/app_theme.dart';

class DiffItemTile extends StatelessWidget {
  const DiffItemTile({
    super.key,
    required this.action,
    required this.direction,
  });

  final SyncAction action;
  final SyncDirection direction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPush = direction == SyncDirection.push;

    final (label, color, icon) = switch (action.type) {
      SyncActionType.createDir => (
          'NEW DIR',
          AppTheme.addColor,
          Icons.create_new_folder_outlined,
        ),
      SyncActionType.addFile => (
          isPush ? 'UPLOAD' : 'DOWNLOAD',
          AppTheme.addColor,
          isPush ? Icons.cloud_upload_outlined : Icons.cloud_download_outlined,
        ),
      SyncActionType.updateFile => (
          isPush ? 'UPDATE' : 'OVERWRITE',
          AppTheme.updateColor,
          Icons.sync_alt_rounded,
        ),
      SyncActionType.deleteFile => (
          'DELETE',
          AppTheme.deleteColor,
          Icons.delete_outline_rounded,
        ),
      SyncActionType.deleteDir => (
          'DEL DIR',
          AppTheme.deleteColor,
          Icons.folder_delete_outlined,
        ),
    };

    String? sizeSubtitle;
    if (action.type == SyncActionType.addFile && action.sourceEntry != null) {
      sizeSubtitle = formatBytes(action.sourceEntry!.size);
    } else if (action.type == SyncActionType.updateFile &&
        action.sourceEntry != null &&
        action.targetEntry != null) {
      sizeSubtitle =
          '${formatBytes(action.targetEntry!.size)} → ${formatBytes(action.sourceEntry!.size)}';
    } else if (action.type == SyncActionType.deleteFile &&
        action.targetEntry != null) {
      sizeSubtitle = formatBytes(action.targetEntry!.size);
    }

    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: color),
      ),
      title: Text(
        action.relativePath,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontFamily: 'monospace',
          fontSize: 13,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: sizeSubtitle != null
          ? Text(
              sizeSubtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: color,
          ),
        ),
      ),
    );
  }
}
