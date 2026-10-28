import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';

void main() {
  test('typed editing and unlock states reject malformed values', () {
    expect(
      BridgeEditingState.parse({'dirty': true, 'authorized': false}),
      isA<BridgeEditingState>().having((s) => s.dirty, 'dirty', true),
    );
    expect(BridgeEditingState.parse({'dirty': true}), isNull);
    expect(
      BridgeUnlockState.parse({
        'host': 3,
        'handle': 1,
        'epoch': 2,
        'editable': true,
        'selection': 'synthetic',
      }),
      isA<BridgeUnlockState>().having((s) => s.epoch, 'epoch', 2),
    );
    expect(BridgeUnlockState.parse({'handle': 1}), isNull);
    expect(
      BridgeUnlockState.parse({
        'host': 0,
        'handle': 1,
        'epoch': 2,
        'editable': true,
        'selection': 'synthetic',
      }),
      isNull,
    );
  });
}
