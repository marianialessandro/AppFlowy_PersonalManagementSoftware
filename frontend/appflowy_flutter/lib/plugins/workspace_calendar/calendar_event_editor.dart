import 'dart:math' as math;
import 'dart:ui' as ui show TextDirection;

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'calendar_dates.dart';
import 'calendar_grids.dart';
import 'mac_calendar_service.dart';

Future<DateTime?> showCalendarEventEditor({
  required BuildContext context,
  required Rect anchor,
  required DateTimeRange dates,
  required List<MacCalendarSource> sources,
  required MacCalendarSource? source,
  required MacCalendarService service,
  WorkspaceCalendarEvent? event,
  ValueChanged<WorkspaceCalendarEvent>? onDraftChanged,
  Widget Function(ValueChanged<DateTimeRange>)? draftResizeHandles,
}) =>
    showGeneralDialog<DateTime>(
      context: context,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (context, _, __) => _EventEditor(
        anchor: anchor,
        dates: dates,
        sources: sources,
        source: source,
        service: service,
        event: event,
        onDraftChanged: onDraftChanged,
        draftResizeHandles: draftResizeHandles,
      ),
      transitionBuilder: (context, animation, _, child) => FadeTransition(opacity: animation, child: child),
    );

class _EditorPosition extends SingleChildLayoutDelegate {
  const _EditorPosition(this.anchor, this.direction);

  final Rect anchor;
  final ui.TextDirection direction;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: math.min(354, math.max(0, constraints.maxWidth - 24))).copyWith(maxHeight: math.max(0, constraints.maxHeight - 24));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 10.0;
    const inset = 12.0;
    final right = anchor.right + gap;
    final left = anchor.left - childSize.width - gap;
    final fitsRight = right + childSize.width <= size.width - inset;
    final fitsLeft = left >= inset;
    if (fitsRight || fitsLeft) {
      final useRight = fitsRight && (!fitsLeft || direction == ui.TextDirection.ltr);
      return Offset(useRight ? right : left, (anchor.top - gap).clamp(inset, math.max(inset, size.height - childSize.height - inset)));
    }
    final below = anchor.bottom + gap;
    final above = anchor.top - childSize.height - gap;
    final x = anchor.center.dx - childSize.width / 2;
    final y = below + childSize.height <= size.height - inset ? below : above;
    return Offset(x.clamp(inset, math.max(inset, size.width - childSize.width - inset)), y.clamp(inset, math.max(inset, size.height - childSize.height - inset)));
  }

  @override
  bool shouldRelayout(_EditorPosition oldDelegate) => oldDelegate.anchor != anchor || oldDelegate.direction != direction;
}

class _EventEditor extends StatefulWidget {
  const _EventEditor({
    required this.anchor,
    required this.dates,
    required this.sources,
    required this.source,
    required this.service,
    required this.event,
    required this.onDraftChanged,
    required this.draftResizeHandles,
  });

  final Rect anchor;
  final DateTimeRange dates;
  final List<MacCalendarSource> sources;
  final MacCalendarSource? source;
  final MacCalendarService service;
  final WorkspaceCalendarEvent? event;
  final ValueChanged<WorkspaceCalendarEvent>? onDraftChanged;
  final Widget Function(ValueChanged<DateTimeRange>)? draftResizeHandles;

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> {
  late final _title = TextEditingController(text: widget.event?.title);
  late final _location = TextEditingController(text: widget.event?.location);
  late final _notes = TextEditingController(text: widget.event?.notes);
  late final _url = TextEditingController(text: widget.event?.url);
  final _titleFocus = FocusNode();
  final _notesFocus = FocusNode();
  final _datesForm = GlobalKey<FormState>();
  late DateTime _start = widget.dates.start;
  late DateTime _end = widget.dates.end;
  late MacCalendarSource? _source = widget.source;
  late bool _allDay = widget.event?.isAllDay ?? false;
  late final _alertMinutes = [...widget.event?.alertMinutes ?? const <int>[]];
  late CalendarAvailability? _availability = widget.event?.availability;
  late bool _notesExpanded = _notes.text.isNotEmpty || _url.text.isNotEmpty;
  CalendarRepeat _repeat = CalendarRepeat.never;
  bool _datesExpanded = false;
  bool _busy = false;
  bool _manualDates = false;
  bool _composedDates = false;
  Future<void>? _pendingComposition;
  String? _composedTitle;
  String? _error;

  WorkspaceCalendarEvent? get _event => widget.event;
  bool get _readOnly => widget.source?.isWritable != true;
  bool get _recurring => _event?.isRecurring == true;
  bool get _canEdit => !_busy && !_readOnly;

  @override
  void initState() {
    super.initState();
    if (_event == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _titleFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    _url.dispose();
    _titleFocus.dispose();
    _notesFocus.dispose();
    super.dispose();
  }

  void _reportDraft() {
    if (!_end.isAfter(_start)) return;
    widget.onDraftChanged?.call(
      WorkspaceCalendarEvent(
        id: '',
        title: _resolvedTitle(_eventTitle),
        start: _start,
        end: _end,
        isAllDay: _allDay,
        color: _source?.color,
        location: _location.text.trim(),
      ),
    );
  }

  void _resizeDraft(DateTimeRange dates) {
    if (!_canEdit || _allDay || _event != null || _start == dates.start && _end == dates.end) return;
    final dateForm = _datesForm.currentState;
    final focusedForm = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<FormState>();
    if (dateForm != null && dateForm == focusedForm) _titleFocus.requestFocus();
    if (_composedTitle case final title?) _title.text = title;
    setState(() {
      _manualDates = true;
      _composedTitle = null;
      _start = dates.start;
      _end = dates.end;
      _error = null;
    });
    _reportDraft();
  }

  String get _eventTitle => _composedTitle ?? _title.text.trim();

  void _editTitle(String text) {
    if (_event == null && !_manualDates) _pendingComposition = _compose(text);
    _reportDraft();
  }

  Future<void> _compose(String text) async {
    final trimmed = text.trim();
    ({String title, DateTime start, Duration duration})? parsed;
    try {
      if (trimmed.isNotEmpty) parsed = await widget.service.parseEventText(trimmed);
    } on PlatformException {
      // Allow the user to keep editing the title if the system date detector fails.
    } on MissingPluginException {
      // The title still works on builds that were linked without the date detector.
    }
    if (!mounted || text != _title.text || _manualDates || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _composedTitle = parsed?.title;
      if (parsed != null) {
        _start = parsed.start;
        _end = _start.add(parsed.duration > Duration.zero ? parsed.duration : widget.dates.duration);
      } else if (_composedDates) {
        _start = widget.dates.start;
        _end = widget.dates.end;
      }
      _composedDates = parsed != null;
    });
    _reportDraft();
  }

  void _toggleAllDay(bool allDay) {
    setState(() {
      _error = null;
      _allDay = allDay;
      if (allDay) {
        final lastDay = _end.subtract(const Duration(milliseconds: 1));
        _start = DateUtils.dateOnly(_start);
        _end = calendarDayOffset(lastDay.isBefore(_start) ? _start : lastDay, 1);
      } else {
        final firstDay = _start;
        final lastDay = calendarDayOffset(_end, -1);
        _start = DateTime(firstDay.year, firstDay.month, firstDay.day, 12);
        _end = DateTime(lastDay.year, lastDay.month, lastDay.day, 13);
      }
    });
    _reportDraft();
  }

  DateTime _displayDate(bool start) => start ? _start : (_allDay ? calendarDayOffset(_end, -1) : _end);

  void _changeDate(bool start, DateTime date) {
    setState(() {
      _error = null;
      if (start) {
        if (_allDay) {
          final first = DateTime.utc(_start.year, _start.month, _start.day);
          final last = DateTime.utc(_end.year, _end.month, _end.day);
          _end = calendarDayOffset(date, math.max(1, last.difference(first).inDays));
        } else {
          final duration = _end.difference(_start);
          _end = date.add(duration > Duration.zero ? duration : const Duration(hours: 1));
        }
        _start = date;
      } else {
        _end = _allDay ? calendarDayOffset(date, 1) : date;
      }
    });
    _reportDraft();
  }

  Map<String, Object?> _changes(WorkspaceCalendarEvent? original) {
    final title = _eventTitle;
    final location = _location.text.trim();
    final notes = _notes.text.trim();
    final url = _url.text.trim();
    return {
      if (title != (original?.title.trim() ?? '')) 'title': _resolvedTitle(title),
      if (location != (original?.location.trim() ?? '')) 'location': location,
      if (notes != (original?.notes.trim() ?? '')) 'notes': notes,
      if (url != (original?.url.trim() ?? '')) 'url': url,
      if (_start != widget.dates.start || _end != widget.dates.end || _allDay != (original?.isAllDay ?? false)) ...{
        'start': _start.millisecondsSinceEpoch,
        'end': _end.millisecondsSinceEpoch,
        'allDay': _allDay,
      },
      if (_repeat != CalendarRepeat.never) 'repeat': _repeat.name,
      if (!listEquals(_alertMinutes, original?.alertMinutes ?? const [])) 'alerts': _alertMinutes,
      if (_availability != null && _availability != original?.availability) 'availability': _availability!.index,
    };
  }

  String _resolvedTitle(String title) => title.isEmpty ? LocaleKeys.workspaceCalendar_newEventTitle.tr() : title;

  Future<void> _commit({bool explicit = false}) async {
    if (_busy) return;
    await _pendingComposition;
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent != true) return;
    if (_datesForm.currentState?.validate() == false) return;
    final original = _event;
    final changes = _changes(original);
    final source = _source;
    final edited = changes.isNotEmpty || source?.id != widget.source?.id;
    if (_readOnly || source == null || !edited && (!explicit || original != null)) {
      Navigator.pop(context);
      return;
    }
    if (!_end.isAfter(_start)) {
      setState(() {
        _error = LocaleKeys.workspaceCalendar_invalidDates;
        _datesExpanded = true;
      });
      return;
    }
    if (changes['url'] case final String url when url.isNotEmpty) {
      if (Uri.tryParse(url)?.hasScheme != true) {
        setState(() {
          _error = LocaleKeys.workspaceCalendar_invalidUrl;
          _notesExpanded = true;
        });
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_recurring && !await _confirm(LocaleKeys.workspaceCalendar_editOccurrence, LocaleKeys.button_save, description: LocaleKeys.workspaceCalendar_editOccurrenceDescription)) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    try {
      if (original == null) {
        await widget.service.create(
          sourceId: source.id,
          title: _resolvedTitle(_eventTitle),
          dates: DateTimeRange(start: _start, end: _end),
          allDay: _allDay,
          location: _location.text.trim(),
          notes: _notes.text.trim(),
          url: _url.text.trim(),
          repeat: _repeat,
          alertMinutes: _alertMinutes,
          availability: _availability,
        );
      } else {
        await widget.service.update(original, source.id, changes);
      }
      if (mounted) Navigator.pop(context, _start);
    } on PlatformException {
      _showError(LocaleKeys.workspaceCalendar_saveFailed);
    }
  }

  Future<bool> _confirm(String title, String action, {String? description}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title.tr()),
          content: description == null ? null : Text(description.tr()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(LocaleKeys.button_cancel.tr())),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action.tr())),
          ],
        ),
      ) ?? false;

  Future<void> _delete() async {
    final event = _event!;
    setState(() => _busy = true);
    final confirmed = await _confirm(_recurring ? LocaleKeys.workspaceCalendar_deleteOccurrence : LocaleKeys.workspaceCalendar_deleteEvent, LocaleKeys.button_delete);
    if (!mounted) return;
    if (!confirmed) {
      setState(() => _busy = false);
      return;
    }
    try {
      await widget.service.delete(event);
      if (mounted) Navigator.pop(context, event.start);
    } on PlatformException {
      _showError(LocaleKeys.workspaceCalendar_deleteFailed);
    }
  }

  void _showError(String error) {
    if (!mounted) return;
    setState(() {
      _error = error;
      _busy = false;
    });
  }

  bool _validateDates() {
    if (_datesForm.currentState?.validate() == false) return false;
    if (_end.isAfter(_start)) return true;
    setState(() {
      _error = LocaleKeys.workspaceCalendar_invalidDates;
      _datesExpanded = true;
    });
    return false;
  }

  Future<void> _toggleDates() async {
    await _pendingComposition;
    if (!mounted || _busy) return;
    if (_datesExpanded && _canEdit && !_validateDates()) return;
    if (_composedTitle case final title?) _title.text = title;
    setState(() {
      _manualDates = true;
      _composedTitle = null;
      _datesExpanded = !_datesExpanded;
    });
  }

  void _toggleNotes() {
    setState(() => _notesExpanded = !_notesExpanded);
    if (_notesExpanded && _canEdit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _notesExpanded) _notesFocus.requestFocus();
      });
    }
  }

  Widget _dateRow(bool start) {
    final date = _displayDate(start);
    final locale = context.locale.toLanguageTag();
    final dateFormat = DateFormat.yMd(locale);
    final timeFormat = MediaQuery.alwaysUse24HourFormatOf(context) ? DateFormat.Hm(locale) : DateFormat.jm(locale);
    final label = (start ? LocaleKeys.workspaceCalendar_eventStart : LocaleKeys.workspaceCalendar_eventEnd).tr();
    DateTime? parseDate(String text) {
      final day = dateFormat.tryParseStrict(text.trim());
      if (day == null || day.year < math.min(date.year, 1900) || day.year > math.max(date.year, 2200)) return null;
      return DateTime(day.year, day.month, day.day, date.hour, date.minute);
    }

    DateTime? parseTime(String text) {
      final input = text.trim();
      final time = timeFormat.tryParseStrict(input) ?? DateFormat.Hm(locale).tryParseStrict(input) ?? timeFormat.tryParseStrict(input.toUpperCase());
      if (time == null) return null;
      return DateTime(date.year, date.month, date.day, time.hour, time.minute);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          Expanded(
            flex: 2,
            child: _InlineDateInput(
              key: ValueKey(('calendar-event-date', start, _allDay)),
              text: dateFormat.format(date),
              enabled: _canEdit,
              parse: parseDate,
              onChanged: (value) => _changeDate(start, value),
            ),
          ),
          if (!_allDay) ...[
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: _InlineDateInput(
                key: ValueKey(('calendar-event-time', start)),
                text: timeFormat.format(date),
                enabled: _canEdit,
                parse: parseTime,
                onChanged: (value) => _changeDate(start, value),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _dateSummary() {
    final date = DateFormat.yMMMd(context.locale.toLanguageTag());
    final end = _displayDate(false);
    final sameDay = DateUtils.isSameDay(_start, end);
    if (_allDay) {
      final days = sameDay ? date.format(_start) : '${date.format(_start)} – ${date.format(end)}';
      return '$days · ${LocaleKeys.workspaceCalendar_allDay.tr()}';
    }
    final startTime = calendarTime(context, _start);
    final endTime = calendarTime(context, end);
    return sameDay ? '${date.format(_start)} · $startTime – $endTime' : '${date.format(_start)} $startTime – ${date.format(end)} $endTime';
  }

  Widget _sectionButton(IconData icon, String label, bool expanded, VoidCallback onPressed) => TextButton(
        onPressed: _busy ? null : onPressed,
        child: Row(
          children: [
            Icon(icon, size: 17),
            const SizedBox(width: 8),
            Expanded(child: Text(label)),
            Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 17),
          ],
        ),
      );

  Widget _field(TextEditingController controller, String label, {int lines = 1, FocusNode? focusNode, ValueChanged<String>? onChanged}) =>
      TextField(
        enabled: !_busy,
        readOnly: _readOnly,
        controller: controller,
        focusNode: focusNode,
        maxLines: lines,
        onChanged: onChanged,
        decoration: InputDecoration(labelText: label, isDense: true),
      );

  String _repeatLabel(CalendarRepeat repeat) => switch (repeat) {
        CalendarRepeat.never => LocaleKeys.workspaceCalendar_repeatNever.tr(),
        CalendarRepeat.daily => LocaleKeys.workspaceCalendar_repeatDaily.tr(),
        CalendarRepeat.weekly => LocaleKeys.workspaceCalendar_repeatWeekly.tr(),
        CalendarRepeat.monthly => LocaleKeys.workspaceCalendar_repeatMonthly.tr(),
        CalendarRepeat.yearly => LocaleKeys.workspaceCalendar_repeatYearly.tr(),
      };

  String _alertLabel(int? minutes) => switch (minutes) {
        null => LocaleKeys.workspaceCalendar_alertNone.tr(),
        0 => LocaleKeys.workspaceCalendar_alertAtStart.tr(),
        60 => LocaleKeys.workspaceCalendar_alertHourBefore.tr(),
        1440 => LocaleKeys.workspaceCalendar_alertDayBefore.tr(),
        _ => LocaleKeys.workspaceCalendar_alertMinutesBefore.tr(args: ['$minutes']),
      };

  static const _alertOptions = [0, 5, 10, 15, 30, 60, 120, 1440, 2880];

  Widget _alertPicker() {
    final label = LocaleKeys.workspaceCalendar_alert.tr();
    if (_event?.hasCustomAlerts == true) {
      return ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(label), trailing: Text(LocaleKeys.workspaceCalendar_alertCustom.tr()));
    }
    final next = _alertOptions.where((option) => !_alertMinutes.contains(option)).firstOrNull;
    return Column(
      children: [
        if (_alertMinutes.isEmpty)
          Row(
            children: [
              Expanded(child: Text(label)),
              DropdownButton<int>(
                hint: Text(_alertLabel(null)),
                items: [for (final value in _alertOptions) DropdownMenuItem(value: value, child: Text(_alertLabel(value)))],
                onChanged: _canEdit ? (value) => setState(() => _alertMinutes.add(value!)) : null,
              ),
            ],
          ),
        for (final (index, selected) in _alertMinutes.indexed)
          Row(
            children: [
              Expanded(child: Text(index == 0 ? label : '', overflow: TextOverflow.ellipsis)),
              Flexible(
                flex: 2,
                child: DropdownButton<int>(
                  isExpanded: true,
                  value: selected,
                  items: [
                    for (final value in {..._alertOptions, selected})
                      if (value == selected || !_alertMinutes.contains(value))
                        DropdownMenuItem(value: value, child: Text(_alertLabel(value), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: _canEdit ? (value) => setState(() => _alertMinutes[index] = value!) : null,
                ),
              ),
              if (_canEdit)
                IconButton(
                  tooltip: LocaleKeys.workspaceCalendar_removeAlert.tr(),
                  onPressed: () => setState(() => _alertMinutes.removeAt(index)),
                  icon: const Icon(Icons.remove_circle_outline, size: 17),
                ),
            ],
          ),
        if (_canEdit && _alertMinutes.isNotEmpty && next != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () => setState(() => _alertMinutes.add(next)),
              icon: const Icon(Icons.add, size: 16),
              label: Text(LocaleKeys.workspaceCalendar_addAlert.tr()),
            ),
          ),
      ],
    );
  }

  String _availabilityLabel(CalendarAvailability availability) => switch (availability) {
        CalendarAvailability.busy => LocaleKeys.workspaceCalendar_availabilityBusy.tr(),
        CalendarAvailability.free => LocaleKeys.workspaceCalendar_availabilityFree.tr(),
        CalendarAvailability.tentative => LocaleKeys.workspaceCalendar_availabilityTentative.tr(),
        CalendarAvailability.unavailable => LocaleKeys.workspaceCalendar_availabilityUnavailable.tr(),
      };

  Widget _availabilityPicker(List<CalendarAvailability> options) => Row(
        children: [
          Expanded(child: Text(LocaleKeys.workspaceCalendar_availability.tr())),
          Flexible(
            flex: 2,
            child: DropdownButton<CalendarAvailability>(
              key: const ValueKey('calendar-event-availability'),
              isExpanded: true,
              value: options.contains(_availability) ? _availability : null,
              hint: Text(LocaleKeys.workspaceCalendar_availabilityDefault.tr()),
              items: [
                for (final value in options) DropdownMenuItem(value: value, child: Text(_availabilityLabel(value), overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _canEdit ? (value) => setState(() => _availability = value) : null,
            ),
          ),
        ],
      );

  Widget _sourcePicker(ColorScheme colors) {
    final source = _source;
    return PopupMenuButton<MacCalendarSource>(
      enabled: _canEdit && !_recurring,
      tooltip: LocaleKeys.workspaceCalendar_title.tr(),
      initialValue: source,
      onSelected: (value) {
        setState(() {
          _source = value;
          if (!value.availabilities.contains(_availability)) _availability = null;
        });
        _reportDraft();
      },
      itemBuilder: (context) => [
        for (final option in widget.sources)
          PopupMenuItem(
            value: option,
            child: Text('${option.name} · ${option.account}', overflow: TextOverflow.ellipsis),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        child: Row(
          children: [
            Icon(Icons.circle, size: 12, color: source?.color ?? colors.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(source?.name ?? LocaleKeys.workspaceCalendar_title.tr(), overflow: TextOverflow.ellipsis)),
            if (!_readOnly && !_recurring) const Icon(Icons.unfold_more, size: 16),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final attendees = _event?.attendees ?? const [];
    final availabilities = _source?.availabilities ?? const [];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_busy) Navigator.pop(context);
        },
      },
      child: FocusScope(
        autofocus: true,
        child: Stack(
          children: [
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _commit)),
            if (_canEdit && !_allDay && widget.draftResizeHandles != null)
              Positioned.fill(child: widget.draftResizeHandles!(_resizeDraft)),
            CustomSingleChildLayout(
              delegate: _EditorPosition(widget.anchor, Directionality.of(context)),
              child: Semantics(
                key: const ValueKey('calendar-event-editor'),
                scopesRoute: true,
                explicitChildNodes: true,
                namesRoute: true,
                label: LocaleKeys.workspaceCalendar_eventDetails.tr(),
                child: Material(
                  color: colors.surface,
                  elevation: 12,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: calendarRule(colors))),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(13, 9, 13, 9),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.event_outlined, size: 19, color: colors.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                key: const ValueKey('calendar-event-editor-title'),
                                focusNode: _titleFocus,
                                enabled: !_busy,
                                readOnly: _readOnly,
                                controller: _title,
                                style: Theme.of(context).textTheme.titleMedium,
                                decoration: InputDecoration(hintText: (_event == null ? LocaleKeys.workspaceCalendar_newEventTitle : LocaleKeys.workspaceCalendar_eventTitle).tr(), isDense: true, border: InputBorder.none),
                                onChanged: _editTitle,
                                onSubmitted: (_) => _commit(explicit: true),
                              ),
                            ),
                            IconButton(
                              tooltip: (_readOnly ? LocaleKeys.button_close : LocaleKeys.button_done).tr(),
                              onPressed: _busy ? null : () => _commit(explicit: true),
                              icon: Icon(_readOnly ? Icons.close_rounded : Icons.check_rounded, size: 19, color: colors.primary),
                            ),
                          ],
                        ),
                        if (!_readOnly || _location.text.isNotEmpty)
                          _field(_location, LocaleKeys.workspaceCalendar_eventLocation.tr(), onChanged: (_) => _reportDraft()),
                        const SizedBox(height: 4),
                        _sectionButton(Icons.schedule_outlined, _dateSummary(), _datesExpanded, _toggleDates),
                        if (_datesExpanded) ...[
                          CheckboxListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.only(left: 4),
                            title: Text(LocaleKeys.workspaceCalendar_allDay.tr()),
                            value: _allDay,
                            onChanged: _canEdit ? (value) => _toggleAllDay(value == true) : null,
                          ),
                          Form(
                            key: _datesForm,
                            child: Column(children: [_dateRow(true), _dateRow(false)]),
                          ),
                          if (_recurring)
                            ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(LocaleKeys.workspaceCalendar_recurringEvent.tr()))
                          else
                            Row(
                              children: [
                                Expanded(child: Text(LocaleKeys.workspaceCalendar_repeat.tr())),
                                DropdownButton<CalendarRepeat>(
                                  value: _repeat,
                                  items: [
                                    for (final repeat in CalendarRepeat.values) DropdownMenuItem(value: repeat, child: Text(_repeatLabel(repeat))),
                                  ],
                                  onChanged: _canEdit ? (value) => setState(() => _repeat = value!) : null,
                                ),
                              ],
                            ),
                          _alertPicker(),
                          if (availabilities.isNotEmpty) _availabilityPicker(availabilities),
                        ],
                        const Divider(height: 9),
                        _sourcePicker(colors),
                        if (attendees.isNotEmpty)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.people_outline, size: 18),
                            title: Text(LocaleKeys.workspaceCalendar_attendees.tr()),
                            subtitle: SelectableText(attendees.join(', ')),
                          ),
                        if (!_readOnly || _notesExpanded)
                          _sectionButton(Icons.notes_outlined, LocaleKeys.workspaceCalendar_notesAndUrl.tr(), _notesExpanded, _toggleNotes),
                        if (_notesExpanded) ...[
                          if (!_readOnly || _notes.text.isNotEmpty) _field(_notes, LocaleKeys.workspaceCalendar_notes.tr(), lines: 3, focusNode: _notesFocus),
                          if (!_readOnly || _url.text.isNotEmpty) _field(_url, LocaleKeys.workspaceCalendar_eventUrl.tr()),
                        ],
                        if (_error case final error?)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(error.tr(), style: TextStyle(color: colors.error)),
                          ),
                        if (_event != null && !_readOnly)
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              tooltip: LocaleKeys.button_delete.tr(),
                              onPressed: _busy ? null : _delete,
                              icon: Icon(Icons.delete_outline, size: 18, color: colors.error),
                            ),
                          ),
                        if (_busy) const LinearProgressIndicator(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineDateInput extends StatefulWidget {
  const _InlineDateInput({super.key, required this.text, required this.enabled, required this.parse, required this.onChanged});

  final String text;
  final bool enabled;
  final DateTime? Function(String) parse;
  final ValueChanged<DateTime> onChanged;

  @override
  State<_InlineDateInput> createState() => _InlineDateInputState();
}

class _InlineDateInputState extends State<_InlineDateInput> {
  late final _controller = TextEditingController(text: widget.text);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_normalize);
  }

  @override
  void didUpdateWidget(_InlineDateInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text && !_focus.hasFocus) _syncText();
  }

  void _normalize() {
    if (!_focus.hasFocus && widget.parse(_controller.text) != null) _syncText();
  }

  void _syncText() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus && _controller.text != widget.text) _controller.text = widget.text;
    });
  }

  @override
  void dispose() {
    _focus.removeListener(_normalize);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        textInputAction: TextInputAction.next,
        style: Theme.of(context).textTheme.bodySmall,
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(5)),
          errorMaxLines: 2,
        ),
        validator: (input) => widget.parse(input ?? '') == null ? LocaleKeys.workspaceCalendar_invalidDateOrTime.tr() : null,
        onChanged: (input) {
          if (widget.parse(input) case final value?) widget.onChanged(value);
        },
      );
}
