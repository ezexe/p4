#!/usr/bin/env python3
"""test_keeper.py: p4-temportal's p4conf.py: the store's layout and its move, the settings keeper and its record, the
watch, and the P4_* variables of its sections.

    python -m pytest tests/p4-temportal/test_keeper.py
"""

import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

# the folder of the code these tests run
SRC = Path(__file__).resolve().parents[2] / "plugins" / "p4-temportal" / "hooks"
sys.path.insert(0, str(SRC))
import p4conf  # noqa: E402
import store  # noqa: E402

PLUGINS = SRC.parents[1]
# What the keeper writes as plansDirectory in a project that holds its own store: the store's folder of plan files,
# from the project's root.
PLANS = ".claude/p4/temportal/plan-planner"


class Layout(unittest.TestCase):
    def setUp(self):
        self.p4 = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.p4, True)

    def read(self, record=False):
        """p4.json as written, without load's record of the defaults it wrote unless `record`."""
        with open(p4conf.path(self.p4), encoding="utf-8") as f:
            d = json.load(f)
        if not record:
            d.pop(p4conf.WRITTEN, None)
        return d

    def test_a_memory_at_the_top_moves_under_temportal_at_a_start(self):
        """A store with memory/ at the top, one of its files differing from temportal/memory/'s, is moved by a start:
        the older copy is set aside in temportal/.layout-conflicts/memory/ and the move is committed."""
        import subprocess
        import time
        git = lambda *a: subprocess.run(["git", "-C", self.p4, *a], capture_output=True, text=True, check=True).stdout
        top, new = os.path.join(self.p4, "memory", "x.md"), p4conf.sub(self.p4, "memory", "x.md")
        other = os.path.join(self.p4, "memory", "y.md")
        for f, text, age in ((top, "old", 100), (new, "new", 0), (other, "y", 0)):
            os.makedirs(os.path.dirname(f), exist_ok=True)
            with open(f, "w", encoding="utf-8") as h:
                h.write(text)
            os.utime(f, (time.time() - age, time.time() - age))
        git("init", "-q")
        git("add", "-A")
        git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "before")
        lines = p4conf.migrate_layout(self.p4)
        self.assertTrue(any("memory" in l for l in lines), lines)
        self.assertNotIn("memory", os.listdir(self.p4))
        with open(new, encoding="utf-8") as h:
            self.assertEqual(h.read(), "new")
        self.assertTrue(os.path.isfile(p4conf.sub(self.p4, "memory", "y.md")))
        aside = os.path.join(self.p4, "temportal", p4conf.LAYOUT_CONFLICTS, "memory", "x.md")
        with open(aside, encoding="utf-8") as h:
            self.assertEqual(h.read(), "old")
        self.assertEqual(git("status", "--porcelain", "--", "memory", "temportal/memory"), "")
        self.assertIn("layout", git("log", "-1", "--format=%s"))

    def store(self, places=("memory",), n=20):
        """A git store with `n` tracked files in each earlier place -> a git function on it."""
        import subprocess
        git = lambda *a: subprocess.run(["git", "-C", self.p4, *a], capture_output=True, text=True, check=True).stdout
        for place in places:
            for i in range(n):
                f = os.path.join(self.p4, place, f"a{i}.md")
                os.makedirs(os.path.dirname(f), exist_ok=True)
                with open(f, "w", encoding="utf-8") as h:
                    h.write(str(i))
        with open(os.path.join(self.p4, ".gitignore"), "w", encoding="utf-8") as h:
            h.write("memory/*.tmp\n")
        git("init", "-q")
        git("add", "-A")
        git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "before")
        return git

    def cut(self, name, at=1):
        """Run a start whose `name` is cut at its `at`-th call, as a hook's timeout cuts it."""
        real, calls = getattr(p4conf, name), []

        def killed(*a, **k):
            calls.append(1)
            if len(calls) >= at:
                raise KeyboardInterrupt("the hook's timeout")
            return real(*a, **k)
        setattr(p4conf, name, killed)
        try:
            with self.assertRaises(KeyboardInterrupt):
                p4conf.migrate_layout(self.p4)
        finally:
            setattr(p4conf, name, real)

    def test_a_move_cut_before_its_commit_is_committed_at_the_next_start(self):
        """A start hook killed after the renames and before the commit leaves the move for the next start, which finds
        nothing left to move and still commits it."""
        git = self.store()
        self.cut("_commit_journal")
        self.assertNotIn("memory", os.listdir(self.p4), "the renames were done")
        self.assertNotEqual(git("status", "--porcelain"), "", "and not committed")
        p4conf.migrate_layout(self.p4)
        self.assertEqual(git("status", "--porcelain"), "")
        self.assertIn("layout", git("log", "-1", "--format=%s"))
        self.assertEqual(len(git("ls-files", "temportal/memory").split()), 20)
        self.assertFalse(os.path.exists(p4conf._pending_path(self.p4)))

    def test_a_commit_that_returns_without_committing_keeps_the_record(self):
        git = self.store()
        real = p4conf.subprocess.run

        def no_ref(cmd, *a, **k):
            if "update-ref" in cmd:
                return p4conf.subprocess.CompletedProcess(cmd, 1, b"", b"cannot lock ref")
            return real(cmd, *a, **k)
        p4conf.subprocess.run = no_ref
        try:
            p4conf.migrate_layout(self.p4)
        finally:
            p4conf.subprocess.run = real
        self.assertTrue(os.path.isfile(p4conf._pending_path(self.p4)), "kept until the commit is in HEAD")
        self.assertNotIn("layout", git("log", "-1", "--format=%s"))
        p4conf.migrate_layout(self.p4)
        self.assertIn("layout", git("log", "-1", "--format=%s"))
        self.assertEqual(git("status", "--porcelain"), "")

    def test_an_edit_between_two_starts_stays_out_of_the_layout_commit(self):
        """The commit holds what the move wrote: a file edited at its new place and a .gitignore edited after the
        rewrite, between the cut start and the next, stay uncommitted."""
        git = self.store()
        self.cut("_commit_journal")
        moved = p4conf.sub(self.p4, "memory", "a3.md")
        with open(moved, "w", encoding="utf-8") as h:
            h.write("edited after the move")
        with open(os.path.join(self.p4, ".gitignore"), "a", encoding="utf-8") as h:
            h.write("edited.tmp\n")
        p4conf.migrate_layout(self.p4)
        self.assertIn("layout", git("log", "-1", "--format=%s"))
        self.assertEqual(git("show", "HEAD:temportal/memory/a3.md"), "3")
        self.assertEqual(git("show", "HEAD:.gitignore"), "temportal/memory/*.tmp\n")
        self.assertEqual(sorted(git("status", "--porcelain").split()), [".gitignore", "M", "M", "temportal/memory/a3.md"])

    def test_a_start_cut_in_its_renames_is_finished_and_committed_at_the_next(self):
        git = self.store(places=("memory", "temportal/plans"))
        self.cut("_move", at=2)
        self.assertNotIn("memory", os.listdir(self.p4), "the first place moved")
        self.assertIn("plans", os.listdir(os.path.join(self.p4, "temportal")), "the second not")
        p4conf.migrate_layout(self.p4)
        self.assertEqual(git("status", "--porcelain"), "")
        self.assertEqual(len(git("ls-files", "temportal/plan-planner", "temportal/memory").split()), 40)
        self.assertEqual(git("ls-files", "memory", "temportal/plans"), "")

    def test_a_failed_ignore_check_commits_no_untracked_file_and_keeps_the_record(self):
        git = self.store()
        with open(os.path.join(self.p4, "memory", "cache.bin"), "w", encoding="utf-8") as h:
            h.write("never tracked")
        real = p4conf.subprocess.run

        def broken(cmd, *a, **k):
            if "check-ignore" in cmd:
                return p4conf.subprocess.CompletedProcess(cmd, 128, b"", b"fatal")
            return real(cmd, *a, **k)
        p4conf.subprocess.run = broken
        try:
            p4conf.migrate_layout(self.p4)
        finally:
            p4conf.subprocess.run = real
        self.assertTrue(os.path.isfile(p4conf._pending_path(self.p4)))
        self.assertNotIn("layout", git("log", "-1", "--format=%s"))
        p4conf.migrate_layout(self.p4)
        self.assertIn("temportal/memory/cache.bin", git("ls-files", "temportal/memory").split())

    def test_an_edit_to_gitignore_before_the_start_stays_out_of_the_layout_commit(self):
        git = self.store()
        with open(os.path.join(self.p4, ".gitignore"), "a", encoding="utf-8") as h:
            h.write("mine.tmp" + chr(10))
        p4conf.migrate_layout(self.p4)
        self.assertEqual(git("show", "HEAD:.gitignore"), "temportal/memory/*.tmp" + chr(10))
        self.assertEqual(git("status", "--porcelain"), " M .gitignore" + chr(10))
        with open(os.path.join(self.p4, ".gitignore"), encoding="utf-8") as h:
            self.assertEqual(h.read(), "temportal/memory/*.tmp" + chr(10) + "mine.tmp" + chr(10))

    def test_a_record_with_a_half_written_last_line_is_still_committed(self):
        git = self.store()
        self.cut("_commit_journal")
        with open(p4conf._pending_path(self.p4), "a", encoding="utf-8") as h:
            h.write('{"m": ["memory/a1')
        p4conf.migrate_layout(self.p4)
        self.assertFalse(os.path.exists(p4conf._pending_path(self.p4)))
        self.assertEqual(git("status", "--porcelain"), "")

    def test_a_worktree_records_its_move_in_its_own_git_directory(self):
        import subprocess
        self.store()
        wt = os.path.join(self.p4, "..", os.path.basename(self.p4) + "-wt")
        self.addCleanup(shutil.rmtree, wt, True)
        subprocess.run(["git", "-C", self.p4, "worktree", "add", "-q", wt], capture_output=True, check=True)
        gd = subprocess.run(["git", "-C", wt, "rev-parse", "--absolute-git-dir"], capture_output=True, text=True,
                            check=True).stdout.strip()
        self.assertEqual(os.path.normcase(os.path.normpath(p4conf._pending_path(wt))),
                         os.path.normcase(os.path.normpath(os.path.join(gd, p4conf.PENDING))))
        self.p4 = wt
        git = lambda *a: subprocess.run(["git", "-C", wt, *a], capture_output=True, text=True, check=True).stdout
        self.cut("_commit_journal")
        p4conf.migrate_layout(wt)
        self.assertEqual(git("status", "--porcelain"), "")
        self.assertEqual(len(git("ls-files", "temportal/memory").split()), 20)

    def test_a_held_layout_lock_is_given_up_within_a_hook_timeout(self):
        import time
        lock = os.path.join(self.p4, "lock")
        open(lock, "w").close()
        t = time.monotonic()
        self.assertFalse(p4conf._take(lock))
        self.assertLess(time.monotonic() - t, 10, "recall gives up the lock within its own 10-second hook timeout")

    def test_the_notebook_and_saved_code_of_an_earlier_store_stay_where_they_are(self):
        """A store an earlier copy kept a notebook and saved code in: the layout move takes memory/ from the top and
        temportal/plans, and leaves every notebook and src folder, at the top and in temportal/, with each file and
        each .gitignore line that names one."""
        left = ["scratchpad/a.md", "src/b.py", "temportal/scratchpad/c.md", "temportal/notebook/d.md",
                "temportal/notebook/.out/run.log", "temportal/src/e.py"]
        moved = {"memory/m.md": "temportal/memory/m.md", "temportal/plans/p.md": "temportal/plan-planner/p.md"}
        for rel in [*left, *moved]:
            f = Path(self.p4, rel)
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(rel, encoding="utf-8")
        ignore = "temportal/notebook/.out/\ntemportal/scratchpad/.out/\nsrc/*.tmp\nscratchpad/x\n"
        Path(self.p4, ".gitignore").write_text(ignore, encoding="utf-8")
        before = {rel: os.path.getmtime(os.path.join(self.p4, rel)) for rel in left}
        lines = p4conf.migrate_layout(self.p4, commit=False)
        self.assertEqual(len(lines), 2, lines)
        self.assertFalse(any("notebook" in l or "scratchpad" in l or "src" in l for l in lines), lines)
        for rel in left:
            self.assertEqual(Path(self.p4, rel).read_text(encoding="utf-8"), rel)
            self.assertEqual(os.path.getmtime(os.path.join(self.p4, rel)), before[rel], rel)
        for old, new in moved.items():
            self.assertFalse(os.path.exists(os.path.join(self.p4, old)), old)
            self.assertEqual(Path(self.p4, new).read_text(encoding="utf-8"), old)
        self.assertEqual(Path(self.p4, ".gitignore").read_text(encoding="utf-8"), ignore)
        self.assertEqual(p4conf.migrate_layout(self.p4, commit=False), [], "and nothing is left to move")



def _git(cwd, *args):
    import subprocess
    return subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, timeout=60)


def _make_store(project):
    """A store as a test of the keeper needs it: the folder `.claude/p4` and its p4.json, by p4conf.load. These tests
    check the keeper and not the maker, which is p4-temportal's store.py."""
    p4 = os.path.join(project, ".claude", "p4")
    os.makedirs(p4, exist_ok=True)
    p4conf.migrate_layout(p4)
    p4conf.load(p4)


class ClaudeSettings(unittest.TestCase):
    """ezexe/p4#246: the store keeps the Claude Code settings it relies on in the project's local settings file."""

    def setUp(self):
        from unittest import mock
        self.tmp = tempfile.mkdtemp(prefix="p4-settings-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.project = os.path.join(self.tmp, "proj")
        os.makedirs(self.project)
        env = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": os.path.join(self.tmp, "config")})
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop("CLAUDE_PROJECT_DIR", None)
        os.environ.pop("CLAUDE_PID", None)

    def local(self, root=None):
        return os.path.join(root or self.project, ".claude", "settings.local.json")

    def read(self, p):
        with open(p, encoding="utf-8") as f:
            return json.load(f)

    def memory(self, root=None):
        return os.path.abspath(os.path.join(root or self.project, ".claude", "p4", "temportal", "memory")).replace(
            "\\", "/")

    def record(self, root=None):
        return os.path.join(root or self.project, ".claude", "p4", "claude-settings.json")

    def test_a_stores_first_start_writes_autoMemoryDirectory_and_leaves_a_users_key(self):
        """A fresh git repository whose local file holds only a key of the user's: the layout hook's first start
        adds autoMemoryDirectory naming the store's memory folder after it, and plansDirectory naming the store's
        plans folder, keeps the user's key, and records only its own keys in the store's ignored record."""
        _git(self.project, "init", "-q")
        os.makedirs(os.path.dirname(self.local()))
        with open(self.local(), "w", encoding="utf-8") as f:
            json.dump({"spinnerTipsEnabled": False}, f)
        _make_store(self.project)
        got = self.read(self.local())
        self.assertEqual({k: got[k] for k in ("spinnerTipsEnabled", "autoMemoryDirectory", "plansDirectory")},
                         {"spinnerTipsEnabled": False, "autoMemoryDirectory": self.memory(),
                          "plansDirectory": PLANS})
        self.assertEqual(list(got), ["spinnerTipsEnabled", "autoMemoryDirectory", "plansDirectory"],
                         "the user's keys keep their order, and a store whose file asks for nothing gets no rule")
        self.assertTrue(os.path.isfile(self.record()), "the record is .claude/p4/claude-settings.json")
        rec = Path(self.record()).read_text(encoding="utf-8")
        self.assertIn("autoMemoryDirectory", rec)
        self.assertNotIn("spinnerTipsEnabled", rec)
        before = (Path(self.local()).read_bytes(), os.stat(self.local()).st_mtime_ns)
        p4conf.keep_settings(self.project)
        self.assertEqual((Path(self.local()).read_bytes(), os.stat(self.local()).st_mtime_ns), before,
                         "a check that changes nothing writes nothing")

    def test_a_key_changed_by_hand_leaves_the_record_and_is_never_written_again(self):
        _make_store(self.project)
        self.assertEqual(self.read(self.local())["autoMemoryDirectory"], self.memory())
        d = self.read(self.local())
        d["autoMemoryDirectory"] = "D:/elsewhere/memory"
        with open(self.local(), "w", encoding="utf-8") as f:
            json.dump(d, f)
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["autoMemoryDirectory"], "D:/elsewhere/memory")
        self.assertNotIn("autoMemoryDirectory", Path(self.record()).read_text(encoding="utf-8"))

    def test_the_local_file_is_written_beside_the_project_file_on_windows(self):
        """On Windows Claude Code reads the local file in the session's own folder, so a session started in a
        worktree gets the key in that worktree's file, naming the main checkout's store."""
        main = self.project
        _git(main, "init", "-q")
        with open(os.path.join(main, "a.txt"), "w", encoding="utf-8") as f:
            f.write("a\n")
        _git(main, "add", "a.txt")
        _git(main, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "a")
        wt = os.path.join(self.tmp, "wt")
        self.assertEqual(_git(main, "worktree", "add", "-q", wt, "-b", "wt").returncode, 0)
        os.makedirs(os.path.join(main, ".claude", "p4"))
        p4conf.keep_settings(wt, platform="win32")
        self.assertEqual(self.read(self.local(wt))["autoMemoryDirectory"], self.memory(main))
        self.assertFalse(os.path.exists(self.local(main)), "the main checkout's file is not the one Windows reads")
        self.assertEqual(_git(wt, "check-ignore", "-q", ".claude/settings.local.json").returncode, 0,
                         "the file p4 created is kept out of git")
        p4conf.keep_settings(wt, platform="linux")
        self.assertEqual(self.read(self.local(main))["autoMemoryDirectory"], self.memory(main),
                         "elsewhere the main checkout's root holds it")

    def owned(self):
        """The keys the record holds as p4's, for every local file it kept."""
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        return {k for keys in (rec.get("files") or {}).values() for k in keys}

    def test_plansDirectory_names_the_stores_plans_folder_from_the_project_root(self):
        """settings-reference.md gives plansDirectory as "a path relative to the project root", so the keeper writes
        the store's temportal/plan-planner as one, with forward slashes, after autoMemoryDirectory, and records it as its
        own. A store whose claude section sets it false gets none, and one that had it loses it."""
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertEqual(got["plansDirectory"], PLANS)
        self.assertEqual(PLANS, ".claude/p4/" + p4conf.PLANS)
        self.assertEqual(list(got)[:2], ["autoMemoryDirectory", "plansDirectory"])
        self.assertIn("plansDirectory", self.owned())
        _write(p4conf.path(p4), {"claude": {"plansDirectory": False}})
        p4conf.keep_settings(self.project)
        self.assertNotIn("plansDirectory", self.read(self.local()))
        self.assertNotIn("plansDirectory", self.owned())
        self.assertIn("autoMemoryDirectory", self.read(self.local()), "the other key stays")

    def test_plansDirectory_is_left_where_a_choice_is_made_elsewhere_or_by_hand(self):
        """A user settings file that names a folder for plans keeps its choice, which a local value would override,
        and a local value set by hand leaves the record and is never written again."""
        conf = os.environ["CLAUDE_CONFIG_DIR"]
        _write(os.path.join(conf, "settings.json"), {"plansDirectory": "plans"})
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        p4conf.keep_settings(self.project)
        self.assertNotIn("plansDirectory", self.read(self.local()))
        os.remove(os.path.join(conf, "settings.json"))
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["plansDirectory"], PLANS)
        d = self.read(self.local())
        d["plansDirectory"] = "docs/plans"
        _write(self.local(), d)
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["plansDirectory"], "docs/plans")
        self.assertNotIn("plansDirectory", self.owned())

    def test_a_plansDirectory_the_keeper_wrote_for_temportal_plans_takes_the_new_folder(self):
        """KEEPER 12 and GEN 12 came with the plans folder's move to temportal/plan-planner: a value an earlier keeper
        wrote and recorded at GEN 11 takes the new folder at the next whole check, a copy of GEN 11 leaves the new
        value to the copy that wrote it, and a value a person set stays as it is."""
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        p4conf.keep_settings(self.project)
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        name = p4conf.fwd(self.local())
        rec["files"][name]["plansDirectory"] = {"v": ".claude/p4/temportal/plans", "gen": 11}
        rec["kept"][name]["keeper"] = 11
        _write(self.record(), rec)
        d = self.read(self.local())
        d["plansDirectory"] = ".claude/p4/temportal/plans"
        _write(self.local(), d)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["plansDirectory"], PLANS)
        self.assertIn("plansDirectory", self.owned())
        old = p4conf.GEN
        try:
            p4conf.GEN = 11
            p4conf.PLANS = "temportal/plans"
            p4conf.keep_settings(self.project)
        finally:
            p4conf.GEN = old
            p4conf.PLANS = p4conf.LAYOUT["plans"]
        self.assertEqual(self.read(self.local())["plansDirectory"], PLANS, "an older copy leaves the newer value")
        d = self.read(self.local())
        d["plansDirectory"] = ".claude/p4/temportal/plans"
        _write(self.local(), d)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["plansDirectory"], ".claude/p4/temportal/plans",
                         "a value a person set is left as it is")
        self.assertNotIn("plansDirectory", self.owned())

    def test_a_list_key_that_is_no_list_leaves_no_part_in_the_record(self):
        """_keep_rules returns where `permissions.allow` holds no list, and the record then keeps no empty part of
        its own for that key, and the key stays as it is."""
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        _write(self.local(), {"permissions": {"allow": "Bash(ls)"}})
        p4conf.keep_settings(self.project)
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        self.assertNotIn("rules", rec)
        self.assertEqual(self.read(self.local())["permissions"]["allow"], "Bash(ls)")

    def test_plansDirectory_is_not_written_for_a_store_outside_the_project(self):
        """A session started in a worktree on Windows has a local file of its own and the main checkout's store,
        which lies outside the worktree. settings-reference.md says a plansDirectory that resolves outside the project
        root falls back to ~/.claude/plans, so the worktree's file gets no such key, and the main checkout's gets it."""
        main = self.project
        _git(main, "init", "-q")
        with open(os.path.join(main, "a.txt"), "w", encoding="utf-8") as f:
            f.write("a\n")
        _git(main, "add", "a.txt")
        _git(main, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "a")
        wt = os.path.join(self.tmp, "wt")
        self.assertEqual(_git(main, "worktree", "add", "-q", wt, "-b", "wt").returncode, 0)
        p4 = os.path.join(main, ".claude", "p4")
        os.makedirs(p4)
        p4conf.keep_settings(wt, platform="win32")
        self.assertEqual((self.read(self.local(wt)).get("plansDirectory"), self.read(self.local(wt))["autoMemoryDirectory"]),
                         (None, self.memory(main)))
        self.assertIsNone(p4conf.plans_dir(p4, self.local(wt)))
        self.assertEqual(p4conf.plans_dir(p4, self.local(main)), PLANS)
        p4conf.keep_settings(main, platform="win32")
        self.assertEqual(self.read(self.local(main))["plansDirectory"], PLANS)

    def test_an_older_copy_leaves_plansDirectory_to_the_copy_that_wrote_it(self):
        """Two installed copies at once: one from before the key, of a lower GEN, does not write plansDirectory and
        removes a key of the record it no longer owns. It leaves this one, which a copy of a higher GEN wrote, so
        the two copies never rewrite the file in turn. GEN was raised to 11 with the key for that."""
        from unittest import mock
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        p4conf.keep_settings(self.project)
        before = self.read(self.local())
        self.assertEqual(before["plansDirectory"], PLANS)
        self.assertGreaterEqual(p4conf.GEN, 11)
        with mock.patch.object(p4conf, "WRITES", ("autoMemoryDirectory", "attribution.commit")), \
                mock.patch.object(p4conf, "plans_dir", lambda *a: None), \
                mock.patch.object(p4conf, "GEN", p4conf.GEN - 1):
            p4conf.keep_settings(self.project)
            self.assertEqual(self.read(self.local()), before, "the older copy leaves the key")
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local()), before)
        self.assertIn("plansDirectory", self.owned())

    def test_the_keeper_reads_the_managed_settings_by_the_method_and_name_the_hooks_module_uses(self):
        """The keeper takes the managed settings from the hooks module by the method and under the name the code
        uses."""
        module = (PLUGINS / "p4-temportal" / "hooks" / "register.ts").read_text(encoding="utf-8")
        self.assertIn("$.settings.read({ source })", module)
        self.assertIn(f"const HANDED = '{p4conf.HANDED_KEY}'", module)

    def test_another_folder_named_by_the_user_is_left_to_win(self):
        """A user file naming another folder: no local key, which would override that choice."""
        conf = os.environ["CLAUDE_CONFIG_DIR"]
        os.makedirs(conf)
        with open(os.path.join(conf, "settings.json"), "w", encoding="utf-8") as f:
            json.dump({"autoMemoryDirectory": "D:/mine"}, f)
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        p4conf.keep_settings(self.project)
        self.assertNotIn("autoMemoryDirectory", self.read(self.local()))

    def test_a_key_of_the_security_class_is_named_and_never_written(self):
        """ezexe/p4#246: a permission key a store wants is named with its value and not written; the commit
        attribution is written only when the store gives a text."""
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        with open(p4conf.path(p4), "w", encoding="utf-8") as f:
            json.dump({"claude": {"attribution.commit": "Co-Authored-By: x <x@x>",
                                  "permissions.allow": ["Bash(ls *)"]}}, f)
        out = p4conf.keep_settings(self.project, tell=True)
        got = self.read(self.local())
        self.assertEqual(got["attribution"], {"commit": "Co-Authored-By: x <x@x>"})
        self.assertNotIn("Bash(ls *)", (got.get("permissions") or {}).get("allow", []),
                         "a store's own permission key is never written")
        self.assertTrue(any("permissions.allow" in a and "Bash(ls *)" in a for a in out["asks"]), out)
        self.assertEqual(p4conf.keep_settings(self.project, tell=True)["asks"], [], "named once for one value")

    def earlier(self, local, record, lists=None):
        """A store an earlier keeper kept: the local file `local`, and a record whose rule parts own `record`, by part,
        and whose LISTS part holds `lists`, where given."""
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4, exist_ok=True)
        _write(self.local(), local)
        name = p4conf.fwd(p4conf.settings_file(self.project))
        rec = {part: {name: {"entries": entries, "hand": [], "gen": 18}} for part, entries in record.items()}
        if lists is not None:
            rec["lists"] = {name: lists}
        _write(self.record(), rec)
        return p4

    def test_the_rules_an_earlier_keeper_wrote_go_at_the_next_whole_check_and_a_persons_stay(self):
        """take_rules: each allow, ask and deny entry the record holds is taken out of its list, a list p4 made goes
        with its key, a person's rules stay first and in order, and the record keeps no rule part for the file."""
        self.earlier({"permissions": {"allow": ["Bash(npm test)", "Edit", "mcp__x__y"], "ask": ["mcp__a__b"],
                                      "deny": ["Bash(rm *)", "mcp__c__d"]}},
                     {"rules": ["Edit"], "toolRules": ["mcp__x__y"], "askRules": ["mcp__a__b"], "denyRules": ["mcp__c__d"]},
                     {"permissions.ask": True, "permissions.deny": False})
        p4conf.keep_settings(self.project, platform="linux")
        got = self.read(self.local())["permissions"]
        self.assertEqual(got, {"allow": ["Bash(npm test)"], "deny": ["Bash(rm *)"]})
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        for part in [p for p, _ in p4conf.RULE_PARTS] + ["lists"]:
            self.assertNotIn(part, rec, part)

    def test_a_config_change_takes_no_rule_out(self):
        """At a ConfigChange the keeper looks only at the keys the record owns: the rules stay for the next start."""
        self.earlier({"permissions": {"allow": ["Edit"]}}, {"generalRules": ["Edit"]})
        p4conf.keep_settings(self.project, platform="linux", owned_only=True)
        self.assertEqual(self.read(self.local())["permissions"]["allow"], ["Edit"])
        p4conf.keep_settings(self.project, platform="linux")
        self.assertNotIn("permissions", self.read(self.local()))

    def test_a_list_with_no_lists_entry_goes_where_it_held_only_p4s_rules(self):
        """A record from before LISTS: a list that held nothing but p4's entries was p4's making and goes with its
        key; a list that holds a person's rule beside them keeps that rule."""
        self.earlier({"permissions": {"allow": ["Write"], "ask": ["Bash(git push *)", "mcp__a__b"]}},
                     {"generalRules": ["Write"], "askRules": ["mcp__a__b"]})
        p4conf.keep_settings(self.project, platform="linux")
        self.assertEqual(self.read(self.local())["permissions"], {"ask": ["Bash(git push *)"]})

    def test_set_key_keeps_every_other_setting_and_a_later_load_never_moves_it(self):
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        p4conf.set_key(p4, "temportal.cache", {"x": {"max_age_days": 5}})
        p4conf.set_key(p4, "temportal.compact_at", 50)
        for _ in range(2):
            got = p4conf.load(p4)
        self.assertEqual(got["temportal"]["compact_at"], 50)
        self.assertEqual(got["temportal"]["cache"]["x"], {"max_age_days": 5})

    def test_the_users_autoMemoryEnabled_is_never_touched(self):
        """autoMemoryEnabled is ezexe's switch: a local `false` stays after two checks and the record never names it,
        while autoMemoryDirectory beside it stays p4's."""
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        with open(self.local(), "w", encoding="utf-8") as f:
            json.dump({"autoMemoryDirectory": self.memory(), "autoMemoryEnabled": False}, f)
        for _ in range(2):
            p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertIs(got["autoMemoryEnabled"], False)
        self.assertEqual(got["autoMemoryDirectory"], self.memory())
        rec = Path(self.record()).read_text(encoding="utf-8")
        self.assertNotIn("autoMemoryEnabled", rec)
        self.assertIn("autoMemoryDirectory", rec)

    def test_the_default_memory_folder_comes_along_before_the_first_write(self):
        """What Claude Code wrote in its own memory folder is copied into the store's before autoMemoryDirectory points
        there: nothing is deleted, and on a clash the store's copy stays and the other goes beside it."""
        conf = os.environ["CLAUDE_CONFIG_DIR"]
        src = p4conf.default_memory(self.project)
        self.assertTrue(src.startswith(os.path.join(conf, "projects")), src)
        _write(os.path.join(src, "MEMORY.md"), "- [Old](old.md) - from the app\n")
        _write(os.path.join(src, "old.md"), "an old memory\n")
        _write(os.path.join(src, "both.md"), "the app's copy\n")
        mem = os.path.join(self.project, ".claude", "p4", "temportal", "memory")
        _write(os.path.join(mem, "both.md"), "the store's copy\n")
        p4conf.keep_settings(self.project)
        self.assertEqual(Path(mem, "old.md").read_text(encoding="utf-8"), "an old memory\n")
        self.assertEqual(Path(mem, "MEMORY.md").read_text(encoding="utf-8"), "- [Old](old.md) - from the app\n")
        self.assertEqual(Path(mem, "both.md").read_text(encoding="utf-8"), "the store's copy\n")
        self.assertEqual(Path(mem, "both.default.md").read_text(encoding="utf-8"), "the app's copy\n")
        self.assertTrue(os.path.exists(os.path.join(src, "old.md")), "copied, never moved")
        self.assertEqual(self.read(self.local())["autoMemoryDirectory"], self.memory())

    def handed(self, target=None, **sources):
        """The settings as p4-temportal's hooks module adds them to a SessionStart hook's input, taken for this
        project's local file: each source an object, `policy` the managed settings."""
        payload = {p4conf.HANDED_KEY: {s: sources.get(s, {}) for s in p4conf.HANDED_SOURCES}}
        self.addCleanup(p4conf.hand_settings, {}, "")
        self.assertTrue(p4conf.hand_settings(payload, target or p4conf.settings_file(self.project)))
        return payload

    def test_the_managed_settings_a_hooks_module_handed_are_the_ones_the_keeper_reads(self):
        """`$.settings.read({ source: "policy" })` gives the managed settings of every managed tier, where the keeper
        knew one managed file. Handed a policy that names a folder for plans and one for memory, the keeper writes
        neither key, though no settings file on this disk names either, and says the memory folder once, by the
        name of the managed settings."""
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        self.handed(policy={"plansDirectory": "managed/plans", "autoMemoryDirectory": "D:/managed"})
        asks = p4conf.keep_settings(self.project, tell=True)["asks"]
        got = self.read(self.local()) if os.path.exists(self.local()) else {}
        self.assertNotIn("plansDirectory", got)
        self.assertNotIn("autoMemoryDirectory", got)
        self.assertTrue(any("`autoMemoryDirectory` in the managed settings names D:/managed" in a for a in asks), asks)
        self.assertEqual(p4conf.keep_settings(self.project, tell=True)["asks"], [], "said once")
        self.assertEqual(p4conf.read_record(os.path.join(self.project, ".claude", "p4"))["otherMemory"],
                         [["the managed settings", "D:/managed"]])

    def test_with_no_settings_handed_the_keeper_reads_the_files(self):
        """A hook input that holds no settings, one that lacks a source, and settings handed for another project's
        local file each leave none handed for this project, so the keeper reads the files and writes both keys. The
        user and project settings are read from their files whatever was handed: the keeper writes a file for every
        later session, and a session started with some sources left out loaded less than the files hold."""
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        policy = {"plansDirectory": "managed/plans", "autoMemoryDirectory": "D:/managed"}
        self.addCleanup(p4conf.hand_settings, {}, "")
        target = p4conf.settings_file(self.project)
        self.assertFalse(p4conf.hand_settings({"hook_event_name": "SessionStart"}, target))
        self.assertFalse(p4conf.hand_settings({p4conf.HANDED_KEY: {"policy": policy}}, target), "three sources lack")
        self.assertFalse(p4conf.hand_settings({p4conf.HANDED_KEY: "all of them"}, target))
        self.assertIsNone(p4conf.handed(target))
        self.handed(target=p4conf.settings_file(os.path.join(self.tmp, "another")), policy=policy)
        self.assertIsNone(p4conf.handed(target), "handed for another project's file")
        p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertEqual((got["autoMemoryDirectory"], got["plansDirectory"]), (self.memory(), PLANS))
        self.handed(user={"plansDirectory": "handed/plans"}, project={"autoMemoryDirectory": "D:/handed"})
        p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertEqual((got["autoMemoryDirectory"], got["plansDirectory"]), (self.memory(), PLANS),
                         "a handed user or project value moves nothing: their files are read")
        _write(os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "settings.json"), {"plansDirectory": "plans"})
        p4conf.keep_settings(self.project)
        self.assertNotIn("plansDirectory", self.read(self.local()), "the user file is read beside handed settings")

    def test_the_start_hook_takes_the_settings_on_its_input(self):
        """watch, which `store make` runs at SessionStart, takes the settings off the hook's input before any check, so
        the whole check reads the managed settings from them. A start whose input holds none clears the ones an
        earlier call took."""
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        payload = self.handed(policy={"autoMemoryDirectory": "D:/managed"})
        p4conf.hand_settings({}, "")
        got = p4conf.watch(self.project, dict(payload, source="startup", hook_event_name="SessionStart"))
        self.assertTrue(any("in the managed settings names D:/managed" in a for a in got["asks"]), got)
        self.assertIsNotNone(p4conf.handed(p4conf.settings_file(self.project)))
        p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
        self.assertIsNone(p4conf.handed(p4conf.settings_file(self.project)))
        self.assertEqual(self.read(self.local())["autoMemoryDirectory"], self.memory(), "the files hold no other")

    def test_a_handed_managed_value_the_managed_file_holds_is_named_by_that_file(self):
        """A value of the handed managed settings that the platform's managed file holds too is named by that file,
        as it is where nothing was handed, so a start with a hooks module and one without record the same line."""
        from unittest import mock
        managed = os.path.join(self.tmp, "managed-settings.json")
        _write(managed, {"autoMemoryDirectory": "D:/managed"})
        target = p4conf.settings_file(self.project)
        with mock.patch.dict(p4conf.MANAGED, {"win": [managed], "darwin": [managed], "linux": [managed]}):
            files = p4conf._elsewhere("autoMemoryDirectory", target, sys.platform)
            self.handed(policy={"autoMemoryDirectory": "D:/managed"})
            self.assertEqual(p4conf._elsewhere("autoMemoryDirectory", target, sys.platform), files)
            self.assertEqual(files, [(managed, "D:/managed")])
            self.handed(policy={"autoMemoryDirectory": "D:/another-tier"})
            self.assertEqual(p4conf._elsewhere("autoMemoryDirectory", target, sys.platform),
                             [(p4conf.MANAGED_NAME, "D:/another-tier")], "the merged value, and not the file's")
            self.handed()
            self.assertEqual(p4conf._elsewhere("autoMemoryDirectory", target, sys.platform), [],
                             "the managed settings Claude Code loaded hold none")

    def test_another_folder_named_elsewhere_is_said_once(self):
        conf = os.environ["CLAUDE_CONFIG_DIR"]
        _write(os.path.join(conf, "settings.json"), {"autoMemoryDirectory": "D:/mine"})
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        first = p4conf.keep_settings(self.project, tell=True)["asks"]
        self.assertTrue(any("D:/mine" in a and "not from the store's" in a for a in first), first)
        self.assertEqual(p4conf.keep_settings(self.project, tell=True)["asks"], [], "said once")

    def test_a_file_that_is_not_json_is_checked_again_only_once_it_changes(self):
        from unittest import mock
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        with open(self.local(), "w", encoding="utf-8") as f:
            f.write("{not json")
        p4 = os.path.join(self.project, ".claude", "p4")
        p4conf.migrate_layout(p4, commit=False)
        self.assertTrue(os.path.exists(p4conf.record_path(p4)), "the failed state is recorded")
        calls = []
        real = p4conf.keep_settings
        with mock.patch.object(p4conf, "keep_settings", lambda *a, **k: calls.append(1) or real(*a, **k)):
            p4conf.migrate_layout(p4, commit=False)
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            n = len(calls)
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            self.assertEqual(len(calls), n, "unchanged: not checked again")
            with open(self.local(), "w", encoding="utf-8") as f:
                f.write("{}")
            os.utime(self.local(), (1, 1))
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            self.assertEqual(len(calls), n + 1, "changed: checked again")
        self.assertEqual(self.read(self.local())["autoMemoryDirectory"], self.memory())

    def test_a_file_that_is_not_json_is_left_as_it_is(self):
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        with open(self.local(), "w", encoding="utf-8") as f:
            f.write("{not json")
        import contextlib
        import io
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            p4conf.keep_settings(self.project)
        self.assertEqual(Path(self.local()).read_text(encoding="utf-8"), "{not json")
        self.assertIn("settings.local.json", err.getvalue())


def _write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(data if isinstance(data, str) else json.dumps(data))


class Watcher(unittest.TestCase):
    """ezexe/p4#246: the running Claude Code binary, read through CLAUDE_PID, sets off the whole settings check."""

    setUp = ClaudeSettings.setUp

    def stub(self, version):
        """A stand-in binary that prints `version` for --version and counts its runs."""
        self.count = os.path.join(self.tmp, "runs.txt")
        if os.name == "nt":
            p = os.path.join(self.tmp, "bin", "claude.cmd")
            _write(p, f'@echo off\r\necho x>>"{self.count}"\r\necho {version} (Claude Code)\r\n')
        else:
            p = os.path.join(self.tmp, "bin", "claude")
            _write(p, f'#!/bin/sh\necho x >> "{self.count}"\necho "{version} (Claude Code)"\n')
            os.chmod(p, 0o755)
        return p

    def runs(self):
        try:
            with open(self.count, encoding="utf-8") as f:
                return len(f.read().split())
        except OSError:
            return 0

    def test_a_new_claude_code_binary_runs_the_whole_check(self):
        """A newer binary runs the whole check, which writes a key the record does not hold; a key p4 owned that was
        deleted by hand is not written back; the same binary at the next start runs no --version."""
        from unittest import mock
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        local = os.path.join(self.project, ".claude", "settings.local.json")
        mem = os.path.abspath(os.path.join(p4, "temportal", "memory")).replace("\\", "/")
        stub = self.stub("2.1.400")
        _write(os.path.join(p4, "claude-settings.json"), {"claude": {"path": stub, "size": 1, "mtime": 1.0,
                                                                       "version": "2.1.300"}})
        _write(local, {"spinnerTipsEnabled": False})
        env = {"CLAUDE_PID": "4242"}
        with mock.patch.dict(os.environ, env), \
                mock.patch.object(p4conf, "exe_of_pid", lambda pid: stub if pid == 4242 else None):
            os.environ.pop("CLAUDE_PROJECT_DIR", None)
            got = p4conf.watch(self.project, {"source": "resume", "hook_event_name": "SessionStart"})
            self.assertEqual(self.runs(), 1, "a changed binary is asked its version")
            with open(local, encoding="utf-8") as f:
                d = json.load(f)
            self.assertEqual(d.get("autoMemoryDirectory"), mem, "the whole check wrote the key")
            with open(os.path.join(p4, "claude-settings.json"), encoding="utf-8") as f:
                self.assertEqual(json.load(f)["claude"]["version"], "2.1.400")
            self.assertEqual(got, {"asks": []})
            self.assertEqual(p4conf.read_record(p4)["changelog"], {"from": "2.1.300", "to": "2.1.400"},
                             "the versions between the two are owed to the changelog read")
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            self.assertEqual(self.runs(), 1, "the same binary: no --version runs")
            del d["autoMemoryDirectory"]
            _write(local, d)
            p4conf.keep_settings(self.project)
            with open(local, encoding="utf-8") as f:
                self.assertNotIn("autoMemoryDirectory", json.load(f), "deleted by hand: not written back")

    def test_two_binaries_used_in_turn_are_each_asked_their_version_once(self):
        """The desktop app's copy and the `claude` command, used in turn, are each read once, kept by their path."""
        from unittest import mock
        os.makedirs(os.path.join(self.project, ".claude", "p4"))
        one = self.stub("2.1.325")
        two = os.path.join(self.tmp, "cli", os.path.basename(one))
        _write(two, Path(one).read_text(encoding="utf-8").replace("2.1.325", "2.1.322"))
        if os.name != "nt":
            os.chmod(two, 0o755)
        for pid_exe in (one, two, one, two):
            with mock.patch.dict(os.environ, {"CLAUDE_PID": "4242"}), \
                    mock.patch.object(p4conf, "exe_of_pid", lambda pid, e=pid_exe: e):
                p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
        self.assertEqual(self.runs(), 2, "each binary once")
        self.assertEqual(p4conf.read_record(os.path.join(self.project, ".claude", "p4"))["claude"]["version"],
                         "2.1.325", "the newest version seen")
        self.assertEqual(p4conf.VERSION_S, 2.0)

    def test_a_claude_pid_that_names_another_program_is_never_run(self):
        """An npm install runs Claude Code under node: that binary is not run with --version, and `claude` on the
        PATH is read instead, as the weaker reading."""
        from unittest import mock
        node = os.path.join(self.tmp, "bin", "node.exe" if os.name == "nt" else "node")
        _write(node, "")
        with mock.patch.dict(os.environ, {"CLAUDE_PID": "4242"}), \
                mock.patch.object(p4conf, "exe_of_pid", lambda pid: node), \
                mock.patch("shutil.which", lambda name: "/usr/bin/claude" if name == "claude" else None):
            self.assertEqual(p4conf.claude_binary(), ("/usr/bin/claude", True))

    def test_the_process_claude_pid_names_is_read_from_the_system(self):
        p = p4conf.exe_of_pid(os.getpid())
        self.assertTrue(p and os.path.isfile(p), p)
        self.assertTrue(os.path.basename(p).lower().startswith("python"), p)

    def test_a_config_change_by_hand_leaves_the_record_and_never_blocks(self):
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        local = os.path.join(self.project, ".claude", "settings.local.json")
        p4conf.keep_settings(self.project)
        with open(local, encoding="utf-8") as f:
            d = json.load(f)
        d["autoMemoryDirectory"] = "D:/mine"
        _write(local, d)
        os.environ.pop("CLAUDE_PROJECT_DIR", None)
        out = p4conf.watch(self.project, {"hook_event_name": "ConfigChange", "source": "local_settings",
                                          "file_path": local})
        self.assertEqual(out, {"asks": []}, "a ConfigChange check never blocks")
        with open(local, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["autoMemoryDirectory"], "D:/mine")
        self.assertNotIn("autoMemoryDirectory", json.dumps(p4conf.read_record(p4).get("files") or {}))

    def owe(self, p4, old, new):
        """The record as watch leaves it when a newer Claude Code runs: the versions between the two owed."""
        os.makedirs(p4, exist_ok=True)
        rec = p4conf.read_record(p4)
        rec["changelog"] = {"from": old, "to": new}
        p4conf.write_record(p4, rec)

    def cache(self, text):
        """Claude Code's own cached changelog under its configuration folder, which the tests' CLAUDE_CONFIG_DIR
        names, and its path."""
        path = os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "cache", "changelog.md")
        _write(path, text)
        return path

    def test_a_watched_term_in_a_newer_version_reaches_the_next_prompt_once(self):
        p4 = os.path.join(self.project, ".claude", "p4")
        self.owe(p4, "2.1.300", "2.1.401")
        self.cache("# Changelog\n\n## 2.1.402\n\n- Fixed the spinner\n\n## 2.1.401\n\n- `ConfigChange` hooks now get a"
                   " new field\n\n## 2.1.300\n\n- `autoMemoryDirectory` added\n")
        hits = p4conf.read_changelog(p4)
        self.assertEqual([(t, v, i) for t, v, i, _ in hits], [("ConfigChange", "2.1.401", "ezexe/p4#246")],
                         "only the sections after the recorded version up to the new one")
        self.assertNotIn("changelog", p4conf.read_record(p4), "read up to the new version: nothing is owed")
        with open(os.path.join(p4, *p4conf.WATCH_PAGE), encoding="utf-8") as f:
            self.assertIn("`ConfigChange` in 2.1.401", f.read())
        got = p4conf.claim_watch(p4)
        self.assertEqual(len(got), 1)
        self.assertIn("ConfigChange", got[0])
        self.assertIn("2.1.401", got[0])
        self.assertIn("ezexe/p4#246", got[0])
        self.assertEqual(p4conf.claim_watch(p4), [], "one session gets the line once")

    def test_the_changelog_is_claude_codes_cached_copy_and_nothing_is_fetched_or_started(self):
        """Audit candidate 6. claude-directory.md, "Kept until you delete them": "`cache/changelog.md` | Cached copy
        of the Claude Code changelog, shown by `/release-notes`. Refreshed in the background." So p4 holds no URL, no
        web call and no process of its own for it: the layout hook's own time reads the file under the configuration
        folder, and the watched terms are still searched."""
        import socket
        import subprocess
        import urllib.request
        from unittest import mock
        self.assertNotIn("changelog", store.COMMANDS)
        for copy in (SRC / "p4conf.py",):
            src = copy.read_text(encoding="utf-8")
            self.assertNotIn("urllib", src, copy)
            self.assertNotIn("raw.githubusercontent.com", src, copy)
        self.assertEqual(p4conf.changelog_cache(),
                         os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "cache", "changelog.md"))
        with mock.patch.dict(os.environ):
            os.environ.pop("CLAUDE_CONFIG_DIR")
            self.assertEqual(p4conf.changelog_cache(),
                             os.path.join(os.path.expanduser("~"), ".claude", "cache", "changelog.md"))
        p4 = os.path.join(self.project, ".claude", "p4")
        self.owe(p4, "2.1.300", "2.1.401")
        self.cache("# Changelog\n\n## 2.1.401\n\n- `ConfigChange` hooks now get a new field\n")

        def refuse(*a, **k):
            raise AssertionError("the changelog read made a web call or started a process")
        with mock.patch.object(urllib.request, "urlopen", refuse), mock.patch.object(socket, "create_connection",
                                                                                      refuse), \
                mock.patch.object(subprocess, "Popen", refuse), mock.patch.dict(os.environ, {p4conf.SETTINGS_ENV: "0"}):
            self.assertEqual(store._watch(self.project, {"hook_event_name": "SessionStart"}), [])
        got = p4conf.claim_watch(p4)
        self.assertEqual(len(got), 1, got)
        self.assertIn("ConfigChange", got[0])

    def test_a_settings_change_reads_no_changelog(self):
        """The read belongs to a start: a ConfigChange leaves what is owed as it is."""
        p4 = os.path.join(self.project, ".claude", "p4")
        self.owe(p4, "2.1.300", "2.1.401")
        self.cache("# Changelog\n\n## 2.1.401\n\n- `ConfigChange` hooks now get a new field\n")
        store._watch(self.project, {"hook_event_name": "ConfigChange", "source": "local_settings"})
        self.assertEqual(p4conf.read_record(p4)["changelog"], {"from": "2.1.300", "to": "2.1.401"})
        self.assertEqual(p4conf.claim_watch(p4), [])

    def test_a_cached_copy_older_than_the_binary_leaves_the_rest_owed_until_it_is_refreshed(self):
        """What the cached copy lacks, by the same page: it is "Refreshed in the background", so it can be older than
        the binary that runs. The sections it holds are read, the record owes the rest from the newest version read,
        an unchanged copy is not opened again, and the refreshed copy is read from where the last read ended."""
        from unittest import mock
        p4 = os.path.join(self.project, ".claude", "p4")
        self.owe(p4, "2.1.300", "2.1.400")
        old = ("# Changelog\n\n## 2.1.350\n\n- Fixed the spinner\n\n## 2.1.340\n\n- `ConfigChange` hooks now get a"
               " new field\n\n## 2.1.300\n\n- `autoMemoryDirectory` added\n")
        path = self.cache(old)
        os.utime(path, (1000, 1000))
        hits = p4conf.read_changelog(p4)
        self.assertEqual([(t, v) for t, v, _, _ in hits], [("ConfigChange", "2.1.340")])
        self.assertEqual(p4conf.read_record(p4)["changelog"],
                         {"from": "2.1.350", "to": "2.1.400", "seen": [1000.0, os.path.getsize(path)]})
        with mock.patch.object(p4conf, "changelog_hits", side_effect=AssertionError("opened again")):
            self.assertEqual(p4conf.read_changelog(p4), [], "the same copy as at the last read")
        new = "# Changelog\n\n## 2.1.410\n\n- `SessionStart` moved\n\n## 2.1.380\n\n- `attribution` renamed\n\n" + \
            old.split("\n\n", 1)[1]
        self.cache(new)
        os.utime(path, (2000, 2000))
        hits = p4conf.read_changelog(p4)
        self.assertEqual([(t, v) for t, v, _, _ in hits], [("attribution", "2.1.380")],
                         "after the last version read, up to the binary's, and no section twice")
        self.assertNotIn("changelog", p4conf.read_record(p4))
        self.assertEqual(len(p4conf.claim_watch(p4)), 2, "both hits wait for a prompt")
        with open(os.path.join(p4, *p4conf.WATCH_PAGE), encoding="utf-8") as f:
            page = f.read()
        self.assertIn(", 2.1.300 to 2.1.350\n", page)
        self.assertIn(", 2.1.350 to 2.1.400\n", page)

    def test_a_missing_cached_copy_reads_nothing_and_owes_all_of_it(self):
        p4 = os.path.join(self.project, ".claude", "p4")
        self.owe(p4, "2.1.300", "2.1.400")
        self.assertEqual(p4conf.read_changelog(p4), [])
        self.assertEqual(p4conf.read_record(p4)["changelog"], {"from": "2.1.300", "to": "2.1.400"})
        self.assertFalse(os.path.exists(os.path.join(p4, *p4conf.WATCH_PAGE)))
        self.assertEqual(p4conf.read_changelog(os.path.join(self.tmp, "no-store")), [], "nothing owed: nothing read")

    def test_a_second_newer_binary_widens_what_is_owed_and_a_record_of_another_shape_owes_nothing(self):
        from unittest import mock
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        stub = self.stub("2.1.400")
        _write(os.path.join(p4, "claude-settings.json"), {
            "claude": {"path": stub, "size": 1, "mtime": 1.0, "version": "2.1.350"},
            "changelog": {"from": "2.1.300", "to": "2.1.350", "seen": [1.0, 2]}})
        with mock.patch.dict(os.environ, {"CLAUDE_PID": "4242"}), \
                mock.patch.object(p4conf, "exe_of_pid", lambda pid: stub if pid == 4242 else None):
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
        self.assertEqual(p4conf.read_record(p4)["changelog"], {"from": "2.1.300", "to": "2.1.400"},
                         "from the oldest version still owed, and the copy is opened again")
        _write(os.path.join(p4, "claude-settings.json"), {"changelog": ["2.1.300", "2.1.400"]})
        self.assertNotIn("changelog", p4conf.read_record(p4))
        self.assertEqual(p4conf.read_changelog(p4), [])

    def test_the_issues_workers_terms_are_watched_when_their_file_is_there(self):
        from unittest import mock
        path = os.path.join(self.tmp, "limits.json")
        _write(path, [{"repo": "ezexe/p4", "issue": 999, "title": "t", "behaviour": "b", "source": "s",
                      "changes_when": "c", "terms": ["fooSetting"]}])
        self.assertEqual(p4conf.watched_terms(path)["fooSetting"], "ezexe/p4#999")
        self.assertEqual(p4conf.watched_terms(os.path.join(self.tmp, "none.json")), p4conf.WATCHED)

    def test_a_setting_changed_in_p4_json_writes_no_variable_into_the_local_file(self):
        """p4 writes no P4_* variable: an edit of p4.json changes nothing in the local file and runs no whole check."""
        from unittest import mock
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4)
        local = os.path.join(self.project, ".claude", "settings.local.json")
        stub = self.stub("2.1.400")
        with mock.patch.dict(os.environ, {"CLAUDE_PID": "4242"}), \
                mock.patch.object(p4conf, "exe_of_pid", lambda pid: stub if pid == 4242 else None):
            os.environ.pop("CLAUDE_PROJECT_DIR", None)
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            with open(local, encoding="utf-8") as f:
                self.assertNotIn("env", json.load(f), "every setting at its default: no variable")
            _write(p4conf.path(p4), cache(5))
            p4conf.watch(self.project, {"source": "startup", "hook_event_name": "SessionStart"})
            with open(local, encoding="utf-8") as f:
                self.assertNotIn("env", json.load(f))
            self.assertEqual(self.runs(), 1, "the same binary: no --version runs")


class WatcherFiles(unittest.TestCase):
    """The watcher's record of what it kept is per local file, so each file of a store follows p4.json."""

    setUp = ClaudeSettings.setUp
    stub = Watcher.stub
    runs = Watcher.runs

    def test_a_second_local_file_of_the_store_is_kept_too(self):
        """On Windows a session started in a worktree has a local file of its own beside the main checkout's, both
        of one store: after a p4.json edit no file of the store gets a variable."""
        from unittest import mock
        main = self.project
        _git(main, "init", "-q")
        _write(os.path.join(main, "a.txt"), "a\n")
        _git(main, "add", "a.txt")
        _git(main, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "a")
        wt = os.path.join(self.tmp, "wt")
        self.assertEqual(_git(main, "worktree", "add", "-q", wt, "-b", "wt").returncode, 0)
        p4 = os.path.join(main, ".claude", "p4")
        os.makedirs(p4)
        stub = self.stub("2.1.400")
        start = {"source": "startup", "hook_event_name": "SessionStart"}
        with mock.patch.dict(os.environ, {"CLAUDE_PID": "4242"}), mock.patch.object(p4conf.sys, "platform", "win32"), \
                mock.patch.object(p4conf, "exe_of_pid", lambda pid: stub if pid == 4242 else None):
            os.environ.pop("CLAUDE_PROJECT_DIR", None)
            p4conf.watch(main, start)
            p4conf.watch(wt, start)
            _write(p4conf.path(p4), cache(5))
            for project in (main, wt):
                p4conf.watch(project, start)
                got = json.loads(Path(project, ".claude", "settings.local.json").read_text(encoding="utf-8"))
                self.assertNotIn("env", got, project)


# The development project's local settings file, which ezexe set as the reference for what the keeper writes in a
# project where p4 runs, with its paths as placeholders. enabledPlugins and autoMemoryEnabled are ezexe's own keys: the
# keeper never writes or changes them, and a local autoMemoryEnabled false would turn off the auto memory that
# autoMemoryDirectory points at the store.
REFERENCE = {
    "enabledPlugins": {"p4-temportal@p4-marketplace": False},
    "autoMemoryEnabled": False,
    "autoMemoryDirectory": "<memory>",
    "attribution": {"commit": "Co-Authored-By: Anthropics Connoisseur of Hallucinations <noreply@anthropic.com>"},
    "disableAllHooks": False,
    "disableSkillShellExecution": False,
}
EZEXES_OWN = ("enabledPlugins", "autoMemoryEnabled")
# Defaults the reference holds as ezexe wrote them and the keeper never writes: writing them changes nothing, and a
# local false would override a true ezexe later sets in user or project settings.
LEFT_TO_THE_APP = ("disableAllHooks", "disableSkillShellExecution")
# What the keeper writes that the reference file does not hold, each after the key named: plansDirectory, written
# since p4-temportal keeps a project's plan files in its store. The reference file is left as ezexe set it.
WRITTEN_BESIDE_IT = {"autoMemoryDirectory": {"plansDirectory": PLANS}}


VAR = "P4_TEMPORTAL_CACHE"                 # the variable of temportal.cache, the one setting DEFAULTS holds


def cache(days):
    """A p4.json whose temportal.cache holds a rule of `days` on the folder x."""
    return {"temportal": {"cache": {"x": {"max_age_days": days}}}}


def var(days):
    """The text of VAR for that rule."""
    return json.dumps(cache(days)["temportal"]["cache"])


def held(p4, **how):
    """The days of the rule on x as load answers them, None where no rule on x holds."""
    return p4conf.load(p4, **how)["temportal"]["cache"].get("x", {}).get("max_age_days")


class SettingsVariables(unittest.TestCase):
    """A P4_* variable a person set is read ahead of p4.json, and one an earlier keeper wrote under `env` of the
    project's local settings file is taken out and passed over."""

    setUp = ClaudeSettings.setUp
    local = ClaudeSettings.local
    read = ClaudeSettings.read
    memory = ClaudeSettings.memory
    record = ClaudeSettings.record

    def store(self, conf=None):
        p4 = os.path.join(self.project, ".claude", "p4")
        os.makedirs(p4, exist_ok=True)
        if conf is not None:
            _write(p4conf.path(p4), conf)
        return p4

    def legacy(self, p4, **env):
        """A store a keeper before 17 kept: each P4_* entry in the local file and owned in the record, the way
        keeper 16 wrote them."""
        local = self.local()
        data = self.read(local) if os.path.exists(local) else {}
        data.setdefault("env", {}).update(env)
        _write(local, data)
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8")) if os.path.exists(self.record()) else {}
        name = os.path.abspath(local).replace("\\", "/")
        owned = rec.setdefault("files", {}).setdefault(name, {})
        for k, v in env.items():
            owned[f"env.{k}"] = {"v": v, "gen": 16}
        rec.setdefault("kept", {})[name] = {"keeper": 16, "p4env": dict(env)}
        rec["cardsCarried"] = {"at": "2026-11-20"}              # a record keeper 16 had checked whole
        _write(self.record(), rec)
        return rec

    def test_every_setting_has_one_variable_of_its_own(self):
        """Each setting of DEFAULTS has a name of its own, and no name is an older variable of another meaning: the
        older switch that shares a name means what its setting means."""
        import re
        keys = p4conf.env_keys()
        leaves = {k for k, _v in p4conf._leaves(p4conf.DEFAULTS)}
        self.assertEqual(set(keys), leaves)
        names = [p4conf.env_name(k) for k in keys]
        self.assertEqual(names, [VAR])
        self.assertEqual(len(names), len(set(names)), "two settings share a name")
        self.assertTrue(all(re.fullmatch(r"P4_[A-Z0-9_]+", n) for n in names), names)
        older = set()
        for path in PLUGINS.rglob("*.py"):
            if path.name != "p4conf.py" and not path.name.startswith("test_"):
                older |= set(re.findall(r"P4_[A-Z0-9_]+", path.read_text(encoding="utf-8", errors="replace")))
        self.assertEqual(older & set(names), set())

    def test_a_variable_wins_over_p4_json_and_a_bad_one_falls_back_to_it(self):
        """A variable that fits its key wins over p4.json; an empty one is unset; one that does not fit is passed
        over with one stderr line, so the setting takes p4.json's value, the default where p4.json keeps it; p4.json
        never takes a variable's value."""
        import contextlib
        import io
        from unittest import mock
        p4 = self.store(cache(5))
        cases = [(var(7), 7), ("", 5), ("deep", 5), ("1.5", 5), ("true", 5), ('{"x": 7}', 5)]
        for text, want in cases:
            err = io.StringIO()
            with mock.patch.dict(os.environ, {VAR: text}), contextlib.redirect_stderr(err):
                self.assertEqual(held(p4), want, f"{VAR}={text!r}")
            self.assertEqual(bool(err.getvalue()), want == 5 and text != "", err.getvalue())
        with mock.patch.dict(os.environ, {VAR: var(1)}):
            got = p4conf.load(p4, warn=False)
        self.assertEqual(got["temportal"]["cache"],
                         {**p4conf.DEFAULTS["temportal"]["cache"], "x": {"max_age_days": 1}})
        with open(p4conf.path(p4), encoding="utf-8") as f:
            self.assertEqual(json.load(f)["temportal"]["cache"]["x"], {"max_age_days": 5},
                             "p4.json keeps its own value")
        with mock.patch.dict(os.environ, {VAR: var(7)}):
            self.assertEqual(held(p4, env=False), 5)

    def test_a_changed_setting_writes_no_variable_and_the_entry_a_keeper_wrote_goes(self):
        """A setting p4.json changes writes no variable, and each P4_* entry a keeper before 17 wrote goes at the
        next start: its text is kept in p4past, its key in hand, and the record holds keeper 17."""
        from unittest import mock
        p4 = self.store(cache(5))
        self.legacy(p4, **{VAR: var(5)})
        p4conf.keep_settings(self.project)
        self.assertNotIn("env", self.read(self.local()))
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        local = os.path.abspath(self.local()).replace("\\", "/")
        self.assertEqual(rec["p4past"][local], {VAR: [var(5)]})
        self.assertIn("env." + VAR, rec["hand"][local])
        self.assertEqual(rec["kept"][local], {"keeper": p4conf.KEEPER})
        self.assertNotIn("env." + VAR, rec.get("files", {}).get(local, {}))
        with mock.patch.dict(os.environ, {VAR: var(5)}):
            self.assertEqual(held(p4), 5, "p4's text is passed over, p4.json's 5 holds")
            _write(p4conf.path(p4), cache(7))
            self.assertEqual(held(p4), 7, "still passed over where the environment holds it")
        p4conf.keep_settings(self.project)
        self.assertNotIn("env", self.read(self.local()), "a setting changed in p4.json writes no entry")

    def test_a_keeper_of_16_run_after_this_one_writes_no_entry_back(self):
        """A session of the version before writes by its _keep_key, which finds the key in hand: the entry this
        keeper took out stays out."""
        p4 = self.store(cache(5))
        self.legacy(p4, **{VAR: var(5)})
        p4conf.keep_settings(self.project)
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        local = os.path.abspath(self.local()).replace("\\", "/")
        data, owned, gone = self.read(self.local()), {}, list(rec["hand"][local])
        new = json.loads(json.dumps(data))
        p4conf._keep_key(p4, self.project, new, "env." + VAR, "5", owned, gone, False)
        self.assertEqual(new, data, "the key is in hand: nothing is written")
    def test_ezexes_own_keys_and_variables_stay_untouched(self):
        """enabledPlugins, autoMemoryEnabled, every permission key, ezexe's own variables and a P4_* variable set by
        hand are left as they are, and the record never names them."""
        self.store(cache(5))
        mine = {"enabledPlugins": {"p4-temportal@p4-marketplace": False}, "autoMemoryEnabled": False,
                "permissions": {"allow": ["Bash(npm test)"], "ask": ["Bash(git push *)"], "deny": ["Read(./.env)"],
                                "defaultMode": "acceptEdits", "additionalDirectories": ["D:/x"]},
                "env": {"FOO": "1", VAR: var(4)}}
        _write(self.local(), mine)
        for _ in range(2):
            p4conf.keep_settings(self.project, platform="win32")
        got = self.read(self.local())
        for k in ("enabledPlugins", "autoMemoryEnabled"):
            self.assertEqual(got[k], mine[k])
        self.assertEqual(got["permissions"], mine["permissions"])
        self.assertEqual(got["env"], mine["env"], "no entry of p4's is added")
        rec = json.dumps(json.loads(Path(self.record()).read_text(encoding="utf-8"))["files"])
        for k in ("enabledPlugins", "autoMemoryEnabled", "FOO", VAR, "defaultMode", "deny"):
            self.assertNotIn(k, rec)
    def reference(self):
        kept = {}
        for k, v in REFERENCE.items():
            if k not in EZEXES_OWN + LEFT_TO_THE_APP:
                kept[k] = v
                kept.update(WRITTEN_BESIDE_IT.get(k, {}))
        text = json.dumps(kept)
        out = json.loads(text.replace("<memory>", self.memory()))
        return out

    def test_a_fresh_projects_file_is_the_reference_file(self):
        """A fresh project whose store gives the co-author line: the keeper's file is the reference file, keys in
        the same order, apart from ezexe's own keys, the defaults left to the app and the paths; it holds no `env`,
        also after a setting changes."""
        self.store({"claude": {"attribution.commit": REFERENCE["attribution"]["commit"]}})
        p4conf.keep_settings(self.project, platform="win32")
        got = self.read(self.local())
        self.assertEqual(got, self.reference())
        self.assertEqual(list(got), list(self.reference()))
        self.store({"claude": {"attribution.commit": REFERENCE["attribution"]["commit"]},
                    **cache(5)})
        p4conf.keep_settings(self.project, platform="win32")
        self.assertEqual(self.read(self.local()), self.reference())
    def test_the_keeper_never_writes_the_two_defaults(self):
        """disableAllHooks and disableSkillShellExecution are left to the app: a fresh project's file holds neither,
        one an earlier copy wrote and still holds its value goes, and a true ezexe set stays."""
        self.store({})
        p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertNotIn("disableAllHooks", got)
        self.assertNotIn("disableSkillShellExecution", got)
        got.update({"disableAllHooks": False, "disableSkillShellExecution": True})
        _write(self.local(), got)
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        list(rec["files"].values())[0].update({"disableAllHooks": {"v": False, "gen": p4conf.GEN},
                                               "disableSkillShellExecution": {"v": False, "gen": p4conf.GEN}})
        _write(self.record(), rec)
        p4conf.keep_settings(self.project)
        got = self.read(self.local())
        self.assertNotIn("disableAllHooks", got, "an earlier copy's false goes")
        self.assertIs(got["disableSkillShellExecution"], True, "ezexe's own true stays")

    def test_a_p4_json_edit_reaches_the_next_hook_past_p4s_own_entry(self):
        """p4.json is p4's source: a variable the record says p4 wrote, now or before, is passed over, so an edit to
        p4.json reaches the next hook while a session still holds the entry for the old value; a variable a person
        set wins."""
        from unittest import mock
        p4 = self.store(cache(5))
        self.legacy(p4, **{VAR: var(5)})
        with mock.patch.dict(os.environ, {VAR: var(5)}):
            _write(p4conf.path(p4), cache(7))
            self.assertEqual(held(p4), 7, "edited, the keeper not run yet")
            p4conf.keep_settings(self.project)
            self.assertNotIn("env", self.read(self.local()))
            self.assertEqual(held(p4), 7, "the session still holds p4's old 5")
            _write(p4conf.path(p4), {})
            self.assertIsNone(held(p4), "removed, and still held by the session")
        with mock.patch.dict(os.environ, {VAR: var(9)}):
            self.assertEqual(held(p4), 9, "a person's value wins")
    def test_an_entry_a_person_wrote_with_p4s_value_is_never_taken_or_removed(self):
        """A P4_* entry a person wrote, holding p4's value or another, is never recorded as p4's and never taken
        out; a setting changed in p4.json writes no entry."""
        self.store(cache(5))
        _write(self.local(), {"env": {VAR: var(5), "P4_ANOTHER": "9"}})
        p4conf.keep_settings(self.project)
        owned = json.loads(Path(self.record()).read_text(encoding="utf-8")).get("files") or {}
        self.assertNotIn(VAR, json.dumps(owned))
        self.store({})
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["env"], {VAR: var(5), "P4_ANOTHER": "9"})
    def test_a_value_is_checked_as_its_reader_takes_it(self):
        """Each variable is checked against what its reader takes, items included; temportal.cache merges over the
        default rules as p4.json does; and a value that cannot be read at all falls back, never raising."""
        import contextlib
        import io
        from unittest import mock
        p4 = self.store({})
        bad = ["[1,2]", '"high"', "loud", '{"x": 5}', '{"x": {"max_age_days": "a"}}', '{"x": {"max_age_days": true}}',
               "[" * 20000]
        plain = json.dumps(p4conf.load(p4, write=False, env=False), sort_keys=True)
        for text in bad:
            with mock.patch.dict(os.environ, {VAR: text}), contextlib.redirect_stderr(io.StringIO()):
                got = p4conf.load(p4, write=False)
            self.assertEqual(json.dumps(got, sort_keys=True), plain, text[:40])
        with mock.patch.dict(os.environ, {VAR: var(1)}):
            got = p4conf.load(p4, write=False)
        self.assertEqual(got["temportal"]["cache"],
                         {**p4conf.DEFAULTS["temportal"]["cache"], "x": {"max_age_days": 1}})

    def test_a_variable_set_elsewhere_is_read_and_no_entry_is_written(self):
        """A variable set in the shell or in a settings file wins over p4.json, and the keeper writes no entry of its
        own beside it."""
        from unittest import mock
        p4 = self.store(cache(5))
        _write(os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "settings.json"), {"env": {VAR: var(6)}})
        with mock.patch.dict(os.environ, {VAR: var(8)}):
            p4conf.keep_settings(self.project)
            self.assertNotIn("env", self.read(self.local()))
            self.assertEqual(held(p4), 8, "the shell's value holds")
    def test_a_text_a_person_changed_or_deleted_mid_session_stays_p4s(self):
        """An entry a keeper wrote that a person then changes leaves the record and stays in the file as the
        person's; the text p4 wrote is still passed over, and the person's own text wins."""
        from unittest import mock
        p4 = self.store(cache(7))
        self.legacy(p4, **{VAR: var(5)})
        d = self.read(self.local())
        d["env"][VAR] = var(6)
        _write(self.local(), d)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.read(self.local())["env"], {VAR: var(6)}, "a person's: left as it is")
        with mock.patch.dict(os.environ, {VAR: var(5)}):
            self.assertEqual(held(p4), 7)
        with mock.patch.dict(os.environ, {VAR: var(6)}):
            self.assertEqual(held(p4), 6, "the person's own text wins")
    def test_a_malformed_record_falls_back_to_p4_json(self):
        """A record edited by hand into another shape never makes a load or a keep raise: no variable can then be
        told from p4's own, so p4.json alone holds."""
        from unittest import mock
        p4 = self.store(cache(5))
        for rec in ('{"files": "x"}', '{"files": {"f": {"env." + VAR: {"v": [1]}}}}',
                    '{"files": {"f": []}}', '{"p4past": {"f": {VAR: var(5)}}}', "[1]", "{not json"):
            _write(self.record(), rec)
            with mock.patch.dict(os.environ, {VAR: var(9)}):
                self.assertEqual(held(p4), 5, rec)
                p4conf.keep_settings(self.project)

    def test_a_record_part_of_any_other_shape_never_stops_the_keeper_or_the_watcher(self):
        """Each part of the record edited by hand into another shape is dropped before the keeper or the watcher
        reads it, so neither raises and the local file is still kept."""
        from unittest import mock
        self.store({"claude": {"permissions.allow": ["Bash(ls *)"]}})
        f = os.path.abspath(self.local()).replace("\\", "/")
        shapes = [{"hand": {f: 5}}, {"hand": [1]}, {"rules": {f: 5}}, {"rules": {f: {"entries": 5}}},
                  {"rules": {f: {"hand": "x", "gen": "y"}}}, {"asked": [1]}, {"claude": [1]},
                  {"claude": {"binaries": [1]}}, {"claude": {"binaries": {"x": 5}, "path": 3}},
                  {"files": {f: 5}}, {"files": {f: {"autoMemoryDirectory": 5}}}, {"kept": {f: 5}},
                  {"unreadable": {f: "x"}}, {"p4past": {f: 5}}]
        start = {"source": "startup", "hook_event_name": "SessionStart"}
        change = {"source": "local_settings", "hook_event_name": "ConfigChange"}
        with mock.patch.object(p4conf, "claude_binary", lambda: (None, False)):
            for shape in shapes:
                if os.path.exists(self.local()):
                    os.remove(self.local())
                _write(self.record(), shape)
                p4conf.keep_settings(self.project, platform="win32", tell=True)
                self.assertEqual(self.read(self.local())["autoMemoryDirectory"], self.memory(), shape)
                _write(self.record(), shape)
                p4conf.watch(self.project, start)
                _write(self.record(), shape)
                p4conf.watch(self.project, change)

    def test_a_failing_settings_check_is_one_line_and_the_layout_goes_on(self):
        """A failure of any kind in the settings check is one line, among the asks the layout hook shows as its
        systemMessage or among the lines migrate_layout returns, never the hook's own failure."""
        from unittest import mock
        p4 = self.store({})

        def boom(*a, **k):
            raise TypeError("a record of another shape")
        with mock.patch.object(p4conf, "watch", boom):
            got = store._watch(self.project, {"hook_event_name": "SessionStart"})
        self.assertEqual(len(got), 1)
        self.assertIn("TypeError", got[0])
        with mock.patch.object(p4conf, "keep_settings", boom):
            lines = p4conf.migrate_layout(p4, commit=False)
        self.assertTrue(any("not kept" in x and "TypeError" in x for x in lines), lines)

    def test_a_malformed_record_leaves_every_variable_as_it_is(self):
        """While the record is malformed no variable can be told from p4's own: the keeper leaves every env entry as
        it is, and load reads p4.json alone."""
        from unittest import mock
        p4 = self.store(cache(5))
        self.legacy(p4, **{VAR: var(5)})
        rec = json.loads(Path(self.record()).read_text(encoding="utf-8"))
        rec["p4past"] = "x"
        _write(self.record(), rec)
        with mock.patch.dict(os.environ, {VAR: var(5)}):
            p4conf.keep_settings(self.project)
            self.assertEqual(self.read(self.local())["env"], {VAR: var(5)})
            self.assertEqual(held(p4), 5)

class WriteDuringARead(unittest.TestCase):
    """The other side of a read during a replace. A file is written whole to a temp file and moved over the old one with
    os.replace, and on Windows that move fails with PermissionError, WinError 5, while another process has the file
    open, as a reader that takes no lock has for the length of its read. Seen on 2026-11-22: three
    `session.json.<pid>.tmp` beside the records of two sessions, each a whole hook that died at a move made once.
    Measured on Windows 11 with two processes reading one file in a loop and a third writing it: 11455 of 12014 single
    moves failed, and with the move made again, none of 127. p4conf.replace_text is the writer, and its move,
    p4conf.move_over, the one move."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.folder = self._tmp.name

    def refused(self, times):
        """os.replace as a writer meets it while a reader has the file open: refused `times` times, and then as it
        is. Returns the files it was asked to move over and the patch that puts it in os.replace's place."""
        from unittest import mock
        real, asked = os.replace, []

        def replace(src, dst, **kw):
            asked.append(dst)
            if len(asked) <= times:
                raise PermissionError(13, "Access is denied", dst)
            return real(src, dst, **kw)
        return asked, mock.patch.object(p4conf.os, "replace", replace)

    def temps(self):
        return sorted(x for x in os.listdir(self.folder) if x.endswith(".tmp"))

    def held(self, name, text='{"n": 0}\n'):
        path = os.path.join(self.folder, name)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        return path

    def writers(self):
        """Each writer that moves a temp over a file, as a call that writes {"n": 1} to a path."""
        return (("p4conf.replace_text", lambda p: p4conf.replace_text(p, '{"n": 1}\n')),)

    def test_a_write_that_meets_a_reader_and_then_succeeds_lands_and_leaves_no_temp(self):
        for k, (name, write) in enumerate(self.writers()):
            path = self.held(f"record-{k}.json")
            asked, patch = self.refused(3)
            with patch:
                write(path)
            self.assertEqual(len(asked), 4, f"{name}: refused three times and moved at the fourth")
            with open(path, encoding="utf-8") as f:
                self.assertEqual(json.load(f), {"n": 1}, name)
            self.assertEqual(self.temps(), [], name)
        # p4.json's own writer, whose file every hook of every session reads
        asked, patch = self.refused(3)
        with patch:
            p4conf._write(self.folder, {"temportal": {"compact_at": 50}})
        self.assertEqual(len(asked), 4)
        self.assertEqual(p4conf.read_json(p4conf.path(self.folder)), {"temportal": {"compact_at": 50}})
        self.assertEqual(self.temps(), [])

    def test_a_write_that_stays_refused_says_so_once_its_wait_is_over_and_leaves_no_temp(self):
        import contextlib
        import time
        from unittest import mock
        for k, (name, write) in enumerate(self.writers()):
            path = self.held(f"record-{k}.json")
            asked, patch = self.refused(10 ** 9)
            waits = [mock.patch.object(p4conf, "WRITE_WAIT_S", 0.05)]
            began = time.monotonic()
            with contextlib.ExitStack() as stack:
                for one in [patch] + waits:
                    stack.enter_context(one)
                with self.assertRaises(PermissionError, msg=name):
                    write(path)
            took = time.monotonic() - began
            self.assertGreaterEqual(took, 0.04, f"{name}: the wait was waited out")
            self.assertLess(took, 5, name)
            self.assertGreater(len(asked), 2, f"{name}: and the move made again meanwhile")
            with open(path, encoding="utf-8") as f:
                self.assertEqual(json.load(f), {"n": 0}, f"{name}: the file is as it was")
            self.assertEqual(self.temps(), [], name)

    def test_a_temp_an_earlier_write_left_is_removed_at_the_next_write_of_its_file(self):
        """The three temps seen were each `<path>.<pid>.tmp` of a hook that had died hours before. The next write of
        that file removes a temp older than p4conf.TEMP_OLD_S, by any name p4conf's writers gave one. A young one
        is another writer's, under way, and a temp of another file waits for that file's own next write."""
        import time
        path = self.held("session.json")
        long_ago = time.time() - p4conf.TEMP_OLD_S - 5
        dead = [self.held(name) for name in ("session.json.12228.tmp", "session.json.33692.7044.tmp",
                                             "session.json.tmp", "session.json.k3x9q2ab.tmp")]
        elsewhere = self.held("ledger.json.12228.tmp")
        for old in dead + [elsewhere]:
            os.utime(old, (long_ago, long_ago))
        under_way = self.held("session.json.4321.tmp")
        p4conf.replace_text(path, '{"n": 1}\n')
        self.assertEqual(self.temps(), ["ledger.json.12228.tmp", "session.json.4321.tmp"])
        with open(path, encoding="utf-8") as f:
            self.assertEqual(json.load(f), {"n": 1})
        self.assertTrue(os.path.exists(under_way) and os.path.exists(elsewhere))

    @unittest.skipUnless(os.name == "nt", "a move meets a reader as PermissionError on Windows")
    def test_no_write_is_lost_to_a_reader_that_has_the_file_open(self):
        """The race itself, for a second: a process reads the file in a loop, as the hooks of other sessions read a
        session's record, and every write here lands."""
        import subprocess
        path = self.held("session.json")
        reader = ("import sys, time\n"
                  "path, end = sys.argv[1], time.time() + 1.0\n"
                  "while time.time() < end:\n"
                  "    try:\n"
                  "        with open(path, encoding='utf-8') as f:\n"
                  "            f.read()\n"
                  "    except OSError:\n"
                  "        pass\n")
        process = subprocess.Popen([sys.executable, "-I", "-c", reader, path])
        self.addCleanup(process.wait)               # before the folder goes, whatever the test met
        writes = 0
        while process.poll() is None:
            p4conf.replace_text(path, json.dumps({"n": writes}) + "\n")
            writes += 1
        self.assertEqual(process.returncode, 0)
        self.assertGreater(writes, 3)
        with open(path, encoding="utf-8") as f:
            self.assertEqual(json.load(f), {"n": writes - 1}, "the last write is the one the file holds")
        self.assertEqual(self.temps(), [])


class ImportLine(unittest.TestCase):
    """Fences 4.3 and 4.4 of the store plan: the keeper's import line in the project's .claude/rules/p4.md, the record of
    what it made, and `unkeep` with its switch, `claude.keep`. A new project's store is made as the keeper's tests make
    it, by a folder and p4conf.load, since these tests check the keeper and not the maker."""

    def setUp(self):
        from unittest import mock
        self.tmp = tempfile.mkdtemp(prefix="p4-import-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.project = os.path.join(self.tmp, "proj")
        os.makedirs(self.project)
        _git(self.project, "init", "-q")
        env = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": os.path.join(self.tmp, "config")})
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop("CLAUDE_PROJECT_DIR", None)
        os.environ.pop("CLAUDE_PID", None)
        binary = mock.patch.object(p4conf, "claude_binary", lambda: (None, False))
        binary.start()
        self.addCleanup(binary.stop)
        self.p4 = os.path.join(self.project, ".claude", "p4")
        self.md = os.path.join(self.project, ".claude", "rules", "p4.md")
        self.old = os.path.join(self.project, "CLAUDE.local.md")
        self.local = os.path.join(self.project, ".claude", "settings.local.json")
        self.start = {"source": "startup", "hook_event_name": "SessionStart"}

    def make(self):
        _make_store(self.project)

    def rec(self):
        return p4conf.read_record(self.p4)

    def text(self, p):
        return Path(p).read_text(encoding="utf-8")

    def exclude(self):
        return self.text(os.path.join(self.project, ".git", "info", "exclude")).splitlines()

    def fwd(self, p):
        return os.path.abspath(p).replace("\\", "/")

    def test_these_tests_run_the_copy_of_this_checkout(self):
        self.assertEqual(Path(p4conf.__file__).resolve(), (SRC / "p4conf.py").resolve())
        self.assertGreaterEqual(p4conf.KEEPER, 16)

    def test_the_line_is_written_once_and_the_two_files_the_keeper_made_are_each_in_made_and_in_exclude(self):
        self.make()
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n", "written once")
        rec = self.rec()
        self.assertEqual(rec["lines"][self.fwd(self.md)], {"entries": [p4conf.LINE], "hand": [], "gen": p4conf.GEN})
        self.assertEqual(rec["made"], {self.fwd(self.local): {"file": True, "exclude": ".claude/settings.local.json"},
                                       self.fwd(self.md): {"file": True, "exclude": ".claude/rules/p4.md"}})
        ex = self.exclude()
        self.assertEqual((ex.count(".claude/rules/p4.md"), ex.count(".claude/settings.local.json")), (1, 1))

    def test_a_claude_local_md_that_was_there_gets_the_line_appended_and_no_exclude_line(self):
        os.makedirs(os.path.dirname(self.md))
        Path(self.md).write_text("mine", encoding="utf-8")
        self.make()
        self.assertEqual(self.text(self.md), "mine\n" + p4conf.LINE + "\n")
        self.assertEqual(self.rec()["made"][self.fwd(self.md)], {"file": False, "exclude": ""})
        self.assertNotIn(".claude/rules/p4.md", self.exclude(), "a file that was there is not excluded by the keeper")

    def test_a_line_taken_out_by_hand_is_not_written_back(self):
        self.make()
        Path(self.md).write_text("mine\n", encoding="utf-8")
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.md), "mine\n")
        self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["hand"], [p4conf.LINE])
        self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["entries"], [])

    def test_with_owned_only_no_line_is_written_and_one_taken_out_by_hand_is_noted(self):
        self.make()
        Path(self.md).write_text("mine\n", encoding="utf-8")
        p4conf.keep_settings(self.project, owned_only=True)
        self.assertEqual(self.text(self.md), "mine\n")
        self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["hand"], [p4conf.LINE], "noted, as a key is")

    def test_importLine_false_takes_the_line_out_and_true_writes_it_again(self):
        self.make()
        p4conf.set_key(self.p4, "claude.importLine", False)
        p4conf.keep_settings(self.project)
        self.assertNotIn(p4conf.LINE, self.text(self.md))
        self.assertNotIn("lines", self.rec())
        p4conf.set_key(self.p4, "claude.importLine", True)
        p4conf.keep_settings(self.project)
        self.assertIn(p4conf.LINE, self.text(self.md))

    def test_the_two_new_keys_are_not_keys_of_a_settings_file_and_change_no_default(self):
        self.make()
        p4conf.set_key(self.p4, "claude.keep", True)
        p4conf.set_key(self.p4, "claude.importLine", True)
        want, others, conf, _other = p4conf.wants(self.p4, self.local)
        self.assertEqual(others, {}, "neither key is one the keeper leaves unwritten and asks about")
        self.assertNotIn("keep", [k for k, _v in p4conf._leaves(p4conf.DEFAULTS)])

    def test_unkeep_takes_out_every_key_rule_and_line_leaves_a_key_changed_by_hand_and_names_it(self):
        _write(self.local, {"spinnerTipsEnabled": False, "permissions": {"allow": ["Bash(ls *)"]}})
        self.make()
        got = self.read_json(self.local)
        self.assertIn("autoMemoryDirectory", got)
        got["plansDirectory"] = "elsewhere/plans"
        _write(self.local, got)
        lines = p4conf.unkeep(self.project)
        after = self.read_json(self.local)
        self.assertNotIn("autoMemoryDirectory", after)
        self.assertEqual(after["plansDirectory"], "elsewhere/plans", "a key changed by hand is left")
        self.assertTrue(any("plansDirectory" in l and "by hand" in l for l in lines), lines)
        self.assertEqual(after["spinnerTipsEnabled"], False)
        self.assertEqual(after["permissions"]["allow"], ["Bash(ls *)"], "the person's rule stays, p4's go")
        self.assertFalse(os.path.exists(self.md), "the file the keeper made and emptied is deleted")
        self.assertNotIn(".claude/rules/p4.md", self.exclude())
        self.assertFalse(os.path.exists(os.path.dirname(self.md)), "and the rules folder it then left empty")
        self.assertIs(p4conf.load(self.p4, write=False)["claude"]["keep"], False)

    def read_json(self, p):
        return json.loads(self.text(p))

    def test_unkeep_deletes_the_settings_file_and_the_md_the_keeper_made_and_both_exclude_lines(self):
        self.make()
        self.assertTrue(os.path.exists(self.local) and os.path.exists(self.md))
        lines = p4conf.unkeep(self.project)
        self.assertFalse(os.path.exists(self.local))
        self.assertFalse(os.path.exists(self.md))
        self.assertEqual([l for l in self.exclude() if l in (".claude/rules/p4.md", ".claude/settings.local.json")], [])
        self.assertTrue(any("deleted" in l for l in lines), lines)
        for part in ("files", "made", "lines", "rules", "toolRules", "generalRules", "askRules", "denyRules"):
            self.assertNotIn(part, self.rec(), part)

    def test_a_claude_local_md_left_with_a_newline_alone_counts_as_empty(self):
        self.make()
        Path(self.md).write_text(p4conf.LINE + "\n\n", encoding="utf-8")
        p4conf.unkeep(self.project)
        self.assertFalse(os.path.exists(self.md))

    def test_after_unkeep_no_start_writes_a_file_but_the_versions_still_go_into_the_record_and_keep_writes_them_again(self):
        self.make()
        p4conf.unkeep(self.project)
        before = os.path.exists(self.local), os.path.exists(self.md)
        p4conf.keep_settings(self.project, note={"plugins": {"p4-temportal@p4-marketplace": "9.9.9"}})
        self.assertEqual((os.path.exists(self.local), os.path.exists(self.md)), (False, False))
        self.assertEqual(before, (False, False))
        self.assertEqual(self.rec()["plugins"], {"p4-temportal@p4-marketplace": "9.9.9"})
        p4conf.set_key(self.p4, "claude.keep", True)
        p4conf.keep_settings(self.project)
        self.assertIn("autoMemoryDirectory", self.read_json(self.local))
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")

    def test_watch_runs_the_keeper_once_after_the_switch_and_not_again(self):
        from unittest import mock
        self.make()
        p4conf.watch(self.project, self.start)        # settles the record's versions and section
        p4conf.unkeep(self.project)
        with mock.patch.object(p4conf, "keep_settings", wraps=p4conf.keep_settings) as keeper:
            p4conf.watch(self.project, self.start)
            self.assertEqual(keeper.call_count, 1, "once after the switch is set")
            p4conf.watch(self.project, self.start)
            p4conf.watch(self.project, self.start)
            self.assertEqual(keeper.call_count, 1, "and not again at every start")
            # a setting changed, another file naming autoMemoryDirectory
            p4conf.set_key(self.p4, "temportal.compact_at", 50)
            _write(os.path.join(self.tmp, "config", "settings.json"), {"autoMemoryDirectory": "D:/elsewhere"})
            p4conf.watch(self.project, self.start)
            p4conf.watch(self.project, self.start)
            self.assertEqual(keeper.call_count, 1, "neither runs the keeper again while keep is false")
        self.assertFalse(os.path.exists(self.local))

    def test_read_record_checks_the_shapes_of_lines_and_made(self):
        f = self.fwd(self.md)
        os.makedirs(self.p4)
        _write(os.path.join(self.p4, "claude-settings.json"),
               {"lines": {f: 5, "ok": {"entries": [p4conf.LINE], "hand": [], "gen": 1}, "x": {"entries": 5}},
                "made": {f: 5, "ok": {"file": True, "exclude": ""}, "y": {"file": "no"}, "z": {"file": True,
                                                                                               "exclude": 3}}})
        rec = p4conf.read_record(self.p4)
        self.assertEqual(list(rec["lines"]), ["ok"])
        self.assertEqual(list(rec["made"]), ["ok"])

    def test_a_store_whose_record_holds_keeper_15_gets_the_line_at_its_next_watch(self):
        self.make()
        p4conf.watch(self.project, self.start)
        os.remove(self.md)
        rec = self.rec()
        rec.pop("lines")
        rec.pop("made")
        for v in rec["kept"].values():
            v["keeper"] = 15
        _write(os.path.join(self.p4, "claude-settings.json"), rec)
        p4conf.watch(self.project, self.start)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")

    def test_exclude_local_adds_each_of_the_two_lines_once(self):
        for line in (".claude/rules/p4.md", ".claude/settings.local.json"):
            self.assertTrue(p4conf.exclude_local(self.project, line), line)
            self.assertFalse(p4conf.exclude_local(self.project, line), "once")
        ex = self.exclude()
        self.assertEqual((ex.count(".claude/rules/p4.md"), ex.count(".claude/settings.local.json")), (1, 1))

    def test_unkeep_on_a_record_with_no_made_part_leaves_the_file_and_names_it(self):
        self.make()
        rec = self.rec()
        rec.pop("made")
        _write(os.path.join(self.p4, "claude-settings.json"), rec)
        lines = p4conf.unkeep(self.project)
        self.assertTrue(os.path.exists(self.local) and os.path.exists(self.md), "both files are left")
        self.assertTrue(any(self.fwd(self.local) in l and "left" in l for l in lines), lines)
        self.assertTrue(any(self.fwd(self.md) in l and "left" in l for l in lines), lines)
        self.assertIn(".claude/rules/p4.md", self.exclude(), "an exclude line of a store kept before is left")

    def earlier(self, text=None, made=True):
        """A store as 0.3.104 kept it: the earlier line in CLAUDE.local.md at the base, and its record."""
        self.make()
        p4conf.unkeep(self.project)
        p4conf.set_key(self.p4, "claude.keep", True)
        Path(self.old).write_text(p4conf.OLD_LINE + "\n" if text is None else text, encoding="utf-8")
        rec = self.rec()
        rec["lines"] = {self.fwd(self.old): {"entries": [p4conf.OLD_LINE], "hand": [], "gen": p4conf.GEN}}
        rec["made"] = {self.fwd(self.old): {"file": made, "exclude": ""}}
        _write(os.path.join(self.p4, "claude-settings.json"), rec)

    def test_the_earlier_line_leaves_the_base_and_the_file_the_keeper_made_goes(self):
        self.earlier()
        p4conf.keep_settings(self.project)
        self.assertFalse(os.path.exists(self.old), "the keeper made it and it held nothing else")
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")
        self.assertEqual(self.rec()["lines"][self.fwd(self.old)]["hand"], [p4conf.OLD_LINE],
                         "an earlier copy reads this and writes nothing back")

    def test_a_claude_local_md_with_ezexes_own_text_keeps_it_and_loses_only_the_line(self):
        self.earlier("mine\n" + p4conf.OLD_LINE + "\n", made=False)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n")
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")

    def test_an_earlier_line_taken_out_by_hand_is_not_written_into_the_rules_file(self):
        for noted in (True, False):                     # noted by an earlier run, or gone since the keeper wrote it
            with self.subTest(noted=noted):
                self.earlier("mine\n", made=False)
                if noted:
                    rec = self.rec()
                    rec["lines"][self.fwd(self.old)] = {"entries": [], "hand": [p4conf.OLD_LINE], "gen": p4conf.GEN}
                    _write(os.path.join(self.p4, "claude-settings.json"), rec)
                p4conf.keep_settings(self.project)
                p4conf.keep_settings(self.project)
                self.assertFalse(os.path.exists(self.md))
                self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["hand"], [p4conf.LINE])
                self.assertEqual(self.text(self.old), "mine\n")
                shutil.rmtree(os.path.join(self.project, ".claude"))
                os.remove(self.old)

    def test_a_second_run_after_the_move_writes_the_line_once_and_keeps_it(self):
        self.earlier()
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")
        self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["entries"], [p4conf.LINE])

    def test_after_the_move_unkeep_and_keep_and_the_switch_off_and_on_each_write_the_line_again(self):
        """The move leaves the earlier line in the earlier file's "hand", for an earlier copy to read. That entry is
        the move's own and not ezexe's, so the line is written again."""
        self.earlier()
        p4conf.keep_settings(self.project)
        p4conf.unkeep(self.project)
        self.assertFalse(os.path.exists(self.md))
        p4conf.set_key(self.p4, "claude.keep", True)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")
        p4conf.set_key(self.p4, "claude.importLine", False)
        p4conf.keep_settings(self.project)
        p4conf.set_key(self.p4, "claude.importLine", True)
        p4conf.keep_settings(self.project)
        self.assertIn(p4conf.LINE, self.text(self.md))
        self.assertFalse(os.path.exists(self.old))

    def test_an_earlier_line_no_record_names_is_moved_too_and_its_file_is_left(self):
        """Measured on 2026-11-30: `E:/projects/p4-phi/CLAUDE.local.md` held the line and its store's record had no
        `lines` part. The line is an earlier keeper's by its text, so it is moved; the record does not say the
        keeper made the file, so the file is left, here empty."""
        self.make()
        p4conf.unkeep(self.project)
        p4conf.set_key(self.p4, "claude.keep", True)
        Path(self.old).write_text(p4conf.OLD_LINE + "\n", encoding="utf-8")
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "", "one import of the store's text, not two")
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")
        self.assertEqual(self.rec()[p4conf.MOVED], [self.fwd(self.old)])

    def test_a_store_kept_by_keeper_19_moves_the_line_at_its_next_watch(self):
        self.assertGreaterEqual(p4conf.KEEPER, 20)
        self.make()
        p4conf.watch(self.project, self.start)          # settled under this copy's KEEPER
        os.remove(self.md)
        Path(self.old).write_text(p4conf.OLD_LINE + "\n", encoding="utf-8")
        rec = self.rec()
        rec["lines"] = {self.fwd(self.old): {"entries": [p4conf.OLD_LINE], "hand": [], "gen": 19}}
        rec["made"].pop(self.fwd(self.md), None)
        rec["made"][self.fwd(self.old)] = {"file": True, "exclude": ""}
        _write(os.path.join(self.p4, "claude-settings.json"), rec)
        p4conf.watch(self.project, self.start)
        self.assertTrue(os.path.exists(self.old), "nothing the watch compares has changed: the keeper does not run")
        rec = self.rec()
        for v in rec["kept"].values():
            v["keeper"] = 19                            # as the copy of 0.3.104 left it
        _write(os.path.join(self.p4, "claude-settings.json"), rec)
        p4conf.watch(self.project, self.start)
        self.assertFalse(os.path.exists(self.old))
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n")

    def test_an_earlier_line_ezexe_took_out_and_wrote_back_stays_and_no_second_import_is_written(self):
        self.earlier("mine\n", made=False)              # the keeper wrote the line, and ezexe has taken it out
        p4conf.keep_settings(self.project)              # this copy is the first to see it gone
        self.assertEqual(self.rec()["lines"][self.fwd(self.old)]["hand"], [p4conf.OLD_LINE])
        Path(self.old).write_text("mine\n" + p4conf.OLD_LINE + "\n", encoding="utf-8")
        p4conf.keep_settings(self.project)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n" + p4conf.OLD_LINE + "\n", "a line in the hand list is never taken")
        self.assertFalse(os.path.exists(self.md), "ezexe's line imports the store's text already")
        self.assertEqual(self.rec()["lines"][self.fwd(self.md)]["hand"], [p4conf.LINE])
        p4conf.set_key(self.p4, "claude.importLine", False)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n" + p4conf.OLD_LINE + "\n", "with the switch off too")

    def test_an_earlier_line_written_back_after_the_move_is_ezexes_and_stays(self):
        self.earlier()
        p4conf.keep_settings(self.project)              # the move
        Path(self.old).write_text(p4conf.OLD_LINE + "\n", encoding="utf-8")
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), p4conf.OLD_LINE + "\n")
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n", "the keeper's own line, written at the move, is kept")
        p4conf.unkeep(self.project)
        p4conf.set_key(self.p4, "claude.keep", True)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), p4conf.OLD_LINE + "\n")
        self.assertFalse(os.path.exists(self.md), "ezexe's line imports the text: the keeper writes no second import")

    def test_a_config_change_moves_nothing_and_notes_a_line_gone_by_hand(self):
        self.earlier()
        p4conf.keep_settings(self.project, owned_only=True)
        self.assertEqual(self.text(self.old), p4conf.OLD_LINE + "\n", "a ConfigChange moves nothing")
        self.assertFalse(os.path.exists(self.md), "and writes nothing")
        os.remove(self.old)                             # ezexe takes the file out
        p4conf.keep_settings(self.project, owned_only=True)
        rec = self.rec()
        self.assertEqual(rec["lines"][self.fwd(self.old)]["hand"], [p4conf.OLD_LINE])
        self.assertEqual(rec["lines"][self.fwd(self.md)]["hand"], [p4conf.LINE], "noted, and never written")
        p4conf.keep_settings(self.project)
        self.assertFalse(os.path.exists(self.md))

    def test_the_exclude_line_goes_with_the_file_the_keeper_made(self):
        self.earlier()
        self.assertTrue(p4conf.exclude_local(self.project, "CLAUDE.local.md"))
        rec = self.rec()
        rec["made"][self.fwd(self.old)] = {"file": True, "exclude": "CLAUDE.local.md"}
        _write(os.path.join(self.p4, "claude-settings.json"), rec)
        self.assertIn("CLAUDE.local.md", self.exclude())
        p4conf.keep_settings(self.project)
        self.assertFalse(os.path.exists(self.old))
        self.assertNotIn("CLAUDE.local.md", self.exclude())

    def test_an_earlier_file_that_cannot_be_read_or_written_is_left_and_moved_at_a_later_run(self):
        from unittest import mock
        self.earlier(made=False)
        other = (p4conf.OLD_LINE + "\n").encode("utf-16")
        Path(self.old).write_bytes(other)               # no UTF-8: the keeper cannot read it
        p4conf.keep_settings(self.project)
        self.assertEqual(Path(self.old).read_bytes(), other)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n", "the new line is written all the same")
        Path(self.old).write_text("mine\n" + p4conf.OLD_LINE + "\n", encoding="utf-8")
        real = p4conf._write_text

        def write(p, text):
            if os.path.abspath(p) == os.path.abspath(self.old):
                raise PermissionError(13, "denied", p)
            return real(p, text)

        with mock.patch.object(p4conf, "_write_text", write):
            p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n" + p4conf.OLD_LINE + "\n", "a write that fails leaves it")
        self.assertNotIn(p4conf.MOVED, self.rec())
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n", "and the next run moves it")

    def test_with_the_switch_off_an_earlier_line_no_record_names_is_taken_out_and_none_is_written(self):
        """`importLine` false asks for no import line of the keeper's, and the earlier line is the keeper's by its
        text: it goes, and nothing then imports the store's text."""
        self.make()
        p4conf.unkeep(self.project)
        p4conf.set_key(self.p4, "claude.keep", True)
        p4conf.set_key(self.p4, "claude.importLine", False)
        Path(self.old).write_text("mine\n" + p4conf.OLD_LINE + "\n", encoding="utf-8")
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.old), "mine\n")
        self.assertFalse(os.path.exists(self.md))
        p4conf.set_key(self.p4, "claude.importLine", True)
        p4conf.keep_settings(self.project)
        self.assertEqual(self.text(self.md), p4conf.LINE + "\n", "the switch on again writes the new line")


if __name__ == "__main__":
    unittest.main(verbosity=2)


class Defaults(unittest.TestCase):
    """DEFAULTS of this file, the `temportal` section, and what a store holds that this file does not read."""

    def setUp(self):
        self.p4 = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.p4, True)

    def read(self):
        with open(p4conf.path(self.p4), encoding="utf-8") as f:
            d = json.load(f)
        d.pop(p4conf.WRITTEN, None)
        return d

    def test_gen_is_raised_with_every_change_of_defaults(self):
        """DEFAULTS is pinned to its GEN: a change of a default fails here until GEN is raised and the pin below
        updated. 17 came with the defaults of p4.json held by the plugin that reads them, and 19 with the
        `temportal` section alone."""
        import hashlib
        pins = {17: "73bbe645123f7f3b", 18: "743a3f814e2a2907", 19: "37bfaaf3ca1d5557"}     # append only: one more for each GEN from 17 on
        got = hashlib.sha256(json.dumps(p4conf.DEFAULTS, sort_keys=True).encode()).hexdigest()[:16]
        self.assertEqual(p4conf.GEN, max(pins))
        self.assertEqual(pins[p4conf.GEN], got, "DEFAULTS changed: raise GEN and pin it")

    def test_a_key_nobody_reads_is_kept_as_it_is_and_named(self):
        """A top-level key of p4.json that p4-temportal does not read is kept as it is and named on stderr, and the
        plugin's own defaults are written beside it."""
        import contextlib
        import io
        held = {"nobody": {"reads": "this"}}
        with open(p4conf.path(self.p4), "w", encoding="utf-8") as f:
            json.dump(held, f)
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            p4conf.load(self.p4)
        self.assertIn("nobody", err.getvalue())
        on_disk = self.read()
        self.assertEqual(on_disk["nobody"], held["nobody"])
        self.assertEqual(on_disk["temportal"], p4conf.DEFAULTS["temportal"], "its own defaults are written")

    # what a load of p4-temportal 0.3.102 wrote: the group `scratchpad`, and the cache rule on the notebook's .out
    OLD_GROUP = {"asks": False, "ignorable_ext": ["log", "tmp"], "ignorable_dirs": ["bin"], "repo_uses_min_name": 6,
                 "repo_uses_max": 200, "repo_uses_lines": 10}
    OLD_CACHE = {"notebook/.out": {"max_age_days": 14, "max_mb": 500}, ".layout-conflicts": {"max_age_days": 30}}

    def old_store(self, cache, by_hand=False):
        """A p4.json as GEN 18 left it, its record included, with `cache` as temportal.cache: written by load, or
        set by hand, which the record then holds no entry for."""
        written = {f"scratchpad.{k}": {"v": v, "gen": 18} for k, v in self.OLD_GROUP.items()}
        if not by_hand:
            written["temportal.cache"] = {"v": cache, "gen": 18}
        held = {"scratchpad": self.OLD_GROUP, "temportal": {"cache": cache}, p4conf.WRITTEN: written}
        with open(p4conf.path(self.p4), "w", encoding="utf-8") as f:
            json.dump(held, f)

    def test_a_store_that_holds_the_scratchpad_group_loads_and_keeps_it(self):
        """A p4.json an earlier copy wrote, with the group `scratchpad` and the cache rule `notebook/.out`, loads with
        no error and no line on stderr, twice, and the file keeps the group as it held it."""
        import contextlib
        import io
        self.old_store(self.OLD_CACHE)
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            for _ in range(2):
                got = p4conf.load(self.p4)
        self.assertEqual(err.getvalue(), "")
        self.assertEqual(got["scratchpad"], self.OLD_GROUP)
        self.assertEqual(self.read()["scratchpad"], self.OLD_GROUP, "kept in the file as it was")
        self.assertEqual(p4conf.env_overrides({"P4_SCRATCHPAD_ASKS": "1"}), {}, "and its variable is read no more")

    def test_the_notebook_cache_rule_load_wrote_goes_and_one_set_by_hand_stays(self):
        """The rule on `notebook/.out` leaves a store's temportal.cache where load wrote the section, so the retention
        sweep clears nothing there any more, and stays where a hand changed the section, which is ezexe's own."""
        self.old_store(self.OLD_CACHE)
        self.assertEqual(p4conf.load(self.p4)["temportal"]["cache"], p4conf.DEFAULTS["temportal"]["cache"])
        self.assertNotIn("notebook/.out", self.read()["temportal"]["cache"])
        by_hand = {**self.OLD_CACHE, "notebook/.out": {"max_age_days": 3}}
        self.old_store(by_hand, by_hand=True)
        self.assertEqual(p4conf.load(self.p4)["temportal"]["cache"], by_hand)
        self.assertEqual(self.read()["temportal"]["cache"], by_hand)


class Names(unittest.TestCase):
    """What a plugin's files read of p4conf is in the p4conf.py of that plugin: each plugin holds a file of its own,
    so a name the split took from a plugin that still uses it fails here and not in a session."""

    def test_every_name_a_file_of_the_plugin_reads_of_p4conf_is_in_its_own(self):
        """Every .py file of the plugin is parsed with ast. Each attribute read from the name `p4conf`, an import
        inside a function included, and each `getattr(p4conf, "<text>")` is a name of the
        plugin's own p4conf. No file holds `from p4conf import` or `import p4conf as`, which this would not follow."""
        import ast
        plugin = SRC.parent
        wanted, followed = {}, []
        for path in sorted(plugin.rglob("*.py")):
            tree = ast.parse(path.read_text(encoding="utf-8"), str(path))
            for node in ast.walk(tree):
                if isinstance(node, ast.Attribute):
                    base = node.value
                    if isinstance(base, ast.Name) and base.id == "p4conf":
                        wanted.setdefault(node.attr, []).append(f"{path.name}:{node.lineno}")
                elif (isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "getattr"
                      and len(node.args) > 1 and isinstance(node.args[0], ast.Name) and node.args[0].id == "p4conf"
                      and isinstance(node.args[1], ast.Constant) and isinstance(node.args[1].value, str)):
                    wanted.setdefault(node.args[1].value, []).append(f"{path.name}:{node.lineno}")
                elif isinstance(node, ast.ImportFrom) and node.module == "p4conf":
                    followed.append(f"{path.name}:{node.lineno}")
                elif isinstance(node, ast.Import) and any(a.name == "p4conf" and a.asname for a in node.names):
                    followed.append(f"{path.name}:{node.lineno}")
        self.assertTrue(wanted, "the plugin's files read p4conf")
        self.assertEqual(followed, [], "an import this case does not follow")
        self.assertEqual({n: at for n, at in wanted.items() if not hasattr(p4conf, n)}, {})

    def test_every_global_a_function_of_the_plugins_p4conf_reads_is_a_name_of_it(self):
        """The plugin's own p4conf.py is read with symtable: every name a function of it reads as a global is a name of
        the module or of builtins, so a name the split took from a function that still reads it fails here."""
        import builtins
        import symtable
        path = SRC / "p4conf.py"
        top = symtable.symtable(path.read_text(encoding="utf-8"), str(path), "exec")
        known = {s.get_name() for s in top.get_symbols() if s.is_assigned() or s.is_imported() or s.is_namespace()}
        known |= {"__file__", "__name__"}
        missing = []

        def walk(table):
            for s in table.get_symbols():
                if s.is_global() and s.is_referenced() and s.get_name() not in known                         and not hasattr(builtins, s.get_name()):
                    missing.append(f"{s.get_name()} in {table.get_name()}")
            for child in table.get_children():
                walk(child)
        for child in top.get_children():
            walk(child)
        self.assertEqual(missing, [])
