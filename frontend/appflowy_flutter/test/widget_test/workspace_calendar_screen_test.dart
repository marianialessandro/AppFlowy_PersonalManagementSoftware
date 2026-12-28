import 'dart:async';

import 'package:appflowy/plugins/workspace_calendar/calendar_dates.dart';
import 'package:appflowy/plugins/workspace_calendar/calendar_grids.dart';
import 'package:appflowy/plugins/workspace_calendar/calendar_sidebar.dart';
import 'package:appflowy/plugins/workspace_calendar/workspace_calendar_screen.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/workspace_mode_switcher.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_material_app.dart';

class _MockTabsBloc extends Mock implements TabsBloc {}

class _MockTabsState extends Mock implements TabsState {}

void main() {
  const methods = MethodChannel('appflowy/mac_calendar');
  const updates = MethodChannel('appflowy/mac_calendar/updates');

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
      'A tall week uses the full viewport and a short week still scrolls',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1120, 1150));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    messenger.setMockMethodCallHandler(
      methods,
      (_) async => {'access': 'ready', 'sources': [], 'events': []},
    );
    await tester.pumpWidget(
      const WidgetTestApp(child: WorkspaceCalendarScreen()),
    );
    await tester.pumpAndSettle();

    final viewport = find.byKey(const ValueKey('calendar-time-viewport'));
    final content = find.byKey(const ValueKey('calendar-time-content'));
    final initialHeight = tester.getSize(viewport).height;
    expect(tester.getSize(content).height, closeTo(initialHeight, 0.01));

    await tester.binding.setSurfaceSize(const Size(1120, 1750));
    await tester.pumpAndSettle();
    expect(tester.getSize(content).height, closeTo(initialHeight + 600, 0.01));
    expect(
      tester.getSize(content).height,
      closeTo(tester.getSize(viewport).height, 0.01),
    );
    final controller =
        tester.widget<SingleChildScrollView>(viewport).controller!;
    expect(controller.position.maxScrollExtent, 0);

    await tester.binding.setSurfaceSize(const Size(1120, 530));
    await tester.pumpAndSettle();
    expect(controller.position.maxScrollExtent, greaterThan(0));
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();

    await tester.binding.setSurfaceSize(const Size(1120, 1150));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(tester.getSize(content).height, closeTo(initialHeight, 0.01));
  });

  testWidgets('Account calendars scroll separately from the month picker',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1120, 670));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    messenger.setMockMethodCallHandler(
      methods,
      (_) async => {
        'access': 'ready',
        'sources': [
          for (int index = 0; index < 24; index++)
            {
              'id': 'personal-$index',
              'name': 'Personal $index',
              'account': 'iCloud',
            },
          {'id': 'work', 'name': 'Work Calendar', 'account': 'Work account'},
        ],
        'events': [],
      },
    );

    await tester.pumpWidget(
      const WidgetTestApp(child: WorkspaceCalendarScreen(sidebarWidth: 308)),
    );
    await tester.pumpAndSettle();
    final sidebar = find.byType(CalendarSidebar);
    final picker = find.descendant(
      of: sidebar,
      matching: find.byType(CalendarMiniMonth),
    );
    expect(tester.getSize(sidebar), const Size(308, 670));
    expect(find.text('iCloud'), findsOneWidget);
    final pickerBounds = tester.getRect(picker);
    final sources =
        find.descendant(of: sidebar, matching: find.byType(ListView));
    await tester.drag(sources, const Offset(0, -680));
    await tester.pumpAndSettle();
    expect(find.text('Work account'), findsOneWidget);
    expect(tester.getRect(picker), pickerBounds);

    final initial = tester.widget<CalendarMiniMonth>(picker).month;
    await tester.tap(find.byTooltip('Next Month'));
    await tester.pumpAndSettle();
    final next = DateTime(initial.year, initial.month + 1);
    expect(tester.widget<CalendarMiniMonth>(picker).month, next);
    expect(
      tester
          .widget<CalendarTimeline>(find.byType(CalendarTimeline))
          .selected
          .month,
      initial.month,
    );
  });

  testWidgets('The mode rail keeps the note and calendar selection open',
      (tester) async {
    final tabs = _MockTabsBloc();
    final changes = StreamController<TabsState>.broadcast();
    addTearDown(changes.close);
    when(() => tabs.state).thenReturn(_MockTabsState());
    when(() => tabs.stream).thenAnswer((_) => changes.stream);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    messenger.setMockMethodCallHandler(
      methods,
      (_) async => {'access': 'ready', 'sources': [], 'events': []},
    );

    await tester.pumpWidget(
      WidgetTestApp(
        child: BlocProvider<TabsBloc>.value(
          value: tabs,
          child: const WorkspaceModeSwitcher(notes: TextField()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Draft note');

    await tester.tap(find.byTooltip('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarMonthGrid), findsOneWidget);

    await tester.tap(find.byTooltip('Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Draft note'), findsOneWidget);

    await tester.tap(find.byTooltip('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarMonthGrid), findsOneWidget);

    changes.add(_MockTabsState());
    await tester.pumpAndSettle();
    expect(find.text('Draft note'), findsOneWidget);
  });

  testWidgets(
      'Opens Mac events in the weekly grid and navigates to day, month and year',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1050, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day, 9);
    final end = DateTime(today.year, today.month, today.day, 10, 30);
    messenger.setMockMethodCallHandler(methods, (call) async {
      final range = call.arguments as Map;
      final inRange = start.millisecondsSinceEpoch < (range['end'] as int) &&
          end.millisecondsSinceEpoch > (range['start'] as int);
      return {
        'access': 'ready',
        'firstWeekday': DateTime.monday,
        'sources': [
          {
            'id': 'work',
            'name': 'Work',
            'account': 'On My Mac',
            'color': 0xff1976d2,
          },
        ],
        'events': [
          if (inRange)
            {
              'id': 'planning',
              'title': 'Planning meeting',
              'source': 'work',
              'start': start.millisecondsSinceEpoch,
              'end': end.millisecondsSinceEpoch,
              'allDay': false,
              'notes': '',
              'location': 'Conference room',
            },
        ],
      };
    });

    await tester
        .pumpWidget(const WidgetTestApp(child: WorkspaceCalendarScreen()));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CalendarTimeline>(find.byType(CalendarTimeline)).days,
      hasLength(7),
    );
    expect(
      tester
          .widget<CalendarTimeline>(find.byType(CalendarTimeline))
          .days
          .first
          .weekday,
      DateTime.monday,
    );
    final planning = find.byWidgetPredicate((widget) => widget is CalendarEventTile && widget.event.title == 'Planning meeting');
    expect(planning, findsOneWidget);
    await tester.tap(find.text('Planning meeting'), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('Planning meeting'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    final location = find.widgetWithText(TextField, 'Conference room');
    expect(tester.widget<TextField>(location).readOnly, isTrue);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(planning, findsNothing);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(planning, findsOneWidget);

    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CalendarTimeline>(find.byType(CalendarTimeline)).days,
      hasLength(1),
    );

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarMonthGrid), findsOneWidget);

    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    final month = DateFormat.MMMM('en-US').format(DateTime(today.year));
    expect(find.text(month), findsWidgets);
    await tester.tap(find.text(month).last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarMonthGrid), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(510, 420));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Dragging creates, moves and resizes timed events',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1120, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    final day = DateUtils.dateOnly(DateTime.now());
    final tomorrow = calendarDayOffset(day, 1);
    DateTime at(DateTime day, int hour, [int minute = 0]) =>
        DateTime(day.year, day.month, day.day, hour, minute);
    final calls = <MethodCall>[];
    Map<String, Object> event({
      required String id,
      required String title,
      required DateTime start,
      required DateTime end,
    }) =>
        {
          'id': id,
          'title': title,
          'source': 'work',
          'start': start.millisecondsSinceEpoch,
          'end': end.millisecondsSinceEpoch,
          'allDay': false,
          'notes': '',
          'location': '',
        };
    final events = [
      event(
        id: 'existing',
        title: 'Existing meeting',
        start: at(day, 9),
        end: at(day, 10),
      ),
    ];
    messenger.setMockMethodCallHandler(methods, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'parseEventText') {
        if (args['text'] != 'New appointment at 10:45') return null;
        return {
          'title': 'New appointment',
          'start': at(day, 10, 45).millisecondsSinceEpoch,
          'duration': const Duration(hours: 1).inMilliseconds,
        };
      }
      final move = call.method == 'reschedule';
      if (call.method == 'update') {
        calls.add(call);
        final index = events.indexWhere((event) => event['id'] == args['id']);
        events[index] = {...events[index], ...args.cast<String, Object>()};
        return null;
      }
      if (call.method == 'create' || move) {
        calls.add(call);
        final write = event(
          id: move ? args['id'] as String : 'created',
          title: move ? 'Existing meeting' : args['title'] as String,
          start: DateTime.fromMillisecondsSinceEpoch(args['start'] as int),
          end: DateTime.fromMillisecondsSinceEpoch(args['end'] as int),
        );
        events.removeWhere((old) => old['id'] == write['id']);
        events.add(write);
        return null;
      }
      return {
        'access': 'ready',
        'firstWeekday': DateTime.monday,
        'defaultSource': 'work',
        'sources': [
          {
            'id': 'work',
            'name': 'Work',
            'account': 'On My Mac',
            'writable': true,
            'availabilityMask': 3,
          },
        ],
        'events': events,
      };
    });

    await tester
        .pumpWidget(const WidgetTestApp(child: WorkspaceCalendarScreen()));
    await tester.pumpAndSettle();
    final mode =
        tester.getCenter(find.byKey(const ValueKey('calendar-period-picker')));
    final add = tester.getCenter(find.byTooltip('Add a new event'));
    final todayControl = tester.getCenter(find.text('Today'));
    final sidebarRight = tester.getRect(find.byType(CalendarSidebar)).right;
    expect(mode.dx, closeTo((1120 + sidebarRight) / 2, 1));
    expect(add.dx, lessThan(mode.dx));
    expect(todayControl.dx, greaterThan(mode.dx));
    expect(todayControl.dy, greaterThan(mode.dy));
    final grid = find.byKey(ValueKey(('calendar-time-grid', day)));
    final gridTop = tester.getTopLeft(grid);
    final hourHeight = tester.getSize(grid).height / 24;
    final slot = gridTop + Offset(24, 10.5 * hourHeight);
    final editor = find.byKey(const ValueKey('calendar-event-editor'));
    final title = find.byKey(const ValueKey('calendar-event-editor-title'));
    Future<void> startDraft() async {
      await tester.dragFrom(slot, Offset(0, hourHeight), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    await startDraft();
    expect(editor, findsOneWidget);
    expect(tester.getRect(editor).contains(slot), isFalse);
    expect(tester.widget<TextField>(title).focusNode?.hasFocus, isTrue);
    final allDay = find.descendant(of: editor, matching: find.byType(CheckboxListTile));
    expect(allDay, findsNothing);
    await tester.tap(find.descendant(of: editor, matching: find.byIcon(Icons.schedule_outlined)));
    await tester.pumpAndSettle();
    expect(allDay, findsOneWidget);
    await tester.enterText(title, 'Discard this draft');
    await tester.pumpAndSettle();
    final timedDraft = find.byKey(const ValueKey('calendar-timed-draft'));
    final allDayDraft = find.byKey(const ValueKey('calendar-all-day-draft'));
    expect(find.descendant(of: timedDraft, matching: find.text('Discard this draft')), findsOneWidget);
    final startTime = find.descendant(
      of: find.byKey(const ValueKey(('calendar-event-time', true))),
      matching: find.byType(TextField),
    );
    final endTime = find.descendant(
      of: find.byKey(const ValueKey(('calendar-event-time', false))),
      matching: find.byType(TextField),
    );
    final initialTop = tester.getTopLeft(timedDraft).dy;
    await tester.enterText(startTime, '11:15');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(timedDraft).dy, closeTo(initialTop + 0.75 * hourHeight, 1));
    final timeFormat = DateFormat.jm(tester.element(editor).locale.toLanguageTag());
    expect(tester.widget<TextField>(endTime).controller?.text, timeFormat.format(at(day, 12, 15)));
    final draftEnd = find.byKey(const ValueKey(('calendar-resize-draft', 'end')));
    final draftStart = find.byKey(const ValueKey(('calendar-resize-draft', 'start')));
    final initialHeight = tester.getSize(timedDraft).height;
    final resizeDraft = await tester.startGesture(tester.getCenter(draftEnd), kind: PointerDeviceKind.mouse);
    await resizeDraft.moveBy(Offset(0, hourHeight / 2));
    await tester.pump();
    expect(tester.getSize(timedDraft).height, closeTo(initialHeight + hourHeight / 2, 1));
    expect(calls, isEmpty);
    await resizeDraft.up();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(endTime).controller?.text, timeFormat.format(at(day, 12, 45)));
    await tester.drag(draftStart, Offset(0, hourHeight / 2), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(startTime).controller?.text, timeFormat.format(at(day, 11, 45)));
    expect(tester.widget<TextField>(endTime).controller?.text, timeFormat.format(at(day, 12, 45)));
    expect(calls, isEmpty);
    await tester.enterText(endTime, '99:00');
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid date or time.'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(allDay);
    await tester.pumpAndSettle();
    expect(timedDraft, findsNothing);
    expect(find.descendant(of: allDayDraft, matching: find.text('Discard this draft')), findsOneWidget);
    expect(startTime, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(allDayDraft, findsNothing);
    expect(calls, isEmpty);
    await startDraft();
    await tester.enterText(title, 'New appointment at 10:45');
    await tester.pumpAndSettle();
    expect(find.descendant(of: timedDraft, matching: find.text('New appointment')), findsOneWidget);
    await tester.drag(draftEnd, Offset(0, hourHeight / 2), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(editor, findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.descendant(of: editor, matching: find.byIcon(Icons.schedule_outlined)));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(title).controller?.text, 'New appointment');

    await tester.tap(find.byKey(const ValueKey('calendar-event-availability')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Free').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DropdownButton<int>, 'None'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 min before').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add alert'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'create');
    expect(calls.single.arguments['alerts'], [10, 0]);
    expect(calls.single.arguments['availability'], CalendarAvailability.free.index);
    expect(
      calls.single.arguments['start'],
      at(day, 10, 45).millisecondsSinceEpoch,
    );
    expect(
      calls.single.arguments['end'],
      at(day, 12, 15).millisecondsSinceEpoch,
    );
    expect(find.text('New appointment'), findsOneWidget);

    final meeting =
        find.byKey(ValueKey(('calendar-move-event', 'existing', day)));
    if (day.weekday != DateTime.sunday) {
      final columnWidth = tester.getSize(grid).width;
      await tester.drag(
        meeting,
        Offset(columnWidth, hourHeight),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(calls.last.method, 'reschedule');
      expect(
        calls.last.arguments['start'],
        at(tomorrow, 10).millisecondsSinceEpoch,
      );
      expect(
        calls.last.arguments['end'],
        at(tomorrow, 11).millisecondsSinceEpoch,
      );
    } else {
      await tester.drag(
        meeting,
        Offset(0, hourHeight),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(calls.last.method, 'reschedule');
      expect(calls.last.arguments['start'], at(day, 10).millisecondsSinceEpoch);
      expect(calls.last.arguments['end'], at(day, 11).millisecondsSinceEpoch);
    }

    final currentDay = day.weekday == DateTime.sunday ? day : tomorrow;
    final resize = find
        .byKey(const ValueKey(('calendar-resize-event', 'existing', 'end')));
    await tester.drag(
      resize,
      Offset(0, hourHeight / 2),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(calls, hasLength(3));
    expect(
      calls.last.arguments['start'],
      at(currentDay, 10).millisecondsSinceEpoch,
    );
    expect(
      calls.last.arguments['end'],
      at(currentDay, 11, 30).millisecondsSinceEpoch,
    );

    final movedMeeting = find.byKey(ValueKey(('calendar-move-event', 'existing', currentDay)));
    await tester.tap(movedMeeting, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle(const Duration(milliseconds: 350));
    expect(editor, findsNothing);
    await tester.tap(movedMeeting, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(movedMeeting, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(title).controller?.text, 'Existing meeting');
    await tester.enterText(title, 'Updated meeting');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(calls.last.method, 'update');
    expect(calls.last.arguments['originalSource'], 'work');
    expect(calls.last.arguments['title'], 'Updated meeting');
    expect(calls.last.arguments.containsKey('start'), isFalse);
    final updated = find.byWidgetPredicate((widget) => widget is CalendarEventTile && widget.event.title == 'Updated meeting');
    expect(updated, findsOneWidget);
  });

  testWidgets('Requests Calendar access only in response to the user',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(updates, (_) async => null);
    final calls = <String>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      if (call.method == 'requestAccess') return null;
      return {
        'access':
            calls.contains('requestAccess') ? 'denied' : 'needsPermission',
      };
    });
    await tester
        .pumpWidget(const WidgetTestApp(child: WorkspaceCalendarScreen()));
    await tester.pumpAndSettle();
    expect(calls, ['load']);
    await tester.tap(find.text('Allow Calendar access'));
    await tester.pumpAndSettle();
    expect(calls, ['load', 'requestAccess', 'load']);
    expect(find.text('Open System Settings'), findsOneWidget);
  });

  test(
      'Keeps overlapping events in separate lanes and excludes an all-day event’s end date',
      () {
    final friday = DateTime(2026, 12, 18);
    const title = 'Event';
    final events = [
      WorkspaceCalendarEvent(
        id: 'morning',
        title: title,
        start: DateTime(2026, 12, 18, 9),
        end: DateTime(2026, 12, 18, 10),
        isAllDay: false,
      ),
      WorkspaceCalendarEvent(
        id: 'overlap',
        title: title,
        start: DateTime(2026, 12, 18, 9, 30),
        end: DateTime(2026, 12, 18, 10, 30),
        isAllDay: false,
      ),
      WorkspaceCalendarEvent(
        id: 'weekend',
        title: title,
        start: friday,
        end: DateTime(2026, 12, 20),
        isAllDay: true,
      ),
    ];
    final byDay = calendarEventsByDay(events, friday, DateTime(2026, 12, 21));
    expect(byDay.keys, unorderedEquals([friday, DateTime(2026, 12, 19)]));
    final lanes = calendarTimelineEvents(byDay[friday]!, friday, 15);
    expect(lanes.map((item) => item.column), [0, 1]);
    expect(lanes.map((item) => item.columns), [2, 2]);
    expect(lanes.map((item) => item.start), [540, 570]);
  });
}
