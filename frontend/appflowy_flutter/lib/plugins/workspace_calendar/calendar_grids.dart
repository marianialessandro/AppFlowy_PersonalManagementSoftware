import 'dart:math' as math;
import 'dart:ui' as ui show FontFeature, TextDirection;

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'calendar_dates.dart';

typedef CalendarDayEvents = Map<DateTime, List<WorkspaceCalendarEvent>>;
typedef CalendarOpenEvent = void Function(WorkspaceCalendarEvent event, Rect anchor);
typedef CalendarCreateEvent = void Function(DateTimeRange dates, Rect anchor);
typedef CalendarReschedule = void Function(
  WorkspaceCalendarEvent event,
  DateTimeRange dates,
);

enum _TimelineDragKind { create, move, start, end }

class _TimelineDrag {
  _TimelineDrag(this.kind, this.anchor, this.dates, this.event, {required this.isDraft});

  final _TimelineDragKind kind;
  final DateTime anchor;
  final WorkspaceCalendarEvent? event;
  final bool isDraft;
  DateTimeRange dates;
}

String calendarEventTitle(WorkspaceCalendarEvent event) => event.title.isEmpty
    ? LocaleKeys.calendar_defaultNewCalendarTitle.tr()
    : event.title;

String calendarTime(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

Rect calendarAnchor(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
}

Color calendarRule(ColorScheme colors) =>
    Color.alphaBlend(colors.onSurface.withValues(alpha: 0.11), colors.surface);

Color calendarShade(ColorScheme colors) =>
    Color.alphaBlend(colors.onSurface.withValues(alpha: 0.035), colors.surface);

Color _coloredText(Color color, ColorScheme colors) =>
    Color.lerp(color, colors.onSurface, 0.52)!;

class CalendarTimeline extends StatefulWidget {
  const CalendarTimeline({
    super.key,
    required this.days,
    required this.today,
    required this.selected,
    required this.byDay,
    required this.onDay,
    required this.onEvent,
    this.onCreate,
    this.draftEvent,
    this.canReschedule,
    this.onReschedule,
  });

  final List<DateTime> days;
  final DateTime today;
  final DateTime selected;
  final CalendarDayEvents byDay;
  final ValueChanged<DateTime> onDay;
  final CalendarOpenEvent onEvent;
  final CalendarCreateEvent? onCreate;
  final WorkspaceCalendarEvent? draftEvent;
  final bool Function(WorkspaceCalendarEvent)? canReschedule;
  final CalendarReschedule? onReschedule;

  @override
  CalendarTimelineState createState() => CalendarTimelineState();
}

class CalendarTimelineState extends State<CalendarTimeline> {
  static const _dayViewHourHeight = 48.0;
  static const _minimumWeekHourHeight = 28.0;
  static const _gutter = 64.0;
  static const _timeGridInset = 7.0;
  static const _timeGridPadding = _timeGridInset * 2;
  late final _scroll = ScrollController(
    initialScrollOffset: widget.days.length == 1 ? _dayViewHourHeight * 7 : 0,
  );

  final _gridKey = GlobalKey();
  final _draftStart = LayerLink();
  final _draftEnd = LayerLink();
  _TimelineDrag? _drag;
  Offset? _doubleTap;

  DateTime _dateAt(Offset global) {
    final box = _gridKey.currentContext!.findRenderObject()! as RenderBox;
    final local = box.globalToLocal(global);
    final rtl = Directionality.of(context) == ui.TextDirection.rtl;
    final x = rtl ? box.size.width - local.dx : local.dx;
    final width = (box.size.width - _gutter) / widget.days.length;
    final index =
        ((x - _gutter) / width).floor().clamp(0, widget.days.length - 1);
    final minute =
        ((local.dy * 96 / box.size.height).round() * 15).clamp(0, 1440);
    final day = widget.days[index];
    return DateTime(day.year, day.month, day.day, 0, minute);
  }

  DateTimeRange _oneHour(Offset global) {
    final start = _dateAt(global);
    return DateTimeRange(
      start: start,
      end: start.add(const Duration(hours: 1)),
    );
  }

  void _create(DateTimeRange dates) {
    final bounds = calendarAnchor(_gridKey.currentContext!);
    final width = (bounds.width - _gutter) / widget.days.length;
    final firstDay = widget.days.indexWhere((day) => DateUtils.isSameDay(day, dates.start));
    final column = firstDay.clamp(0, widget.days.length - 1);
    final rtl = Directionality.of(context) == ui.TextDirection.rtl;
    final left = rtl ? bounds.right - _gutter - width * (column + 1) : bounds.left + _gutter + column * width;
    final start = firstDay == -1 ? 1440.0 : calendarMinute(dates.start);
    final day = widget.days[column];
    final end = DateUtils.isSameDay(day, dates.end) ? calendarMinute(dates.end) : 1440.0;
    final anchor = Rect.fromLTWH(left + 2, bounds.top + start * bounds.height / 1440, width - 3, math.max(1, (end - start) * bounds.height / 1440));
    widget.onCreate?.call(dates, anchor);
  }

  void _startDrag(
    DragStartDetails details,
    _TimelineDragKind kind, {
    WorkspaceCalendarEvent? event,
    bool isDraft = false,
  }) {
    final anchor = _dateAt(details.globalPosition);
    final dates = event == null
        ? DateTimeRange(start: anchor, end: anchor)
        : DateTimeRange(start: event.start, end: event.end);
    setState(() => _drag = _TimelineDrag(kind, anchor, dates, event, isDraft: isDraft));
  }

  DateTime _shiftTime(DateTime time, DateTime anchor, DateTime target) {
    final days = DateTime.utc(target.year, target.month, target.day)
        .difference(DateTime.utc(anchor.year, anchor.month, anchor.day))
        .inDays;
    final minutes = (calendarMinute(target) - calendarMinute(anchor)).round();
    return DateTime(
      time.year,
      time.month,
      time.day + days,
      time.hour,
      time.minute + minutes,
      time.second,
      time.millisecond,
      time.microsecond,
    );
  }

  void _updateDrag(DragUpdateDetails details) {
    final drag = _drag;
    if (drag == null) return;
    final target = _dateAt(details.globalPosition);
    final anchor = drag.anchor;
    final event = drag.event;
    const step = Duration(minutes: 15);
    DateTime start;
    DateTime end;
    switch (drag.kind) {
      case _TimelineDragKind.create:
        start = target.isBefore(anchor) ? target : anchor;
        end = target.isAfter(anchor) ? target : anchor;
      case _TimelineDragKind.move:
        start = _shiftTime(event!.start, anchor, target);
        end = start.add(event.end.difference(event.start));
      case _TimelineDragKind.start:
        end = event!.end;
        final minimum = end.subtract(step);
        final candidate = _shiftTime(event.start, anchor, target);
        start = candidate.isAfter(minimum) ? minimum : candidate;
      case _TimelineDragKind.end:
        start = event!.start;
        final minimum = start.add(step);
        final candidate = _shiftTime(event.end, anchor, target);
        end = candidate.isBefore(minimum) ? minimum : candidate;
    }
    setState(() => drag.dates = DateTimeRange(start: start, end: end));
  }

  void _finishDrag({ValueChanged<DateTimeRange>? onDraftResize}) {
    final drag = _drag;
    _cancelDrag();
    if (drag == null || drag.dates.start == drag.dates.end) return;
    final event = drag.event;
    if (event == null) {
      _create(drag.dates);
    } else if (drag.dates.start != event.start || drag.dates.end != event.end) {
      if (drag.isDraft) {
        onDraftResize?.call(drag.dates);
      } else {
        widget.onReschedule?.call(event, drag.dates);
      }
    }
  }

  void _cancelDrag() => setState(() => _drag = null);

  @override
  void didUpdateWidget(CalendarTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.draftEvent?.isAllDay != false && _drag?.isDraft == true) _drag = null;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  (double, double)? _draftSelection(DateTime day, {required bool allDay}) {
    final draft = widget.draftEvent;
    if (draft == null || draft.isAllDay != allDay) return null;
    return _selectionOnDay(_draftDates(draft), day);
  }

  DateTimeRange _draftDates(WorkspaceCalendarEvent draft) =>
      _drag?.isDraft == true ? _drag!.dates : DateTimeRange(start: draft.start, end: draft.end);

  Widget _draftTile(BuildContext context, {required bool timed}) {
    final draft = widget.draftEvent!;
    final colors = Theme.of(context).colorScheme;
    final accent = draft.color ?? colors.primary;
    return IgnorePointer(
      child: DecoratedBox(
        key: ValueKey(timed ? 'calendar-timed-draft' : 'calendar-all-day-draft'),
        decoration: BoxDecoration(
          color: Color.alphaBlend(accent.withValues(alpha: 0.26), colors.surface),
          border: Border.all(color: accent),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scaler = MediaQuery.textScalerOf(context);
              final titleHeight = scaler.scale(11) * 1.2;
              final detailHeight = scaler.scale(10) * 1.2;
              final detailStyle = TextStyle(fontSize: 10, height: 1.1, color: colors.onSurfaceVariant);
              final showLocation = timed && draft.location.isNotEmpty && constraints.maxHeight >= titleHeight + detailHeight;
              final showTime = timed && constraints.maxHeight >= titleHeight + detailHeight * (showLocation ? 2 : 1);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (constraints.maxHeight >= titleHeight)
                    Text(draft.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, height: 1.1, fontWeight: FontWeight.w600, color: _coloredText(accent, colors))),
                  if (showLocation)
                    Text(draft.location, maxLines: 1, overflow: TextOverflow.ellipsis, style: detailStyle),
                  if (showTime)
                    Text('${calendarTime(context, _draftDates(draft).start)} – ${calendarTime(context, _draftDates(draft).end)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: detailStyle),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _timedDraftTile(BuildContext context, DateTime day) {
    final dates = _draftDates(widget.draftEvent!);
    final lastDay = dates.end.subtract(const Duration(milliseconds: 1));
    return Stack(
      fit: StackFit.expand,
      children: [
        _draftTile(context, timed: true),
        if (DateUtils.isSameDay(day, dates.start))
          Positioned(top: 0, left: 0, right: 0, child: CompositedTransformTarget(link: _draftStart, child: const SizedBox(height: 1))),
        if (DateUtils.isSameDay(day, lastDay))
          Positioned(bottom: 0, left: 0, right: 0, child: CompositedTransformTarget(link: _draftEnd, child: const SizedBox(height: 1))),
      ],
    );
  }

  Widget buildDraftResizeHandles(ValueChanged<DateTimeRange> onResize) {
    if (!mounted) return const SizedBox.shrink();
    final color = widget.draftEvent?.color ?? Theme.of(context).colorScheme.primary;
    return Stack(
      children: [
        for (final (kind, link, vertical) in [(_TimelineDragKind.start, _draftStart, -1.0), (_TimelineDragKind.end, _draftEnd, 1.0)])
          Positioned.fill(
            child: Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.center,
                followerAnchor: Alignment.center,
                offset: Offset(0, vertical * 3),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeUpDown,
                  child: GestureDetector(
                    key: ValueKey(('calendar-resize-draft', kind.name)),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onPanStart: (details) {
                      final draft = widget.draftEvent;
                      if (draft != null) _startDrag(details, kind, event: draft, isDraft: true);
                    },
                    onPanUpdate: _updateDrag,
                    onPanEnd: (_) => _finishDrag(onDraftResize: onResize),
                    onPanCancel: _cancelDrag,
                    child: SizedBox(
                      width: 44,
                      height: 12,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
                          child: const SizedBox(width: 18, height: 3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locale = context.locale.toLanguageTag();
    final allDay = [
      for (final day in widget.days)
        (widget.byDay[day] ?? []).where((event) => event.isAllDay).toList(),
    ];
    final hasAllDay = allDay.any((events) => events.isNotEmpty) || widget.days.any((day) => _draftSelection(day, allDay: true) != null);
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: _gutter),
            for (final day in widget.days)
              Expanded(
                child: _DayHeader(
                  day: day,
                  today: DateUtils.isSameDay(day, widget.today),
                  selected: DateUtils.isSameDay(day, widget.selected),
                  label: (widget.days.length == 1
                          ? DateFormat.EEEE(locale)
                          : DateFormat.E(locale))
                      .format(day),
                  onTap: () => widget.onDay(day),
                ),
              ),
          ],
        ),
        ColoredBox(
          color: calendarShade(colors),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: calendarRule(colors)),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _gutter,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Text(
                      LocaleKeys.workspaceCalendar_allDay.tr(),
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                for (int index = 0; index < widget.days.length; index++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_draftSelection(widget.days[index], allDay: true) != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: _draftTile(context, timed: false),
                            ),
                          for (final event in allDay[index].take(2))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: CalendarEventTile(
                                event: event,
                                onOpen: widget.onEvent,
                              ),
                            ),
                          if (allDay[index].length > 2)
                            _MoreEvents(
                              count: allDay[index].length - 2,
                              onTap: () => _showEvents(
                                context,
                                allDay[index],
                                widget.days[index],
                                widget.onEvent,
                              ),
                            )
                          else if (!hasAllDay)
                            const SizedBox(height: 17),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final hourHeight = widget.days.length == 1
                  ? _dayViewHourHeight
                  : math.max(
                      _minimumWeekHourHeight,
                      (constraints.maxHeight - _timeGridPadding) / 24,
                    );
              return _timeGrid(context, hourHeight);
            },
          ),
        ),
      ],
    );
  }

  Widget _timeGrid(BuildContext context, double hourHeight) {
    final colors = Theme.of(context).colorScheme;
    final dayHeight = hourHeight * 24;
    final containsToday =
        widget.days.any((day) => DateUtils.isSameDay(day, widget.today));
    final nowOffset = calendarMinute(widget.today) * hourHeight / 60;

    return Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        key: const ValueKey('calendar-time-viewport'),
        controller: _scroll,
        child: SizedBox(
          key: const ValueKey('calendar-time-content'),
          height: dayHeight + _timeGridPadding,
          child: Stack(
            children: [
              Positioned.fill(
                top: _timeGridInset,
                bottom: _timeGridInset,
                child: Row(
                  key: _gridKey,
                  children: [
                    const SizedBox(width: _gutter),
                    for (final day in widget.days)
                      Expanded(child: _dayColumn(context, day, hourHeight)),
                  ],
                ),
              ),
              for (int hour = 0; hour <= 24; hour++)
                if (!containsToday ||
                    (hour * hourHeight - nowOffset).abs() >= 15)
                  PositionedDirectional(
                    top: hour * hourHeight,
                    start: 0,
                    width: _gutter - 8,
                    child: Text(
                      calendarTime(context, DateTime(2000, 1, 1, hour)),
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.1,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              if (containsToday)
                PositionedDirectional(
                  top: (nowOffset - 2).clamp(0, dayHeight - 4),
                  start: 2,
                  width: _gutter - 8,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          calendarTime(context, widget.today),
                          maxLines: 1,
                          style: TextStyle(
                            color: colors.onPrimary,
                            fontSize: 10,
                            height: 1,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [
                              ui.FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayColumn(BuildContext context, DateTime day, double hourHeight) {
    final dayHeight = hourHeight * 24;
    final colors = Theme.of(context).colorScheme;
    final isToday = DateUtils.isSameDay(day, widget.today);
    final weekend = day.weekday >= DateTime.saturday;
    final events = calendarTimelineEvents(
      widget.byDay[day] ?? [],
      day,
      22 * 60 / hourHeight,
    );
    return LayoutBuilder(
      builder: (context, constraints) => ColoredBox(
        color: weekend ? calendarShade(colors) : colors.surface,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: Column(
                  children: List.generate(
                    24,
                    (_) => Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: calendarRule(colors)),
                            left: BorderSide(color: calendarRule(colors)),
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.onCreate != null)
              Positioned.fill(
                child: GestureDetector(
                  key: ValueKey(('calendar-time-grid', day)),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (details) =>
                      _startDrag(details, _TimelineDragKind.create),
                  onPanUpdate: _updateDrag,
                  onPanEnd: (_) => _finishDrag(),
                  onPanCancel: _cancelDrag,
                  onDoubleTapDown: (details) =>
                      _doubleTap = details.globalPosition,
                  onDoubleTap: () => _create(_oneHour(_doubleTap!)),
                ),
              ),
            for (final item in events)
              PositionedDirectional(
                start: constraints.maxWidth / item.columns * item.column + 2,
                top: item.start * hourHeight / 60,
                width: constraints.maxWidth / item.columns - 3 > 0
                    ? constraints.maxWidth / item.columns - 3
                    : 1,
                height: ((item.end - item.start) * hourHeight / 60 - 2)
                    .clamp(1.0, dayHeight),
                child: _timedTile(item, day),
              ),
            if (_draftSelection(day, allDay: false) case final selection?)
              PositionedDirectional(
                top: selection.$1 * hourHeight / 60,
                height: ((selection.$2 - selection.$1) * hourHeight / 60).clamp(2, dayHeight),
                start: 2,
                end: 2,
                child: _timedDraftTile(context, day),
              ),
            if (_drag case final drag? when !drag.isDraft)
              if (_selectionOnDay(drag.dates, day) case final selection?)
                PositionedDirectional(
                  top: selection.$1 * hourHeight / 60,
                  height: ((selection.$2 - selection.$1) * hourHeight / 60)
                      .clamp(2, dayHeight),
                  start: 2,
                  end: 2,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.20),
                        border: Border.all(color: colors.primary),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
            if (isToday)
              PositionedDirectional(
                start: 0,
                end: 0,
                top: calendarMinute(widget.today) * hourHeight / 60 - 3,
                child: IgnorePointer(
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: ColoredBox(
                          color: colors.primary,
                          child: const SizedBox(height: 1),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  (double, double)? _selectionOnDay(DateTimeRange dates, DateTime day) {
    final tomorrow = calendarDayOffset(day, 1);
    if (!dates.start.isBefore(tomorrow) || !dates.end.isAfter(day)) return null;
    final start = dates.start.isBefore(day) ? 0.0 : calendarMinute(dates.start);
    final end =
        dates.end.isBefore(tomorrow) ? calendarMinute(dates.end) : 1440.0;
    return (start, end);
  }

  Widget _timedTile(TimelineEvent item, DateTime day) => Builder(
      builder: (tileContext) {
        final event = item.event;
        final tile = CalendarEventTile(
          event: event,
          timed: true,
          onOpen: widget.onEvent,
        );
        if (widget.canReschedule?.call(event) != true) return tile;
        final isFirst = DateUtils.isSameDay(event.start, day);
        final isLast = DateUtils.isSameDay(
          event.end.subtract(const Duration(milliseconds: 1)),
          day,
        );
        return GestureDetector(
          key: ValueKey(('calendar-move-event', event.id, day)),
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (details) =>
              _startDrag(details, _TimelineDragKind.move, event: event),
          onPanUpdate: _updateDrag,
          onPanEnd: (_) => _finishDrag(),
          onPanCancel: _cancelDrag,
          child: Stack(
            fit: StackFit.expand,
            children: [
              tile,
              if (isFirst)
                PositionedDirectional(
                  top: 0,
                  start: 0,
                  end: 0,
                  child: _resizeHandle(event, _TimelineDragKind.start, tileContext),
                ),
              if (isLast)
                PositionedDirectional(
                  bottom: 0,
                  start: 0,
                  end: 0,
                  child: _resizeHandle(event, _TimelineDragKind.end, tileContext),
                ),
            ],
          ),
        );
      },
      );

  Widget _resizeHandle(WorkspaceCalendarEvent event, _TimelineDragKind kind, BuildContext tileContext) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        key: ValueKey(('calendar-resize-event', event.id, kind.name)),
        dragStartBehavior: DragStartBehavior.down,
        behavior: HitTestBehavior.translucent,
        onDoubleTap: () => widget.onEvent(event, calendarAnchor(tileContext)),
        onPanStart: (details) => _startDrag(details, kind, event: event),
        onPanUpdate: _updateDrag,
        onPanEnd: (_) => _finishDrag(),
        onPanCancel: _cancelDrag,
        child: const SizedBox(height: 5),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.day,
    required this.today,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final DateTime day;
  final bool today;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          DateFormat.yMMMMEEEEd(context.locale.toLanguageTag()).format(day),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 43,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: day.weekday >= DateTime.saturday && !today
                          ? colors.onSurfaceVariant
                          : colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                _DayNumber(
                  day: day.day,
                  today: today,
                  selected: selected,
                  dimmed: day.weekday >= DateTime.saturday && !today,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DayNumber extends StatelessWidget {
  const _DayNumber({
    required this.day,
    required this.today,
    required this.selected,
    required this.dimmed,
    this.compact = false,
  });

  final int day;
  final bool today;
  final bool selected;
  final bool dimmed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = today
        ? colors.onPrimary
        : dimmed
            ? colors.onSurfaceVariant
            : colors.onSurface;
    return Container(
      width: compact ? 21 : 24,
      height: compact ? 21 : 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: today
            ? colors.primary
            : selected
                ? colors.primary.withValues(alpha: 0.16)
                : null,
      ),
      child: Text(
        '$day',
        style: TextStyle(
          fontSize: compact ? 11 : 13,
          color: foreground,
          fontWeight: today || selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}

class CalendarEventTile extends StatefulWidget {
  const CalendarEventTile({
    super.key,
    required this.event,
    required this.onOpen,
    this.timed = false,
  });

  final WorkspaceCalendarEvent event;
  final CalendarOpenEvent onOpen;
  final bool timed;

  @override
  State<CalendarEventTile> createState() => _CalendarEventTileState();
}

class _CalendarEventTileState extends State<CalendarEventTile> {
  final _focus = FocusNode();

  void _open() => widget.onOpen(widget.event, calendarAnchor(context));

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final timed = widget.timed;
    final colors = Theme.of(context).colorScheme;
    final accent = event.color ?? colors.primary;
    final title = calendarEventTitle(event);
    return Semantics(
      button: true,
      onTap: _open,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.enter): _open},
        child: Tooltip(
          message: title,
          child: Material(
            color: Color.alphaBlend(accent.withValues(alpha: 0.19), colors.surface),
            borderRadius: BorderRadius.circular(4),
            clipBehavior: Clip.hardEdge,
            child: InkWell(
              focusNode: _focus,
              excludeFromSemantics: true,
              onTap: _focus.requestFocus,
              onDoubleTap: _open,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final multiline = timed && constraints.maxHeight >= 47;
                  return Container(
                    constraints: const BoxConstraints(minHeight: 18),
                    padding: const EdgeInsetsDirectional.fromSTEB(5, 1, 2, 1),
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(color: accent, width: 2),
                      ),
                    ),
                    alignment: timed
                        ? AlignmentDirectional.topStart
                        : AlignmentDirectional.centerStart,
                    child: constraints.maxHeight < 16
                        ? null
                        : ClipRect(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: multiline && constraints.maxHeight >= 62
                                      ? 2
                                      : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    height: 1.18,
                                    fontWeight: FontWeight.w600,
                                    color: _coloredText(accent, colors),
                                  ),
                                ),
                                if (multiline)
                                  Text(
                                    '${calendarTime(context, event.start)} – ${calendarTime(context, event.end)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      height: 1.15,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CalendarMonthGrid extends StatelessWidget {
  const CalendarMonthGrid({
    super.key,
    required this.selected,
    required this.today,
    required this.firstWeekday,
    required this.byDay,
    required this.onDay,
    required this.onEvent,
  });

  final DateTime selected;
  final DateTime today;
  final int firstWeekday;
  final CalendarDayEvents byDay;
  final ValueChanged<DateTime> onDay;
  final CalendarOpenEvent onEvent;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(selected.year, selected.month);
    final start = calendarWeekStart(first, firstWeekday);
    final daysInMonth = DateUtils.getDaysInMonth(first.year, first.month);
    final weeks = (((first.weekday - firstWeekday) % 7) + daysInMonth + 6) ~/ 7;
    final colors = Theme.of(context).colorScheme;

    return Column(
      children: [
        _WeekdayRow(start: start),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final rowHeight =
                  (constraints.maxHeight / weeks).clamp(92.0, double.infinity);
              final slots = ((rowHeight - 33) ~/ 22).clamp(1, 8);
              return ListView.builder(
                itemCount: weeks,
                itemExtent: rowHeight,
                itemBuilder: (context, week) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List.generate(7, (index) {
                    final day = calendarDayOffset(start, week * 7 + index);
                    final events = byDay[day] ?? [];
                    final overflow = events.length > slots;
                    final shownEvents = overflow ? slots - 1 : slots;
                    return Expanded(
                      child: Material(
                        color: day.weekday >= DateTime.saturday
                            ? calendarShade(colors)
                            : colors.surface,
                        child: InkWell(
                          onTap: () => onDay(day),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(5, 3, 5, 2),
                            decoration: BoxDecoration(
                              border: Border(
                                top: BorderSide(color: calendarRule(colors)),
                                left: BorderSide(color: calendarRule(colors)),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: _DayNumber(
                                    day: day.day,
                                    today: DateUtils.isSameDay(day, today),
                                    selected: day == selected,
                                    dimmed: day.month != selected.month,
                                  ),
                                ),
                                for (final event in events.take(shownEvents))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: CalendarEventTile(
                                      event: event,
                                      onOpen: onEvent,
                                    ),
                                  ),
                                if (overflow)
                                  _MoreEvents(
                                    count: events.length - shownEvents,
                                    onTap: () => onDay(day),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MoreEvents extends StatelessWidget {
  const _MoreEvents({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 0, 2),
          child: Text(
            '+$count',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
}

Future<void> _showEvents(
  BuildContext context,
  List<WorkspaceCalendarEvent> events,
  DateTime day,
  CalendarOpenEvent onEvent,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        DateFormat.yMMMMEEEEd(context.locale.toLanguageTag()).format(day),
      ),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final event in events)
              Builder(
                builder: (context) => ListTile(
                  title: Text(calendarEventTitle(event)),
                  onTap: () {
                    final anchor = calendarAnchor(context);
                    Navigator.of(dialogContext).pop();
                    onEvent(event, anchor);
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _WeekdayRow extends StatelessWidget {
  const _WeekdayRow({required this.start, this.compact = false});

  final DateTime start;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final format =
        DateFormat(compact ? 'EEEEE' : 'EEE', context.locale.toLanguageTag());
    return SizedBox(
      height: compact ? 19 : 31,
      child: Row(
        children: List.generate(7, (index) {
          return Expanded(
            child: Center(
              child: Text(
                format.format(calendarDayOffset(start, index)),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 10 : 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class CalendarMiniMonth extends StatelessWidget {
  const CalendarMiniMonth({
    super.key,
    required this.month,
    required this.today,
    required this.selected,
    required this.firstWeekday,
    required this.byDay,
    required this.onDay,
    required this.onMonth,
    this.includeAdjacentDays = false,
    this.onNavigate,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final int firstWeekday;
  final CalendarDayEvents byDay;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onMonth;
  final bool includeAdjacentDays;
  final ValueChanged<int>? onNavigate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locale = context.locale.toLanguageTag();
    final start =
        calendarWeekStart(DateTime(month.year, month.month), firstWeekday);
    final navigate = onNavigate;
    final caption = TextButton(
      onPressed: onMonth,
      style: TextButton.styleFrom(
        foregroundColor: colors.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(0, 29),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        (navigate == null ? DateFormat.MMMM(locale) : DateFormat.yMMMM(locale))
            .format(month),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (navigate == null)
          Align(alignment: AlignmentDirectional.centerStart, child: caption)
        else
          Row(
            children: [
              _monthArrow(-1, navigate),
              Expanded(child: Center(child: caption)),
              _monthArrow(1, navigate),
            ],
          ),
        _WeekdayRow(start: start, compact: true),
        for (int week = 0; week < 6; week++)
          Row(
            children: List.generate(7, (index) {
              final day = calendarDayOffset(start, week * 7 + index);
              final dimmed = day.month != month.month;
              final hasEvents = byDay.containsKey(day);
              return Expanded(
                child: SizedBox(
                  height: 23,
                  child: !dimmed || includeAdjacentDays
                      ? Tooltip(
                          message: DateFormat.yMMMMEEEEd(locale).format(day),
                          child: InkWell(
                            onTap: () => onDay(day),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                _DayNumber(
                                  day: day.day,
                                  today: DateUtils.isSameDay(day, today),
                                  selected: day == selected,
                                  dimmed: dimmed,
                                  compact: true,
                                ),
                                if (hasEvents)
                                  Positioned(
                                    bottom: 1,
                                    child: Container(
                                      width: 3,
                                      height: 3,
                                      decoration: BoxDecoration(
                                        color: DateUtils.isSameDay(day, today)
                                            ? colors.onPrimary
                                            : colors.primary,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : null,
                ),
              );
            }),
          ),
      ],
    );
  }

  Widget _monthArrow(int direction, ValueChanged<int> navigate) {
    final previous = direction < 0;
    return IconButton(
      tooltip: (previous
              ? LocaleKeys.calendar_navigation_previousMonth
              : LocaleKeys.calendar_navigation_nextMonth)
          .tr(),
      icon: Icon(
        previous ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
        size: 18,
      ),
      onPressed: () => navigate(direction),
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
    );
  }
}
