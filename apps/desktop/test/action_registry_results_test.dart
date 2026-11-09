import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';

bool _enabled() => true;
void _execute() {}
CommandResult _cancel() => const CommandResult.cancelled();
void main() {
  test('invoking a command preserves an unimplemented capability error', () async {
    final unavailable = UnimplementedError('Synthetic capability');
    final registry = ActionRegistry({
      AppCommand.open: CommandBinding(
        enabled: _enabled,
        execute: () => throw unavailable,
      ),
    }, onResult: (_) => fail('missing capability must not publish a normal result'));
    const argument = ArgumentCommand<int>('synthetic');
    registry.registerArgument(argument, ArgumentBinding(
      enabled: (_) => true,
      execute: (_) => throw unavailable,
    ));

    await expectLater(registry.invoke(AppCommand.open), throwsA(same(unavailable)));
    await expectLater(registry.invokeArgument(argument, 1), throwsA(same(unavailable)));
  });

  test('a guarded window binding keeps its availability and result', () async {
    var windowCurrent = true, paneCurrent = true;
    final window = CommandBinding.withResult(
      enabled: () => windowCurrent,
      execute: _cancel,
    );
    final registry = ActionRegistry({
      AppCommand.open: window.guardedBy(() => paneCurrent),
    });
    expect((await registry.invoke(AppCommand.open)).disposition, CommandDisposition.cancelled);
    paneCurrent = false;
    expect((await registry.invoke(AppCommand.open)).disposition, CommandDisposition.disabled);
    paneCurrent = true;
    windowCurrent = false;
    expect((await registry.invoke(AppCommand.open)).disposition, CommandDisposition.disabled);
  });

  test(
    'existing and result-bearing bindings remain const constructible',
    () async {
      const old = CommandBinding(enabled: _enabled, execute: _execute);
      const result = CommandBinding.withResult(
        enabled: _enabled,
        execute: _cancel,
      );
      final registry = ActionRegistry({
        AppCommand.save: old,
        AppCommand.open: result,
      });
      expect(
        (await registry.invoke(AppCommand.save)).disposition,
        CommandDisposition.handled,
      );
      expect(
        (await registry.invoke(AppCommand.open)).disposition,
        CommandDisposition.cancelled,
      );
    },
  );
  test(
    'void bindings report handled rather than claiming durable completion',
    () async {
      final results = <CommandResult>[];
      final registry = ActionRegistry({
        AppCommand.save: CommandBinding(enabled: () => true, execute: () {}),
      }, onResult: results.add);
      final result = await registry.invoke(AppCommand.save);
      expect(result.disposition, CommandDisposition.handled);
      expect(result.failure, isNull);
      expect(results.single, same(result));
      expect(
        (await registry.invoke(AppCommand.open)).disposition,
        CommandDisposition.disabled,
      );
    },
  );
  test(
    'result-bearing handlers preserve explicit completion and cancellation',
    () async {
      final registry = ActionRegistry({
        AppCommand.open: CommandBinding.withResult(
          enabled: () => true,
          execute: () async => const CommandResult.cancelled(),
        ),
        AppCommand.save: CommandBinding.withResult(
          enabled: () => true,
          execute: () => const CommandResult.completed(),
        ),
      });
      expect(
        (await registry.invoke(AppCommand.open)).disposition,
        CommandDisposition.cancelled,
      );
      expect(
        (await registry.invoke(AppCommand.save)).disposition,
        CommandDisposition.completed,
      );
      const argument = ArgumentCommand<int>('count');
      registry.registerArgument(
        argument,
        ArgumentBinding<int>.withResult(
          enabled: (n) => n > 0,
          execute: (n) => const CommandResult.cancelled(),
        ),
      );
      expect(
        (await registry.invokeArgument(argument, 1)).disposition,
        CommandDisposition.cancelled,
      );
      expect(
        (await registry.invokeArgument(argument, 0)).disposition,
        CommandDisposition.disabled,
      );
    },
  );
  test(
    'availability failures are disabled in builds and sanitized at execution',
    () async {
      var executed = 0;
      final results = <CommandResult>[];
      final registry = ActionRegistry({
        AppCommand.save: CommandBinding(
          enabled: () => throw StateError('synthetic private diagnostic'),
          execute: () {
            executed++;
          },
        ),
      }, onResult: results.add);
      expect(registry.isEnabled(AppCommand.save), isFalse);
      expect(results, isEmpty);
      final failure = await registry.invoke(AppCommand.save);
      expect(failure.disposition, CommandDisposition.failed);
      expect(failure.failure, CommandFailure.unavailable);
      expect(executed, 0);
      const argument = ArgumentCommand<String>('argument');
      registry.registerArgument(
        argument,
        ArgumentBinding<String>(
          enabled: (_) => throw StateError('synthetic private argument'),
          execute: (_) {},
        ),
      );
      expect(registry.isArgumentEnabled(argument, 'synthetic'), isFalse);
      expect(
        (await registry.invokeArgument(argument, 'synthetic')).failure,
        CommandFailure.unavailable,
      );
    },
  );
  test('sync and async execution errors share fixed failure without exception payload', () async {
    final registry = ActionRegistry({
      AppCommand.open: CommandBinding(
        enabled: () => true,
        execute: () => throw PlatformException(
          code: 'synthetic',
          message: 'private diagnostic',
          details: {'secret': 'synthetic'},
        ),
      ),
      AppCommand.save: CommandBinding(
        enabled: () => true,
        execute: () async {
          throw StateError('private async diagnostic');
        },
      ),
    });
    for (final command in [AppCommand.open, AppCommand.save]) {
      final result = await registry.invoke(command);
      expect(result.disposition, CommandDisposition.failed);
      expect(result.failure, CommandFailure.operationFailed);
    }
    const argument = ArgumentCommand<String>('argument');
    registry.registerArgument(
      argument,
      ArgumentBinding<String>(
        enabled: (_) => true,
        execute: (_) async {
          throw StateError('private argument diagnostic');
        },
      ),
    );
    expect(
      (await registry.invokeArgument(argument, 'synthetic')).failure,
      CommandFailure.operationFailed,
    );
  });
  test('window replacement suppresses late failures and completions for both command kinds', () async {
    for (final argument in [false, true]) {
      for (final failed in [false, true]) {
        var context = 0;
        final pending = Completer<void>();
        final results = <CommandResult>[];
        final registry = ActionRegistry(
          {
            AppCommand.save: CommandBinding(
              enabled: () => true,
              execute: () => pending.future,
            ),
          },
          captureContext: () => context,
          isContextCurrent: (stamp) => stamp == context,
          onResult: results.add,
        );
        const key = ArgumentCommand<String>('argument');
        registry.registerArgument(
          key,
          ArgumentBinding<String>(
            enabled: (_) => true,
            execute: (_) => pending.future,
          ),
        );
        final result = argument
            ? registry.invokeArgument(key, 'synthetic')
            : registry.invoke(AppCommand.save);
        context++;
        if (failed)
          pending.completeError(StateError('private late diagnostic'));
        else
          pending.complete();
        expect(
          (await result).disposition,
          failed ? CommandDisposition.failed : CommandDisposition.handled,
        );
        expect(results, isEmpty);
        expect(
          (await registry.invoke(AppCommand.open)).disposition,
          CommandDisposition.disabled,
        );
        expect(results.length, 1);
      }
    }
  });
  test(
    'stamp and feedback failures cannot leak asynchronous menu exceptions',
    () async {
      final noCapture = ActionRegistry(
        {
          AppCommand.save: CommandBinding(
            enabled: () => true,
            execute: () {
              fail('must not execute without a valid presentation context');
            },
          ),
        },
        captureContext: () => throw StateError('private stamp diagnostic'),
        onResult: (_) {
          fail('must not publish without a stamp');
        },
      );
      expect(
        (await noCapture.invoke(AppCommand.save)).failure,
        CommandFailure.unavailable,
      );
      for (final checkerThrows in [false, true]) {
        final registry = ActionRegistry(
          {
            AppCommand.save: CommandBinding(
              enabled: () => true,
              execute: () {},
            ),
          },
          captureContext: () => 0,
          isContextCurrent: (_) {
            if (checkerThrows) throw StateError('private checker diagnostic');
            return true;
          },
          onResult: (_) => throw StateError('private sink diagnostic'),
        );
        expect(
          (await registry.invoke(AppCommand.save)).disposition,
          CommandDisposition.handled,
        );
      }
    },
  );
}
