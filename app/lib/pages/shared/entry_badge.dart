import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/session_views.dart';
import '../../src/rust/api/vault.dart';
import '../../src/rust/api/workspace.dart';
import '../../src/rust/api/workspace_draft.dart';
import '../../theme/theme.dart';
import '../../ui/glyphs.dart';
import '../../ui/ui.dart';

IdentityGlyph entryGlyph(EntryGlyphKindView kind) => switch (kind) {
  EntryGlyphKindView.key => IdentityGlyph.key,
  EntryGlyphKindView.note => IdentityGlyph.note,
  EntryGlyphKindView.card => IdentityGlyph.card,
  EntryGlyphKindView.identity => IdentityGlyph.identity,
  EntryGlyphKindView.terminal => IdentityGlyph.terminal,
  EntryGlyphKindView.wifi => IdentityGlyph.wifi,
};

class EntryBadge extends StatefulWidget {
  EntryBadge({
    super.key,
    BrowseEntryView? entry,
    DraftView? draft,
    EntryGlyphKindView? glyph,
    int? toneSlot,
    required this.visibleTitle,
    required this.session,
    this.large = false,
    this.compact = false,
    this.selected = false,
  }) : assert(
         entry != null || draft != null || (glyph != null && toneSlot != null),
       ),
       glyphKind = glyph ?? entry?.glyph ?? draft!.glyph,
       toneSlot = toneSlot ?? entry?.toneSlot ?? draft!.toneSlot,
       customIconId = entry?.customIconId,
       // A resumed draft need not be in the current browse scope.
       imageEntry = entry == null
           ? draft?.entryId
           : entry.customIconId == null
           ? null
           : entry.id;

  final String session;
  final String? visibleTitle, imageEntry, customIconId;
  final EntryGlyphKindView glyphKind;
  final int toneSlot;
  final bool large, compact, selected;

  @override
  State<EntryBadge> createState() => _EntryBadgeState();
}

/// Session-scoped icon cache shared by live badges.
///
/// Rows scroll in and out often. The cache keeps decoded icons so a row does
/// not call Rust again. It clears when the last badge leaves or the session
/// changes.
class _BadgeIcons {
  static const _limit = 256;
  static final _images = <(String, String, String?), MemoryImage?>{};
  static String? _session;
  static int _live = 0;

  static void attach() => _live++;

  static void detach() {
    if (--_live <= 0) {
      _live = 0;
      clear();
    }
  }

  static void clear() {
    for (final image in _images.values) {
      image?.evict();
    }
    _images.clear();
    _session = null;
  }

  static ({bool hit, MemoryImage? image}) peek(
    String session,
    String id,
    String? iconId,
  ) {
    if (_session != session) return (hit: false, image: null);
    final key = (session, id, iconId);
    if (!_images.containsKey(key)) return (hit: false, image: null);
    final image = _images.remove(key);
    _images[key] = image;
    return (hit: true, image: image);
  }

  static MemoryImage? read(String session, String id, String? iconId) {
    if (_session != session) {
      clear();
      _session = session;
    }
    final key = (session, id, iconId);
    if (_images.containsKey(key)) {
      final cached = _images.remove(key);
      return _images[key] = cached;
    }
    if (_images.length >= _limit) {
      _images.remove(_images.keys.first)?.evict();
    }
    MemoryImage? image;
    try {
      final bytes = workspaceIcon(session: session, id: id);
      if (bytes != null && bytes.isNotEmpty) image = MemoryImage(bytes);
    } on OpenErrorView {
      // The row may disappear or the session may lock before the icon is read.
      return null;
    }
    return _images[key] = image;
  }
}

class _EntryBadgeState extends State<EntryBadge> {
  MemoryImage? _image;

  @override
  void initState() {
    super.initState();
    _BadgeIcons.attach();
    _load();
  }

  @override
  void didUpdateWidget(EntryBadge old) {
    super.didUpdateWidget(old);
    if (old.imageEntry != widget.imageEntry ||
        old.customIconId != widget.customIconId ||
        old.session != widget.session) {
      _image = null;
      _load();
    }
  }

  void _load() {
    final id = widget.imageEntry;
    if (id == null) return;
    final session = widget.session;
    final iconId = widget.customIconId;
    final peeked = _BadgeIcons.peek(session, id, iconId);
    if (peeked.hit) {
      _image = peeked.image;
      return;
    }
    Future.microtask(() {
      if (!mounted ||
          widget.session != session ||
          widget.imageEntry != id ||
          widget.customIconId != iconId) {
        return;
      }
      final image = _BadgeIcons.read(session, id, iconId);
      if (image != null && mounted && image != _image) {
        setState(() => _image = image);
      }
    });
  }

  @override
  void dispose() {
    _BadgeIcons.detach();
    super.dispose();
  }

  (Color ink, Color fill, Color solid) _toneColors(KColors c) =>
      switch (widget.glyphKind) {
        EntryGlyphKindView.terminal ||
        EntryGlyphKindView.card => (c.onRoseC, c.roseC, c.rose),
        EntryGlyphKindView.identity => (c.onBlueC, c.blueC, c.blue),
        EntryGlyphKindView.note => (c.onOrangeC, c.orangeC, c.orange),
        EntryGlyphKindView.wifi => (c.onTealC, c.tealC, c.teal),
        EntryGlyphKindView.key => switch (widget.toneSlot) {
          0 => (c.onRoseC, c.roseC, c.rose),
          1 => (c.onTealC, c.tealC, c.teal),
          _ => (c.onOrangeC, c.orangeC, c.orange),
        },
      };

  Widget _buildFallback({
    required KUi ui,
    required IdentityGlyph glyph,
    required Color ink,
    required Color solid,
    required double mark,
    required bool inverted,
  }) {
    final initial = glyph == IdentityGlyph.key
        ? entryMonogram(widget.visibleTitle ?? '')
        : '';
    if (initial.isEmpty) {
      return IdentityGlyphIcon(
        glyph,
        size: mark,
        color: inverted ? solid : ink,
      );
    }
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.all(KSpace.xs),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            initial,
            maxLines: 1,
            textHeightBehavior: const TextHeightBehavior(
              applyHeightToFirstAscent: false,
              applyHeightToLastDescent: false,
            ),
            style: ui
                .style(
                  widget.large
                      ? KTypeTokens.workspaceEntryHeading
                      : KTypeTokens.workspaceHeading,
                  color: inverted ? ink : ink,
                )
                .copyWith(height: 1),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final glyph = entryGlyph(widget.glyphKind);
    final c = ui.colors;
    final (ink, fill, solid) = _toneColors(c);
    final (slot, radius) = switch ((widget.large, widget.compact)) {
      (false, _) => (KIconSize.listBadge, KRadius.control),
      (true, true) => (KIconSize.entrySlotDetailCompact, KRadius.row),
      (true, false) => (KIconSize.entrySlotDetail, KRadius.entryDetail),
    };
    final mark = widget.large ? KIconSize.entryArtDetail : KIconSize.md;
    final inverted = widget.selected && _image == null;
    Widget fallback() => _buildFallback(
      ui: ui,
      glyph: glyph,
      ink: ink,
      solid: solid,
      mark: mark,
      inverted: inverted,
    );

    return Container(
      key: const Key('entry-identity'),
      width: slot,
      height: slot,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: inverted
            ? c.surface
            : _image == null
            ? fill
            : c.neutralC,
        border: inverted
            ? Border.all(
                color: solid.withValues(alpha: KStateOpacity.selectionRim),
                width: KStroke.border,
              )
            : null,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: _image == null
          ? fallback()
          : Image(
              image: _image!,
              width: slot,
              height: slot,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback(),
            ),
    );
  }
}
