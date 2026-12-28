import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui show TextDirection;

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/database/widgets/row/accessory/cell_accessory.dart';
import 'package:appflowy/plugins/database/widgets/row/row_action.dart';
import 'package:appflowy/plugins/document/application/document_appearance_cubit.dart';
import 'package:appflowy/plugins/document/presentation/editor_page.dart';
import 'package:appflowy/plugins/document/presentation/editor_style.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_body.dart';
import 'package:appflowy/workspace/presentation/widgets/date_picker/widgets/date_picker.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:table_calendar/table_calendar.dart' show StartingDayOfWeek;
import 'package:url_launcher/url_launcher.dart';

import 'meetings_repository.dart';

part 'meeting_context_dialog.dart';
part 'meeting_filter_bar.dart';
part 'meeting_filter_editor.dart';
part 'meeting_notes_editor.dart';
part 'meeting_participant_picker.dart';
part 'meeting_template_editor.dart';
part 'meeting_views_toolbar.dart';

String _label(String key, {List<String>? args}) => 'workspaceMeetings.$key'.tr(args: args);

String _errorMessage(Object? error) => _label(
  switch (error) {
    MeetingsException(code: 'not_configured') => 'notConfigured',
    MeetingsException(code: 'not_found') => 'notFound',
    MeetingsException(code: 'duplicate_context') => 'duplicateContext',
    MeetingsException(code: 'duplicate_view') => 'duplicateView',
    MeetingsException(code: 'context_not_found') => 'contextNotFound',
    MeetingsException(code: 'participant_not_found') => 'participantNotFound',
    MeetingsException(code: 'invalid_participant_name') => 'invalidParticipantName',
    _ => 'databaseError',
  },
);

class WorkspaceMeetingsScreen extends StatefulWidget {
  const WorkspaceMeetingsScreen({super.key, this.repository = const MeetingsRepository()});

  final MeetingsRepository repository;

  @override
  State<WorkspaceMeetingsScreen> createState() => _WorkspaceMeetingsScreenState();
}

class _WorkspaceMeetingsScreenState extends State<WorkspaceMeetingsScreen> {
  late Future<(List<Meeting>, MeetingContextTree, List<MeetingView>)> _registry = _loadRegistry();
  final _viewTabsController = ScrollController();
  final _searchController = TextEditingController();
  String _search = '';
  MeetingViewKey? _activeViewKey;
  final _viewEdits = <MeetingViewKey, MeetingView>{};
  final _temporaryFilters = <MeetingViewKey, MeetingFilters>{};
  final _unsavedViews = <int>{};
  final _deletingViews = <int>{};
  Future<void> _viewWrites = Future.value();
  Timer? _midnight;
  bool? _filterBarVisible;
  bool _sortBarVisible = false;
  int _sortMenuRequest = 0;
  Widget? _meetingPage;

  @override
  void initState() {
    super.initState();
    MeetingsRepository.contextChanges.addListener(_reloadRegistry);
    _scheduleMidnightRefresh();
  }

  @override
  void dispose() {
    MeetingsRepository.contextChanges.removeListener(_reloadRegistry);
    _midnight?.cancel();
    _viewTabsController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _scheduleMidnightRefresh() {
    final now = DateTime.now();
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(nextDay.difference(now), () {
      setState(() {});
      _scheduleMidnightRefresh();
    });
  }

  Future<(List<Meeting>, MeetingContextTree, List<MeetingView>)> _loadRegistry() => (widget.repository.list(), widget.repository.contexts(), widget.repository.views()).wait;

  void _reload() => setState(() {
    _viewEdits.removeWhere((key, _) => key.savedId != null && !_unsavedViews.contains(key.savedId));
    _registry = _loadRegistry();
  });

  void _reloadRegistry() => setState(() => _registry = _loadRegistry());

  Future<void> _openMeeting({Meeting? meeting, int? initialContextId}) async {
    FocusScope.of(context).unfocus();
    _MeetingDraft? draft;
    await FlowyOverlay.show(
      context: context,
      builder: (context) => _MeetingPage(
        repository: widget.repository,
        meeting: meeting,
        initialContextId: initialContextId,
        onClose: () => FlowyOverlay.pop(context),
        onExpand: (current) {
          draft = current;
          FlowyOverlay.pop(context);
        },
      ),
    );
    if (!mounted) return;
    if (draft case final expandedDraft?) {
      setState(() => _meetingPage = _MeetingPage(repository: widget.repository, meeting: meeting, draft: expandedDraft, onClose: _closeMeeting));
    } else {
      _reload();
    }
  }

  void _closeMeeting() {
    setState(() => _meetingPage = null);
    _reload();
  }

  Future<void> _createView(MeetingView active, List<MeetingView> views) async {
    final templates = [
      for (final view in views)
        if ((view.id != null || view.scopeContextId != null) && !_deletingViews.contains(view.id)) _viewEdits[view.key] ?? view,
    ];
    final initialTemplate = templates.where((template) => template.key == active.key).firstOrNull;
    final created = await showDialog<MeetingView>(
      context: context,
      builder: (context) => _NewMeetingViewDialog(repository: widget.repository, templates: templates, initialTemplate: initialTemplate),
    );
    if (mounted && created != null) _recordView(created, activate: true);
  }

  Future<void> _openViewSettings(MeetingView view, List<Meeting> meetings, MeetingContextTree contexts) async {
    var draft = view.filters;
    final name = _viewName(view);
    final saved = await showDialog<MeetingFilters>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('${_label('viewSettings')} · $name'),
          scrollable: true,
          content: SizedBox(
            width: 580,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_label('baseFilters'), style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(_label('baseFiltersDescription')),
                const SizedBox(height: 5),
                _MeetingFilterBar(filters: draft, meetings: meetings, contexts: contexts, repository: widget.repository, baseFilters: true, onFilters: (filters) => update(() => draft = filters)),
              ],
            ),
          ),
          actions: [
            if (view.id != null && view.id != 1)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: () {
                  Navigator.pop(context);
                  _confirmDeleteView(view);
                },
                child: Text(LocaleKeys.grid_settings_deleteView.tr()),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
            FilledButton(onPressed: identical(draft, view.filters) ? null : () => Navigator.pop(context, draft), child: Text(_label('save'))),
          ],
        ),
      ),
    );
    if (!mounted || saved == null) return;
    _saveView((_viewEdits[view.key] ?? view).copyWith(filters: saved));
  }

  Future<void> _confirmDeleteView(MeetingView view) async {
    final id = view.id;
    if (id == null || id == 1 || _deletingViews.contains(id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(view.name),
        content: Text(LocaleKeys.grid_deleteView.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: Theme.of(context).colorScheme.onError),
            child: Text(LocaleKeys.grid_settings_deleteView.tr()),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _deletingViews.add(id));
    final repository = widget.repository;
    try {
      await _viewWrites;
      await repository.deleteView(id);
      if (!mounted) return;
      setState(() {
        _viewEdits.remove(view.key);
        _temporaryFilters.remove(view.key);
        _unsavedViews.remove(id);
        if (_activeViewKey == view.key) {
          _activeViewKey = null;
          _filterBarVisible = null;
          _sortBarVisible = false;
        }
        _registry = _registry.then((registry) {
          final (meetings, contexts, views) = registry;
          return (meetings, contexts, views.where((candidate) => candidate.id != id).toList());
        });
      });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorMessage(error))));
    } finally {
      if (mounted) setState(() => _deletingViews.remove(id));
    }
  }

  void _saveView(MeetingView view) {
    final id = view.id;
    if (_deletingViews.contains(id)) return;
    final key = view.key;
    setState(() => _viewEdits[key] = view);
    if (id == null) return;
    _unsavedViews.add(id);
    final repository = widget.repository;
    _viewWrites = _viewWrites.then((_) async {
      if (!identical(_viewEdits[key], view)) return;
      try {
        final saved = await repository.saveView(view);
        if (mounted) {
          _recordView(saved);
          if (identical(_viewEdits[key], view)) {
            _viewEdits[key] = saved;
            _unsavedViews.remove(id);
          }
        }
      } catch (error) {
        if (mounted && identical(_viewEdits[key], view)) {
          setState(() {
            _viewEdits.remove(key);
            _unsavedViews.remove(id);
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorMessage(error))));
        }
      }
    });
  }

  void _recordView(MeetingView view, {bool activate = false}) {
    setState(() {
      if (activate) _activeViewKey = view.key;
      _registry = _registry.then((registry) async {
        final (meetings, contexts, savedViews) = registry;
        final views = List<MeetingView>.of(savedViews);
        final index = views.indexWhere((candidate) => candidate.id == view.id);
        if (index < 0) {
          views.add(view);
        } else {
          views[index] = view;
        }
        return (meetings, contexts, views);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final meeting = _meetingPage;
    return IndexedStack(
      index: meeting == null ? 0 : 1,
      sizing: StackFit.expand,
      children: [
        ExcludeFocus(excluding: meeting != null, child: _registryPage(context)),
        if (meeting != null) meeting,
      ],
    );
  }

  Widget _registryPage(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, HomeSizes.topBarHeight + 20, 28, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_label('title'), style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 18),
        Expanded(
          child: FutureBuilder(
            future: _registry,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text(_errorMessage(snapshot.error)));
              final registry = snapshot.data;
              if (registry == null) return const Center(child: CircularProgressIndicator());
              final (meetings, contexts, savedViews) = registry;
              final views = [
                if (savedViews.isEmpty) MeetingView(name: _label('overviewView')),
                ...savedViews,
                ...contexts.children(null).map(MeetingView.forContext),
              ];
              final selected = views.where((view) => view.key == _activeViewKey).firstOrNull ?? views.first;
              final active = _viewEdits[selected.key] ?? selected;
              final contextFilter = active.filters.quickRule(MeetingFilterField.context);
              final newMeetingContext = contextFilter?.operation == MeetingFilterOperation.inBranch ? contextFilter?.contextId : null;
              final temporary = _temporaryFilters[active.key] ?? const MeetingFilters();
              final showFilters = _filterBarVisible ?? (!temporary.isEmpty || _sortBarVisible);
              final showSorts = _sortBarVisible || (active.orders.isNotEmpty && !listEquals(active.orders, const [MeetingView.defaultOrder]));
              final showControls = showFilters || showSorts;
              final now = DateTime.now();
              final basePredicate = active.filters.predicate(contexts, now);
              final baseMeetings = basePredicate == null ? meetings : meetings.where(basePredicate).toList();
              final filtered = _applyView(baseMeetings, contexts, active, temporary.predicate(contexts, now));
              return LayoutBuilder(
                builder: (context, constraints) {
                  final showMore = constraints.maxWidth >= 520;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _MeetingViewsToolbar(
                        views: views,
                        active: active,
                        contexts: contexts,
                        tabsController: _viewTabsController,
                        showFilters: showFilters,
                        showSorts: showSorts,
                        searchController: _searchController,
                        onSearch: (value) => setState(() => _search = value.trim().toLowerCase()),
                        onSelect: (view) => setState(() {
                          _activeViewKey = view.key;
                          _filterBarVisible = null;
                          _sortBarVisible = false;
                        }),
                        onNewView: () => _createView(active, views),
                        onViewSettings: active.id == null || _deletingViews.contains(active.id) ? null : () => _openViewSettings(active, meetings, contexts),
                        onFilter: () => setState(() => _filterBarVisible = !showFilters),
                        onSort: () => setState(() {
                          _sortBarVisible = true;
                          _sortMenuRequest++;
                        }),
                        onNewEntry: () => _openMeeting(initialContextId: newMeetingContext),
                      ),
                      if (showControls) ...[
                        const SizedBox(height: 4),
                        Divider(height: 1, color: AFViewControlTheme(context).border),
                        _MeetingFilterBar(
                          key: ValueKey(active.key),
                          filters: temporary,
                          meetings: baseMeetings,
                          contexts: contexts,
                          repository: widget.repository,
                          showFilters: showFilters,
                          sort: showSorts ? (
                            orders: active.orders,
                            menuRequest: _sortBarVisible ? _sortMenuRequest : 0,
                            onChanged: (orders) => _saveView(active.copyWith(orders: orders)),
                          ) : null,
                          onFilters: (filters) => setState(() {
                            if (filters.isEmpty) {
                              _temporaryFilters.remove(active.key);
                            } else {
                              _temporaryFilters[active.key] = filters;
                            }
                          }),
                        ),
                      ],
                      const SizedBox(height: 8),
                      _row(context, [_label('meetingTitle'), _label('date'), _label('context'), if (showMore) _label('project'), if (showMore) _label('status')]),
                      const Divider(height: 1),
                      Expanded(
                        child: filtered.isEmpty ? Center(child: Text(_label(meetings.isEmpty ? 'empty' : 'noResults'))) : _meetingRows(context, filtered, contexts, active, showMore),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );

  List<Meeting> _applyView(List<Meeting> meetings, MeetingContextTree contexts, MeetingView view, MeetingPredicate? predicate) {
    final filtered = meetings.where((meeting) {
      if (predicate != null && !predicate(meeting)) return false;
      if (_search.isEmpty) return true;
      final searchable = [meeting.title, meeting.project, meeting.area, meeting.status, contexts.path(meeting.contextId)];
      return searchable.any((value) => value.toLowerCase().contains(_search));
    }).toList();
    if (view.orders.isEmpty) return filtered;
    int compareText(String first, String second) => first.toLowerCase().compareTo(second.toLowerCase());
    filtered.sort((first, second) {
      for (final order in view.orders) {
        final field = order.field;
        final compare = field == MeetingSortField.date ? first.date.compareTo(second.date) : compareText(field.text(first, contexts), field.text(second, contexts));
        if (compare != 0) return order.descending ? -compare : compare;
      }
      return (second.id ?? 0).compareTo(first.id ?? 0);
    });
    return filtered;
  }

  Widget _meetingRows(BuildContext context, List<Meeting> meetings, MeetingContextTree contexts, MeetingView view, bool showMore) {
    Widget row(Meeting meeting) {
      final values = [meeting.title, MaterialLocalizations.of(context).formatCompactDate(meeting.date), contexts.path(meeting.contextId), if (showMore) meeting.project, if (showMore) meeting.status];
      void openMeeting() => _openMeeting(meeting: meeting);
      return FlowyHover(
        resetHoverOnRebuild: false,
        style: const HoverStyle.transparent(),
        builder: (context, hovered) => InkWell(
          onTap: openMeeting,
          child: _row(
            context,
            values,
            meetingRow: true,
            openButton: hovered ? CellAccessoryContainer(
              accessories: [
                GridCellAccessoryBuilder(builder: (key) => PrimaryCellAccessory(key: key, onTap: openMeeting, isCellEditing: false)),
              ],
            ) : null,
          ),
        ),
      );
    }
    if (!view.groupByStatus) {
      return ListView.separated(itemCount: meetings.length, separatorBuilder: (_, __) => const Divider(height: 1), itemBuilder: (context, index) => row(meetings[index]));
    }
    final byStatus = <String, List<Meeting>>{};
    for (final meeting in meetings) {
      (byStatus[meeting.status] ??= []).add(meeting);
    }
    final groups = byStatus.keys.toList()..sort();
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final status = groups[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Text(status.isEmpty ? _label('noStatus') : status, style: Theme.of(context).textTheme.titleSmall),
            ),
            for (final meeting in byStatus[status]!) ...[row(meeting), const Divider(height: 1)],
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, List<String> values, {bool meetingRow = false, Widget? openButton}) {
    final theme = Theme.of(context);
    final style = meetingRow ? theme.textTheme.bodyMedium : theme.textTheme.labelLarge;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        children: [
          for (final (index, value) in values.indexed)
            Expanded(
              flex: switch (index) {
                0 => 3,
                2 => 2,
                _ => 1,
              },
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: SizedBox(
                  height: meetingRow ? 26 : null,
                  child: Row(
                    children: [
                      Expanded(child: Text(value, overflow: TextOverflow.ellipsis, style: style)),
                      if (index == 0 && openButton != null) openButton,
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

enum _MeetingPane { notes, metadata, resources }

typedef _MeetingDraft = ({Map<String, String> fields, DateTime date, int? contextId, List<MeetingParticipant> people, Map<String, Object>? notes, String? initialNotes, Map<String, String> templateFields, String? templateNotes, _MeetingPane pane});

class _MeetingPage extends StatefulWidget {
  const _MeetingPage({required this.repository, required this.onClose, this.meeting, this.onExpand, this.draft, this.initialContextId});

  final MeetingsRepository repository;
  final Meeting? meeting;
  final VoidCallback onClose;
  final ValueChanged<_MeetingDraft>? onExpand;
  final _MeetingDraft? draft;
  final int? initialContextId;

  @override
  State<_MeetingPage> createState() => _MeetingPageState();
}

class _MeetingPageState extends State<_MeetingPage> {
  final _form = GlobalKey<FormState>();
  late DateTime _date = widget.draft?.date ?? widget.meeting?.date ?? DateTime.now();
  late int? _contextId = widget.draft == null ? widget.meeting?.contextId ?? widget.initialContextId : widget.draft!.contextId;
  late Future<MeetingContextTree> _contexts = widget.repository.contexts();
  late List<MeetingParticipant> _people = widget.draft?.people ?? widget.meeting?.people ?? const [];
  late final _controllers = <String, TextEditingController>{
    'meetingTitle': TextEditingController(text: widget.meeting?.title),
    'project': TextEditingController(text: widget.meeting?.project),
    'area': TextEditingController(text: widget.meeting?.area),
    'type': TextEditingController(text: widget.meeting?.type),
    'duration': TextEditingController(text: widget.meeting?.durationMinutes?.toString()),
    'status': TextEditingController(text: widget.meeting?.status),
    'summary': TextEditingController(text: widget.meeting?.summary),
    'followUp': TextEditingController(text: widget.meeting?.followUp),
  };
  Future<Map<String, dynamic>>? _details;
  EditorState? _notes;
  String? _initialNotes;
  late final _templateFields = Map<String, String>.of(widget.draft?.templateFields ?? const MeetingTemplate().fields);
  String? _templateNotes;
  late _MeetingPane _pane = widget.draft?.pane ?? (widget.meeting == null ? _MeetingPane.metadata : _MeetingPane.notes);
  bool _loadingTemplate = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.draft case final draft?) {
      for (final entry in draft.fields.entries) {
        _controllers[entry.key]!.text = entry.value;
      }
      if (draft.notes case final notes?) {
        _initializeNotes({'notes': notes});
        _initialNotes = draft.initialNotes;
      }
    }
    final id = widget.meeting?.id;
    if (id == null) {
      if (_notes == null) _initializeNotes({});
      final draft = widget.draft;
      _templateNotes = draft == null ? _initialNotes : draft.templateNotes;
      if (widget.initialContextId case final contextId? when draft == null) {
        _loadTemplate(contextId);
      }
    } else {
      _details = _loadDetails(id);
    }
  }

  @override
  void dispose() {
    _notes?.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _controllers[key]!.text.trim();
  String get _title => _value('meetingTitle').isEmpty ? _label('newMeeting') : _value('meetingTitle');

  Future<Map<String, dynamic>> _loadDetails(int id) async {
    final details = await widget.repository.details(id);
    if (mounted && _notes == null) _initializeNotes(details);
    return details;
  }

  void _initializeNotes(Map<String, dynamic> details) {
    final saved = details['notes'] as Map<String, dynamic>?;
    final documents = details['documents'] as List<dynamic>? ?? [];
    final minutes = documents.where((document) => document['kind'] == 'minutes').map((document) => document['body'] as String).where((body) => body.trim().isNotEmpty).join('\n\n');
    final document = saved != null
        ? Document.fromJson(saved)
        : minutes.isEmpty
            ? Document.blank(withInitialText: true)
            : Document(root: pageNode(children: [for (final line in minutes.split(RegExp(r'\r\n|\n|\r'))) paragraphNode(text: line)]));
    if (document.root.children.isEmpty) document.root.insert(paragraphNode());
    _initialNotes = jsonEncode(document.toJson());
    _notes = EditorState(document: document);
  }

  Future<void> _loadTemplate(int contextId) async {
    setState(() {
      _loadingTemplate = true;
      _error = null;
    });
    try {
      final template = await widget.repository.contextTemplate(contextId);
      if (!mounted) return;
      for (final field in template.fields.entries) {
        final controller = _controllers[field.key]!;
        if (controller.text == _templateFields[field.key]) {
          if (controller.text != field.value) controller.text = field.value;
          _templateFields[field.key] = field.value;
        } else {
          _templateFields.remove(field.key);
        }
      }
      final editor = _notes!;
      if (jsonEncode(editor.document.toJson()) != _templateNotes) {
        _templateNotes = null;
      } else if (template.notes.isNotEmpty || _templateNotes != _initialNotes) {
        final nodes = template.notes.split(RegExp(r'\r\n|\n|\r')).map((line) => paragraphNode(text: line)).toList();
        final transaction = editor.transaction;
        transaction.insertNodes([0], nodes);
        transaction.deleteNodesAtPath([0], editor.document.root.children.length);
        await editor.apply(transaction, options: const ApplyOptions(recordUndo: false));
        if (mounted) _templateNotes = jsonEncode(editor.document.toJson());
      }
    } catch (error) {
      if (mounted) _error = _errorMessage(error);
    } finally {
      if (mounted) setState(() => _loadingTemplate = false);
    }
  }

  void _selectPane(_MeetingPane pane) {
    FocusScope.of(context).unfocus();
    _notes?.selection = null;
    setState(() => _pane = pane);
  }

  void _expand() {
    FocusScope.of(context).unfocus();
    _notes?.selection = null;
    final draft = (
      fields: _controllers.map((key, controller) => MapEntry(key, controller.text)),
      date: _date,
      contextId: _contextId,
      people: _people,
      notes: _notes?.document.toJson(),
      initialNotes: _initialNotes,
      templateFields: _templateFields,
      templateNotes: _templateNotes,
      pane: _pane,
    );
    widget.onExpand?.call(draft);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      _selectPane(_MeetingPane.metadata);
      return;
    }
    final contextId = _contextId;
    if (contextId == null) return;
    FocusScope.of(context).unfocus();
    _notes?.selection = null;
    final notes = _notes?.document.toJson();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final meeting = Meeting(
        id: widget.meeting?.id,
        contextId: contextId,
        date: _date,
        title: _value('meetingTitle'),
        project: _value('project'),
        area: _value('area'),
        type: _value('type'),
        people: _people,
        durationMinutes: int.tryParse(_value('duration')),
        status: _value('status'),
        summary: _value('summary'),
        followUp: _value('followUp'),
      );
      await widget.repository.save(meeting, notes: notes != null && jsonEncode(notes) != _initialNotes ? notes : null);
      if (mounted) widget.onClose();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _saving = false;
      });
    }
  }

  Widget _contextField() => FormField<int>(
    initialValue: _contextId,
    validator: (value) => value == null ? _label('contextRequired') : null,
    builder: (field) => FutureBuilder(
      future: _contexts,
      builder: (context, snapshot) {
        final selected = snapshot.data?.path(_contextId) ?? '';
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InputDecorator(
            decoration: InputDecoration(labelText: _label('context'), errorText: field.errorText, border: const OutlineInputBorder()),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.account_tree_outlined),
                label: Text(selected.isEmpty ? _label('chooseContext') : selected, maxLines: 2, overflow: TextOverflow.ellipsis),
                onPressed: _saving || _loadingTemplate ? null : () async {
                  final chosen = await showDialog<MeetingContext>(
                    context: context,
                    builder: (context) => MeetingContextBrowser._picker(repository: widget.repository, mode: _ContextDialogMode.assign, initialId: _contextId),
                  );
                  if (chosen == null || !mounted) return;
                  field.didChange(chosen.id);
                  setState(() {
                    _contextId = chosen.id;
                    _contexts = widget.repository.contexts();
                  });
                  if (widget.meeting == null) await _loadTemplate(chosen.id);
                },
              ),
            ),
          ),
        );
      },
    ),
  );

  Future<void> _chooseDate() async {
    final date = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(1000), lastDate: DateTime(9999, 12, 31));
    if (mounted && date != null) setState(() => _date = date);
  }

  Future<void> _chooseParticipants() async {
    final selected = await showDialog<List<MeetingParticipant>>(
      context: context,
      builder: (context) => _MeetingParticipantPicker(repository: widget.repository, selected: _people),
    );
    if (mounted && selected != null) setState(() => _people = selected);
  }

  Widget _participantField() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InputDecorator(
      decoration: InputDecoration(labelText: _label('participants'), border: const OutlineInputBorder()),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final person in _people)
            InputChip(label: Text(person.name), onDeleted: _saving ? null : () => setState(() => _people = _people.where((entry) => entry.id != person.id).toList())),
          TextButton.icon(onPressed: _saving ? null : _chooseParticipants, icon: const Icon(Icons.person_add_alt_1, size: 18), label: Text(_label('chooseParticipants'))),
        ],
      ),
    ),
  );

  Future<void> _editEntry(String section, Map<String, dynamic>? entry) async {
    final meeting = widget.meeting!;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _EntryDialog(
        kind: section == 'decisions' ? 'decision' : 'question',
        initial: entry ?? {'project': meeting.project},
        save: (values) => widget.repository.saveEntry(meeting.id!, values),
      ),
    );
    if (mounted && saved == true) setState(() => _details = _loadDetails(meeting.id!));
  }

  Widget _field(String key, {int? maxLength, bool multiline = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _controllers[key],
        enabled: !_saving,
        keyboardType: key == 'duration' ? TextInputType.number : multiline ? TextInputType.multiline : TextInputType.text,
        minLines: multiline ? 2 : 1,
        maxLines: multiline ? 4 : 1,
        maxLength: maxLength,
        decoration: InputDecoration(labelText: _label(key), border: const OutlineInputBorder(), counterText: ''),
        validator: (value) {
          final text = value?.trim() ?? '';
          if (key == 'meetingTitle' && text.isEmpty) return _label('required');
          if (key == 'duration' && text.isNotEmpty) {
            final minutes = int.tryParse(text);
            if (minutes == null || minutes < 0 || minutes > 65535) return _label('invalidDuration');
          }
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.onExpand != null;
    final showNotes = _pane == _MeetingPane.notes;
    final page = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, preview ? 0 : HomeSizes.topBarHeight, 20, 0),
          child: Row(
            children: [
              if (!preview) ...[
                TextButton.icon(
                  key: const ValueKey('meeting-back-to-registry'),
                  onPressed: _saving ? null : widget.onClose,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: Text(_label('title')),
                ),
                const Icon(Icons.chevron_right, size: 16),
              ],
              Expanded(child: preview ? const SizedBox.shrink() : Text(_title, overflow: TextOverflow.ellipsis)),
              if (showNotes && _details != null)
                TextButton(onPressed: _saving ? null : () => _selectPane(_MeetingPane.resources), child: Text(_label('resources'))),
              TextButton(
                onPressed: _saving ? null : () => _selectPane(showNotes ? _MeetingPane.metadata : _MeetingPane.notes),
                child: Text(_label(showNotes ? 'editMetadata' : 'notes')),
              ),
              if (_pane != _MeetingPane.resources)
                TextButton(onPressed: _saving || _loadingTemplate ? null : _save, child: Text(_label('save'))),
              if (preview)
                RowOpenAsFullPageButton(key: const ValueKey('meeting-open-full-page'), onPressed: _saving || _loadingTemplate ? null : _expand),
            ],
          ),
        ),
        if (_loadingTemplate) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        Expanded(
          child: IndexedStack(
            index: _pane.index,
            sizing: StackFit.expand,
            children: [
              ExcludeFocus(excluding: !showNotes, child: _notesPane()),
              ExcludeFocus(excluding: _pane != _MeetingPane.metadata, child: _scrollPane(_metadataForm())),
              ExcludeFocus(
                excluding: _pane != _MeetingPane.resources,
                child: switch (_details) {
                  final details? => _scrollPane(_MeetingDetails(future: details, editEntry: _editEntry)),
                  null => const SizedBox.shrink(),
                },
              ),
            ],
          ),
        ),
      ],
    );
    if (preview) return PopScope(canPop: !_saving, child: FlowyDialog(child: page));
    return Material(color: Theme.of(context).colorScheme.surface, child: page);
  }

  Widget _notesPane() => FutureBuilder(
    future: _details,
    builder: (context, snapshot) {
      final notes = _notes;
      if (notes != null) return _MeetingNotesEditor(editorState: notes, title: _title, metadata: _metadata(), editable: !_saving, preview: widget.onExpand != null);
      if (snapshot.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_errorMessage(snapshot.error)),
              TextButton(onPressed: () => setState(() => _details = _loadDetails(widget.meeting!.id!)), child: Text(_label('refresh'))),
            ],
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    },
  );

  Widget _metadata() => FutureBuilder(
    future: _contexts,
    builder: (context, snapshot) {
      final properties = [
        (icon: Icons.calendar_today_outlined, label: _label('date'), value: MaterialLocalizations.of(context).formatFullDate(_date)),
        (icon: Icons.account_tree_outlined, label: _label('context'), value: snapshot.data?.path(_contextId) ?? ''),
        (icon: Icons.folder_outlined, label: _label('project'), value: _value('project')),
        (icon: Icons.circle_outlined, label: _label('status'), value: _value('status')),
      ];
      final color = Theme.of(context).colorScheme.onSurfaceVariant;
      return Column(
        key: const ValueKey('meeting-page-metadata'),
        children: [
          for (final property in properties)
            if (property.value.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(property.icon, size: 16, color: color),
                    const SizedBox(width: 8),
                    SizedBox(width: 112, child: Text(property.label, style: TextStyle(color: color))),
                    Expanded(child: Text(property.value)),
                  ],
                ),
              ),
        ],
      );
    },
  );

  Widget _scrollPane(Widget child) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: child,
      ),
    ),
  );

  Widget _metadataForm() => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field('meetingTitle', maxLength: 255),
        _contextField(),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: _saving ? null : _chooseDate,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(MaterialLocalizations.of(context).formatFullDate(_date)),
          ),
        ),
        const SizedBox(height: 12),
        _field('project', maxLength: 255),
        _field('area', maxLength: 255),
        _field('type', maxLength: 100),
        _participantField(),
        _field('duration'),
        _field('status', maxLength: 100),
        _field('summary', multiline: true),
        _field('followUp', multiline: true),
      ],
    ),
  );
}

class _MeetingDetails extends StatelessWidget {
  const _MeetingDetails({required this.future, required this.editEntry});

  final Future<Map<String, dynamic>> future;
  final void Function(String section, Map<String, dynamic>? entry) editEntry;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Text(_errorMessage(snapshot.error));
      final details = snapshot.data;
      if (details == null) return const LinearProgressIndicator();
      final links = details['links'] as Map<String, dynamic>? ?? {};
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final section in ['documents', 'decisions', 'questions'])
            ..._section(context, section, (details[section] as List<dynamic>).cast<Map<String, dynamic>>()),
          Wrap(
            spacing: 8,
            children: [
              for (final name in ['document', 'calendar', 'materials']) _link(name, links[name] as String?),
            ],
          ),
        ],
      );
    },
  );

  List<Widget> _section(BuildContext context, String section, List<Map<String, dynamic>> rows) => [
    const SizedBox(height: 16),
    Row(
      children: [
        Expanded(child: Text(_label(section), style: Theme.of(context).textTheme.titleMedium)),
        if (section != 'documents') IconButton(icon: const Icon(Icons.add), tooltip: _label('addEntry'), onPressed: () => editEntry(section, null)),
      ],
    ),
    if (rows.isEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_label('emptySection'))),
    for (final row in rows) section == 'documents' ? _document(row) : _entry(section, row),
  ];

  Widget _entry(String section, Map<String, dynamic> row) {
    final metadata = [for (final key in ['status', 'project', 'assignee', 'date']) if (row[key] case final String value when value.isNotEmpty) value];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(row['title'] as String),
      trailing: IconButton(icon: const Icon(Icons.edit_outlined), tooltip: _label('editEntry'), onPressed: () => editEntry(section, row)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (metadata.isNotEmpty) Text(metadata.join(' · ')),
          if (row['body'] case final String value when value.isNotEmpty) SelectableText(value),
          _link('document', row['url'] as String?),
        ],
      ),
    );
  }
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({required this.kind, required this.initial, required this.save});

  final String kind;
  final Map<String, dynamic> initial;
  final Future<void> Function(Map<String, Object?>) save;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  final _values = <String, Object?>{};
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final form = _form.currentState!;
    if (!form.validate()) return;
    form.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save({'assignee': '', ..._values, 'kind': widget.kind, 'id': widget.initial['id']});
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final decision = widget.kind == 'decision';
    final fields = <String, String>{
      'title': 'description',
      'project': 'project',
      'status': 'status',
      if (!decision) 'assignee': 'assignee',
      'body': decision ? 'rationale' : 'resolution',
    };
    return AlertDialog(
      title: Text(_label(decision ? 'decision' : 'question')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in fields.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      initialValue: widget.initial[field.key] as String?,
                      enabled: !_saving,
                      maxLines: ['title', 'body'].contains(field.key) ? 3 : 1,
                      maxLength: switch (field.key) {
                        'status' => 100,
                        'project' || 'assignee' => 255,
                        _ => null,
                      },
                      decoration: InputDecoration(labelText: _label(field.value), border: const OutlineInputBorder(), counterText: ''),
                      validator: (value) => field.key == 'title' && (value?.trim().isEmpty ?? true) ? _label('required') : null,
                      onSaved: (value) => _values[field.key] = value?.trim() ?? '',
                    ),
                  ),
                if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_label('close'))),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_label('save'))),
      ],
    );
  }
}

Widget _document(Map<String, dynamic> document) => ExpansionTile(
  tilePadding: EdgeInsets.zero,
  childrenPadding: const EdgeInsets.only(bottom: 12),
  expandedCrossAxisAlignment: CrossAxisAlignment.start,
  title: Text(document['title'] as String),
  children: [
    SizedBox(width: double.infinity, child: SelectableText(document['body'] as String)),
    _link('document', document['url'] as String?),
  ],
);

Widget _link(String label, String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || !uri.isScheme('https') || !uri.hasAuthority) return const SizedBox.shrink();
  return TextButton.icon(
    onPressed: () => launchUrl(uri, mode: LaunchMode.externalApplication),
    icon: const Icon(Icons.open_in_new, size: 16),
    label: Text(_label(label)),
  );
}
