import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';

void main() {
  test('unlock state rejects malformed values', () {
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
