import 'package:material_ui/material_ui.dart';

import '../../ui/ui.dart';

String formatAttachmentSize(BigInt size, {bool slowSaveWarning = false}) {
  const kilobyte = 1024;
  const megabyte = kilobyte * kilobyte;
  final String amount;
  if (size < BigInt.from(kilobyte)) {
    amount = '$size B';
  } else if (size < BigInt.from(megabyte)) {
    amount = '${(size.toDouble() / kilobyte).toStringAsFixed(1)} KB';
  } else {
    amount = '${(size.toDouble() / megabyte).toStringAsFixed(1)} MB';
  }
  return slowSaveWarning ? '$amount · 较大附件，保存可能较慢' : amount;
}

class AttachmentName extends StatelessWidget {
  const AttachmentName({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KFileNameText(name, style: ui.style(ui.type.rowTitle));
  }
}
