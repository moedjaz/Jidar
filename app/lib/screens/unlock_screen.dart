import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/vault_controller.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/jidar_credit.dart';
import '../widgets/jidar_logo_3d.dart';
import '../widgets/lockscreen_typography.dart';

const String unlockTagline = 'A quiet wall around what matters.';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.controller, this.backgroundEffect});

  final VaultController controller;

  /// Optional full-bleed layer painted behind the display typography, 3D mark
  /// and unlock form (for example an ambient background effect).
  final Widget? backgroundEffect;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _recovery = TextEditingController();
  bool _useRecovery = false;
  bool _obscure = true;

  @override
  void dispose() {
    _passphrase.dispose();
    _recovery.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final controller = widget.controller;
    controller.setError(null);
    if (_useRecovery) {
      await controller.unlockWithRecovery(_recovery.text.trim());
    } else {
      await controller.unlock(_passphrase.text);
    }
  }

  Color _creditColor(ThemeData theme) {
    return Color.lerp(
      theme.colorScheme.onSurfaceVariant,
      theme.colorScheme.onSurface,
      theme.brightness == Brightness.light ? 0.65 : 0.35,
    )!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 760;
    final dense = narrow || size.height < 700;
    final showEditorial = !narrow && size.width >= 1000 && size.height >= 700;

    return Scaffold(
      body: JidarBackdrop(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: KeyedSubtree(
                  key: const Key('lockscreen-effect-layer'),
                  child: widget.backgroundEffect ?? const SizedBox.shrink(),
                ),
              ),
            ),
            const Positioned.fill(child: JidarLockscreenDisplayType()),
            SafeArea(
              child: narrow
                  ? _narrowLayout(context, theme)
                  : _wideLayout(
                      context,
                      theme,
                      dense: dense,
                      showEditorial: showEditorial,
                    ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(left: 10, bottom: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: JidarCredit(
                      key: const Key('lockscreen-credit'),
                      color: _creditColor(theme),
                      fontSize: narrow ? 10.5 : 11,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _narrowLayout(BuildContext context, ThemeData theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight;
        final logoSize = (available * 0.18).clamp(86.0, 160.0).toDouble();
        return SingleChildScrollView(
          key: const Key('unlock-phone-scroll'),
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, available - 36)),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    JidarExplodedLogoView(logoSize: logoSize, compact: true),
                    const SizedBox(height: 4),
                    _buildPanel(context, theme, dense: true, narrow: true),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _wideLayout(
    BuildContext context,
    ThemeData theme, {
    required bool dense,
    required bool showEditorial,
  }) {
    final size = MediaQuery.sizeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final panelWidth = size.width < 900 ? 396.0 : 440.0;
        final gap = size.width < 900 ? 18.0 : 40.0;
        final heroWidth = constraints.maxWidth - 64 - panelWidth - gap;
        final logoSize = math.min(
          math.min(math.max(heroWidth * 0.74, 110.0), 370.0),
          math.max(height * 0.45, 130.0),
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
            32,
            dense ? 12 : 28,
            32,
            dense ? 22 : 26,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _HeroStage(
                  logoSize: logoSize,
                  compact: dense || !showEditorial,
                  showEditorial: showEditorial,
                ),
              ),
              SizedBox(width: gap),
              SizedBox(
                width: panelWidth,
                child: SingleChildScrollView(
                  key: const Key('unlock-panel-scroll'),
                  padding: EdgeInsets.zero,
                  child: _buildPanel(
                    context,
                    theme,
                    dense: dense,
                    narrow: false,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPanel(
    BuildContext context,
    ThemeData theme, {
    required bool dense,
    required bool narrow,
  }) {
    final controller = widget.controller;
    return JidarPanel(
      padding: dense
          ? const EdgeInsets.fromLTRB(18, 14, 18, 12)
          : const EdgeInsets.fromLTRB(34, 30, 34, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dense)
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                JidarBrandMark(size: 34),
                SizedBox(width: 8),
                Flexible(child: JidarWordmark(fontSize: 21, tagline: false)),
              ],
            )
          else ...[
            const Center(child: JidarBrandMark(size: 54)),
            const SizedBox(height: 10),
            const Center(child: JidarWordmark(fontSize: 26)),
          ],
          SizedBox(height: dense ? 8 : 14),
          const _UnlockTagline(),
          SizedBox(height: dense ? 8 : 16),
          Text(
            'Unlock your vault',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: dense ? 20 : null,
            ),
            textAlign: TextAlign.center,
          ),
          if (_useRecovery || !dense) ...[
            const SizedBox(height: 4),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: Text(
                _useRecovery
                    ? 'Enter your 24-word recovery phrase'
                    : 'Enter your passphrase to open your vault.',
                key: ValueKey(_useRecovery),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
          SizedBox(height: dense ? 10 : 18),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: _useRecovery
                  ? _UnlockField(
                      key: const ValueKey('recovery-field'),
                      controller: _recovery,
                      fieldKey: const Key('unlock-recovery'),
                      labelText: 'Recovery phrase',
                      hintText: 'Enter your 24 words separated by spaces',
                      maxLines: 3,
                      prefixIcon: Icons.key_outlined,
                      onSubmitted: (_) => _submit(),
                    )
                  : _UnlockField(
                      key: const ValueKey('passphrase-field'),
                      controller: _passphrase,
                      fieldKey: const Key('unlock-passphrase'),
                      labelText: 'Passphrase',
                      hintText: 'Enter your passphrase',
                      obscureText: _obscure,
                      autofocus: true,
                      prefixIcon: Icons.lock_outline,
                      suffix: IconButton(
                        tooltip: _obscure
                            ? 'Show passphrase'
                            : 'Hide passphrase',
                        icon: Icon(
                          _obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 20,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
            ),
          ),
          if (controller.restoreNotice != null) ...[
            const SizedBox(height: 12),
            _RestoreNotice(notice: controller.restoreNotice!),
          ],
          if (controller.error != null) ...[
            const SizedBox(height: 12),
            _UnlockError(message: controller.error!),
          ],
          SizedBox(height: dense ? 10 : 16),
          _UnlockButton(
            busy: controller.busy,
            onPressed: controller.busy ? null : _submit,
          ),
          if (!_useRecovery &&
              controller.helloEnrolled &&
              controller.helloAvailable) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('unlock-hello'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(jidarRadiusMd),
                ),
              ),
              onPressed: controller.busy
                  ? null
                  : () => controller.unlockWithHello(),
              icon: const Icon(Icons.fingerprint, size: 20),
              label: Text('Unlock with ${controller.biometricLabel}'),
            ),
          ],
          SizedBox(height: dense ? 2 : 6),
          TextButton.icon(
            key: const Key('toggle-recovery'),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(38),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => setState(() => _useRecovery = !_useRecovery),
            icon: Icon(
              _useRecovery ? Icons.lock_outline : Icons.key_outlined,
              size: 17,
            ),
            label: Text(
              _useRecovery ? 'Use passphrase instead' : 'Use recovery phrase',
            ),
          ),
          SizedBox(height: dense ? 2 : 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Encrypted on this device — nothing leaves your vault',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.15,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroStage extends StatelessWidget {
  const _HeroStage({
    required this.logoSize,
    required this.compact,
    required this.showEditorial,
  });

  final double logoSize;
  final bool compact;
  final bool showEditorial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = JidarTokens.of(context);
    final micro = theme.textTheme.labelSmall?.copyWith(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      letterSpacing: 2.0,
      color: scheme.onSurfaceVariant,
    );
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showEditorial) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'JIDAR — PERSONAL VAULT',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: micro,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text('N° 01 / 2027', style: micro),
                ],
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(height: 1, color: tokens.sidebarBorder),
            ),
            const SizedBox(height: 4),
          ],
          JidarExplodedLogoView(logoSize: logoSize, compact: compact),
          if (showEditorial) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(height: 1, color: tokens.sidebarBorder),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Row(
                children: [
                  Text('FIVE-LAYER MARK', style: micro),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'TILE · BEZEL · SHIELD · FIELD · CREST',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: micro?.copyWith(
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UnlockTagline extends StatelessWidget {
  const _UnlockTagline();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return Column(
      key: const Key('unlock-tagline'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _TaglineRule(color: accent.withValues(alpha: 0.38), fadingRight: true),
            const SizedBox(width: 8),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            _TaglineRule(color: accent.withValues(alpha: 0.38)),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          unlockTagline,
          key: const Key('unlock-tagline-text'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: accent,
            fontSize: 13.5,
            height: 1.3,
            fontWeight: FontWeight.w500,
            fontStyle: FontStyle.italic,
            letterSpacing: 0.2,
          ),
        ),
      ],
    );
  }
}

class _TaglineRule extends StatelessWidget {
  const _TaglineRule({required this.color, this.fadingRight = false});

  final Color color;
  final bool fadingRight;

  @override
  Widget build(BuildContext context) {
    final clear = color.withValues(alpha: 0);
    return Container(
      width: 24,
      height: 1,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(1),
        gradient: LinearGradient(
          colors: fadingRight ? [clear, color] : [color, clear],
        ),
      ),
    );
  }
}

class _UnlockField extends StatefulWidget {
  const _UnlockField({
    super.key,
    required this.controller,
    required this.fieldKey,
    required this.labelText,
    required this.hintText,
    this.obscureText = false,
    this.maxLines = 1,
    this.autofocus = false,
    this.prefixIcon,
    this.suffix,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final Key fieldKey;
  final String labelText;
  final String hintText;
  final bool obscureText;
  final int maxLines;
  final bool autofocus;
  final IconData? prefixIcon;
  final Widget? suffix;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_UnlockField> createState() => _UnlockFieldState();
}

class _UnlockFieldState extends State<_UnlockField> {
  late final FocusNode _focusNode;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        boxShadow: [
          BoxShadow(
            color: _focused ? tokens.focusGlow : jidarTransparent,
            blurRadius: _focused ? 18 : 0,
            spreadRadius: _focused ? 1 : 0,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        focusNode: _focusNode,
        obscureText: widget.obscureText,
        maxLines: widget.maxLines,
        autofocus: widget.autofocus,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        onSubmitted: widget.onSubmitted,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w500,
          letterSpacing: widget.obscureText ? 1.0 : 0,
        ),
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
          alignLabelWithHint: widget.maxLines > 1,
          prefixIcon: widget.prefixIcon == null ? null : Icon(widget.prefixIcon, size: 20),
          suffixIcon: widget.suffix,
        ),
      ),
    );
  }
}

class _UnlockError extends StatelessWidget {
  const _UnlockError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              key: const Key('unlock-error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RestoreNotice extends StatelessWidget {
  const _RestoreNotice({required this.notice});

  final RestoreResult notice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return Container(
      key: const Key('restore-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_circle_outline, size: 18, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Restored — unlock with the passphrase from the backup',
                  key: const Key('restore-notice-title'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (notice.safetyCopy.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    'Safety copy of your previous vault:',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(
                    notice.safetyCopy,
                    key: const Key('restore-safety-copy'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnlockButton extends StatefulWidget {
  const _UnlockButton({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback? onPressed;

  @override
  State<_UnlockButton> createState() => _UnlockButtonState();
}

class _UnlockButtonState extends State<_UnlockButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.onPressed != null;
    return MouseRegion(
      onEnter: (_) {
        if (enabled) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(jidarRadiusMd),
          boxShadow: [
            BoxShadow(
              color: enabled
                  ? theme.colorScheme.primary.withValues(alpha: _hovered ? 0.30 : 0.18)
                  : jidarTransparent,
              blurRadius: _hovered ? 22 : 12,
              offset: Offset(0, _hovered ? 8 : 4),
              spreadRadius: -2,
            ),
          ],
        ),
        child: FilledButton(
          key: const Key('unlock-button'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(jidarRadiusMd),
            ),
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          onPressed: widget.onPressed,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.busy) ...[
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Text(widget.busy ? 'Unlocking…' : 'Unlock'),
            ],
          ),
        ),
      ),
    );
  }
}
