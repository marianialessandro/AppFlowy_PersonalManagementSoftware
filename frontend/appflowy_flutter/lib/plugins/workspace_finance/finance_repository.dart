import 'dart:async';

import 'package:appflowy_backend/finance_ffi.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

part 'finance_investment_report.dart';

class FinanceRepository {
  const FinanceRepository();

  static final _categoryChanges = StreamController<void>.broadcast();

  Stream<void> get categoryChanges => _categoryChanges.stream;

  Future<List<FinanceChoice>> listCategories() async {
    final data = await _send({'action': 'categories'});
    return _financeRows(data, 'choices', FinanceChoice.fromJson);
  }

  Future<void> createCategory(String name, String direction) async {
    await _send({'action': 'create_category', 'name': name, 'direction': direction});
    _categoryChanges.add(null);
  }

  Future<FinanceDashboard> load(DateTime month, {int limit = 8, FinanceMovementQuery query = const FinanceMovementQuery()}) async {
    final date = _calendarDate(month);
    final data = await _send({'action': 'dashboard', 'month': date, 'limit': limit, 'filter': query.toJson()});
    return FinanceDashboard.fromJson(data, month);
  }

  Future<FinanceInvestments> loadInvestments() async {
    return FinanceInvestments.fromJson(await _send({'action': 'investments'}));
  }

  Future<void> setBudget(DateTime month, int categoryId, String amount) async {
    await _send({'action': 'set_budget', 'month': _calendarDate(month), 'category_id': categoryId, 'amount': amount});
  }

  Future<void> removeBudget(DateTime month, int categoryId) async {
    await _send({'action': 'remove_budget', 'month': _calendarDate(month), 'category_id': categoryId});
  }

  Future<void> save(FinanceMovement movement) async {
    final data = movement.toJson();
    final id = movement.id;
    await _send({'action': id == null ? 'create' : 'update', if (id != null) 'id': id, if (id != null) 'version': movement.version, 'movement': data});
  }

  Future<void> remove(FinanceMovement movement) async {
    await _send({'action': 'remove', 'id': movement.id, 'version': movement.version});
  }

  Future<void> restore(FinanceMovement movement) async {
    await _send({'action': 'restore', 'id': movement.id, 'version': movement.version + 1});
  }

  Future<Map<String, dynamic>> _send(Map<String, Object?> request) async {
    final support = await getApplicationSupportDirectory();
    final config = path.join(support.parent.path, 'com.appflowy.appflowy.flutter.finance', 'finance-mysql.json');
    final response = await requestFinance(config, request);
    final error = response['error'] as String?;
    if (error != null) {
      throw FinanceUnavailable(notConfigured: error == 'not_configured', staleMovement: error == 'stale_movement', duplicateCategory: error == 'duplicate_category');
    }
    return response['value'] as Map<String, dynamic>;
  }
}

class FinanceUnavailable implements Exception {
  const FinanceUnavailable({required this.notConfigured, this.staleMovement = false, this.duplicateCategory = false});

  final bool notConfigured;
  final bool staleMovement;
  final bool duplicateCategory;
}

enum FinanceMovementSort { newest, oldest, amount }

class FinanceMovementQuery {
  const FinanceMovementQuery({this.search = '', this.status, this.sort = FinanceMovementSort.newest});

  final String search;
  final String? status;
  final FinanceMovementSort sort;

  bool get isFiltered => search.trim().isNotEmpty || status != null;

  Map<String, Object?> toJson() => {'search': search, 'status': status, 'sort': sort.name};
}

class FinanceDashboard {
  const FinanceDashboard({required this.months, required this.categories, required this.recent, this.movementCount = 0, this.accounts = const [], this.choices = const [], this.budgets = const []});

  factory FinanceDashboard.fromJson(Map<String, dynamic> json, DateTime selected) {
    final totals = <DateTime, FinanceMonth>{};
    for (final row in json['months'] as List<dynamic>) {
      final month = FinanceMonth.fromJson(row as Map<String, dynamic>);
      totals[month.month] = month;
    }

    final history = List.generate(6, (index) {
      final month = DateTime(selected.year, selected.month + index - 5);
      return totals[month] ?? FinanceMonth(month: month);
    });

    final categories = _financeRows(json, 'categories', FinanceCategory.fromJson);
    final recent = _financeRows(json, 'recent', FinanceMovement.fromJson);
    final accounts = _financeRows(json, 'accounts', FinanceChoice.fromJson);
    final choices = _financeRows(json, 'choices', FinanceChoice.fromJson);
    final budgets = _financeRows(json, 'budgets', FinanceBudget.fromJson);
    return FinanceDashboard(months: history, categories: categories, recent: recent, movementCount: json['count'] as int, accounts: accounts, choices: choices, budgets: budgets);
  }

  final List<FinanceMonth> months;
  final List<FinanceCategory> categories;
  final List<FinanceMovement> recent;
  final int movementCount;
  final List<FinanceChoice> accounts;
  final List<FinanceChoice> choices;
  final List<FinanceBudget> budgets;

  FinanceMonth get selected => months.last;
}

List<T> _financeRows<T>(Map<String, dynamic> json, String key, T Function(Map<String, dynamic>) read) {
  return (json[key] as List<dynamic>).map((row) => read(row as Map<String, dynamic>)).toList();
}

class FinanceMonth {
  const FinanceMonth({required this.month, this.income = 0, this.expenses = 0, this.savings = 0});

  factory FinanceMonth.fromJson(Map<String, dynamic> json) {
    return FinanceMonth(month: DateTime.parse(json['month'] as String), income: json['income'] as num, expenses: json['expenses'] as num, savings: json['savings'] as num);
  }

  final DateTime month;
  final num income;
  final num expenses;
  final num savings;

  num get balance => income - expenses;
}

class FinanceCategory {
  const FinanceCategory(this.name, this.amount, {this.id});

  factory FinanceCategory.fromJson(Map<String, dynamic> json) {
    return FinanceCategory(json['name'] as String?, json['amount'] as num, id: json['id'] as int?);
  }

  final int? id;
  final String? name;
  final num amount;
}

class FinanceBudget {
  const FinanceBudget(this.categoryId, this.amountText);

  factory FinanceBudget.fromJson(Map<String, dynamic> json) {
    return FinanceBudget(json['category_id'] as int, json['amount'] as String);
  }

  final int categoryId;
  final String amountText;

  num get amount => num.parse(amountText);
}

class FinanceChoice {
  const FinanceChoice(this.id, this.name, this.direction);

  factory FinanceChoice.fromJson(Map<String, dynamic> json) {
    return FinanceChoice(json['id'] as int, json['name'] as String, json['direction'] as String?);
  }

  final int id;
  final String name;
  final String? direction;
}

class FinanceMovement {
  const FinanceMovement({
    this.id,
    this.version = 0,
    required this.date,
    required this.description,
    required this.amountText,
    this.category,
    this.categoryId,
    this.account,
    this.accountId,
    this.kind = 'expense',
    this.status = 'confirmed',
    this.isSavings = false,
    this.notes,
  });

  factory FinanceMovement.fromJson(Map<String, dynamic> json) {
    return FinanceMovement(
      id: json['id'] as int,
      version: json['version'] as int,
      date: DateTime.parse(json['date'] as String),
      description: json['description'] as String,
      amountText: json['amount'] as String,
      category: json['category'] as String?,
      categoryId: json['category_id'] as int?,
      account: json['account'] as String?,
      accountId: json['account_id'] as int?,
      kind: json['kind'] as String,
      status: json['status'] as String,
      isSavings: json['savings'] == 1,
      notes: json['notes'] as String?,
    );
  }

  final int? id;
  final int version;
  final DateTime date;
  final String description;
  final String amountText;
  final String? category;
  final int? categoryId;
  final String? account;
  final int? accountId;
  final String kind;
  final String status;
  final bool isSavings;
  final String? notes;

  num get amount => num.parse(amountText);

  Map<String, Object?> toJson() => {
    'date': _calendarDate(date),
    'description': description,
    'amount': amountText,
    'kind': kind,
    'status': status,
    'category_id': categoryId,
    'account_id': accountId,
    'is_savings_transfer': isSavings,
    'notes': notes,
  };
}

String _calendarDate(DateTime date) => date.toIso8601String().split('T').first;
