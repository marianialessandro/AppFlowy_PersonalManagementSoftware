part of 'workspace_meetings_screen.dart';

String _filterFieldLabel(MeetingFilterField field) => _label(field == MeetingFilterField.title ? 'meetingTitle' : field.name);

String _viewName(MeetingView view) => view.id == 1 ? _label('overviewView') : view.name;

IconData _viewIcon(MeetingView view) => view.scopeContextId != null ? Icons.account_tree_outlined : view.groupByStatus ? Icons.view_agenda_outlined : Icons.table_rows_outlined;

class _MeetingViewsToolbar extends StatelessWidget {
  const _MeetingViewsToolbar({
    required this.views,
    required this.active,
    required this.contexts,
    required this.tabsController,
    required this.showFilters,
    required this.showSorts,
    required this.searchController,
    required this.onSearch,
    required this.onSelect,
    required this.onNewView,
    required this.onFilter,
    required this.onSort,
    required this.onViewSettings,
    required this.onNewEntry,
  });

  final List<MeetingView> views;
  final MeetingView active;
  final MeetingContextTree contexts;
  final ScrollController tabsController;
  final bool showFilters;
  final bool showSorts;
  final TextEditingController searchController;
  final ValueChanged<String> onSearch;
  final ValueChanged<MeetingView> onSelect;
  final VoidCallback onNewView;
  final VoidCallback onFilter;
  final VoidCallback onSort;
  final VoidCallback? onViewSettings;
  final VoidCallback onNewEntry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AFViewControlTheme(context);
    final tabList = SingleChildScrollView(
      controller: tabsController,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final view in views)
            Padding(
              key: ValueKey(view.key),
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(
                label: Text(_viewName(view)),
                tooltip: view.scopeContextId == null ? null : contexts.path(view.scopeContextId),
                avatar: Icon(_viewIcon(view), size: 15),
                labelStyle: TextStyle(color: view.key == active.key ? colors.selectedText : colors.text, fontSize: 13),
                selectedColor: colors.selectedFill,
                backgroundColor: colors.panel,
                side: BorderSide(color: colors.border),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: view.key == active.key,
                onSelected: (_) => onSelect(view),
              ),
            ),
        ],
      ),
    );
    final scrollableTabs = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(controller: tabsController, thumbVisibility: true, child: tabList),
    );
    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: scrollableTabs),
        IconButton(onPressed: onNewView, tooltip: _label('newView'), icon: const Icon(Icons.add, size: 20)),
      ],
    );
    final filter = IconButton(
      key: const ValueKey('meetings-view-filters'),
      tooltip: _label('filters'),
      onPressed: onFilter,
      isSelected: showFilters,
      style: IconButton.styleFrom(backgroundColor: showFilters ? colors.selectedFill : null, minimumSize: const Size.square(34), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Icon(Icons.filter_list, size: 19, color: colors.text, semanticLabel: _label('filters')),
      selectedIcon: Icon(Icons.filter_list, size: 19, color: colors.selectedText, semanticLabel: _label('filters')),
    );
    final sort = IconButton(
      key: const ValueKey('meetings-view-sort'),
      tooltip: _label('sort'),
      onPressed: onSort,
      isSelected: showSorts,
      style: IconButton.styleFrom(backgroundColor: showSorts ? colors.selectedFill : null, minimumSize: const Size.square(34), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Icon(Icons.swap_vert, size: 19, color: colors.text, semanticLabel: _label('sort')),
      selectedIcon: Icon(Icons.swap_vert, size: 19, color: colors.selectedText, semanticLabel: _label('sort')),
    );
    final hasBaseFilters = onViewSettings != null && !active.filters.isEmpty;
    final settings = IconButton(
      key: const ValueKey('meetings-view-settings'),
      tooltip: _label('viewSettings'),
      onPressed: onViewSettings,
      style: IconButton.styleFrom(backgroundColor: hasBaseFilters ? colors.selectedFill : null, minimumSize: const Size.square(34), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Icon(Icons.tune, size: 19, color: hasBaseFilters ? colors.selectedText : null, semanticLabel: _label('viewSettings')),
    );
    final search = TextField(
      key: const ValueKey('meetings-search'),
      controller: searchController,
      style: theme.textTheme.bodyMedium?.copyWith(color: colors.text, fontSize: 13),
      decoration: colors.input(_label('search'), icon: Icons.search).copyWith(
        suffixIcon: searchController.text.isEmpty ? null : IconButton(
          tooltip: _label('clearSearch'),
          onPressed: () {
            searchController.clear();
            onSearch('');
          },
          icon: Icon(Icons.close, size: 16, color: colors.secondary),
        ),
        suffixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      ),
      onChanged: onSearch,
    );
    final actionFill = colors.theme.fillColorScheme.themeThick;
    final actionText = afLegibleColor(colors.theme.textColorScheme.onFill, actionFill, colors.text);
    final add = FilledButton.icon(
      key: const ValueKey('meetings-new-entry'),
      onPressed: onNewEntry,
      style: FilledButton.styleFrom(backgroundColor: actionFill, foregroundColor: actionText, minimumSize: const Size(0, 34), tapTargetSize: MaterialTapTargetSize.shrinkWrap, padding: const EdgeInsets.symmetric(horizontal: 10), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7))),
      icon: Icon(Icons.add, size: 16, color: actionText),
      label: Text(_label('newMeeting')),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 660) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: AlignmentDirectional.centerStart, child: tabs),
              const SizedBox(height: 8),
              Row(children: [filter, sort, settings, const SizedBox(width: 8), Expanded(child: search), const SizedBox(width: 8), add]),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: tabs),
            const SizedBox(width: 8),
            filter,
            sort,
            settings,
            const SizedBox(width: 8),
            SizedBox(width: 240, child: search),
            const SizedBox(width: 8),
            add,
          ],
        );
      },
    );
  }
}

class _NewMeetingViewDialog extends StatefulWidget {
  const _NewMeetingViewDialog({required this.repository, required this.templates, this.initialTemplate});

  final MeetingsRepository repository;
  final List<MeetingView> templates;
  final MeetingView? initialTemplate;

  @override
  State<_NewMeetingViewDialog> createState() => _NewMeetingViewDialogState();
}

class _NewMeetingViewDialogState extends State<_NewMeetingViewDialog> {
  final _name = TextEditingController();
  late final _blankTemplate = MeetingView(name: _label('blankView'));
  late MeetingView _template = widget.initialTemplate ?? _blankTemplate;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = _label('viewNameRequired'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final view = MeetingView(name: name, filters: _template.filters, orders: _template.orders, groupByStatus: _template.groupByStatus);
      final saved = await widget.repository.saveView(view);
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_label('newView')),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            enabled: !_saving,
            maxLength: 100,
            decoration: InputDecoration(labelText: _label('viewName'), errorText: _error, border: const OutlineInputBorder()),
            onSubmitted: (_) => _create(),
          ),
          DropdownButtonFormField<MeetingView>(
            key: const ValueKey('meetings-view-template'),
            value: _template,
            isExpanded: true,
            decoration: InputDecoration(labelText: _label('viewSource'), border: const OutlineInputBorder()),
            items: [
              DropdownMenuItem(value: _blankTemplate, child: Text(_blankTemplate.name)),
              for (final template in widget.templates)
                DropdownMenuItem(
                  value: template,
                  child: Row(children: [Icon(_viewIcon(template), size: 16), const SizedBox(width: 8), Expanded(child: Text(_viewName(template), overflow: TextOverflow.ellipsis))]),
                ),
            ],
            onChanged: _saving ? null : (template) {
              if (template == null) return;
              setState(() => _template = template);
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_label('close'))),
      FilledButton(onPressed: _saving ? null : _create, child: Text(_label('createView'))),
    ],
  );
}
