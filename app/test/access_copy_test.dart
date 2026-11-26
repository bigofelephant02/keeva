// 欢迎页与解锁页的提示文案，对齐 H5 access-view（docs/design/reference/keelune-review.html）。

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/session.dart';

void main() {
  test('打开失败的浮动提示与 H5 一致', () {
    expect(errorText(OpenErrorView.permissionDenied), '没有权限读取所选密码库。');
    expect(errorText(OpenErrorView.notKdbx), '所选文件不是可读取的密码库。');
    expect(errorText(OpenErrorView.corrupted), '所选文件不是可读取的密码库。');
    expect(errorText(OpenErrorView.tooLarge), '所选密码库超过可处理的大小。');
    expect(errorText(OpenErrorView.resourceLimit), '所选密码库超过可处理的大小。');
    expect(errorText(OpenErrorView.notFound), '找不到这个密码库文件。');
  });

  test('解锁字段错误与 H5 一致', () {
    expect(errorText(OpenErrorView.wrongPassword), '主密码不正确，请重试。');
    expect(errorText(OpenErrorView.emptyPassword), '请输入主密码。');
  });

  test('解锁时文件失效与密钥文件提示与 H5 一致', () {
    expect(kLostText, '当前密码库已无法访问。');
    expect(kKeyFileHint, '需要密钥文件的库暂不支持。');
  });
}
