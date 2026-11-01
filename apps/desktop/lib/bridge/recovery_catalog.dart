import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

const _platform = MethodChannel('dev.keeplune/core');
const _maximum = 0x7fffffffffffffff;
int _attempt = 0;
bool _positive(Object? value) => value is int && value > 0 && value <= _maximum;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新检查保留的修改');
PlatformException _unavailable() =>
    PlatformException(code: 'recovery_unavailable', message: '无法检查保留的修改，请重试');

/// Reads one Rust-authoritative catalog page; Native only supplies a bounded
/// locator list and directory lease. No decrypted draft is transported here.
Future<Map<String, dynamic>> readRecoveryCatalog({
  required String? selection,
  required int offset,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _stale();
  if (offset < 0 ||
      offset > 8192 ||
      (selection != null && (selection.isEmpty || selection.length > 128)) ||
      _attempt == _maximum)
    throw _unavailable();
  final attempt = 'recovery-catalog-${++_attempt}';
  var parsed = false;
  try {
    Map<String, dynamic>? scope;
    try {
      scope = await _platform.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCatalogScope',
        {'selection': selection, 'offset': offset, 'attempt': attempt},
      );
    } catch (_) {
      if (!isCurrent()) throw _stale();
      throw _unavailable();
    }
    if (!isCurrent()) throw _stale();
    if (scope == null ||
        !_positive(scope['host']) ||
        !_positive(scope['registration']) ||
        scope['offset'] != offset ||
        scope['selection'] != selection ||
        scope['ticket'] != attempt)
      throw _unavailable();
    final host = scope['host'] as int,
        registration = scope['registration'] as int;
    frb.BridgeRecoveryCatalogPage page;
    try {
      page = await frb.queryRecoveryCatalog(
        hostHandle: BigInt.from(host),
        registration: BigInt.from(registration),
      );
    } on frb.BridgeRecoveryCatalogError catch (error) {
      if (!isCurrent()) throw _stale();
      throw switch (error) {
        frb.BridgeRecoveryCatalogError.invalidHandle ||
        frb.BridgeRecoveryCatalogError.staleEpoch => _stale(),
        _ => _unavailable(),
      };
    } catch (_) {
      if (!isCurrent()) throw _stale();
      throw _unavailable();
    }
    if (!isCurrent()) throw _stale();
    final next = page.nextOffset;
    if (page.host != BigInt.from(host) ||
        page.registration != BigInt.from(registration) ||
        page.generation < BigInt.zero ||
        page.generation > BigInt.from(_maximum) ||
        page.offset != BigInt.from(offset) ||
        page.items.length > 20 ||
        (next != null &&
            (next <= BigInt.from(offset) || next > BigInt.from(8192))))
      throw _unavailable();
    final ids = <String>{};
    final items = <Map<String, dynamic>>[];
    for (final item in page.items) {
      if (item.sourceId.length != 32 ||
          item.name.isEmpty ||
          utf8.encode(item.name).length > 255 ||
          item.name == '.' ||
          item.name == '..' ||
          item.name.runes.any(
            (c) => c < 32 || (c >= 127 && c <= 159) || c == 47 || c == 92,
          ))
        throw _unavailable();
      final id = base64Encode(item.sourceId);
      if (!ids.add(id)) throw _unavailable();
      items.add({'id': id, 'name': item.name, 'unavailable': item.unavailable});
    }
    parsed = true;
    return {'items': items, 'next': next?.toInt()};
  } finally {
    var accepted = false;
    PlatformException? endFailure;
    try {
      accepted =
          await _platform.invokeMethod<bool>('endRecoveryCatalogScope', {
            'attempt': attempt,
          }) ==
          true;
    } on PlatformException catch (error) {
      if (error.code == 'resource_limit') endFailure = error;
    } catch (_) {
      // Exact attempt cleanup is idempotent after lock/source reset.
    }
    // Successful projection requires Native's final Core/source handoff proof.
    // Failed queries keep their original error; cleanup is still exact-attempt.
    if (parsed) {
      if (!isCurrent()) throw _stale();
      if (endFailure != null) throw endFailure;
      if (!accepted) throw _stale();
    }
  }
}
