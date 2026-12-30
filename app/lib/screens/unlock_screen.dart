import 'package:material_ui/material_ui.dart';

import '../state/vault_controller.dart';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.controller});

  final VaultController controller;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _recovery = TextEditingController();
  bool _useRecovery = false;

  @override
  void dispose() {
    _passphrase.dispose();
    _recovery.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final controller = widget.controller;
    if (controller.busy) return;
    controller.setError(null);
    if (_useRecovery) {
      await controller.unlockWithRecovery(_recovery.text.trim());
    } else {
      await controller.unlock(_passphrase.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.shield_outlined, size: 64, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                Text('Jidar', style: theme.textTheme.headlineMedium, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(
                  _useRecovery ? 'Enter your 24-word recovery phrase' : 'Unlock your vault',
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                if (!_useRecovery)
                  TextField(
                    key: const Key('unlock-passphrase'),
                    controller: _passphrase,
                    obscureText: true,
                    autofocus: true,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(labelText: 'Passphrase'),
                  )
                else
                  TextField(
                    key: const Key('unlock-recovery'),
                    controller: _recovery,
                    maxLines: 3,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(labelText: 'Recovery phrase'),
                  ),
                if (controller.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    controller.error!,
                    key: const Key('unlock-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('unlock-button'),
                  onPressed: controller.busy ? null : _submit,
                  child: Text(controller.busy ? 'Unlocking…' : 'Unlock'),
                ),
                const SizedBox(height: 8),
                if (!_useRecovery && controller.helloEnrolled && controller.helloAvailable) ...[
                  OutlinedButton.icon(
                    key: const Key('unlock-hello'),
                    onPressed: controller.busy ? null : () => controller.unlockWithHello(),
                    icon: const Icon(Icons.fingerprint),
                    label: Text('Unlock with ${controller.biometricLabel}'),
                  ),
                  const SizedBox(height: 8),
                ],
                TextButton(
                  key: const Key('toggle-recovery'),
                  onPressed: () => setState(() => _useRecovery = !_useRecovery),
                  child: Text(_useRecovery ? 'Use passphrase instead' : 'Use recovery phrase'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
