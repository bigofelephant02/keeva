import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/host_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;

void main() {
  test('typed host snapshot validates lifecycle fields', () {
    final state = BridgeHostState.parse({
      'generation': 7,
      'sessions': [
        {'handle': 1, 'epoch': 2, 'unlocked': true},
      ],
    });
    expect(state, isNotNull);
    expect(state!.contains(handle: 1, epoch: 2), isTrue);
    expect(state.contains(handle: 1, epoch: 3), isFalse);
    expect(
      BridgeHostState.parse({
        'generation': 1,
        'sessions': [{}],
      }),
      isNull,
    );
    expect(
      BridgeHostState.parse({'generation': 'bad', 'sessions': []}),
      isNull,
    );
  });

  test('FRB host snapshot checks the exact unlocked session epoch', () {
    final state = frb.BridgeHostState(
      generation: BigInt.from(7),
      sessions: [
        frb.BridgeHostSession(
          handle: BigInt.from(9),
          epoch: BigInt.from(12),
          unlocked: true,
        ),
      ],
    );
    expect(BridgeHostState.containsTyped(state, handle: 9, epoch: 12), isTrue);
    expect(BridgeHostState.containsTyped(state, handle: 9, epoch: 13), isFalse);
    expect(BridgeHostState.containsTyped(state, handle: 8, epoch: 12), isFalse);
    final locked = frb.BridgeHostState(
      generation: BigInt.from(8),
      sessions: [
        frb.BridgeHostSession(
          handle: BigInt.from(9),
          epoch: BigInt.from(12),
          unlocked: false,
        ),
      ],
    );
    expect(
      BridgeHostState.containsTyped(locked, handle: 9, epoch: 12),
      isFalse,
    );
  });
}
