import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/file_entry.dart';
import '../../models/sync_plan.dart';
import '../../models/sync_progress.dart';
import '../../state/sync_controller.dart';
import '../../utils/formatters.dart';
import '../theme/app_theme.dart';
import '../widgets/sync_progress_card.dart';
import 'drive_folder_picker.dart';
import 'settings_screen.dart';
import 'sync_preview_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});

  final SyncController controller;

  String get _platformLabel {
    if (kIsWeb) return 'Web';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return 'Device';
  }

  Future<void> _openSettings(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(controller: controller),
      ),
    );
  }

  Future<void> _pickDriveFolder(BuildContext context) async {
    final selected = await Navigator.of(context).push<DriveFolderItem>(
      MaterialPageRoute(
        builder: (_) => DriveFolderPickerScreen(controller: controller),
      ),
    );
    if (selected != null) {
      await controller.selectDriveFolder(
        folderId: selected.id,
        folderName: selected.name,
      );
    }
  }

  Future<void> _startPreviewAndSync(
    BuildContext context,
    SyncDirection direction,
  ) async {
    final plan = await controller.prepareSyncPlan(direction);
    if (plan == null || !context.mounted) return;

    final confirmed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SyncPreviewScreen(
          plan: plan,
          localFolderPath: controller.config.localFolderPath ?? '',
          driveFolderName: controller.config.driveFolderName ?? 'Google Drive',
          trashOnDriveDelete: controller.config.trashOnDriveDelete,
        ),
      ),
    );

    if (confirmed == true) {
      await controller.executePendingPlan();
    } else {
      controller.discardPendingPlan();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cfg = controller.config;
        final progress = controller.progress;

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppTheme.pushAccent, AppTheme.pullAccent],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.sync_rounded,
                    color: Colors.white,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'DriveSync',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _platformLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Settings',
                onPressed: progress.isBusy
                    ? null
                    : () => _openSettings(context),
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
          body: !controller.initialized
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        if (controller.errorBanner != null) ...[
                          _ErrorBanner(
                            message: controller.errorBanner!,
                            onDismiss: controller.clearError,
                          ),
                          const SizedBox(height: 14),
                        ],

                        // 1. Google Account card
                        _AccountCard(
                          controller: controller,
                          onOpenSettings: () => _openSettings(context),
                        ),
                        const SizedBox(height: 14),

                        // 2. Folder Pair card
                        _FolderPairCard(
                          controller: controller,
                          onPickDrive: () => _pickDriveFolder(context),
                        ),
                        const SizedBox(height: 14),

                        // 3. Auto Sync Quick Card
                        _AutoSyncCard(
                          controller: controller,
                          onOpenSettings: () => _openSettings(context),
                        ),
                        const SizedBox(height: 18),

                        // 4. Primary Smart 3-Way Sync + Force Push/Pull
                        _SyncActionDeck(
                          canSync: controller.canSync,
                          isBusy: progress.isBusy,
                          onSmartSync: () => _startPreviewAndSync(
                            context,
                            SyncDirection.bidirectional,
                          ),
                          onPush: () => _startPreviewAndSync(
                            context,
                            SyncDirection.push,
                          ),
                          onPull: () => _startPreviewAndSync(
                            context,
                            SyncDirection.pull,
                          ),
                        ),

                        // 5. Live Progress or Last Sync Summary
                        if (progress.phase != SyncPhase.idle) ...[
                          const SizedBox(height: 18),
                          SyncProgressCard(
                            progress: progress,
                            onCancel: controller.cancelActiveSync,
                          ),
                        ],

                        if (cfg.lastSyncAt != null) ...[
                          const SizedBox(height: 14),
                          Card(
                            child: ListTile(
                              leading: Icon(
                                Icons.history_rounded,
                                color: theme.colorScheme.primary,
                              ),
                              title: Text(
                                cfg.lastSyncSummary ?? 'Synced',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                'Last sync: ${formatTimestamp(cfg.lastSyncAt!)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppTheme.deleteColor.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.deleteColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.error_outline_rounded,
              color: AppTheme.deleteColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.deleteColor,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.controller,
    required this.onOpenSettings,
  });

  final SyncController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = controller.user;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    user != null
                        ? Icons.verified_user_rounded
                        : Icons.account_circle_outlined,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user != null
                            ? (user.displayName ?? user.email)
                            : 'Google Drive Account',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        user != null
                            ? user.email
                            : 'Browser Sign-In with saved refresh token (works offline & in background).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (user != null)
                  OutlinedButton(
                    onPressed: controller.authBusy || controller.progress.isBusy
                        ? null
                        : controller.signOut,
                    child: const Text('Sign out'),
                  )
                else
                  FilledButton.icon(
                    onPressed: controller.authBusy ? null : controller.signIn,
                    icon: controller.authBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.login_rounded, size: 18),
                    label: const Text('Sign in'),
                  ),
              ],
            ),
            if (user == null && controller.needsOAuthConfig) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.key_outlined,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'First time on this device? Enter your Google Desktop OAuth Client ID & Secret in Settings.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: onOpenSettings,
                      child: const Text('Configure'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AutoSyncCard extends StatelessWidget {
  const _AutoSyncCard({
    required this.controller,
    required this.onOpenSettings,
  });

  final SyncController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = controller.config;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final interval = isAndroid && cfg.autoSyncIntervalMinutes < 15
        ? 15
        : cfg.autoSyncIntervalMinutes;

    final statusSubtitle = cfg.autoSyncEnabled
        ? (controller.autoSyncNote ??
            (isAndroid
                ? 'Active • Every ${interval}m${cfg.autoSyncWifiOnly ? ' (Wi-Fi)' : ''} + on app open'
                : 'Active • Watching folder + Drive check every ${interval}m'))
        : 'Off • Sync manually or enable background 3-way auto sync';

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (cfg.autoSyncEnabled
                        ? AppTheme.addColor
                        : theme.colorScheme.onSurfaceVariant)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                cfg.autoSyncEnabled
                    ? Icons.autorenew_rounded
                    : Icons.sync_disabled_rounded,
                size: 20,
                color: cfg.autoSyncEnabled
                    ? AppTheme.addColor
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onOpenSettings,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Auto Sync & Conflict Protection',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusSubtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
            Switch(
              value: cfg.autoSyncEnabled,
              onChanged: controller.progress.isBusy
                  ? null
                  : (v) => controller.toggleAutoSync(v),
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderPairCard extends StatelessWidget {
  const _FolderPairCard({
    required this.controller,
    required this.onPickDrive,
  });

  final SyncController controller;
  final VoidCallback onPickDrive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = controller.config;
    final busy = controller.progress.isBusy;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sync Pair',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            _FolderEndpointRow(
              icon: Icons.folder_rounded,
              iconColor: AppTheme.pushAccent,
              label: 'Local Folder',
              value: cfg.hasLocalFolder
                  ? cfg.localFolderDisplayName
                  : 'Not selected yet',
              isPlaceholder: !cfg.hasLocalFolder,
              buttonLabel: cfg.hasLocalFolder ? 'Change' : 'Pick Folder',
              onPressed: busy ? null : controller.pickLocalFolder,
            ),
            if (cfg.hasLocalFolder && !controller.hasStoragePermission) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(
                    Icons.folder_open_rounded,
                    size: 16,
                    color: AppTheme.updateColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Tap Change to select this folder with Android\'s folder picker (no special permissions needed).',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppTheme.updateColor,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : controller.pickLocalFolder,
                    child: const Text('Select'),
                  ),
                ],
              ),
            ],
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  const Expanded(child: Divider()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.swap_vert_rounded,
                          size: 18,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '3-Way Smart Sync + Conflict Guard',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
            ),
            _FolderEndpointRow(
              icon: Icons.add_to_drive_rounded,
              iconColor: AppTheme.pullAccent,
              label: 'Google Drive Folder',
              value: cfg.hasDriveFolder
                  ? (cfg.driveFolderName ?? cfg.driveFolderId!)
                  : 'Not selected yet',
              isPlaceholder: !cfg.hasDriveFolder,
              buttonLabel: cfg.hasDriveFolder ? 'Change' : 'Browse Drive',
              onPressed: (!controller.isSignedIn || busy) ? null : onPickDrive,
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderEndpointRow extends StatelessWidget {
  const _FolderEndpointRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.isPlaceholder,
    required this.buttonLabel,
    required this.onPressed,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final bool isPlaceholder;
  final String buttonLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: isPlaceholder ? FontWeight.w400 : FontWeight.w600,
                  color: isPlaceholder
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.onSurface,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton(
          onPressed: onPressed,
          child: Text(buttonLabel),
        ),
      ],
    );
  }
}

class _SyncActionDeck extends StatelessWidget {
  const _SyncActionDeck({
    required this.canSync,
    required this.isBusy,
    required this.onSmartSync,
    required this.onPush,
    required this.onPull,
  });

  final bool canSync;
  final bool isBusy;
  final VoidCallback onSmartSync;
  final VoidCallback onPush;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) {
    final enabled = canSync && !isBusy;
    return Column(
      children: [
        // Primary hero button: Smart 3-Way Sync
        _ActionButtonCard(
          title: 'Sync Now (2-Way)',
          subtitle: 'Merges offline edits safely & keeps conflict copies',
          icon: Icons.sync_rounded,
          color: const Color(0xFF4F46E5),
          enabled: enabled,
          onTap: onSmartSync,
        ),
        const SizedBox(height: 12),
        // Secondary force mirror controls
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  foregroundColor: AppTheme.pushAccent,
                ),
                onPressed: enabled ? onPush : null,
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('Push to Drive'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  foregroundColor: AppTheme.pullAccent,
                ),
                onPressed: enabled ? onPull : null,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('Pull from Drive'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ActionButtonCard extends StatelessWidget {
  const _ActionButtonCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveColor = enabled ? color : theme.disabledColor;

    return Material(
      color: enabled
          ? color.withValues(alpha: 0.1)
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: enabled
                  ? color.withValues(alpha: 0.35)
                  : theme.dividerColor.withValues(alpha: 0.3),
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: effectiveColor,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: Colors.white, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: enabled
                            ? theme.colorScheme.onSurface
                            : theme.disabledColor,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: enabled
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.disabledColor,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 16,
                color: effectiveColor,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
