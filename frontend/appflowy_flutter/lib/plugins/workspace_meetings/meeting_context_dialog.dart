part of 'workspace_meetings_screen.dart';

enum _ContextDialogMode { manage, assign, filter }

class MeetingContextBrowser extends StatefulWidget {
  const MeetingContextBrowser.manage({super.key, required this.repository, required void Function(int, String) this.onEditTemplate, this.initialId}) : _mode = _ContextDialogMode.manage;

  const MeetingContextBrowser._picker({required this.repository, required _ContextDialogMode mode, this.initialId}) : _mode = mode, onEditTemplate = null;

  final MeetingsRepository repository;
  final _ContextDialogMode _mode;
  final int? initialId;
  final void Function(int, String)? onEditTemplate;

  @override
  State<MeetingContextBrowser> createState() => _MeetingContextBrowserState();
}

class _MeetingContextBrowserState extends State<MeetingContextBrowser> {
  late Future<MeetingContextTree> _tree = widget.repository.contexts();
  late int? _currentId = widget.initialId;

  Future<void> _addContext() async {
    final created = await showDialog<MeetingContext>(
      context: context,
      builder: (context) => _NewContextDialog(repository: widget.repository, parentId: _currentId),
    );
    if (created == null || !mounted) return;
    setState(() {
      _currentId = created.id;
      _tree = widget.repository.contexts();
    });
  }

  Future<void> _manageParticipants(int contextId, String path) async {
    final repository = widget.repository;
    final participants = repository.contextParticipants(contextId);
    final title = _label('contextParticipantsTitle', args: [path]);
    await showDialog<List<MeetingParticipant>>(
      context: context,
      builder: (context) => FutureBuilder(
        future: participants,
        builder: (context, snapshot) {
          if (snapshot.data case final selected?) {
            return _MeetingParticipantPicker(
              repository: repository,
              selected: selected,
              title: title,
              onApply: (selection) => repository.saveContextParticipants(contextId, selection),
            );
          }
          return AlertDialog(
            title: Text(title),
            content: snapshot.hasError ? Text(_errorMessage(snapshot.error)) : const LinearProgressIndicator(),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(_label('close')))],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _tree,
    builder: (context, snapshot) {
      final tree = snapshot.data;
      final current = tree?[_currentId];
      final children = tree?.children(current?.id) ?? const [];
      final canCreate = widget._mode == _ContextDialogMode.manage;
      final selectLabel = widget._mode == _ContextDialogMode.filter ? 'filterBranch' : 'useContext';
      final maxHeight = (MediaQuery.sizeOf(context).height * .46).clamp(0, 360).toDouble();
      final browser = Container(
        width: canCreate ? double.infinity : 520,
        height: canCreate ? null : maxHeight,
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current != null) ...[
              Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_back), tooltip: _label('parentContext'), onPressed: () => setState(() => _currentId = current.parentId)),
                  Flexible(
                    fit: canCreate ? FlexFit.loose : FlexFit.tight,
                    child: SingleChildScrollView(
                      key: ValueKey(current.id),
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Text(tree!.path(current.id), style: Theme.of(context).textTheme.titleSmall),
                    ),
                  ),
                ],
              ),
              const Divider(),
            ],
            Flexible(
              fit: canCreate ? FlexFit.loose : FlexFit.tight,
              child: switch (snapshot.connectionState) {
                ConnectionState.done when snapshot.hasError => Center(heightFactor: canCreate ? 1 : null, child: Text(_errorMessage(snapshot.error))),
                ConnectionState.done when children.isEmpty => Center(heightFactor: canCreate ? 1 : null, child: Text(_label(current == null ? 'noContexts' : 'noSubcontexts'))),
                ConnectionState.done => ListView.builder(
                  key: ValueKey(current?.id),
                  itemCount: children.length,
                  shrinkWrap: canCreate,
                  itemBuilder: (context, index) {
                    final child = children[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(child.name),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => setState(() => _currentId = child.id),
                    );
                  },
                ),
                _ => Center(heightFactor: canCreate ? 1 : null, child: const CircularProgressIndicator()),
              },
            ),
          ],
        ),
      );
      if (canCreate) {
        final actionDirection = Directionality.of(context) == ui.TextDirection.ltr ? ui.TextDirection.rtl : ui.TextDirection.ltr;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (tree != null && snapshot.connectionState == ConnectionState.done) ...[
              Wrap(
                textDirection: actionDirection,
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(onPressed: _addContext, icon: const Icon(Icons.add), label: Text(_label(current == null ? 'newContext' : 'newSubcontext'))),
                  if (current != null) ...[
                    OutlinedButton.icon(onPressed: () => widget.onEditTemplate!(current.id, tree.path(current.id)), icon: const Icon(Icons.description_outlined), label: Text(_label('meetingTemplate'))),
                    OutlinedButton.icon(onPressed: () => _manageParticipants(current.id, tree.path(current.id)), icon: const Icon(Icons.people_outline), label: Text(_label('contextParticipants'))),
                  ],
                ],
              ),
              const SizedBox(height: 8),
            ],
            browser,
          ],
        );
      }
      return AlertDialog(
        title: Text(_label('chooseContext')),
        content: browser,
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(_label('close'))),
          FilledButton(onPressed: current == null ? null : () => Navigator.pop(context, current), child: Text(_label(selectLabel))),
        ],
      );
    },
  );
}

class _NewContextDialog extends StatefulWidget {
  const _NewContextDialog({required this.repository, required this.parentId});

  final MeetingsRepository repository;
  final int? parentId;

  @override
  State<_NewContextDialog> createState() => _NewContextDialogState();
}

class _NewContextDialogState extends State<_NewContextDialog> {
  final _name = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = _label('contextNameRequired'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final newContext = await widget.repository.createContext(name, parentId: widget.parentId);
      if (mounted) Navigator.pop(context, newContext);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_label(widget.parentId == null ? 'newContext' : 'newSubcontext')),
    content: SizedBox(
      width: 400,
      child: TextField(
        controller: _name,
        autofocus: true,
        enabled: !_saving,
        maxLength: 255,
        decoration: InputDecoration(labelText: _label('contextName'), errorText: _error, border: const OutlineInputBorder()),
        onSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_label('close'))),
      FilledButton(onPressed: _saving ? null : _save, child: Text(_label('save'))),
    ],
  );
}
