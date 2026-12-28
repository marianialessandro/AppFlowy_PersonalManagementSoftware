import 'dart:async';

import 'package:appflowy/generated/codegen_loader.g.dart';
import 'package:appflowy/plugins/workspace_finance/finance_repository.dart';
import 'package:appflowy/plugins/workspace_finance/workspace_finance_screen.dart';
import 'package:appflowy/workspace/presentation/settings/pages/settings_finance_view.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends FinanceRepository {
  final requests = <DateTime, Completer<FinanceDashboard>>{};

  final saved = <FinanceMovement>[];
  final removed = <FinanceMovement>[];
  final restored = <FinanceMovement>[];
  final categoryChoices = <FinanceChoice>[];

  int investmentRequests = 0;

  @override
  Future<FinanceInvestments> loadInvestments() async {
    investmentRequests++;
    final recorded = DateTime(2026, 12, 19);
    final position = FinancePosition(name: 'Strumento di prova', isin: 'IE00TEST0001', account: 'Conto di prova', quantity: 3, value: 102.51);
    final execution = FinanceExecution(date: recorded, name: 'Acquisto di prova', account: 'Conto di prova', isBonus: false, outlay: 100);
    final plan = FinanceInstallment(date: recorded, plan: 'Piano di prova', component: 'Azionario', completed: true, capital: 100, actual: 100);
    return FinanceInvestments(snapshot: FinanceBrokerSnapshot(date: recorded, cash: 20), positions: [position], executions: [execution], plan: [plan]);
  }

  @override
  Future<List<FinanceChoice>> listCategories() async => categoryChoices.toList();

  @override
  Future<void> createCategory(String name, String direction) async {
    if (categoryChoices.any((category) => category.name == name && category.direction == direction)) {
      throw const FinanceUnavailable(notConfigured: false, duplicateCategory: true);
    }
    categoryChoices.add(FinanceChoice(categoryChoices.length + 1, name, direction));
  }

  @override
  Future<void> save(FinanceMovement movement) async => saved.add(movement);

  @override
  Future<void> remove(FinanceMovement movement) async => removed.add(movement);

  @override
  Future<void> restore(FinanceMovement movement) async => restored.add(movement);

  @override
  Future<FinanceDashboard> load(DateTime month, {int limit = 8, FinanceMovementQuery query = const FinanceMovementQuery()}) {
    final request = Completer<FinanceDashboard>();
    requests[month] = request;
    return request.future;
  }
}

FinanceDashboard _dashboard(DateTime month, {String? description, List<FinanceCategory> categories = const []}) {
  final summaries = List.generate(6, (index) => FinanceMonth(month: DateTime(month.year, month.month - 5 + index)));
  final movements = [
    if (description != null)
      FinanceMovement(id: 1, date: month, description: description, amountText: '-42.00', category: 'Test category'),
  ];
  return FinanceDashboard(months: summaries, categories: categories, recent: movements, movementCount: movements.length);
}

Widget _app(_Repository repository, {Widget? body}) {
  const locale = Locale('it', 'IT');
  final screen = Scaffold(body: body ?? WorkspaceFinanceScreen(repository: repository));
  final app = Builder(builder: (context) => MaterialApp(locale: context.locale, supportedLocales: context.supportedLocales, localizationsDelegates: context.localizationDelegates, home: screen));
  return EasyLocalization(supportedLocales: const [locale], startLocale: locale, path: 'assets/translations', saveLocale: false, assetLoader: const CodegenLoader(), child: app);
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('A late response for the old month cannot replace the selected month', (tester) async {
    final repository = _Repository();
    await tester.binding.setSurfaceSize(const Size(1600, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(repository));
    await tester.pump();
    final current = repository.requests.keys.single;
    final previous = DateTime(current.year, current.month - 1);

    await tester.tap(find.byTooltip('Mese precedente'));
    await tester.pump();
    repository.requests[previous]!.complete(_dashboard(previous, description: 'Movimento del mese selezionato'));
    await tester.pumpAndSettle();
    expect(find.text('Movimento del mese selezionato'), findsOneWidget);

    repository.requests[current]!.complete(_dashboard(current, description: 'Risposta del mese precedente alla selezione'));
    await tester.pumpAndSettle();
    expect(find.text('Movimento del mese selezionato'), findsOneWidget);
    expect(find.text('Risposta del mese precedente alla selezione'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Retry loads the empty monthly dashboard at narrow widths', (tester) async {
    final repository = _Repository();
    await tester.binding.setSurfaceSize(const Size(540, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(repository));
    await tester.pump();
    final month = repository.requests.keys.single;

    repository.requests[month]!.completeError(const FinanceUnavailable(notConfigured: true));
    await tester.pumpAndSettle();
    expect(find.text('La connessione al MySQL locale per Finance è ancora da configurare.'), findsOneWidget);

    await tester.tap(find.text('Riprova'));
    await tester.pump();
    repository.requests[month]!.complete(_dashboard(month));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Nessun movimento registrato in questo mese.'));
    await tester.pumpAndSettle();
    expect(find.text('Nessun movimento registrato in questo mese.').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('The editor sends signed amounts and removal offers undo', (tester) async {
    final repository = _Repository();
    await tester.binding.setSurfaceSize(const Size(1600, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(repository));
    await tester.pump();
    final month = repository.requests.keys.single;
    final record = _dashboard(month, description: 'Movimento da modificare');
    repository.requests[month]!.complete(record);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nuovo movimento'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Descrizione'), 'Nuova prova');
    await tester.enterText(find.widgetWithText(TextFormField, 'Importo (€)'), '-15,20');
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(repository.saved.single.id, isNull);
    expect(repository.saved.single.amountText, '-15.20');
    repository.requests[month]!.complete(record);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Azioni movimento'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifica movimento'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Importo (€)'), '-41,75');
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(repository.saved.last.id, 1);
    expect(repository.saved.last.amountText, '-41.75');
    repository.requests[month]!.complete(record);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Azioni movimento'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rimuovi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rimuovi'));
    await tester.pumpAndSettle();
    expect(repository.removed.single.id, 1);
    repository.requests[month]!.complete(_dashboard(month));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(repository.restored.single.id, 1);
    expect(tester.takeException(), isNull);
  });


  testWidgets('Spending widget expands beyond its preview, including refund-only categories', (tester) async {
    final repository = _Repository();
    await tester.binding.setSurfaceSize(const Size(1600, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(repository));
    await tester.pump();
    final month = repository.requests.keys.single;
    final positive = List.generate(6, (index) => FinanceCategory('Categoria ${index + 1}', 60 - 10 * index));
    final data = _dashboard(month, categories: [...positive, const FinanceCategory('Solo rimborso', -12.50)]);
    repository.requests[month]!.complete(data);
    await tester.pumpAndSettle();
    expect(find.text('Categoria 6'), findsNothing);
    expect(find.text('Spese nette per categoria'), findsOneWidget);

    await tester.tap(find.text('Mostra tutte le 7 categorie'));
    await tester.pumpAndSettle();
    expect(find.text('Categoria 6'), findsOneWidget);
    expect(find.text('Solo rimborso'), findsOneWidget);
    await tester.tap(find.text('Mostra meno'));
    await tester.pumpAndSettle();
    expect(find.text('Solo rimborso'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Finance settings saves a typed category and keeps the editor open for duplicates', (tester) async {
    await tester.binding.setSurfaceSize(const Size(325, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _Repository();
    final view = AppFlowyTheme(data: AppFlowyDefaultTheme().light(), child: SettingsFinanceView(repository: repository));
    await tester.pumpWidget(_app(repository, body: view));
    await tester.pumpAndSettle();

    final create = find.ancestor(of: find.text('Nuova categoria'), matching: find.byWidgetPredicate((widget) => widget is FilledButton));
    expect(tester.getTopRight(create).dx, 301);

    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Salva')).dx, greaterThan(tester.getCenter(find.text('Annulla')).dx));
    expect(tester.getTopLeft(find.text('Salva')).dy, greaterThan(tester.getBottomLeft(find.byType(DropdownButtonFormField<String>)).dy));
    await tester.enterText(find.widgetWithText(TextFormField, 'Nome categoria'), '   Premi di prova   ');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrata').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(repository.categoryChoices.single.direction, 'income');
    expect(find.text('Premi di prova'), findsOneWidget);

    await tester.tap(find.text('Nuova categoria'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Nome categoria'), 'Premi di prova');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrata').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(find.text('Esiste già una categoria con questo nome e tipo.'), findsOneWidget);
    expect(repository.categoryChoices, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Finance sidebar opens populated sections and loads investments on demand', (tester) async {
    final repository = _Repository();
    await tester.binding.setSurfaceSize(const Size(1500, 1050));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(repository));
    await tester.pump();
    final month = repository.requests.keys.single;
    final report = _dashboard(month, description: 'Movimento di prova', categories: [const FinanceCategory('Spesa di prova', 42)]);
    repository.requests[month]!.complete(report);
    await tester.pumpAndSettle();
    expect(repository.investmentRequests, 0);

    await tester.tap(find.text('Movimenti'));
    await tester.pumpAndSettle();
    expect(find.text('Movimento di prova').hitTestable(), findsOneWidget);
    expect(find.text('Entrate e spese'), findsNothing);

    await tester.tap(find.text('Budget'));
    await tester.pumpAndSettle();
    expect(find.text('Imposta budget'), findsOneWidget);
    expect(find.text('Spesa di prova'), findsOneWidget);

    await tester.tap(find.text('Investimenti'));
    await tester.pumpAndSettle();
    expect(repository.investmentRequests, 1);
    expect(find.text('Strumento di prova'), findsOneWidget);
    expect(find.text('Acquisto di prova'), findsOneWidget);
    expect(find.text('Piano di prova'), findsOneWidget);

    await tester.tap(find.text('Panoramica'));
    await tester.pumpAndSettle();
    expect(find.text('Entrate e spese'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
