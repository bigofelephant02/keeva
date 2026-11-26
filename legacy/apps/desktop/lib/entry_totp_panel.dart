import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Shared presentation for a Rust-generated, time-limited entry code.
class EntryTotpPanel extends StatelessWidget {
  const EntryTotpPanel({
    super.key,
    this.code,
    this.remaining = 0,
    this.onCopy,
    this.error,
    this.onRetry,
    this.retryCopy = false,
    this.loading = false,
  });

  final String? code, error;
  final int remaining;
  final VoidCallback? onCopy, onRetry;
  final bool retryCopy, loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = this.code;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(child: Text(error!)),
                KTextAction(
                  onPressed: onRetry,
                  child: Text(retryCopy ? '重试复制' : '重试加载'),
                ),
              ],
            ),
          ),
        if (code != null)
          Padding(
            key: const Key('totp-panel'),
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('验证码', style: theme.textTheme.labelLarge),
                    const Spacer(),
                    KIconButton(
                      key: const Key('copy-totp'),
                      preventRepeat: true,
                      tooltip: '复制验证码',
                      onPressed: onCopy,
                      icon: const Icon(
                        Icons.copy_outlined,
                        semanticLabel: '复制验证码',
                      ),
                    ),
                  ],
                ),
                Text(
                  code,
                  semanticsLabel: "验证码 ${code.split('').join(' ')}",
                  style: theme.textTheme.headlineSmall?.copyWith(
                    letterSpacing: 2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  remaining > 5
                      ? '$remaining 秒后更新'
                      : remaining > 0
                      ? '$remaining 秒后更新 · 即将更新'
                      : '正在更新…',
                  style: TextStyle(
                    color: remaining > 0 && remaining <= 5
                        ? theme.colorScheme.error
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Divider(),
              ],
            ),
          )
        else if (loading)
          const CircularProgressIndicator(),
      ],
    );
  }
}
