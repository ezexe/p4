#!/usr/bin/env python3
"""A terminal worker's mode: the draft's `Runner:` line, which the session agent writes by the flow of the skill
sub-agentic, decides it, and nothing else does: a draft with no `Runner:` line is refused, whatever any key holds.

    python -m pytest tests/p4-phi/test_worker_choice.py
"""

import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_puppeteer as tp  # noqa: E402  (as a module, so its test classes are not collected twice)
from test_phi import TASK, TOP, write  # noqa: E402

phi, plans, relay, coworker = tp.phi, tp.plans, tp.relay, tp.coworker

LAND = "Fix the ports table writer.\nFiles: src/writer.py"
TEAM = "Review the ports table move with an agent team.\nFiles: none"


class WorkerChoice(tp.Base):
    def settings(self, text):
        return phi.worker_settings(self.t.p4, TOP, text)

    def start(self, brief, task="", title="Fix the ports table", did="drf-0123456789"):
        """Starts a kept draft of TOP with `brief` and the task file `task`; its stdout."""
        t = self.t
        t.say(TOP, TASK)
        os.makedirs(os.path.join(t.dir(TOP), "drafts"), exist_ok=True)
        write(os.path.join(t.dir(TOP), "drafts", did + ".json"), json.dumps({
            "id": did, "title": title, "parent": TOP, "verdict": "start", "context": "fresh", "brief": brief,
            "gate": []}))
        args = ["draft", "--start", did]
        if task:
            path = os.path.join(t.tmp, "task.md")
            write(path, task)
            args += ["--task", path]
        r = t.cli(TOP, *args)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def start_raw(self, brief, task="", did="drf-0123456789"):
        """Starts a kept draft of TOP as start() does, and returns the finished process whatever its exit."""
        t = self.t
        t.say(TOP, TASK)
        os.makedirs(os.path.join(t.dir(TOP), "drafts"), exist_ok=True)
        write(os.path.join(t.dir(TOP), "drafts", did + ".json"), json.dumps({
            "id": did, "title": "Fix the ports table", "parent": TOP, "verdict": "start", "context": "fresh",
            "brief": brief, "gate": []}))
        args = ["draft", "--start", did]
        if task:
            path = os.path.join(t.tmp, "task.md")
            write(path, task)
            args += ["--task", path]
        return t.cli(TOP, *args)

    def test_runner_interactive_starts_an_interactive_worker_with_its_profile_off(self):
        s = self.settings(LAND + "\nRunner: interactive")
        self.assertEqual((s["mode"], s["mode_from"]), ("interactive", "the draft's Runner: interactive"))
        self.assertEqual(s["profile"], "", "an interactive worker pairs with off")

    def test_runner_print_api_starts_a_print_worker_on_the_api_credit_whatever_its_words(self):
        s = self.settings(TEAM + "\n- **Runner:** `print api`")
        self.assertEqual((s["mode"], s["pool"], s["mode_from"]), ("print", "api", "the draft's Runner: print api"))
        self.assertEqual(s["profile"], "p4-workers")

    def test_bare_print_names_no_pool_and_is_refused(self):
        with self.assertRaises(ValueError) as e:
            self.settings(LAND + "\nRunner: print")
        self.assertIn('"The pool"', str(e.exception))
        r = self.start_raw(LAND, task="Fix the writer.\nRunner: print\n")
        self.assertEqual(r.returncode, 2, r.stdout)
        self.assertIn("the draft drf-0123456789 says `Runner: print`, which names no pool", r.stderr)
        self.assertFalse(os.path.isdir(os.path.join(self.t.p4, "phi", "tree")), "no node is claimed")

    def test_runner_team_and_print_max_read_as_sections_reads_them(self):
        s = self.settings(LAND + "\nRunner: team")
        self.assertEqual((s["mode"], s["mode_from"]), ("interactive", "the draft's Runner: team"))
        s = self.settings(TEAM + "\nRunner: print max, sonnet at medium")
        self.assertEqual((s["mode"], s["mode_from"]), ("print", "the draft's Runner: print max"))
        self.assertEqual(s["profile"], "", "print max runs -p on the Max plan, its profile off")

    def test_no_runner_line_is_refused_whatever_worker_mode_and_workermode_hold(self):
        t = self.t
        t.say(TOP, TASK)
        write(os.path.join(t.p4, "phi", "phi.json"), json.dumps({"worker_mode": "print"}))
        rec = os.path.join(t.dir(TOP), "session.json")
        with open(rec, encoding="utf-8") as f:
            d = json.load(f)
        write(rec, json.dumps({**d, "workerMode": "interactive"}))
        for text in (TEAM, LAND, ""):
            with self.assertRaises(ValueError) as e:
                self.settings(text)
            self.assertIn('"The vehicle"', str(e.exception))

    def test_draft_start_with_no_runner_is_refused_and_starts_nothing(self):
        r = self.start_raw(TEAM, task="Review the ports table with an agent team.\n")
        self.assertEqual(r.returncode, 2, r.stdout)
        self.assertIn("the draft drf-0123456789 names no vehicle", r.stderr)
        self.assertEqual(phi.read_rows(os.path.join(self.t.p4, "phi", "worker-starts.jsonl")), [])
        self.assertFalse(os.path.isdir(os.path.join(self.t.p4, "phi", "tree")), "no node is claimed")

    def test_draft_start_names_the_runner_of_its_task_file(self):
        out = self.start(LAND, task="Fix the writer.\nRunner: interactive\n")
        self.assertIn("mode interactive (the draft's Runner: interactive)", out)
        self.assertNotIn("fallback", out)

    def test_draft_start_of_runner_team_on_a_draft_no_planners_sets_the_team_variable(self):
        import glob
        out = self.start(LAND, task="Review the writer from three sides.\nRunner: team\n")
        self.assertIn("mode interactive (the draft's Runner: team)", out)
        (start,) = glob.glob(os.path.join(self.t.p4, "phi", "tree", "**", "start-*"), recursive=True)
        with open(start, encoding="utf-8") as f:
            self.assertIn(coworker.TEAMS, f.read(), "its lead forms the team")
        out = self.start(LAND, task="Fix the writer.\nRunner: interactive\n", did="drf-0123456790")
        (later,) = [p for p in glob.glob(os.path.join(self.t.p4, "phi", "tree", "**", "start-*"), recursive=True)
                    if p != start]
        with open(later, encoding="utf-8") as f:
            self.assertNotIn(coworker.TEAMS, f.read(), "Runner: interactive forms no team")


if __name__ == "__main__":
    unittest.main()
