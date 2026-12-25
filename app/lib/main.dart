import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'backend.dart';
import 'rust_backend.dart';
import 'screens/onboarding_screen.dart';
import 'screens/unlock_screen.dart';
import 'screens/vault_shell.dart';
import 'state/vault_controller.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final support = await getApplicationSupportDirectory();
  final vaultPath = '${support.path}${Platform.pathSeparator}vault';
  runApp(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
}

class JidarApp extends StatefulWidget {
  const JidarApp({super.key, required this.backend, required this.vaultPath});

  final VaultBackend backend;
  final String vaultPath;

  @override
  State<JidarApp> createState() => _JidarAppState();
}

class _JidarAppState extends State<JidarApp> with WidgetsBindingObserver {
  late final VaultController _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = VaultController(backend: widget.backend, vaultPath: widget.vaultPath);
    _controller.init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app (backgrounding on Android, minimising or hiding on the
    // desktop) locks the vault at once, independent of the inactivity timer.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_controller.unlocked) _controller.lock();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
          theme: buildJidarTheme(Brightness.light),
          darkTheme: buildJidarTheme(Brightness.dark),
          themeMode: _controller.appearance,
          home: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controller.touch(),
            child: _home(),
          ),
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
    return VaultShell(controller: _controller);
  }
}
