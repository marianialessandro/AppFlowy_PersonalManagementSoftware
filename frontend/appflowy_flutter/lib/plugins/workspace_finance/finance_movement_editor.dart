import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'finance_repository.dart';

final financeStatusLabels = {
  'confirmed': LocaleKeys.workspaceFinance_confirmed,
  'estimated': LocaleKeys.workspaceFinance_estimate,
  'planned': LocaleKeys.workspaceFinance_planned,
  'unreconciled': LocaleKeys.workspaceFinance_unreconciled,
  'excluded': LocaleKeys.workspaceFinance_excluded,
};

final financeKindLabels = {
  'expense': LocaleKeys.workspaceFinance_expenseKind,
  'income': LocaleKeys.workspaceFinance_incomeKind,
  'refund': LocaleKeys.workspaceFinance_refundKind,
  'transfer': LocaleKeys.workspaceFinance_transferKind,
  'in_kind_income': LocaleKeys.workspaceFinance_inKind,
};

String financeWriteError(Object error) {
  if (error is FinanceUnavailable && error.staleMovement) {
    return LocaleKeys.workspaceFinance_staleMovement.tr();
  }
  return LocaleKeys.workspaceFinance_writeFailed.tr();
}

class FinanceMovementEditor extends StatefulWidget {
  const FinanceMovementEditor({super.key, required this.repository, required this.report, required this.initialDate, this.movement});

  final FinanceRepository repository;
  final FinanceDashboard report;
  final DateTime initialDate;
  final FinanceMovement? movement;

  @override
  State<FinanceMovementEditor> createState() => _FinanceMovementEditorState();
}

class _FinanceMovementEditorState extends State<FinanceMovementEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _description;
  late final TextEditingController _amount;
  late final TextEditingController _notes;
  late DateTime _date;
  late String _kind;
  late String _status;
  late int _account;
  late int _category;
  late bool _savings;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final movement = widget.movement;
    _description = TextEditingController(text: movement?.description ?? '');
    _amount = TextEditingController(text: movement?.amountText ?? '');
    _notes = TextEditingController(text: movement?.notes ?? '');
    _date = movement?.date ?? widget.initialDate;
    _kind = movement?.kind ?? 'expense';
    _status = movement?.status ?? 'confirmed';
    _account = movement?.accountId ?? 0;
    _category = movement?.categoryId ?? 0;
    _savings = movement?.isSavings ?? false;
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.movement == null ? LocaleKeys.workspaceFinance_newMovement.tr() : LocaleKeys.workspaceFinance_editMovement.tr();
    final locale = context.locale.toString();
    final date = OutlinedButton.icon(onPressed: _saving ? null : _pickDate, icon: const Icon(Icons.calendar_today_outlined, size: 15), label: Text(DateFormat.yMMMd(locale).format(_date)));
    final description = TextFormField(controller: _description, autofocus: true, enabled: !_saving, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_description.tr()), validator: (value) => value == null || value.trim().isEmpty ? LocaleKeys.workspaceFinance_required.tr() : null);
    final amountLabel = InputDecoration(labelText: LocaleKeys.workspaceFinance_amount.tr(), helperText: LocaleKeys.workspaceFinance_amountHelp.tr());
    final amount = TextFormField(controller: _amount, enabled: !_saving, decoration: amountLabel, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), validator: _validateAmount);
    final kind = _select(LocaleKeys.workspaceFinance_kind.tr(), _kind, financeKindLabels, _changeKind);
    final status = _select(LocaleKeys.workspaceFinance_status.tr(), _status, financeStatusLabels, _changeStatus);
    final account = _choice(LocaleKeys.workspaceFinance_account.tr(), _account, widget.report.accounts, (id) => setState(() { _account = id; }));
    final direction = switch (_kind) {
      'expense' || 'refund' => 'expense',
      'income' => 'income',
      _ => 'other',
    };
    final categories = widget.report.choices.where((option) => option.direction == direction || option.id == _category);
    final category = _choice(LocaleKeys.workspaceFinance_category.tr(), _category, categories, (id) => setState(() { _category = id; }));
    final notes = TextFormField(controller: _notes, enabled: !_saving, maxLines: 2, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_notes.tr()));
    final fields = <Widget>[
      description,
      date,
      amount,
      kind,
      status,
      account,
      category,
      if (_kind == 'transfer')
        CheckboxListTile(contentPadding: EdgeInsets.zero, title: Text(LocaleKeys.workspaceFinance_savings.tr()), value: _savings, onChanged: _saving ? null : _changeSavings),
      notes,
      if (_error != null)
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ];
    final body = Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: fields));
    final cancel = TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(LocaleKeys.workspaceFinance_cancel.tr()));
    final save = FilledButton(onPressed: _saving ? null : _save, child: Text(LocaleKeys.workspaceFinance_save.tr()));
    final content = SizedBox(width: 440, child: body);
    final dialog = AlertDialog(scrollable: true, title: Text(title), content: content, actions: [cancel, save]);
    return PopScope(canPop: !_saving, child: dialog);
  }

  DropdownButtonFormField<String> _select(String label, String selected, Map<String, String> labels, ValueChanged<String?> onChanged) {
    final items = [for (final entry in labels.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value.tr()))];
    return DropdownButtonFormField(value: selected, isExpanded: true, decoration: InputDecoration(labelText: label), items: items, onChanged: _saving ? null : onChanged);
  }

  DropdownButtonFormField<int> _choice(String label, int selected, Iterable<FinanceChoice> choices, ValueChanged<int> onChanged) {
    final items = [
      DropdownMenuItem(value: 0, child: Text(LocaleKeys.workspaceFinance_none.tr())),
      for (final choice in choices)
        DropdownMenuItem(value: choice.id, child: Text(choice.name, overflow: TextOverflow.ellipsis)),
    ];
    return DropdownButtonFormField(key: ValueKey((label, selected)), value: selected, isExpanded: true, decoration: InputDecoration(labelText: label), items: items, onChanged: _saving ? null : (id) => onChanged(id ?? 0));
  }

  void _changeKind(String? kind) {
    if (kind == null || kind == _kind) return;
    setState(() {
      _kind = kind;
      _category = 0;
      if (kind != 'transfer') _savings = false;
    });
  }

  void _changeStatus(String? status) {
    if (status == null) return;
    setState(() {
      _status = status;
    });
  }

  void _changeSavings(bool? selected) {
    setState(() {
      _savings = selected ?? false;
    });
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(1901), lastDate: DateTime(9998, 12, 31));
    if (date == null || !mounted) return;
    setState(() {
      _date = date;
    });
  }

  String? _validateAmount(String? value) {
    final entered = value?.trim().replaceAll(',', '.') ?? '';
    return RegExp(r'^-?[0-9]{1,16}(\.[0-9]{1,2})?$').hasMatch(entered) ? null : LocaleKeys.workspaceFinance_invalidAmount.tr();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final notes = _notes.text.trim();
    final movement = FinanceMovement(
      id: widget.movement?.id,
      version: widget.movement?.version ?? 0,
      date: _date,
      description: _description.text.trim(),
      amountText: _amount.text.trim().replaceAll(',', '.'),
      kind: _kind,
      status: _status,
      categoryId: _category == 0 ? null : _category,
      accountId: _account == 0 ? null : _account,
      isSavings: _savings,
      notes: notes.isEmpty ? null : notes,
    );
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await widget.repository.save(movement);
      if (mounted) Navigator.pop(context, _date);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = financeWriteError(error);
        _saving = false;
      });
    }
  }
}
