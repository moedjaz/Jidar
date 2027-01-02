import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'appearance_store.dart';
import 'backend.dart';
import 'rust_backend.dart';
import 'screens/onboarding_screen.dart';
import 'screens/unlock_screen.dart';
import 'screens/vault_shell.dart';
import 'state/vault_controller.dart';
import 'theme.dart';
import 'widgets/coffee_ambient.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  await CoffeeAmbientBackdrop.preload();
  final support = await getApplicationSupportDirectory();
  final vaultPath = '${support.path}${Platform.pathSeparator}vault';
  final appearance = FileAppearanceStore('${support.path}${Platform.pathSeparator}appearance');
  runApp(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath, appearanceStore: appearance));
}

class JidarApp extends StatefulWidget {
  const JidarApp({
    super.key,
    required this.backend,
    required this.vaultPath,
    this.appearanceStore,
    this.documentImagePicker,
    this.backupPicker,
    this.exportLocationPicker,
  });

  final VaultBackend backend;
  final String vaultPath;
  final AppearanceStore? appearanceStore;
  final DocumentImagePicker? documentImagePicker;
  final BackupPicker? backupPicker;
  final ExportLocationPicker? exportLocationPicker;

  @override
  State<JidarApp> createState() => _JidarAppState();
}

class _JidarAppState extends State<JidarApp> {
  late final VaultController _controller;
  late final ThemeData _lightTheme = buildJidarTheme(Brightness.light);
  late final ThemeData _darkTheme = buildJidarTheme(Brightness.dark);
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _wasUnlocked = false;

  @override
  void initState() {
    super.initState();
    _controller = VaultController(
      backend: widget.backend,
      vaultPath: widget.vaultPath,
      appearanceStore: widget.appearanceStore,
    );
    _controller.addListener(_onControllerChanged);
    _controller.init();
  }

  void _onControllerChanged() {
    final unlocked = _controller.unlocked;
    if (_wasUnlocked && !unlocked) {
      // Any dialog or sheet opened from the shell must not survive a lock.
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    _wasUnlocked = unlocked;
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Jidar',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          theme: _lightTheme,
          darkTheme: _darkTheme,
          themeMode: _controller.appearance,
          builder: (context, child) => Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controller.touch(),
            child: child ?? const SizedBox.shrink(),
          ),
          home: _home(),
        );
      },
    );
  }

  Widget _home() {
    if (_controller.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_controller.hasVault || _controller.onboarding) {
      return OnboardingScreen(controller: _controller);
    }
    if (!_controller.unlocked) {
      return UnlockScreen(controller: _controller);
    }
    return VaultShell(
      controller: _controller,
      documentImagePicker: widget.documentImagePicker,
      backupPicker: widget.backupPicker,
      exportLocationPicker: widget.exportLocationPicker,
    );
  }
}
