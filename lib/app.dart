import 'package:material_ui/material_ui.dart';

import 'state/sync_controller.dart';
import 'ui/screens/home_screen.dart';
import 'ui/theme/app_theme.dart';

class DriveSyncApp extends StatefulWidget {
  const DriveSyncApp({super.key, this.controller});

  final SyncController? controller;

  @override
  State<DriveSyncApp> createState() => _DriveSyncAppState();
}

class _DriveSyncAppState extends State<DriveSyncApp>
    with WidgetsBindingObserver {
  late final SyncController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? SyncController();
    _controller.initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DriveSync',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: HomeScreen(controller: _controller),
    );
  }
}
