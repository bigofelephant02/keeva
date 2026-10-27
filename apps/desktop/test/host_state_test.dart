import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/host_state.dart';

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
    expect(BridgeHostState.parse({'generation': 1, 'sessions': [{}]}), isNull);
    expect(BridgeHostState.parse({'generation': 'bad', 'sessions': []}), isNull);
  });
}
