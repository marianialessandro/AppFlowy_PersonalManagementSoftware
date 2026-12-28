import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/workspace_finance/finance_repository.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_body.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

const _directions = {
  'expense': LocaleKeys.workspaceFinance_expenseKind,
  'income': LocaleKeys.workspaceFinance_incomeKind,
  'other': LocaleKeys.workspaceFinance_otherCategory,
};

class SettingsFinanceView extends StatefulWidget {
  const SettingsFinanceView({super.key, this.repository = const FinanceRepository()});

  final FinanceRepository repository;

  @override
  State<SettingsFinanceView> createState() => _SettingsFinanceViewState();
}

class _SettingsFinanceViewState extends State<SettingsFinanceView> {
  late Future<List<FinanceChoice>> _categories;

  @override
  void initState() {
    super.initState();
    _categories = widget.repository.listCategories();
  }

  void _reload() {
    final categories = widget.repository.listCategories();
    setState(() {
      _categories = categories;
    });
  }

  Future<void> _create() async {
    final created = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _NewCategoryDialog(repository: widget.repository));
    if (mounted && created == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final heading = Text(LocaleKeys.workspaceFinance_categories.tr(), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700));
    final add = FilledButton.icon(onPressed: _create, icon: const Icon(Icons.add, size: 17), label: Text(LocaleKeys.workspaceFinance_newCategory.tr()));
    final controls = OverflowBar(alignment: MainAxisAlignment.spaceBetween, overflowAlignment: OverflowBarAlignment.end, spacing: 16, overflowSpacing: 8, children: [Semantics(header: true, child: heading), add]);
    final list = FutureBuilder<List<FinanceChoice>>(future: _categories, builder: _categoryList);
    return SettingsBody(title: LocaleKeys.workspaceFinance_title.tr(), description: LocaleKeys.workspaceFinance_localSource.tr(), children: [controls, list]);
  }

  Widget _categoryList(BuildContext context, AsyncSnapshot<List<FinanceChoice>> snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
      return const LinearProgressIndicator();
    }
    final categories = snapshot.data;
    if (categories == null) {
      final retry = TextButton(onPressed: _reload, child: Text(LocaleKeys.workspaceFinance_retry.tr()));
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(LocaleKeys.workspaceFinance_dataUnavailable.tr()), retry]);
    }
    if (categories.isEmpty) return Text(LocaleKeys.workspaceFinance_noCategories.tr());

    final groups = [
      for (final entry in _directions.entries)
        _group(context, entry.value.tr(), categories.where((category) => category.direction == entry.key)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 16, children: groups);
  }

  Widget _group(BuildContext context, String title, Iterable<FinanceChoice> categories) {
    if (categories.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final heading = Text(title, style: theme.textTheme.labelLarge);
    final chips = [
      for (final category in categories)
        Chip(label: Text(category.name, overflow: TextOverflow.ellipsis), visualDensity: VisualDensity.compact),
    ];
    final names = Wrap(spacing: 6, runSpacing: 4, children: chips);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [Semantics(header: true, child: heading), names]);
  }
}

class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog({required this.repository});

  final FinanceRepository repository;

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  String _direction = 'expense';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      for (final entry in _directions.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value.tr())),
    ];
    final name = TextFormField(autofocus: true, controller: _name, enabled: !_saving, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_categoryName.tr()), validator: _validateName, onFieldSubmitted: _saving ? null : (_) => _save());
    final direction = DropdownButtonFormField(value: _direction, isExpanded: true, items: items, decoration: InputDecoration(labelText: LocaleKeys.workspaceFinance_kind.tr()), onChanged: _saving ? null : _selectDirection);
    final fields = [name, direction, if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))];
    final form = Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: fields));
    final cancel = TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(LocaleKeys.workspaceFinance_cancel.tr()));
    final save = FilledButton(onPressed: _saving ? null : _save, child: Text(LocaleKeys.workspaceFinance_save.tr()));
    final dialog = AlertDialog(scrollable: true, title: Text(LocaleKeys.workspaceFinance_newCategory.tr()), content: SizedBox(width: 350, child: form), actions: [cancel, save]);
    return PopScope(canPop: !_saving, child: dialog);
  }

  void _selectDirection(String? direction) {
    if (direction == null) return;
    setState(() {
      _direction = direction;
    });
  }

  String? _validateName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) return LocaleKeys.workspaceFinance_categoryNameRequired.tr();
    if (name.runes.length > 255) return LocaleKeys.workspaceFinance_categoryNameTooLong.tr();
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.createCategory(_name.text.trim(), _direction);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final duplicate = error is FinanceUnavailable && error.duplicateCategory;
      setState(() {
        _saving = false;
        _error = duplicate ? LocaleKeys.workspaceFinance_categoryExists.tr() : LocaleKeys.workspaceFinance_categorySaveFailed.tr();
      });
    }
  }
}
