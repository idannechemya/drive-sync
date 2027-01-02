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
      SyncActionType.createLocalDir => (
          'DIR ↓',
          AppTheme.pullAccent,
          Icons.create_new_folder_outlined,
        ),
      SyncActionType.createRemoteDir => (
          'DIR ↑',
          AppTheme.pushAccent,
          Icons.create_new_folder_outlined,
        ),
      SyncActionType.addFile => (
          isPush ? 'UPLOAD' : 'DOWNLOAD',
          AppTheme.addColor,
          isPush ? Icons.cloud_upload_outlined : Icons.cloud_download_outlined,
        ),
      SyncActionType.uploadNewFile => (
          'UPLOAD ↑',
          AppTheme.pushAccent,
          Icons.cloud_upload_outlined,
        ),
      SyncActionType.downloadNewFile => (
          'DOWNLOAD ↓',
          AppTheme.pullAccent,
          Icons.cloud_download_outlined,
        ),
      SyncActionType.updateFile => (
          isPush ? 'UPDATE' : 'OVERWRITE',
          AppTheme.updateColor,
          Icons.sync_alt_rounded,
        ),
      SyncActionType.uploadUpdateFile => (
          action.isConflict ? 'CONFLICT ↑' : 'UPDATE ↑',
          action.isConflict ? const Color(0xFF9333EA) : AppTheme.updateColor,
          action.isConflict ? Icons.call_split_rounded : Icons.cloud_upload_outlined,
        ),
      SyncActionType.downloadUpdateFile => (
          action.isConflict ? 'CONFLICT ↓' : 'UPDATE ↓',
          action.isConflict ? const Color(0xFF9333EA) : AppTheme.updateColor,
          action.isConflict ? Icons.call_split_rounded : Icons.cloud_download_outlined,
        ),
      SyncActionType.resolveConflictKeepBoth => (
          'KEEP BOTH',
          const Color(0xFF9333EA),
          Icons.call_split_rounded,
        ),
      SyncActionType.deleteFile => (
          'DELETE',
          AppTheme.deleteColor,
          Icons.delete_outline_rounded,
        ),
      SyncActionType.deleteLocalFile => (
          'DEL LOCAL',
          AppTheme.deleteColor,
          Icons.delete_outline_rounded,
        ),
      SyncActionType.deleteRemoteFile => (
          'DEL DRIVE',
          AppTheme.deleteColor,
          Icons.delete_outline_rounded,
        ),
      SyncActionType.deleteDir ||
      SyncActionType.deleteLocalDir ||
      SyncActionType.deleteRemoteDir => (
          'DEL DIR',
          AppTheme.deleteColor,
          Icons.folder_delete_outlined,
        ),
    };

    String? subtitle;
    if (action.type == SyncActionType.resolveConflictKeepBoth &&
        action.conflictCopyPath != null) {
      subtitle = 'Local copy saved as: ${action.conflictCopyPath}';
    } else if (action.isConflict &&
        action.conflictKind == ConflictKind.localModifiedRemoteDeleted) {
      subtitle = 'Edited offline while deleted on Drive — preserving local file';
    } else if (action.isConflict &&
        action.conflictKind == ConflictKind.remoteModifiedLocalDeleted) {
      subtitle = 'Edited on Drive while deleted locally — restoring Drive file';
    } else if ((action.type == SyncActionType.addFile ||
            action.type == SyncActionType.uploadNewFile ||
            action.type == SyncActionType.downloadNewFile) &&
        action.sourceEntry != null) {
      subtitle = formatBytes(action.sourceEntry!.size);
    } else if ((action.type == SyncActionType.updateFile ||
            action.type == SyncActionType.uploadUpdateFile ||
            action.type == SyncActionType.downloadUpdateFile) &&
        action.sourceEntry != null &&
        action.targetEntry != null) {
      subtitle =
          '${formatBytes(action.targetEntry!.size)} → ${formatBytes(action.sourceEntry!.size)}';
    } else if (action.isDeletion && action.targetEntry != null) {
      subtitle = formatBytes(action.targetEntry!.size);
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
      subtitle: subtitle != null
          ? Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: action.isConflict
                    ? const Color(0xFF9333EA)
                    : theme.colorScheme.onSurfaceVariant,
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
