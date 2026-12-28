import 'package:appflowy/plugins/workspace_meetings/meetings_repository.dart';
import 'package:appflowy/plugins/workspace_meetings/workspace_meetings_screen.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_body.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_category.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class SettingsMeetingsView extends StatefulWidget {
  const SettingsMeetingsView({super.key, this.repository = const MeetingsRepository()});

  final MeetingsRepository repository;

  @override
  State<SettingsMeetingsView> createState() => _SettingsMeetingsViewState();
}

class _SettingsMeetingsViewState extends State<SettingsMeetingsView> {
  int? _contextId;
  String? _editingPath;

  void _editTemplate(int id, String path) => setState(() {
    _contextId = id;
    _editingPath = path;
  });

  @override
  Widget build(BuildContext context) {
    final path = _editingPath;
    if (path != null) {
      return MeetingTemplateEditor(repository: widget.repository, contextId: _contextId!, path: path, onClose: () => setState(() => _editingPath = null));
    }
    return SettingsBody(
      title: 'workspaceMeetings.title'.tr(),
      children: [
        SettingsCategory(
          title: 'workspaceMeetings.contexts'.tr(),
          children: [MeetingContextBrowser.manage(repository: widget.repository, initialId: _contextId, onEditTemplate: _editTemplate)],
        ),
      ],
    );
  }
}
