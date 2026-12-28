import 'package:appflowy/core/frameless_window.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_panel.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';

import 'calendar_grids.dart';
import 'mac_calendar_service.dart';

class CalendarSidebar extends StatefulWidget {
  const CalendarSidebar({
    super.key,
    required this.sources,
    required this.hiddenSources,
    required this.selected,
    required this.today,
    required this.firstWeekday,
    required this.byDay,
    required this.onToggle,
    required this.onDay,
    required this.onMonth,
    required this.onClose,
  });

  final List<MacCalendarSource> sources;
  final Set<String> hiddenSources;
  final DateTime selected;
  final DateTime today;
  final int firstWeekday;
  final CalendarDayEvents byDay;
  final ValueChanged<String> onToggle;
  final ValueChanged<DateTime> onDay;
  final ValueChanged<DateTime> onMonth;
  final VoidCallback onClose;

  @override
  State<CalendarSidebar> createState() => _CalendarSidebarState();
}

class _CalendarSidebarState extends State<CalendarSidebar> {
  late DateTime _month = DateTime(widget.selected.year, widget.selected.month);

  @override
  void didUpdateWidget(CalendarSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      _month = DateTime(widget.selected.year, widget.selected.month);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final groups = <String, List<MacCalendarSource>>{};
    for (final source in widget.sources) {
      groups.putIfAbsent(source.account, () => []).add(source);
    }

    return SidebarPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoveWindowDetector(
            child: Container(
              height: HomeSizes.topBarHeight,
              padding: SidebarPanel.horizontalInset,
              alignment: AlignmentDirectional.centerEnd,
              child: IconButton(
                tooltip: LocaleKeys.sideBar_closeSidebar.tr(),
                icon: const FlowySvg(FlowySvgs.double_back_arrow_m),
                onPressed: widget.onClose,
              ),
            ),
          ),
          Container(
            height: HomeSizes.workspaceSectionHeight,
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child:
                FlowyText.semibold(LocaleKeys.workspaceCalendar_sources.tr()),
          ),
          Expanded(
            child: ListView(
              padding: SidebarPanel.horizontalInset
                  .add(const EdgeInsets.only(bottom: 8)),
              children: [
                if (groups.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: FlowyText.regular(
                      LocaleKeys.workspaceCalendar_noSources.tr(),
                      color: colors.onSurfaceVariant,
                      maxLines: 2,
                    ),
                  ),
                for (final group in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(6, 12, 6, 4),
                    child: FlowyText.medium(
                      group.key,
                      color: colors.onSurfaceVariant,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final source in group.value) _sourceRow(source, colors),
                ],
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: FlowyDivider(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: CalendarMiniMonth(
              month: _month,
              today: widget.today,
              selected: widget.selected,
              firstWeekday: widget.firstWeekday,
              byDay: widget.byDay,
              includeAdjacentDays: true,
              onDay: (day) {
                setState(() => _month = DateTime(day.year, day.month));
                widget.onDay(day);
              },
              onMonth: () => widget.onMonth(_month),
              onNavigate: (offset) => setState(() {
                _month = DateTime(_month.year, _month.month + offset);
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceRow(MacCalendarSource source, ColorScheme colors) {
    final color = source.color ?? colors.primary;
    final checked = !widget.hiddenSources.contains(source.id);
    void toggle() => widget.onToggle(source.id);

    return SizedBox(
      height: HomeSpaceViewSizes.viewHeight,
      child: FlowyButton(
        onTap: toggle,
        margin: const EdgeInsetsDirectional.fromSTEB(6, 0, 6, 0),
        leftIconSize: const Size.square(22),
        leftIcon: Checkbox(
          value: checked,
          activeColor: color,
          checkColor:
              ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                  ? Colors.white
                  : Colors.black,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onChanged: (_) => toggle(),
        ),
        text: FlowyText.regular(
          source.name,
          overflow: TextOverflow.ellipsis,
          withTooltip: true,
        ),
      ),
    );
  }
}
