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
        Path("entry").write_text("base")
        gate.git("add", "entry")
        gate.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "core.hooksPath=.unused", "commit", "-qm", "base")

    def test_reviewer_timeout_blocks_without_reading_a_result(self):
        with patch.object(
            gate.subprocess, "run",
            side_effect=subprocess.TimeoutExpired("codex", gate.REVIEW_TIMEOUT_SECONDS),
        ) as run:
            with self.assertRaisesRegex(RuntimeError, "未完成"):
                gate.ask_codex(Path("candidate"), {})
        self.assertEqual(run.call_args.kwargs["timeout"], gate.REVIEW_TIMEOUT_SECONDS)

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
