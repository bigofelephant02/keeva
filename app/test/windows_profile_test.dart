import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_errors.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/src/rust/api/session_views.dart';

void main() {
  test('桌面展示维度不代表浏览器自动填充已接通', () {
    for (final platform in TargetPlatform.values) {
      expect(hasSystemMenuBar(platform), platform == TargetPlatform.macOS);
      expect(
        supportsBrowserAutofill(platform),
        platform == TargetPlatform.macOS,
      );
      expect(
        supportsSystemAutofillSettings(platform),
        platform == TargetPlatform.macOS || platform == TargetPlatform.android,
      );
    }
    expect(usesDesktopWindows(TargetPlatform.windows), isTrue);
    expect(usesDesktopWindows(TargetPlatform.linux), isTrue);
  });

  test('Windows 错误回执只接受白名单域与有符号整数码', () {
    for (final name in ['win32', 'h_result', 'hresult']) {
      final error = systemErrorView({'domain': name, 'code': -2147024891});
      expect(
        error?.domain,
        name == 'win32'
            ? SystemErrorDomainView.win32
            : SystemErrorDomainView.hResult,
      );
      expect(error?.code, -2147024891);
    }
    for (final details in [
      {'domain': 'h_result', 'code': 0x80000000},
      {'domain': 'win32', 'code': -0x80000001},
      {'domain': 'unknown', 'code': 5},
      {'domain': 'win32', 'code': '5'},
    ]) {
      expect(systemErrorView(details), isNull);
    }
  });
}
