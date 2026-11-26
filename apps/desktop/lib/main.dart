import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'src/rust/api.dart';
import 'theme/theme.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init(
    externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  runApp(const KeeluneApp());
}

class KeeluneApp extends StatelessWidget {
  const KeeluneApp({super.key});

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    return MaterialApp(
      title: 'Keelune',
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: highContrast,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
      ),
      home: Scaffold(
        body: Center(child: Text('Keelune core ${coreVersion()}')),
      ),
    );
  }
}
