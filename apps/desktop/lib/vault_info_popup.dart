import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';

class VaultInfoButton extends StatelessWidget {
  const VaultInfoButton({
    super.key,
    required this.name,
    this.location,
    this.filename,
    this.accessExplanation,
    this.enabled = true,
  });

  final String name;
  final RecentVaultLocation? location;
  final String? filename, accessExplanation;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final size = design.profile.touch ? 44.0 : 36.0;
    return SizedBox.square(
      dimension: size,
      child: KMenu<void>(
        tooltip: '密码库信息',
        trailingWidth: 280,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.info_outline, size: 17),
        enabled: enabled,
        itemBuilder: (_) => [
          KMenuItem<void>(
            enabled: false,
            child: Semantics(
              container: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: design.typography.section.copyWith(
                      color: design.text,
                    ),
                  ),
                  const SizedBox(height: KSpace.sm),
                  for (final (label, value) in [
                    ('文件名', location?.filename ?? filename),
                    ('所在目录', location?.directory),
                    ('KDBX 版本', location?.format),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: KSpace.xs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 70,
                            child: Text(
                              label,
                              style: design.typography.caption.copyWith(
                                color: design.secondary,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              value ?? '未知',
                              style: design.typography.caption.copyWith(
                                color: design.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (accessExplanation case final message?)
                    Text(
                      message,
                      style: design.typography.caption.copyWith(
                        color: design.secondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
