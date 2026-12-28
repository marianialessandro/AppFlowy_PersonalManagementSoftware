part of 'workspace_meetings_screen.dart';

IconData _fieldIcon(MeetingFilterField field) => switch (field.kind) {
  MeetingFilterKind.text => Icons.text_fields,
  MeetingFilterKind.choice => Icons.checklist,
  MeetingFilterKind.context => Icons.account_tree_outlined,
  MeetingFilterKind.date => Icons.calendar_today_outlined,
};

class _MeetingFilterBar extends StatefulWidget {
  const _MeetingFilterBar({super.key, required this.filters, required this.meetings, required this.contexts, required this.repository, required this.onFilters, this.showFilters = true, this.baseFilters = false, this.sort});

  final MeetingFilters filters;
  final List<Meeting> meetings;
  final MeetingContextTree contexts;
  final MeetingsRepository repository;
  final bool showFilters;
  final bool baseFilters;
  final ({List<MeetingOrder> orders, int menuRequest, ValueChanged<List<MeetingOrder>> onChanged})? sort;
  final ValueChanged<MeetingFilters> onFilters;

  @override
  State<_MeetingFilterBar> createState() => _MeetingFilterBarState();
}

class _MeetingFilterBarState extends State<_MeetingFilterBar> {
  final _quickMenus = <MeetingFilterField, MenuController>{};
  final _advancedMenu = MenuController();
  final _sortMenu = MenuController();

  MeetingFilters get _filters => widget.filters;

  @override
  void initState() {
    super.initState();
    if ((widget.sort?.menuRequest ?? 0) > 0) _openAfterBuild(_sortMenu, () => widget.sort != null);
  }

  @override
  void didUpdateWidget(covariant _MeetingFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.sort?.menuRequest ?? 0;
    if (request > 0 && request != oldWidget.sort?.menuRequest) {
      _openAfterBuild(_sortMenu, () => widget.sort != null);
    }
  }

  void _openAfterBuild(MenuController menu, bool Function() available) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && available() && !menu.isOpen) menu.open();
    });
  }

  void _updateQuick(MeetingFilterField field, MeetingFilterRule? replacement) {
    widget.onFilters(MeetingFilters(quick: [
      for (final rule in _filters.quick)
        if (rule.field != field) rule else if (replacement != null) replacement,
      if (replacement != null && _filters.quickRule(field) == null) replacement,
    ], advanced: _filters.advanced,),);
  }

  void _addQuick(MeetingFilterField field) {
    final menu = _quickMenus.putIfAbsent(field, MenuController.new);
    _updateQuick(field, MeetingFilterRule.forField(field));
    _openAfterBuild(menu, () => _filters.quickRule(field) != null);
  }

  void _updateAdvanced(MeetingFilterGroup? group) {
    widget.onFilters(MeetingFilters(quick: _filters.quick, advanced: group));
  }

  void _moveToAdvanced(MeetingFilterRule rule) {
    final group = _filters.advanced ?? const MeetingFilterGroup();
    widget.onFilters(MeetingFilters(
      quick: _filters.quick.where((candidate) => candidate.field != rule.field).toList(),
      advanced: group.copyWith(rules: [...group.rules, rule]),
    ),);
    _openAfterBuild(_advancedMenu, () => _filters.advanced != null);
  }

  @override
  Widget build(BuildContext context) {
    final sort = widget.sort;
    final orders = sort?.orders ?? const <MeetingOrder>[];
    final colors = AFViewControlTheme(context);
    final available = MeetingFilterField.values.where((field) => _filters.quickRule(field) == null).toList();
    final advanced = _filters.advanced;
    return Padding(
      padding: const EdgeInsets.only(top: 7, bottom: 3),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (sort != null)
            AFViewPopover(
              controller: _sortMenu,
              anchor: (open) => _MeetingFilterChip(
                key: const ValueKey('meetings-sort-chip'),
                label: orders.isEmpty ? _label('sort') : orders.length == 1 ? _filterFieldLabel(orders.single.field) : _label('sortCount', args: ['${orders.length}']),
                icon: orders.length == 1 ? (orders.single.descending ? Icons.arrow_downward : Icons.arrow_upward) : Icons.swap_vert,
                active: orders.isNotEmpty,
                onPressed: open,
              ),
              children: [_MeetingSortEditor(orders: orders, onChanged: sort.onChanged)],
            ),
          if (sort != null && widget.showFilters)
            SizedBox(width: 1, height: 22, child: ColoredBox(color: colors.border)),
          if (widget.showFilters && advanced != null)
            AFViewPopover(
              controller: _advancedMenu,
              anchor: (open) => _MeetingFilterChip(label: advanced.conditionCount == 1 ? _label('advancedSingleRule') : _label('advancedRuleCount', args: ['${advanced.conditionCount}']), icon: Icons.rule, active: true, onPressed: open),
              children: [
                AFViewPopoverPanel(
                  width: 530,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_label('advancedFilter'), style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 8),
                      _MeetingAdvancedGroupEditor(group: advanced, meetings: widget.meetings, contexts: widget.contexts, repository: widget.repository, onChanged: _updateAdvanced),
                      const Divider(),
                      TextButton.icon(style: colors.action(destructive: true), onPressed: () { _advancedMenu.close(); _updateAdvanced(null); }, icon: const Icon(Icons.delete_outline, size: 16), label: Text(_label('deleteFilter'))),
                    ],
                  ),
                ),
              ],
            ),
          for (final rule in widget.showFilters ? _filters.quick : const <MeetingFilterRule>[])
            AFViewPopover(
              key: ValueKey(rule.field),
              controller: _quickMenus.putIfAbsent(rule.field, MenuController.new),
              anchor: (open) => _MeetingFilterChip(key: ValueKey('meetings-${rule.field.name}-filter'), label: _filterCaption(context, rule, widget.contexts), icon: _fieldIcon(rule.field), active: rule.isActive, onPressed: open),
              children: [
                _MeetingRuleEditor(
                  rule: rule,
                  meetings: widget.meetings,
                  contexts: widget.contexts,
                  repository: widget.repository,
                  onChanged: (updated) => _updateQuick(rule.field, updated),
                  actions: {
                    'deleteFilter': () { _quickMenus[rule.field]!.close(); _updateQuick(rule.field, null); },
                    'moveToAdvanced': () { _quickMenus[rule.field]!.close(); _moveToAdvanced(rule); },
                  },
                ),
              ],
            ),
          if (widget.showFilters) _MeetingFieldPicker(
            fields: available,
            onSelected: _addQuick,
            anchor: (open) => TextButton.icon(key: ValueKey(widget.baseFilters ? 'meetings-add-base-filter' : 'meetings-add-filter'), style: colors.action(), onPressed: open, icon: const Icon(Icons.add, size: 16), label: Text(_label(widget.baseFilters ? 'addBaseFilter' : 'addFilter'))),
            footer: advanced == null ? MenuItemButton(
              leadingIcon: const Icon(Icons.rule),
              onPressed: () {
                _updateAdvanced(const MeetingFilterGroup());
                _openAfterBuild(_advancedMenu, () => _filters.advanced != null);
              },
              child: Text(_label('addAdvancedFilter')),
            ) : null,
          ),
          if (widget.showFilters && !_filters.isEmpty)
            IconButton(tooltip: _label(widget.baseFilters ? 'clearBaseFilters' : 'clearFilters'), onPressed: () => widget.onFilters(const MeetingFilters()), icon: const Icon(Icons.filter_list_off, size: 18)),
        ],
      ),
    );
  }
}

class _MeetingFilterChip extends StatelessWidget {
  const _MeetingFilterChip({super.key, required this.label, required this.icon, required this.active, required this.onPressed});

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ConstrainedBox(constraints: const BoxConstraints(maxWidth: 270), child: AFViewDropdownButton(label: label, onPressed: onPressed, icon: icon, active: active));
}

class _MeetingFieldPicker extends StatefulWidget {
  const _MeetingFieldPicker({required this.fields, required this.onSelected, required this.anchor, this.footer});

  final List<MeetingFilterField> fields;
  final ValueChanged<MeetingFilterField> onSelected;
  final Widget Function(VoidCallback) anchor;
  final Widget? footer;

  @override
  State<_MeetingFieldPicker> createState() => _MeetingFieldPickerState();
}

class _MeetingFieldPickerState extends State<_MeetingFieldPicker> {
  final _menu = MenuController();
  ValueKey<int> _searchKey = const ValueKey(0);

  @override
  Widget build(BuildContext context) => AFViewPopover(
    controller: _menu,
    anchor: (open) => widget.anchor(() {
      if (!_menu.isOpen) setState(() => _searchKey = ValueKey(_searchKey.value + 1));
      open();
    }),
    children: [
      _MeetingFieldSearch(
        key: _searchKey,
        fields: widget.fields,
        onSelected: (field) { _menu.close(); widget.onSelected(field); },
        footer: widget.footer,
      ),
    ],
  );
}

class _MeetingFieldSearch extends StatefulWidget {
  const _MeetingFieldSearch({super.key, required this.fields, required this.onSelected, this.footer});

  final List<MeetingFilterField> fields;
  final ValueChanged<MeetingFilterField> onSelected;
  final Widget? footer;

  @override
  State<_MeetingFieldSearch> createState() => _MeetingFieldSearchState();
}

class _MeetingFieldSearchState extends State<_MeetingFieldSearch> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final fields = widget.fields.where((field) => _filterFieldLabel(field).toLowerCase().contains(_query)).toList();
    return AFViewPopoverPanel(width: 250, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(autofocus: true, decoration: AFViewControlTheme(context).input(_label('searchFilterFields'), icon: Icons.search), onChanged: (value) => setState(() => _query = value.trim().toLowerCase()), onSubmitted: (_) { if (fields.isNotEmpty) widget.onSelected(fields.first); }),
        const SizedBox(height: 6),
        for (final field in fields)
          MenuItemButton(closeOnActivate: false, leadingIcon: Icon(_fieldIcon(field), size: 18), onPressed: () => widget.onSelected(field), child: Text(_filterFieldLabel(field))),
        if (fields.isEmpty) Padding(padding: const EdgeInsets.all(10), child: Text(_label('noFilterOptions'))),
        if (widget.footer != null) ...[const Divider(), widget.footer!],
      ],
    ),);
  }
}
