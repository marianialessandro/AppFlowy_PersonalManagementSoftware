part of 'workspace_meetings_screen.dart';

class MeetingTemplateEditor extends StatefulWidget {
  const MeetingTemplateEditor({super.key, required this.repository, required this.contextId, required this.path, required this.onClose});

  final MeetingsRepository repository;
  final int contextId;
  final String path;
  final VoidCallback onClose;

  @override
  State<MeetingTemplateEditor> createState() => _MeetingTemplateEditorState();
}

class _MeetingTemplateEditorState extends State<MeetingTemplateEditor> {
  final _fields = const MeetingTemplate().fields.map((key, _) => MapEntry(key, TextEditingController()));
  final _notes = TextEditingController();
  bool _loading = true;
  bool _loaded = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final template = await widget.repository.contextTemplate(widget.contextId);
      if (!mounted) return;
      for (final field in template.fields.entries) {
        _fields[field.key]!.text = field.value;
      }
      _notes.text = template.notes;
      setState(() {
        _loaded = true;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _errorMessage(error);
      });
    }
  }

  Future<void> _save() async {
    if (_saving || !_loaded) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final template = MeetingTemplate(project: _fields['project']!.text.trim(), area: _fields['area']!.text.trim(), type: _fields['type']!.text.trim(), notes: _notes.text.trim());
      await widget.repository.saveContextTemplate(widget.contextId, template);
      if (mounted) widget.onClose();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: SettingsBody(
          title: _label('meetingTemplateTitle', args: [widget.path]),
          children: [
            if (_loading)
              const LinearProgressIndicator()
            else if (!_loaded)
              TextButton(onPressed: _load, child: Text(_label('refresh')))
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  for (final field in _fields.entries)
                    TextField(
                      controller: field.value,
                      enabled: !_saving,
                      maxLength: field.key == 'type' ? 100 : 255,
                      decoration: InputDecoration(labelText: _label(field.key), border: const UnderlineInputBorder(), counterText: ''),
                    ),
                  TextField(
                    controller: _notes,
                    enabled: !_saving,
                    minLines: 8,
                    maxLines: 18,
                    decoration: InputDecoration(labelText: _label('templateNotes'), border: const UnderlineInputBorder(), alignLabelWithHint: true, floatingLabelBehavior: FloatingLabelBehavior.always),
                  ),
                ],
              ),
          ],
        ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error case final error?)
              Semantics(liveRegion: true, child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              children: [
                TextButton(onPressed: _saving ? null : widget.onClose, child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
                FilledButton(onPressed: _loaded && !_saving ? _save : null, child: Text(_label('save'))),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}
