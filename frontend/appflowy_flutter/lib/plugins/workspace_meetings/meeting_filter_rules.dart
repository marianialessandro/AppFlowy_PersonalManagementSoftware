part of 'meetings_repository.dart';

enum MeetingFilterKind { text, choice, context, date }

enum MeetingFilterField {
  title(MeetingFilterKind.text),
  date(MeetingFilterKind.date),
  context(MeetingFilterKind.context),
  project(MeetingFilterKind.text),
  area(MeetingFilterKind.choice),
  type(MeetingFilterKind.choice),
  participants(MeetingFilterKind.text),
  status(MeetingFilterKind.choice),
  followUp(MeetingFilterKind.choice),
  summary(MeetingFilterKind.text);

  const MeetingFilterField(this.kind);

  final MeetingFilterKind kind;

  String text(Meeting meeting, MeetingContextTree contexts) => switch (this) {
    title => meeting.title,
    date => DateFormat('yyyy-MM-dd', 'en').format(meeting.date),
    context => contexts.path(meeting.contextId),
    project => meeting.project,
    area => meeting.area,
    type => meeting.type,
    participants => meeting.people?.map((person) => person.name).join('; ') ?? meeting.participants,
    status => meeting.status,
    followUp => meeting.followUp,
    summary => meeting.summary,
  };
}

enum MeetingFilterOperation {
  isValue, isNotValue, contains, doesNotContain, startsWith, endsWith, isEmpty, isNotEmpty,
  inBranch, outsideBranch, between, on, before, after, onOrBefore, onOrAfter, relative,
  legacyExact;

  bool get needsValue => this != isEmpty && this != isNotEmpty;
}

enum MeetingDateUnit { day, week, month, year }
enum MeetingDateOffset { previous, current, next }

typedef MeetingRelativeDate = ({MeetingDateOffset offset, MeetingDateUnit unit});
typedef MeetingDateRange = ({DateTime start, DateTime end});
typedef MeetingPredicate = bool Function(Meeting);

MeetingDateRange meetingRelativeRange(DateTime today, MeetingRelativeDate relative) {
  final shift = relative.offset.index - MeetingDateOffset.current.index;
  final y = today.year;
  final m = today.month;
  final d = today.day;
  final monday = d - (today.weekday - DateTime.monday);
  return switch (relative.unit) {
    MeetingDateUnit.day => (start: DateTime(y, m, d + shift), end: DateTime(y, m, d + shift)),
    MeetingDateUnit.week => (start: DateTime(y, m, monday + 7 * shift), end: DateTime(y, m, monday + 7 * shift + 6)),
    MeetingDateUnit.month => (start: DateTime(y, m + shift), end: DateTime(y, m + shift + 1, 0)),
    MeetingDateUnit.year => (start: DateTime(y + shift), end: DateTime(y + shift, 12, 31)),
  };
}

sealed class MeetingFilterNode {
  const MeetingFilterNode();

  static MeetingFilterNode fromJson(Map<String, dynamic> json) => json.containsKey('rules') ? MeetingFilterGroup.fromJson(json) : MeetingFilterRule.fromJson(json);

  MeetingPredicate? predicate(MeetingContextTree contexts, DateTime today);
  Map<String, Object?> toJson();
}

class MeetingFilterRule extends MeetingFilterNode {
  const MeetingFilterRule({required this.field, required this.operation, this.query = '', this.values = const [], this.contextId, this.start, this.end, this.relative = defaultRelative});

  factory MeetingFilterRule.forField(MeetingFilterField field) {
    final operation = switch (field.kind) {
      MeetingFilterKind.text => MeetingFilterOperation.contains,
      MeetingFilterKind.choice => field == MeetingFilterField.area ? MeetingFilterOperation.contains : MeetingFilterOperation.isValue,
      MeetingFilterKind.context => MeetingFilterOperation.inBranch,
      MeetingFilterKind.date => MeetingFilterOperation.between,
    };
    return MeetingFilterRule(field: field, operation: operation);
  }

  factory MeetingFilterRule.fromJson(Map<String, dynamic> json) => MeetingFilterRule(
    field: MeetingFilterField.values.byName(json['field'] as String),
    operation: MeetingFilterOperation.values.byName(json['operation'] as String),
    query: json['query'] as String? ?? '',
    values: (json['values'] as List<dynamic>? ?? []).cast<String>(),
    contextId: json['contextId'] as int?,
    start: DateTime.tryParse(json['start'] as String? ?? ''),
    end: DateTime.tryParse(json['end'] as String? ?? ''),
    relative: (offset: MeetingDateOffset.values.byName(json['offset'] as String? ?? 'current'), unit: MeetingDateUnit.values.byName(json['unit'] as String? ?? 'week')),
  );

  static const defaultRelative = (offset: MeetingDateOffset.current, unit: MeetingDateUnit.week);
  static final _dateFormat = DateFormat('yyyy-MM-dd', 'en');

  final MeetingFilterField field;
  final MeetingFilterOperation operation;
  final String query;
  final List<String> values;
  final int? contextId;
  final DateTime? start;
  final DateTime? end;
  final MeetingRelativeDate relative;

  MeetingFilterRule copyWith({MeetingFilterOperation? operation, String? query, List<String>? values, int? contextId, DateTime? start, DateTime? end, MeetingRelativeDate? relative}) => MeetingFilterRule(
    field: field, operation: operation ?? this.operation, query: query ?? this.query, values: values ?? this.values,
    contextId: contextId ?? this.contextId, start: start ?? this.start, end: end ?? this.end, relative: relative ?? this.relative,
  );

  bool get isActive => !operation.needsValue || switch (field.kind) {
    MeetingFilterKind.context => contextId != null,
    MeetingFilterKind.text => query.trim().isNotEmpty,
    MeetingFilterKind.choice => values.isNotEmpty,
    MeetingFilterKind.date => operation == MeetingFilterOperation.relative || (start != null && (operation != MeetingFilterOperation.between || end != null)),
  };

  List<String> optionsFor(Meeting meeting, MeetingContextTree contexts) {
    final content = field.text(meeting, contexts);
    final parts = field == MeetingFilterField.area ? content.split(RegExp(r'[,;\n]|[ \t]+/[ \t]+')) : [content];
    return parts.map((value) => value.trim()).where((value) => value.isNotEmpty).toList();
  }

  @override
  MeetingPredicate? predicate(MeetingContextTree contexts, DateTime today) {
    if (!isActive) return null;
    if (field == MeetingFilterField.context && operation.needsValue) {
      final included = contexts.subtree(contextId!);
      return (meeting) => included.contains(meeting.contextId) == (operation == MeetingFilterOperation.inBranch);
    }
    if (field == MeetingFilterField.date) {
      final range = operation == MeetingFilterOperation.relative ? meetingRelativeRange(today, relative) : (start: start!, end: end ?? start!);
      DateTime calendarDay(DateTime value) => DateTime(value.year, value.month, value.day);
      final firstDay = calendarDay(range.start);
      final lastDay = calendarDay(range.end);
      return (meeting) {
        final day = calendarDay(meeting.date);
        final comparison = day.compareTo(firstDay);
        return switch (operation) {
          MeetingFilterOperation.before => comparison < 0,
          MeetingFilterOperation.after => comparison > 0,
          MeetingFilterOperation.onOrBefore => comparison <= 0,
          MeetingFilterOperation.onOrAfter => comparison >= 0,
          MeetingFilterOperation.on => comparison == 0,
          _ => comparison >= 0 && !day.isAfter(lastDay),
        };
      };
    }
    final term = query.trim().toLowerCase();
    return (meeting) {
      final raw = field.text(meeting, contexts);
      final text = raw.trim().toLowerCase();
      if (operation == MeetingFilterOperation.isEmpty) return text.isEmpty;
      if (operation == MeetingFilterOperation.isNotEmpty) return text.isNotEmpty;
      if (field.kind == MeetingFilterKind.choice) {
        if (operation == MeetingFilterOperation.legacyExact) return values.contains(raw);
        final matches = values.contains(raw.trim()) || optionsFor(meeting, contexts).any(values.contains);
        return operation == MeetingFilterOperation.isNotValue || operation == MeetingFilterOperation.doesNotContain ? !matches : matches;
      }
      return switch (operation) {
        MeetingFilterOperation.isValue => text == term,
        MeetingFilterOperation.isNotValue => text != term,
        MeetingFilterOperation.doesNotContain => !text.contains(term),
        MeetingFilterOperation.startsWith => text.startsWith(term),
        MeetingFilterOperation.endsWith => text.endsWith(term),
        MeetingFilterOperation.legacyExact => raw == query,
        _ => text.contains(term),
      };
    };
  }

  @override
  Map<String, Object?> toJson() => {
    'field': field.name,
    'operation': operation.name,
    if (query.isNotEmpty) 'query': query,
    if (values.isNotEmpty) 'values': values,
    if (contextId != null) 'contextId': contextId,
    if (start != null) 'start': _dateFormat.format(start!),
    if (end != null) 'end': _dateFormat.format(end!),
    if (operation == MeetingFilterOperation.relative) 'offset': relative.offset.name,
    if (operation == MeetingFilterOperation.relative) 'unit': relative.unit.name,
  };
}

class MeetingFilterGroup extends MeetingFilterNode {
  const MeetingFilterGroup({this.rules = const [], this.matchAny = false});

  factory MeetingFilterGroup.fromJson(Map<String, dynamic> json) => MeetingFilterGroup(
    rules: (json['rules'] as List<dynamic>).map((rule) => MeetingFilterNode.fromJson(rule as Map<String, dynamic>)).toList(),
    matchAny: json['matchAny'] == true,
  );

  final List<MeetingFilterNode> rules;
  final bool matchAny;

  int get conditionCount => rules.fold(0, (total, node) => total + (node is MeetingFilterGroup ? node.conditionCount : 1));

  MeetingFilterGroup copyWith({List<MeetingFilterNode>? rules, bool? matchAny}) => MeetingFilterGroup(rules: rules ?? this.rules, matchAny: matchAny ?? this.matchAny);

  @override
  MeetingPredicate? predicate(MeetingContextTree contexts, DateTime today) {
    final predicates = rules.map((rule) => rule.predicate(contexts, today)).whereType<MeetingPredicate>().toList();
    if (predicates.isEmpty) return null;
    return matchAny ? (meeting) => predicates.any((predicate) => predicate(meeting)) : (meeting) => predicates.every((predicate) => predicate(meeting));
  }

  @override
  Map<String, Object?> toJson() => {'matchAny': matchAny, 'rules': rules.map((rule) => rule.toJson()).toList()};
}

class MeetingFilters {
  const MeetingFilters({this.quick = const [], this.advanced});

  factory MeetingFilters.fromViewJson(Map<String, dynamic> json) {
    final options = json['view_options'] as Map<String, dynamic>?;
    if (options != null) {
      final quick = (options['quick'] as List<dynamic>? ?? []).map((rule) => MeetingFilterRule.fromJson(rule as Map<String, dynamic>)).toList();
      final advanced = options['advanced'] as Map<String, dynamic>?;
      return MeetingFilters(quick: quick, advanced: advanced == null ? null : MeetingFilterGroup.fromJson(advanced));
    }
    return MeetingFilters(quick: [
      if (json['context_id'] case final int id) MeetingFilterRule(field: MeetingFilterField.context, operation: MeetingFilterOperation.inBranch, contextId: id),
      if (json['project'] case final String project) MeetingFilterRule(field: MeetingFilterField.project, operation: MeetingFilterOperation.legacyExact, query: project),
      if (json['status'] case final String status) MeetingFilterRule(field: MeetingFilterField.status, operation: MeetingFilterOperation.legacyExact, values: [status]),
    ],);
  }

  final List<MeetingFilterRule> quick;
  final MeetingFilterGroup? advanced;

  bool get isEmpty => quick.isEmpty && advanced == null;

  MeetingFilterRule? quickRule(MeetingFilterField field) => quick.where((rule) => rule.field == field).firstOrNull;

  MeetingPredicate? predicate(MeetingContextTree contexts, DateTime today) => MeetingFilterGroup(rules: [...quick, if (advanced != null) advanced!]).predicate(contexts, today);

  Map<String, Object?> toJson() => {'quick': quick.map((rule) => rule.toJson()).toList(), if (advanced != null) 'advanced': advanced!.toJson()};
}
