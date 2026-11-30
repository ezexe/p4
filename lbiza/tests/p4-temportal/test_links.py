#!/usr/bin/env python3
"""test_links.py: tests of p4-temportal's hooks/links.py, the folders of `~/.claude` linked into the store.

Run: python -m pytest tests/p4-temportal/test_links.py

Every test has a `~/.claude` of its own, by CLAUDE_CONFIG_DIR, so none reaches the real one. Checked: each state of
hold(), each row of _merge_file(), the guard of a project's folder, the record, both switches, release(), and `store.py
make` run as Claude Code runs it.
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SRC = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..",
                                    "plugins", "p4-temportal", "hooks"))
sys.path.insert(0, SRC)
import hookio  # noqa: E402
import links  # noqa: E402
import p4conf  # noqa: E402

SID = "11111111-2222-3333-4444-555555555555"
OTHER = "99999999-2222-3333-4444-555555555555"


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def age(path, seconds=3600):
    t = time.time() - seconds
    os.utime(path, (t, t))


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.root = os.path.realpath(self.tmp.name)
        self.home = os.path.join(self.root, "home", ".claude")
        self.proj = os.path.join(self.root, "proj")
        self.p4 = os.path.join(self.proj, ".claude", "p4")
        os.makedirs(self.p4)
        os.makedirs(os.path.join(self.home, "projects"))
        env = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": self.home})
        env.start()
        self.addCleanup(env.stop)
        self.slug = links.slug_of(self.proj)
        self.folder = os.path.join(self.home, "projects", self.slug)
        self.place = os.path.join(self.p4, "temportal", "projects", links.short_name(self.slug))
        self.history = os.path.join(self.home, "file-history", SID)
        self.payload = {"hook_event_name": "SessionStart", "session_id": SID, "cwd": self.proj,
                        "transcript_path": os.path.join(self.folder, SID + ".jsonl")}
        self.let_go = []

    def tearDown(self):
        # a link goes as a link, so the cleanup enters no store
        for d in (self.folder, self.history, os.path.join(self.home, "file-history", OTHER)):
            if p4conf.is_link(d):
                hookio.drop_link(d)
        self.tmp.cleanup()

    def session(self):
        return links.session(self.payload, self.p4, let_go=self.let_go.append)


class Hold(Base):
    def test_a_folder_that_is_not_there_is_linked_and_claude_codes_path_writes_into_the_store(self):
        self.assertEqual(self.session(), [])
        self.assertTrue(p4conf.is_link(self.folder))
        write(os.path.join(self.folder, SID + ".jsonl"), "a\n")
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), "a\n")
        self.assertTrue(p4conf.is_link(self.history), "the session's file history is linked at the same start")
        write(os.path.join(self.history, "x@v1"), "one")
        kept = os.path.join(self.p4, "temportal", "file-history", SID)
        self.assertEqual(read(os.path.join(kept, "x@v1")), "one")
        self.assertEqual(links.read(self.p4), {p4conf.fwd(self.folder): p4conf.fwd(self.place),
                                               p4conf.fwd(self.history): p4conf.fwd(kept)})
        self.assertEqual(self.let_go, [], "nothing was there to move")

    def test_an_empty_folder_is_linked(self):
        os.makedirs(self.folder)
        self.assertEqual(links.hold(self.folder, self.place), "linked")
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertEqual(links.hold(self.folder, self.place), "held")

    def test_a_folder_that_holds_files_is_set_aside_linked_and_moved_through_the_link(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        write(os.path.join(self.folder, OTHER, "tool-results", "r.txt"), "result")
        write(os.path.join(self.folder, SID + ".jsonl"), "mine\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        age(os.path.join(self.folder, OTHER))
        lines = self.session()
        aside = self.folder + links.MOVING
        self.assertEqual(self.let_go, [["merge", aside, self.folder, SID]])
        self.assertEqual(len(lines), 1)
        self.assertIn("is now a link into the store", lines[0])
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertEqual(os.listdir(self.place), [], "the move is the let-go process's")
        write(os.path.join(self.folder, SID + ".jsonl"), "after\n")      # Claude Code writes on, through the link
        self.assertEqual(self.session(), [], "a start that finds the move unfinished says nothing again")
        self.assertEqual(len(self.let_go), 2, "and lets the move go again")
        self.assertEqual(links.main(self.let_go[0]), 0)
        self.assertFalse(os.path.exists(aside))
        self.assertEqual(read(os.path.join(self.place, OTHER + ".jsonl")), "old\n")
        self.assertEqual(read(os.path.join(self.place, OTHER, "tool-results", "r.txt")), "result")
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), "mine\nafter\n",
                         "the lines written through the link come after the ones the folder held")
        self.assertEqual(links.hold(self.folder, self.place), "held")

    def test_a_folder_another_session_just_wrote_in_is_left_for_a_later_start(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "live\n")
        self.assertEqual(self.session(), [])
        self.assertFalse(p4conf.is_link(self.folder))
        self.assertEqual(self.let_go, [])
        self.assertNotIn(p4conf.fwd(self.folder), links.read(self.p4))

    def test_a_busy_session_of_the_folder_holds_the_move_and_an_idle_one_does_not(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        live = os.path.join(self.home, "sessions", f"{os.getpid()}.json")
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "busy"}))
        self.assertTrue(links.busy(self.folder, SID))
        self.assertFalse(links.busy(self.folder, OTHER), "a session is never held by itself")
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "idle"}))
        self.assertFalse(links.busy(self.folder, SID))
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj + "-2", "status": "busy"}))
        self.assertFalse(links.busy(self.folder, SID), "a busy session of another project holds nothing here")

    def test_a_link_to_another_place_and_a_file_are_left_as_they_are(self):
        elsewhere = os.path.join(self.root, "elsewhere")
        os.makedirs(elsewhere)
        hookio.make_link(elsewhere, self.folder)
        self.assertEqual(links.hold(self.folder, self.place), "other")
        self.assertTrue(hookio.same(self.folder, elsewhere))
        hookio.drop_link(self.folder)
        write(self.folder, "a file")
        self.assertEqual(links.hold(self.folder, self.place), "other")
        os.remove(self.folder)

    def test_a_start_cut_between_the_rename_and_the_link_is_finished_by_the_next(self):
        aside = self.folder + links.MOVING
        write(os.path.join(aside, OTHER + ".jsonl"), "old\n")
        age(os.path.join(aside, OTHER + ".jsonl"))
        self.assertEqual(links.hold(self.folder, self.place), "moving")
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertEqual(links.merge(aside, self.folder), 0)
        self.assertEqual(read(os.path.join(self.place, OTHER + ".jsonl")), "old\n")

    def test_no_transcript_under_claude_codes_projects_folder_links_nothing(self):
        self.assertEqual(links.kinds({"session_id": SID}), [])
        self.assertEqual(links.kinds({"session_id": SID, "transcript_path": os.path.join(self.proj, "t.jsonl")}), [])
        self.assertFalse(os.path.lexists(self.history))


class Names(Base):
    def test_a_projects_folder_has_a_short_name_in_the_store_that_keeps_two_paths_apart(self):
        """Measured on Windows: a store path holding the whole slug of a deep project passed 260 characters and the
        folder could not be made."""
        deep = "C--Users-someone-AppData-Local-Temp-" + "x" * 120 + "-proj"
        name = links.short_name(deep)
        self.assertRegex(name, r"^proj-[0-9a-f]{8}$")
        self.assertNotEqual(name, links.short_name(deep.replace("someone", "another")))
        self.assertEqual(name, links.short_name(deep.upper().replace("PROJ", "proj")), "one folder in any letter case")


class MergeFile(Base):
    def pair(self, old, new, name="f.jsonl"):
        s, t = os.path.join(self.root, "s", name), os.path.join(self.root, "t", name)
        write(s, old)
        if new is None:
            if os.path.exists(t):
                os.remove(t)
        else:
            write(t, new)
        links._merge_file(s, t)
        return s, t

    def test_each_row_of_the_table(self):
        s, t = self.pair("a\n", None)
        self.assertEqual((os.path.exists(s), read(t)), (False, "a\n"), "nothing there: it takes the name")
        s, t = self.pair("a\n", "a\nb\n")
        self.assertEqual((os.path.exists(s), read(t)), (False, "a\nb\n"), "all of it and more: it goes")
        s, t = self.pair("a\nb\n", "a\n")
        self.assertEqual((os.path.exists(s), read(t)), (False, "a\nb\n"), "only its start: it takes the name")
        s, t = self.pair("a\n", "z\n")
        self.assertEqual((os.path.exists(s), read(t)), (False, "a\nz\n"), "other lines of a .jsonl: its lines first")
        s, t = self.pair("a", "z", name="f.txt")
        self.assertEqual((os.path.exists(s), read(t), read(t + links.BEFORE)), (False, "z", "a"),
                         "anything else: kept beside it")


class LongPaths(Base):
    def test_a_file_whose_path_passes_260_characters_is_moved(self):
        src, dst = os.path.join(self.root, "from"), os.path.join(self.root, "into")
        deep = os.path.join(*["d" * 40] * 7, "f.txt")
        self.assertGreater(len(os.path.join(src, deep)), 260)
        os.makedirs(links._long(os.path.dirname(os.path.join(src, deep))))
        with open(links._long(os.path.join(src, deep)), "w", encoding="utf-8") as f:
            f.write("deep")
        self.assertEqual(links.merge(src, dst), 0)
        with open(links._long(os.path.join(dst, deep)), encoding="utf-8") as f:
            self.assertEqual(f.read(), "deep")
        self.assertFalse(os.path.exists(src))
        import shutil
        shutil.rmtree(links._long(dst))                 # by the long form, which the cleanup of the folder lacks


class Switches(Base):
    def test_either_switch_of_the_claude_section_turns_the_links_off(self):
        for key in ("links", "keep"):
            p4conf.set_key(self.p4, "claude." + key, False)
            self.assertEqual(self.session(), [])
            self.assertFalse(os.path.lexists(self.folder), key)
            p4conf.set_key(self.p4, "claude." + key, True)
        self.session()
        self.assertTrue(p4conf.is_link(self.folder))

    def test_the_switch_is_one_of_p4s_own_keys_and_never_asked_about(self):
        self.assertIn("links", p4conf.OWN_KEYS)


class Record(Base):
    def test_a_link_whose_place_in_the_store_is_gone_is_dropped_with_its_entry(self):
        self.session()
        os.rmdir(os.path.join(self.p4, "temportal", "file-history", SID))
        self.payload["session_id"] = OTHER
        self.session()
        self.assertFalse(os.path.lexists(self.history), "no dangling link is left in Claude Code's folder")
        self.assertNotIn(p4conf.fwd(self.history), links.read(self.p4))

    def test_release_makes_each_folder_a_folder_again_with_what_the_store_held(self):
        self.session()
        write(os.path.join(self.folder, SID + ".jsonl"), "a\n")
        out = links.release(self.p4)
        self.assertEqual(len(out), 2)
        self.assertFalse(p4conf.is_link(self.folder))
        self.assertEqual(read(os.path.join(self.folder, SID + ".jsonl")), "a\n")
        self.assertFalse(os.path.exists(os.path.join(self.place, SID + ".jsonl")))
        self.assertEqual(links.read(self.p4), {})


class Make(Base):
    def test_store_make_links_the_sessions_folders_as_claude_code_runs_it(self):
        subprocess.run(["git", "-C", self.proj, "init", "-q"], check=True, capture_output=True)
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_PROJECT_DIR"}
        env.update(CLAUDE_PROJECT_DIR=self.proj, CLAUDE_CONFIG_DIR=self.home)
        r = subprocess.run([sys.executable, "-I", "-X", "utf8", os.path.join(SRC, "store.py"), "make"],
                           input=json.dumps({**self.payload, "source": "startup"}), capture_output=True, text=True,
                           env=env, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(p4conf.is_link(self.folder), r.stdout + r.stderr)
        self.assertTrue(p4conf.is_link(self.history))
        for path in ("temportal/links.json", "temportal/projects/x", "temportal/file-history/x"):
            ignored = subprocess.run(["git", "-C", self.p4, "check-ignore", "-q", path])
            self.assertEqual(ignored.returncode, 0, f"the store's git holds nothing of what the links hold: {path}")


if __name__ == "__main__":
    unittest.main()
