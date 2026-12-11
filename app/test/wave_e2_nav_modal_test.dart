import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/workspace_models.dart';
import 'package:keelune/pages/workspace_navigation.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _harness(Widget child, {Size size = const Size(500, 700)}) =>
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light)
          .copyWith(platform: TargetPlatform.macOS),
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: KAmbientCanvas.workspace(child: child)),
      ),
    );

VaultSummary _vault({String? displayName, String? fileName}) => VaultSummary(
  id: 'v1',
  sourceKind: VaultSourceKindView.local,
  displayName: displayName,
  fileName: fileName,
  directory: '/tmp',
  readOnly: false,
  canRevealInFileManager: false,
);

WorkspaceNavigationModel _model({
  VaultSummary? target,
  bool rail = false,
  bool drawer = false,
  GroupNodeView? rootGroup,
}) => WorkspaceNavigationModel(
  scope: const BrowseScopeView(kind: ScopeKindView.all),
  rail: rail,
  drawer: drawer,
  canWrite: true,
  hasVault: true,
  target: target,
  rootGroup: rootGroup,
  totalEntries: 3,
);

WorkspaceNavigationActions _actions({
  void Function(VoidCallback dismiss, bool visible)? onVaultInfoVisibility,
}) => WorkspaceNavigationActions(
  onNavigateScope: (_) {},
  onOpenTagSheet: () {},
  onOpenGenerator: () {},
  onOpenStructure: (_) {},
  onLock: () {},
  onVaultInfoVisibilityChanged: onVaultInfoVisibility ?? (_, _) {},
);

void main() {
  testWidgets(
    'WorkspaceNavigationPane uses fallbackVaultName and disposes compact vault info route safely',
    (t) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);

      VoidCallback? latestDismiss;
      final visibilityEvents = <bool>[];
      var showPane = true;
      late StateSetter setHostState;

      await t.pumpWidget(
        _harness(
          StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return showPane
                  ? SizedBox(
                      width: KLayout.sidebar,
                      height: 600,
                      child: WorkspaceNavigationPane(
                        model: _model(
                          target: _vault(
                            displayName: '   ',
                            fileName: 'team.kdbx',
                          ),
                        ),
                        controls: WorkspaceNavigationControls(
                          generatorFocus: focus,
                        ),
                        actions: _actions(
                          onVaultInfoVisibility: (dismiss, visible) {
                            latestDismiss = dismiss;
                            visibilityEvents.add(visible);
                          },
                        ),
                      ),
                    )
                  : const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(find.text('team.kdbx'), findsOneWidget);

      await t.tap(find.byKey(const Key('workspace-library-info')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('vault-info-panel')), findsOneWidget);
      expect(visibilityEvents.last, isTrue);

      setHostState(() => showPane = false);
      await t.pump();
      await t.pumpAndSettle();

      expect(visibilityEvents.last, isFalse);
      expect(find.byKey(const Key('vault-info-panel')), findsNothing);
      expect(t.takeException(), isNull);

      latestDismiss?.call();
      await t.pump();
      expect(t.takeException(), isNull);
    },
  );
}
