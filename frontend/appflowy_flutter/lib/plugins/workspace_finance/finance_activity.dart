import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'finance_charts.dart';
import 'finance_movement_editor.dart';
import 'finance_repository.dart';

class FinanceActivity extends StatelessWidget {
  const FinanceActivity({
    super.key,
    required this.report,
    required this.currency,
    required this.search,
    required this.query,
    required this.onSearch,
    required this.onStatus,
    required this.onSort,
    required this.onAdd,
    required this.onEdit,
    required this.onRemove,
    this.onMore,
  });

  final FinanceDashboard report;
  final NumberFormat currency;
  final TextEditingController search;
  final FinanceMovementQuery query;
  final ValueChanged<String> onSearch;
  final ValueChanged<String?> onStatus;
  final ValueChanged<FinanceMovementSort> onSort;
  final VoidCallback onAdd;
  final ValueChanged<FinanceMovement> onEdit;
  final ValueChanged<FinanceMovement> onRemove;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final locale = context.locale.toString();
    final theme = Theme.of(context);
    final count = NumberFormat.decimalPattern(locale);
    final summary = LocaleKeys.workspaceFinance_activityCount.tr(namedArgs: {'shown': count.format(report.recent.length), 'total': count.format(report.movementCount)});
    final add = FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add, size: 17), label: Text(LocaleKeys.workspaceFinance_newMovement.tr()));
    final toolbar = _toolbar(context);
    final list = LayoutBuilder(builder: (context, constraints) => _table(context, DateFormat.MMMd(locale), constraints.maxWidth >= 630));
    final more = onMore == null ? null : TextButton(onPressed: onMore, child: Text(LocaleKeys.workspaceFinance_showMore.tr()));
    final details = Text(summary, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant));
    final bottom = Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [details, if (more != null) more]);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 13, children: [toolbar, list, bottom]);
    return FinancePanel(title: LocaleKeys.workspaceFinance_activity.tr(), trailing: add, child: content);
  }

  Widget _toolbar(BuildContext context) {
    final decoration = InputDecoration(
      hintText: LocaleKeys.workspaceFinance_searchMovements.tr(),
      prefixIcon: const Icon(Icons.search, size: 17),
      isDense: true,
      border: const OutlineInputBorder(),
    );
    final searchField = TextField(controller: search, onChanged: onSearch, decoration: decoration);
    final filters = [
      DropdownMenuItem(value: '', child: Text(LocaleKeys.workspaceFinance_allStatuses.tr())),
      for (final entry in financeStatusLabels.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value.tr())),
    ];
    final choice = DropdownButton<String>(value: query.status ?? '', items: filters, onChanged: (value) => onStatus(value == '' ? null : value));
    final sorting = [
      DropdownMenuItem(value: FinanceMovementSort.newest, child: Text(LocaleKeys.workspaceFinance_newest.tr())),
      DropdownMenuItem(value: FinanceMovementSort.oldest, child: Text(LocaleKeys.workspaceFinance_oldest.tr())),
      DropdownMenuItem(value: FinanceMovementSort.amount, child: Text(LocaleKeys.workspaceFinance_highestAmount.tr())),
    ];
    final sort = DropdownButton<FinanceMovementSort>(value: query.sort, items: sorting, onChanged: (value) { if (value != null) onSort(value); });
    return LayoutBuilder(builder: (context, constraints) => _toolbarLayout(searchField, choice, sort, constraints.maxWidth));
  }

  Widget _toolbarLayout(Widget search, Widget filter, Widget sort, double width) {
    final searchWidth = width < 550 ? width : (width * 0.44).clamp(225, 360).toDouble();
    return Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [SizedBox(width: searchWidth, child: search), filter, sort]);
  }

  Widget _table(BuildContext context, DateFormat dates, bool wide) {
    if (report.recent.isEmpty) {
      final label = query.isFiltered ? LocaleKeys.workspaceFinance_noMatchingMovements.tr() : LocaleKeys.workspaceFinance_noMovements.tr();
      return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(label));
    }
    final theme = Theme.of(context);
    final headings = [
      Expanded(flex: 4, child: Text(LocaleKeys.workspaceFinance_description.tr())),
      Expanded(flex: 2, child: Text(LocaleKeys.workspaceFinance_date.tr())),
      Expanded(flex: 2, child: Text(LocaleKeys.workspaceFinance_kind.tr())),
      Expanded(flex: 2, child: Text(LocaleKeys.workspaceFinance_status.tr())),
      Expanded(flex: 2, child: Text(LocaleKeys.workspaceFinance_amount.tr(), textAlign: TextAlign.end)),
      const SizedBox(width: 42),
    ];
    final header = DefaultTextStyle(style: theme.textTheme.labelSmall!, child: Row(spacing: 8, children: headings));
    final padded = Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9), child: header);
    final rows = <Widget>[
      if (wide) DecoratedBox(decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(7)), child: padded),
      for (final movement in report.recent) ...[_row(context, movement, dates, wide), const Divider(height: 1)],
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  Widget _row(BuildContext context, FinanceMovement movement, DateFormat dates, bool wide) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final description = Text(movement.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600));
    final status = financeStatusLabels[movement.status]!.tr();
    final date = dates.format(movement.date);
    final kind = financeKindLabels[movement.kind]!.tr();
    final metadata = [if (!wide) ...[date, kind], if (movement.category != null) movement.category!, if (movement.account != null) movement.account!, if (!wide && movement.status != 'confirmed') status].join(' · ');
    final labels = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [description, if (metadata.isNotEmpty) Text(metadata, maxLines: 1, overflow: TextOverflow.ellipsis, style: secondary)]);
    final ink = movement.amount > 0 ? financeIncome : theme.colorScheme.onSurface;
    final sign = movement.amount > 0 ? '+' : '';
    final amount = Text('$sign${currency.format(movement.amount)}', textAlign: TextAlign.end, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: ink));
    final pill = _status(context, movement.status, status);
    final actions = _actions(movement);
    final fields = [
      Expanded(flex: 4, child: labels),
      if (wide) Expanded(flex: 2, child: Text(date, style: secondary)),
      if (wide) Expanded(flex: 2, child: Text(kind, maxLines: 1, overflow: TextOverflow.ellipsis, style: secondary)),
      if (wide) Expanded(flex: 2, child: Align(alignment: AlignmentDirectional.centerStart, child: pill)),
      if (wide) Expanded(flex: 2, child: amount) else amount,
      SizedBox(width: 42, child: actions),
    ];
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5), child: Row(spacing: 8, children: fields));
  }

  Widget _status(BuildContext context, String code, String label) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (code) {
      'confirmed' => financeIncome,
      'planned' || 'estimated' => financeExpenses,
      _ => colors.onSurfaceVariant,
    };
    final box = BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(5));
    final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: colors.onSurface));
    return Container(decoration: box, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4), child: text);
  }

  Widget _actions(FinanceMovement movement) {
    if (movement.id == null) return const SizedBox.shrink();
    final entries = [
      PopupMenuItem(value: true, child: Text(LocaleKeys.workspaceFinance_editMovement.tr())),
      PopupMenuItem(value: false, child: Text(LocaleKeys.workspaceFinance_removeMovement.tr())),
    ];
    return PopupMenuButton<bool>(tooltip: LocaleKeys.workspaceFinance_movementActions.tr(), itemBuilder: (_) => entries, onSelected: (edit) => edit ? onEdit(movement) : onRemove(movement));
  }
}
