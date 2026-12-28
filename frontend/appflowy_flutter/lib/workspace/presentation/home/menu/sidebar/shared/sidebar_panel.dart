import 'package:flutter/material.dart';

class SidebarPanel extends StatelessWidget {
  const SidebarPanel({super.key, required this.child});

  static const horizontalInset = EdgeInsets.symmetric(horizontal: 8);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: BorderDirectional(end: BorderSide(color: theme.dividerColor)),
      ),
      child: child,
    );
  }
}
