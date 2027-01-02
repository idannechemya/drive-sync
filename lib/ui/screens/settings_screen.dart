import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/sync_config.dart';
import '../../models/sync_plan.dart';
import '../../state/sync_controller.dart';

/// Settings for Browser OAuth credentials, Auto Sync, offline conflict
/// resolution, Drive delete behavior, and ignore patterns.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final SyncController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _clientIdCtrl;
  late final TextEditingController _clientSecretCtrl;
  late final TextEditingController _ignorePatternsCtrl;
  late bool _trashOnDriveDelete;
  late bool _autoSyncEnabled;
  late int _autoSyncInterval;
  late bool _autoSyncWifiOnly;
  late ConflictStrategy _conflictStrategy;
  bool _obscureSecret = true;
  bool _saving = false;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  List<int> get _intervalOptions =>
      _isAndroid ? const <int>[15, 30, 60] : const <int>[5, 15, 30, 60];

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.config;
    _clientIdCtrl = TextEditingController(text: cfg.desktopClientId);
    _clientSecretCtrl = TextEditingController(text: cfg.desktopClientSecret);
    _ignorePatternsCtrl =
        TextEditingController(text: cfg.ignorePatterns.join('\n'));
    _trashOnDriveDelete = cfg.trashOnDriveDelete;
    _autoSyncEnabled = cfg.autoSyncEnabled;
    _autoSyncInterval = _intervalOptions.contains(cfg.autoSyncIntervalMinutes)
        ? cfg.autoSyncIntervalMinutes
        : 15;
    _autoSyncWifiOnly = cfg.autoSyncWifiOnly;
    _conflictStrategy = cfg.conflictStrategy;
  }

  @override
  void dispose() {
    _clientIdCtrl.dispose();
    _clientSecretCtrl.dispose();
    _ignorePatternsCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final patterns = _ignorePatternsCtrl.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    await widget.controller.updateSettings(
      desktopClientId: _clientIdCtrl.text.trim(),
      desktopClientSecret: _clientSecretCtrl.text.trim(),
      trashOnDriveDelete: _trashOnDriveDelete,
      ignorePatterns: patterns,
      autoSyncEnabled: _autoSyncEnabled,
      autoSyncIntervalMinutes: _autoSyncInterval,
      autoSyncWifiOnly: _autoSyncWifiOnly,
      conflictStrategy: _conflictStrategy,
    );

    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
    Navigator.of(context).pop();
  }

  String _strategyLabel(ConflictStrategy strategy) {
    switch (strategy) {
      case ConflictStrategy.keepBoth:
        return 'Keep Both Copies (Recommended — zero data loss)';
      case ConflictStrategy.preferNewest:
        return 'Newest Modified File Wins';
      case ConflictStrategy.preferLocal:
        return 'Always Prefer Local File';
      case ConflictStrategy.preferRemote:
        return 'Always Prefer Google Drive File';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Google OAuth Credentials',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Both Windows and Android (including GrapheneOS) use the '
                        'same Google Cloud Desktop OAuth Client ID & Secret via '
                        'Browser Sign-In + saved refresh token. No Google Play '
                        'Services or SHA-1 fingerprint required.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _clientIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Google Desktop OAuth Client ID',
                          hintText: '123456789-xxxx.apps.googleusercontent.com',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _clientSecretCtrl,
                        obscureText: _obscureSecret,
                        decoration: InputDecoration(
                          labelText: 'Google Desktop OAuth Client Secret',
                          hintText: 'GOCSPX-...',
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscureSecret = !_obscureSecret),
                            icon: Icon(
                              _obscureSecret
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Auto Sync & Offline Conflicts',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Enable Automatic 3-Way Sync'),
                        subtitle: Text(
                          _isAndroid
                              ? 'Syncs automatically every $_autoSyncInterval min in the background and when opening DriveSync.'
                              : 'Watches your local folder for changes and polls Google Drive every $_autoSyncInterval min.',
                        ),
                        value: _autoSyncEnabled,
                        onChanged: (v) =>
                            setState(() => _autoSyncEnabled = v),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        initialValue: _autoSyncInterval,
                        decoration: const InputDecoration(
                          labelText: 'Sync check interval',
                        ),
                        items: _intervalOptions
                            .map(
                              (mins) => DropdownMenuItem<int>(
                                value: mins,
                                child: Text('Every $mins minutes'),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _autoSyncInterval = value);
                          }
                        },
                      ),
                      if (_isAndroid) ...[
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Background sync on Wi-Fi only'),
                          subtitle: const Text(
                            'Avoids using mobile data during background syncs.',
                          ),
                          value: _autoSyncWifiOnly,
                          onChanged: (v) =>
                              setState(() => _autoSyncWifiOnly = v),
                        ),
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<ConflictStrategy>(
                        initialValue: _conflictStrategy,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'When a file is edited offline on both devices',
                        ),
                        items: ConflictStrategy.values
                            .map(
                              (s) => DropdownMenuItem<ConflictStrategy>(
                                value: s,
                                child: Text(
                                  _strategyLabel(s),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _conflictStrategy = value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Drive Delete Behavior',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Move deleted Drive files to Trash'),
                        subtitle: const Text(
                          'Recommended: lets you recover deleted Drive files '
                          'from Google Drive Trash for 30 days.',
                        ),
                        value: _trashOnDriveDelete,
                        onChanged: (v) =>
                            setState(() => _trashOnDriveDelete = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Ignore Patterns',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              _ignorePatternsCtrl.text =
                                  SyncConfig.defaultIgnorePatterns.join('\n');
                            },
                            child: const Text('Reset defaults'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'One glob pattern per line (e.g. .DS_Store, Thumbs.db, '
                        '.obsidian/workspace.json, *.tmp). Ignored items are never synced.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _ignorePatternsCtrl,
                        maxLines: 6,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                        ),
                        decoration: const InputDecoration(
                          hintText: '.DS_Store\nThumbs.db\n*.tmp',
                        ),
                      ),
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
