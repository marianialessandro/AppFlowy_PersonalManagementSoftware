import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'finance_charts.dart';
import 'finance_repository.dart';

class FinanceInvestmentsView extends StatelessWidget {
  const FinanceInvestmentsView({super.key, required this.report, required this.currency});

  final FinanceInvestments report;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final locale = context.locale.toString();
    final dates = DateFormat.yMMMd(locale);
    final units = NumberFormat.decimalPattern(locale)..maximumFractionDigits = 12;
    final positions = _positions(context, dates, units);
    final executions = _executions(context, dates, units);
    final plans = _plan(context, dates);
    final summary = report.snapshot;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [if (summary != null) _snapshot(context, summary, dates), positions, executions, plans]);
  }

  String _money(num? amount) => amount == null ? '—' : currency.format(amount);

  Widget _snapshot(BuildContext context, FinanceBrokerSnapshot snapshot, DateFormat dates) {
    final date = dates.format(snapshot.date);
    final subtitle = LocaleKeys.workspaceFinance_investmentAsOf.tr(namedArgs: {'date': date});
    final values = [
      _figure(context, LocaleKeys.workspaceFinance_brokerTotal.tr(), _money(snapshot.total)),
      _figure(context, LocaleKeys.workspaceFinance_brokerCash.tr(), _money(snapshot.cash)),
      _figure(context, LocaleKeys.workspaceFinance_securitiesValue.tr(), _money(snapshot.securities)),
    ];
    return FinancePanel(title: LocaleKeys.workspaceFinance_portfolioSnapshot.tr(), subtitle: subtitle, child: Wrap(spacing: 32, runSpacing: 14, children: values));
  }

  Widget _figure(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [Text(label, style: theme.textTheme.labelMedium), Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))]);
  }

  Widget _positions(BuildContext context, DateFormat dates, NumberFormat units) {
    final rows = [
      for (final position in report.positions) _position(context, position, dates, units),
    ];
    return FinancePanel(title: LocaleKeys.workspaceFinance_positions.tr(), subtitle: LocaleKeys.workspaceFinance_importedPrices.tr(), child: _list(rows));
  }

  Widget _position(BuildContext context, FinancePosition position, DateFormat dates, NumberFormat units) {
    final pricedOn = position.pricedOn;
    final identity = [if (position.ticker != null) position.ticker!, position.isin, position.account].join(' · ');
    final unitCount = position.quantity == null ? '—' : units.format(position.quantity);
    final details = <Widget>[
      _detail(context, LocaleKeys.workspaceFinance_quantity.tr(), unitCount),
      _detail(context, LocaleKeys.workspaceFinance_invested.tr(), _money(position.capital)),
      _detail(context, LocaleKeys.workspaceFinance_quote.tr(), _money(position.price)),
      if (pricedOn != null) _detail(context, LocaleKeys.workspaceFinance_priceDate.tr(), dates.format(pricedOn)),
    ];
    return _entry(context, title: position.name, subtitle: identity, value: _money(position.value), details: details);
  }

  Widget _executions(BuildContext context, DateFormat dates, NumberFormat units) {
    final rows = [
      for (final execution in report.executions) _execution(context, execution, dates, units),
    ];
    return FinancePanel(title: LocaleKeys.workspaceFinance_securityOperations.tr(), child: _list(rows));
  }

  Widget _execution(BuildContext context, FinanceExecution execution, DateFormat dates, NumberFormat units) {
    final kind = execution.isBonus ? LocaleKeys.workspaceFinance_securityBonus.tr() : LocaleKeys.workspaceFinance_securityPurchase.tr();
    final identity = [dates.format(execution.date), kind, execution.account, if (execution.isin != null) execution.isin!].join(' · ');
    final details = <Widget>[
      _detail(context, LocaleKeys.workspaceFinance_invested.tr(), _money(execution.capital)),
      _detail(context, LocaleKeys.workspaceFinance_fees.tr(), _money(execution.fee)),
      _detail(context, LocaleKeys.workspaceFinance_quantity.tr(), execution.quantity == null ? '—' : units.format(execution.quantity)),
    ];
    return _entry(context, title: execution.name, subtitle: identity, value: _money(execution.outlay), details: details);
  }

  Widget _plan(BuildContext context, DateFormat dates) {
    final rows = [
      for (final installment in report.plan) _installment(context, installment, dates),
    ];
    return FinancePanel(title: LocaleKeys.workspaceFinance_investmentPlan.tr(), child: _list(rows));
  }

  Widget _installment(BuildContext context, FinanceInstallment installment, DateFormat dates) {
    final status = installment.completed ? LocaleKeys.workspaceFinance_securityExecuted.tr() : LocaleKeys.workspaceFinance_planned.tr();
    final subtitle = [dates.format(installment.date), installment.component, if (installment.instrument != null) installment.instrument!, status].join(' · ');
    final details = [
      _detail(context, LocaleKeys.workspaceFinance_plannedCapital.tr(), _money(installment.capital)),
    ];
    return _entry(context, title: installment.plan, subtitle: subtitle, value: _money(installment.completed ? installment.actual : installment.capital), details: details);
  }

  Widget _detail(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    final caption = Text(label, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant));
    final data = Text(value, style: theme.textTheme.labelMedium);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [caption, data]);
  }

  Widget _entry(BuildContext context, {required String title, required String subtitle, required String value, required List<Widget> details}) {
    final theme = Theme.of(context);
    final name = Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700));
    final amount = Text(value, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700));
    final header = Row(spacing: 10, children: [Expanded(child: name), amount]);
    final meta = Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant));
    final row = Wrap(spacing: 24, runSpacing: 8, children: details);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [header, meta, row]);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: content);
  }

  Widget _list(List<Widget> rows) {
    if (rows.isEmpty) return Text(LocaleKeys.workspaceFinance_noInvestmentRecords.tr());
    return Column(children: [for (var index = 0; index < rows.length; index++) ...[if (index != 0) const Divider(height: 1), rows[index]]]);
  }
}
