import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/workspace_calendar/workspace_calendar_screen.dart';
import 'package:appflowy/plugins/workspace_finance/workspace_finance_screen.dart';
import 'package:appflowy/plugins/workspace_meetings/workspace_meetings_screen.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class WorkspaceModeSwitcher extends StatefulWidget {
  const WorkspaceModeSwitcher({
    super.key,
    required this.notes,
    this.sidebarWidth = HomeSizes.minimumSidebarWidth,
  });

  static const double width = 48;

  final Widget notes;
  final double sidebarWidth;

  @override
  State<WorkspaceModeSwitcher> createState() => _WorkspaceModeSwitcherState();
}

enum _WorkspaceMode { notes, calendar, meetings, finance }

class _WorkspaceModeSwitcherState extends State<WorkspaceModeSwitcher> {
  _WorkspaceMode _mode = _WorkspaceMode.notes;
  bool _calendarOpened = false;
  bool _meetingsOpened = false;
  bool _financeOpened = false;

  void _selectMode(_WorkspaceMode mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _calendarOpened |= mode == _WorkspaceMode.calendar;
      _meetingsOpened |= mode == _WorkspaceMode.meetings;
      _financeOpened |= mode == _WorkspaceMode.finance;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return BlocListener<TabsBloc, TabsState>(
      listener: (_, __) => _selectMode(_WorkspaceMode.notes),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: colors.surfaceContainerHighest,
            child: Container(
              width: WorkspaceModeSwitcher.width,
              padding: const EdgeInsets.only(top: HomeSizes.topBarHeight + 8),
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: Theme.of(context).dividerColor),
                ),
              ),
              child: Column(
                children: [
                  _button(
                    label: LocaleKeys.workspaceCalendar_notes.tr(),
                    icon: FlowySvgs.notes_s,
                    mode: _WorkspaceMode.notes,
                  ),
                  const SizedBox(height: 6),
                  _button(
                    label: LocaleKeys.workspaceCalendar_title.tr(),
                    icon: FlowySvgs.icon_calendar_s,
                    mode: _WorkspaceMode.calendar,
                  ),
                  const SizedBox(height: 6),
                  _button(
                    label: 'workspaceMeetings.title'.tr(),
                    icon: FlowySvgs.group_s,
                    mode: _WorkspaceMode.meetings,
                  ),
                  const SizedBox(height: 6),
                  _button(label: LocaleKeys.workspaceFinance_title.tr(), icon: FlowySvgs.dashboard_m, mode: _WorkspaceMode.finance),
                ],
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _mode.index,
              sizing: StackFit.expand,
              children: [
                _page(_WorkspaceMode.notes, widget.notes),
                _page(_WorkspaceMode.calendar, _calendarOpened ? WorkspaceCalendarScreen(sidebarWidth: widget.sidebarWidth) : const SizedBox.shrink()),
                _page(_WorkspaceMode.meetings, _meetingsOpened ? const WorkspaceMeetingsScreen() : const SizedBox.shrink()),
                _page(_WorkspaceMode.finance, _financeOpened ? WorkspaceFinanceScreen(sidebarWidth: widget.sidebarWidth) : const SizedBox.shrink()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _page(_WorkspaceMode mode, Widget child) {
    final visible = _mode == mode;
    return ExcludeFocus(excluding: !visible, child: TickerMode(enabled: visible, child: child));
  }

  Widget _button({
    required String label,
    required FlowySvgData icon,
    required _WorkspaceMode mode,
  }) {
    final selected = _mode == mode;
    final colors = Theme.of(context).colorScheme;
    const radius = BorderRadius.all(Radius.circular(8));
    void select() => _selectMode(mode);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        label: label,
        button: true,
        selected: selected,
        onTap: select,
        child: Material(
          borderRadius: radius,
          color: selected
              ? colors.primary.withValues(alpha: 0.14)
              : Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            excludeFromSemantics: true,
            onTap: select,
            child: SizedBox.square(
              dimension: 34,
              child: Center(
                child: FlowySvg(
                  icon,
                  size: const Size.square(18),
                  color: selected ? colors.primary : colors.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
