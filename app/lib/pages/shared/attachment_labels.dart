import 'package:material_ui/material_ui.dart';

import '../../ui/ui.dart';

String formatAttachmentSize(BigInt size, {bool slowSaveWarning = false}) {
  const kilobyte = 1024;
  const megabyte = kilobyte * kilobyte;
  final String amount;
  if (size < BigInt.from(kilobyte)) {
    amount = '$size B';
  } else if (size < BigInt.from(megabyte)) {
    amount = '${(size.toDouble() / kilobyte).toStringAsFixed(1)} KiB';
  } else {
    amount = '${(size.toDouble() / megabyte).toStringAsFixed(1)} MiB';
  }
  return slowSaveWarning ? '$amount · 较大附件，保存可能较慢' : amount;
}

class AttachmentName extends StatelessWidget {
  const AttachmentName({super.key, required this.name});

  final String name;
  static final _suffix = RegExp(
    r'(?:[._ -](?:v(?:ersion)?[._ -]?)?\d+(?:[._-]\d+)*)?\.[^./]{1,12}$',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = ui.style(ui.type.rowTitle);
    final suffix = _suffix.firstMatch(name);
    final stem = name
        .substring(0, suffix?.start ?? name.length)
        .characters
        .toList();
    final split = stem.length > 8 ? stem.length - 3 : stem.length;
    final tail = stem.skip(split).join() + (suffix?.group(0) ?? '');
    return Semantics(
      label: name,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Flexible(
                child: Text(
                  stem.take(split).join(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                child: Text(
                  tail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
