import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Warm, layered backdrop used by the identity screens (unlock and onboarding).
class JidarBackdrop extends StatelessWidget {
  const JidarBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tokens.unlockGradientTop, tokens.unlockGradientBottom],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -150,
            right: -110,
            child: IgnorePointer(child: _Glow(size: 400, color: tokens.unlockGlow)),
          ),
          Positioned(
            bottom: -170,
            left: -130,
            child: IgnorePointer(child: _Glow(size: 360, color: tokens.unlockGlowWarm)),
          ),
          Positioned(
            top: 90,
            left: -170,
            child: IgnorePointer(child: _Glow(size: 300, color: tokens.unlockGlowWarm)),
          ),
          child,
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

/// The Jidar shield presented as a warm gold brand mark.
class JidarBrandMark extends StatelessWidget {
  const JidarBrandMark({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tokens.brandMarkHighlight, tokens.brandMarkBackground],
        ),
        border: Border.all(color: tokens.brandRing, width: 1),
        boxShadow: [
          BoxShadow(
            color: tokens.brandShadow,
            blurRadius: size * 0.32,
            offset: Offset(0, size * 0.14),
            spreadRadius: -size * 0.08,
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.shield_outlined,
        size: size * 0.54,
        color: tokens.brandMarkForeground,
      ),
    );
  }
}

/// Refined Jidar name treatment with an optional small descriptor.
class JidarWordmark extends StatelessWidget {
  const JidarWordmark({super.key, this.fontSize = 30, this.tagline = true});

  final double fontSize;
  final bool tagline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Jidar',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            letterSpacing: fontSize * 0.07,
            height: 1.1,
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (tagline) ...[
          const SizedBox(height: 4),
          Text(
            'PERSONAL VAULT',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 3.2,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Elevated warm panel used to frame the unlock and onboarding forms.
class JidarPanel extends StatelessWidget {
  const JidarPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(32, 34, 32, 28),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(jidarRadiusXl),
        boxShadow: [
          BoxShadow(
            color: tokens.unlockPanelShadow,
            blurRadius: 44,
            offset: const Offset(0, 20),
            spreadRadius: -12,
          ),
        ],
      ),
      child: Material(
        color: tokens.unlockPanel,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(jidarRadiusXl),
          side: BorderSide(color: tokens.unlockPanelBorder),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
