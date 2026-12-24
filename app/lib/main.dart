import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const JidarApp());
}

class JidarApp extends StatelessWidget {
  const JidarApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF3F6B5C);
    return MaterialApp(
      title: 'Jidar',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.system,
      home: const JidarHome(),
    );
  }
}

class JidarHome extends StatelessWidget {
  const JidarHome({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shield_outlined, size: 72, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('Jidar', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text(
                  'Your personal digital safe.',
                  style: theme.textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Text(
                  'Vault onboarding lands in Phase 2.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
