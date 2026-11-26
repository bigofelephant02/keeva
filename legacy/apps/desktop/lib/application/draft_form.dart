import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../entry_templates.dart';
import 'draft_history.dart';

/// Window-local form metadata. Rust remains the owner of persisted vault state.
class DraftForm {
  DraftForm({
    List<DraftFieldState> fields = const [],
    this.group,
    this.initialGroup,
    this.template = EntryTemplate.login,
    List<String> tags = const [],
    List<String> initialTags = const [],
    this.error,
  }) : fields = List.unmodifiable(fields),
       tags = List.unmodifiable(tags),
       initialTags = List.unmodifiable(initialTags);

  final List<DraftFieldState> fields;
  WorkspaceDraft get snapshot => WorkspaceDraft(
    fields: fields,
    group: group,
    template: template,
    tags: tags,
  );

  final String? group, initialGroup, error;
  final EntryTemplate template;
  final List<String> tags, initialTags;

  DraftForm copyWith({
    List<DraftFieldState>? fields,
    String? Function()? group,
    String? Function()? initialGroup,
    EntryTemplate? template,
    List<String>? tags,
    List<String>? initialTags,
    String? Function()? error,
  }) => DraftForm(
    fields: fields ?? this.fields,
    group: group == null ? this.group : group(),
    initialGroup: initialGroup == null ? this.initialGroup : initialGroup(),
    template: template ?? this.template,
    tags: tags ?? this.tags,
    initialTags: initialTags ?? this.initialTags,
    error: error == null ? this.error : error(),
  );
}

final draftFormProvider = NotifierProvider<DraftFormController, DraftForm>(
  DraftFormController.new,
);

class DraftFormController extends Notifier<DraftForm> {
  @override
  DraftForm build() => DraftForm();

  void clear() => state = DraftForm();

  void update({
    List<DraftFieldState>? fields,
    String? Function()? group,
    String? Function()? initialGroup,
    EntryTemplate? template,
    List<String>? tags,
    List<String>? initialTags,
    String? Function()? error,
  }) {
    state = state.copyWith(
      fields: fields,
      group: group,
      initialGroup: initialGroup,
      template: template,
      tags: tags,
      initialTags: initialTags,
      error: error,
    );
  }
}
