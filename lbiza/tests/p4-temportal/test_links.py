#!/usr/bin/env python3
"""test_links.py: tests of p4-temportal's hooks/links.py, what the store holds of `~/.claude`.

Run: python -m pytest tests/p4-temportal/test_links.py

Every test has a `~/.claude` of its own, by CLAUDE_CONFIG_DIR, so none reaches the real one. Checked: each state of
hold(), each row of _merge_file(), which folders a start links, the guards, the debug logs' move, the record, both
switches, release(), and `store.py make` run as Claude Code runs it.
"""

import json
import os
import shutil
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
        self.t = os.path.join(self.p4, "temportal")
        os.makedirs(self.p4)
        os.makedirs(os.path.join(self.home, "projects"))
        self.appdata = os.path.join(self.root, "appdata")    # no test reaches the machine's own AppData
        env = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": self.home, "LOCALAPPDATA": self.appdata})
        env.start()
        self.addCleanup(env.stop)
        self.slug = links.slug_of(self.proj)
        self.folder = os.path.join(self.home, "projects", self.slug)
        self.place = os.path.join(self.t, "projects", links.short_name(self.slug))
        self.payload = {"hook_event_name": "SessionStart", "session_id": SID, "cwd": self.proj,
                        "transcript_path": os.path.join(self.folder, SID + ".jsonl")}
        self.let_go = []

    def tearDown(self):
        # every link goes as a link, so the cleanup enters no store
        for d, dirs, _files in os.walk(self.home):
            for n in list(dirs):
                if p4conf.is_link(os.path.join(d, n)):
                    hookio.drop_link(os.path.join(d, n))
                    dirs.remove(n)
        self.tmp.cleanup()

    def session(self):
        return links.session(self.payload, self.p4, let_go=self.let_go.append)

    def prompt(self):
        return links.prompt({**self.payload, "hook_event_name": "UserPromptSubmit"}, self.p4,
                            let_go=self.let_go.append)

    def claude(self, kind, sid=SID):
        """Claude Code's folder of `kind` for the session `sid`."""
        return dict((k, link) for k, link, _name in links.session_folders(sid))[kind]


class Hold(Base):
    def test_a_folder_that_is_not_there_is_linked_and_claude_codes_path_writes_into_the_store(self):
        self.assertEqual(self.session(), [])
        self.assertTrue(p4conf.is_link(self.folder))
        write(os.path.join(self.folder, SID + ".jsonl"), "a\n")
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), "a\n")
        self.assertEqual(self.let_go, [], "nothing was there to move")

    def test_an_empty_folder_is_linked(self):
        os.makedirs(self.folder)
        self.assertEqual(links.hold(self.folder, self.place), "linked")
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertEqual(links.hold(self.folder, self.place), "held")
        self.assertFalse(os.path.lexists(self.folder + links.SWAP), "the link's first name is gone")

    def test_a_folder_that_holds_files_is_set_aside_linked_and_moved_through_the_link(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        write(os.path.join(self.folder, OTHER, "tool-results", "r.txt"), "result")
        write(os.path.join(self.folder, SID + ".jsonl"), "mine\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        age(os.path.join(self.folder, OTHER))
        lines = self.session()
        aside = self.folder + links.MOVING
        self.assertEqual(self.let_go, [["finish", self.p4, SID]])
        self.assertEqual(len(lines), 1)
        self.assertIn("is now a link into the store", lines[0])
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertEqual(os.listdir(self.place), [SID + ".jsonl"],
                         "this session's transcript is moved before the start returns, the rest by the let-go process")
        with open(os.path.join(self.folder, SID + ".jsonl"), "a", encoding="utf-8", newline="\n") as f:
            f.write("after\n")                                           # Claude Code writes on, through the link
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
        self.assertNotIn(p4conf.fwd(self.folder), links.read(self.p4))

    def test_a_first_sessions_folder_is_linked_beside_the_empty_memory_folder_claude_code_just_made(self):
        """Measured on 2026-11-30 on Claude Code 2.1.330: a project's first session found its folder holding its own
        transcript and the `memory/` Claude Code had made a moment before, the start took that folder for another
        session's write and left the project's folder as it was, and deleting `~/.claude/projects` then took the
        session's first turn."""
        write(os.path.join(self.folder, SID + ".jsonl"), "mine\n")
        os.makedirs(os.path.join(self.folder, "memory"))
        self.session()
        self.assertTrue(p4conf.is_link(self.folder), "an empty folder is no session's write")
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), "mine\n",
                         "this session's transcript is in the store before the start returns")
        write(os.path.join(self.folder, SID + ".jsonl"), "mine\nnext\n")     # Claude Code writes on, through the link
        links.main(self.let_go[-1])
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), "mine\nnext\n")

    def test_a_folder_another_session_just_made_a_file_in_still_waits(self):
        write(os.path.join(self.folder, SID + ".jsonl"), "mine\n")
        write(os.path.join(self.folder, OTHER, "tool-results", "r.txt"), "live")
        self.session()
        self.assertFalse(p4conf.is_link(self.folder))

    def test_a_busy_session_holds_its_projects_folder_and_an_idle_one_does_not(self):
        live = os.path.join(self.home, "sessions", f"{os.getpid()}.json")
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "busy"}))
        self.assertEqual(links.live_busy(SID), ({OTHER}, {self.slug.lower()}))
        self.assertEqual(links.live_busy(OTHER), (set(), set()), "a session is never held by itself")
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "idle"}))
        self.assertEqual(links.live_busy(SID), (set(), set()))
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "busy"}))
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        self.session()
        self.assertFalse(p4conf.is_link(self.folder), "the busy session's project folder waits")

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
        self.assertIsNone(links.project_folder({"session_id": SID}))
        self.assertIsNone(links.project_folder({"transcript_path": os.path.join(self.proj, "t.jsonl")}))
        self.payload["transcript_path"] = os.path.join(self.proj, "t.jsonl")
        self.assertEqual(self.session(), [])
        self.assertFalse(os.path.lexists(self.claude("file-history")))


class Sessions(Base):
    def test_this_sessions_own_folders_are_linked_whether_they_hold_anything_or_not(self):
        os.makedirs(self.claude("session-env"))              # Claude Code makes it before SessionStart, empty
        self.session()
        for kind, name in (("file-history", SID), ("session-env", SID), ("tasks", "session-" + SID[:8])):
            link = self.claude(kind)
            self.assertTrue(p4conf.is_link(link), kind)
            write(os.path.join(link, "x"), kind)
            self.assertEqual(read(os.path.join(self.t, kind, name, "x")), kind)
        self.assertEqual(self.let_go, [])

    def test_an_earlier_sessions_folder_is_linked_only_where_it_holds_files(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        kept = write(os.path.join(self.claude("file-history", OTHER), "a@v1"), "one")
        age(os.path.join(self.claude("file-history", OTHER), "a@v1"))
        os.makedirs(self.claude("session-env", OTHER))
        self.session()
        self.assertIsNone(kept)
        self.assertTrue(p4conf.is_link(self.claude("file-history", OTHER)))
        self.assertFalse(p4conf.is_link(self.claude("session-env", OTHER)), "it holds nothing: left as it is")
        self.assertFalse(os.path.lexists(self.claude("tasks", OTHER)), "none is made for a session that had none")
        links.main(self.let_go[-1])
        self.assertEqual(read(os.path.join(self.t, "file-history", OTHER, "a@v1")), "one")

    def test_an_earlier_sessions_folder_just_written_waits(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        write(os.path.join(self.claude("file-history", OTHER), "a@v1"), "one")
        self.session()
        self.assertFalse(p4conf.is_link(self.claude("file-history", OTHER)))


class Teams(Base):
    def test_a_teams_folder_is_linked_once_claude_code_made_it_and_none_is_made_for_a_session_with_no_team(self):
        """agent-teams.md: the team of a session is `~/.claude/teams/session-` and eight characters of its id, with
        its `config.json` and `inboxes/`. A folder made ahead of the team would be a team Claude Code did not make."""
        team = self.claude("teams")
        self.assertEqual(os.path.basename(team), "session-" + SID[:8])
        self.session()
        self.assertFalse(os.path.lexists(team), "no team: no folder")
        self.assertEqual(self.prompt(), [])
        self.assertFalse(os.path.lexists(team))
        write(os.path.join(team, "config.json"), "{}")
        write(os.path.join(team, "inboxes", "lead.json"), "[]")
        self.prompt()
        self.assertTrue(p4conf.is_link(team))
        links.main(self.let_go[-1])
        kept = os.path.join(self.t, "teams", "session-" + SID[:8])
        self.assertEqual((read(os.path.join(kept, "config.json")), read(os.path.join(kept, "inboxes", "lead.json"))),
                         ("{}", "[]"))
        self.assertIn(p4conf.fwd(team), links.read(self.p4))

    def test_an_uploads_folder_is_linked_once_claude_code_made_it(self):
        up = self.claude("uploads")
        self.assertEqual(os.path.basename(up), SID)
        self.session()
        self.assertFalse(os.path.lexists(up))
        write(os.path.join(up, "photo.jpg"), "bytes")
        self.prompt()
        self.assertTrue(p4conf.is_link(up))
        links.main(self.let_go[-1])
        self.assertEqual(read(os.path.join(self.t, "uploads", SID, "photo.jpg")), "bytes")


@unittest.skipUnless(os.name == "nt", "the folder's place is seen on Windows alone")
class Logs(Base):
    def test_a_projects_mcp_logs_are_linked_once_quiet_and_a_log_just_written_waits(self):
        logs = os.path.join(self.appdata, "claude-cli-nodejs", "Cache", self.slug)
        self.assertEqual(links.logs_folder(self.slug), logs)
        log = os.path.join(logs, "mcp-logs-terminal", "2026-11-30T05-39-19-966Z.jsonl")
        write(log, "{}\n")
        age(os.path.dirname(log))                       # the server's folder is an hour old, and its log just written
        self.session()
        self.assertFalse(p4conf.is_link(logs), "a log written in the last minute holds the folder")
        age(log)
        self.prompt()
        self.assertTrue(p4conf.is_link(logs))
        self.assertTrue(os.path.isdir(os.path.join(logs, "mcp-logs-terminal")),
                        "the server's folder is there before the process let go of has moved a log")
        links.main(self.let_go[-1])
        kept = os.path.join(self.t, "mcp-logs", links.short_name(self.slug), "mcp-logs-terminal",
                            "2026-11-30T05-39-19-966Z.jsonl")
        self.assertEqual(read(kept), "{}\n")


class Prompt(Base):
    def test_a_link_deleted_in_the_session_is_made_again_at_the_next_prompt_with_what_was_written_since(self):
        """Deleting `~/.claude/projects` takes the link and leaves the store. Claude Code then makes the folder
        again and writes the rest of the transcript there, where the next deletion would take it."""
        one = '{"timestamp":"2026-11-30T15:00:00.000Z","n":1}\n'
        two = '{"timestamp":"2026-11-30T15:05:00.000Z","n":2}\n'
        self.session()
        write(os.path.join(self.folder, SID + ".jsonl"), one)
        history = self.claude("file-history")
        hookio.drop_link(self.folder)
        hookio.drop_link(history)
        write(os.path.join(self.folder, SID + ".jsonl"), two)
        self.prompt()
        self.assertTrue(p4conf.is_link(self.folder))
        self.assertTrue(p4conf.is_link(history))
        self.assertEqual(read(os.path.join(self.place, SID + ".jsonl")), one + two,
                         "the store's lines first, and whole before the prompt goes on")
        self.assertEqual(read(os.path.join(self.folder, SID + ".jsonl")), one + two)

    def test_a_prompt_that_finds_each_link_in_place_does_no_more(self):
        self.session()
        with mock.patch.object(links, "session") as again:
            self.assertEqual(self.prompt(), [])
        again.assert_not_called()

    def test_a_prompt_links_nothing_where_a_switch_is_off_or_the_transcript_is_elsewhere(self):
        p4conf.set_key(self.p4, "claude.links", False)
        self.assertEqual(self.prompt(), [])
        self.assertFalse(os.path.lexists(self.folder))
        p4conf.set_key(self.p4, "claude.links", True)
        self.payload["transcript_path"] = os.path.join(self.proj, "t.jsonl")
        self.assertEqual(self.prompt(), [])
        self.assertFalse(os.path.lexists(self.folder))


class Debug(Base):
    def log(self, sid):
        return os.path.join(self.home, "debug", sid + ".txt")

    def test_the_debug_log_of_a_quiet_session_of_the_project_is_moved_and_its_later_lines_come_after(self):
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        age(os.path.join(self.folder, OTHER + ".jsonl"))
        write(self.log(OTHER), "first run\n")
        age(self.log(OTHER))
        write(self.log(SID), "this session, still written\n")
        age(self.log(SID))
        write(self.log("abcdef01-0000-0000-0000-000000000000"), "another project's\n")
        age(self.log("abcdef01-0000-0000-0000-000000000000"))
        self.session()
        self.assertEqual(self.let_go[-1], ["finish", self.p4, SID])
        links.main(self.let_go[-1])
        kept = os.path.join(self.t, "debug", OTHER + ".txt")
        self.assertEqual(read(kept), "first run\n")
        self.assertFalse(os.path.exists(self.log(OTHER)))
        self.assertTrue(os.path.exists(self.log(SID)), "this session's own log is still being written")
        self.assertTrue(os.path.exists(self.log("abcdef01-0000-0000-0000-000000000000")))
        write(self.log(OTHER), "resumed\n")                  # the session ran again in debug mode
        age(self.log(OTHER))
        links.finish(self.p4, SID)
        self.assertEqual(read(kept), "first run\nresumed\n")

    def test_a_log_just_written_or_of_a_busy_session_stays(self):
        self.session()
        write(os.path.join(self.folder, OTHER + ".jsonl"), "old\n")
        write(self.log(OTHER), "live\n")
        links.finish(self.p4, SID)
        self.assertTrue(os.path.exists(self.log(OTHER)), "written in the last minute")
        age(self.log(OTHER))
        live = os.path.join(self.home, "sessions", f"{os.getpid()}.json")
        write(live, json.dumps({"pid": os.getpid(), "sessionId": OTHER, "cwd": self.proj, "status": "busy"}))
        links.finish(self.p4, SID)
        self.assertTrue(os.path.exists(self.log(OTHER)), "its session is busy")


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
    def pair(self, old, new, name="f.jsonl", **more):
        s, t = os.path.join(self.root, "s", name), os.path.join(self.root, "t", name)
        write(s, old)
        if new is None:
            if os.path.exists(t):
                os.remove(t)
        else:
            write(t, new)
        links._merge_file(s, t, **more)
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
        s, t = self.pair("a\n", "z\n", name="f.txt", later=True)
        self.assertEqual((os.path.exists(s), read(t)), (False, "z\na\n"), "other lines, with `later`: its lines last")
        s, t = self.pair("a", "z", name="g.txt")
        self.assertEqual((os.path.exists(s), read(t), read(t + links.BEFORE)), (False, "z", "a"),
                         "anything else: kept beside it")

    def test_two_parts_of_one_transcript_are_merged_by_the_time_of_each_line(self):
        """A transcript's line holds the time it was written under `timestamp`, at its top level. The part the store
        holds is the earlier one after a link was deleted, and the later one after a folder was set aside."""
        a = '{"timestamp":"2026-11-30T15:00:00.000Z","n":1}\n{"n":"no time of its own: it stays under the line above"}\n'
        b = '{"message":{"timestamp":"2026-11-30T14:00:00.000Z"},"timestamp":"2026-11-30T15:05:00.000Z","n":2}\n'
        c = '{"timestamp":"2026-11-30T15:09:00.000Z","n":3}\n'
        s, t = self.pair(b, a)
        self.assertEqual((os.path.exists(s), read(t)), (False, a + b), "the store held the earlier part")
        s, t = self.pair(a, b)
        self.assertEqual(read(t), a + b, "the folder held the earlier part")
        s, t = self.pair(b, a + c)
        self.assertEqual(read(t), a + b + c, "lines on both sides of it")
        s, t = self.pair(b.rstrip("\n"), a)
        self.assertEqual(read(t), a + b, "a last line with no end takes one, so no two lines run together")
        s, t = self.pair('{"n":"head"}\n' + c, a)
        self.assertEqual(read(t), a + '{"n":"head"}\n' + c, "a line ahead of a file's first time goes with that time")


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
    def test_the_record_holds_each_link_and_its_place(self):
        self.session()
        rec = links.read(self.p4)
        self.assertEqual(rec[p4conf.fwd(self.folder)], p4conf.fwd(self.place))
        self.assertEqual(len(rec), 4, "the project's folder and this session's three")
        self.assertEqual(links.record_path(self.p4), os.path.join(self.t, "links.json"))

    def test_a_link_whose_place_in_the_store_is_gone_is_dropped_with_its_entry(self):
        self.session()
        history = self.claude("file-history")
        os.rmdir(os.path.join(self.t, "file-history", SID))
        self.payload["session_id"] = OTHER
        self.session()
        self.assertFalse(os.path.lexists(history), "no dangling link is left in Claude Code's folder")
        self.assertNotIn(p4conf.fwd(history), links.read(self.p4))

    def test_release_makes_each_folder_a_folder_again_with_what_the_store_held(self):
        self.session()
        write(os.path.join(self.folder, SID + ".jsonl"), "a\n")
        write(os.path.join(self.t, "debug", OTHER + ".txt"), "log\n")
        out = links.release(self.p4)
        self.assertEqual(len(out), 5, "four folders and the debug logs")
        self.assertFalse(p4conf.is_link(self.folder))
        self.assertEqual(read(os.path.join(self.folder, SID + ".jsonl")), "a\n")
        self.assertEqual(read(os.path.join(self.home, "debug", OTHER + ".txt")), "log\n")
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
        for kind in ("file-history", "session-env", "tasks"):
            self.assertTrue(p4conf.is_link(self.claude(kind)), kind)
        for path in ("links.json", "projects/x", "file-history/x", "session-env/x", "tasks/x", "teams/x",
                     "uploads/x",
                     "mcp-logs/x",
                     "debug/x.txt"):
            ignored = subprocess.run(["git", "-C", self.p4, "check-ignore", "-q", "temportal/" + path])
            self.assertEqual(ignored.returncode, 0, f"the store's git holds nothing of what the links hold: {path}")


if __name__ == "__main__":
    unittest.main()
