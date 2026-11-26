import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// A local, stable identity mark. No network requests or persisted UI state.
class EntryAvatar extends StatelessWidget {
  const EntryAvatar({
    super.key,
    required this.title,
    this.bytes,
    this.entryId,
    this.size = 36,
    this.entryType,
    this.iconIndex,
    this.username,
  });
  final String title;
  final String? entryId;
  final Uint8List? bytes;
  final double size;
  final String? entryType, username;
  final int? iconIndex;

  KEntryGlyph get _glyph {
    // Existing metadata and standard KDBX indices are presentation inputs only.
    return switch (entryType) {
      'login' => KEntryGlyph.login,
      'bankCard' => KEntryGlyph.card,
      'identity' => KEntryGlyph.identity,
      'secureNote' => KEntryGlyph.note,
      'server' => KEntryGlyph.server,
      _ => switch (iconIndex) {
        0 => KEntryGlyph.login,
        1 || 8 || 16 || 35 => KEntryGlyph.network,
        3 || 29 || 30 => KEntryGlyph.server,
        7 || 10 || 22 || 28 || 41 || 44 || 52 || 56 || 57 => KEntryGlyph.note,
        67 => KEntryGlyph.license,
        9 => KEntryGlyph.identity,
        37 || 66 => KEntryGlyph.card,
        _ => KEntryGlyph.generic,
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final fallback = KEntryIcon(
      size: size,
      glyph: _glyph,
      identity: entryId ?? title,
    );
    final image = bytes;
    if (image == null || image.isEmpty) return fallback;
    return Image.memory(
      image,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
      frameBuilder: (_, child, frame, _) => frame == null
          ? fallback
          : KEntryIcon(size: size, glyph: _glyph, image: child),
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
