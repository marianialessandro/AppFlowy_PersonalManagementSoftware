import 'dart:async';

import 'package:appflowy/core/frameless_window.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/widgets/sidebar_resizer.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'calendar_dates.dart';
import 'calendar_event_editor.dart';
import 'calendar_grids.dart';
import 'calendar_sidebar.dart';
import 'mac_calendar_service.dart';

class WorkspaceCalendarScreen extends StatefulWidget {
  const WorkspaceCalendarScreen({
    super.key,
    this.service = const MacCalendarService(),
    this.sidebarWidth = HomeSizes.minimumSidebarWidth,
  });

  final MacCalendarService service;
  final double sidebarWidth;

  @override
  State<WorkspaceCalendarScreen> createState() =>
      _WorkspaceCalendarScreenState();
}

class _WorkspaceCalendarScreenState extends State<WorkspaceCalendarScreen>
    with WidgetsBindingObserver {
  DateTime _now = DateTime.now();
  DateTime _selected = DateUtils.dateOnly(DateTime.now());
  WorkspaceCalendarPeriod _period = WorkspaceCalendarPeriod.week;
  MacCalendarSnapshot? _snapshot;
  (DateTime, DateTime)? _requestedRange;
  final _hiddenSources = <String>{};
  StreamSubscription<void>? _updates;
  Timer? _clock;
  Timer? _refresh;
  bool _filtersVisible = true;
  bool _failed = false;
  bool _requestingAccess = false;
  int _loadGeneration = 0;
  WorkspaceCalendarEvent? _draftEvent;
  final _dayTimeline = GlobalKey<CalendarTimelineState>();
  final _weekTimeline = GlobalKey<CalendarTimelineState>();

  int get _firstWeekday =>
      _snapshot?.firstWeekday ??
      (MaterialLocalizations.of(context).firstDayOfWeekIndex + 6) % 7 + 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates = widget.service.updates.listen(
      (_) {
        _refresh?.cancel();
        _refresh =
            Timer(const Duration(milliseconds: 220), () => _load(force: true));
      },
      onError: (Object _) {},
    );
    _clock = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() => _now = DateTime.now()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _now = DateTime.now());
      unawaited(_load(force: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_updates?.cancel());
    _clock?.cancel();
    _refresh?.cancel();
    super.dispose();
  }

  (DateTime, DateTime) _visibleRange() {
    if (_period == WorkspaceCalendarPeriod.year) {
      return (DateTime(_selected.year), DateTime(_selected.year + 1));
    }
    final month = DateTime(_selected.year, _selected.month);
    final first = calendarWeekStart(month, _firstWeekday);
    return (first, calendarDayOffset(first, 42));
  }

  Future<void> _load({bool force = false}) async {
    final range = _visibleRange();
    if (!force && range == _requestedRange) return;
    if (!force &&
        _snapshot != null &&
        _snapshot?.access != MacCalendarAccess.ready) {
      return;
    }
    _requestedRange = range;
    final generation = ++_loadGeneration;
    try {
      final snapshot = await widget.service.load(range.$1, range.$2);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _snapshot = snapshot;
        _failed = false;
      });
      if (_visibleRange() != range) await _load();
    } on PlatformException {
      _loadFailed(generation);
    } on MissingPluginException {
      _loadFailed(generation);
    }
  }

  void _loadFailed(int generation) {
    if (!mounted || generation != _loadGeneration) return;
    setState(() => _failed = true);
  }

  Future<void> _requestAccess() async {
    setState(() => _requestingAccess = true);
    try {
      await widget.service.requestAccess();
      if (mounted) await _load(force: true);
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _requestingAccess = false);
    }
  }

  Future<void> _openSettings() async {
    try {
      await widget.service.openSettings();
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _select(DateTime date, [WorkspaceCalendarPeriod? period]) {
    setState(() {
      _selected = DateUtils.dateOnly(date);
      _period = period ?? _period;
    });
    unawaited(_load());
  }

  void _navigate(int direction) {
    _select(
      switch (_period) {
        WorkspaceCalendarPeriod.day => calendarDayOffset(_selected, direction),
        WorkspaceCalendarPeriod.week =>
          calendarDayOffset(_selected, direction * 7),
        WorkspaceCalendarPeriod.month =>
          calendarMonthOffset(_selected, direction),
        WorkspaceCalendarPeriod.year =>
          calendarMonthOffset(_selected, direction * 12),
      },
    );
  }

  void _openDay(DateTime date) => _select(date, WorkspaceCalendarPeriod.day);

  List<MacCalendarSource> get _writableSources =>
      _snapshot?.sources.where((source) => source.isWritable).toList() ?? [];

  bool _canReschedule(WorkspaceCalendarEvent event) =>
      _snapshot?.sources.any(
        (source) => source.isWritable && source.id == event.sourceId,
      ) ??
      false;

  void _newEvent(Rect anchor) {
    final hour = DateUtils.isSameDay(_selected, _now) ? _now.hour : 9;
    final start = DateTime(_selected.year, _selected.month, _selected.day, hour);
    _createEvent(DateTimeRange(start: start, end: start.add(const Duration(hours: 1))), anchor);
  }

  void _createEvent(DateTimeRange dates, Rect anchor) {
    if (_writableSources.isEmpty) return;
    unawaited(_editEvent(dates, anchor));
  }

  Future<void> _editEvent(DateTimeRange dates, Rect anchor, {WorkspaceCalendarEvent? event}) async {
    final sources = _writableSources;
    final source = event == null
        ? sources.where((source) => source.id == _snapshot?.defaultSourceId).firstOrNull ?? sources.first
        : _snapshot?.sources.where((source) => source.id == event.sourceId).firstOrNull;
    final isDraft = event == null;
    final timeline = _period == WorkspaceCalendarPeriod.day ? _dayTimeline.currentState : _weekTimeline.currentState;
    if (isDraft) {
      final draft = WorkspaceCalendarEvent(
        id: '',
        title: LocaleKeys.workspaceCalendar_newEventTitle.tr(),
        start: dates.start,
        end: dates.end,
        isAllDay: false,
        color: source?.color,
      );
      setState(() => _draftEvent = draft);
    }
    final saved = await showCalendarEventEditor(
      context: context,
      anchor: anchor,
      dates: dates,
      sources: sources,
      source: source,
      service: widget.service,
      event: event,
      draftResizeHandles: isDraft ? timeline?.buildDraftResizeHandles : null,
      onDraftChanged: isDraft ? (draft) {
        if (mounted) setState(() => _draftEvent = draft);
      } : null,
    );
    if (!mounted) return;
    if (isDraft) {
      setState(() {
        _draftEvent = null;
        if (saved != null) _selected = DateUtils.dateOnly(saved);
      });
    }
    if (saved != null) await _load(force: true);
  }

  Future<void> _reschedule(
    WorkspaceCalendarEvent event,
    DateTimeRange dates,
  ) async {
    if (!_canReschedule(event)) return;
    if (event.isRecurring) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(LocaleKeys.workspaceCalendar_editOccurrence.tr()),
          content:
              Text(LocaleKeys.workspaceCalendar_editOccurrenceDescription.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(LocaleKeys.button_cancel.tr()),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(LocaleKeys.button_save.tr()),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    try {
      await widget.service.reschedule(event, dates);
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocaleKeys.workspaceCalendar_saveFailed.tr())),
        );
      }
    }
    if (mounted) await _load(force: true);
  }

  void _openEvent(WorkspaceCalendarEvent event, Rect anchor) {
    final end = event.end.isBefore(event.start) ? event.start : event.end;
    unawaited(_editEvent(DateTimeRange(start: event.start, end: end), anchor, event: event));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locale = context.locale.toLanguageTag();
    final snapshot = _snapshot;
    final byDay =
        snapshot?.access == MacCalendarAccess.ready ? _eventsByDay() : null;

    return Material(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 860 &&
              constraints.maxWidth - widget.sidebarWidth >= 480;
          final filtersInline = wide && _filtersVisible && byDay != null;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (filtersInline)
                SizedBox(
                  width: widget.sidebarWidth,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CalendarSidebar(
                        key: const ValueKey('calendar-sidebar'),
                        sources: snapshot!.sources,
                        hiddenSources: _hiddenSources,
                        selected: _selected,
                        today: _now,
                        firstWeekday: _firstWeekday,
                        byDay: byDay,
                        onToggle: _toggleSource,
                        onDay: (day) => _select(day),
                        onMonth: _openMonth,
                        onClose: _toggleSidebar,
                      ),
                      if (context.read<HomeSettingBloc?>() != null)
                        const PositionedDirectional(
                          top: 0,
                          bottom: 0,
                          end: 0,
                          child: SidebarResizer(),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _toolbar(colors, locale, wide, filtersInline),
                    Divider(height: 1, color: calendarRule(colors)),
                    Expanded(
                      child: _failed || byDay == null
                          ? _statusView(colors)
                          : _calendarView(byDay),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _toolbar(
    ColorScheme colors,
    String locale,
    bool wide,
    bool filtersInline,
  ) {
    final heading = switch (_period) {
      WorkspaceCalendarPeriod.day =>
        DateFormat.yMMMMd(locale).format(_selected),
      WorkspaceCalendarPeriod.week ||
      WorkspaceCalendarPeriod.month =>
        DateFormat.yMMMM(locale).format(_selected),
      WorkspaceCalendarPeriod.year => DateFormat.y(locale).format(_selected),
    };
    final controlsBackground = Color.alphaBlend(
      colors.onSurface.withValues(alpha: 0.055),
      colors.surface,
    );
    final labels = {
      WorkspaceCalendarPeriod.day:
          LocaleKeys.calendar_navigation_views_day.tr(),
      WorkspaceCalendarPeriod.week:
          LocaleKeys.calendar_navigation_views_week.tr(),
      WorkspaceCalendarPeriod.month:
          LocaleKeys.calendar_navigation_views_month.tr(),
      WorkspaceCalendarPeriod.year:
          LocaleKeys.calendar_navigation_views_year.tr(),
    };
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_snapshot?.access == MacCalendarAccess.ready)
          _toolbarIcon(
            label: LocaleKeys.workspaceCalendar_sources.tr(),
            icon: Icons.view_sidebar_outlined,
            background: controlsBackground,
            onPressed: wide ? _toggleSidebar : _showSidebarDialog,
          ),
        if (_writableSources.isNotEmpty) ...[
          const SizedBox(width: 6),
          Builder(
            builder: (context) => _toolbarIcon(
              label: LocaleKeys.calendar_newEventButtonTooltip.tr(),
              icon: Icons.add_rounded,
              background: controlsBackground,
              onPressed: () => _newEvent(calendarAnchor(context)),
            ),
          ),
        ],
      ],
    );
    final periods = DecoratedBox(
      key: const ValueKey('calendar-period-picker'),
      decoration: BoxDecoration(
        color: controlsBackground,
        border: Border.all(color: calendarRule(colors)),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in labels.entries)
              Semantics(
                selected: entry.key == _period,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: entry.key == _period
                        ? colors.primary
                        : colors.onSurface,
                    backgroundColor: entry.key == _period
                        ? colors.primary.withValues(alpha: 0.15)
                        : Colors.transparent,
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    textStyle: TextStyle(
                      fontSize: 13,
                      fontWeight: entry.key == _period
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  onPressed: () => _select(_selected, entry.key),
                  child: Text(entry.value),
                ),
              ),
          ],
        ),
      ),
    );
    final dateControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _toolbarIcon(
          label: LocaleKeys.button_previous.tr(),
          icon: Icons.chevron_left_rounded,
          background: controlsBackground,
          onPressed: () => _navigate(-1),
          size: 30,
        ),
        const SizedBox(width: 5),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            backgroundColor: controlsBackground,
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            textStyle:
                const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          onPressed: () => _select(DateTime.now()),
          child: Text(LocaleKeys.calendar_navigation_today.tr()),
        ),
        const SizedBox(width: 5),
        _toolbarIcon(
          label: LocaleKeys.button_next.tr(),
          icon: Icons.chevron_right_rounded,
          background: controlsBackground,
          onPressed: () => _navigate(1),
          size: 30,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final roomForCenteredControls = constraints.maxWidth >= 516;
          final leadingPadding = filtersInline ? 0.0 : 17.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (roomForCenteredControls)
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding:
                            EdgeInsetsDirectional.only(start: leadingPadding),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: actions,
                        ),
                      ),
                    ),
                    periods,
                    const Expanded(
                      child: MoveWindowDetector(child: SizedBox(height: 34)),
                    ),
                  ],
                )
              else
                Padding(
                  padding: EdgeInsetsDirectional.only(start: leadingPadding),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 4,
                    children: [actions, periods],
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: MoveWindowDetector(
                      child: _calendarHeading(
                        heading,
                        locale,
                        colors,
                        roomForCenteredControls,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  dateControls,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _calendarHeading(
    String heading,
    String locale,
    ColorScheme colors,
    bool wide,
  ) {
    final year = DateFormat.y(locale).format(_selected);
    final yearAt = _period == WorkspaceCalendarPeriod.year
        ? -1
        : heading.lastIndexOf(year);
    return Semantics(
      header: true,
      child: Text.rich(
        yearAt < 0
            ? TextSpan(text: heading)
            : TextSpan(
                children: [
                  TextSpan(text: heading.substring(0, yearAt)),
                  TextSpan(
                    text: year,
                    style: const TextStyle(fontWeight: FontWeight.w400),
                  ),
                  TextSpan(text: heading.substring(yearAt + year.length)),
                ],
              ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: wide ? 33 : 25,
          height: 1.15,
          letterSpacing: -0.75,
          fontWeight: FontWeight.w700,
          color: colors.onSurface,
        ),
      ),
    );
  }

  Widget _toolbarIcon({
    required String label,
    required IconData icon,
    required Color background,
    required VoidCallback onPressed,
    double size = 34,
  }) {
    final radius = BorderRadius.circular(10);
    return Material(
      color: background,
      borderRadius: radius,
      child: Semantics(
        label: label,
        child: IconButton(
          tooltip: label,
          onPressed: onPressed,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          padding: EdgeInsets.zero,
          splashRadius: size / 2,
          icon: Icon(icon, size: 19),
        ),
      ),
    );
  }

  Widget _statusView(ColorScheme colors) {
    final access = _snapshot?.access;
    if (!_failed && access == null) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final title = _failed
        ? LocaleKeys.workspaceCalendar_loadFailed
        : switch (access) {
            MacCalendarAccess.needsPermission =>
              LocaleKeys.workspaceCalendar_accessTitle,
            MacCalendarAccess.restricted =>
              LocaleKeys.workspaceCalendar_restrictedTitle,
            _ => LocaleKeys.workspaceCalendar_deniedTitle,
          };
    final String? help = _failed
        ? null
        : switch (access) {
            MacCalendarAccess.needsPermission =>
              LocaleKeys.workspaceCalendar_accessDescription,
            MacCalendarAccess.restricted => null,
            _ => LocaleKeys.workspaceCalendar_deniedDescription,
          };
    final String? action = _failed
        ? LocaleKeys.workspaceCalendar_retry
        : switch (access) {
            MacCalendarAccess.needsPermission =>
              LocaleKeys.workspaceCalendar_allowAccess,
            MacCalendarAccess.restricted => null,
            _ => LocaleKeys.workspaceCalendar_openSettings,
          };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 350),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: 26,
                color: colors.primary,
              ),
              const SizedBox(height: 12),
              Text(
                title.tr(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (help != null) ...[
                const SizedBox(height: 6),
                Text(
                  help.tr(),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _requestingAccess
                      ? null
                      : _failed
                          ? () => _load(force: true)
                          : access == MacCalendarAccess.needsPermission
                              ? _requestAccess
                              : _openSettings,
                  child: Text(action.tr()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _toggleSidebar() => setState(() => _filtersVisible = !_filtersVisible);

  void _toggleSource(String id) {
    setState(() {
      if (!_hiddenSources.remove(id)) _hiddenSources.add(id);
    });
  }

  void _openMonth(DateTime month) {
    final months =
        (month.year - _selected.year) * 12 + month.month - _selected.month;
    _select(
      calendarMonthOffset(_selected, months),
      WorkspaceCalendarPeriod.month,
    );
  }

  Future<void> _showSidebarDialog() {
    return showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: HomeSizes.minimumSidebarWidth,
            height: 440,
            child: CalendarSidebar(
              sources: _snapshot!.sources,
              hiddenSources: _hiddenSources,
              selected: _selected,
              today: _now,
              firstWeekday: _firstWeekday,
              byDay: _eventsByDay(),
              onToggle: (id) {
                _toggleSource(id);
                updateDialog(() {});
              },
              onDay: (day) {
                Navigator.pop(dialogContext);
                _select(day);
              },
              onMonth: (month) {
                Navigator.pop(dialogContext);
                _openMonth(month);
              },
              onClose: () => Navigator.pop(dialogContext),
            ),
          ),
        ),
      ),
    );
  }

  List<DateTime> _weekDays() {
    final weekStart = calendarWeekStart(_selected, _firstWeekday);
    return List.generate(7, (index) => calendarDayOffset(weekStart, index));
  }

  CalendarDayEvents _eventsByDay() {
    final range = _visibleRange();
    return calendarEventsByDay(
      _snapshot!.events
          .where((event) => !_hiddenSources.contains(event.sourceId)),
      range.$1,
      range.$2,
    );
  }

  Widget _calendarView(CalendarDayEvents byDay) {
    return switch (_period) {
      WorkspaceCalendarPeriod.day ||
      WorkspaceCalendarPeriod.week =>
        CalendarTimeline(
          key: _period == WorkspaceCalendarPeriod.day ? _dayTimeline : _weekTimeline,
          days: _period == WorkspaceCalendarPeriod.day
              ? [_selected]
              : _weekDays(),
          today: _now,
          selected: _selected,
          byDay: byDay,
          onDay: _openDay,
          onEvent: _openEvent,
          onCreate: _writableSources.isEmpty ? null : _createEvent,
          draftEvent: _draftEvent,
          canReschedule: _canReschedule,
          onReschedule: (event, dates) => unawaited(_reschedule(event, dates)),
        ),
      WorkspaceCalendarPeriod.month => CalendarMonthGrid(
          selected: _selected,
          today: _now,
          firstWeekday: _firstWeekday,
          byDay: byDay,
          onDay: _openDay,
          onEvent: _openEvent,
        ),
      WorkspaceCalendarPeriod.year => _yearView(byDay),
    };
  }

  Widget _yearView(CalendarDayEvents byDay) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth ~/ 205).clamp(2, 4);
          return GridView.builder(
            padding: const EdgeInsets.all(18),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: 195,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: 12,
            itemBuilder: (_, index) {
              final month = DateTime(_selected.year, index + 1);
              return CalendarMiniMonth(
                month: month,
                today: _now,
                selected: _selected,
                firstWeekday: _firstWeekday,
                byDay: byDay,
                onDay: _openDay,
                onMonth: () => _select(month, WorkspaceCalendarPeriod.month),
              );
            },
          );
        },
      );
}
