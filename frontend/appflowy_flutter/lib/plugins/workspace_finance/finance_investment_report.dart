part of 'finance_repository.dart';

class FinanceInvestments {
  const FinanceInvestments({required this.snapshot, required this.positions, required this.executions, required this.plan});

  factory FinanceInvestments.fromJson(Map<String, dynamic> data) {
    final snapshot = data['snapshot'] as Map<String, dynamic>?;
    final positions = _financeRows(data, 'positions', FinancePosition.fromJson);
    final executions = _financeRows(data, 'executions', FinanceExecution.fromJson);
    final plan = _financeRows(data, 'plans', FinanceInstallment.fromJson);
    return FinanceInvestments(snapshot: snapshot == null ? null : FinanceBrokerSnapshot.fromJson(snapshot), positions: positions, executions: executions, plan: plan);
  }

  final FinanceBrokerSnapshot? snapshot;
  final List<FinancePosition> positions;
  final List<FinanceExecution> executions;
  final List<FinanceInstallment> plan;
}

class FinanceBrokerSnapshot {
  const FinanceBrokerSnapshot({required this.date, this.cash, this.securities, this.total});

  factory FinanceBrokerSnapshot.fromJson(Map<String, dynamic> data) {
    return FinanceBrokerSnapshot(date: DateTime.parse(data['date'] as String), cash: data['cash'] as num?, securities: data['securities'] as num?, total: data['total'] as num?);
  }

  final DateTime date;
  final num? cash;
  final num? securities;
  final num? total;
}

class FinancePosition {
  const FinancePosition({required this.name, required this.isin, required this.account, this.ticker, this.quantity, this.price, this.pricedOn, this.capital, this.value});

  factory FinancePosition.fromJson(Map<String, dynamic> data) {
    final priced = data['priced_on'] as String?;
    return FinancePosition(name: data['name'] as String, isin: data['isin'] as String, ticker: data['ticker'] as String?, account: data['account'] as String, quantity: data['quantity'] as num?, price: data['price'] as num?, pricedOn: priced == null ? null : DateTime.parse(priced), capital: data['capital'] as num?, value: data['value'] as num?);
  }

  final String name;
  final String isin;
  final String? ticker;
  final String account;
  final num? quantity;
  final num? price;
  final DateTime? pricedOn;
  final num? capital;
  final num? value;
}

class FinanceExecution {
  const FinanceExecution({required this.date, required this.name, required this.account, required this.isBonus, this.isin, this.capital, this.fee, this.quantity, this.outlay});

  factory FinanceExecution.fromJson(Map<String, dynamic> data) {
    return FinanceExecution(date: DateTime.parse(data['date'] as String), name: data['name'] as String, isin: data['isin'] as String?, account: data['account'] as String, isBonus: data['kind'] == 'bonus', capital: data['capital'] as num?, fee: data['fee'] as num?, quantity: data['quantity'] as num?, outlay: data['outlay'] as num?);
  }

  final DateTime date;
  final String name;
  final String? isin;
  final String account;
  final bool isBonus;
  final num? capital;
  final num? fee;
  final num? quantity;
  final num? outlay;
}

class FinanceInstallment {
  const FinanceInstallment({required this.date, required this.plan, required this.component, required this.completed, this.instrument, this.capital, this.actual});

  factory FinanceInstallment.fromJson(Map<String, dynamic> data) {
    final completed = data['completed'];
    return FinanceInstallment(date: DateTime.parse(data['date'] as String), plan: data['plan'] as String, component: data['component'] as String, instrument: data['instrument'] as String?, capital: data['capital'] as num?, actual: data['actual'] as num?, completed: completed == true || completed == 1);
  }

  final DateTime date;
  final String plan;
  final String component;
  final String? instrument;
  final num? capital;
  final num? actual;
  final bool completed;
}
