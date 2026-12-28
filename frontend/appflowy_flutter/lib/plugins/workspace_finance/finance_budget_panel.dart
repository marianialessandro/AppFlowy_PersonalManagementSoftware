import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'finance_charts.dart';
import 'finance_movement_editor.dart';
import 'finance_repository.dart';

class FinanceBudgetPanel extends StatelessWidget {
  const FinanceBudgetPanel({super.key, required this.report, required this.currency, required this.repository, required this.onChanged});

  final FinanceDashboard report;
  final NumberFormat currency;
  final FinanceRepository repository;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final expenseCategories = report.choices.where((category) => category.direction == 'expense');
    final byId = {for (final category in expenseCategories) category.id: category};
    final unplanned = expenseCategories.where((category) => !report.budgets.any((budget) => budget.categoryId == category.id)).toList();
    final spending = {for (final category in report.categories) category.id: category.amount};
    final rows = [
      for (final budget in report.budgets)
        if (byId[budget.categoryId] case final category?)
          _budget(context, category, budget, spending[budget.categoryId] ?? 0),
    ];
    final add = IconButton(tooltip: LocaleKeys.workspaceFinance_newBudget.tr(), onPressed: unplanned.isEmpty ? null : () => _edit(context, unplanned), icon: const Icon(Icons.add, size: 20));
    final body = rows.isEmpty
        ? TextButton.icon(onPressed: unplanned.isEmpty ? null : () => _edit(context, unplanned), icon: const Icon(Icons.add), label: Text(LocaleKeys.workspaceFinance_newBudget.tr()))
        : Column(spacing: 14, children: rows);
    final empty = unplanned.isEmpty ? LocaleKeys.workspaceFinance_noBudgetCategories.tr() : LocaleKeys.workspaceFinance_budgetDescription.tr();
    return FinancePanel(title: LocaleKeys.workspaceFinance_budget.tr(), subtitle: empty, trailing: rows.isEmpty ? null : add, child: body);
  }

  Widget _budget(BuildContext context, FinanceChoice category, FinanceBudget budget, num spent) {
    final theme = Theme.of(context);
    final used = spent / budget.amount;
    final label = Text(category.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall);
    final percent = NumberFormat.percentPattern(context.locale.toString()).format(used);
    final edit = IconButton(tooltip: LocaleKeys.workspaceFinance_editBudget.tr(), visualDensity: VisualDensity.compact, onPressed: () => _edit(context, [category], budget: budget), icon: const Icon(Icons.edit_outlined, size: 15));
    final amount = LocaleKeys.workspaceFinance_budgetSpent.tr(namedArgs: {'spent': currency.format(spent), 'budget': currency.format(budget.amount)});
    final progress = LinearProgressIndicator(value: used.clamp(0, 1).toDouble(), minHeight: 5, borderRadius: BorderRadius.circular(4), color: used > 1 ? financeExpenses : financeIncome);
    final heading = Row(children: [Expanded(child: label), Text(percent, style: theme.textTheme.labelMedium), edit]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 5, children: [heading, progress, Text(amount, style: theme.textTheme.bodySmall)]);
  }

  Future<void> _edit(BuildContext context, List<FinanceChoice> categories, {FinanceBudget? budget}) async {
    final editor = _BudgetEditor(month: report.selected.month, categories: categories, budget: budget, repository: repository);
    final changed = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => editor);
    if (context.mounted && changed == true) onChanged();
  }
}

class _BudgetEditor extends StatefulWidget {
  const _BudgetEditor({required this.month, required this.categories, required this.repository, this.budget});

  final DateTime month;
  final List<FinanceChoice> categories;
  final FinanceRepository repository;
  final FinanceBudget? budget;

  @override
  State<_BudgetEditor> createState() => _BudgetEditorState();
}

class _BudgetEditorState extends State<_BudgetEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late int _categoryId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: widget.budget?.amountText);
    _categoryId = widget.budget?.categoryId ?? widget.categories.first.id;
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.budget != null;
    final title = editing ? LocaleKeys.workspaceFinance_editBudget.tr() : LocaleKeys.workspaceFinance_newBudget.tr();
    final categories = [for (final category in widget.categories) DropdownMenuItem(value: category.id, child: Text(category.name, overflow: TextOverflow.ellipsis))];
    final choice = DropdownButtonFormField<int>(value: _categoryId, isExpanded: true, items: categories, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_category.tr()), onChanged: _saving || editing ? null : _select);
    final amount = TextFormField(autofocus: true, controller: _amount, enabled: !_saving, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_amount.tr()), keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: _validate);
    final month = DateFormat.yMMMM(context.locale.toString()).format(widget.month);
    final fields = [Text(month), choice, amount, if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))];
    final form = Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, spacing: 10, children: fields));
    final cancel = TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(LocaleKeys.workspaceFinance_cancel.tr()));
    final remove = TextButton(onPressed: _saving ? null : () => _commit(remove: true), child: Text(LocaleKeys.workspaceFinance_removeBudget.tr()));
    final save = FilledButton(onPressed: _saving ? null : () => _commit(), child: Text(LocaleKeys.workspaceFinance_save.tr()));
    final dialog = AlertDialog(scrollable: true, title: Text(title), content: SizedBox(width: 350, child: form), actions: [if (editing) remove, cancel, save]);
    return PopScope(canPop: !_saving, child: dialog);
  }

  void _select(int? id) {
    if (id == null) return;
    setState(() {
      _categoryId = id;
    });
  }

  String? _validate(String? value) {
    final amount = value?.trim().replaceAll(',', '.') ?? '';
    final valid = RegExp(r'^[0-9]{1,16}(\.[0-9]{1,2})?$').hasMatch(amount) && RegExp('[1-9]').hasMatch(amount);
    return valid ? null : LocaleKeys.workspaceFinance_invalidBudget.tr();
  }

  Future<void> _commit({bool remove = false}) async {
    if (_saving || (!remove && !_form.currentState!.validate())) return;
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      if (remove) {
        await widget.repository.removeBudget(widget.month, _categoryId);
      } else {
        final amount = _amount.text.trim().replaceAll(',', '.');
        await widget.repository.setBudget(widget.month, _categoryId, amount);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = financeWriteError(error);
        _saving = false;
      });
    }
  }
}
