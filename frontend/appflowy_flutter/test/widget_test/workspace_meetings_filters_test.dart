import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/plugins/database/widgets/row/accessory/cell_accessory.dart';
import 'package:appflowy/plugins/document/application/document_appearance_cubit.dart';
import 'package:appflowy/plugins/document/presentation/editor_page.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/actions/block_action_add_button.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/actions/block_action_option_button.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/desktop_toolbar/desktop_floating_toolbar.dart';
import 'package:appflowy/plugins/workspace_meetings/meetings_repository.dart';
import 'package:appflowy/plugins/workspace_meetings/workspace_meetings_screen.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/appearance/appearance_cubit.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy/workspace/presentation/settings/pages/settings_meetings_view.dart';
import 'package:appflowy/workspace/presentation/widgets/date_picker/widgets/date_picker.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_setting.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_material_app.dart';

class _MeetingsFixture extends MeetingsRepository {
  Map<String, Object>? savedNotes;
  Meeting? savedMeeting;
  final _people = [
    const MeetingParticipant(id: 1, name: 'Taylor Quinn'),
    const MeetingParticipant(id: 2, name: 'Jordan Lee'),
  ];
  final _contextPeople = <int, List<MeetingParticipant>>{};
  final _contextTemplates = <int, MeetingTemplate>{};

  final _views = [const MeetingView(id: 1, name: 'Panoramica')];
  final _contexts = [
    const MeetingContext(id: 1, parentId: null, name: 'JEVIS'),
    const MeetingContext(id: 2, parentId: 1, name: 'Projects'),
    const MeetingContext(id: 3, parentId: 2, name: 'Delivery'),
    const MeetingContext(id: 4, parentId: 1, name: 'Allineamenti'),
  ];

  @override
  Future<List<Meeting>> list() async {
    final today = DateTime.now();
    final date = DateTime(today.year, today.month, 20);
    final earlier = DateTime(today.year, today.month, 14);
    return [
      savedMeeting ?? Meeting(id: 1, contextId: 3, date: date, title: 'Release planning', project: 'Platform', area: 'IT / Trasversale', status: 'Scheduled', people: [_people.first]),
      Meeting(contextId: 3, date: date, title: 'Release alpha', project: 'Platform', area: 'IT', status: 'Scheduled'),
      Meeting(contextId: 2, date: earlier, title: 'Release review', project: 'Platform', area: 'HR', status: 'Held'),
      Meeting(contextId: 2, date: date, title: 'Design desk', project: 'Design', area: 'SMM', status: 'Held'),
      Meeting(contextId: 4, date: date, title: 'Weekly sync', project: 'Operations', status: 'Scheduled'),
    ];
  }

  @override
  Future<MeetingContextTree> contexts() async => MeetingContextTree(_contexts);

  @override
  Future<MeetingTemplate> contextTemplate(int contextId) async => _contextTemplates[contextId] ?? const MeetingTemplate();

  @override
  Future<void> saveContextTemplate(int contextId, MeetingTemplate template) async {
    _contextTemplates[contextId] = template;
  }

  @override
  Future<List<MeetingParticipant>> participants() async => List.of(_people);

  @override
  Future<List<MeetingParticipant>> contextParticipants(int contextId) async => List.of(_contextPeople[contextId] ?? const []);

  @override
  Future<void> saveContextParticipants(int contextId, List<MeetingParticipant> selected) async {
    _contextPeople[contextId] = List.of(selected);
  }

  @override
  Future<MeetingParticipant> createParticipant(String name) async {
    final person = MeetingParticipant(id: _people.length + 1, name: name);
    _people.add(person);
    return person;
  }

  @override
  Future<MeetingContext> createContext(String name, {int? parentId}) async {
    final context = MeetingContext(id: _contexts.length + 1, parentId: parentId, name: name);
    _contexts.add(context);
    return context;
  }

  @override
  Future<Map<String, dynamic>> dashboard() async => {'activeQuestions': 21, 'held': 4, 'pendingDecisions': 17, 'pendingFollowUp': 3, 'scheduled': 0};

  @override
  Future<Map<String, dynamic>> details(int id) async => {
    'notes': savedNotes,
    'decisions': [],
    'questions': [],
    'documents': [{'kind': 'minutes', 'title': 'Imported meeting minutes', 'body': 'Imported agenda\nOriginal decision'}],
  };

  @override
  Future<void> save(Meeting meeting, {Map<String, Object>? notes}) async {
    savedMeeting = meeting;
    savedNotes = notes ?? savedNotes;
  }

  @override
  Future<List<MeetingView>> views() async => List.of(_views);

  @override
  Future<MeetingView> saveView(MeetingView view) async {
    final id = view.id ?? _views.length + 1;
    final saved = MeetingView(id: id, name: view.name, filters: view.filters, orders: view.orders, groupByStatus: view.groupByStatus);
    final index = _views.indexWhere((candidate) => candidate.id == id);
    if (index == -1) {
      _views.add(saved);
    } else {
      _views[index] = saved;
    }
    return saved;
  }

  @override
  Future<void> deleteView(int id) async {
    _views.removeWhere((view) => view.id == id);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  Future<void> tapMenuItem(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(MenuItemButton, label).hitTestable().last);
    await tester.pumpAndSettle();
  }

  Future<void> addFilter(WidgetTester tester, String label) async {
    await tester.tap(find.byKey(const ValueKey('meetings-add-filter')));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, label);
  }

  testWidgets('A meeting opens like a database row and expands without losing edits', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final directory = Directory.systemTemp.createTempSync('appflowy-meeting-editor-test');
    final storage = ApplicationDataStorage();
    getIt.registerSingleton<KeyValueStorage>(DartKeyValue());
    getIt.registerSingleton<ApplicationDataStorage>(storage);
    getIt.registerSingleton(FloatingToolbarController());
    addTearDown(() async {
      await getIt.unregister<FloatingToolbarController>();
      await getIt.unregister<ApplicationDataStorage>();
      await getIt.unregister<KeyValueStorage>();
      directory.deleteSync(recursive: true);
    });
    await storage.setPath(directory.path);
    final repository = _MeetingsFixture();
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => AppearanceSettingsCubit(AppearanceSettingsPB(locale: LocaleSettingsPB(languageCode: 'en', countryCode: 'US')), DateTimeSettingsPB(), AppTheme.fallback)),
        BlocProvider(create: (_) => DocumentAppearanceCubit()),
      ],
      child: AppFlowyTheme(data: AppFlowyDefaultTheme().light(), child: WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository))),
    ),);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Release planning')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PrimaryCellAccessory).hitTestable());
    await tester.pumpAndSettle();
    await mouse.removePointer();

    final editorPage = find.byKey(const ValueKey('meeting-notes-editor'));
    expect(tester.widget<AppFlowyEditorPage>(editorPage), isA<AppFlowyEditorPage>());
    final dialog = find.byType(FlowyDialog);
    expect(dialog, findsOneWidget);
    final dialogSize = tester.getSize(dialog);
    expect(dialogSize.width, greaterThan(dialogSize.height));
    final metadata = find.byKey(const ValueKey('meeting-page-metadata'));
    expect(metadata, findsOneWidget);
    final titleField = find.widgetWithText(TextFormField, 'Title');
    final projectField = find.widgetWithText(TextFormField, 'Project');
    final editMetadata = find.widgetWithText(TextButton, 'Edit metadata');
    expect(titleField.hitTestable(), findsNothing);
    expect(find.byKey(const ValueKey('meetings-search')).hitTestable(), findsNothing);
    expect(tester.getSize(editorPage).width, closeTo(1280 * .7, 1));
    final editor = find.descendant(of: editorPage, matching: find.byType(AppFlowyEditor));
    expect(editor.hitTestable(), findsOneWidget);
    final state = tester.widget<AppFlowyEditor>(editor).editorState;
    expect(state.document.nodeAtPath([0])?.delta?.toPlainText(), 'Imported agenda');
    expect(state.document.nodeAtPath([1])?.delta?.toPlainText(), 'Original decision');

    final notesButton = find.widgetWithText(TextButton, 'Notes');
    final resourcesButton = find.widgetWithText(TextButton, 'Resources');
    await tester.tap(resourcesButton);
    await tester.pumpAndSettle();
    expect(find.text('Imported meeting minutes').hitTestable(), findsOneWidget);
    expect(find.text('Decisions').hitTestable(), findsOneWidget);
    expect(find.text('Open questions').hitTestable(), findsOneWidget);
    expect(titleField.hitTestable(), findsNothing);
    await tester.tap(notesButton);
    await tester.pumpAndSettle();

    final blankLines = List.generate(3, (_) => paragraphNode());
    await state.apply(state.transaction..insertNodes([2], blankLines));
    final placeholder = find.text('Enter a / to insert a block, or start typing', findRichText: true);
    final paragraphWithPlaceholder = find.ancestor(of: placeholder, matching: find.byType(AppFlowyRichText));
    state.selection = Selection.collapsed(Position(path: [4]));
    await tester.pumpAndSettle();
    expect(placeholder, findsOneWidget);
    expect(tester.widget<AppFlowyRichText>(paragraphWithPlaceholder).node.path, [4]);
    state.selection = Selection.collapsed(Position(path: [2]));
    await tester.pumpAndSettle();
    expect(placeholder, findsOneWidget);
    expect(tester.widget<AppFlowyRichText>(paragraphWithPlaceholder).node.path, [2]);
    state.selection = null;
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    await state.apply(state.transaction..deleteNodes(state.document.root.children.skip(2).toList()));

    state.selection = Selection.collapsed(Position(path: [1], offset: 'Original decision'.length));
    final slash = tester.widget<AppFlowyEditor>(editor).characterShortcutEvents.firstWhere((event) => event.key == slashCommand.key);
    unawaited(slash.handler(state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Heading 1').hitTestable());
    await tester.pumpAndSettle();
    await state.insertTextAtPosition('Follow-up decisions', position: state.selection!.start);
    await tester.pumpAndSettle();
    expect(find.byType(BlockAddButton), findsWidgets);
    expect(find.byType(BlockOptionButton), findsWidgets);
    state.selection = Selection(start: Position(path: [2]), end: Position(path: [2], offset: 'Follow-up'.length));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopFloatingToolbar), findsOneWidget);
    await tester.tap(editMetadata);
    await tester.pumpAndSettle();
    expect(titleField.hitTestable(), findsOneWidget);
    expect(resourcesButton, findsNothing);
    final metadataForm = find.ancestor(of: titleField, matching: find.byType(Form));
    for (final section in ['Documents', 'Decisions', 'Open questions']) {
      expect(find.descendant(of: metadataForm, matching: find.text(section)), findsNothing);
    }
    expect(tester.getSize(dialog), dialogSize);
    await tester.enterText(titleField, 'Updated release planning');
    await tester.enterText(projectField, 'Updated project');
    final choosePeople = find.text('Choose participants').last;
    await tester.ensureVisible(choosePeople);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Taylor Quinn'), findsOneWidget);
    await tester.tap(choosePeople);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Jordan Lee'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Taylor Quinn'));
    await tester.enterText(find.widgetWithText(TextField, 'Search or enter a name'), 'Morgan Reid');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply selection'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Jordan Lee'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Morgan Reid'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Taylor Quinn'), findsNothing);
    await tester.tap(notesButton);
    await tester.pumpAndSettle();
    expect(tester.widget<AppFlowyEditor>(editor).editorState.document.last?.type, HeadingBlockKeys.type);

    final expand = find.byKey(const ValueKey('meeting-open-full-page'));
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.byType(FlowyDialog), findsNothing);
    expect(tester.getSize(editorPage).width, 1280);
    expect(tester.getSize(editorPage).height, greaterThan(760));
    expect(tester.widget<AppFlowyEditor>(editor).editorState.document.last?.delta?.toPlainText(), 'Follow-up decisions');
    expect(find.descendant(of: metadata, matching: find.text('Updated project')), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(repository.savedMeeting?.id, 1);
    expect(repository.savedMeeting?.title, 'Updated release planning');
    expect(repository.savedMeeting?.project, 'Updated project');
    expect(repository.savedMeeting?.people?.map((person) => person.id), [2, 3]);
    expect(repository.savedNotes, isNotNull);

    await tester.tap(find.text('Updated release planning'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: metadata, matching: find.text('Updated project')), findsOneWidget);
    final reopened = tester.widget<AppFlowyEditor>(editor).editorState.document;
    expect(reopened.last?.type, HeadingBlockKeys.type);
    expect(reopened.last?.delta?.toPlainText(), 'Follow-up decisions');
    expect(reopened.nodeAtPath([0])?.delta?.toPlainText(), 'Imported agenda');
    await tester.tap(expand);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meeting-back-to-registry')));
    await tester.pumpAndSettle();
    expect(editorPage, findsNothing);
    expect(find.byKey(const ValueKey('meetings-search')).hitTestable(), findsOneWidget);

    await repository.saveContextTemplate(1, const MeetingTemplate(project: 'Recurring project', notes: 'Agenda\nDecisions'));
    await repository.saveContextTemplate(2, const MeetingTemplate(project: 'Subcontext project', area: 'Technical', notes: 'Subcontext agenda'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'JEVIS'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meetings-new-entry')));
    await tester.pumpAndSettle();
    final modal = find.byType(FlowyDialog);
    final contextButton = find.descendant(of: modal, matching: find.text('JEVIS')).hitTestable();
    expect(contextButton, findsOneWidget);
    expect(find.text('Recurring project').hitTestable(), findsOneWidget);
    await tester.tap(notesButton);
    await tester.pumpAndSettle();
    final newNotes = tester.widget<AppFlowyEditor>(editor).editorState;
    expect(newNotes.document.nodeAtPath([0])?.delta?.toPlainText(), 'Agenda');
    expect(newNotes.document.nodeAtPath([1])?.delta?.toPlainText(), 'Decisions');
    await newNotes.apply(newNotes.transaction..insertNode([2], paragraphNode(text: 'Meeting notes')));
    await tester.tap(editMetadata);
    await tester.pumpAndSettle();
    await tester.enterText(titleField, 'Recurring meeting');
    await tester.enterText(projectField, 'Specific project');
    await tester.tap(contextButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this context'));
    await tester.pumpAndSettle();
    expect(find.text('Technical').hitTestable(), findsOneWidget);
    expect(find.text('Specific project').hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(modal, findsNothing);
    expect(repository.savedMeeting?.contextId, 2);
    expect(repository.savedMeeting?.project, 'Specific project');
    expect(Document.fromJson(repository.savedNotes!).last?.delta?.toPlainText(), 'Meeting notes');
    expect((await repository.contextTemplate(1)).notes, 'Agenda\nDecisions');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Filter bar supports a context branch and multiple enum options', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: _MeetingsFixture())));
    await tester.pumpAndSettle();
    expect(find.byType(Chip), findsNothing);
    expect(find.text('Documents'), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.text('Contexts'), findsNothing);
    expect(find.text('Add filter'), findsNothing);
    final search = find.byKey(const ValueKey('meetings-search'));
    final sort = find.byKey(const ValueKey('meetings-view-sort'));
    expect(tester.getTopLeft(search).dx, greaterThan(tester.getTopRight(sort).dx));

    await tester.tap(find.byKey(const ValueKey('meetings-view-filters')));
    await tester.pumpAndSettle();
    await addFilter(tester, 'Status');
    await tester.tap(find.byKey(const ValueKey('meetings-option-Scheduled')));
    await tester.pumpAndSettle();
    expect(find.text('Release review'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('meetings-option-Held')));
    await tester.pumpAndSettle();
    expect(find.text('Release review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meetings-status-filter')));
    await tester.pumpAndSettle();

    await addFilter(tester, 'Context');
    await tester.tap(find.text('Choose context'));
    await tester.pumpAndSettle();
    expect(find.text('New context'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'JEVIS'));
    await tester.pumpAndSettle();
    expect(find.text('New subcontext'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show this branch'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Weekly sync'), findsNothing);

    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly sync'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Meetings generates tabs only for root contexts', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    await repository.createContext('Empty context');
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository)));
    await tester.pumpAndSettle();

    Finder tab(String name) => find.widgetWithText(ChoiceChip, name);
    expect(tab('Projects'), findsNothing);
    expect(tab('Delivery'), findsNothing);
    expect(tab('Allineamenti'), findsNothing);
    await tester.tap(tab('JEVIS'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Weekly sync'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('meetings-view-settings'))).onPressed, isNull);

    await tester.ensureVisible(tab('Empty context'));
    await tester.pumpAndSettle();
    await tester.tap(tab('Empty context'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly sync'), findsNothing);
    expect(find.text('Release planning'), findsNothing);
    expect(tester.widget<ChoiceChip>(tab('Empty context')).selected, isTrue);

    await tester.ensureVisible(tab('Overview'));
    await tester.pumpAndSettle();
    await tester.tap(tab('Overview'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Weekly sync'), findsOneWidget);
    expect((await repository.views()).single.id, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A manual view can be deleted after confirmation', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    await repository.saveView(const MeetingView(name: 'Manual view'));
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository)));
    await tester.pumpAndSettle();

    final settings = find.byKey(const ValueKey('meetings-view-settings'));
    final delete = find.text('Delete view');
    final manualTab = find.widgetWithText(ChoiceChip, 'Manual view');
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(delete, findsNothing);
    final cancel = find.widgetWithText(TextButton, 'Cancel');
    await tester.tap(cancel);
    await tester.pumpAndSettle();

    await tester.tap(manualTab);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(manualTab, findsOneWidget);

    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete view'));
    await tester.pumpAndSettle();
    expect(manualTab, findsNothing);
    expect((await repository.views()).single.id, 1);
    final overview = find.widgetWithText(ChoiceChip, 'Overview');
    expect(tester.widget<ChoiceChip>(overview).selected, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Meetings settings use the available width and keep creation at the top right', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    await tester.pumpWidget(WidgetTestApp(child: AppFlowyTheme(data: AppFlowyDefaultTheme().light(), child: SettingsMeetingsView(repository: repository))));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'JEVIS'));
    await tester.pumpAndSettle();

    final firstContext = find.widgetWithText(ListTile, 'Projects');
    final outlinedButtons = find.byWidgetPredicate((widget) => widget is OutlinedButton);
    final create = find.ancestor(of: find.text('New subcontext'), matching: outlinedButtons);
    final template = find.ancestor(of: find.text('Meeting template'), matching: outlinedButtons);
    expect(tester.getSize(firstContext).width, 852);
    expect(tester.getTopRight(create).dx, tester.getTopRight(firstContext).dx);
    expect(tester.getBottomLeft(create).dy, lessThan(tester.getTopLeft(firstContext).dy));

    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(tester.getSize(firstContext).width, 352);
    expect(tester.getTopRight(create).dx, tester.getTopRight(firstContext).dx);
    expect(tester.getBottomLeft(create).dy, lessThan(tester.getTopLeft(firstContext).dy));
    expect(tester.getTopLeft(create).dy, lessThanOrEqualTo(tester.getTopLeft(template).dy));
    expect(template.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Meetings settings create contexts and save their participants', (tester) async {
    final repository = _MeetingsFixture();
    await tester.pumpWidget(WidgetTestApp(child: AppFlowyTheme(data: AppFlowyDefaultTheme().light(), child: SettingsMeetingsView(repository: repository))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New context'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Save')).dx, greaterThan(tester.getCenter(find.text('Close')).dx));
    expect(tester.getTopLeft(find.text('Save')).dy, greaterThan(tester.getBottomLeft(find.byType(TextField)).dy));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Operations');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final root = (await repository.contexts()).children(null).singleWhere((context) => context.name == 'Operations');
    await tester.tap(find.text('New subcontext'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Weekly');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final child = (await repository.contexts()).children(root.id).single;
    expect(child.name, 'Weekly');
    expect(find.text('Operations › Weekly'), findsOneWidget);

    final managePeople = find.text('Context participants');
    final taylor = find.widgetWithText(CheckboxListTile, 'Taylor Quinn');
    await tester.tap(managePeople);
    await tester.pumpAndSettle();
    expect(find.text('Participants in Operations › Weekly'), findsOneWidget);
    final addPerson = find.text('Add person');
    final search = find.byType(TextField);
    final apply = find.text('Apply selection');
    expect(tester.getBottomLeft(addPerson).dy, lessThan(tester.getTopLeft(search).dy));
    expect(tester.getCenter(addPerson).dx, greaterThan(tester.getCenter(search).dx));
    expect(tester.getCenter(apply).dx, greaterThan(tester.getCenter(find.text('Close')).dx));
    expect(tester.getTopLeft(apply).dy, greaterThan(tester.getBottomLeft(taylor).dy));
    await tester.tap(taylor);
    await tester.tap(find.text('Apply selection'));
    await tester.pumpAndSettle();
    expect((await repository.contextParticipants(child.id)).map((person) => person.id), [1]);
    expect(await repository.contextParticipants(root.id), isEmpty);

    await tester.tap(managePeople);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(taylor).value, isTrue);
    await tester.tap(taylor);
    await tester.tap(find.text('Apply selection'));
    await tester.pumpAndSettle();
    expect(await repository.contextParticipants(child.id), isEmpty);

    await tester.tap(find.text('Meeting template'));
    await tester.pumpAndSettle();
    expect(find.text('Meeting template for Operations › Weekly'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    final project = find.widgetWithText(TextField, 'Project');
    final notes = find.widgetWithText(TextField, 'Minutes template');
    final save = find.text('Save');
    final cancel = find.text('Cancel');
    final form = find.ancestor(of: notes, matching: find.byType(SingleChildScrollView));
    expect(tester.widget<TextField>(project).decoration?.border, isA<UnderlineInputBorder>());
    expect(tester.getTopLeft(save).dy, greaterThan(tester.getBottomLeft(form).dy));
    expect(tester.getCenter(save).dx, greaterThan(tester.getCenter(cancel).dx));
    await tester.enterText(project, 'Onboarding');
    await tester.enterText(notes, 'Agenda\nNext steps');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Operations › Weekly'), findsOneWidget);
    expect((await repository.contextTemplate(child.id)).project, 'Onboarding');
    expect((await repository.contextTemplate(child.id)).notes, 'Agenda\nNext steps');
    expect((await repository.contextTemplate(root.id)).notes, isEmpty);
    await tester.tap(find.text('Meeting template'));
    await tester.pumpAndSettle();
    expect(find.text('Agenda\nNext steps'), findsOneWidget);
    await tester.enterText(notes, 'Draft');
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Operations › Weekly'), findsOneWidget);
    expect((await repository.contextTemplate(child.id)).notes, 'Agenda\nNext steps');
  });

  testWidgets('Calendar ranges apply inclusively and quick rules can become advanced rules', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meetings-view-filters')));
    await tester.pumpAndSettle();
    await addFilter(tester, 'Date');
    await tester.tap(find.text('14').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Release planning'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Is between'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Is relative to today');
    expect(find.textContaining('This week'), findsOneWidget);
    final currentMonth = tester.widget<DatePicker>(find.byType(DatePicker)).focusedDay;
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    final nextMonth = tester.widget<DatePicker>(find.byType(DatePicker)).focusedDay;
    expect(DateTime(nextMonth.year, nextMonth.month), DateTime(currentMonth.year, currentMonth.month + 1));
    expect(tester.getSize(find.byType(DatePicker)).height, lessThanOrEqualTo(193));

    await tester.tap(find.byTooltip('Filter actions'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Move to advanced filter');
    expect(find.text('Advanced filter'), findsOneWidget);
    expect(find.byKey(const ValueKey('meetings-date-filter')), findsNothing);
    expect(find.text('1 rule'), findsOneWidget);
    await tester.tap(find.byTooltip('Filter actions'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Duplicate');
    expect(find.text('2 rules'), findsOneWidget);
    await tester.tap(find.byTooltip('Filter actions').last);
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Turn into group');
    expect(find.text('Rule group'), findsOneWidget);
    expect((await repository.views()).single.filters.isEmpty, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Created views keep their own filters and sort', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('New view'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'View name'), 'Releases');
    expect(find.text('Group by status'), findsNothing);
    await tester.tap(find.text('Create view'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Releases'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('meetings-view-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add sort'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Title');
    expect((await repository.views()).last.orders.map((order) => order.field), [MeetingSortField.date, MeetingSortField.title]);
    final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator).last), kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(0, -25));
    await tester.pump();
    await drag.moveBy(const Offset(0, -23));
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    expect((await repository.views()).last.orders.map((order) => order.field), [MeetingSortField.title, MeetingSortField.date]);
    await tester.tap(find.widgetWithText(OutlinedButton, 'A → Z'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Z → A');
    expect((await repository.views()).last.orders.first.descending, isTrue);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Z → A'));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'A → Z');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meetings-view-sort')));
    await tester.pumpAndSettle();
    expect(find.text('Add sort'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('View settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meetings-add-base-filter')));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Project');
    await tester.enterText(find.byType(TextFormField), 'Platform');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Design desk'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Overview'));
    await tester.pumpAndSettle();
    expect(find.text('Design desk'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Releases'));
    await tester.pumpAndSettle();
    expect(find.text('Design desk'), findsNothing);
    expect(tester.getTopLeft(find.text('Release alpha')).dy, lessThan(tester.getTopLeft(find.text('Release planning')).dy));
    final saved = (await repository.views()).last;
    expect(saved.groupByStatus, isFalse);
    expect(saved.filters.quickRule(MeetingFilterField.project)?.query, 'Platform');
    expect(saved.orders.first, (field: MeetingSortField.title, descending: false));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('New views can copy the saved filters of another view or start blank', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    const filter = MeetingFilterRule(field: MeetingFilterField.context, operation: MeetingFilterOperation.inBranch, contextId: 2);
    const order = (field: MeetingSortField.title, descending: false);
    final source = await repository.saveView(const MeetingView(name: 'Projects source', filters: MeetingFilters(quick: [filter]), orders: [order], groupByStatus: true));
    await tester.pumpWidget(WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.text('Weekly sync'), findsOneWidget);

    final newView = find.byTooltip('New view');
    final template = find.byKey(const ValueKey('meetings-view-template'));
    final name = find.widgetWithText(TextField, 'View name');
    final create = find.text('Create view');
    await tester.tap(newView);
    await tester.pumpAndSettle();
    await tester.tap(template);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Projects source').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.enterText(name, 'Projects copy');
    await tester.tap(create);
    await tester.pumpAndSettle();

    final copy = (await repository.views()).last;
    expect(copy.id, isNot(source.id));
    expect(copy.name, 'Projects copy');
    expect(copy.filters.quick.single.contextId, 2);
    expect(copy.orders, [order]);
    expect(copy.groupByStatus, isTrue);
    expect(find.text('Weekly sync'), findsNothing);
    expect(find.text('Release review'), findsOneWidget);

    await tester.tap(newView);
    await tester.pumpAndSettle();
    await tester.tap(template);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blank view').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.enterText(name, 'Fresh view');
    await tester.tap(create);
    await tester.pumpAndSettle();

    final fresh = (await repository.views()).last;
    expect(fresh.filters.isEmpty, isTrue);
    expect(fresh.orders, [MeetingView.defaultOrder]);
    expect(fresh.groupByStatus, isFalse);
    expect(find.text('Weekly sync'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Temporary filters narrow the saved context without changing it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _MeetingsFixture();
    final app = WidgetTestApp(child: WorkspaceMeetingsScreen(repository: repository));
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('New view'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'View name'), 'JEVIS projects');
    await tester.tap(find.text('Create view'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('View settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meetings-add-base-filter')));
    await tester.pumpAndSettle();
    await tapMenuItem(tester, 'Context');
    await tester.tap(find.text('Choose context'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'JEVIS'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show this branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Weekly sync'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('meetings-view-filters')));
    await tester.pumpAndSettle();
    await addFilter(tester, 'Status');
    await tester.tap(find.byKey(const ValueKey('meetings-option-Held')));
    await tester.pumpAndSettle();
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Release planning'), findsNothing);
    final saved = (await repository.views()).last;
    expect(saved.filters.quick.single.contextId, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Overview'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly sync'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'JEVIS projects'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsNothing);
    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Weekly sync'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('meetings-view-filters')));
    await tester.pumpAndSettle();
    await addFilter(tester, 'Status');
    await tester.tap(find.byKey(const ValueKey('meetings-option-Scheduled')));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Release review'), findsNothing);
    expect(find.text('Weekly sync'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'JEVIS projects'));
    await tester.pumpAndSettle();
    expect(find.text('Release planning'), findsOneWidget);
    expect(find.text('Release review'), findsOneWidget);
    expect(find.text('Weekly sync'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final brightness in Brightness.values) {
    testWidgets('Controls are left-aligned and readable in ${brightness.name} mode', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _MeetingsFixture();
      await tester.pumpWidget(WidgetTestApp(child: Builder(builder: (context) {
        final material = Theme.of(context);
        final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00B8D9), brightness: brightness);
        return Theme(data: material.copyWith(colorScheme: scheme.copyWith(secondaryContainer: const Color(0xFFF0FAFB), onSecondaryContainer: Colors.white)), child: WorkspaceMeetingsScreen(repository: repository));
      },),),);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('meetings-view-sort')));
      await tester.pumpAndSettle();

      final sortChip = find.byKey(const ValueKey('meetings-sort-chip'));
      final tab = find.widgetWithText(ChoiceChip, 'Overview');
      expect(tester.getTopLeft(sortChip).dx, closeTo(tester.getTopLeft(tab).dx, 1));
      expect(tester.getTopLeft(sortChip).dy, greaterThan(tester.getBottomLeft(tab).dy));
      final chip = tester.widget<OutlinedButton>(find.descendant(of: sortChip, matching: find.byType(OutlinedButton)));
      final foreground = chip.style!.foregroundColor!.resolve({})!;
      final fill = chip.style!.backgroundColor!.resolve({})!;
      expect(_contrast(foreground, fill), greaterThanOrEqualTo(4.5));
      await tester.tap(find.text('Clear sorting'));
      await tester.pumpAndSettle();
      expect((await repository.views()).single.orders, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await addFilter(tester, 'Area');
      expect(find.text('IT / Trasversale'), findsNothing);
      for (final name in ['IT', 'HR', 'SMM', 'Trasversale']) {
        final tag = find.byKey(ValueKey('meetings-option-tag-$name'));
        final badge = tester.widget<DecoratedBox>(find.descendant(of: tag, matching: find.byType(DecoratedBox)));
        final label = tester.widget<Text>(find.descendant(of: tag, matching: find.text(name)));
        expect(_contrast(label.style!.color!, (badge.decoration as BoxDecoration).color!), greaterThanOrEqualTo(4.5));
      }
      await tester.tap(find.byKey(const ValueKey('meetings-option-Trasversale')));
      await tester.pumpAndSettle();
      expect(find.text('Release planning'), findsOneWidget);
      expect(find.text('Release alpha'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

double _contrast(Color foreground, Color background) {
  final first = Color.alphaBlend(foreground, background).computeLuminance();
  final second = background.computeLuminance();
  return first >= second ? (first + .05) / (second + .05) : (second + .05) / (first + .05);
}
