import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';

void main() {
  test(
    'argument availability is checked again when a menu action executes',
    () async {
      final registry = ActionRegistry({});
      var editable = true;
      final ids = {'group'};
      final executed = <String>[];
      registry.registerArgument(
        groupEditorCommand,
        ArgumentBinding<GroupEditorRequest>(
          enabled: (request) => editable && ids.contains(request.id),
          execute: (request) => executed.add(request.id!),
        ),
      );
      const request = GroupEditorRequest(id: 'group');
      expect(registry.isArgumentEnabled(groupEditorCommand, request), isTrue);
      editable = false;
      await registry.invokeArgument(groupEditorCommand, request);
      editable = true;
      ids.clear();
      await registry.invokeArgument(groupEditorCommand, request);
      expect(executed, isEmpty);
      ids.add('group');
      await registry.invokeArgument(groupEditorCommand, request);
      expect(executed, ['group']);
    },
  );

  test(
    'unregistered argument commands do nothing and typed keys stay separate',
    () async {
      final registry = ActionRegistry({});
      const first = ArgumentCommand<String>('first');
      const second = ArgumentCommand<String>('second');
      final calls = <String>[];
      registry.registerArgument(
        first,
        ArgumentBinding<String>(enabled: (_) => true, execute: calls.add),
      );
      await registry.invokeArgument(second, 'ignored');
      await registry.invokeArgument(first, 'accepted');
      expect(calls, ['accepted']);
      expect(registry.isArgumentEnabled(second, 'ignored'), isFalse);
    },
  );
}
