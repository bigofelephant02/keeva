import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/vault.dart' show UnavailableReasonView;
import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph, GlyphIcon;
import '../ui/ui.dart';
import 'access_feedback.dart';

class AccessRecoveryCard extends StatelessWidget {
  const AccessRecoveryCard({
    super.key,
    required this.target,
    required this.recovery,
    required this.busy,
    this.busyAction,
    required this.onOpenOther,
    required this.onIntent,
    this.onReauthorizeWebdav,
    this.onRecoveryAction,
  });

  final VaultSummary target;
  final AccessRecoveryView? recovery;
  final bool busy;
  final RecoveryActionKindView? busyAction;
  final VoidCallback onOpenOther;
  final ValueChanged<AccessIntent> onIntent;
  final ValueChanged<String>? onReauthorizeWebdav;
  final ValueChanged<RecoveryActionKindView>? onRecoveryAction;

  int? _busyActionIndex(List<RecoveryActionView> actions) {
    if (!busy || actions.isEmpty) return null;
    if (busyAction case final active?) {
      final match = actions.indexWhere((a) => a.kind == active);
      if (match >= 0) return match;
    }
    final primary = actions.indexWhere((a) => a.isPrimary);
    return primary >= 0 ? primary : 0;
  }

  @override
  Widget build(BuildContext context) {
    final reason = recovery?.reason ?? target.unavailableReason;
    final actions = recovery?.actions ?? const <RecoveryActionView>[];
    final busyIndex = _busyActionIndex(actions);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RecoveryReasonBanner(
          key: const Key('unavailable-reason'),
          reason: reason,
        ),
        if (actions.isNotEmpty) const SizedBox(height: KSpace.lg),
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(height: KSpace.md),
          _buildAction(actions[i], isBusy: busyIndex == i),
        ],
      ],
    );
  }

  Widget _buildAction(RecoveryActionView action, {required bool isBusy}) {
    final targetId = action.id ?? target.id;
    final (
      String label,
      Key key,
      Glyph? glyph,
      VoidCallback? onPressed,
    ) = switch (action.kind) {
      RecoveryActionKindView_PickOriginalFile() => (
        '选择原文件…',
        const Key('reauthorize'),
        Glyph.folder,
        () => onIntent(
          AccessIntent(kind: AccessIntentKind.reauthorize, id: targetId),
        ),
      ),
      RecoveryActionKindView_ReauthorizeDropbox() => (
        '重新授权',
        const Key('reauthorize'),
        Glyph.globe,
        () => onIntent(
          AccessIntent(kind: AccessIntentKind.reauthorize, id: targetId),
        ),
      ),
      RecoveryActionKindView_ReauthorizeWebDav(:final connectionId) => (
        '重新授权',
        const Key('reauthorize'),
        Glyph.globe,
        onReauthorizeWebdav == null
            ? null
            : () => onReauthorizeWebdav!(connectionId),
      ),
      RecoveryActionKindView_Retry() => (
        '重试',
        const Key('retry'),
        null,
        () =>
            onIntent(AccessIntent(kind: AccessIntentKind.retry, id: targetId)),
      ),
      RecoveryActionKindView_OpenOfflineCache() => (
        '以只读离线缓存打开',
        const Key('offline-cache'),
        null,
        () => onIntent(
          AccessIntent(kind: AccessIntentKind.openOfflineCache, id: targetId),
        ),
      ),
      RecoveryActionKindView_ChooseAnother() => (
        '选择其他密码库…',
        const Key('reselect'),
        Glyph.folder,
        onOpenOther,
      ),
    };
    final VoidCallback? effectivePressed =
        !busy && action.enabled && onPressed != null
        ? () {
            onRecoveryAction?.call(action.kind);
            onPressed();
          }
        : null;
    return KButton(
      label,
      key: key,
      kind: action.isPrimary ? KButtonKind.primary : KButtonKind.tonal,
      glyph: glyph,
      layout: KButtonLayout.form,
      busy: isBusy,
      onPressed: effectivePressed,
    );
  }
}

class _RecoveryReasonBanner extends StatelessWidget {
  const _RecoveryReasonBanner({super.key, required this.reason});

  final UnavailableReasonView? reason;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final copy = unavailableCopy(reason);
    final (
      fill,
      ink,
      accent,
      glyph,
    ) = reason == UnavailableReasonView.permissionDenied
        ? (c.orangeC, c.onOrangeC, c.onOrangeC, Glyph.lock)
        : (c.errorContainer, c.onErrorContainer, c.error, Glyph.info);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        gradient: ui.liquid
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(ui.liquidSheen, fill), fill],
                stops: const [0, .55],
              )
            : null,
        border: ui.liquid
            ? Border(
                top: BorderSide(color: ui.liquidSheen, width: KStroke.border),
              )
            : null,
        borderRadius: BorderRadius.circular(KRadius.notice),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: KIconSize.entrySlot,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(fill, accent, KStateOpacity.pressed),
                  borderRadius: BorderRadius.circular(KRadius.tag),
                ),
                child: Center(
                  child: GlyphIcon(glyph, size: KIconSize.md, color: accent),
                ),
              ),
            ),
            const SizedBox(width: KSpace.md),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: KSpace.xs,
                  children: [
                    Text(
                      copy.heading,
                      key: const Key('unavailable-heading'),
                      style: ui
                          .style(ui.type.body, color: ink)
                          .copyWith(fontWeight: KTypeTokens.semibold),
                    ),
                    Text(
                      copy.description,
                      style: ui.style(ui.type.caption, color: ink),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
