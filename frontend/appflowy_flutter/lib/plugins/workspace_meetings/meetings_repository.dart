import 'package:appflowy_backend/meetings_ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

part 'meeting_filter_rules.dart';

class Meeting {
  const Meeting({this.id, required this.contextId, required this.date, required this.title, this.project = '', this.area = '', this.type = '', this.participants = '', this.people, this.durationMinutes, this.summary = '', this.status = '', this.followUp = ''});

  factory Meeting.fromJson(Map<String, dynamic> json) => Meeting(
    id: json['id'] as int,
    contextId: json['context_id'] as int,
    date: DateTime.parse(json['meeting_date'] as String),
    title: json['title'] as String,
    project: json['project'] as String,
    area: json['area'] as String,
    type: json['meeting_type'] as String,
    participants: json['participants'] as String,
    people: (json['people'] as List<dynamic>?)?.map((row) => MeetingParticipant.fromJson(row as Map<String, dynamic>)).toList(),
    durationMinutes: json['duration_minutes'] as int?,
    summary: json['summary'] as String,
    status: json['status'] as String,
    followUp: json['follow_up'] as String,
  );

  final int? id;
  final int contextId;
  final DateTime date;
  final String title;
  final String project;
  final String area;
  final String type;
  final String participants;
  final List<MeetingParticipant>? people;
  final int? durationMinutes;
  final String summary;
  final String status;
  final String followUp;

  Map<String, Object?> toJson() => {
    'id': id,
    'context_id': contextId,
    'meeting_date': DateFormat('yyyy-MM-dd', 'en').format(date),
    'title': title,
    'project': project,
    'area': area,
    'meeting_type': type,
    'participants': participants,
    if (people case final selected?) 'people': selected.map((person) => person.toJson()).toList(),
    'duration_minutes': durationMinutes,
    'summary': summary,
    'status': status,
    'follow_up': followUp,
  };
}

class MeetingParticipant {
  const MeetingParticipant({required this.id, required this.name});

  factory MeetingParticipant.fromJson(Map<String, dynamic> json) => MeetingParticipant(id: json['id'] as int, name: json['name'] as String);

  final int id;
  final String name;

  Map<String, Object> toJson() => {'id': id, 'name': name};
}

class MeetingTemplate {
  const MeetingTemplate({this.project = '', this.area = '', this.type = '', this.notes = ''});

  factory MeetingTemplate.fromJson(Map<String, dynamic> json) => MeetingTemplate(
    project: json['project'] as String,
    area: json['area'] as String,
    type: json['meeting_type'] as String,
    notes: json['notes'] as String,
  );

  final String project;
  final String area;
  final String type;
  final String notes;

  Map<String, String> get fields => {'project': project, 'area': area, 'type': type};

  Map<String, String> toJson() => {'project': project, 'area': area, 'meeting_type': type, 'notes': notes};
}

class MeetingContext {
  const MeetingContext({required this.id, required this.parentId, required this.name});

  factory MeetingContext.fromJson(Map<String, dynamic> json) => MeetingContext(
    id: json['id'] as int,
    parentId: json['parent_id'] as int?,
    name: json['name'] as String,
  );

  final int id;
  final int? parentId;
  final String name;
}

class MeetingContextTree {
  MeetingContextTree(Iterable<MeetingContext> contexts) {
    for (final item in contexts) {
      _byId[item.id] = item;
      (_byParent[item.parentId] ??= []).add(item);
    }
  }

  final _byId = <int, MeetingContext>{};
  final _byParent = <int?, List<MeetingContext>>{};

  MeetingContext? operator [](int? id) => _byId[id];

  List<MeetingContext> children(int? parentId) => _byParent[parentId] ?? const [];

  String path(int? id) {
    final names = <String>[];
    final visited = <int>{};
    var item = this[id];
    while (item != null && visited.add(item.id)) {
      names.add(item.name);
      item = this[item.parentId];
    }
    return names.reversed.join(' › ');
  }

  Set<int> subtree(int rootId) {
    final ids = <int>{};
    final pending = [rootId];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (ids.add(id)) pending.addAll(children(id).map((child) => child.id));
    }
    return ids;
  }
}

typedef MeetingSortField = MeetingFilterField;
typedef MeetingOrder = ({MeetingSortField field, bool descending});
typedef MeetingViewKey = ({int? savedId, int? contextId});

class MeetingView {
  const MeetingView({this.id, this.scopeContextId, required this.name, this.filters = const MeetingFilters(), this.orders = const [defaultOrder], this.groupByStatus = false});

  factory MeetingView.forContext(MeetingContext context) {
    final filter = MeetingFilterRule(field: MeetingFilterField.context, operation: MeetingFilterOperation.inBranch, contextId: context.id);
    return MeetingView(scopeContextId: context.id, name: context.name, filters: MeetingFilters(quick: [filter]));
  }

  factory MeetingView.fromJson(Map<String, dynamic> json) => MeetingView(
    id: json['id'] as int,
    name: json['name'] as String,
    filters: MeetingFilters.fromViewJson(json),
    orders: switch ((json['view_options'] as Map<String, dynamic>?)?['sort']) {
      final List<dynamic> orders => orders.map((item) => (field: MeetingSortField.values.byName(item['field'] as String), descending: item['descending'] == true)).toList(),
      _ => [(field: MeetingSortField.values.byName(json['sort_field'] as String), descending: json['sort_descending'] == true || json['sort_descending'] == 1)],
    },
    groupByStatus: json['group_by_status'] == true || json['group_by_status'] == 1,
  );

  static const MeetingOrder defaultOrder = (field: MeetingSortField.date, descending: true);
  static const _legacySortFields = {MeetingSortField.date, MeetingSortField.title, MeetingSortField.context, MeetingSortField.project, MeetingSortField.status};

  final int? id;
  final int? scopeContextId;
  final String name;
  final MeetingFilters filters;
  final List<MeetingOrder> orders;
  final bool groupByStatus;

  MeetingViewKey get key => (savedId: id, contextId: scopeContextId);

  MeetingView copyWith({MeetingFilters? filters, List<MeetingOrder>? orders}) => MeetingView(
    id: id,
    scopeContextId: scopeContextId,
    name: name,
    filters: filters ?? this.filters,
    orders: orders ?? this.orders,
    groupByStatus: groupByStatus,
  );

  Map<String, Object?> toJson() {
    final legacyOrder = orders.where((order) => _legacySortFields.contains(order.field)).firstOrNull ?? defaultOrder;
    final context = filters.quickRule(MeetingFilterField.context);
    final project = filters.quickRule(MeetingFilterField.project);
    final status = filters.quickRule(MeetingFilterField.status);
    return {
      'id': id,
      'name': name,
      'context_id': context?.operation == MeetingFilterOperation.inBranch ? context?.contextId : null,
      'project': project?.operation == MeetingFilterOperation.legacyExact ? project?.query : null,
      'status': status?.operation == MeetingFilterOperation.legacyExact ? status?.values.firstOrNull : null,
      'view_options': {...filters.toJson(), 'sort': orders.map((order) => {'field': order.field.name, 'descending': order.descending}).toList()},
      'sort_field': legacyOrder.field.name,
      'sort_descending': legacyOrder.descending,
      'group_by_status': groupByStatus,
    };
  }
}

class MeetingsException implements Exception {
  const MeetingsException(this.code);

  final String code;
}

class MeetingsRepository {
  const MeetingsRepository();

  static final _contextRevision = ValueNotifier(0);
  static Listenable get contextChanges => _contextRevision;

  Future<List<Meeting>> list() async {
    final rows = await _send({'action': 'list'}) as List<dynamic>;
    return rows.map((row) => Meeting.fromJson(row as Map<String, dynamic>)).toList();
  }

  Future<List<MeetingParticipant>> participants() => _participants();

  Future<List<MeetingParticipant>> contextParticipants(int contextId) => _participants(contextId);

  Future<List<MeetingParticipant>> _participants([int? contextId]) async {
    final rows = await _send({'action': 'participants', if (contextId != null) 'context_id': contextId}) as List<dynamic>;
    return rows.map((row) => MeetingParticipant.fromJson(row as Map<String, dynamic>)).toList();
  }

  Future<void> saveContextParticipants(int contextId, List<MeetingParticipant> selected) async {
    await _send({'action': 'save_context_participants', 'context_id': contextId, 'participant_ids': selected.map((person) => person.id).toList()});
  }

  Future<MeetingParticipant> createParticipant(String name) async {
    final row = await _send({'action': 'create_participant', 'name': name});
    return MeetingParticipant.fromJson(row as Map<String, dynamic>);
  }

  Future<MeetingContextTree> contexts() async {
    final rows = await _send({'action': 'contexts'}) as List<dynamic>;
    return MeetingContextTree(rows.map((row) => MeetingContext.fromJson(row as Map<String, dynamic>)));
  }

  Future<MeetingContext> createContext(String name, {int? parentId}) async {
    final row = await _send({'action': 'create_context', 'parent_id': parentId, 'name': name});
    final context = MeetingContext.fromJson(row as Map<String, dynamic>);
    _contextRevision.value++;
    return context;
  }

  Future<MeetingTemplate> contextTemplate(int contextId) async {
    final row = await _send({'action': 'context_template', 'context_id': contextId});
    return MeetingTemplate.fromJson(row as Map<String, dynamic>);
  }

  Future<void> saveContextTemplate(int contextId, MeetingTemplate template) async {
    await _send({'action': 'save_context_template', 'context_id': contextId, 'template': template.toJson()});
  }

  Future<List<MeetingView>> views() async {
    final rows = await _send({'action': 'views'}) as List<dynamic>;
    return rows.map((row) => MeetingView.fromJson(row as Map<String, dynamic>)).toList();
  }

  Future<MeetingView> saveView(MeetingView view) async {
    final row = await _send({'action': 'save_view', 'view': view.toJson()});
    return MeetingView.fromJson(row as Map<String, dynamic>);
  }

  Future<void> deleteView(int id) async {
    await _send({'action': 'delete_view', 'view_id': id});
  }

  Future<Map<String, dynamic>> dashboard() async {
    return await _send({'action': 'dashboard'}) as Map<String, dynamic>;
  }

  Future<void> save(Meeting meeting, {Map<String, Object>? notes}) async {
    await _send({'action': 'save', 'meeting': meeting.toJson(), if (notes != null) 'notes': notes});
  }

  Future<Map<String, dynamic>> details(int id) async {
    return await _send({'action': 'details', 'meeting_id': id}) as Map<String, dynamic>;
  }

  Future<void> saveEntry(int meetingId, Map<String, Object?> entry) async {
    await _send({'action': 'save_entry', 'meeting_id': meetingId, 'entry': entry});
  }

  Future<List<Map<String, dynamic>>> documents() async {
    final rows = await _send({'action': 'documents'}) as List<dynamic>;
    return rows.cast<Map<String, dynamic>>();
  }

  Future<Object?> _send(Map<String, Object?> request) async {
    final support = await getApplicationSupportDirectory();
    final response = await requestMeetings({...request, 'config_path': path.join(support.path, 'meetings-mysql.json')});
    final error = response['error'] as String?;
    if (error != null) {
      throw MeetingsException(error);
    }
    return response['value'];
  }
}
