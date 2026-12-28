import 'dart:math' as math;

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'finance_repository.dart';

const financeIncome = Color(0xFF2C9B89);
const financeExpenses = Color(0xFFC08336);
const financeSavings = Color(0xFF7388C7);

class FinancePanel extends StatelessWidget {
  const FinancePanel({super.key, required this.title, this.subtitle, this.trailing, required this.child});

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700));
    final details = <Widget>[
      Semantics(header: true, child: heading),
      if (subtitle != null)
        Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    ];
    final labels = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: details);
    final header = Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 14, runSpacing: 10, children: [labels, if (trailing != null) trailing!]);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [header, child]);
    final border = Border.all(color: theme.colorScheme.onSurface.withValues(alpha: 0.1));
    final decoration = BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(16), border: border);
    return Container(padding: const EdgeInsets.all(18), decoration: decoration, child: content);
  }
}

class FinanceTrend extends StatelessWidget {
  const FinanceTrend({super.key, required this.months, required this.currency, required this.selectMonth, this.cashFlow = false});

  final List<FinanceMonth> months;
  final NumberFormat currency;
  final ValueChanged<DateTime> selectMonth;
  final bool cashFlow;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final primary = [for (final month in months) (cashFlow ? month.balance : month.income).toDouble()];
    final secondary = [if (!cashFlow) for (final month in months) month.expenses.toDouble()];
    final scale = _Scale([...primary, ...secondary]);
    final locale = context.locale.toString();
    final compact = NumberFormat.compactCurrency(locale: locale, symbol: '€', decimalDigits: 0);
    final gridColor = colors.onSurface.withValues(alpha: 0.10);
    final graph = _TrendPainter(primary: primary, secondary: secondary, scale: scale, grid: gridColor, cashFlow: cashFlow);

    final ticks = [
      for (var index = 0; index <= 4; index++)
        Text(compact.format(scale.max - index * scale.span / 4)),
    ];
    final tickList = Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: ticks);
    final axis = DefaultTextStyle(style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant), child: tickList);
    final plot = RepaintBoundary(child: CustomPaint(painter: graph, child: const SizedBox.expand()));
    final series = SizedBox(height: 154, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [SizedBox(width: 48, child: axis), Expanded(child: plot)]));
    final monthsRow = Row(children: [for (var index = 0; index < months.length; index++) Expanded(child: _month(context, index, locale))]);
    final legend = Wrap(spacing: 10, runSpacing: 5, children: [
      _Legend(color: financeIncome, label: LocaleKeys.workspaceFinance_income.tr()),
      _Legend(color: financeExpenses, label: LocaleKeys.workspaceFinance_expenses.tr()),
    ],);
    final chart = Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [series, Padding(padding: const EdgeInsetsDirectional.only(start: 56), child: monthsRow)]);
    final title = cashFlow ? LocaleKeys.workspaceFinance_cashFlow.tr() : LocaleKeys.workspaceFinance_incomeVsExpenses.tr();
    final subtitle = cashFlow ? LocaleKeys.workspaceFinance_monthlyBalanceDescription.tr() : LocaleKeys.workspaceFinance_trend.tr();
    return FinancePanel(title: title, subtitle: subtitle, child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [chart, if (!cashFlow) legend]));
  }

  Widget _month(BuildContext context, int index, String locale) {
    final month = months[index];
    final selected = index == months.length - 1;
    final theme = Theme.of(context);
    final name = DateFormat.MMM(locale).format(month.month);
    final fullMonth = DateFormat.yMMMM(locale).format(month.month);
    final income = '${LocaleKeys.workspaceFinance_income.tr()} ${currency.format(month.income)}';
    final expenses = '${LocaleKeys.workspaceFinance_expenses.tr()} ${currency.format(month.expenses)}';
    final balance = '${LocaleKeys.workspaceFinance_balance.tr()} ${currency.format(month.balance)}';
    final tooltip = cashFlow ? '$fullMonth\n$balance' : '$fullMonth\n$income\n$expenses';
    final text = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(fontWeight: selected ? FontWeight.w700 : FontWeight.w400));
    final card = Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Center(child: text));
    final button = InkWell(onTap: () => selectMonth(month.month), borderRadius: BorderRadius.circular(8), child: card);
    return Semantics(selected: selected, button: true, child: Tooltip(message: tooltip, child: button));
  }
}

class _Scale {
  _Scale(List<double> values) : min = values.fold(0, math.min), max = values.fold(0, math.max);

  final double min;
  final double max;

  double get span => max == min ? 1 : max - min;
  double y(double height, double value) => (max - value) * height / span;
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({required this.primary, required this.secondary, required this.scale, required this.grid, required this.cashFlow});

  final List<double> primary;
  final List<double> secondary;
  final _Scale scale;
  final Color grid;
  final bool cashFlow;

  @override
  void paint(Canvas canvas, Size size) {
    final guide = Paint()..color = grid;
    for (var index = 0; index <= 4; index++) {
      final y = (size.height - 2) * index / 4 + 1;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guide);
    }
    final spacing = size.width / primary.length;
    final baseline = _point(size, spacing, 0, 0).dy;
    if (scale.min < 0 && scale.max > 0) {
      canvas.drawLine(Offset(0, baseline), Offset(size.width, baseline), guide);
    }
    if (!cashFlow) {
      _line(canvas, size, spacing, primary, financeIncome);
      _line(canvas, size, spacing, secondary, financeExpenses);
      return;
    }
    final width = math.min(spacing * 0.52, 29.0);
    for (var index = 0; index < primary.length; index++) {
      final value = primary[index];
      if (value == 0) continue;
      final point = _point(size, spacing, index, value);
      final top = math.min(point.dy, baseline);
      final bottom = math.max(point.dy, baseline);
      final selected = index == primary.length - 1;
      final color = value < 0 ? financeExpenses : financeIncome;
      final fill = Paint()..color = color.withValues(alpha: selected ? 0.96 : 0.53);
      final bar = Rect.fromLTRB(point.dx - width / 2, top, point.dx + width / 2, bottom);
      canvas.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(5)), fill);
    }
  }

  Offset _point(Size size, double spacing, int index, double value) {
    return Offset(spacing * (index + 0.5), 4 + scale.y(size.height - 8, value));
  }

  void _line(Canvas canvas, Size size, double spacing, List<double> values, Color color) {
    final points = [for (var index = 0; index < values.length; index++) _point(size, spacing, index, values[index])];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    final stroke = Paint()..color = color..strokeWidth = 2.2..style = PaintingStyle.stroke;
    canvas.drawPath(path, stroke);
    final dot = Paint()..color = color;
    for (final point in points) {
      canvas.drawCircle(point, 3.2, dot);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) {
    return !listEquals(primary, oldDelegate.primary) || !listEquals(secondary, oldDelegate.secondary) || grid != oldDelegate.grid || cashFlow != oldDelegate.cashFlow;
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final dot = Icon(Icons.circle, size: 7, color: color);
    final text = Text(label, style: Theme.of(context).textTheme.labelSmall);
    return Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: [dot, text]);
  }
}

class FinanceCategories extends StatefulWidget {
  const FinanceCategories({super.key, required this.categories, required this.total, required this.currency});

  final List<FinanceCategory> categories;
  final num total;
  final NumberFormat currency;

  @override
  State<FinanceCategories> createState() => _FinanceCategoriesState();
}

class _FinanceCategoriesState extends State<FinanceCategories> {
  static const _previewCount = 5;
  static const _palette = [
    financeIncome, financeExpenses, financeSavings, Color(0xFF6D9EA9),
    Color(0xFFB67282), Color(0xFF819051), Color(0xFFA185B2), Color(0xFF4E7995),
  ];
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final categories = widget.categories;
    final title = LocaleKeys.workspaceFinance_expensesByCategory.tr();
    if (categories.isEmpty) {
      return FinancePanel(title: title, child: Text(LocaleKeys.workspaceFinance_noExpenses.tr()));
    }
    final theme = Theme.of(context);
    final neutral = theme.colorScheme.onSurface.withValues(alpha: 0.10);
    final positive = categories.fold<num>(0, (total, category) => total + math.max(category.amount, 0));
    final shares = [for (final category in categories) if (category.amount > 0) category.amount / positive];
    final chart = _ring(context, shares, neutral);
    final count = _expanded ? categories.length : math.min(categories.length, _previewCount);
    final percent = NumberFormat.percentPattern(context.locale.toString());
    final rows = [
      for (var index = 0; index < count; index++)
        _category(context, categories[index], index, positive, percent),
    ];
    final details = Column(spacing: 9, children: rows);
    final body = <Widget>[
      chart,
      details,
      if (categories.length > _previewCount)
        Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _toggle, child: Text(_toggleLabel(categories.length)))),
    ];
    return FinancePanel(title: title, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: body));
  }

  Widget _ring(BuildContext context, List<double> shares, Color neutral) {
    final theme = Theme.of(context);
    final value = Text(widget.currency.format(widget.total), maxLines: 1, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700));
    final amount = SizedBox(width: 116, child: FittedBox(fit: BoxFit.scaleDown, child: value));
    final label = Text(LocaleKeys.workspaceFinance_expenses.tr(), style: theme.textTheme.labelSmall);
    final center = Column(mainAxisSize: MainAxisSize.min, spacing: 4, children: [amount, label]);
    final donut = CustomPaint(painter: _RingPainter(shares: shares, palette: _palette, track: neutral), child: Center(child: center));
    return Center(child: SizedBox.square(dimension: 178, child: donut));
  }

  Widget _category(BuildContext context, FinanceCategory category, int index, num positive, NumberFormat percent) {
    final theme = Theme.of(context);
    final name = category.name ?? LocaleKeys.workspaceFinance_uncategorized.tr();
    final color = category.amount > 0 ? _palette[index % _palette.length] : theme.colorScheme.onSurfaceVariant;
    final dot = Icon(Icons.circle, size: 8, color: color);
    final heading = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall);
    final share = category.amount > 0 ? percent.format(category.amount / positive) : '–';
    final ratio = SizedBox(width: 34, child: Text(share, textAlign: TextAlign.end, style: theme.textTheme.labelSmall));
    final amount = Text(widget.currency.format(category.amount), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700));
    return Row(spacing: 7, children: [dot, Expanded(child: Tooltip(message: name, child: heading)), ratio, amount]);
  }

  String _toggleLabel(int count) {
    if (_expanded) return LocaleKeys.workspaceFinance_fewerCategories.tr();
    final formatted = NumberFormat.decimalPattern(context.locale.toString()).format(count);
    return LocaleKeys.workspaceFinance_allCategories.tr(namedArgs: {'count': formatted});
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
    });
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.shares, required this.palette, required this.track});

  final List<double> shares;
  final List<Color> palette;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const thickness = 23.0;
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - thickness - 2) / 2;
    final circle = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = thickness;
    if (shares.isEmpty) {
      canvas.drawCircle(center, radius, paint..color = track);
      return;
    }
    var start = -math.pi / 2;
    for (var index = 0; index < shares.length; index++) {
      final angle = shares[index] * 2 * math.pi;
      final gap = shares.length == 1 ? 0.0 : math.min(0.045, angle * 0.18);
      paint.color = palette[index % palette.length];
      canvas.drawArc(circle, start + gap / 2, angle - gap, false, paint);
      start += angle;
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => !listEquals(shares, oldDelegate.shares) || track != oldDelegate.track;
}

class FinanceSparkline extends StatelessWidget {
  const FinanceSparkline({super.key, required this.values, required this.color});

  final List<double> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: 66, height: 29, child: CustomPaint(painter: _SparklinePainter(values, color)));
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.values, this.color) : scale = _Scale(values);

  final List<double> values;
  final Color color;
  final _Scale scale;

  @override
  void paint(Canvas canvas, Size size) {
    final spacing = (size.width - 4) / (values.length - 1);
    final points = [for (var index = 0; index < values.length; index++) Offset(2 + index * spacing, 3 + scale.y(size.height - 6, values[index]))];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    final stroke = Paint()..color = color..strokeWidth = 1.8..style = PaintingStyle.stroke;
    canvas.drawPath(path, stroke);
    canvas.drawCircle(points.last, 2.3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) => !listEquals(values, oldDelegate.values) || color != oldDelegate.color;
}
