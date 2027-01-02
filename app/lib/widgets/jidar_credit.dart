import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../platform/android_bridge.dart';
import '../platform/platform_bridge.dart';

const String creatorCreditLabel = 'Made by MoedJaz';
const String creatorProfileUrl = 'https://x.com/moedjaz';

/// Small, understated creator credit that opens the owner's X profile externally.
class JidarCredit extends StatefulWidget {
  const JidarCredit({
    super.key,
    this.fontSize = 11,
    this.color,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
  });

  final double fontSize;
  final Color? color;
  final EdgeInsetsGeometry padding;

  @override
  State<JidarCredit> createState() => _JidarCreditState();
}

class _JidarCreditState extends State<JidarCredit> {
  bool _hovered = false;

  Future<void> _openProfile() async {
    final uri = Uri.parse(creatorProfileUrl);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened) return;
    try {
      if (Platform.isWindows) {
        opened = await PlatformBridge.openExternalUrl(creatorProfileUrl);
      } else if (Platform.isAndroid) {
        opened = await AndroidBridge.openExternalUrl(creatorProfileUrl);
      }
    } catch (_) {
      opened = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = widget.color ?? theme.colorScheme.onSurfaceVariant;
    final color = _hovered ? theme.colorScheme.primary : base;
    return Semantics(
      button: true,
      link: true,
      label: '$creatorCreditLabel — opens x.com/moedjaz',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: InkWell(
          key: const Key('jidar-credit-link'),
          borderRadius: BorderRadius.circular(6),
          onTap: _openProfile,
          child: Padding(
            padding: widget.padding,
            child: Text(
              creatorCreditLabel,
              key: const Key('jidar-credit-text'),
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: widget.fontSize,
                fontWeight: _hovered ? FontWeight.w600 : FontWeight.w500,
                letterSpacing: 0.35,
                color: color,
                decoration: _hovered
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationColor: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
