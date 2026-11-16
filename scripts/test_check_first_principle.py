import tempfile
import unittest
from pathlib import Path

from check_first_principle import check


class ArchitectureBoundariesTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.write("Cargo.toml", '[workspace.dependencies]\ncodec = { package = "vault_kdbx", path = "crates/vault_kdbx" }')
        self.write("crates/vault_domain/Cargo.toml", '[dependencies]\nserde = "1"')
        self.write("crates/vault_application/Cargo.toml", '[dependencies]\nvault_domain = { path = "../vault_domain" }')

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


if __name__ == "__main__":
    unittest.main()
