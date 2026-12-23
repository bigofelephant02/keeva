import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';

const kBrandMarkAssetPath = 'assets/branding/keeva-mark.png';
const kBrandMarkAsset = AssetImage(kBrandMarkAssetPath);

Future<void> precacheBrandMark({
  AssetBundle? bundle,
  double? devicePixelRatio,
  TargetPlatform? platform,
}) {
  final binding = PaintingBinding.instance;
  final view = binding.platformDispatcher.implicitView;
  final config = ImageConfiguration(
    bundle: bundle ?? rootBundle,
    devicePixelRatio: devicePixelRatio ?? view?.devicePixelRatio ?? 1,
    platform: platform ?? defaultTargetPlatform,
  );
  final stream = kBrandMarkAsset.resolve(config);
  final completer = Completer<void>();
  late final ImageStreamListener listener;
  void finish() {
    stream.removeListener(listener);
    if (!completer.isCompleted) completer.complete();
  }

  listener = ImageStreamListener(
    (_, _) => finish(),
    onError: (_, _) => finish(),
  );
  stream.addListener(listener);
  return completer.future;
}

class AccessHeading extends StatelessWidget {
  const AccessHeading({
    super.key,
    this.title,
    this.markKey,
    this.showMark = true,
  });

  final String? title;
  final Key? markKey;
  final bool showMark;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final markSize = compact ? KBrand.markFormCompact : KBrand.markForm;
    final heading = title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: showMark ? 1 : 0,
          child: ClipRRect(
            key: markKey,
            borderRadius: BorderRadius.circular(KRadius.entryDetail),
            child: Image.asset(
              kBrandMarkAssetPath,
              width: markSize,
              height: markSize,
              gaplessPlayback: true,
            ),
          ),
        ),
        if (heading != null) ...[
          SizedBox(
            height: compact ? KSpace.compactAuthLogoGap : KSpace.authLogoGap,
          ),
          Text(
            heading,
            textAlign: TextAlign.center,
            style: KUi.of(context).style(KTypeTokens.pageTitle),
          ),
        ],
      ],
    );
  }
}
