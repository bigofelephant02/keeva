import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/open_result.dart';

void main() {
  test('typed open result validates required lifecycle fields', () {
    final value = BridgeOpenResult.parse({
      'name': 'synthetic.kdbx',
      'selection': 'source',
      'recovery': 0,
    });
    expect(value, isNotNull);
    expect(value!.name, 'synthetic.kdbx');
    expect(BridgeOpenResult.parse({'name': 'x', 'selection': 's'})!.recovery, 0);
    expect(
      BridgeOpenResult.parse({
        'name': 'x',
        'selection': 's',
        'recovery': 'bad',
      }),
      isNull,
    );
    expect(
      BridgeOpenResult.parse({
        'name': 'x',
        'selection': 's',
        'recovery': 0,
        'readOnlyNotice': 7,
      }),
      isNull,
    );
  });
}
