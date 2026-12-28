part of 'workspace_meetings_screen.dart';

class _MeetingNotesEditor extends StatelessWidget {
  const _MeetingNotesEditor({required this.editorState, required this.title, required this.metadata, required this.editable, required this.preview});

  final EditorState editorState;
  final String title;
  final Widget metadata;
  final bool editable;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final width = context.watch<DocumentAppearanceCubit>().state.width;
    final padding = preview ? const EdgeInsets.only(left: 16, right: 54) : EditorStyleCustomizer.documentPadding;
    return AppFlowyEditorPage(
      key: const ValueKey('meeting-notes-editor'),
      editorState: editorState,
      editable: editable,
      useViewInfoBloc: false,
      styleCustomizer: EditorStyleCustomizer(context: context, padding: padding, width: width, editorState: editorState),
      header: Center(
        child: Container(
          width: double.infinity,
          constraints: BoxConstraints(maxWidth: width),
          padding: padding + EdgeInsets.symmetric(horizontal: EditorStyleCustomizer.optionMenuWidth, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: preview ? 28 : 40, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 16),
              metadata,
              const SizedBox(height: 16),
              const Divider(height: 1),
            ],
          ),
        ),
      ),
      placeholderText: (_) => LocaleKeys.cardDetails_notesPlaceholder.tr(),
    );
  }
}
