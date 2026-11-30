#!/usr/bin/env python3
"""coworker.py: a plan's groups of sections as the coworkers that read and land them.

    python -m pytest tests/p4-phi/test_coworker.py

A coworker's start file is a `claude -p` run (or, in the `interactive` worker mode, an interactive `claude` run with
the team variable set), in the checkout, with a session id p4-phi gives it, a resume file beside it and a settings
file that turns p4's plugins off. A coworker and a terminal worker are each a node, a store nested in their
starter's, where their files are.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SRC = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..",
                                    "plugins", "p4-phi", "scripts"))
sys.path.insert(0, SRC)
import phi  # noqa: E402,F401  phi.py hands its own module to upkeep.py, which coworker.py reads
import coworker  # noqa: E402
import p4conf  # noqa: E402
import plans  # noqa: E402
import relay  # noqa: E402

TICKS = chr(96) * 3
FIVE = "".join(f"{TICKS}python\nx = {k}\n{TICKS}\n\n" for k in range(5))    # a group's fill, sections.FULL
PLAN = ("# The exporter's move\n\n## Context\n\nNo worker lands this.\n\n"
        "## 1. The writer\n\n- **Files:** `src/export/writer.py`\n- **Depends on:** none\n"
        "- **Checks:** `python -m pytest tests/test_writer.py`\n\n" + FIVE +
        "## 2. The page\n\n- **Files:** `docs/export.md`\n- **Depends on:** none\n\n" + FIVE)
SMALL = "# A note\n\n## 1. The page\n\n- **Files:** `docs/export.md`\n\n" + f"{TICKS}markdown\nA line.\n{TICKS}\n"
WHO = "Plan: the exporter's \"move\" $HOME"
TODAY = ('{"enabledPlugins": {"p4-phi@p4-marketplace": false, "p4-temportal@p4-marketplace": false, '
         '"p4-skillex@p4-marketplace": false}}')
PLANNER = "local_plan0001"
TOP3 = ("# Top plan\n\n## Context\n\nNo planner.\n\n" + "".join(
    f"## {k}. Part {k}\n\n- **Files:** `src/p{k}.py`\n- **Runner:** interactive\n- **Depends on:** none\n"
    f"- **Done when:** MARK{k}\n\n"
    for k in (1, 2, 3)))


class Coworker(unittest.TestCase):
    def setUp(self):
        base = tempfile.TemporaryDirectory(prefix="p4-phi-coworker-")
        self.addCleanup(base.cleanup)
        self.base = os.path.realpath(base.name)    # the long path, since a short one holds a `~` a task line drops
        self.path = os.path.join(self.base, "plan.md")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(PLAN)
        self.home = os.path.join(self.base, "proj", ".claude", "p4")
        os.makedirs(self.home)

    def node(self, i=1):
        """The folder of the i-th worker's node, in phi/tree: the planner is no node, so it sits at the top."""
        return os.path.join(self.home, "phi", relay.TREE, (i if isinstance(i, str) else coworker.worker_name(self.path, [str(i)]))).replace("\\", "/")

    def drafts(self, path=None, checkout="E:/repo"):
        return coworker.drafts(path or self.path, checkout)

    def land(self, path=None, mode="auto", claim=True):
        return coworker.land(path or self.path, "E:/repo", WHO, mode, self.home, PLANNER, claim=claim,
                             windows=True)

    def test_drafts_print_each_group_with_its_sections_fences_and_whether_it_earns_a_team_and_make_nothing(self):
        first, second = self.drafts()
        self.assertEqual((first["sections"], first["fences"], first["team"]), (["1"], 5, True))
        self.assertEqual((second["sections"], second["fences"], second["team"]), (["2"], 5, True))
        self.assertEqual([sorted(one) for one in (first, second)], [["fences", "sections", "team"]] * 2)
        self.assertEqual([sorted(one) for one in self.land(claim=False)], [["name", "sections"]] * 2)
        self.assertFalse(os.path.exists(os.path.join(self.home, "phi", relay.TREE)), "nothing is made")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(SMALL)
        self.assertEqual(self.drafts(), [{"sections": ["1"], "fences": 1, "team": False}])
        self.assertEqual(len(self.land()), 1, "a terminal worker lands a group that earns no team")

    def test_a_planners_task_names_its_title_asks_for_three_readers_and_holds_no_character_a_shell_reads(self):
        said = coworker.planner_task("Plan: the exporter's \"move\" $HOME")
        self.assertNotRegex(said, r"['\"`$;|&<>\\]")
        self.assertIn("plan-planner", said)
        self.assertIn("fences, sources and checks", said)
        self.assertIn("ExitPlanMode", said)
        self.assertIn("the exporter s  move   HOME", said)

    def test_a_planner_starts_on_fable_at_high_and_a_briefs_own_effort_line_still_wins(self):
        coworker.plans.PARENT_EFFORT = ""
        self.assertEqual(coworker.planner_level(), {"model": "claude-fable-5-2", "effort": "high"})
        found = coworker.worker("tw-plan-0006", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                self.home, windows=False, team=True, mode="plan", headless=False,
                                prompt=coworker.planner_task("the move"))
        self.assertIn("--model claude-fable-5-2 --effort high ", found["lines"][-1])
        found = coworker.worker("tw-plan-0007", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                self.home, windows=False, headless=True, level={"effort": "medium"},
                                prompt=coworker.planner_task("the move", "/p/plan.md"), plan_file="/p/plan.md")
        self.assertIn("--model claude-fable-5-2 --effort medium ", found["lines"][-1])

    def test_a_terminal_start_takes_its_roles_effort_above_its_starters_since_its_own_flag_sets_it(self):
        self.addCleanup(setattr, coworker.plans, "PARENT_EFFORT", "")
        coworker.plans.PARENT_EFFORT = "low"
        self.assertEqual(coworker.planner_level()["effort"], "high")
        self.assertEqual(coworker.level()["effort"], "high")
        planner = coworker.worker("tw-plan-0008", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                  self.home, windows=False, team=True, mode="plan", headless=False,
                                  prompt=coworker.planner_task("the move"))
        self.assertIn("--model claude-fable-5-2 --effort high ", planner["lines"][-1])
        lander = coworker.worker("tw-land-0009", "Do it.", "It is done", "/repo", self.home, PLANNER, self.home,
                                 windows=False)
        self.assertIn("--model claude-sonnet-5-5 --effort high ", lander["lines"][-1])
        self.assertEqual(coworker.plans.child_level("Write the docs page")["effort"], "low",
                         "a desktop start by start_session is still held to its starter's")

    def test_an_interactive_planner_is_a_worker_in_plan_mode_with_the_team_variable_a_prompt_and_p4_temportal_on(self):
        found = coworker.worker("tw-plan-0001", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                self.home, windows=False, team=True, mode="plan", headless=False,
                                prompt=coworker.planner_task("the move"))
        self.assertEqual(found["file"], "start-tw-plan-0001.sh")
        self.assertIn("ANTHROPIC_CONFIG_DIR", found["lines"][1], "profile off: an empty ant config folder")
        self.assertEqual(found["lines"][2:4], ["export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1", "cd '/repo'"])
        run = found["lines"][4]
        self.assertIn("--permission-mode plan ", run)
        self.assertNotIn("/goal", run, "a planner's turn ends on ExitPlanMode, not on a goal")
        self.assertNotIn(" -p ", run)
        self.assertNotIn("stream-json", run)
        self.assertNotIn("tee", run)
        self.assertIn(f"--session-id {found['session']}", run)
        self.assertIn("Write the plan for the move in plan mode", run)
        self.assertIn(found["brief_file"], run, "its prompt names its brief")
        self.assertEqual(found["typed"], f"sh '{self.node('tw-plan-0001')}/start-tw-plan-0001.sh'")
        self.assertTrue(found["planner"])
        coworker.write([found], "/repo")
        with open(os.path.join(found["folder"], "coworker-settings.json"), encoding="utf-8") as f:
            on = json.load(f)["enabledPlugins"]
        self.assertEqual(on, {"p4-phi@p4-marketplace": False, "p4-temportal@p4-marketplace": True,
                                "p4-skillex@p4-marketplace": True})
        plain = coworker.worker("tw-plain-0002", "Do it.", "It is done", "/repo", self.home, PLANNER, self.home,
                                windows=False)
        self.assertFalse(plain["planner"])
        self.assertNotIn(coworker.TEAMS, "\n".join(plain["lines"]))
        self.assertIn("--permission-mode bypassPermissions ", plain["lines"][-1])

    def test_a_planners_settings_name_the_plan_folder_of_the_store_as_plansDirectory_and_a_landers_name_none(self):
        planner = coworker.worker("tw-plan-0003", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                  self.home, windows=False, team=True, mode="plan", headless=False,
                                  prompt=coworker.planner_task("the move"))
        lander = coworker.worker("tw-land-0004", "Do it.", "It is done", "/repo", self.home, PLANNER, self.home,
                                 windows=False)
        coworker.write([planner, lander], "/repo", self.home)
        got = []
        for one in (planner, lander):
            with open(os.path.join(one["folder"], coworker.SETTINGS_FILE), encoding="utf-8") as f:
                got.append(json.load(f))
        want = os.path.join(self.home, "temportal", "plan-planner").replace("\\", "/")
        self.assertEqual(got[0]["plansDirectory"], want)
        self.assertNotIn("plansDirectory", got[1])
        self.assertNotIn("plansDirectory", json.loads(coworker.settings("/repo", True)), "no store, no folder")

    def test_an_interactive_planners_prompt_writes_its_report_before_it_calls_ExitPlanMode(self):
        said = coworker.planner_task("the move")
        self.assertLess(said.index("report"), said.index("ExitPlanMode"))
        self.assertRegex(said, r"report with the path of the plan and its rounds before you call ExitPlanMode")
        found = coworker.worker("tw-plan-0005", "Plan the move.", "The plan is put", "/repo", self.home, PLANNER,
                                self.home, windows=False, team=True, mode="plan", headless=False, prompt=said)
        self.assertIn(f"the report {found['report']} is written before the plan is put", found["goal"])

    def test_a_headless_planner_runs_in_bypass_permissions_with_a_goal_that_names_its_plan_file_and_no_team_variable(self):
        plan_file = f"{self.home}/temportal/plan-planner/tw-plan-0001.md".replace("\\", "/")
        found = coworker.worker("tw-plan-0001", "Plan the move.", "The plan is written", "/repo", self.home, PLANNER,
                                self.home, windows=False, team=True, mode="plan", plan_file=plan_file,
                                prompt=coworker.planner_task("the move", plan_file))
        run = found["lines"][-1]
        self.assertNotIn(coworker.TEAMS, "\n".join(found["lines"]))
        self.assertIn("--permission-mode bypassPermissions ", run)
        self.assertNotIn("--permission-mode plan", run)
        self.assertTrue(found["goal"].startswith("/goal "))
        self.assertIn("into the file " + coworker.plain(plan_file), found["goal"])
        self.assertIn("ExitPlanMode", found["goal"], "the prompt forbids it")
        self.assertEqual(found["plan"], plan_file)
        self.assertTrue(found["planner"])

    def test_the_start_line_of_each_mode(self):
        sid = "11111111-2222-4333-8444-555555555555"
        for windows in (True, False):
            kw = dict(windows=windows, session=sid)
            on = coworker.script("tw-a", "/repo", "bypassPermissions", "go", "/n/phi", **kw)
            off = coworker.script("tw-a", "/repo", "plan", "go", "/n/phi", headless=False, **kw)
            run_on, run_off = on[1][-1], off[1][-1]
            self.assertTrue(run_on.startswith("claude -p --name tw-a --session-id 1111"), run_on)
            self.assertIn("--output-format stream-json --verbose 'go'", run_on)
            self.assertIn("Tee-Object -FilePath" if windows else "| tee -a", run_on)
            self.assertIn("log-tw-a.jsonl", run_on)
            self.assertTrue(run_off.startswith("claude --name tw-a --session-id 1111"), run_off)
            for word in (" -p ", "stream-json", "tee", "Tee-Object", "log-"):
                self.assertNotIn(word, run_off, word)
            self.assertNotIn(coworker.TEAMS, "\n".join(on[1]), "no teammate spawns under -p")
            team = coworker.script("tw-a", "/repo", "plan", "go", "/n/phi", team=True, headless=False, **kw)
            self.assertIn(coworker.TEAMS, "\n".join(team[1]))
            both = coworker.script("tw-a", "/repo", "", "go", "/n/phi", team=True, **kw)
            self.assertNotIn(coworker.TEAMS, "\n".join(both[1]))

    def test_a_resume_file_continues_the_session_and_needs_one(self):
        sid = "11111111-2222-4333-8444-555555555555"
        for windows, ext in ((True, "ps1"), (False, "sh")):
            file, lines, typed = coworker.script("tw-a", "/repo", "", "go", "/n/phi", windows=windows, session=sid,
                                                 resume=True)
            self.assertEqual(file, f"resume-tw-a.{ext}")
            self.assertIn(f"--resume {sid}", lines[-1])
            self.assertNotIn("--session-id", lines[-1])
            self.assertIn(f"resume-tw-a.{ext}", typed)
            with self.assertRaises(ValueError):
                coworker.script("tw-a", "/repo", "", "go", "/n/phi", windows=windows, resume=True)
        one = coworker.worker("tw-r-0001", "Do it.", "It is done", "/repo", self.home, PLANNER, self.home,
                              windows=False)
        self.assertRegex(one["session"], r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
        self.assertEqual(relay.node_record(self.home, "tw-r-0001")["session"], one["session"])
        self.assertEqual(one["resume_file"], "resume-tw-r-0001.sh")
        self.assertIn(f"--resume {one['session']}", one["resume_lines"][-1])
        self.assertTrue(one["log"].endswith("/log-tw-r-0001.jsonl"))
        coworker.write([one], "/repo")
        with open(os.path.join(one["folder"], one["resume_file"]), encoding="utf-8") as f:
            self.assertEqual(f.read().rstrip("\n").split("\n"), one["resume_lines"])

    def test_last_result_skips_lines_that_are_no_json_and_rows_before_the_offset(self):
        log = os.path.join(self.base, "log.jsonl")
        old = json.dumps({"type": "result", "subtype": "success", "result": "old"}) + "\n"
        with open(log, "wb") as f:
            f.write(b"\xef\xbb\xbf" + old.encode() + b"stderr: warning\n")
        self.assertEqual(coworker.last_result(log)["result"], "old")
        offset = os.path.getsize(log)
        self.assertEqual(coworker.last_result(log, offset), {}, "a row before the offset is not read")
        with open(log, "ab") as f:
            f.write(b"\xef\xbb\xbf" + json.dumps({"type": "assistant"}).encode() + b"\nnot json {\n")
            f.write(json.dumps({"type": "result", "is_error": True, "result": "Credit balance"}).encode() + b"\n")
            f.write(b"trailing stderr line\n")
        got = coworker.last_result(log, offset)
        self.assertEqual((got["is_error"], got["result"]), (True, "Credit balance"))
        self.assertEqual(coworker.last_result(os.path.join(self.base, "none.jsonl")), {})

    def test_wait_report_ends_on_a_new_result_row_with_no_report_and_is_done_where_the_report_is_there(self):
        report = os.path.join(self.base, "report-x.md")
        log = os.path.join(self.base, "log-x.jsonl")
        row = json.dumps({"type": "result", "subtype": "success", "is_error": False}) + "\n"
        with open(log, "w", encoding="utf-8") as f:
            f.write(row)                          # the old run's row

        def sleeper(clock):
            def sleep(_):
                clock[0] += 10
                if clock[0] == 20:                # the resumed run ends
                    with open(log, "a", encoding="utf-8") as f:
                        f.write(row)
            return sleep
        clock = [0.0]
        how, _ = coworker.wait_report(report, log=log, clock=lambda: clock[0], sleep=sleeper(clock), longest=100,
                                      quiet=0)
        self.assertEqual(how, "ended")
        self.assertGreaterEqual(clock[0], 20, "the old row did not end the wait")
        clock = [0.0]
        how, _ = coworker.wait_report(report, clock=lambda: clock[0], longest=30, log=os.path.join(self.base, "n.jsonl"),
                                      sleep=lambda _: clock.__setitem__(0, clock[0] + 10))
        self.assertEqual(how, "long")
        with open(report, "w", encoding="utf-8") as f:
            f.write("done")
        clock = [0.0]
        how, _ = coworker.wait_report(report, log=log, clock=lambda: clock[0], sleep=sleeper(clock), longest=100)
        self.assertEqual(how, "done", "a report ends the wait whatever the log holds")

    def test_a_result_row_that_more_rows_follow_or_a_log_still_written_ends_no_wait(self):
        report = os.path.join(self.base, "report-g.md")
        log = os.path.join(self.base, "log-g.jsonl")
        turn = json.dumps({"type": "result", "subtype": "success", "is_error": False})
        with open(log, "w", encoding="utf-8") as f:
            f.write("{}" + chr(10))

        def sleep(_):
            clock[0] += 10
            if clock[0] == 10:                    # a goal turn ends and the next one begins
                with open(log, "a", encoding="utf-8") as f:
                    f.write(turn + chr(10) + json.dumps({"type": "assistant"}) + chr(10))
        clock = [0.0]
        how, _ = coworker.wait_report(report, log=log, clock=lambda: clock[0], sleep=sleep, longest=40, quiet=0)
        self.assertEqual(how, "long", "a result row with rows after it is a goal turn, not the run's end")
        with open(log, "a", encoding="utf-8") as f:
            f.write(turn + chr(10))
        tick = lambda _: clock.__setitem__(0, clock[0] + 10)  # noqa: E731
        clock = [0.0]
        how, _ = coworker.wait_report(report, log=log, clock=lambda: clock[0], sleep=tick, longest=30, quiet=3600)
        self.assertEqual(how, "long", "a log written within the quiet window is still a run")
        clock = [0.0]
        offset_log = os.path.join(self.base, "log-h.jsonl")
        with open(offset_log, "w", encoding="utf-8") as f:
            f.write("{}" + chr(10))

        def ends(_):
            clock[0] += 10
            if clock[0] == 10:                    # the run's last row, then nothing
                with open(offset_log, "a", encoding="utf-8") as f:
                    f.write(turn + chr(10))
                old = time.time() - 3600
                os.utime(offset_log, (old, old))
        how, _ = coworker.wait_report(report + ".x", log=offset_log, clock=lambda: clock[0], sleep=ends, longest=60,
                                      quiet=90)
        self.assertEqual(how, "ended", "a last result row in a log quiet past the window is the run's end")

    def test_the_files_are_written_into_the_node_with_p4s_two_plugins_off_and_no_other_setting(self):
        found = self.land()
        wrote = coworker.write(found, self.base)
        self.assertEqual(sorted(os.listdir(found[0]["folder"])),
                         sorted(["coworker-settings.json", found[0]["file"], found[0]["resume_file"],
                                 os.path.basename(found[0]["brief_file"]), relay.NODE]))
        self.assertEqual(len(wrote), 8)
        with open(os.path.join(found[0]["folder"], "coworker-settings.json"), encoding="utf-8") as f:
            settings = json.load(f)
        self.assertLessEqual(set(settings), {"enabledPlugins", "claudeMdExcludes"})
        self.assertIn("enabledPlugins", settings)
        self.assertEqual([x for x in settings.get("claudeMdExcludes", []) if x.startswith(self.base.replace("\\", "/"))],
                         [], "no exclude is of this test's own making; one above the temp folder is the machine's")
        self.assertEqual(sorted(settings["enabledPlugins"]),
                         ["p4-phi@p4-marketplace", "p4-skillex@p4-marketplace", "p4-temportal@p4-marketplace"])
        self.assertEqual(set(settings["enabledPlugins"].values()), {False})
        with open(os.path.join(found[0]["folder"], found[0]["file"]), encoding="utf-8") as f:
            self.assertEqual(f.read().rstrip("\n").split("\n"), found[0]["lines"])

    def test_settings_exclude_each_claude_local_md_above_the_checkout_that_imports_the_store(self):
        checkout = os.path.join(self.base, "a", "b", "repo")
        os.makedirs(checkout)
        above = [os.path.join(self.base, "CLAUDE.local.md"), os.path.join(self.base, "a", "b", "CLAUDE.local.md")]
        for path, text in ((above[0], f"# notes\n\n{p4conf.LINE}\n"), (above[1], f"  {p4conf.LINE}  \n"),
                           (os.path.join(self.base, "a", "CLAUDE.local.md"), "# no import here\n"),
                           (os.path.join(checkout, "CLAUDE.local.md"), p4conf.LINE + "\n")):
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
        got = json.loads(coworker.settings(checkout))
        mine = [x for x in got["claudeMdExcludes"] if x.startswith(self.base.replace("\\", "/"))]
        self.assertEqual(mine, [above[1].replace("\\", "/"), above[0].replace("\\", "/")],
                         "the nearest first; one without the line and the checkout's own are not listed")
        self.assertTrue(all("\\" not in x for x in got["claudeMdExcludes"]))
        self.assertEqual(sorted(got), ["claudeMdExcludes", "enabledPlugins"])

    def test_settings_are_todays_where_no_folder_above_holds_the_line(self):
        checkout = os.path.join(self.base, "repo")
        os.makedirs(checkout)
        with open(os.path.join(self.base, "CLAUDE.local.md"), "w", encoding="utf-8") as f:
            f.write("# notes, with no import\n")
        got = coworker.settings(checkout)
        if "claudeMdExcludes" in json.loads(got):         # a file above the temp folder of this machine
            self.skipTest("a CLAUDE.local.md above this machine's temp folder holds the line")
        self.assertEqual(got, TODAY)

    def test_a_terminal_worker_starts_in_its_node_with_no_worktree_and_no_add_dir_and_a_goal_as_its_prompt(self):
        one, second = self.land()
        name = one["name"]
        self.assertRegex(name, r"^tw-the-exporter-s-m-1-[0-9a-f]{4}$")
        self.assertEqual(name, coworker.worker_name(self.path, ["1"]))
        self.assertEqual(second["name"], name.replace("-m-1-", "-m-2-"))
        self.assertEqual(one["file"], f"start-{name}.ps1")
        self.assertEqual(len(one["lines"]), 4, "the clearing line, the empty ant config folder, the folder, the run: no team variable")
        self.assertNotIn(coworker.TEAMS, "\n".join(one["lines"]))
        run = one["lines"][-1]
        for word in ("--worktree", "--add-dir"):
            self.assertNotIn(word, run, word)
        self.assertIn("--permission-mode bypassPermissions ", run, "whatever mode its starter is in")
        self.assertTrue(run.startswith(f"claude -p --name {name} --session-id {one['session']} --model "), run)
        at = one["folder"].replace("/", "\\")
        self.assertIn(f"--settings '{at}\\coworker-settings.json' --output-format stream-json --verbose '/goal ", run)
        self.assertTrue(run.endswith(f" 2>&1 | Tee-Object -FilePath '{at}\\log-{name}.jsonl' -Append"), run)
        prompt = run.split(" --verbose '", 1)[1].split("' 2>&1", 1)[0]
        self.assertTrue(prompt.startswith("/goal "), "the goal is the last argument")
        self.assertEqual(prompt, one["goal"])
        for word in (f"section 1 of the plan {self.path.replace(chr(92), '/')}", f"the brief {one['brief_file']} says",
                     f"the report {one['report']} is written", "Stop after 60 turns"):
            self.assertIn(word, one["goal"], word)
        self.assertEqual(one["brief_file"], f"{self.node()}/brief-{name}.md")
        self.assertEqual(one["report"], f"{self.node()}/report-{name}.md")
        self.assertEqual(one["typed"], f"& '{at}\\start-{name}.ps1'")
        self.assertEqual(relay.node_record(self.home, name)["kind"], "worker")

    def test_a_worker_for_any_brief_is_a_node_with_its_brief_report_and_a_goal_that_waits_on_its_done(self):
        found = coworker.worker("tw-a-check-0001", "Check the flush.\nFiles: none", "The check is done and passes",
                                "E:/repo", self.home, PLANNER, self.home, windows=True)
        self.assertEqual(found["name"], "tw-a-check-0001")
        self.assertEqual(relay.node_record(self.home, "tw-a-check-0001")["kind"], "worker")
        self.assertEqual(found["report"], f"{found['folder']}/report-tw-a-check-0001.md")
        self.assertTrue(found["brief"].endswith("Check the flush.\nFiles: none"))
        self.assertIn("Publish no issue", found["brief"])
        self.assertTrue(found["goal"].startswith("/goal The check is done and passes, as the brief "))
        self.assertIn(found["goal"], found["lines"][-1], "its goal is its prompt")
        self.assertNotIn(coworker.TEAMS, "\n".join(found["lines"]))
        for word in ("--worktree", "--add-dir"):
            self.assertNotIn(word, found["lines"][-1])
        again = coworker.worker("tw-a-check-0001", "x", "y", "E:/repo", self.home, PLANNER, self.home, windows=True)
        self.assertEqual(list(again), ["name", "started"], "a name that has a node is not started twice")
        with self.assertRaises(ValueError):
            coworker.worker("tw-b-0002", "x", "y", "E:/re'po", self.home, PLANNER, self.home)
        self.assertIsNone(relay.nodes(self.home).get("tw-b-0002"))

    def test_a_drafted_workers_name_is_tw_the_slug_of_its_title_and_the_last_four_of_its_draft_id(self):
        self.assertEqual(coworker.draft_name("Fix the Flush: rows & more!", "drf-0123456789"), "tw-fix-the-flush-rows-more-6789")
        self.assertEqual(coworker.draft_name("", "drf-ab12cd34ef"), "tw-work-34ef")
        self.assertLessEqual(len(coworker.draft_name("x" * 80, "drf-0000000000")), len("tw-") + 24 + 5)

    def test_the_start_file_names_the_profile_where_its_credentials_are_and_no_key_anywhere(self):
        win = coworker.script("tw-a", "E:/repo", "", "the prompt", "E:/n/phi", windows=True, team=False,
                              profile="p4-workers")[1]
        self.assertEqual(len(win), 4, "the clearing line, the profile line, the folder, the run")
        self.assertIn("'CLAUDE_CODE_HOST_SESSION_ID'", win[0])
        self.assertIn("Test-Path (Join-Path $d 'credentials\\p4-workers.json')", win[1])
        self.assertIn("$env:ANTHROPIC_PROFILE = 'p4-workers'", win[1])
        self.assertIn("$env:ANTHROPIC_CONFIG_DIR", win[1])
        sh = coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=False, team=True,
                             profile="p4-workers", headless=False)[1]
        self.assertEqual(sh[1], 'd="${ANTHROPIC_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/anthropic}"; '
                                '[ -f "$d/credentials/p4-workers.json" ] && export ANTHROPIC_PROFILE=p4-workers')
        self.assertEqual(sh[2], "export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1", "ahead of the team variable")
        for lines in (win, sh):
            self.assertFalse([x for x in lines if "API_KEY" in x], "no key is named")
        for windows in (True, False):
            plain = coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=windows, team=False,
                                    profile="")[1]
            self.assertFalse([x for x in plain if "ANTHROPIC_PROFILE" in x], "an empty profile is off")
            for bad in ("p4 workers", "p4;workers", "p4/workers", "a'b"):
                with self.assertRaises(ValueError):
                    coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=windows, profile=bad)

    def test_a_worker_with_profile_off_gets_an_empty_ant_config_folder(self):
        win = coworker.script("tw-a", "E:/repo", "", "the prompt", "E:/n/phi", windows=True, team=False, profile="")[1]
        line = [x for x in win if "ANTHROPIC_CONFIG_DIR" in x]
        self.assertEqual(len(line), 1)
        self.assertIn("'E:\\n\\phi\\ant-none'", line[0])
        self.assertIn("$env:ANTHROPIC_CONFIG_DIR = 'E:\\n\\phi\\ant-none'", line[0])
        sh = coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=False, team=False, profile="")[1]
        self.assertIn("mkdir -p '/n/phi/ant-none' && export ANTHROPIC_CONFIG_DIR='/n/phi/ant-none'", sh)
        for lines in (win, sh):
            self.assertFalse([x for x in lines if "ANTHROPIC_PROFILE" in x])
        on = coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=False, team=False,
                             profile="p4-workers")[1]
        self.assertFalse([x for x in on if "ant-none" in x], "a profile that is set does not get the empty folder")
        self.assertIn("ANTHROPIC_PROFILE=p4-workers", on[1])
        for windows in (True, False):
            self.assertEqual(coworker.profile_lines("", windows), [])
        for resume in (False, True):
            f = coworker.script("tw-a", "/repo", "", "the prompt", "/n/phi", windows=False, headless=False,
                                session="s-1", resume=resume, profile="")
            self.assertTrue(any("ant-none" in x for x in f[1]), "start and resume files both hold the line")

    def test_a_worker_and_a_landing_pass_the_profile_to_their_start_file(self):
        one = coworker.worker("tw-p-0001", "Do it.", "It is done", "E:/repo", self.home, PLANNER, self.home,
                              windows=True, profile="p4-workers")
        self.assertTrue(any("ANTHROPIC_PROFILE" in x for x in one["lines"]))
        found = coworker.land(self.path, "E:/repo", WHO, "auto", self.home, PLANNER, claim=True,
                              windows=True, profile="p4-workers")
        self.assertTrue(all(any("ANTHROPIC_PROFILE" in x for x in f["lines"]) for f in found))

    def test_the_brief_names_the_checkout_the_whole_commit_command_and_the_report_file(self):
        one = self.land()[0]
        brief = one["brief"]
        phi = os.path.join(SRC, "phi.py").replace("\\", "/")
        for word in ("Work in E:/repo, on the branch that is checked out, and make no worktree and no branch.",
                     f'python -I -X utf8 {phi} commit --checkout E:/repo -m "<message>" -- <path> ...',
                     "Never `git add -A`, `git commit -a` or a plain `git commit`. Push nothing and merge nothing.",
                     "Run no `git stash`, `git reset`, `git switch` or `git checkout <branch>`",
                     f"write your report to {one['report']} and end.", f"land section 1 of the plan `"):
            self.assertIn(word, brief, word)
        self.assertNotIn("worktree of its own", brief)

    def test_a_landed_section_is_in_no_brief_and_a_landed_plan_has_no_worker(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(PLAN.replace("## 1. The writer\n", "## 1. The writer\n\n**Evidence:** landed as abc1234\n"))
        (one,) = self.land()
        self.assertEqual(one["sections"], ["2"])
        self.assertNotIn("writer.py", one["brief"])
        self.assertIn("export.md", one["brief"])
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(PLAN.replace("## 1. The writer\n", "## 1. The writer\n\n**Evidence:** x\n")
                    .replace("## 2. The page\n", "## 2. The page\n\n**Evidence:** y\n"))
        self.assertEqual(self.land(), [])

    def test_land_refuses_a_quote_in_the_plans_path_and_write_adds_a_brief_for_each(self):
        quoted = os.path.join(self.base, "it's")
        os.makedirs(quoted)
        other = os.path.join(quoted, "plan.md")
        with open(other, "w", encoding="utf-8") as f:
            f.write(PLAN)
        with self.assertRaises(ValueError):
            self.land(other)
        self.assertFalse(os.path.exists(os.path.join(self.home, ".claude")), "nothing claimed for a refused plan")
        found = self.land()
        wrote = coworker.write(found, self.base)
        for one in found:
            self.assertEqual(sorted(os.listdir(one["folder"])),
                             sorted(["coworker-settings.json", one["file"], one["resume_file"],
                                     os.path.basename(one["brief_file"]), relay.NODE]))
        self.assertEqual(len(wrote), 8)
        with open(found[0]["brief_file"], encoding="utf-8") as f:
            self.assertEqual(f.read().rstrip("\n"), found[0]["brief"])

    def test_a_second_start_of_one_name_writes_nothing_and_names_the_node(self):
        first = self.land()
        coworker.write(first, self.base)
        again = self.land()
        self.assertEqual([one["started"] for one in again], [one["folder"] for one in first])
        self.assertFalse([one for one in again if one.get("file")])
        self.assertEqual(coworker.write(again, self.base), [])
        self.assertEqual(len(relay.nodes(self.home)), 2, "no further node")

    def send(self, to, message, at="2026-11-23T10:00:00Z", name="SendMessage"):
        return {"type": "assistant", "timestamp": at,
                "message": {"content": [{"type": "text", "text": "ok"},
                                        {"type": "tool_use", "name": name, "input": {"to": to, "message": message}}]}}

    def team(self, name="cw-a", session="0c0ffee0-0000-4000-8000-000000000001"):
        """A reading team's node with its session id, and the path Claude Code keeps its lead's transcript at in
        the folder of `projects` it names after the checkout E:/repo."""
        relay.claim(self.home, name, "reader", PLANNER, ["1"], session=session)
        config = os.path.join(self.base, "config")
        return config, os.path.join(config, "projects", "E--repo", session + ".jsonl")

    def lead(self, *rows):
        from unittest import mock
        config, lead = self.team()
        os.makedirs(os.path.dirname(lead), exist_ok=True)
        with open(lead, "w", encoding="utf-8") as f:
            f.write("".join(json.dumps(r) + "\n" for r in rows))
        return mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": config})

    def test_kept_finds_the_sessions_transcript_in_the_checkouts_folder_of_projects(self):
        from unittest import mock
        config, lead = self.team()
        session = os.path.splitext(os.path.basename(lead))[0]
        mate = os.path.join(os.path.dirname(lead), session, "subagents", "agent-afences-1.jsonl")
        elsewhere = os.path.join(config, "projects", "E--other", session + ".jsonl")
        for path in (lead, mate, elsewhere, os.path.join(os.path.dirname(lead), "another.jsonl")):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            open(path, "w").close()
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": config}):
            self.assertEqual(coworker.kept("cw-a", self.home, "E:/repo"), [lead])
            self.assertEqual(coworker.kept("cw-a", self.home, "E:/repo", deep=True), sorted([lead, mate]))
            self.assertEqual(coworker.kept("cw-a", self.home, ""), sorted([lead, elsewhere]), "any folder")
            self.assertEqual(coworker.kept("cw-none", self.home, "E:/repo"), [], "a name with no node")

    def test_last_list_gives_the_last_message_to_the_holders_title(self):
        title = "Plan: the move"
        with self.lead(self.send(title, "round 1", "2026-11-23T10:00:00Z"),
                       self.send(title, "round 2\nline two", "2026-11-23T11:00:00Z"),
                       self.send("fences", "to a teammate", "2026-11-23T12:00:00Z"),
                       self.send("main", "after", "2026-11-23T13:00:00Z")):
            self.assertEqual(coworker.last_list("cw-a", title, self.home, "E:/repo"),
                             "2026-11-23T11:00:00Z to Plan: the move\nround 2\nline two")

    def test_where_none_names_the_holder_the_last_one_sent_outside_the_team_is_given(self):
        with self.lead(self.send("main", "the list", "2026-11-23T10:00:00Z"),
                       self.send("sources", "to a teammate", "2026-11-23T11:00:00Z"),
                       self.send("checks", "again", "2026-11-23T11:30:00Z"),
                       self.send("a1b2c3d4e5f6a7b8-0001", "to an agent's id", "2026-11-23T12:00:00Z"),
                       self.send("main", "not a send", "2026-11-23T13:00:00Z", name="Read")):
            self.assertEqual(coworker.last_list("cw-a", "Plan: the move", self.home, "E:/repo"),
                             "2026-11-23T10:00:00Z to main\nthe list")

    def test_last_list_is_empty_where_there_is_none(self):
        with self.lead(self.send("fences", "x"), self.send("a1b2c3d4e5f6a7b8-0001", "y"), {"type": "user"}):
            self.assertEqual(coworker.last_list("cw-a", "Plan: the move", self.home, "E:/repo"), "")
            self.assertEqual(coworker.last_list("cw-none", "Plan: the move", self.home, "E:/repo"), "")

    def test_the_watch_ends_once_no_coworker_wrote_a_line_and_an_api_error_is_a_stop(self):
        from unittest import mock
        config, lead = self.team()
        mate = os.path.join(os.path.splitext(lead)[0], "subagents", "agent-afences-1.jsonl")
        os.makedirs(os.path.dirname(mate))
        with open(lead, "w", encoding="utf-8") as f:
            f.write(json.dumps({"type": "assistant", "message": {"content": "the round's list"}}) + "\n")
        open(mate, "w").close()
        began = 1_000_000.0
        now = [began]

        def sleep(seconds):
            now[0] += seconds

        def clock():
            return now[0]

        def wrote(path, at):
            os.utime(path, (at, at))
        home, here = self.home, "E:/repo"
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": config}):
            wrote(lead, began - 500)
            wrote(mate, began + 5)                 # a teammate's line, after the watch began
            self.assertEqual(coworker.watch(["cw-a"], home, here, quiet=60, clock=clock, sleep=sleep), ("quiet", 70))
            now[0] = began
            wrote(mate, began - 400)               # idle since before the round: no line of this round yet
            self.assertEqual(coworker.watch(["cw-a"], home, here, quiet=60, first=30, clock=clock, sleep=sleep),
                             ("silent", 30))
            now[0] = began
            self.assertEqual(coworker.watch(["cw-none"], home, here, first=20, clock=clock, sleep=sleep),
                             ("silent", 20))
            now[0] = began
            wrote(mate, began + 5)
            self.assertEqual(coworker.watch(["cw-a"], home, here, quiet=10 ** 9, longest=30, clock=clock,
                                            sleep=sleep), ("long", 30))
            self.assertFalse(coworker.stopped("cw-a", home, here))
            with open(lead, "a", encoding="utf-8") as f:
                f.write(json.dumps({"type": "assistant", "isApiErrorMessage": True,
                                    "message": {"content": "API Error: 529 Overloaded"}}) + "\n")
                f.write(json.dumps({"type": "system"}) + "\n")
            self.assertTrue(coworker.stopped("cw-a", home, here), "the last assistant row is the error")
            self.assertFalse(coworker.stopped("cw-none", home, here))

    def test_a_path_that_holds_a_quote_is_refused_before_any_claim_and_a_read_only_draft_raises_nothing(self):
        self.assertEqual(len(coworker.drafts(self.path, "E:/it's/repo")), 2, "nothing is made, nothing checked")
        with self.assertRaises(ValueError):
            coworker.land(self.path, "E:/it's/repo", WHO, "auto", self.home, PLANNER, claim=True)
        self.assertFalse(os.path.exists(os.path.join(self.home, ".claude")), "nothing claimed")

    def test_a_failure_after_the_claim_removes_the_nodes_of_that_call(self):
        from unittest import mock
        with mock.patch.object(coworker, "script", side_effect=ValueError("late")):
            with self.assertRaises(ValueError):
                self.land()
        relay.forget(self.home)
        self.assertEqual(relay.nodes(self.home), {}, "no name is stranded")
        found = self.land()
        found[1]["lines"] = [None]                 # the second entry's start file cannot be made
        with self.assertRaises(TypeError):
            coworker.write(found, self.base, self.home)
        self.assertFalse(os.path.exists(found[0]["folder"]), "what the write made is taken out, and its node")
        self.assertEqual(relay.nodes(self.home), {}, "and the nodes of that call with it")
        self.assertEqual([one["folder"] for one in self.land()], [self.node(1), self.node(2)], "free again")

    def test_wait_report_counts_only_a_report_written_after_the_wait_began_whatever_the_claim_time(self):
        """A worker that went on working after its first report writes another: the wait for it is not done at once
        for the first, written after the node's claim and before the wait began."""
        one = self.land()[0]
        store = relay.nodes(self.home)[one["name"]]
        claimed = time.time() - 900
        os.utime(os.path.join(store, relay.NODE), (claimed, claimed))
        with open(one["report"], "w", encoding="utf-8") as f:
            f.write("the first report\n")
        first = time.time() - 300
        os.utime(one["report"], (first, first))
        now = [0.0]

        def tick(s):
            now[0] += s

        def rewrite(s):
            tick(s)
            if now[0] >= 20:
                with open(one["report"], "w", encoding="utf-8") as f:
                    f.write("the second report\n")
        self.assertEqual(coworker.wait_report(one["report"], self.home, one["name"], longest=30,
                                              clock=lambda: now[0], sleep=tick), ("long", 30))
        now[0] = 0.0
        self.assertEqual(coworker.wait_report(one["report"], self.home, one["name"], longest=60,
                                              clock=lambda: now[0], sleep=rewrite), ("done", 20))

    def test_kept_takes_the_checkout_from_the_node_so_a_wait_works_from_any_folder(self):
        from unittest import mock
        config = os.path.join(self.base, "config")
        session = "0c0ffee0-0000-4000-8000-000000000002"
        relay.claim(self.home, "cw-b", "reader", PLANNER, ["1"], session=session, checkout="E:/repo")
        lead = os.path.join(config, "projects", "E--repo", session + ".jsonl")
        os.makedirs(os.path.dirname(lead))
        open(lead, "w").close()
        began = 1_000_000.0
        os.utime(lead, (began - 500, began - 500))
        self.assertEqual(relay.node_record(self.home, "cw-b")["checkout"], "E:/repo")
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": config}):
            self.assertEqual(coworker.kept("cw-b", self.home, "E:/elsewhere"), [lead])
            now = [began]
            self.assertEqual(coworker.watch(["cw-b"], self.home, "E:/elsewhere", first=20,
                                            clock=lambda: now[0], sleep=lambda s: now.__setitem__(0, now[0] + s)),
                             ("silent", 20), "a line from before the watch")

    def test_the_command_prints_the_groups_and_with_land_writes_each_node_and_the_call_that_starts_it(self):
        with open(self.path, encoding="utf-8") as f:
            text = f.read()
        with open(self.path, "w", encoding="utf-8") as f:     # each section names its vehicle, as a land needs
            f.write(re.sub(r"(?m)^(- \*\*Files:\*\*.*)$", r"\1\n- **Runner:** print api", text))
        command = [sys.executable, "-I", "-X", "utf8", os.path.join(SRC, "phi.py"), "coworkers", self.path,
                   "--p4", self.home, "--session", "cli-0001", "--checkout", self.base]
        ran = subprocess.run(command, capture_output=True, text=True, timeout=60)
        self.assertEqual(ran.returncode, 0, ran.stderr)
        self.assertEqual(len(ran.stdout.strip().split("\n")), 2, "one line a group")
        self.assertFalse(os.path.isdir(os.path.join(self.home, "phi", relay.TREE)), "with no --land it only prints")
        land = subprocess.run(command + ["--land"], capture_output=True, text=True, timeout=60)
        self.assertEqual(land.returncode, 0, land.stderr)
        self.assertEqual(land.stdout.count("`mcp__terminal__run_in_terminal` with "), 2)
        self.assertNotIn('"cwd"', land.stdout, "a tab passes no cwd: its start file sets the location")
        relay.forget(self.home)
        self.assertEqual(len(relay.nodes(self.home)), 2)
        again = subprocess.run(command + ["--land"], capture_output=True, text=True, timeout=60)
        self.assertEqual(again.returncode, 2, "a plan's workers are started once")
        none = subprocess.run(command[:6] + [self.path + ".gone"] + command[7:], capture_output=True, text=True,
                              timeout=60)
        self.assertEqual(none.returncode, 2)
        for gone in ("--start", "--for"):
            old = subprocess.run(command + [gone] + (["cli-0002"] if gone == "--for" else []), capture_output=True,
                                 text=True, timeout=60)
            self.assertEqual(old.returncode, 2, f"{gone} is gone")

    def test_the_command_starts_the_planners_of_a_top_plan_and_collects_them(self):
        top = os.path.join(self.base, "top.md")
        with open(top, "w", encoding="utf-8") as f:
            f.write(TOP3)
        command = [sys.executable, "-I", "-X", "utf8", os.path.join(SRC, "phi.py"), "coworkers", top,
                   "--p4", self.home, "--session", "cli-0001", "--checkout", self.base]
        ran = subprocess.run(command + ["--plan-sections"], capture_output=True, text=True, timeout=60)
        self.assertEqual(ran.returncode, 0, ran.stderr)
        self.assertEqual(ran.stdout.count("`mcp__terminal__run_in_terminal` with "), 2)
        self.assertEqual(ran.stdout.count("waits for a slot"), 1)
        self.assertIn("coworkers --wait --report", ran.stdout)
        import re
        phi_py = [sys.executable, "-I", "-X", "utf8", os.path.join(SRC, "phi.py"), "coworkers"]

        def reports_of(out):
            return re.findall(r"(?m)^planner .*its report (\S+)$", out)

        def wait(*reports):                             # a report is there: the wait returns at once
            return subprocess.run(phi_py + ["--p4", self.home, "--session", "cli-0001", "--wait", "--report",
                                            *reports], capture_output=True, text=True, timeout=60)
        first = reports_of(ran.stdout)
        self.assertEqual(len(first), 2)
        for report in first:
            with open(report, "w", encoding="utf-8") as f:
                f.write("done")
        waits = wait(*first)
        self.assertEqual(waits.returncode, 0, waits.stderr)
        self.assertIn("--plan-sections", waits.stdout)
        self.assertNotIn("--land", waits.stdout)
        again = subprocess.run(command + ["--plan-sections"], capture_output=True, text=True, timeout=60)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(again.stdout.count("`mcp__terminal__run_in_terminal` with "), 1, "the third, on a freed slot")
        self.assertNotIn("waits for a slot", again.stdout)
        third = reports_of(again.stdout)
        self.assertEqual(len(third), 1)
        lone = subprocess.Popen(phi_py + ["--p4", self.home, "--session", "cli-0001", "--wait", "--report", third[0]],
                                stdout=subprocess.PIPE, text=True)
        try:
            deadline = time.time() + 60
            while lone.poll() is None and time.time() < deadline:   # wait_report counts a report written after the
                with open(third[0], "w", encoding="utf-8") as f:    # wait began, so one write lands after it
                    f.write("done")                                 # whatever the start-up time
                time.sleep(1)
            self.assertIn("--plan-sections", lone.communicate(timeout=10)[0], "one planner's wait says it too")
        finally:
            if lone.poll() is None:
                lone.kill()
        last = subprocess.run(command + ["--plan-sections"], capture_output=True, text=True, timeout=60)
        self.assertEqual(last.returncode, 0, last.stderr)
        self.assertIn("every planner has reported", last.stdout)
        got = subprocess.run(command + ["--collect"], capture_output=True, text=True, timeout=60)
        self.assertEqual(got.returncode, 0, got.stderr)
        self.assertEqual(got.stdout.count("section "), 3)

    def test_a_planners_slot_is_held_to_its_report_not_to_its_transcripts_quiet_or_the_interactive_hour(self):
        row = {"event": "start", "name": "tp-x-1-aaaa", "kind": "plan", "mode": "interactive", "log": "",
               "report": os.path.join(self.base, "report-tp-x-1-aaaa.md"),
               "time": time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(time.time() - 5400))}   # 90 minutes ago
        os.makedirs(os.path.join(self.home, "phi"))
        with open(os.path.join(self.home, "phi", "worker-starts.jsonl"), "w", encoding="utf-8") as f:
            f.write(json.dumps(row) + "\n" + json.dumps({**row, "name": "w-y", "kind": "work"}) + "\n")
        self.assertEqual([r["name"] for r in phi.running_workers(self.home)], ["tp-x-1-aaaa"],
                         "past the interactive hour a worker is freed, a planner is not")
        with open(row["report"], "w", encoding="utf-8") as f:
            f.write("done")
        self.assertEqual(phi.running_workers(self.home), [])


WAVES = ("# Waves\n\n## 1. A\n\n- **Files:** `src/a.py`\n- **Depends on:** none\n- **Checks:** `t a`\n\n"
         "## 2. B\n\n- **Files:** `src/b.py`\n- **Depends on:** none\n- **Checks:** `t b`\n"
         "- **Runner:** team\n- Model: claude-opus-5-5\n- Effort: high\n\n"
         "## 3. C\n\n- **Files:** `src/c.py`\n- **Depends on:** 1\n- **Checks:** `t c`\n")


class Waves(unittest.TestCase):
    """coworker.land starts every run whose needs are met, and the next wave once a run before it reports."""

    def setUp(self):
        base = tempfile.TemporaryDirectory(prefix="p4-phi-waves-")
        self.addCleanup(base.cleanup)
        self.base = os.path.realpath(base.name)
        self.path = os.path.join(self.base, "plan.md")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(WAVES)
        self.home = os.path.join(self.base, "proj", ".claude", "p4")
        os.makedirs(self.home)

    def land(self, settings=None):
        found = coworker.land(self.path, "E:/repo", WHO, "auto", self.home, PLANNER, claim=True, windows=False,
                              settings=settings)
        coworker.write([one for one in found if one.get("folder")], "E:/repo")
        relay.forget(self.home)
        return found

    def states(self):
        return {tuple(r["sections"]): r["state"] for r in coworker.plan_runs(self.path, "E:/repo", self.home)}

    def test_a_plan_with_dotted_section_numbers_and_one_reported_run_lands(self):
        nl = chr(10)
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(nl.join(["# Top plan", "", "## Context", "", "No planner.", ""]) + nl + "".join(
                f"## 3.{k}. Part {k}{nl}{nl}- **Files:** `src/p{k}.py`{nl}- **Depends on:** none{nl}"
                f"- **Done when:** MARK{k}{nl}{nl}" for k in (1, 2)))
        first = [o for o in self.land() if o.get("folder")]
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        self.assertEqual(sorted(sum(self.states(), ())), ["3.1", "3.2"])
        self.assertIn("done", self.states().values())

    def test_the_first_wave_is_every_run_with_no_open_need_and_the_next_starts_when_its_need_reports(self):
        self.assertEqual(self.states(), {("1",): "ready", ("2",): "ready", ("3",): "waiting"})
        first = self.land()
        self.assertEqual([one["sections"] for one in first if one.get("folder")], [["1"], ["2"]])
        self.assertEqual(self.states(), {("1",): "running", ("2",): "running", ("3",): "waiting"})
        again = self.land()
        self.assertEqual([one.get("started") for one in again], [first[0]["folder"], first[1]["folder"]],
                         "nothing new: the running runs are named, and 3 still waits")
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        self.assertEqual(self.states()[("1",)], "done")
        self.assertEqual(self.states()[("3",)], "ready")
        wave2 = [one for one in self.land() if one.get("folder")]
        self.assertEqual([one["sections"] for one in wave2], [["3"]])
        self.assertEqual(coworker.worker_name(self.path, ["3"]), wave2[0]["name"], "a run keeps its name")

    def test_a_section_whose_worker_reported_is_landed_and_a_new_section_on_its_file_runs_alone(self):
        one = ("# Shared\n\n## 1. A\n\n- **Files:** `src/a.py`\n- **Depends on:** none\n- **Checks:** `t a`\n")
        two = one + "\n## 2. B\n\n- **Files:** `src/a.py`\n- **Depends on:** none\n- **Checks:** `t b`\n"
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(one)
        first = [x for x in self.land() if x.get("folder")]
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(two)
        relay.forget(self.home)
        self.assertEqual(self.states(), {("1",): "done", ("2",): "ready"})
        second = [x for x in self.land() if x.get("folder")]
        self.assertEqual([x["sections"] for x in second], [["2"]])
        self.assertEqual(second[0]["name"], coworker.worker_name(self.path, ["2"]))
        self.assertIn("section 2", second[0]["brief"])
        self.assertNotIn("section 1", second[0]["brief"])

    def test_a_plan_whose_every_section_holds_evidence_stays_landed_where_its_workers_reported(self):
        one = ("# Shared\n\n## 1. A\n\n- **Files:** `src/a.py`\n- **Depends on:** none\n- **Checks:** `t a`\n")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(one)
        first = [x for x in self.land() if x.get("folder")]
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(one.replace("## 1. A\n", "## 1. A\n\n**Evidence:** landed as abc1234\n"))
        relay.forget(self.home)
        self.assertEqual(self.states(), {(): "landed"})

    def test_a_section_runner_gives_its_worker_its_team_and_its_own_model_and_effort(self):
        seen = []

        def settings(text, runner):
            seen.append(runner)
            mode = runner.get("mode") or "print"
            return {"mode": mode, "profile": "" if mode == "interactive" else "p4-workers"}
        found = {tuple(one["sections"]): one for one in self.land(settings)}
        b = found[("2",)]
        self.assertIn("--model claude-opus-5-5 --effort high", b["lines"][-1])
        self.assertIn("export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1", b["lines"])
        self.assertNotIn(" -p ", b["lines"][-1])
        self.assertIn("--model claude-sonnet-5-5 --effort high", found[("1",)]["lines"][-1], "no Model line: the integrator's")
        self.assertEqual([r.get("said") for r in seen], [None, "team"])

    def test_a_run_no_pool_has_a_slot_for_waits_and_claims_no_node(self):
        found = self.land(lambda text, runner: None if runner else {"mode": "print", "profile": "p4-workers"})
        waits = [one for one in found if one.get("waits")]
        self.assertEqual([one["sections"] for one in waits], [["2"]])
        self.assertNotIn(waits[0]["name"], relay.nodes(self.home))
        self.assertEqual(self.states()[("2",)], "ready", "it starts at the next land")

    def test_a_waves_wait_returns_at_the_first_report_and_names_it(self):
        reports = []
        for name in ("tw-a", "tw-b"):
            folder = os.path.join(self.base, name)
            os.makedirs(folder)
            reports.append(os.path.join(folder, f"report-{name}.md"))
        now = [0.0]

        def sleep(sec):
            now[0] += sec
            if now[0] >= 30:
                with open(reports[1], "w", encoding="utf-8") as f:
                    f.write("done")
        self.assertEqual(coworker.wait_any(reports, clock=lambda: now[0], sleep=sleep), (reports[1], "done", 30))
        self.assertEqual(coworker.wait_any([reports[0]], longest=20, clock=lambda: now[0],
                                           sleep=lambda s: now.__setitem__(0, now[0] + s))[1:], ("long", 20))

    def test_a_waves_wait_reads_idle_time_from_its_clock_and_ends_on_a_final_result_row(self):
        folder = os.path.join(self.base, "tw-e")
        os.makedirs(folder)
        report = os.path.join(folder, "report-tw-e.md")
        log = os.path.join(folder, coworker.LOG.format("tw-e"))
        with open(log, "w", encoding="utf-8") as f:
            f.write("")
        mtime = os.path.getmtime(log)
        now = [mtime]

        def sleep(sec):
            now[0] += sec
            if sec and now[0] == mtime + 10:         # the run's final row lands in the first round, then it idles
                with open(log, "a", encoding="utf-8") as f:
                    f.write('{"type": "result", "subtype": "success"}\n')
                os.utime(log, (now[0], now[0]))
        got = coworker.wait_any([report], longest=100, quiet=60, clock=lambda: now[0], sleep=sleep)
        self.assertEqual(got[:2], (report, "ended"), "idle counts on the clock given, not the wall clock")
        self.assertGreaterEqual(got[2], 60)
        now[0] = mtime
        self.assertEqual(coworker.wait_any([report], longest=20, quiet=60, clock=lambda: now[0],
                                           sleep=lambda s: now.__setitem__(0, now[0] + s))[1], "long")


class SectionPlanners(unittest.TestCase):
    def setUp(self):
        base = tempfile.TemporaryDirectory(prefix="p4-phi-sections-")
        self.addCleanup(base.cleanup)
        self.base = os.path.realpath(base.name)
        self.path = os.path.join(self.base, "top.md")
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(TOP3)
        self.home = os.path.join(self.base, "proj", ".claude", "p4")
        os.makedirs(self.home)

    def runs(self):
        return {r["n"]: r for r in coworker.section_runs(self.path, "E:/repo", self.home)[1]}

    def start(self, size=2):
        free = [size - sum(r["state"] == "running" for r in self.runs().values())]

        def pick(text, runner):
            self.assertEqual(runner["mode"], "interactive")
            free[0] -= 1
            return {"mode": "interactive", "profile": "", "pool": "max"} if free[0] >= 0 else None
        found = coworker.section_plans(self.path, "E:/repo", self.home, PLANNER, pick, windows=False)
        coworker.write([o for o in found if o.get("folder")], "E:/repo", self.home)
        relay.forget(self.home)
        return found

    def test_each_planner_starts_by_its_briefs_runner_and_a_brief_with_none_is_refused(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(TOP3.replace("Runner:** interactive", "Runner:** print api", 1)
                    .replace("`src/p3.py`\n- **Runner:** interactive", "`src/p3.py`\n- **Runner:** print max"))
        found = coworker.section_plans(self.path, "E:/repo", self.home, PLANNER,
                                       lambda text, runner: phi.worker_settings(self.home, "", runner=runner),
                                       windows=False)
        by = {o["sections"][0]: "\n".join(o["lines"]) for o in found}
        api, tab, mx = by["1"], by["2"], by["3"]
        for headless in (api, mx):
            self.assertIn("claude -p", headless)
            self.assertNotIn(coworker.TEAMS, headless, "no team forms under -p")
            self.assertNotIn("--permission-mode plan", headless)
        self.assertIn("ANTHROPIC_PROFILE", api)
        self.assertNotIn("ANTHROPIC_PROFILE", mx)
        self.assertTrue(next(o for o in found if o["sections"] == ["1"])["plan"].endswith(".md"))
        self.assertIn("--permission-mode plan", tab)
        self.assertIn(coworker.TEAMS, tab)
        self.assertNotIn("claude -p", tab)
        other = os.path.join(self.base, "other.md")
        with open(other, "w", encoding="utf-8") as f:
            f.write(TOP3.replace("`src/p2.py`\n- **Runner:** interactive\n", "`src/p2.py`\n"))
        home = os.path.join(self.base, "proj2", ".claude", "p4")
        os.makedirs(home)
        with self.assertRaises(ValueError) as e:
            coworker.section_plans(other, "E:/repo", home, PLANNER,
                                   lambda text, runner: phi.worker_settings(home, "", runner=runner), windows=False)
        self.assertIn("the brief of section 2 names no vehicle", str(e.exception))
        self.assertEqual(relay.nodes(home), {}, "no planner is started")

    def test_three_briefs_start_two_planners_on_two_slots_and_the_third_when_one_reports(self):
        first = self.start()
        self.assertEqual([o["sections"] for o in first if o.get("folder")], [["1"], ["2"]])
        self.assertEqual([o["sections"] for o in first if o.get("waits")], [["3"]])
        self.assertEqual({k: r["state"] for k, r in self.runs().items()},
                         {"1": "running", "2": "running", "3": "ready"})
        self.assertEqual([o for o in self.start() if o.get("folder")], [], "both slots are taken")
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        third = [o for o in self.start() if o.get("folder")]
        self.assertEqual([o["sections"] for o in third], [["3"]])

    def test_each_planners_brief_and_start_hold_only_its_own_brief_and_route_it_to_plan_mode(self):
        for one in [o for o in self.start(3) if o.get("folder")]:
            n = one["sections"][0]
            with open(one["brief_file"], encoding="utf-8") as f:
                brief = f.read()
            self.assertIn(f"MARK{n}", brief)
            for k in "123".replace(n, ""):
                self.assertNotIn(f"MARK{k}", brief)
                self.assertNotIn(f"Part {k}", one["goal"])
            self.assertIn("--permission-mode plan", one["lines"][-1])
            self.assertIn("export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1", one["lines"])
            self.assertNotIn(" -p ", one["lines"][-1])
            self.assertIn("Plan file:", brief)

    def test_a_brief_waits_while_a_planner_it_depends_on_has_no_report(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(TOP3.replace("`src/p3.py`\n- **Runner:** interactive\n- **Depends on:** none",
                                 "`src/p3.py`\n- **Runner:** interactive\n- **Depends on:** 1"))
        first = self.start(3)
        self.assertEqual([o["sections"] for o in first if o.get("folder")], [["1"], ["2"]])
        self.assertEqual(self.runs()["3"]["state"], "waiting")
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write("done")
        self.assertEqual(self.runs()["3"]["state"], "ready")

    def test_collect_lists_each_sections_plan_file_report_and_read_line(self):
        first = self.start()
        made = os.path.join(coworker.p4conf.sub(self.home, "plans"), "quiet-fox.md").replace("\\", "/")
        os.makedirs(os.path.dirname(made), exist_ok=True)
        with open(made, "w", encoding="utf-8") as f:
            f.write("# T\n\nRead: one group, 2 rounds, clean\n")
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write(f"The rounds are logged.\n- Plan file: `{made}`\n")
        got = {c["n"]: c for c in coworker.collect(self.path, "E:/repo", self.home)}
        self.assertEqual(got["1"]["plan"], made)
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write(f"Plan file saved below.\n**Plan file:** {made}\n")
        self.assertEqual(coworker.collect(self.path, "E:/repo", self.home)[0]["plan"], made, "bold markup too")
        self.assertEqual((got["1"]["state"], got["1"]["read"]), ("done", "Read: one group, 2 rounds, clean"))
        self.assertEqual(got["1"]["report"], first[0]["report"].replace("\\", "/"))
        self.assertEqual((got["2"]["plan"], got["2"]["report"], got["2"]["state"]), ("", "", "running"))
        self.assertEqual(got["3"]["state"], "ready")

    def _report_naming(self, other):
        first = self.start()
        with open(first[0]["report"], "w", encoding="utf-8") as f:
            f.write(f"- Plan file: `{other}`\n")

    def test_collect_copies_a_plan_from_another_folder_into_the_plans_folder(self):
        other = os.path.join(self.base, "elsewhere", "linked-horizon.md").replace("\\", "/")
        os.makedirs(os.path.dirname(other))
        with open(other, "w", encoding="utf-8") as f:
            f.write("# T\n\nRead: from afar\n")
        self._report_naming(other)
        got = coworker.collect(self.path, "E:/repo", self.home)[0]
        copy = os.path.join(coworker.p4conf.sub(self.home, "plans"), "linked-horizon.md").replace("\\", "/")
        self.assertEqual((got["plan"], got["moved_from"], got["read"]), (copy, other, "Read: from afar"))
        self.assertTrue(os.path.isfile(copy))
        again = coworker.collect(self.path, "E:/repo", self.home)[0]       # the same text there is the copy
        self.assertEqual((again["plan"], again["moved_from"]), (copy, other))

    def test_collect_leaves_a_plan_anywhere_under_the_plans_folder_where_it_is(self):
        folder = coworker.p4conf.sub(self.home, "plans")
        report = self.start()[0]["report"]
        for sub in ("todo", "unplanned", "complete"):
            there = os.path.join(folder, sub, f"in-{sub}.md").replace("\\", "/")
            os.makedirs(os.path.dirname(there), exist_ok=True)
            with open(there, "w", encoding="utf-8") as f:
                f.write("# T\n\nRead: here\n")
            with open(report, "w", encoding="utf-8") as f:
                f.write(f"- Plan file: `{there}`\n")
            got = coworker.collect(self.path, "E:/repo", self.home)[0]
            self.assertEqual((got["plan"], got["moved_from"]), (there, ""), sub)
            self.assertFalse(os.path.exists(os.path.join(folder, f"in-{sub}.md")), sub)

    def test_collect_never_overwrites_a_different_file_of_that_name(self):
        other = os.path.join(self.base, "elsewhere", "linked-horizon.md").replace("\\", "/")
        os.makedirs(os.path.dirname(other))
        with open(other, "w", encoding="utf-8") as f:
            f.write("new text\n")
        folder = coworker.p4conf.sub(self.home, "plans")
        os.makedirs(folder, exist_ok=True)
        there = os.path.join(folder, "linked-horizon.md")
        with open(there, "w", encoding="utf-8") as f:
            f.write("old text\n")
        self._report_naming(other)
        got = coworker.collect(self.path, "E:/repo", self.home)[0]
        self.assertEqual((got["plan"], got["moved_from"]), (other, ""))
        with open(there, encoding="utf-8") as f:
            self.assertEqual(f.read(), "old text\n")

    def test_a_sections_own_model_and_effort_set_its_planners_level(self):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(TOP3.replace("MARK2", "MARK2\n- Model: claude-opus-5-5\n- Effort: high"))
        found = {o["sections"][0]: o for o in self.start(3) if o.get("folder")}
        self.assertIn("--model claude-opus-5-5 --effort high", found["2"]["lines"][-1])


class Background(unittest.TestCase):
    def test_an_interactive_worker_is_never_started_in_the_background_and_a_run_with_no_report_is_not_withdrawn(self):
        with tempfile.TemporaryDirectory() as d:
            one = {"folder": d, "file": "start-x.ps1", "log": os.path.join(d, "log-x.jsonl"),
                   "settings": {"mode": "interactive"}}
            self.assertEqual(coworker.start_background(one), "")
            self.assertFalse(os.path.exists(one["log"]), "nothing is made for it")
            self.assertEqual(coworker.start_background({**one, "settings": {"mode": "print"}, "log": ""}), "",
                             "a worker with no log is no -p worker")
            plan, nl = os.path.join(d, "plan.md"), chr(10)
            with open(plan, "w", encoding="utf-8") as f:
                f.write(nl.join(["# P", "", "## 1. A", "", "- **Files:** `a.py`", "- **Checks:** `x`", ""]))
            self.assertEqual(coworker.rerun(plan, d, os.path.join(d, "home"), 1), "")

    def test_a_rerun_leaves_the_old_name_with_an_outcome_row_withdrawn(self):
        with tempfile.TemporaryDirectory() as d:
            plan, home = os.path.join(d, "plan.md"), os.path.join(d, "home")
            os.makedirs(home)
            with open(plan, "w", encoding="utf-8") as f:
                f.write(chr(10).join(["# P", "", "## 1. A", "", "- **Files:** `a.py`", "- **Checks:** `x`", ""]))
            with mock.patch.object(coworker, "plan_runs", return_value=[
                    {"name": "tw-p-1", "sections": ["1"], "state": "done", "folder": os.path.join(d, "node")}]):
                self.assertEqual(coworker.rerun(plan, d, home, 1), "tw-p-1")
            with open(os.path.join(home, "phi", "worker-starts.jsonl"), encoding="utf-8") as f:
                rows = [json.loads(x) for x in f]
            self.assertEqual([(r["event"], r["name"], r["how"]) for r in rows], [("outcome", "tw-p-1", "withdrawn")])

    def test_last_result_reads_a_utf16le_log_with_a_bom(self):
        with tempfile.TemporaryDirectory() as d:
            log = os.path.join(d, "log.jsonl")
            text = "stderr line" + chr(13) + chr(10) + json.dumps({"type": "result", "result": "ok"}) + chr(13) + chr(10)
            with open(log, "wb") as f:
                f.write(bytes([0xFF, 0xFE]) + text.encode("utf-16-le"))
            self.assertEqual(coworker.last_result(log)["result"], "ok")
            self.assertEqual(coworker.last_result(log, final=True)["result"], "ok")

    def test_the_hint_names_the_refused_tab_and_the_flag(self):
        self.assertIn("open_terminal_tab", coworker.BACKGROUND_HINT)
        self.assertIn("--background", coworker.BACKGROUND_HINT)


if __name__ == "__main__":
    unittest.main(verbosity=1)


class PlannerReadersOnSonnet(unittest.TestCase):
    """A planner runs on Fable, the kind `plan`, but its three readers only read: each prompt names Sonnet for them,
    at high for the headless planner's subagents, so no reader inherits the planner's Fable."""

    def test_the_interactive_planner_names_sonnet_for_its_teammates(self):
        self.assertIn("each on Sonnet", coworker.planner_task("the move"))

    def test_the_headless_planner_names_sonnet_at_high_for_its_subagents(self):
        said = coworker.planner_task("the move", "E:/p/plan.md")
        self.assertIn("model sonnet and effort high", said)
