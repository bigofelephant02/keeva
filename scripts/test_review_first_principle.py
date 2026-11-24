"""Exercise the hook's real Git index handling with a deterministic reviewer."""
import contextlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import review_first_principle as gate


class ReviewTests(unittest.TestCase):
    def setUp(self):
        temp = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(contextlib.chdir(temp))
        subprocess.run(["git", "init", "-q", "--template="], check=True)
        gate.git("config", "--local", "core.hooksPath", ".unused")
        Path("entry").write_text("base")
        reviewer = Path("scripts/review_first_principle.py")
        reviewer.parent.mkdir()
        reviewer.write_text("# trusted baseline reviewer\n", encoding="utf-8")
        gate.git("add", "entry", str(reviewer))
        gate.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "-qm", "base")

    @unittest.skipUnless(os.name == "posix", "Git hook fixture uses a POSIX shell")
    def test_automatic_merge_uses_the_same_review_hook(self):
        base = gate.parent()
        original_branch = gate.git("symbolic-ref", "--short", "HEAD")
        gate.git("switch", "-c", "incoming")
        Path("incoming").write_text("incoming")
        gate.git("add", "incoming")
        identity = ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid")
        gate.git(*identity, "commit", "-qm", "incoming")
        gate.git("switch", original_branch)

        hooks = Path(gate.__file__).resolve().parents[1] / ".githooks"
        fixture_bin = Path("fixture-bin").resolve()
        fixture_bin.mkdir()
        reviewer = fixture_bin / "python3"
        reviewer.write_text(
            "#!/bin/sh\n"
            '[ "$1" = -I ] && [ "$2" = -c ] || exit 2\n'
            '[ "$3" = "# trusted baseline reviewer" ] || exit 3\n'
            '[ "$4" = "$(git rev-parse HEAD)" ] || exit 4\n'
            'git diff --cached --name-only > reviewed-paths\n'
            "exit 1\n"
        )
        reviewer.chmod(0o755)
        env = dict(os.environ, PATH=str(fixture_bin) + os.pathsep + os.environ["PATH"])
        result = subprocess.run(
            ["git", *identity, "-c", f"core.hooksPath={hooks}",
             "merge", "--no-ff", "-m", "automatic merge", "incoming"],
            env=env, capture_output=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(Path("reviewed-paths").read_text().splitlines(), ["incoming"])
        self.assertEqual(gate.parent(), base)

    @unittest.skipUnless(os.name == "posix", "Git hook fixture uses a POSIX shell")
    def test_candidate_script_cannot_replace_the_baseline_reviewer(self):
        trusted = "raise SystemExit(37)\n"
        reviewer = Path("scripts/review_first_principle.py")
        reviewer.write_text(trusted, encoding="utf-8")
        gate.git("add", str(reviewer))
        identity = ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid")
        gate.git(*identity, "commit", "-qm", "install trusted reviewer")
        reviewer.write_text("raise SystemExit(0)\n", encoding="utf-8")
        gate.git("add", str(reviewer))
        reviewer.write_text("raise SystemExit(0)  # unstaged\n", encoding="utf-8")

        hook = Path(gate.__file__).resolve().parents[1] / ".githooks/pre-commit"
        result = subprocess.run([str(hook)], capture_output=True)
        self.assertEqual(result.returncode, 37, result.stderr)

    @unittest.skipUnless(os.name == "posix", "Git hook fixture uses a POSIX shell")
    def test_path_commit_reviews_git_selected_index_not_default_staging(self):
        identity = ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid")
        hook_path = Path(gate.__file__).resolve().parents[1] / ".githooks"
        reviewer = Path("scripts/review_first_principle.py")
        reviewer.write_text(
            "from pathlib import Path\n"
            "import subprocess\n"
            "Path('reviewed-paths').write_bytes(subprocess.check_output("
            "['git', 'diff', '--cached', '--name-only']))\n"
            "raise SystemExit(1)\n",
            encoding="utf-8",
        )
        Path("other").write_text("tracked")
        gate.git("add", str(reviewer), "other")
        gate.git(*identity, "commit", "-qm", "install synthetic blocking reviewer")
        baseline = gate.parent()
        Path("entry").write_text("modified entry")
        Path("other").write_text("modified other")
        gate.git("add", "other")

        for selection, expected in [
            ("--only", ["entry"]),
            ("--include", ["entry", "other"]),
        ]:
            with self.subTest(selection=selection):
                result = subprocess.run(
                    ["git", *identity, "-c", f"core.hooksPath={hook_path}",
                     "commit", selection, "-m", "candidate", "--", "entry"],
                    capture_output=True,
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(Path("reviewed-paths").read_text().splitlines(), expected)
                self.assertEqual(gate.parent(), baseline)
                if selection == "--only":
                    self.assertEqual(gate.git("diff", "--cached", "--name-only"), "other")

    def test_receipt_required_and_bound_to_tree_and_session(self):
        candidate = gate.snapshot()
        with self.assertRaisesRegex(ValueError, "缺少"):
            gate.review()
        gate.record(candidate["id"], "fixture", "session", "pass", "entry:1")
        self.assertEqual(gate.review(expected_session="session"), 0)
        with self.assertRaisesRegex(ValueError, "其他会话"):
            gate.review(expected_session="other")
        Path("entry").write_text("modified")
        self.assertEqual(gate.review(), 0)
        gate.git("add", "entry")
        with self.assertRaisesRegex(ValueError, "不一致"):
            gate.review()
        with self.assertRaisesRegex(ValueError, "已变化"):
            gate.record(candidate["id"], "fixture", "session", "pass", "entry:1")

    def test_block_and_blank_evidence(self):
        candidate = gate.snapshot()
        with self.assertRaises(ValueError):
            gate.record(candidate["id"], "fixture", "session", "pass", " ")
        gate.record(candidate["id"], "fixture", "session", "block", "entry:1")
        with self.assertRaisesRegex(ValueError, "未通过"):
            gate.review()

    def test_parent_and_merge_parents_bind_receipt(self):
        candidate = gate.snapshot()
        gate.record(candidate["id"], "fixture", "session", "pass", "entry:1")
        merge_head = Path(gate.git("rev-parse", "--git-path", "MERGE_HEAD"))
        merge_head.write_text(gate.parent() + "\n")
        with self.assertRaisesRegex(ValueError, "不一致"):
            gate.review()
        merge_head.unlink()
        gate.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "--allow-empty", "-qm", "new parent")
        with self.assertRaisesRegex(ValueError, "不一致"):
            gate.review()

    def test_agent_hook_checks_both_shell_payloads(self):
        root = Path(gate.__file__).resolve().parents[1]
        checker = Path("scripts/review_first_principle.py")
        checker.write_bytes(Path(gate.__file__).read_bytes())

        def run_hook(field, session):
            event = {
                "cwd": str(Path.cwd()),
                "session_id": session,
                "tool_input": {field: "git commit -m candidate"},
            }
            result = subprocess.run(
                [sys.executable, str(root / ".codex/review_before_commit.py")],
                input=json.dumps(event), capture_output=True, text=True, check=True,
            )
            if result.stdout:
                return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]
            return None

        for field in ("command", "cmd"):
            self.assertEqual(run_hook(field, "fixture"), "deny")
        candidate = gate.snapshot()
        gate.record(candidate["id"], "codex", "fixture", "pass", "entry:1")
        for field in ("command", "cmd"):
            self.assertIsNone(run_hook(field, "fixture"))
            self.assertEqual(run_hook(field, "other"), "deny")

    @unittest.skipUnless(os.name == "posix", "Git hook fixture uses a POSIX shell")
    def test_real_git_commit_requires_a_matching_pass(self):
        checker = Path("scripts/review_first_principle.py")
        checker.write_bytes(Path(gate.__file__).read_bytes())
        gate.git("add", str(checker))
        identity = ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid")
        gate.git(*identity, "commit", "-qm", "install receipt verifier")
        Path("entry").write_text("candidate")
        gate.git("add", "entry")
        hooks = Path(gate.__file__).resolve().parents[1] / ".githooks"
        command = ["git", *identity, "-c", f"core.hooksPath={hooks}",
                   "commit", "-qm", "candidate"]
        env = dict(os.environ, CODEX_SESSION_ID="fixture")

        def attempt():
            return subprocess.run(command, env=env, capture_output=True)

        candidate = gate.snapshot()
        self.assertNotEqual(attempt().returncode, 0)
        gate.record(candidate["id"], "codex", "other", "pass", "entry:1")
        self.assertNotEqual(attempt().returncode, 0)
        gate.record(candidate["id"], "codex", "fixture", "block", "entry:1")
        self.assertNotEqual(attempt().returncode, 0)
        gate.record(candidate["id"], "codex", "fixture", "pass", "entry:1")
        result = attempt()
        self.assertEqual(result.returncode, 0, result.stderr.decode())
