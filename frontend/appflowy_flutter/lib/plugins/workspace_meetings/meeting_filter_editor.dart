part of 'workspace_meetings_screen.dart';

List<MeetingFilterOperation> _operationsFor(MeetingFilterField field) {
  const empty = [MeetingFilterOperation.isEmpty, MeetingFilterOperation.isNotEmpty];
  return switch (field.kind) {
    MeetingFilterKind.text => [MeetingFilterOperation.isValue, MeetingFilterOperation.isNotValue, MeetingFilterOperation.contains, MeetingFilterOperation.doesNotContain, MeetingFilterOperation.startsWith, MeetingFilterOperation.endsWith, ...empty],
    MeetingFilterKind.choice when field == MeetingFilterField.area => [MeetingFilterOperation.contains, MeetingFilterOperation.doesNotContain, ...empty],
    MeetingFilterKind.choice => [MeetingFilterOperation.isValue, MeetingFilterOperation.isNotValue, ...empty],
    MeetingFilterKind.context => [MeetingFilterOperation.inBranch, MeetingFilterOperation.outsideBranch],
    MeetingFilterKind.date => [MeetingFilterOperation.between, MeetingFilterOperation.on, MeetingFilterOperation.before, MeetingFilterOperation.after, MeetingFilterOperation.onOrBefore, MeetingFilterOperation.onOrAfter, MeetingFilterOperation.relative],
  };
}

String _operationLabel(MeetingFilterOperation operation) => _label('filterOperation.${operation == MeetingFilterOperation.legacyExact ? 'isValue' : operation.name}');

String _relativeLabel(MeetingRelativeDate relative) => _label('relativePeriod.${relative.offset.name}.${relative.unit.name}');

String _filterValueLabel(BuildContext context, MeetingFilterRule rule, MeetingContextTree contexts) {
  final localizations = MaterialLocalizations.of(context);
  return switch (rule.field.kind) {
    MeetingFilterKind.text => rule.query,
    MeetingFilterKind.choice => rule.values.join(', '),
    MeetingFilterKind.context => contexts.path(rule.contextId),
    MeetingFilterKind.date when rule.operation == MeetingFilterOperation.relative => _relativeLabel(rule.relative),
    MeetingFilterKind.date => [if (rule.start != null) localizations.formatShortDate(rule.start!), if (rule.operation == MeetingFilterOperation.between && rule.end != null) localizations.formatShortDate(rule.end!)].join(' – '),
  };
}

String _filterCaption(BuildContext context, MeetingFilterRule rule, MeetingContextTree contexts) {
  final name = _filterFieldLabel(rule.field);
  if (!rule.isActive) return name;
  if (!rule.operation.needsValue) return '$name · ${_operationLabel(rule.operation)}';
  final value = _filterValueLabel(context, rule, contexts);
  final includeOperator = switch (rule.operation) {
    MeetingFilterOperation.legacyExact || MeetingFilterOperation.isValue || MeetingFilterOperation.contains || MeetingFilterOperation.inBranch || MeetingFilterOperation.between || MeetingFilterOperation.relative => false,
    _ => true,
  };
  return includeOperator ? '$name · ${_operationLabel(rule.operation)} $value' : '$name · $value';
}

class _MeetingChoiceMenu<T> extends StatelessWidget {
  const _MeetingChoiceMenu({required this.value, required this.values, required this.label, required this.onChanged, this.expand = false});

  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final bool expand;
  @override
  Widget build(BuildContext context) {
    final menu = MenuController();
    return AFViewPopover(
      controller: menu,
      anchor: (open) => AFViewDropdownButton(label: label(value), onPressed: open, expand: expand),
      children: [
        for (final item in values)
          MenuItemButton(closeOnActivate: false, leadingIcon: Icon(item == value ? Icons.check : null, size: 16), onPressed: () { menu.close(); onChanged(item); }, child: Text(label(item))),
      ],
    );
  }
}

class _MeetingRuleActions extends StatelessWidget {
  const _MeetingRuleActions(this.actions);

  final Map<String, VoidCallback> actions;

  @override
  Widget build(BuildContext context) {
    final menu = MenuController();
    return AFViewPopover(
      controller: menu,
      anchor: (open) => IconButton(tooltip: _label('filterActions'), onPressed: open, visualDensity: VisualDensity.compact, icon: const Icon(Icons.more_horiz, size: 20)),
      children: [
        for (final entry in actions.entries)
          MenuItemButton(
            closeOnActivate: false,
            leadingIcon: Icon(switch (entry.key) {
              'deleteFilter' || 'removeFilterRule' => Icons.delete_outline,
              'duplicateFilterRule' => Icons.copy_outlined,
              'groupFilterRule' => Icons.account_tree_outlined,
              _ => Icons.rule,
            }, size: 16,),
            style: entry.key == 'deleteFilter' || entry.key == 'removeFilterRule' ? ButtonStyle(foregroundColor: WidgetStatePropertyAll(AFViewControlTheme(context).danger)) : null,
            onPressed: () { menu.close(); entry.value(); },
            child: Text(_label(entry.key)),
          ),
      ],
    );
  }
}

class _MeetingOperatorPicker extends StatelessWidget {
  const _MeetingOperatorPicker({required this.rule, required this.onChanged, this.expand = true});

  final MeetingFilterRule rule;
  final ValueChanged<MeetingFilterRule> onChanged;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final options = _operationsFor(rule.field);
    final visibleOperation = rule.operation == MeetingFilterOperation.legacyExact ? MeetingFilterOperation.isValue : rule.operation;
    return _MeetingChoiceMenu(value: visibleOperation, values: options, label: _operationLabel, onChanged: (operation) => onChanged(rule.copyWith(operation: operation)), expand: expand);
  }
}

class _MeetingRuleEditor extends StatelessWidget {
  const _MeetingRuleEditor({required this.rule, required this.meetings, required this.contexts, required this.repository, required this.onChanged, required this.actions});

  final MeetingFilterRule rule;
  final List<Meeting> meetings;
  final MeetingContextTree contexts;
  final MeetingsRepository repository;
  final ValueChanged<MeetingFilterRule> onChanged;
  final Map<String, VoidCallback> actions;

  @override
  Widget build(BuildContext context) => AFViewPopoverPanel(
    width: rule.field.kind == MeetingFilterKind.date ? 300 : 274,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Text(_filterFieldLabel(rule.field), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: _MeetingOperatorPicker(rule: rule, onChanged: onChanged, expand: false))),
          _MeetingRuleActions(actions),
        ],),
        if (rule.operation.needsValue) ...[
          const SizedBox(height: 8),
          _MeetingRuleValue(rule: rule, meetings: meetings, contexts: contexts, repository: repository, onChanged: onChanged),
        ],
      ],
    ),
  );
}

class _MeetingRuleValue extends StatelessWidget {
  const _MeetingRuleValue({required this.rule, required this.meetings, required this.contexts, required this.repository, required this.onChanged});

  final MeetingFilterRule rule;
  final List<Meeting> meetings;
  final MeetingContextTree contexts;
  final MeetingsRepository repository;
  final ValueChanged<MeetingFilterRule> onChanged;

  @override
  Widget build(BuildContext context) => switch (rule.field.kind) {
    MeetingFilterKind.text => TextFormField(autofocus: true, initialValue: rule.query, decoration: AFViewControlTheme(context).input(_label('filterTextHint')), onChanged: (text) => onChanged(rule.copyWith(query: text))),
    MeetingFilterKind.choice => _MeetingFilterOptions(rule: rule, meetings: meetings, contexts: contexts, onChanged: onChanged),
    MeetingFilterKind.context => OutlinedButton.icon(
      icon: const Icon(Icons.account_tree_outlined, size: 17),
      style: OutlinedButton.styleFrom(foregroundColor: AFViewControlTheme(context).text, side: BorderSide(color: AFViewControlTheme(context).border)),
      label: Text(rule.contextId == null ? _label('chooseContext') : contexts.path(rule.contextId), overflow: TextOverflow.ellipsis),
      onPressed: () async {
        final chosen = await showDialog<MeetingContext>(context: context, builder: (_) => MeetingContextBrowser._picker(repository: repository, mode: _ContextDialogMode.filter, initialId: rule.contextId));
        if (chosen != null) onChanged(rule.copyWith(contextId: chosen.id));
      },
    ),
    MeetingFilterKind.date => _MeetingDateFilter(key: ValueKey(rule.operation), rule: rule, onChanged: onChanged),
  };
}

class _MeetingFilterOptions extends StatefulWidget {
  const _MeetingFilterOptions({required this.rule, required this.meetings, required this.contexts, required this.onChanged});

  final MeetingFilterRule rule;
  final List<Meeting> meetings;
  final MeetingContextTree contexts;
  final ValueChanged<MeetingFilterRule> onChanged;

  @override
  State<_MeetingFilterOptions> createState() => _MeetingFilterOptionsState();
}

class _MeetingFilterOptionsState extends State<_MeetingFilterOptions> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final rule = widget.rule;
    final values = <String>{for (final meeting in widget.meetings) ...rule.optionsFor(meeting, widget.contexts), ...rule.values}.toList()
      ..sort((first, second) => first.toLowerCase().compareTo(second.toLowerCase()));
    final matches = values.where((value) => value.toLowerCase().contains(_query)).toList();
    final colors = AFViewControlTheme(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(autofocus: true, decoration: colors.input(_label('searchFilterOptions'), icon: Icons.search), onChanged: (text) => setState(() => _query = text.trim().toLowerCase())),
        const SizedBox(height: 6),
        if (matches.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(_label('noFilterOptions'))),
        for (final value in matches)
          CheckboxListTile(
            key: ValueKey('meetings-option-$value'),
            value: rule.values.contains(value),
            dense: true,
            visualDensity: const VisualDensity(vertical: -3),
            side: BorderSide(color: colors.secondary),
            activeColor: colors.accent,
            checkColor: afLegibleColor(colors.panel, colors.accent, colors.text),
            contentPadding: const EdgeInsets.symmetric(horizontal: 2),
            controlAffinity: ListTileControlAffinity.leading,
            title: Align(alignment: AlignmentDirectional.centerStart, child: AFOptionTag(key: ValueKey('meetings-option-tag-$value'), label: value)),
            onChanged: (selected) {
              final chosen = selected == true ? [...rule.values, value] : rule.values.where((candidate) => candidate != value).toList();
              final operation = rule.operation == MeetingFilterOperation.legacyExact ? MeetingFilterOperation.isValue : rule.operation;
              widget.onChanged(rule.copyWith(values: chosen, operation: operation));
            },
          ),
        if (rule.values.isNotEmpty)
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(style: colors.action(), onPressed: () => widget.onChanged(rule.copyWith(values: const [])), child: Text(_label('clearSelection')))),
      ],
    );
  }
}

class _MeetingDateFilter extends StatefulWidget {
  const _MeetingDateFilter({super.key, required this.rule, required this.onChanged});

  final MeetingFilterRule rule;
  final ValueChanged<MeetingFilterRule> onChanged;

  @override
  State<_MeetingDateFilter> createState() => _MeetingDateFilterState();
}

class _MeetingDateFilterState extends State<_MeetingDateFilter> {
  static const _dayHeight = 28.0;
  static const _headingHeight = 25.0;

  late DateTime _focused = widget.rule.operation == MeetingFilterOperation.relative ? meetingRelativeRange(DateTime.now(), widget.rule.relative).start : widget.rule.start ?? DateTime.now();
  late DateTime? _start = widget.rule.start;
  late DateTime? _end = widget.rule.end;
  PageController? _calendar;

  @override
  void didUpdateWidget(covariant _MeetingDateFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rule.operation == MeetingFilterOperation.relative && widget.rule.relative != oldWidget.rule.relative) {
      _focused = meetingRelativeRange(DateTime.now(), widget.rule.relative).start;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rule = widget.rule;
    final relative = rule.operation == MeetingFilterOperation.relative;
    final range = rule.operation == MeetingFilterOperation.between;
    final preview = relative ? meetingRelativeRange(DateTime.now(), rule.relative) : null;
    final colors = AFViewControlTheme(context);
    final material = MaterialLocalizations.of(context);
    final firstOfMonth = DateTime(_focused.year, _focused.month);
    final daysInMonth = DateUtils.getDaysInMonth(_focused.year, _focused.month);
    final weeks = (firstOfMonth.weekday - DateTime.monday + daysInMonth + 6) ~/ 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (relative)
          Wrap(spacing: 6, runSpacing: 4, children: [
            _MeetingChoiceMenu(value: rule.relative.offset, values: MeetingDateOffset.values, label: (offset) => _label('relativeOffset.${offset.name}'), onChanged: (offset) => widget.onChanged(rule.copyWith(relative: (offset: offset, unit: rule.relative.unit)))),
            _MeetingChoiceMenu(value: rule.relative.unit, values: MeetingDateUnit.values, label: (unit) => _label('relativeUnit.${unit.name}'), onChanged: (unit) => widget.onChanged(rule.copyWith(relative: (offset: rule.relative.offset, unit: unit)))),
          ],)
        else if (range)
          Text(_start == null ? _label('selectDateRange') : _end == null ? _label('selectEndDate') : '${material.formatShortDate(_start!)} – ${material.formatShortDate(_end!)}'),
        Row(children: [
          Expanded(child: Text(material.formatMonthYear(_focused), style: Theme.of(context).textTheme.titleSmall)),
          IconButton(tooltip: _label('previousMonth'), constraints: const BoxConstraints.tightFor(width: 30, height: 32), padding: EdgeInsets.zero, onPressed: () => _calendar?.previousPage(duration: const Duration(milliseconds: 150), curve: Curves.easeOut), icon: const Icon(Icons.chevron_left, size: 19)),
          IconButton(tooltip: _label('nextMonth'), constraints: const BoxConstraints.tightFor(width: 30, height: 32), padding: EdgeInsets.zero, onPressed: () => _calendar?.nextPage(duration: const Duration(milliseconds: 150), curve: Curves.easeOut), icon: const Icon(Icons.chevron_right, size: 19)),
        ],),
        IgnorePointer(
          ignoring: relative,
          child: SizedBox(height: _headingHeight + weeks * _dayHeight, child: DatePicker(
            key: relative ? ValueKey(rule.relative) : null,
            isRange: range || relative,
            focusedDay: _focused,
            startingDayOfWeek: StartingDayOfWeek.monday,
            rowHeight: _dayHeight,
            daysOfWeekHeight: _headingHeight,
            horizontalPadding: 2,
            selectedColor: colors.accent,
            selectedForegroundColor: afLegibleColor(colors.panel, colors.accent, colors.text),
            rangeHighlightColor: colors.selectedFill,
            startDay: preview?.start ?? _start,
            endDay: preview?.end ?? _end,
            selectedDay: _start,
            onCalendarCreated: (controller) => _calendar = controller,
            onPageChanged: (day) => setState(() => _focused = day),
            onDaySelected: (day, focusedDay) {
              setState(() { _start = day; _focused = focusedDay; });
              widget.onChanged(rule.copyWith(start: day));
            },
            onRangeSelected: (start, end, focusedDay) {
              setState(() { _start = start; _end = end; _focused = focusedDay; });
              if (start != null && end != null) widget.onChanged(rule.copyWith(start: start, end: end));
            },
          ),),
        ),
        if (relative) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_label('relativeDateHelp'), style: Theme.of(context).textTheme.bodySmall)),
      ],
    );
  }
}

class _MeetingAdvancedGroupEditor extends StatelessWidget {
  const _MeetingAdvancedGroupEditor({required this.group, required this.meetings, required this.contexts, required this.repository, required this.onChanged});

  final MeetingFilterGroup group;
  final List<Meeting> meetings;
  final MeetingContextTree contexts;
  final MeetingsRepository repository;
  final ValueChanged<MeetingFilterGroup> onChanged;

  void _edit(int index, MeetingFilterNode? replacement, {bool duplicate = false}) {
    final updated = List<MeetingFilterNode>.of(group.rules);
    if (duplicate) {
      updated.insert(index + 1, updated[index]);
    } else if (replacement == null) {
      updated.removeAt(index);
    } else {
      updated[index] = replacement;
    }
    onChanged(group.copyWith(rules: updated));
  }

  void _add(MeetingFilterNode node) => onChanged(group.copyWith(rules: [...group.rules, node]));

  Widget _connector(int index) {
    if (index == 1) {
      return _MeetingChoiceMenu(value: group.matchAny, values: const [false, true], label: (matchAny) => _label(matchAny ? 'filterOr' : 'filterAnd'), onChanged: (matchAny) => onChanged(group.copyWith(matchAny: matchAny)), expand: true);
    }
    return Padding(padding: const EdgeInsetsDirectional.only(start: 6), child: Text(_label(index == 0 ? 'filterWhere' : group.matchAny ? 'filterOr' : 'filterAnd'), maxLines: 1, overflow: TextOverflow.ellipsis));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, node) in group.rules.indexed)
        Column(
          key: ValueKey((index, node is MeetingFilterRule ? node.field : null)),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (node is MeetingFilterRule)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(width: 65, child: _connector(index)),
                    const SizedBox(width: 6),
                    Expanded(child: _MeetingFieldPicker(
                      fields: MeetingFilterField.values,
                      onSelected: (field) { if (node.field != field) _edit(index, MeetingFilterRule.forField(field)); },
                      anchor: (open) => AFViewDropdownButton(label: _filterFieldLabel(node.field), onPressed: open, icon: _fieldIcon(node.field), expand: true),
                    ),),
                    const SizedBox(width: 6),
                    Expanded(child: _MeetingOperatorPicker(rule: node, onChanged: (rule) => _edit(index, rule))),
                    const SizedBox(width: 6),
                    Expanded(child: node.operation.needsValue ? AFViewPopover(
                      anchor: (open) {
                        final value = _filterValueLabel(context, node, contexts);
                        return AFViewDropdownButton(label: value.isEmpty ? _label('filterValue') : value, onPressed: open, expand: true, placeholder: value.isEmpty);
                      },
                      children: [AFViewPopoverPanel(width: node.field.kind == MeetingFilterKind.date ? 300 : 274, child: _MeetingRuleValue(rule: node, meetings: meetings, contexts: contexts, repository: repository, onChanged: (rule) => _edit(index, rule)))],
                    ) : const SizedBox.shrink(),),
                    _MeetingRuleActions({
                      'removeFilterRule': () => _edit(index, null),
                      'duplicateFilterRule': () => _edit(index, null, duplicate: true),
                      'groupFilterRule': () => _edit(index, MeetingFilterGroup(rules: [node])),
                    }),
                  ],
                ),
              )
            else if (node is MeetingFilterGroup)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
                decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 2))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    SizedBox(width: 65, child: _connector(index)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(_label('filterGroup'))),
                    _MeetingRuleActions({'removeFilterRule': () => _edit(index, null), 'duplicateFilterRule': () => _edit(index, null, duplicate: true)}),
                  ],),
                  _MeetingAdvancedGroupEditor(group: node, meetings: meetings, contexts: contexts, repository: repository, onChanged: (updated) => _edit(index, updated)),
                ],),
              ),
          ],
        ),
      Wrap(spacing: 4, children: [
        _MeetingFieldPicker(fields: MeetingFilterField.values, onSelected: (field) => _add(MeetingFilterRule.forField(field)), anchor: (open) => TextButton.icon(style: AFViewControlTheme(context).action(), onPressed: open, icon: const Icon(Icons.add, size: 16), label: Text(_label('addFilterRule')))),
        TextButton.icon(style: AFViewControlTheme(context).action(), onPressed: () => _add(const MeetingFilterGroup()), icon: const Icon(Icons.account_tree_outlined, size: 16), label: Text(_label('addFilterGroup'))),
      ],),
    ],
  );
}

class _MeetingSortEditor extends StatelessWidget {
  const _MeetingSortEditor({required this.orders, required this.onChanged});

  final List<MeetingOrder> orders;
  final ValueChanged<List<MeetingOrder>> onChanged;

  String _direction(MeetingSortField field, bool descending) => _label(switch (field.kind) {
    MeetingFilterKind.text || MeetingFilterKind.context => descending ? 'sortDescendingText' : 'sortAscendingText',
    MeetingFilterKind.date => descending ? 'sortNewestFirst' : 'sortOldestFirst',
    MeetingFilterKind.choice => descending ? 'descending' : 'ascending',
  },);

  void _replace(int index, MeetingOrder? order) {
    final updated = [...orders];
    if (order == null) {
      updated.removeAt(index);
    } else {
      updated[index] = order;
    }
    onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final available = MeetingFilterField.values.where((field) => !orders.any((order) => order.field == field)).toList();
    final colors = AFViewControlTheme(context);
    return AFViewPopoverPanel(width: 345, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_label('sort'), style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        if (orders.isNotEmpty)
          SizedBox(
            height: (orders.length * 44.0).clamp(44, 235).toDouble(),
            child: ReorderableListView.builder(
              primary: false,
              buildDefaultDragHandles: false,
              itemCount: orders.length,
              onReorder: (previous, next) {
                final updated = [...orders];
                final order = updated.removeAt(previous);
                updated.insert(next > previous ? next - 1 : next, order);
                onChanged(updated);
              },
              itemBuilder: (context, index) {
                final order = orders[index];
                return Row(key: ValueKey(order.field), children: [
                  ReorderableDragStartListener(index: index, child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.drag_indicator, color: colors.secondary))),
                  Expanded(child: _MeetingFieldPicker(fields: [order.field, ...available], onSelected: (field) => _replace(index, (field: field, descending: order.descending)), anchor: (open) => AFViewDropdownButton(label: _filterFieldLabel(order.field), onPressed: open, icon: _fieldIcon(order.field), expand: true))),
                  const SizedBox(width: 8),
                  Expanded(child: _MeetingChoiceMenu(value: order.descending, values: const [false, true], label: (descending) => _direction(order.field, descending), onChanged: (descending) => _replace(index, (field: order.field, descending: descending)), expand: true)),
                  IconButton(tooltip: _label('removeSort'), onPressed: () => _replace(index, null), icon: const Icon(Icons.close, size: 18)),
                ],);
              },
            ),
          ),
        Wrap(spacing: 8, children: [
          if (available.isNotEmpty)
            _MeetingFieldPicker(fields: available, onSelected: (field) => onChanged([...orders, (field: field, descending: false)]), anchor: (open) => TextButton.icon(style: colors.action(), onPressed: open, icon: const Icon(Icons.add, size: 16), label: Text(_label('addSort')))),
          if (orders.isNotEmpty)
            TextButton.icon(style: colors.action(destructive: true), onPressed: () => onChanged(const []), icon: const Icon(Icons.delete_outline, size: 16), label: Text(_label('deleteSort'))),
        ],),
      ],
    ),);
  }
}
