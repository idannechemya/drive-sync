import 'package:material_ui/material_ui.dart';

import '../../models/sync_config.dart';
import '../../state/sync_controller.dart';

/// Settings for Google OAuth credentials, Drive delete behavior, and ignore patterns.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final SyncController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _desktopClientIdCtrl;
  late final TextEditingController _desktopClientSecretCtrl;
  late final TextEditingController _androidServerIdCtrl;
  late final TextEditingController _ignorePatternsCtrl;
  late bool _trashOnDriveDelete;
  bool _obscureSecret = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.config;
    _desktopClientIdCtrl = TextEditingController(text: cfg.desktopClientId);
    _desktopClientSecretCtrl =
        TextEditingController(text: cfg.desktopClientSecret);
    _androidServerIdCtrl =
        TextEditingController(text: cfg.androidServerClientId);
    _ignorePatternsCtrl =
        TextEditingController(text: cfg.ignorePatterns.join('\n'));
    _trashOnDriveDelete = cfg.trashOnDriveDelete;
  }

  @override
  void dispose() {
    _desktopClientIdCtrl.dispose();
    _desktopClientSecretCtrl.dispose();
    _androidServerIdCtrl.dispose();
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
      desktopClientId: _desktopClientIdCtrl.text.trim(),
      desktopClientSecret: _desktopClientSecretCtrl.text.trim(),
      androidServerClientId: _androidServerIdCtrl.text.trim(),
      trashOnDriveDelete: _trashOnDriveDelete,
      ignorePatterns: patterns,
    );

    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
    Navigator.of(context).pop();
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
                        'Windows uses a Google Cloud Desktop OAuth Client ID & Secret '
                        '(loopback PKCE). Android uses your Android OAuth Client ID '
                        '(matched by package name & SHA-1) and optionally a Web Client ID.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _desktopClientIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Windows Desktop OAuth Client ID',
                          hintText: '123456789-xxxx.apps.googleusercontent.com',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _desktopClientSecretCtrl,
                        obscureText: _obscureSecret,
                        decoration: InputDecoration(
                          labelText: 'Windows Desktop OAuth Client Secret',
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
                      const SizedBox(height: 12),
                      TextField(
                        controller: _androidServerIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Android Web Server Client ID (optional)',
                          hintText: 'Optional Web OAuth Client ID for Credential Manager',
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
                        'Mirror Delete Behavior',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Move deleted Drive files to Trash'),
                        subtitle: const Text(
                          'Recommended: lets you recover accidentally pushed deletions '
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
                        'One glob pattern per line (e.g. .DS_Store, Thumbs.db, *.tmp, .git). '
                        'Ignored items are never uploaded, downloaded, or deleted.',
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
