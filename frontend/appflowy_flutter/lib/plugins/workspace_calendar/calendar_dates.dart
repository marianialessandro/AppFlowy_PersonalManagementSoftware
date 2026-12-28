import 'package:flutter/material.dart';

enum WorkspaceCalendarPeriod { day, week, month, year }

enum CalendarRepeat { never, daily, weekly, monthly, yearly }

enum CalendarAvailability { busy, free, tentative, unavailable }

DateTime calendarDayOffset(DateTime day, int offset) =>
    DateTime(day.year, day.month, day.day + offset);

DateTime calendarWeekStart(DateTime day, int firstWeekday) =>
    calendarDayOffset(day, -((day.weekday - firstWeekday) % 7));

DateTime calendarMonthOffset(DateTime day, int months) {
  final first = DateTime(day.year, day.month + months);
  final lastDay = DateUtils.getDaysInMonth(first.year, first.month);
  return DateTime(first.year, first.month, day.day.clamp(1, lastDay));
}

class WorkspaceCalendarEvent {
  const WorkspaceCalendarEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.isAllDay,
    this.sourceId,
    this.isRecurring = false,
    this.notes = '',
    this.location = '',
    this.url = '',
    this.attendees = const [],
    this.alertMinutes = const [],
    this.hasCustomAlerts = false,
    this.availability,
    this.color,
  });

  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final bool isRecurring;
  final String? sourceId;
  final String notes;
  final String location;
  final String url;
  final List<String> attendees;
  final List<int> alertMinutes;
  final bool hasCustomAlerts;
  final CalendarAvailability? availability;
  final Color? color;
}

Map<DateTime, List<WorkspaceCalendarEvent>> calendarEventsByDay(
  Iterable<WorkspaceCalendarEvent> events,
  DateTime first,
  DateTime end,
) {
  final result = <DateTime, List<WorkspaceCalendarEvent>>{};
  final sorted = events.toList()
    ..sort((first, second) => first.start.compareTo(second.start));
  for (final event in sorted) {
    final eventStart = DateUtils.dateOnly(event.start);
    DateTime day = eventStart.isBefore(first) ? first : eventStart;
    while (
        day.isBefore(end) && (day.isBefore(event.end) || day == eventStart)) {
      result.putIfAbsent(day, () => []).add(event);
      day = calendarDayOffset(day, 1);
    }
  }
  return result;
}

class TimelineEvent {
  TimelineEvent(this.event, this.start, this.end, this.column);

  final WorkspaceCalendarEvent event;
  final double start;
  final double end;
  final int column;
  int columns = 1;
}

List<TimelineEvent> calendarTimelineEvents(
  List<WorkspaceCalendarEvent> events,
  DateTime day,
  double minimumMinutes,
) {
  final result = <TimelineEvent>[];
  final group = <TimelineEvent>[];
  final columnEnds = <double>[];
  final tomorrow = calendarDayOffset(day, 1);
  double groupEnd = 0;

  void finishGroup() {
    for (final item in group) {
      item.columns = columnEnds.length;
    }
    group.clear();
    columnEnds.clear();
    groupEnd = 0;
  }

  for (final event in events) {
    if (event.isAllDay) continue;
    final start = event.start.isBefore(day) ? 0.0 : calendarMinute(event.start);
    final end =
        event.end.isBefore(tomorrow) ? calendarMinute(event.end) : 1440.0;
    final visibleEnd =
        (start + minimumMinutes).clamp(end < start ? start : end, 1440.0);
    if (start >= groupEnd) finishGroup();
    int column = columnEnds.indexWhere((columnEnd) => columnEnd <= start);
    if (column == -1) {
      column = columnEnds.length;
      columnEnds.add(visibleEnd);
    } else {
      columnEnds[column] = visibleEnd;
    }
    if (visibleEnd > groupEnd) groupEnd = visibleEnd;
    final item = TimelineEvent(event, start, visibleEnd, column);
    group.add(item);
    result.add(item);
  }
  finishGroup();
  return result;
}

double calendarMinute(DateTime date) =>
    date.hour * 60 + date.minute + date.second / 60;
