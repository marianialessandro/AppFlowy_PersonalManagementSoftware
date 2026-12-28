import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter/services.dart';

import 'calendar_dates.dart';

enum MacCalendarAccess { ready, needsPermission, denied, restricted }

class MacCalendarSource {
  const MacCalendarSource({
    required this.id,
    required this.name,
    required this.account,
    required this.color,
    required this.isWritable,
    this.availabilityMask = 0,
  });

  final String id;
  final String name;
  final String account;
  final Color? color;
  final bool isWritable;
  final int availabilityMask;

  List<CalendarAvailability> get availabilities =>
      CalendarAvailability.values.where((value) => availabilityMask & (1 << value.index) != 0).toList();
}

class MacCalendarSnapshot {
  const MacCalendarSnapshot(
    this.access, {
    this.firstWeekday,
    this.defaultSourceId,
    this.sources = const [],
    this.events = const [],
  });

  final MacCalendarAccess access;
  final int? firstWeekday;
  final String? defaultSourceId;
  final List<MacCalendarSource> sources;
  final List<WorkspaceCalendarEvent> events;
}

class MacCalendarService {
  const MacCalendarService();

  static const _methods = MethodChannel('appflowy/mac_calendar');
  static const _updates = EventChannel('appflowy/mac_calendar/updates');

  static final _changeStream =
      _updates.receiveBroadcastStream().map<void>((_) {});

  Stream<void> get updates => _changeStream;

  Future<void> requestAccess() => _methods.invokeMethod<void>('requestAccess');

  Future<void> openSettings() => _methods.invokeMethod<void>('openSettings');

  Future<({String title, DateTime start, Duration duration})?> parseEventText(String text) async {
    final result = await _methods.invokeMapMethod<String, dynamic>('parseEventText', {'text': text});
    if (result case {'title': final String title, 'start': final int start, 'duration': final int duration}) {
      return (title: title, start: DateTime.fromMillisecondsSinceEpoch(start), duration: Duration(milliseconds: duration));
    }
    return null;
  }

  Future<MacCalendarSnapshot> load(DateTime start, DateTime end) async {
    final data = (await _methods.invokeMapMethod<String, dynamic>('load', {
      'start': start.millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
    }))!;
    final access = MacCalendarAccess.values.byName(data['access'] as String);
    final firstWeekday = data['firstWeekday'] as int?;
    if (access != MacCalendarAccess.ready) {
      return MacCalendarSnapshot(access, firstWeekday: firstWeekday);
    }

    final sources = <String, MacCalendarSource>{};
    for (final item in data['sources'] as List) {
      final source = MacCalendarSource(
        id: item['id'] as String,
        name: item['name'] as String,
        account: item['account'] as String,
        color: _color(item['color'] as int?),
        isWritable: item['writable'] == true,
        availabilityMask: item['availabilityMask'] as int? ?? 0,
      );
      sources[source.id] = source;
    }

    return MacCalendarSnapshot(
      access,
      firstWeekday: firstWeekday,
      defaultSourceId: data['defaultSource'] as String?,
      sources: sources.values.toList(),
      events: [
        for (final item in data['events'] as List)
          WorkspaceCalendarEvent(
            id: item['id'] as String,
            title: item['title'] as String,
            start: DateTime.fromMillisecondsSinceEpoch(item['start'] as int),
            end: DateTime.fromMillisecondsSinceEpoch(item['end'] as int),
            isAllDay: item['allDay'] as bool,
            isRecurring: item['recurring'] == true,
            sourceId: item['source'] as String,
            color: sources[item['source']]?.color,
            notes: item['notes'] as String,
            location: item['location'] as String,
            url: item['url'] as String? ?? '',
            attendees: (item['attendees'] as List?)?.cast<String>() ?? const [],
            alertMinutes: (item['alerts'] as List?)?.cast<int>() ?? [if (item['alertMinutes'] case final int minutes) minutes],
            hasCustomAlerts: item['customAlerts'] == true,
            availability: _availability(item['availability']),
          ),
      ],
    );
  }

  Future<void> create({
    required String sourceId,
    required String title,
    required DateTimeRange dates,
    required bool allDay,
    required String location,
    required String notes,
    String url = '',
    CalendarRepeat repeat = CalendarRepeat.never,
    List<int> alertMinutes = const [],
    CalendarAvailability? availability,
  }) =>
      _methods.invokeMethod<void>('create', {
        'source': sourceId,
        'title': title,
        'start': dates.start.millisecondsSinceEpoch,
        'end': dates.end.millisecondsSinceEpoch,
        'allDay': allDay,
        'location': location,
        'notes': notes,
        'url': url,
        'repeat': repeat.name,
        if (alertMinutes.isNotEmpty) 'alerts': alertMinutes,
        if (availability != null) 'availability': availability.index,
      });

  Future<void> update(WorkspaceCalendarEvent event, String sourceId, Map<String, Object?> changes) =>
      _methods.invokeMethod<void>('update', {
        ..._originalOccurrence(event),
        'source': sourceId,
        ...changes,
      });

  Future<void> delete(WorkspaceCalendarEvent event) =>
      _methods.invokeMethod<void>('delete', _originalOccurrence(event));

  Future<void> reschedule(WorkspaceCalendarEvent event, DateTimeRange dates) =>
      _methods.invokeMethod<void>('reschedule', {
        ..._originalOccurrence(event),
        'source': event.sourceId,
        'start': dates.start.millisecondsSinceEpoch,
        'end': dates.end.millisecondsSinceEpoch,
      });

  Map<String, Object?> _originalOccurrence(WorkspaceCalendarEvent event) => {
        'id': event.id,
        'originalSource': event.sourceId,
        'originalStart': event.start.millisecondsSinceEpoch,
        'originalEnd': event.end.millisecondsSinceEpoch,
      };

  Color? _color(int? value) => value == null ? null : Color(value);

  CalendarAvailability? _availability(Object? value) =>
      value is int && value >= 0 && value < CalendarAvailability.values.length ? CalendarAvailability.values[value] : null;
}
