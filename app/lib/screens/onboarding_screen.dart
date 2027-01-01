import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../state/vault_controller.dart';
import '../widgets/brand.dart';

/// Three-step onboarding: passphrase, recovery phrase, word verification.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});

  final VaultController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _step = 0;
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  List<String> _words = [];
  bool _saved = false;
  bool _creating = false;
  String? _error;

  List<int> _verifyIndices = [];
  final Map<int, String> _choices = {};
  final Map<int, List<String>> _options = {};
  bool _verified = false;

  @override
  void dispose() {
    _passphrase.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _strengthHint() {
    final p = _passphrase.text;
    if (p.isEmpty) return null;
    var score = 0;
    if (p.length >= 8) score++;
    if (p.length >= 12) score++;
    if (p.length >= 16) score++;
    if (RegExp(r'[a-z]').hasMatch(p) && RegExp(r'[A-Z]').hasMatch(p)) score++;
    if (RegExp(r'[0-9]').hasMatch(p)) score++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) score++;
    if (score <= 2) return 'Weak — try a longer phrase.';
    if (score <= 4) return 'Fair — add length or symbols.';
    return 'Strong passphrase.';
  }

  Future<void> _createVault() async {
    if (_creating) return;
    if (_passphrase.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters.');
      return;
    }
    if (_passphrase.text != _confirm.text) {
      setState(() => _error = 'The passphrases do not match.');
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    final phrase = await widget.controller.createVault(_passphrase.text);
    if (!mounted) return;
    if (phrase == null) {
      setState(() {
        _creating = false;
        _error = widget.controller.error ?? 'Could not create the vault.';
      });
      return;
    }
    final words = phrase.split(' ');
    final random = Random(words.length);
    final indices = <int>{};
    while (indices.length < 3) {
      indices.add(random.nextInt(words.length));
    }
    final verify = indices.toList()..sort();
    setState(() {
      _creating = false;
      _words = words;
      _verifyIndices = verify;
      for (final i in verify) {
        final options = <String>{words[i]};
        while (options.length < 4) {
          options.add(words[random.nextInt(words.length)]);
        }
        final list = options.toList()..sort();
        _options[i] = list;
      }
      _step = 1;
    });
  }

  void _goToVerify() {
    setState(() => _step = 2);
  }

  Future<void> _finish() async {
    if (_verified) return;
    final ok = _verifyIndices.every((i) => _choices[i] == _words[i]);
    if (!ok) {
      setState(() => _error = 'That is not quite right. Check your saved phrase and try again.');
      return;
    }
    setState(() {
      _verified = true;
      _error = null;
    });
    final unlocked = await widget.controller.unlock(_passphrase.text);
    if (!mounted) return;
    if (!unlocked) {
      setState(() {
        _verified = false;
        _error = widget.controller.error ?? 'Unlock failed.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 520;
    return Scaffold(
      body: JidarBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 32, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: JidarPanel(
                  padding: compact
                      ? const EdgeInsets.fromLTRB(22, 24, 22, 22)
                      : const EdgeInsets.fromLTRB(34, 32, 34, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const JidarBrandMark(size: 44),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Welcome to Jidar', style: theme.textTheme.headlineSmall),
                                const SizedBox(height: 2),
                                Text(
                                  'Your private, offline vault',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    letterSpacing: 1.4,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Files, documents, secrets, notes and links, encrypted on this device with keys '
                        'that never leave it.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (_step == 0) ..._passphraseStep(theme),
                      if (_step == 1) ..._phraseStep(theme),
                      if (_step == 2) ..._verifyStep(theme),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: theme.colorScheme.error.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.error,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _passphraseStep(ThemeData theme) {
    final hint = _strengthHint();
    return [
      Text(
        'Choose a master passphrase. It is never stored or sent anywhere, so there is no way to '
        'reset it — your 24-word recovery phrase is the only way back in.',
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 20),
      TextField(
        key: const Key('passphrase-field'),
        controller: _passphrase,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Passphrase'),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('confirm-field'),
        controller: _confirm,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        onSubmitted: (_) {
          if (!_creating) _createVault();
        },
        decoration: const InputDecoration(labelText: 'Confirm passphrase'),
      ),
      if (hint != null) ...[
        const SizedBox(height: 8),
        Text(hint, style: theme.textTheme.bodySmall),
      ],
      const SizedBox(height: 24),
      FilledButton(
        key: const Key('continue-button'),
        onPressed: _creating ? null : _createVault,
        child: Text(_creating ? 'Creating vault…' : 'Continue'),
      ),
    ];
  }

  List<Widget> _phraseStep(ThemeData theme) {
    return [
      Text('Your 24-word recovery phrase', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(
        'Write it down and keep it somewhere safe. It is shown once and is the only way back in if you forget your passphrase.',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < _words.length; i++)
            Chip(
              label: Text('${i + 1}. ${_words[i]}'),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
        ],
      ),
      const SizedBox(height: 16),
      CheckboxListTile(
        key: const Key('saved-checkbox'),
        value: _saved,
        onChanged: (v) => setState(() => _saved = v ?? false),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('I have saved my recovery phrase'),
      ),
      const SizedBox(height: 12),
      FilledButton(
        key: const Key('phrase-continue'),
        onPressed: _saved ? _goToVerify : null,
        child: const Text('Continue'),
      ),
    ];
  }

  List<Widget> _verifyStep(ThemeData theme) {
    return [
      Text('Verify your phrase', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      Text('Select the correct word for each position.', style: theme.textTheme.bodySmall),
      const SizedBox(height: 16),
      for (final i in _verifyIndices) ...[
        Text('Word #${i + 1}', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in _options[i] ?? const <String>[])
              ChoiceChip(
                key: Key('verify-option-${i + 1}-$option'),
                label: Text(option),
                selected: _choices[i] == option,
                onSelected: (_) => setState(() => _choices[i] = option),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      FilledButton(
        key: const Key('finish-onboarding'),
        onPressed: _verified ? null : _finish,
        child: const Text('Open my vault'),
      ),
    ];
  }
}
