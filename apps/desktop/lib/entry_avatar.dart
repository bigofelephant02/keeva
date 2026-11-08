import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// A local, stable identity mark. No network requests or persisted UI state.
class EntryAvatar extends StatelessWidget {
  const EntryAvatar({
    super.key,
    required this.title,
    this.bytes,
    this.size = 36,
    this.entryType,
    this.username,
  });
  final String title;
  final Uint8List? bytes;
  final double size;
  final String? entryType, username;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final login = entryType == 'login' ||
        (entryType == null && (username?.trim().isNotEmpty ?? false));
    final image = bytes;
    Widget frame(Widget child) => ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: design.secondaryContainer,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(size * .25),
          ),
        ),
        child: child,
      ),
    );

    final initial = title.trim().characters.take(2).toString().toUpperCase();
    final fallback = login
        ? KCategoryIcon(
            icon: Icons.key_rounded,
            colors: KCategoryIcon.colorsForSeed(design, 0xff1369ff),
            size: size,
          )
        : frame(Center(
            child: initial.isEmpty
                ? Icon(
                    Icons.inventory_2_outlined,
                    size: size * .48,
                    color: design.onSecondaryContainer,
                  )
                : Text(
                    initial,
                    style: design.typography.section.copyWith(
                      fontSize: size * .36,
                      height: 1,
                      color: design.onSecondaryContainer,
                    ),
                  ),
          ));
    if (image == null || image.isEmpty) return fallback;
    return Image.memory(
      image,
      width: size,
      height: size,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      frameBuilder: (_, child, frameNumber, _) =>
          frameNumber == null ? fallback : frame(child),
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
