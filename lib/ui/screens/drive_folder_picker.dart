import 'package:material_ui/material_ui.dart';

import '../../models/file_entry.dart';
import '../../state/sync_controller.dart';

class _BreadcrumbNode {
  const _BreadcrumbNode({required this.id, required this.name});
  final String id;
  final String name;
}

/// Interactive browser for selecting or creating a visible folder inside My Drive.
class DriveFolderPickerScreen extends StatefulWidget {
  const DriveFolderPickerScreen({super.key, required this.controller});

  final SyncController controller;

  @override
  State<DriveFolderPickerScreen> createState() =>
      _DriveFolderPickerScreenState();
}

class _DriveFolderPickerScreenState extends State<DriveFolderPickerScreen> {
  final List<_BreadcrumbNode> _stack = <_BreadcrumbNode>[
    const _BreadcrumbNode(id: 'root', name: 'My Drive'),
  ];

  List<DriveFolderItem> _folders = const <DriveFolderItem>[];
  bool _loading = true;
  String? _error;

  _BreadcrumbNode get _current => _stack.last;

  String get _currentPathLabel => _stack.map((n) => n.name).join(' / ');

  @override
  void initState() {
    super.initState();
    _loadCurrentFolder();
  }

  Future<void> _loadCurrentFolder() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.controller.listDriveFolders(
        parentFolderId: _current.id,
      );
      if (!mounted) return;
      setState(() {
        _folders = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _promptCreateFolder() async {
    final textController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Google Drive Folder'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder name',
            hintText: 'e.g. DriveSync',
          ),
          onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textController.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    textController.dispose();

    if (name == null || name.isEmpty) return;

    setState(() => _loading = true);
    try {
      final created = await widget.controller.createDriveFolder(
        name: name,
        parentFolderId: _current.id,
      );
      if (!mounted) return;
      setState(() {
        _stack.add(_BreadcrumbNode(id: created.id, name: created.name));
      });
      await _loadCurrentFolder();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not create folder: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canSelectCurrent = _current.id != 'root';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose Google Drive Folder'),
        actions: [
          IconButton(
            tooltip: 'New folder',
            onPressed: _loading ? null : _promptCreateFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadCurrentFolder,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          // Breadcrumb trail
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.35),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _stack.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: i == _stack.length - 1
                          ? null
                          : () {
                              setState(() {
                                _stack.removeRange(i + 1, _stack.length);
                              });
                              _loadCurrentFolder();
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          _stack[i].name,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: i == _stack.length - 1
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: i == _stack.length - 1
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!canSelectCurrent)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Open or create a dedicated folder inside My Drive so mirror sync never touches unrelated Drive files.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.cloud_off_rounded, size: 40),
                              const SizedBox(height: 12),
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _loadCurrentFolder,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _folders.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.folder_open_rounded,
                                  size: 48,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'No subfolders here',
                                  style: theme.textTheme.titleSmall,
                                ),
                                const SizedBox(height: 6),
                                OutlinedButton.icon(
                                  onPressed: _promptCreateFolder,
                                  icon: const Icon(
                                    Icons.create_new_folder_outlined,
                                  ),
                                  label: const Text('Create subfolder'),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: _folders.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, indent: 56),
                            itemBuilder: (context, index) {
                              final folder = _folders[index];
                              return ListTile(
                                leading: Icon(
                                  Icons.folder_rounded,
                                  color: theme.colorScheme.primary,
                                ),
                                title: Text(folder.name),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: () {
                                  setState(() {
                                    _stack.add(
                                      _BreadcrumbNode(
                                        id: folder.id,
                                        name: folder.name,
                                      ),
                                    );
                                  });
                                  _loadCurrentFolder();
                                },
                              );
                            },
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Selected folder',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          _currentPathLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: canSelectCurrent
                        ? () {
                            Navigator.of(context).pop(
                              DriveFolderItem(
                                id: _current.id,
                                name: _currentPathLabel,
                              ),
                            );
                          }
                        : null,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Use This Folder'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
