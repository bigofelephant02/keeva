import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps all vault UI unmounted until the required service has initialized.
class BridgeBootstrap extends StatefulWidget {
  const BridgeBootstrap({
    super.key,
    required this.initialize,
    required this.child,
  });
  final Future<void> Function() initialize;
  final Widget child;

  @override
  State<BridgeBootstrap> createState() => _BridgeBootstrapState();
}

class _BridgeBootstrapState extends State<BridgeBootstrap> {
  bool ready = false, failed = false, unsupported = false;
  int attempt = 0;

  @override
  void initState() {
    super.initState();
    start();
  }

  Future<void> start() async {
    final current = ++attempt;
    setState(() => failed = false);
    try {
      await widget.initialize();
      if (mounted && current == attempt) setState(() => ready = true);
    } on UnimplementedError {
      if (mounted && current == attempt) setState(() => unsupported = true);
    } catch (_) {
      if (mounted && current == attempt) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ready) return widget.child;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (unsupported)
                  Semantics(
                    liveRegion: true,
                    child: const Text('当前平台暂时无法打开 Keelune'),
                  )
                else if (!failed) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  const Text('正在启动…'),
                ] else ...[
                  Builder(
                    builder: (context) => Semantics(
                      liveRegion: true,
                      child: Text(
                        '暂时无法打开 Keelune',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '请重试；如果仍无法启动，请退出后重新打开。',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  KPrimaryAction(onPressed: start, child: const Text('重试')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
