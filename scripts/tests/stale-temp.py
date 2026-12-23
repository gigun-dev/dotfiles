#!/usr/bin/env python3
"""Run stale-temp.nu against disposable folders: only provably idle ones may be removed."""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "nix/packages/stale-temp/stale-temp.nu"
SESSION = "00000000-0000-4000-8000-000000000001"


# ctime cannot be set back, so "idle" is produced by waiting past a short window instead.
@unittest.skipUnless(sys.platform == "darwin", "uses macOS lsof, ps and find")
class StaleTemp(unittest.TestCase):
    def setUp(self):
        self.base = Path(tempfile.mkdtemp(prefix="stale-temp-test-")).resolve()
        self.addCleanup(shutil.rmtree, self.base, True)
        self.temp = self.base / "T"
        self.scratch = self.base / "claude"
        self.home = self.base / "home"
        self.logs = self.home / ".claude/projects/p"
        for path in (self.temp, self.scratch / "p", self.logs):
            path.mkdir(parents=True)
        # Minutes instead of hours: the unit is the only thing changed in the copy.
        source = SCRIPT.read_text()
        self.assertEqual(source.count("$hours * 60"), 1)
        self.script = self.base / "stale-temp.nu"
        self.script.write_text(source.replace("$hours * 60", "$hours"))

    def folder(self, name, root=None):
        path = (root or self.temp) / name
        path.mkdir()
        (path / "data").write_text("x")
        return path

    def run_script(self, *args, **env):
        base = {k: v for k, v in os.environ.items()
                if k not in ("CLAUDE_CODE_SESSION_ID", "CODEX_THREAD_ID")}
        return subprocess.run(
            # An agent's shell carries the same paths in its own arguments.
            ["/bin/sh", "-c", 'nu "$@"; exit $?', "sh", "--no-config-file", self.script, "--temp-dir", self.temp,
             "--scratch-dir", self.scratch, "--min-mb", "0", "--hours", "1", *args],
            env={**base, "HOME": str(self.home), **env}, text=True, capture_output=True)

    def states(self, *args, **env):
        result = self.run_script(*args, **env)
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = [line.split("\t") for line in result.stdout.splitlines()]
        return {Path(row[-1]).name: row[0] for row in rows}

    def test_lifecycle(self):
        names = ["idle", "opened", "command", "mention", "ownlog", "second"]
        paths = {n: self.folder(f"tmp.{n}AAAA") for n in names}
        session = self.folder(SESSION, self.scratch / "p")
        self.folder("com.apple.example")
        old = time.time() - 86400
        os.utime(paths["idle"] / "data", (old, old))

        # A restored old mtime must not hide a folder created just now.
        self.assertEqual(set(self.states().values()), {"kept: used in the last 1h"})
        result = self.run_script("--remove", paths["idle"])
        self.assertIn("kept: used", result.stdout)
        self.assertTrue(paths["idle"].exists())

        time.sleep(70)
        (self.logs / "other.jsonl").write_text(f"cd {paths['mention']}\n")
        (self.logs / f"{SESSION}.jsonl").write_text(f"ls {paths['ownlog']}\n")
        holder = subprocess.Popen(["/bin/sleep", "900"], cwd=paths["opened"], start_new_session=True)
        named = subprocess.Popen(["/bin/sh", "-c", "sleep 900; :", str(paths["command"])],
                                 start_new_session=True)
        for process in (holder, named):
            self.addCleanup(process.wait)
            self.addCleanup(os.killpg, process.pid, signal.SIGKILL)

        states = self.states(CLAUDE_CODE_SESSION_ID=SESSION)
        self.assertNotIn("com.apple.example", states)
        self.assertEqual(states[paths["idle"].name], "would remove: idle for 1h")
        self.assertEqual(states[paths["ownlog"].name], "would remove: idle for 1h")
        self.assertIn("open files", states[paths["opened"].name])
        self.assertIn("running process", states[paths["command"].name])
        self.assertIn("named by a session", states[paths["mention"].name])
        self.assertEqual(states[session.name], "kept: current session")
        self.assertTrue(all(path.exists() for path in paths.values()))

        # Use between the report and the removal keeps the folder.
        (paths["second"] / "new").write_text("x")
        result = self.states("--remove", paths["idle"], paths["second"], paths["opened"])
        self.assertEqual(result[paths["idle"].name], "removed")
        self.assertIn("kept: used", result[paths["second"].name])
        self.assertIn("open files", result[paths["opened"].name])
        self.assertFalse(paths["idle"].exists())
        self.assertTrue(paths["second"].exists() and paths["opened"].exists())

    def test_refuses_other_paths(self):
        target = self.folder("com.apple.example")
        link = self.temp / "tmp.linkAAAA"
        link.symlink_to(self.home)
        for path in (target, link, self.temp, self.home, self.temp / "tmp.missing1"):
            with self.subTest(path=path):
                result = self.run_script("--remove", path)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("not a temporary folder", result.stderr)
        self.assertTrue(target.exists() and self.home.exists())

    def test_requires_explicit_paths(self):
        path = self.folder("tmp.idleAAAA")
        self.assertNotEqual(self.run_script("--remove").returncode, 0)
        self.assertNotEqual(self.run_script(path).returncode, 0)
        self.assertTrue(path.exists())


if __name__ == "__main__":
    unittest.main()
