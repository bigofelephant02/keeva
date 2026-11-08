import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/bridge/editing_state.dart';

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: true,
  selection: 'synthetic-source',
);

void main() {
  test('late unlock cannot publish after a lock operation supersedes it', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider.notifier);
    final unlocking = controller.advance();
    controller.clearSession(revokePending: true);
    expect(controller.publish(session, operation: unlocking), isFalse);
    expect(container.read(windowSessionProvider).session, isNull);
    final reopening = controller.advance();
    expect(controller.publish(session, operation: reopening), isTrue);
    expect(controller.publish(session, operation: unlocking), isFalse);
  });

  test('retirement publishes a single state without the old session', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider.notifier);
    final operation = controller.advance();
    controller.publish(session, operation: operation);
    final updates = <WindowSession>[];
    container.listen(windowSessionProvider, (_, value) => updates.add(value));

    controller.clearSession(revokePending: true);
    expect(updates.single.operation, operation + 1);
    expect(updates.single.session, isNull);
    expect(updates.single.arguments, isNull);
  });

  test('transport identity is stable during operations and immutable', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider.notifier);
    controller.publish(session, operation: controller.advance());
    final captured = container.read(windowSessionProvider).arguments!;
    controller.advance();
    expect(
      identical(captured, container.read(windowSessionProvider).arguments),
      isTrue,
    );
    expect(() => captured['epoch'] = 9, throwsUnsupportedError);
    controller.clearSession();
    expect(container.read(windowSessionProvider).arguments, isNull);
    controller.publish(session, operation: controller.advance());
    expect(
      identical(captured, container.read(windowSessionProvider).arguments),
      isFalse,
    );
  });

  test('window scope does not share its session or operation counter', () {
    final first = ProviderContainer.test();
    final second = ProviderContainer.test();
    final controller = first.read(windowSessionProvider.notifier);
    controller.publish(session, operation: controller.advance());
    expect(second.read(windowSessionProvider).session, isNull);
    expect(second.read(windowSessionProvider).operation, 0);
  });
}
