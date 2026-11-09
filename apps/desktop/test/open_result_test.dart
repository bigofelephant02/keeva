import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/contracts.dart';

void main() {
  test('file selection validates identity and leaves recovery to Rust', () {
    final value = VaultLocation.parse({
      'name': 'synthetic.kdbx',
      'selection': 'source',
      'recovery': 4,
    });
    expect(value, isNotNull);
    expect(value!.name, 'synthetic.kdbx');
    expect(value.selection, 'source');
    expect(VaultLocation.parse({'name': 'x', 'selection': ''}), isNull);
    expect(
      VaultLocation.parse({
        'name': 'x',
        'selection': 's',
        'readOnlyNotice': 7,
      }),
      isNull,
    );
  });
}
