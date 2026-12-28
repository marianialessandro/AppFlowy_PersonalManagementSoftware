import 'package:appflowy_ui/src/theme/theme.dart';
import 'package:flutter/material.dart';

final _meetingLightTheme = AppFlowyDefaultTheme().light();
final _meetingDarkTheme = AppFlowyDefaultTheme().dark();

/// Colors and control styles for database toolbars and their editors.
class AFViewControlTheme {
  AFViewControlTheme(BuildContext context) : theme = AppFlowyTheme.maybeOf(context) ?? (Theme.of(context).brightness == Brightness.dark ? _meetingDarkTheme : _meetingLightTheme);

  final AppFlowyThemeData theme;

  Color get panel => theme.surfaceColorScheme.layer02;
  Color get inset => theme.surfaceContainerColorScheme.layer01;
  Color get border => theme.borderColorScheme.primary;
  Color get text => theme.textColorScheme.primary;
  Color get secondary => afLegibleColor(theme.textColorScheme.secondary, panel, text);
  Color get accent => _accentOn(panel);
  Color get selectedFill => Color.alphaBlend(theme.fillColorScheme.themeSelect, panel);
  Color get selectedText => _accentOn(selectedFill);
  Color get danger => afLegibleColor(theme.textColorScheme.error, panel, text);

  Color _accentOn(Color background) {
    final accent = theme.textColorScheme.info;
    final fallback = Color.lerp(accent, text, .55)!;
    return afLegibleColor(accent, background, fallback);
  }

  ButtonStyle action({bool destructive = false}) => TextButton.styleFrom(foregroundColor: destructive ? danger : text, minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap, padding: const EdgeInsets.symmetric(horizontal: 8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)));

  InputDecoration input(String hint, {IconData? icon}) {
    final shape = OutlineInputBorder(borderRadius: BorderRadius.circular(7));
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: secondary, fontWeight: FontWeight.w400),
      isDense: true,
      filled: true,
      fillColor: inset,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      prefixIcon: icon == null ? null : Icon(icon, size: 16, color: secondary),
      prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      enabledBorder: shape.copyWith(borderSide: BorderSide(color: border)),
      focusedBorder: shape.copyWith(borderSide: BorderSide(color: accent, width: 1.5)),
    );
  }

  Color tag(String value, Brightness brightness) {
    final badges = theme.badgeColorScheme;
    final tints = [badges.color11Thick1, badges.color8Thick1, badges.color16Thick1, badges.color3Thick1, badges.color1Thick1, badges.color14Thick1, badges.color5Thick1, badges.color10Thick1];
    final hash = value.toLowerCase().codeUnits.fold(0, (hash, unit) => (hash * 37 + unit) % 65521);
    return Color.alphaBlend(tints[hash % tints.length].withValues(alpha: brightness == Brightness.dark ? .34 : .18), panel);
  }
}

/// Returns a foreground with at least 4.5:1 contrast on an opaque background.
Color afLegibleColor(Color preferred, Color background, Color fallback) {
  final luminance = background.computeLuminance();
  bool isLegible(Color foreground) {
    final text = Color.alphaBlend(foreground, background).computeLuminance();
    final lighter = text > luminance ? text : luminance;
    final darker = text > luminance ? luminance : text;
    return (lighter + .05) / (darker + .05) >= 4.5;
  }
  if (isLegible(preferred)) return preferred;
  if (isLegible(fallback)) return fallback;
  return luminance > .179 ? Colors.black : Colors.white;
}

class AFViewDropdownButton extends StatelessWidget {
  const AFViewDropdownButton({super.key, required this.label, required this.onPressed, this.icon, this.active = false, this.expand = false, this.placeholder = false});

  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
  final bool active;
  final bool expand;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final colors = AFViewControlTheme(context);
    final foreground = active ? colors.selectedText : placeholder ? colors.secondary : colors.text;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        alignment: AlignmentDirectional.centerStart,
        backgroundColor: active ? colors.selectedFill : colors.inset,
        foregroundColor: foreground,
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 15), const SizedBox(width: 6)],
          Flexible(fit: expand ? FlexFit.tight : FlexFit.loose, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more, size: 15),
        ],
      ),
    );
  }
}

class AFViewPopover extends StatelessWidget {
  const AFViewPopover({super.key, this.controller, required this.anchor, required this.children});

  final MenuController? controller;
  final Widget Function(VoidCallback) anchor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AFViewControlTheme(context);
    final material = Theme.of(context);
    final menuTheme = material.copyWith(textSelectionTheme: TextSelectionThemeData(cursorColor: colors.accent, selectionColor: colors.selectedFill), menuButtonTheme: MenuButtonThemeData(style: ButtonStyle(
      foregroundColor: WidgetStatePropertyAll(colors.text),
      minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) || states.contains(WidgetState.hovered) ? colors.inset : null),
    ),),);
    return MenuAnchor(
      controller: controller,
      alignmentOffset: const Offset(0, 5),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        backgroundColor: WidgetStatePropertyAll(colors.panel),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        side: WidgetStatePropertyAll(BorderSide(color: colors.border)),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10)))),
      ),
      menuChildren: [for (final child in children) Theme(data: menuTheme, child: child)],
      builder: (_, menu, __) => anchor(() => menu.isOpen ? menu.close() : menu.open()),
    );
  }
}

class AFViewPopoverPanel extends StatelessWidget {
  const AFViewPopoverPanel({super.key, required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    return SizedBox(
      width: width.clamp(0, (viewport.width - 44).clamp(0, double.infinity)).toDouble(),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: (viewport.height - 96).clamp(120, 470).toDouble()),
        child: SingleChildScrollView(primary: false, padding: const EdgeInsets.all(10), child: child),
      ),
    );
  }
}

class AFOptionTag extends StatelessWidget {
  const AFOptionTag({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = AFViewControlTheme(context);
    final fill = colors.tag(label, Theme.of(context).brightness);
    return DecoratedBox(
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(5)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Text(label, style: TextStyle(color: afLegibleColor(colors.text, fill, colors.text), fontWeight: FontWeight.w500)),
      ),
    );
  }
}
