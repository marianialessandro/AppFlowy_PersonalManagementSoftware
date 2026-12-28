import 'package:appflowy/core/frameless_window.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_panel.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';

enum FinanceSection {
  overview(LocaleKeys.workspaceFinance_overview, Icons.dashboard_outlined),
  transactions(LocaleKeys.workspaceFinance_transactions, Icons.receipt_long_outlined),
  budgeting(LocaleKeys.workspaceFinance_budgeting, Icons.pie_chart_outline),
  investments(LocaleKeys.workspaceFinance_investments, Icons.show_chart);

  const FinanceSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

class FinanceSidebar extends StatelessWidget {
  const FinanceSidebar({super.key, required this.section, required this.onSelected, this.compact = false});

  final FinanceSection section;
  final ValueChanged<FinanceSection> onSelected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final options = [for (final item in FinanceSection.values) _option(item)];
    if (compact) {
      final tabs = Row(spacing: 4, children: options);
      final scroll = SingleChildScrollView(scrollDirection: Axis.horizontal, padding: SidebarPanel.horizontalInset, child: tabs);
      final bar = Column(children: [const MoveWindowDetector(child: SizedBox(height: HomeSizes.topBarHeight)), scroll, const SizedBox(height: 8)]);
      return SidebarPanel(child: bar);
    }
    final title = FlowyText.semibold(LocaleKeys.workspaceFinance_title.tr());
    final header = Padding(padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8), child: title);
    final navigation = ListView(padding: SidebarPanel.horizontalInset, children: [header, ...options]);
    final panel = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const MoveWindowDetector(child: SizedBox(height: HomeSizes.topBarHeight)), Expanded(child: navigation)]);
    return SidebarPanel(child: panel);
  }

  Widget _option(FinanceSection item) {
    final selected = section == item;
    final label = item.label.tr();
    void select() => onSelected(item);

    final text = FlowyText.regular(label, overflow: TextOverflow.ellipsis);
    final icon = Icon(item.icon, size: 16);
    final button = FlowyButton(text: text, leftIcon: icon, isSelected: selected, onTap: select, expandText: !compact, useIntrinsicWidth: compact, margin: const EdgeInsets.symmetric(horizontal: 8));
    return Semantics(label: label, button: true, selected: selected, onTap: select, child: ExcludeSemantics(child: SizedBox(height: HomeSizes.workspaceSectionHeight, child: button)));
  }
}
