import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_bloc.dart';
import 'package:appflowy/plugins/database/calendar/presentation/desktop_calendar.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/calendar_entities.pb.dart';
import 'package:calendar_view/calendar_view.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_material_app.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
      'Switches calendar views and opens an event outside the current month from search',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1120, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final eventDate = DateTime(now.year, now.month + 2, 14, 11);
    final event = CalendarDayEvent(
      event: CalendarEventPB(title: 'Project review'),
      dateFieldId: 'date',
      eventId: 'review',
      date: eventDate,
    );
    CalendarDayEvent? opened;
    DateTime? created;
    await tester.pumpWidget(
      WidgetTestApp(
        child: DesktopCalendar(
          events: [
            CalendarEventData(title: 'Project review', date: eventDate, event: event),
          ],
          firstDayOfWeek: DateTime.monday,
          onOpen: (event) => opened = event,
          onCreate: (day) => created = day,
          onClose: () {},
          unscheduledEvents: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final period in [
      LocaleKeys.calendar_navigation_views_day,
      LocaleKeys.calendar_navigation_views_week,
      LocaleKeys.calendar_navigation_views_year,
      LocaleKeys.calendar_navigation_views_month,
    ]) {
      final chip = find.byKey(ValueKey(period));
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      expect(tester.takeException(), isNull);
    }

    expect(find.text('Project review'), findsNothing);
    await tester.enterText(find.byType(TextField), 'REVIEW');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Project review'));
    await tester.pumpAndSettle();
    expect(opened, event);

    await tester
        .tap(find.byTooltip(LocaleKeys.calendar_newEventButtonTooltip.tr()));
    await tester.pumpAndSettle();
    expect(created, DateUtils.dateOnly(eventDate));

    await tester.binding.setSurfaceSize(const Size(680, 620));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
