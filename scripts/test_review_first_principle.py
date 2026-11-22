"""Exercise the hook's real Git index handling with a deterministic reviewer."""
import contextlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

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

    def test_reviewer_timeout_blocks_without_reading_a_result(self):
        with patch.object(
            gate.subprocess, "run",
            side_effect=subprocess.TimeoutExpired("codex", gate.REVIEW_TIMEOUT_SECONDS),
        ) as run:
            with self.assertRaisesRegex(RuntimeError, "未完成"):
                gate.ask_codex(Path("candidate"), {})
        self.assertEqual(run.call_args.kwargs["timeout"], gate.REVIEW_TIMEOUT_SECONDS)

    def test_reviewer_failure_cannot_accept_a_pass_written_before_exit(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            work = root / "candidate"
            work.mkdir()

            def fail_after_output(*args, **kwargs):
                self.assertTrue(kwargs["check"])
                (root / "result.json").write_text(
                    '{"verdict":"pass","reason":"incomplete reviewer run"}',
                    encoding="utf-8",
                )
                raise subprocess.CalledProcessError(1, "codex")

            with patch.object(gate.subprocess, "run", side_effect=fail_after_output):
                with self.assertRaises(subprocess.CalledProcessError):
                    gate.ask_codex(work, {})

    def test_reviewer_success_without_result_still_blocks(self):
        with tempfile.TemporaryDirectory() as temporary:
            with patch.object(gate.subprocess, "run"):
                with self.assertRaises(FileNotFoundError):
                    gate.ask_codex(Path(temporary) / "candidate", {})

    def test_ambiguous_reviewer_receipt_cannot_replace_block_with_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            work = root / "candidate"
            work.mkdir()

            def write_receipt(*args, **kwargs):
                (root / "result.json").write_text(
                    '{"verdict":"block","verdict":"pass","reason":"ambiguous verdict"}',
                    encoding="utf-8",
                )

            with patch.object(gate.subprocess, "run", side_effect=write_receipt):
                with self.assertRaisesRegex(ValueError, "重复字段"):
                    gate.ask_codex(work, {})

    def test_selected_index_isolated_from_worktree_and_default_index(self):
        alternate = Path("alternate-index").resolve()
        with patch.dict(os.environ, GIT_INDEX_FILE=str(alternate)):
            gate.git("read-tree", "HEAD")
            Path("entry").write_text("candidate")
            gate.git("add", "entry")
            Path("entry").write_text("unstaged")
            Path("private").write_text("untracked")

            def inspect(work, env):
                self.assertEqual((work / "entry").read_text(), "candidate")
                self.assertFalse((work / "private").exists())
                self.assertNotIn("GIT_INDEX_FILE", env)
                staged = subprocess.check_output(["git", "show", ":entry"], cwd=work, env=env)
                self.assertEqual(staged, b"candidate")
                return {"verdict": "pass", "reason": "Reviewed entry"}

            with patch.object(gate, "ask_codex", side_effect=inspect):
                self.assertEqual(gate.review(), 0)

    def test_candidate_ignores_machine_git_configuration(self):
        config = Path("custom-gitconfig").resolve()
        config.write_text("[diff]\n\texternal = machine-local-diff\n")

        def inspect(work, env):
            self.assertEqual(env["GIT_CONFIG_GLOBAL"], os.devnull)
            self.assertEqual(env["GIT_CONFIG_NOSYSTEM"], "1")
            self.assertEqual(env["GIT_ATTR_NOSYSTEM"], "1")
            for name in ("diff.external", "review.injected"):
                lookup = subprocess.run(
                    ["git", "config", "--get", name], cwd=work, env=env,
                    capture_output=True,
                )
                self.assertEqual(lookup.returncode, 1)
            return {"verdict": "pass", "reason": "Reviewed exact tree"}

        with patch.dict(os.environ, {
            "GIT_CONFIG_GLOBAL": str(config),
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "review.injected",
            "GIT_CONFIG_VALUE_0": "true",
        }), patch.object(gate, "ask_codex", side_effect=inspect):
            self.assertEqual(gate.review(), 0)

    def test_index_change_invalidates_pass(self):
        def change_candidate(work, env):
            Path("entry").write_text("late change")
            gate.git("add", "entry")
            return {"verdict": "pass", "reason": "Earlier tree"}

        with patch.object(gate, "ask_codex", side_effect=change_candidate):
            with self.assertRaisesRegex(RuntimeError, "提交内容已改变"):
                gate.review()

    def test_bootstrap_parent_must_match_before_the_reviewer_runs(self):
        baseline = gate.parent()
        gate.git(
            "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
            "commit", "--allow-empty", "-qm", "moved before review",
        )
        with patch.object(gate, "ask_codex") as reviewer:
            with self.assertRaisesRegex(RuntimeError, "读取审查脚本后提交基线已改变"):
                gate.review(baseline)
            reviewer.assert_not_called()

    def test_parent_change_invalidates_pass_even_with_identical_tree(self):
        original_tree = gate.git("write-tree")

        def move_parent(work, env):
            gate.git(
                "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "commit", "--allow-empty", "-qm", "moved base",
            )
            self.assertEqual(gate.git("write-tree"), original_tree)
            return {"verdict": "pass", "reason": "Earlier parent"}

        with patch.object(gate, "ask_codex", side_effect=move_parent):
            with self.assertRaisesRegex(RuntimeError, "提交内容已改变"):
                gate.review()

    def test_merge_parent_change_invalidates_pass(self):
        base = gate.parent()
        tree = gate.git("write-tree")
        identity = ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid")
        incoming = gate.git(*identity, "commit-tree", tree, "-p", base, "-m", "incoming")
        replacement = gate.git(*identity, "commit-tree", tree, "-p", base, "-m", "replacement")
        merge_head = Path(gate.git("rev-parse", "--git-path", "MERGE_HEAD"))
        merge_head.write_text(incoming + "\n")

        def replace_incoming(work, env):
            merge_head.write_text(replacement + "\n")
            self.assertEqual(gate.parent(), base)
            self.assertEqual(gate.git("write-tree"), tree)
            return {"verdict": "pass", "reason": "Earlier merge parents"}

        with patch.object(gate, "ask_codex", side_effect=replace_incoming):
            with self.assertRaisesRegex(RuntimeError, "提交内容已改变"):
                gate.review()

    def test_invalid_reviewer_contract_stops_commit(self):
        for result in (
            None,
            {"reason": "No verdict"},
            {"verdict": "unknown", "reason": "Invalid verdict"},
            {"verdict": "pass", "reason": " ", "unexpected": True},
            {"verdict": "pass", "reason": "Reviewed entry", "unexpected": True},
        ):
            with self.subTest(result=result):
                with patch.object(gate, "ask_codex", return_value=result):
                    with self.assertRaises(ValueError):
                        gate.review()

    def test_missing_evidence_or_block_stops_commit(self):
        with patch.object(gate, "ask_codex", return_value={"verdict": "pass"}):
            with self.assertRaises(ValueError):
                gate.review()
        with patch.object(gate, "ask_codex", return_value={"verdict": "block", "reason": "Violation"}):
            self.assertEqual(gate.review(), 1)
