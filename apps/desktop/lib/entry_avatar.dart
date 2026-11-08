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
    if (login && (bytes == null || bytes!.isEmpty)) {
      return KCategoryIcon(
        icon: Icons.key_rounded,
        colors: KCategoryIcon.colorsForSeed(design, 0xff1369ff),
        size: size,
      );
    }
    final text = title.trim();
    final initial = text.isEmpty ? null : text.characters.take(2).toString().toUpperCase();
    final fallback = Center(
      child: initial == null
          ? Icon(Icons.inventory_2_outlined, size: size * .48, color: design.onSecondaryContainer)
          : Text(initial, style: design.typography.section.copyWith(
              fontSize: size * .36, height: 1, color: design.onSecondaryContainer)),
    );
    return ExcludeSemantics(
      child: Container(
        width: size, height: size,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: design.secondaryContainer,
          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(size * .25)),
        ),
        child: bytes != null && bytes!.isNotEmpty
            ? Image.memory(bytes!, fit: BoxFit.contain, errorBuilder: (_, _, _) => fallback)
            : fallback,
      ),
    );
  }
}
