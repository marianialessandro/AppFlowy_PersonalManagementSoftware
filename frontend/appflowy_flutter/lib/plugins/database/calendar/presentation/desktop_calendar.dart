import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_bloc.dart';
import 'package:calendar_view/calendar_view.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

enum _CalendarPeriod {
  day(LocaleKeys.calendar_navigation_views_day),
  week(LocaleKeys.calendar_navigation_views_week),
  month(LocaleKeys.calendar_navigation_views_month),
  year(LocaleKeys.calendar_navigation_views_year);

  const _CalendarPeriod(this.label);

  final String label;
}

class DesktopCalendar extends StatefulWidget {
  const DesktopCalendar({
    super.key,
    required this.events,
    required this.firstDayOfWeek,
    required this.onOpen,
    required this.onClose,
    required this.unscheduledEvents,
    this.onCreate,
    this.onMove,
  });

  final Events events;
  final int firstDayOfWeek;
  final ValueChanged<CalendarDayEvent> onOpen;
  final VoidCallback onClose;
  final Widget unscheduledEvents;
  final ValueChanged<DateTime>? onCreate;
  final void Function(CalendarDayEvent event, DateTime day)? onMove;

  @override
  State<DesktopCalendar> createState() => _DesktopCalendarState();
}

class _DesktopCalendarState extends State<DesktopCalendar> {
  DateTime _selectedDay = DateUtils.dateOnly(DateTime.now());
  _CalendarPeriod _period = _CalendarPeriod.month;
  final TextEditingController _search = TextEditingController();
  final ScrollController _timelineScroll =
      ScrollController(initialScrollOffset: 8 * 48);

  DateTime _dayOffset(DateTime day, int offset) =>
      DateTime(day.year, day.month, day.day + offset);

  DateTime _weekStart(DateTime day) =>
      _dayOffset(day, -((day.weekday - widget.firstDayOfWeek) % 7));

  DateTime _moveToMonth(int year, int month) {
    final first = DateTime(year, month);
    final lastDay = DateUtils.getDaysInMonth(first.year, first.month);
    return DateTime(
      first.year,
      first.month,
      _selectedDay.day.clamp(1, lastDay).toInt(),
    );
  }

  void _select(DateTime day, {_CalendarPeriod? period}) {
    setState(() {
      _selectedDay = DateUtils.dateOnly(day);
      _period = period ?? _period;
    });
  }

  void _navigate(int direction) {
    final day = switch (_period) {
      _CalendarPeriod.day => _dayOffset(_selectedDay, direction),
      _CalendarPeriod.week => _dayOffset(_selectedDay, direction * 7),
      _CalendarPeriod.month =>
        _moveToMonth(_selectedDay.year, _selectedDay.month + direction),
      _CalendarPeriod.year =>
        _moveToMonth(_selectedDay.year + direction, _selectedDay.month),
    };
    _select(day);
  }

  Future<void> _jumpToDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _selectedDay,
      firstDate: DateTime(_selectedDay.year < 1900 ? _selectedDay.year : 1900),
      lastDate:
          DateTime(_selectedDay.year > 2200 ? _selectedDay.year : 2200, 12, 31),
    );
    if (mounted && date != null) {
      _select(date);
    }
  }

  String _heading(String locale) {
    final start = _weekStart(_selectedDay);
    final end = _dayOffset(start, 6);
    return switch (_period) {
      _CalendarPeriod.day => DateFormat.yMMMMd(locale).format(_selectedDay),
      _CalendarPeriod.week =>
        '${DateFormat.MMMd(locale).format(start)} – ${DateFormat.yMMMd(locale).format(end)}',
      _CalendarPeriod.month => DateFormat.yMMMM(locale).format(_selectedDay),
      _CalendarPeriod.year => DateFormat.y(locale).format(_selectedDay),
    };
  }

  @override
  void dispose() {
    _search.dispose();
    _timelineScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locale = context.locale.toLanguageTag();
    final events = [...widget.events]..sort((a, b) => a.date.compareTo(b.date));
    final byDay = <DateTime, Events>{};
    for (final event in events) {
      byDay.putIfAbsent(DateUtils.dateOnly(event.date), () => []).add(event);
    }
    final query = _search.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? const <CalendarEventData<CalendarDayEvent>>[]
        : events
            .where((event) => event.title.toLowerCase().contains(query))
            .toList();
    final agenda = _agenda(
      context,
      query.isEmpty ? byDay[_selectedDay] ?? [] : matches,
      isSearch: query.isNotEmpty,
      locale: locale,
    );

    return Material(
      color: colors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(context),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: _jumpToDate,
                  child: Text(
                    _heading(locale),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                ..._CalendarPeriod.values.map(
                  (period) => ChoiceChip(
                    key: ValueKey(period.label),
                    label: Text(period.label.tr()),
                    selected: _period == period,
                    onSelected: (_) => _select(_selectedDay, period: period),
                    showCheckmark: false,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final calendar = switch (_period) {
                    _CalendarPeriod.day =>
                      _timeline(context, [_selectedDay], byDay, locale),
                    _CalendarPeriod.week => _timeline(
                        context,
                        List.generate(
                          7,
                          (index) =>
                              _dayOffset(_weekStart(_selectedDay), index),
                        ),
                        byDay,
                        locale,
                      ),
                    _CalendarPeriod.month =>
                      _month(context, _selectedDay, byDay, locale),
                    _CalendarPeriod.year => _year(context, byDay, locale),
                  };
                  if (constraints.maxWidth < 860) {
                    return Column(
                      children: [
                        Expanded(flex: 3, child: calendar),
                        const SizedBox(height: 12),
                        Expanded(flex: 2, child: agenda),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: calendar),
                      const SizedBox(width: 16),
                      SizedBox(width: 260, child: agenda),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final onCreate = widget.onCreate;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: LocaleKeys.button_previous.tr(),
          onPressed: () => _navigate(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        OutlinedButton(
          onPressed: () => _select(DateTime.now()),
          child: Text(LocaleKeys.calendar_navigation_today.tr()),
        ),
        IconButton(
          tooltip: LocaleKeys.button_next.tr(),
          onPressed: () => _navigate(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (onCreate != null)
          IconButton.filledTonal(
            tooltip: LocaleKeys.calendar_newEventButtonTooltip.tr(),
            onPressed: () => onCreate(_selectedDay),
            icon: const Icon(Icons.add_rounded),
          ),
        SizedBox(
          width: 220,
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              hintText: LocaleKeys.search_label.tr(),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: LocaleKeys.button_clear.tr(),
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
            ),
          ),
        ),
        widget.unscheduledEvents,
        IconButton(
          tooltip: LocaleKeys.calendar_navigation_closePlanner.tr(),
          onPressed: widget.onClose,
          icon: const Icon(Icons.view_module_outlined),
        ),
      ],
    );
  }

  Widget _month(
    BuildContext context,
    DateTime month,
    Map<DateTime, Events> byDay,
    String locale,
  ) {
    final start = _weekStart(DateTime(month.year, month.month));
    final finalDay = DateUtils.getDaysInMonth(month.year, month.month);
    final weeks =
        ((DateTime(month.year, month.month).weekday - widget.firstDayOfWeek) %
                    7 +
                finalDay +
                6) ~/
            7;
    return LayoutBuilder(
      builder: (context, constraints) {
        final rowHeight = ((constraints.maxHeight - 36) / weeks)
            .clamp(94.0, 200.0)
            .toDouble();
        return Column(
          children: [
            SizedBox(
              height: 36,
              child: Row(
                children: List.generate(
                  7,
                  (index) => Expanded(
                    child: Center(
                      child: Text(
                        DateFormat.E(locale).format(_dayOffset(start, index)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: weeks,
                itemBuilder: (context, week) => SizedBox(
                  height: rowHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: List.generate(7, (index) {
                      final day = _dayOffset(start, week * 7 + index);
                      final events = byDay[day] ?? [];
                      return Expanded(
                        child: _monthCell(context, day, month, events),
                      );
                    }),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _monthCell(
    BuildContext context,
    DateTime day,
    DateTime month,
    Events events,
  ) {
    final colors = Theme.of(context).colorScheme;
    final isSelected = day == _selectedDay;
    final isToday = DateUtils.isSameDay(day, DateTime.now());
    return DragTarget<CalendarDayEvent>(
      onWillAcceptWithDetails: (details) =>
          widget.onMove != null && !DateUtils.isSameDay(details.data.date, day),
      onAcceptWithDetails: (details) => widget.onMove?.call(details.data, day),
      builder: (context, candidates, _) => Material(
        color: candidates.isNotEmpty || isSelected
            ? colors.primaryContainer.withValues(alpha: 0.45)
            : colors.surface,
        child: InkWell(
          onTap: () => _select(day),
          onDoubleTap: widget.onCreate == null
              ? null
              : () {
                  _select(day);
                  widget.onCreate?.call(day);
                },
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: colors.outlineVariant),
                right: BorderSide(color: colors.outlineVariant),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${day.day}',
                    style: TextStyle(
                      color: isToday
                          ? colors.primary
                          : day.month == month.month
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                      fontWeight: isToday || isSelected
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                  const SizedBox(height: 3),
                  for (final event in events.take(2))
                    _eventChip(context, event, draggable: true),
                  if (events.length > 2)
                    Text(
                      '+${events.length - 2}',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _timeline(
    BuildContext context,
    List<DateTime> days,
    Map<DateTime, Events> byDay,
    String locale,
  ) {
    final colors = Theme.of(context).colorScheme;
    final hourEvents = <(DateTime, int), Events>{};
    for (final day in days) {
      for (final event
          in byDay[day] ?? <CalendarEventData<CalendarDayEvent>>[]) {
        hourEvents.putIfAbsent((day, event.date.hour), () => []).add(event);
      }
    }

    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 66),
            for (final day in days)
              Expanded(
                child: TextButton(
                  onPressed: () => _select(day, period: _CalendarPeriod.day),
                  child: Text(
                    DateFormat(days.length == 1 ? 'EEEE' : 'E d', locale)
                        .format(day),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
        Expanded(
          child: ListView.builder(
            controller: _timelineScroll,
            itemCount: 24,
            itemBuilder: (context, hour) => IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 66,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        DateFormat.jm(locale)
                            .format(DateTime.utc(2000, 1, 1, hour)),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
                  for (final day in days)
                    Expanded(
                      child: InkWell(
                        onTap: () => _select(day),
                        onDoubleTap: widget.onCreate == null
                            ? null
                            : () {
                                _select(day);
                                widget.onCreate?.call(_atHour(day, hour));
                              },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: colors.outlineVariant),
                              left: BorderSide(
                                color: colors.outlineVariant,
                              ),
                            ),
                          ),
                          padding: const EdgeInsets.all(3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final event in hourEvents[(day, hour)] ??
                                  <CalendarEventData<CalendarDayEvent>>[])
                                _eventChip(
                                  context,
                                  event,
                                  prefix:
                                      DateFormat.jm(locale).format(event.date),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  DateTime _atHour(DateTime day, int hour) =>
      DateTime(day.year, day.month, day.day, hour);

  Widget _year(
    BuildContext context,
    Map<DateTime, Events> byDay,
    String locale,
  ) {
    final colors = Theme.of(context).colorScheme;
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 305,
        mainAxisExtent: 218,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      itemCount: 12,
      itemBuilder: (context, index) {
        final first = DateTime(_selectedDay.year, index + 1);
        final start = _weekStart(first);
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextButton(
                  onPressed: () =>
                      _select(first, period: _CalendarPeriod.month),
                  child: Text(DateFormat.MMMM(locale).format(first)),
                ),
                for (var week = 0; week < 6; week++)
                  Row(
                    children: List.generate(7, (index) {
                      final day = _dayOffset(start, week * 7 + index);
                      return Expanded(
                        child: day.month != first.month
                            ? const SizedBox(height: 26)
                            : Tooltip(
                                message:
                                    DateFormat.yMMMMEEEEd(locale).format(day),
                                child: InkWell(
                                  onTap: () =>
                                      _select(day, period: _CalendarPeriod.day),
                                  child: SizedBox(
                                    height: 26,
                                    child: Center(
                                      child: Text(
                                        '${day.day}',
                                        style: TextStyle(
                                          color: byDay.containsKey(day) ||
                                                  DateUtils.isSameDay(
                                                    day,
                                                    DateTime.now(),
                                                  )
                                              ? colors.primary
                                              : colors.onSurfaceVariant,
                                          fontWeight: byDay.containsKey(day)
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      );
                    }),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _eventChip(
    BuildContext context,
    CalendarEventData<CalendarDayEvent> event, {
    String? prefix,
    bool draggable = false,
  }) {
    final data = event.event;
    final colors = Theme.of(context).colorScheme;
    final title = event.title.isEmpty
        ? LocaleKeys.calendar_navigation_untitledEvent.tr()
        : event.title;
    final label = prefix == null ? title : '$prefix · $title';
    final chip = Material(
      color: colors.secondaryContainer,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: data == null ? null : () => widget.onOpen(data),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.onSecondaryContainer),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: !draggable || widget.onMove == null || data == null
          ? Tooltip(message: label, child: chip)
          : Draggable<CalendarDayEvent>(
              data: data,
              maxSimultaneousDrags: 1,
              feedback: Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(5),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(label),
                ),
              ),
              child: Tooltip(message: label, child: chip),
            ),
    );
  }

  Widget _agenda(
    BuildContext context,
    Events events, {
    required bool isSearch,
    required String locale,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Color.alphaBlend(
        colors.primary.withValues(alpha: 0.045),
        colors.surface,
      ),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              isSearch
                  ? LocaleKeys.search_label.tr()
                  : DateFormat.MMMMEEEEd(locale).format(_selectedDay),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Expanded(
            child: events.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      (isSearch
                              ? LocaleKeys.search_noResultForSearching
                              : LocaleKeys
                                  .calendar_mobileEventScreen_emptyTitle)
                          .tr(),
                    ),
                  )
                : ListView.builder(
                    itemCount: events.length,
                    itemBuilder: (context, index) {
                      final event = events[index];
                      final data = event.event;
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          Icons.event_outlined,
                          size: 18,
                          color: colors.primary,
                        ),
                        title: Text(
                          event.title.isEmpty
                              ? LocaleKeys.calendar_navigation_untitledEvent
                                  .tr()
                              : event.title,
                        ),
                        subtitle: Text(
                          (isSearch
                                  ? DateFormat.yMMMd(locale).add_jm()
                                  : DateFormat.jm(locale))
                              .format(event.date),
                        ),
                        onTap: data == null
                            ? null
                            : () {
                                if (isSearch) _select(event.date);
                                widget.onOpen(data);
                              },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
