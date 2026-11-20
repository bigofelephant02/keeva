import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/protected_clipboard.dart';

import 'editing_test.dart' show SyntheticCore, prepare, startEdit;
import 'synthetic_macos_host.dart';


class Transport implements BinaryMessenger {
  final Future<ByteData?> Function(String, ByteData?) reply;
  final forwarded = <String>[];
  final handlers = <String, MessageHandler?>{};
  Transport(this.reply);
  @override
  Future<ByteData?> send(String name, ByteData? data) {
    forwarded.add(name);
    return reply(name, data);
  }

  @override
  void setMessageHandler(String name, MessageHandler? handler) {
    handlers[name] = handler;
  }

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {
    callback?.call(data);
  }
}

class ContextCore extends SyntheticCore {
  @override
  Future<Object?> handle(MethodCall call) async =>
      call.method == 'clipboardContext'
      ? 'synthetic-context'
      : super.handle(call);
}

Future<void> editingCommand(String action, String context) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('editingCommand', {
              'action': action,
              'context': context,
            }),
          ),
          (_) {},
        );
void main() {
  test('clearing the platform clipboard revokes a pending field copy', () async {
    const codec = StandardMethodCodec();
    final calls = <String>[];
    final channel = MethodChannel(
      'platform-clipboard',
      codec,
      Transport((_, data) async {
        final method = codec.decodeMethodCall(data!).method;
        calls.add(method);
        if (method == 'clipboardContext') return codec.encodeSuccessEnvelope('context');
        if (method == 'clipboardNoticeSeconds') return codec.encodeSuccessEnvelope(null);
        return codec.encodeSuccessEnvelope(true);
      }),
    );
    final relay = ClipboardRelay(channel);
    final readStarted = Completer<void>();
    final fieldReady = Completer<void>();
    final pending = relay.withCopyAuthority((current) async {
      readStarted.complete();
      await fieldReady.future;
      return current() && await relay.copy('stale');
    });
    await readStarted.future;
    await relay.clearOwned();
    fieldReady.complete();
    expect(await pending, isNull);
    expect(calls, ['clipboardContext', 'clearSensitiveClipboard']);

    await relay.refresh();
    expect(await relay.copy('new'), isTrue);
    expect(calls, [
      'clipboardContext',
      'clearSensitiveClipboard',
      'clipboardContext',
      'copyText',
      'clipboardNoticeSeconds',
    ]);
    expect(relay.notice.value, isNull);
  });

  test('a missing native revocation method fails explicitly', () async {
    final channel = MethodChannel(
      'missing-revocation',
      const StandardMethodCodec(),
      Transport((_, __) async => null),
    );
    final relay = ClipboardRelay(channel);
    final previous = relay.revision;
    await expectLater(relay.clearOwned(), throwsA(isA<UnimplementedError>()));
    expect(relay.revision, previous + 1);
  });

  test('failed clipboard withdrawal revokes the pending copy and can be retried', () async {
    const codec = StandardMethodCodec();
    var clears = 0;
    final transport = Transport((_, data) async {
      final method = codec.decodeMethodCall(data!).method;
      if (method == 'clipboardContext') return codec.encodeSuccessEnvelope('context');
      expect(method, 'clearSensitiveClipboard');
      if (++clears == 1) {
        return codec.encodeErrorEnvelope(code: 'clipboard_unavailable');
      }
      return codec.encodeSuccessEnvelope(true);
    });
    final relay = ClipboardRelay(MethodChannel('clipboard-retry', codec, transport));
    final readStarted = Completer<void>();
    final fieldReady = Completer<void>();
    final pending = relay.withCopyAuthority((current) async {
      readStarted.complete();
      await fieldReady.future;
      return current() && await relay.copy('synthetic');
    });
    await readStarted.future;
    await expectLater(relay.clearOwned(), throwsA(isA<PlatformException>()));
    fieldReady.complete();
    expect(await pending, isNull);
    await relay.clearOwned();
    expect(clears, 2);
  });

  test('the native clipboard refuses unsuccessful replies and reports a missing transport', () async {
    const codec = StandardMethodCodec();
    ByteData? reply = codec.encodeSuccessEnvelope(false);
    final access = ClipboardRelay(
      MethodChannel('document-clipboard', codec, Transport((_, data) async {
        if (codec.decodeMethodCall(data!).method == 'clipboardContext') {
          return codec.encodeSuccessEnvelope('context');
        }
        return reply;
      })),
    );
    await access.refresh();

    expect(await access.copy('synthetic'), isFalse);
    reply = codec.encodeSuccessEnvelope(null);
    expect(await access.copy('synthetic'), isFalse);
    reply = null;
    await expectLater(access.copy('synthetic'), throwsA(isA<UnimplementedError>()));
  });

  test('time-bounded copy forwards one window and refuses expired or incomplete bounds', () async {
    const codec = StandardMethodCodec();
    final writes = <Map>[];
    final relay = ClipboardRelay(
      MethodChannel(
        'bounded',
        codec,
        Transport((_, data) async {
          final call = codec.decodeMethodCall(data!);
          if (call.method == 'clipboardNoticeSeconds') {
            return codec.encodeSuccessEnvelope(null);
          }
          if (call.method == 'clipboardContext')
            return codec.encodeSuccessEnvelope('context');
          expect(call.method, 'copyText');
          writes.add(Map.from(call.arguments as Map));
          return codec.encodeSuccessEnvelope(true);
        }),
      ),
    );
    await relay.refresh();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    expect(
      await relay.copy(
        'synthetic',
        notBeforeUnixSeconds: now - 10,
        notAfterUnixSeconds: now + 20,
      ),
      true,
    );
    expect(writes.single, {
      'context': 'context',
      'text': 'synthetic',
      'notBeforeUnixSeconds': now - 10,
      'notAfterUnixSeconds': now + 20,
    });
    expect(
      await relay.copy(
        'synthetic',
        notBeforeUnixSeconds: now - 10,
        notAfterUnixSeconds: now,
      ),
      false,
    );
    expect(
      await relay.copy(
        'synthetic',
        notBeforeUnixSeconds: now + 10,
        notAfterUnixSeconds: now + 20,
      ),
      false,
    );
    expect(await relay.copy('synthetic', notAfterUnixSeconds: now + 20), false);
    expect(writes.length, 1);
  });

  test('all JSON clipboard writes are redirected while reads and other channels stay unchanged', () async {
    const codec = JSONMethodCodec();
    final copies = <String>[];
    final delegate = Transport((_, data) async => data);
    var copied = true;
    final policy = ClipboardPolicyMessenger(delegate, (text) async {
      copies.add(text);
      return copied;
    });
    final channel = MethodChannel('flutter/platform', codec, policy);
    await channel.invokeMethod<void>('Clipboard.setData', {
      'text': 'synthetic copy',
    });
    expect(copies, ['synthetic copy']);
    expect(delegate.forwarded, isEmpty);
    final read = codec.encodeMethodCall(
      const MethodCall('Clipboard.getData', 'text/plain'),
    );
    expect(await policy.send('flutter/platform', read), same(read));
    final other = codec.encodeMethodCall(const MethodCall('Other.action'));
    expect(await policy.send('other/channel', other), same(other));
    policy.setMessageHandler('incoming', null);
    expect(delegate.handlers.containsKey('incoming'), true);
    await expectLater(
      channel.invokeMethod<void>('Clipboard.setData', {'text': 7}),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'clipboard_invalid')),
    );
    expect(copies.length, 1);
    copied = false;
    await expectLater(
      channel.invokeMethod<void>('Clipboard.setData', {'text': 'synthetic rejected copy'}),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'clipboard_unavailable')),
    );
    expect(delegate.forwarded, ['flutter/platform', 'other/channel']);
  });
  test('missing context provider revokes the previously borrowed context', () async {
    const codec = StandardMethodCodec();
    var registered = true;
    final relay = ClipboardRelay(MethodChannel(
      'owned',
      codec,
      Transport((_, data) async {
        expect(codec.decodeMethodCall(data!).method, 'clipboardContext');
        return registered ? codec.encodeSuccessEnvelope('old-context') : null;
      }),
    ));
    await relay.refresh();
    expect(relay.accepts('old-context'), isTrue);

    registered = false;
    await relay.refresh();
    expect(relay.accepts('old-context'), isFalse);
    await expectLater(relay.copy('synthetic'), throwsA(isA<UnimplementedError>()));
  });

  test('late context reply after invalidation cannot enable copying', () async {
    const codec = StandardMethodCodec();
    final pending = Completer<ByteData?>();
    var writes = 0, failures = 0, delay = true;
    final relay =
        ClipboardRelay(
            MethodChannel(
              'owned',
              codec,
              Transport((_, data) async {
                final call = codec.decodeMethodCall(data!);
                if (call.method == 'clipboardNoticeSeconds') {
                  return codec.encodeSuccessEnvelope(null);
                }
                if (call.method == 'clipboardContext')
                  return delay
                      ? pending.future
                      : codec.encodeSuccessEnvelope('new-context');
                expect(call.method, 'copyText');
                writes++;
                expect((call.arguments as Map)['context'], 'new-context');
                return codec.encodeSuccessEnvelope(true);
              }),
            ),
          )
          ..onFailure = () {
            failures++;
          };
    final first = relay.refresh();
    relay.invalidate();
    pending.complete(codec.encodeSuccessEnvelope('old-context'));
    await first;
    await relay.copy('synthetic');
    expect(writes, 0);
    expect(failures, 1);
    delay = false;
    await relay.refresh();
    await relay.copy('synthetic');
    expect(writes, 1);
    expect(failures, 1);
  });
  test(
    'copy captures its context and suppresses late failure after lock',
    () async {
      const codec = StandardMethodCodec();
      final pending = Completer<ByteData?>();
      var failures = 0;
      final relay =
          ClipboardRelay(
              MethodChannel(
                'owned',
                codec,
                Transport((_, data) async {
                  final call = codec.decodeMethodCall(data!);
                  if (call.method == 'clipboardContext')
                    return codec.encodeSuccessEnvelope('captured-context');
                  expect(
                    (call.arguments as Map)['context'],
                    'captured-context',
                  );
                  return pending.future;
                }),
              ),
            )
            ..onFailure = () {
              failures++;
            };
      await relay.refresh();
      final copy = relay.copy('synthetic');
      relay.invalidate();
      pending.complete(codec.encodeSuccessEnvelope(false));
      await copy;
      expect(failures, 0);
    },
  );
  test('UTF8 limits reject oversized text before Native transport and do not fall back', () async {
    const codec = StandardMethodCodec();
    var writes = 0, failures = 0;
    final relay =
        ClipboardRelay(
            MethodChannel(
              'owned',
              codec,
              Transport((_, data) async {
                final call = codec.decodeMethodCall(data!);
                if (call.method == 'clipboardContext')
                  return codec.encodeSuccessEnvelope('context');
                writes++;
                return codec.encodeSuccessEnvelope(false);
              }),
            ),
          )
          ..onFailure = () {
            failures++;
          };
    await relay.refresh();
    await relay.copy(List.filled(400000, '合').join());
    await relay.copy(List.filled(1024 * 1024 + 1, 's').join());
    expect(writes, 0);
    expect(failures, 2);
    await relay.copy('synthetic');
    expect(writes, 1);
    expect(failures, 3);
  });
  testWidgets(
    'field editors disable correction, smart punctuation, spelling and input learning hints',
    (tester) async {
      await prepare(tester, SyntheticCore());
      await startEdit(tester);
      final field = tester.widget<TextField>(
        find.byKey(const Key('workspace-Title')),
      );
      expect(field.autofillHints, isNull);
      final client = tester.testTextInput.log.lastWhere(
        (call) => call.method == 'TextInput.setClient',
      );
      final config = (client.arguments as List)[1] as Map;
      expect(config['autofill'], isNull);
      expect(field.autocorrect, false);
      expect(field.enableSuggestions, false);
      expect(field.enableIMEPersonalizedLearning, false);
      expect(field.smartQuotesType, SmartQuotesType.disabled);
      expect(field.smartDashesType, SmartDashesType.disabled);
      expect(field.spellCheckConfiguration?.spellCheckEnabled, false);
    },
  );
  testWidgets(
    'Native select all copy and cut invoke the focused Flutter editor with the current context',
    (tester) async {
      await prepare(tester, ContextCore());
      await startEdit(tester, field: 'Password');
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-Password')));
      await tester.pump();
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData')
              copied = (call.arguments as Map)['text'] as String;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await editingCommand('selectAll', 'synthetic-context');
      await tester.pump();
      final field = tester.widget<TextField>(
        find.byKey(const Key('workspace-Password')),
      );
      expect(
        field.controller!.selection.textInside(field.controller!.text),
        'synthetic-change',
      );
      await editingCommand('copy', 'stale-context');
      await tester.pump();
      expect(copied, isNull);
      await editingCommand('copy', 'synthetic-context');
      await tester.pump();
      expect(copied, 'synthetic-change');
      copied = null;
      await tester.tap(find.byTooltip('隐藏密码'));
      await tester.pump();
      await editingCommand('copy', 'synthetic-context');
      await tester.pump();
      expect(copied, isNull);
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-Password')));
      await tester.pump();
      await editingCommand('selectAll', 'synthetic-context');
      await tester.pump();
      await editingCommand('cut', 'synthetic-context');
      await tester.pump();
      expect(copied, 'synthetic-change');
      expect(field.controller!.text, isEmpty);
    },
  );
}
