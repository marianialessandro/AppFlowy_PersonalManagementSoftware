part of 'workspace_meetings_screen.dart';

class _MeetingParticipantPicker extends StatefulWidget {
  const _MeetingParticipantPicker({required this.repository, required this.selected, this.title, this.onApply});

  final MeetingsRepository repository;
  final List<MeetingParticipant> selected;
  final String? title;
  final Future<void> Function(List<MeetingParticipant>)? onApply;

  @override
  State<_MeetingParticipantPicker> createState() => _MeetingParticipantPickerState();
}

class _MeetingParticipantPickerState extends State<_MeetingParticipantPicker> {
  final _search = TextEditingController();
  late final _selected = {for (final person in widget.selected) person.id: person};
  late var _participants = widget.repository.participants();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _search.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final person = await widget.repository.createParticipant(name);
      if (!mounted) return;
      setState(() {
        _selected[person.id] = person;
        _search.clear();
        _participants = widget.repository.participants();
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(error);
        _busy = false;
      });
    }
  }

  Future<void> _apply() async {
    final selected = _selected.values.toList();
    final onApply = widget.onApply;
    if (onApply == null) {
      Navigator.pop(context, selected);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await onApply(selected);
      if (mounted) Navigator.pop(context, selected);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.title ?? _label('chooseParticipants')),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: _busy || _search.text.trim().isEmpty ? null : _add,
                icon: const Icon(Icons.person_add_alt_1, size: 18),
                label: Text(_label('newParticipant')),
              ),
            ),
            TextField(
              controller: _search,
              autofocus: true,
              enabled: !_busy,
              maxLength: 255,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(labelText: _label('participantSearch'), errorText: _error, counterText: ''),
            ),
            SizedBox(
              height: 260,
              child: FutureBuilder(
                future: _participants,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(child: TextButton(onPressed: () => setState(() => _participants = widget.repository.participants()), child: Text(_label('refresh'))));
                  }
                  final people = snapshot.data;
                  if (people == null) return const Center(child: CircularProgressIndicator());
                  final query = _search.text.trim().toLowerCase();
                  final matches = people.where((person) => person.name.toLowerCase().contains(query)).toList();
                  if (matches.isEmpty) return Center(child: Text(_label('noParticipants')));
                  return ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final person = matches[index];
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(person.name),
                        value: _selected.containsKey(person.id),
                        onChanged: _busy ? null : (checked) => setState(() {
                          if (checked == true) {
                            _selected[person.id] = person;
                          } else {
                            _selected.remove(person.id);
                          }
                        }),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(_label('close'))),
        FilledButton(onPressed: _busy ? null : _apply, child: Text(_label('applyParticipants'))),
      ],
    ),
  );
}
