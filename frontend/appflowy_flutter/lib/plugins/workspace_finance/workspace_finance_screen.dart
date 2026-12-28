import 'dart:async';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/shared/settings/show_settings.dart';
import 'package:appflowy/workspace/application/settings/settings_dialog_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'finance_activity.dart';
import 'finance_budget_panel.dart';
import 'finance_charts.dart';
import 'finance_investments.dart';
import 'finance_movement_editor.dart';
import 'finance_repository.dart';
import 'finance_sidebar.dart';

class WorkspaceFinanceScreen extends StatefulWidget {
  const WorkspaceFinanceScreen({super.key, this.repository = const FinanceRepository(), this.sidebarWidth = HomeSizes.minimumSidebarWidth});

  final FinanceRepository repository;
  final double sidebarWidth;

  @override
  State<WorkspaceFinanceScreen> createState() => _WorkspaceFinanceScreenState();
}

class _WorkspaceFinanceScreenState extends State<WorkspaceFinanceScreen> {
  late DateTime _month;
  late Future<FinanceDashboard> _dashboard;
  Future<FinanceInvestments>? _investments;
  FinanceSection _section = FinanceSection.overview;
  late final StreamSubscription<void> _categoryChanges;
  final _search = TextEditingController();
  Timer? _searchDelay;
  String? _status;
  FinanceMovementSort _sort = FinanceMovementSort.newest;
  int _limit = 8;
  bool _changing = false;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _month = DateTime(today.year, today.month);
    _dashboard = widget.repository.load(_month);
    _categoryChanges = widget.repository.categoryChanges.listen((_) => _reload());
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _search.dispose();
    unawaited(_categoryChanges.cancel());
    super.dispose();
  }

  void _selectSection(FinanceSection section) {
    if (_section == section) return;
    setState(() {
      _section = section;
      if (section == FinanceSection.investments) {
        _investments ??= widget.repository.loadInvestments();
      }
    });
  }

  void _refreshSection() {
    if (_section != FinanceSection.investments) {
      _reload();
      return;
    }
    final investments = widget.repository.loadInvestments();
    setState(() {
      _investments = investments;
    });
  }

  void _selectMonth(DateTime month) {
    if (month == _month) return;
    setState(() {
      _month = month;
      _limit = 8;
      _dashboard = widget.repository.load(month, limit: _limit, query: _query);
    });
  }

  void _reload() {
    _searchDelay?.cancel();
    final dashboard = widget.repository.load(_month, limit: _limit, query: _query);
    setState(() {
      _dashboard = dashboard;
    });
  }

  FinanceMovementQuery get _query => FinanceMovementQuery(search: _search.text, status: _status, sort: _sort);

  void _searchChanged(String value) {
    _searchDelay?.cancel();
    _searchDelay = Timer(const Duration(milliseconds: 250), _applyQuery);
  }

  void _statusChanged(String? status) {
    _status = status;
    _applyQuery();
  }

  void _sortChanged(FinanceMovementSort sort) {
    _sort = sort;
    _applyQuery();
  }

  void _applyQuery() {
    _limit = 8;
    _reload();
  }

  void _showMore() {
    _limit += 16;
    _reload();
  }

  Future<void> _edit(FinanceDashboard report, [FinanceMovement? movement]) async {
    final now = DateTime.now();
    final initialDate = DateTime(now.year, now.month) == _month ? now : _month;
    final editor = FinanceMovementEditor(repository: widget.repository, report: report, initialDate: initialDate, movement: movement);
    final date = await showDialog<DateTime>(context: context, barrierDismissible: false, builder: (_) => editor);
    if (!mounted || date == null) return;
    final month = DateTime(date.year, date.month);
    if (month == _month) {
      _reload();
    } else {
      _selectMonth(month);
    }
  }

  Future<void> _remove(FinanceMovement movement) async {
    if (_changing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final cancel = TextButton(onPressed: () => Navigator.pop(context, false), child: Text(LocaleKeys.workspaceFinance_cancel.tr()));
        final remove = FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(LocaleKeys.workspaceFinance_removeMovement.tr()));
        return AlertDialog(title: Text(LocaleKeys.workspaceFinance_removePrompt.tr()), content: Text(movement.description), actions: [cancel, remove]);
      },
    );
    if (!mounted || confirmed != true || _changing) return;
    _changing = true;
    try {
      await widget.repository.remove(movement);
      if (!mounted) return;
      _reload();
      final undo = SnackBarAction(label: LocaleKeys.workspaceFinance_undo.tr(), onPressed: () => _restore(movement));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(LocaleKeys.workspaceFinance_removed.tr()), action: undo));
    } catch (error) {
      _showWriteError(error);
    } finally {
      _changing = false;
    }
  }

  Future<void> _restore(FinanceMovement movement) async {
    try {
      await widget.repository.restore(movement);
      if (mounted) _reload();
    } catch (error) {
      _showWriteError(error);
    }
  }

  void _showWriteError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(financeWriteError(error))));
    if (error is FinanceUnavailable && error.staleMovement) _reload();
  }

  void _openSettings() {
    final workspace = context.read<UserWorkspaceBloc>();
    showSettingsDialog(context, workspace.state.userProfile, workspace, SettingsPage.finance);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(color: colors.surfaceContainerLow, child: LayoutBuilder(builder: _workspace));
  }

  Widget _workspace(BuildContext context, BoxConstraints constraints) {
    final compact = constraints.maxWidth - widget.sidebarWidth < 480;
    final sidebar = FinanceSidebar(section: _section, onSelected: _selectSection, compact: compact);
    final content = LayoutBuilder(builder: (context, constraints) => _layout(context, constraints, compact: compact));
    if (compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [sidebar, Expanded(child: content)]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SizedBox(width: widget.sidebarWidth, child: sidebar), Expanded(child: content)]);
  }

  Widget _layout(BuildContext context, BoxConstraints constraints, {required bool compact}) {
    final padding = constraints.maxWidth < 720 ? 18.0 : 32.0;
    final locale = context.locale.toString();
    final currency = NumberFormat.simpleCurrency(locale: locale, name: 'EUR');
    final header = _header(context, locale);
    final report = _section == FinanceSection.investments
        ? FutureBuilder<FinanceInvestments>(future: _investments, builder: (context, snapshot) => _investmentReport(snapshot, currency))
        : FutureBuilder<FinanceDashboard>(future: _dashboard, builder: (context, snapshot) => _report(snapshot, currency));
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, const SizedBox(height: 20), report]);
    final centered = Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1340), child: content));
    final top = compact ? 18.0 : HomeSizes.topBarHeight + 18;
    return SingleChildScrollView(key: PageStorageKey(_section), padding: EdgeInsets.fromLTRB(padding, top, padding, 28), child: centered);
  }

  Widget _header(BuildContext context, String locale) {
    final theme = Theme.of(context);
    final overview = _section == FinanceSection.overview;
    final label = overview ? LocaleKeys.workspaceFinance_title.tr() : _section.label.tr();
    final title = Text(label, style: theme.textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -1.2));
    final labels = [
      Semantics(header: true, child: title),
      const SizedBox(height: 3),
      if (overview) Text(LocaleKeys.workspaceFinance_basis.tr(), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    ];
    final titleBlock = Column(crossAxisAlignment: CrossAxisAlignment.start, children: labels);
    final month = DateFormat.yMMMM(locale).format(_month);
    final monthText = Text(month, textAlign: TextAlign.center, style: theme.textTheme.labelLarge);
    final previous = IconButton(tooltip: LocaleKeys.workspaceFinance_previous.tr(), onPressed: _month.year > 1902 ? () => _selectMonth(DateTime(_month.year, _month.month - 1)) : null, icon: const Icon(Icons.chevron_left));
    final next = IconButton(tooltip: LocaleKeys.workspaceFinance_next.tr(), onPressed: _month.year < 9998 ? () => _selectMonth(DateTime(_month.year, _month.month + 1)) : null, icon: const Icon(Icons.chevron_right));
    final picker = Row(mainAxisSize: MainAxisSize.min, children: [previous, ConstrainedBox(constraints: const BoxConstraints(minWidth: 125), child: monthText), next]);
    final border = Border.all(color: theme.colorScheme.outlineVariant);
    final monthControls = DecoratedBox(decoration: BoxDecoration(border: border, color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(10)), child: picker);
    final reload = IconButton(tooltip: LocaleKeys.workspaceFinance_refresh.tr(), onPressed: _refreshSection, icon: const Icon(Icons.refresh_outlined));
    final settings = IconButton(tooltip: LocaleKeys.settings_title.tr(), onPressed: _openSettings, icon: const Icon(Icons.settings_outlined));
    final controls = Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [if (_section != FinanceSection.investments) monthControls, reload, settings]);
    return Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 20, runSpacing: 12, children: [titleBlock, controls]);
  }

  Widget _report(AsyncSnapshot<FinanceDashboard> snapshot, NumberFormat currency) {
    final report = snapshot.data;
    final loading = snapshot.connectionState == ConnectionState.waiting;
    if (loading && report?.selected.month != _month) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 56), child: Center(child: CircularProgressIndicator()));
    }
    if (report == null) return _dataError(snapshot.error);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      return switch (_section) {
        FinanceSection.overview => _dashboardLayout(report, currency, width, loading),
        FinanceSection.transactions => _activity(report, currency, loading),
        FinanceSection.budgeting => _budgeting(report, currency, width),
        FinanceSection.investments => const SizedBox.shrink(),
      };
    },);
  }

  Widget _investmentReport(AsyncSnapshot<FinanceInvestments> snapshot, NumberFormat currency) {
    if (snapshot.data case final report?) return FinanceInvestmentsView(report: report, currency: currency);
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 56), child: Center(child: CircularProgressIndicator()));
    }
    return _dataError(snapshot.error);
  }

  Widget _dataError(Object? error) {
    final notConfigured = error is FinanceUnavailable && error.notConfigured;
    final message = notConfigured ? LocaleKeys.workspaceFinance_configurationMissing.tr() : LocaleKeys.workspaceFinance_dataUnavailable.tr();
    final retry = TextButton(onPressed: _refreshSection, child: Text(LocaleKeys.workspaceFinance_retry.tr()));
    final status = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [Text(message), retry]);
    return FinancePanel(title: LocaleKeys.workspaceFinance_dataSource.tr(), child: status);
  }

  Widget _budgeting(FinanceDashboard report, NumberFormat currency, double width) {
    final budgets = FinanceBudgetPanel(report: report, currency: currency, repository: widget.repository, onChanged: _reload);
    final categories = FinanceCategories(categories: report.categories, total: report.selected.expenses, currency: currency);
    final total = report.budgets.fold<num>(0, (sum, budget) => sum + budget.amount);
    final budgetedIds = report.budgets.map((budget) => budget.categoryId).toSet();
    final spent = report.categories.where((category) => budgetedIds.contains(category.id)).fold<num>(0, (sum, category) => sum + category.amount);
    final figures = Wrap(spacing: 28, runSpacing: 12, children: [
      _budgetFigure(LocaleKeys.workspaceFinance_expenses.tr(), currency.format(report.selected.expenses)),
      _budgetFigure(LocaleKeys.workspaceFinance_allocatedBudget.tr(), budgetedIds.isEmpty ? '—' : currency.format(total)),
      _budgetFigure(LocaleKeys.workspaceFinance_budgetedSpending.tr(), budgetedIds.isEmpty ? '—' : currency.format(spent)),
      _budgetFigure(LocaleKeys.workspaceFinance_remainingBudget.tr(), budgetedIds.isEmpty ? '—' : currency.format(total - spent)),
    ],);
    final summary = FinancePanel(title: LocaleKeys.workspaceFinance_budgetSummary.tr(), child: figures);
    return _stack([summary, _pair(budgets, categories, horizontal: width >= 620)]);
  }

  Widget _budgetFigure(String label, String value) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [Text(label, style: theme.textTheme.labelMedium), Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))]);
  }

  Widget _dashboardLayout(FinanceDashboard report, NumberFormat currency, double width, bool loading) {
    final desktop = width >= 1080;
    final paired = width >= 650;
    final overview = _overview(report, currency, width);
    final trend = FinanceTrend(months: report.months, currency: currency, selectMonth: _selectMonth);
    final cashFlow = FinanceTrend(months: report.months, currency: currency, selectMonth: _selectMonth, cashFlow: true);
    final categories = FinanceCategories(categories: report.categories, total: report.selected.expenses, currency: currency);
    final budgets = FinanceBudgetPanel(report: report, currency: currency, repository: widget.repository, onChanged: _reload);
    final activity = _activity(report, currency, loading);
    final trends = _pair(trend, cashFlow, horizontal: paired);
    final breakdown = _pair(categories, budgets, horizontal: paired && !desktop);
    final analysis = desktop ? _pair(_stack([trends, activity]), breakdown, horizontal: true, firstFlex: 7, secondFlex: 3) : _stack([trends, breakdown, activity]);
    return _stack([overview, analysis]);
  }

  Widget _activity(FinanceDashboard report, NumberFormat currency, bool loading) {
    return FinanceActivity(
      report: report,
      currency: currency,
      search: _search,
      query: _query,
      onSearch: _searchChanged,
      onStatus: _statusChanged,
      onSort: _sortChanged,
      onAdd: () => _edit(report),
      onEdit: (movement) => _edit(report, movement),
      onRemove: _remove,
      onMore: !loading && report.movementCount > report.recent.length && _limit < 2000 ? _showMore : null,
    );
  }

  Widget _pair(Widget left, Widget right, {required bool horizontal, int firstFlex = 1, int secondFlex = 1}) {
    if (!horizontal) return _stack([left, right]);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [Expanded(flex: firstFlex, child: left), Expanded(flex: secondFlex, child: right)]);
  }

  Widget _stack(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: children);

  Widget _overview(FinanceDashboard report, NumberFormat currency, double width) {
    final metrics = [
      _metric(report, currency, LocaleKeys.workspaceFinance_balance.tr(), Icons.account_balance_wallet_outlined, financeIncome, (month) => month.balance, highlight: true),
      _metric(report, currency, LocaleKeys.workspaceFinance_income.tr(), Icons.south_west_rounded, financeIncome, (month) => month.income),
      _metric(report, currency, LocaleKeys.workspaceFinance_expenses.tr(), Icons.north_east_rounded, financeExpenses, (month) => month.expenses),
      _metric(report, currency, LocaleKeys.workspaceFinance_savings.tr(), Icons.savings_outlined, financeSavings, (month) => month.savings),
    ];
    final columns = width >= 870 ? 4 : width >= 300 ? 2 : 1;
    final cardWidth = (width - (columns - 1) * 12) / columns;
    return Wrap(spacing: 12, runSpacing: 12, children: [for (final metric in metrics) SizedBox(width: cardWidth, child: metric)]);
  }

  Widget _metric(FinanceDashboard report, NumberFormat currency, String label, IconData icon, Color accent, num Function(FinanceMonth) read, {bool highlight = false}) {
    final values = report.months.map((month) => read(month).toDouble()).toList();
    final delta = values.last - values[values.length - 2];
    final change = '${delta > 0 ? '+' : ''}${currency.format(delta)}';
    final comparison = LocaleKeys.workspaceFinance_previousComparison.tr(namedArgs: {'difference': change});
    return _Metric(label: label, value: currency.format(values.last), comparison: comparison, history: values, icon: icon, accent: accent, highlight: highlight);
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.comparison, required this.history, required this.icon, required this.accent, this.highlight = false});

  final String label;
  final String value;
  final String comparison;
  final List<double> history;
  final IconData icon;
  final Color accent;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = highlight ? Colors.white : colors.onSurface;
    final secondary = highlight ? const Color(0xFFB7DDCF) : colors.onSurfaceVariant;
    final background = highlight ? const Color(0xFF173F39) : colors.surface;
    final labelText = Text(label, style: theme.textTheme.bodySmall?.copyWith(color: secondary, fontWeight: FontWeight.w600));
    final leading = Icon(icon, size: 16, color: highlight ? secondary : accent);
    final heading = Row(spacing: 7, children: [leading, Flexible(child: labelText)]);
    final amount = Text(value, maxLines: 1, style: theme.textTheme.headlineSmall?.copyWith(color: foreground, fontWeight: FontWeight.w700, letterSpacing: -0.5));
    final valueText = FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: amount);
    final sparkline = ExcludeSemantics(child: FinanceSparkline(values: history, color: highlight ? secondary : accent));
    final valueRow = LayoutBuilder(builder: (context, constraints) => Row(spacing: 8, children: [Expanded(child: valueText), if (constraints.maxWidth >= 170) sparkline]));
    final change = Text(comparison, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: secondary));
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [heading, valueRow, change]);
    final border = Border.all(color: highlight ? background : colors.onSurface.withValues(alpha: 0.1));
    final frame = BoxDecoration(color: background, borderRadius: BorderRadius.circular(16), border: border);
    return Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13), decoration: frame, child: content);
  }
}
