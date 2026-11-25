import tempfile
import unittest
from pathlib import Path

from check_first_principle import check, check_platform_ports, inventory, rust_inventory


class ArchitectureBoundariesTest(unittest.TestCase):
    def test_backup_coordination_keeps_transport_types_at_the_bridge(self):
        self.write("crates/vault_native/src/backup_destination.rs", "use std::future::Future;\nstruct Location;\n")
        self.write("crates/vault_native/src/windows_backup_port.rs", "use std::future::Future;\n#[cfg(test)]\nmod tests {\n    use flutter_rust_bridge::for_generated::futures;\n}\n")
        self.assertEqual(list(check(self.root)), [])
        self.write("crates/vault_native/src/backup_destination.rs", "use crate::api::BridgeBackupLocation;\nuse flutter_rust_bridge::DartFnFuture;\n")
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertTrue(all("independent of UI transport types" in failure for failure in failures))
        self.write("crates/vault_native/src/backup_destination.rs", "#[cfg(test)]\nmod tests {\n    use flutter_rust_bridge::for_generated::futures;\n}\nuse crate::api::BridgeBackupLocation;\n")
        self.assertEqual(len(list(check(self.root))), 1)

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.write("Cargo.toml", '[workspace.dependencies]\ncodec = { package = "vault_kdbx", path = "crates/vault_kdbx" }')
        self.write("crates/vault_domain/Cargo.toml", '[dependencies]\nserde = "1"')
        self.write("crates/vault_application/Cargo.toml", '[dependencies]\nvault_domain = { path = "../vault_domain" }')
        self.write(
            "crates/vault_host/Cargo.toml",
            '[dependencies]\nvault_application = { path = "../vault_application" }',
        )

    def write(self, relative, content):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def test_allows_domain_dependency_and_platform_channel(self):
        self.write("apps/desktop/lib/platform/documents.dart", "const c = MethodChannel('documents');")
        self.assertEqual(list(check(self.root)), [])

    def test_rejects_aliased_workspace_adapter_and_screen_channel(self):
        self.write("crates/vault_application/Cargo.toml", '[target."cfg(windows)".dependencies]\ncodec.workspace = true')
        self.write("apps/desktop/lib/screens/start.dart", "\nconst c = MethodChannel('documents');")
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertIn("vault_application depends on vault_kdbx", failures[0])
        self.assertIn("screens/start.dart:2", failures[1])

    def test_platform_event_subscription_and_handler_registration_stay_in_adapter(self):
        source = (
            "final events = channel.receiveBroadcastStream();\n"
            "messenger.setMessageHandler(name, handler);\n"
            "const optional = OptionalMethodChannel('system');\n"
            "final make = BasicMessageChannel<String>.new;\n"
            "final messenger = ServicesBinding.instance.defaultBinaryMessenger;\n"
            "final platform = SystemChannels.platform;\n"
        )
        self.write("apps/desktop/lib/platform/events.dart", source)
        self.write("apps/desktop/lib/application/events.dart", source)
        failures = list(check(self.root))
        self.assertEqual(len(failures), 6, failures)
        for line in range(1, 7):
            self.assertIn(f"application/events.dart:{line}:", failures[line - 1])

    def test_shared_host_registry_cannot_depend_on_ui_or_operating_system(self):
        self.write(
            "crates/vault_host/Cargo.toml",
            '[dependencies]\nbridge = { package = "flutter_rust_bridge", version = "2" }',
        )
        self.write("crates/vault_host/src/lib.rs", "use std::process::Command;")
        errors = list(check(self.root))
        self.assertEqual(len(errors), 2, errors)
        self.assertIn("vault_host depends on flutter_rust_bridge", errors[0])
        self.assertIn("vault_host/src/lib.rs:1", errors[1])

    def test_rejects_platform_bypass_in_shared_ui_and_os_calls_in_core(self):
        self.write("packages/keeplune_ui/lib/os.dart", "import 'dart:io';")
        self.write("crates/vault_domain/src/rules.rs", "use std::fs::File;")
        failures = list(check(self.root))
        self.assertTrue(any("rules.rs:1" in failure for failure in failures))
        self.assertTrue(any("os.dart:1" in failure for failure in failures))

    def test_core_os_imports_cannot_hide_behind_nested_use_groups(self):
        self.write(
            "crates/vault_domain/src/rules.rs",
            "use std::{sync::{Arc, Mutex},\n"
            "    fs::{self, File}};\n"
            "use std :: net :: TcpStream;\n"
            "use std::{collections::{HashMap, HashSet}, sync::Arc as fs};\n"
            "use {std::{sync::Arc}, std::{fs::File}};\n"
            "use std::{/* note /* nested */ */ // file import follows\n"
            "    fs::File};",
        )
        errors = list(check(self.root))
        self.assertEqual(len(errors), 4, errors)
        self.assertIn("rules.rs:2", errors[0])
        self.assertIn("rules.rs:3", errors[1])
        self.assertIn("rules.rs:5", errors[2])
        self.assertIn("rules.rs:7", errors[3])

    def test_checks_conditional_platform_import_and_export(self):
        self.write("apps/desktop/lib/screens/io.dart",
                   "import 'stub.dart'\n  if (dart.library.io) 'dart:io';\n")
        self.write("packages/keeplune_ui/lib/location.dart",
                   "export 'stub.dart' if (dart.library.io) 'package:path_provider/path_provider.dart';\n")
        self.write("apps/desktop/lib/platform/location.dart",
                   "import 'stub.dart' if (dart.library.io) 'dart:io';\n")
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertTrue(any("screens/io.dart:2" in failure for failure in failures))
        self.assertTrue(any("location.dart:1" in failure for failure in failures))


    def test_platform_may_import_but_not_reexport_raw_os_libraries(self):
        self.write(
            "apps/desktop/lib/platform/document.dart",
            "import 'dart:io';\n"
            "export 'file_capability.dart';\n"
            "export 'stub.dart' if (dart.library.io) 'dart:io' show File;",
        )
        self.write(
            "apps/desktop/lib/platform/location.dart",
            "export 'package:path_provider/path_provider.dart';",
        )
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2, failures)
        self.assertIn("platform/document.dart:3", failures[0])
        self.assertIn("platform/location.dart:1", failures[1])

    def test_comments_do_not_hide_platform_imports(self):
        self.write("apps/desktop/lib/screens/io.dart",
                   "import /* adapter; */ 'dart:io';\n")
        self.write("packages/keeplune_ui/lib/location.dart",
                   "export 'stub.dart' if (dart.library.io) // native;\n"
                   "  'package:path_provider/path_provider.dart';\n")
        self.write("apps/desktop/lib/screens/stub.dart",
                   "import /* import 'dart:io'; */ 'stub.dart';\n")
        self.write("apps/desktop/lib/screens/tight.dart", "import'dart:io';\n")
        failures = list(check(self.root))
        self.assertEqual(len(failures), 3)
        self.assertTrue(any("tight.dart:1" in failure for failure in failures))
        self.assertTrue(any("screens/io.dart:1" in failure for failure in failures))
        self.assertTrue(any("location.dart:1" in failure for failure in failures))

    def test_source_and_creation_coordinators_cannot_be_bypassed(self):
        self.write("apps/desktop/lib/platform/documents.dart", "core.createDocumentHost();")
        self.write("apps/desktop/lib/src/rust/api.dart", "int createDocumentHost() => 0;")
        self.write("apps/desktop/macos/Runner/Bridge.swift", "_ = kl_host_lock_all(host)")
        self.write("native/apple/Source.swift", "_ = kl_scoped_source_retire(host, nil, 0)")
        self.write("foundation/harness/smoke.swift", "_ = kl_host_lock_all(host)")
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertIn("platform/documents.dart:1", failures[0])
        self.assertIn("Runner/Bridge.swift:1", failures[1])


    def test_inventory_includes_callbacks_and_abi_entries(self):
        self.write(
            "apps/desktop/macos/Runner/Bridge.swift",
            'if call.method == "begin" { channel.invokeMethod("retired", arguments: nil) }',
        )
        self.write(
            "apps/desktop/android/app/src/main/cpp/bridge.cpp",
            "JNIEXPORT jint JNICALL Java_Feature_close();",
        )
        self.write(
            "crates/vault_native/src/api.rs", "pub async fn open() {}",
        )
        self.write(
            "crates/vault_native/src/file.rs", 'pub extern "C" fn kl_retire() {}',
        )
        self.assertEqual(len(list(inventory(self.root))), 2)
        self.assertEqual(len(list(rust_inventory(self.root))), 2)

    def test_raw_authorization_is_rejected_but_shared_helper_is_allowed(self):
        self.write(
            "apps/desktop/lib/bridge/edit.dart",
            "authorizeVaultEditing();\nfrb.authorizeVaultEditing();",
        )
        failures = list(check(self.root))
        self.assertEqual(len(failures), 1)
        self.assertIn("bridge/edit.dart:2", failures[0])


    def test_workflow_boundary_blocks_raw_dispatch_and_os_dependencies(self):
        self.write(
            "crates/vault_domain/Cargo.toml",
            '[dependencies]\nos_api = { package = "windows-sys", version = "0.60" }',
        )
        self.write(
            "apps/desktop/lib/bridge/workspace.dart",
            "frb.authorizeCleanSessionWrite();\n"
            "RustLib.instance.api.crateApiQuerySaveState();\n"
            "bindings.openDocumentSource();\n"
            "openDocumentSource();\n"
            "bindings.claimUnlockAttempt();\n"
            "mutateEntries();\n"
            "frb.runSelectedSourceHandoff();",
        )
        failures = list(check(self.root))
        self.assertEqual(len(failures), 7)
        self.assertIn("vault_domain depends on windows-sys", failures[0])
        self.assertIn("bridge/workspace.dart:1", failures[1])
        self.assertIn("bridge/workspace.dart:2", failures[2])
        self.assertIn("bridge/workspace.dart:3", failures[3])
        self.assertIn("bridge/workspace.dart:4", failures[4])
        self.assertIn("bridge/workspace.dart:5", failures[5])
        self.assertIn("bridge/workspace.dart:6", failures[6])


    def test_native_port_review_catches_new_and_retired_entries(self):
        self.write(
            "apps/desktop/macos/Runner/Bridge.swift",
            'case "recognized", "added": return nil\nchannel.invokeMethod("event", arguments: nil)',
        )
        self.write(
            "apps/desktop/windows/runner/vault.cpp",
            'if (call.method_name() == "recognized") {}',
        )
        manifest = {
            "macos": {"file_reference": ["recognized", "retired"],
                      "window_presentation": ["event"]},
        }
        failures = list(check_platform_ports(self.root, manifest))
        self.assertEqual(len(failures), 3)
        self.assertIn("native entry added", failures[0])
        self.assertIn("windows/runner/vault.cpp:1", failures[1])
        self.assertIn("macos.file_reference.retired", failures[2])

    def test_native_inventory_and_gate_include_header_dispatch(self):
        self.write(
            "apps/desktop/windows/runner/handler.hpp",
            'if (call->method_name() == "chooseSynthetic") {}',
        )
        self.assertEqual(len(list(inventory(self.root))), 1)
        failures = list(check_platform_ports(self.root, {}))
        self.assertEqual(len(failures), 1)
        self.assertIn("handler.hpp:1", failures[0])
        self.assertIn("native entry chooseSynthetic", failures[0])
        manifest = {"windows": {"file_reference": ["chooseSynthetic"]}}
        self.assertEqual(list(check_platform_ports(self.root, manifest)), [])

    def test_native_gate_reads_wrapped_dispatch_without_losing_line_numbers(self):
        self.write(
            "apps/desktop/macos/Runner/Bridge.swift",
            'case "firstMethod",\n     "secondMethod": return nil',
        )
        self.write(
            "apps/desktop/windows/runner/handler.cpp",
            'if (call.method_name() ==\n    "chooseSynthetic") {}',
        )
        manifest = {"macos": {"file_reference": ["firstMethod"]}}
        failures = list(check_platform_ports(self.root, manifest))
        self.assertEqual(len(failures), 2)
        self.assertIn("Bridge.swift:2: native entry secondMethod", failures[0])
        self.assertIn("handler.cpp:1: native entry chooseSynthetic", failures[1])

    def test_windows_outbound_channel_requires_a_reviewed_capability(self):
        self.write(
            "apps/desktop/windows/runner/window.cpp",
            'channel->InvokeMethod(\n    "closeSynthetic", nullptr);',
        )
        self.assertEqual(len(list(inventory(self.root))), 1)
        failures = list(check_platform_ports(self.root, {}))
        self.assertEqual(len(failures), 1)
        self.assertIn("window.cpp:1: native entry closeSynthetic", failures[0])
        manifest = {"windows": {"window_presentation": ["closeSynthetic"]}}
        self.assertEqual(list(check_platform_ports(self.root, manifest)), [])

    def test_export_and_save_cannot_call_the_raw_rust_writer(self):
        self.write(
            "apps/desktop/lib/bridge/file.dart",
            "bindings.safeSave();\ncore.exportEntryAttachment();\nexportEntryAttachment();",
        )
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertIn("bridge/file.dart:1", failures[0])
        self.assertIn("bridge/file.dart:2", failures[1])

    def test_retired_bridge_operations_cannot_be_exported_again(self):
        self.write(
            "crates/vault_native/src/api.rs",
            "pub(crate) fn cleanup_saved_recovery() {}\n"
            "pub fn run_scoped_recovery() {}\n"
            "pub async fn\n    cleanup_saved_recovery() {}\n"
            "pub fn generate_password() {}\n"
            "pub fn generate_draft_password() {}\n"
            "pub fn editor_base_revision() {}\n"
            "pub fn query_clean_session_write_state() {}\n"
            "pub fn begin_lock() {}\n"
            "pub fn begin_background_lock() {}\n"
            "pub async fn finish_lock() {}\n"
            "pub fn begin_lock_event() {}\n"
            "pub async fn run_lock_event() {}\n",
        )
        failures = list(check(self.root))
        self.assertEqual(len(failures), 6)
        for failure, line in zip(failures, (3, 5, 7, 9, 10, 11)):
            self.assertIn(f"crates/vault_native/src/api.rs:{line}:", failure)

    def test_retired_lock_abi_cannot_return_in_header_or_rust(self):
        self.write("crates/vault_native/include/keeplune.h",
                   "uint32_t kl_windows_lock_sessions(void);\n"
                   "uint32_t kl_system_lock_sessions(void);\n")
        self.write("crates/vault_native/src/retirement.rs",
                   'pub extern "C" fn kl_scoped_close_source_grants() {}\n'
                   'fn close_previous_source_grants() {}\n')
        failures = list(check(self.root))
        self.assertEqual(len(failures), 2)
        self.assertIn("include/keeplune.h:1:", failures[0])
        self.assertIn("src/retirement.rs:1:", failures[1])

    def test_dynamic_macos_event_requires_registration_and_a_dart_consumer(self):
        self.write(
            "apps/desktop/macos/Runner/CoreBridge.swift",
            'case change = "quickUnlockRequested"',
        )
        manifest = {"macos": {"dynamic_window_events": ["quickUnlockRequested"]}}
        failures = list(check_platform_ports(self.root, manifest))
        self.assertEqual(len(failures), 1)
        self.assertIn("missing consumer", failures[0])
        self.write(
            "apps/desktop/lib/platform/macos_services.dart",
            "if (call.method == 'quickUnlockRequested') {}",
        )
        self.assertEqual(list(check_platform_ports(self.root, manifest)), [])
        self.assertIn("native entry quickUnlockRequested", list(check_platform_ports(self.root, {}))[0])


if __name__ == "__main__":
    unittest.main()


class PlatformAtomicityTest(unittest.TestCase):
    def scan(self, files, exemptions=None):
        from check_first_principle import check_platform_atomicity
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, text in files.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
            return list(check_platform_atomicity(root, exemptions or {}))

    def test_capability_names_pass(self):
        self.assertEqual(self.scan({"apps/desktop/macos/Runner/A.swift":
            'func pickDirectory() {}\ncase "openURL":\nfunc copySelection() {}\n'}), [])

    def test_product_name_fails(self):
        out = self.scan({"apps/desktop/macos/Runner/A.swift": "func borrowUnlockFileScope() {}\n"})
        self.assertTrue(any("borrowUnlockFileScope" in line for line in out))

    def test_scoped_call_and_compare_fail(self):
        out = self.scan({"native/apple/B.swift": "kl_scoped_begin(x)\nif generation == started {}\n"})
        self.assertTrue(any("kl_scoped" in line for line in out))
        self.assertTrue(any("epoch/generation" in line for line in out))

    def test_exemption_allows_frozen_but_not_growth(self):
        file = "native/apple/B.swift"
        frozen = {"files": {file: {"names": [], "kl_scoped": 1, "token_compare": 0}}}
        self.assertEqual(self.scan({file: "kl_scoped_a()\n"}, frozen), [])
        self.assertTrue(self.scan({file: "kl_scoped_a()\nkl_scoped_b()\n"}, frozen))
