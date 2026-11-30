#!/usr/bin/env python3
"""test_skillex.py: p4-skillex, the plugin that holds the skills no plugin's directive owns.

It holds lib-first, sub-agentic, plan-planner and native. Each is there with its name, none is left at an old path,
and no file of the repository names one of them by the plugin that held it before. The text of each skill is held
to the plugin files it names: the table of sub-agentic to the agents and the start levels of p4-phi, and the places
of plan-planner to the shelves of p4-temportal's lifetimes.

    python -m pytest tests/p4-skillex/test_skillex.py
"""

import json
import pathlib
import re
import subprocess
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
PLUGINS = ROOT / "lbiza" / "plugins"
SKILLEX = PLUGINS / "p4-skillex"
PHI = PLUGINS / "p4-phi"
TEMPORTAL = PLUGINS / "p4-temportal"
SKILLS = ("lib-first", "sub-agentic", "plan-planner", "native")
OLD = ("lbiza/plugins/p4-phi/skills/lib-first", "lbiza/plugins/p4-phi/skills/sub-agentic",
       "lbiza/plugins/p4-temportal/skills/plan-planner", ".claude/skills/native")
# the old names, written in parts so that this file does not say them
OLD_NAMES = re.compile("|".join((r"p4-phi:(lib-first|sub-agentic)", r"p4-temportal:" + "plan-planner",
                                 r"\.claude/skills/" + "native",
                                 r"p4-(phi|temportal)/skills/(lib-first|sub-agentic|plan-planner)")))
FAMILY = {"opus": "claude-opus-5-5", "sonnet": "claude-sonnet-5-5", "haiku": "claude-haiku-5-5"}
# Each role of the table of sub-agentic, the agent p4-phi ships for it, its model alias and effort, and the kinds of
# step whose start carries that role.
ROLES = {"writer": ("writer", "opus", "medium", ("build", "design")),
         "integrator, fixer": ("integrator", "sonnet", "high", ("static",)),
         "cross-check, judge, grader, truth check": ("check", "sonnet", "high", ("review",)),
         "evidence finder": ("finder", "haiku", "medium", ())}


def text(path):
    return path.read_text(encoding="utf-8")


def head(path):
    found = re.match(r"---\n(.*?)\n---\n", text(path), re.S)
    return found.group(1) if found else ""


def front(path):
    return dict(re.findall(r"^(\w+): (.+)$", head(path), re.M))


def skill(name):
    return SKILLEX / "skills" / name / "SKILL.md"


def tracked():
    out = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z"], capture_output=True, check=True).stdout
    return [p for p in out.decode("utf-8").split("\0") if p and not p.startswith(".claude/p4/")]


def table():
    rows = {}
    for line in text(skill("sub-agentic")).splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if line.lstrip().startswith("|") and len(cells) == 4 and not set(cells[0]) <= set("-"):
            rows[cells[0]] = cells[1:]
    return rows


def run_in(folder, code):
    """The output of `code`, run in a process of its own with `folder` on its path, so that no module of a plugin
    is imported into this one."""
    code = f"import sys; sys.path.insert(0, {str(folder)!r}); " + code
    out = subprocess.run([sys.executable, "-I", "-c", code], cwd=folder, capture_output=True, check=True).stdout
    return json.loads(out)


class Plugin(unittest.TestCase):
    def test_each_skill_is_in_p4_skillex_with_its_name(self):
        for name in SKILLS:
            self.assertTrue(skill(name).is_file(), name)
            self.assertEqual(front(skill(name)).get("name"), name)
            self.assertRegex(head(skill(name)), r"(?m)^description: .+$")

    def test_the_manifest_names_the_plugin_and_the_catalog_lists_it(self):
        manifest = json.loads(text(SKILLEX / ".claude-plugin" / "plugin.json"))
        self.assertEqual(manifest["name"], "p4-skillex")
        for key in ("version", "author", "homepage", "repository", "license"):
            self.assertIn(key, manifest)
        catalog = json.loads(text(ROOT / ".claude-plugin" / "marketplace.json"))
        self.assertEqual([p["name"] for p in catalog["plugins"]].count("p4-skillex"), 1)
        self.assertRegex(catalog["metadata"]["description"].lower(), r"three (claude code )?plugins")

    def test_the_plugin_holds_skills_and_a_readme_and_no_hook_script_or_config(self):
        self.assertTrue((SKILLEX / "README.md").is_file())
        self.assertEqual(sorted(p.name for p in (SKILLEX / "skills").iterdir()), sorted(SKILLS))
        self.assertEqual(sorted(p.name for p in SKILLEX.iterdir() if p.name != "__pycache__"),
                         [".claude-plugin", "README.md", "skills"])

    def test_no_skill_is_left_at_an_old_path(self):
        files = tracked()
        for old in OLD:
            self.assertFalse((ROOT / old).exists(), old)
            self.assertEqual([p for p in files if p == old or p.startswith(old + "/")], [], old)
        self.assertFalse((ROOT / ".claude" / "skills").exists())

    def test_no_file_of_the_repository_names_a_skill_by_the_plugin_that_held_it(self):
        found = []
        me = pathlib.Path(__file__).resolve()
        for path in tracked():
            if (ROOT / path).resolve() == me:  # OLD above lists the old paths this test asserts gone
                continue
            try:
                body = text(ROOT / path)
            except (UnicodeDecodeError, OSError):
                continue
            for hit in OLD_NAMES.finditer(body):
                found.append(f"{path}: {hit.group(0)}")
        self.assertEqual(found, [])

    def test_p4_phi_depends_on_p4_skillex_and_p4_temportal_does_not(self):
        phi = json.loads(text(PHI / ".claude-plugin" / "plugin.json"))
        self.assertIn("p4-skillex", phi["dependencies"])
        temportal = json.loads(text(TEMPORTAL / ".claude-plugin" / "plugin.json"))
        self.assertNotIn("p4-skillex", temportal.get("dependencies", []))


class SubAgentic(unittest.TestCase):
    def test_each_role_is_an_agent_p4_phi_ships_with_its_model_and_effort_in_its_file(self):
        rows = table()
        for role, (name, model, effort, _kinds) in ROLES.items():
            self.assertIn(f"`p4-phi:{name}` / {model} / {effort}", rows[role][0], role)
            f = front(PHI / "agents" / f"{name}.md")
            self.assertEqual((f.get("name"), f.get("model"), f.get("effort")), (name, model, effort), name)

    def test_each_kind_of_step_p4_phi_starts_carries_its_roles_model_id_and_effort(self):
        rows = table()
        levels = run_in(PHI / "scripts", "import json, plans; print(json.dumps(plans.CHILD_LEVELS_DEFAULT))")
        for role, (_name, model, effort, kinds) in ROLES.items():
            for kind in kinds:
                self.assertEqual(levels[kind], {"model": FAMILY[model], "effort": effort}, kind)
                self.assertIn(f"`{FAMILY[model]}` at `{effort}`", rows[role][1], role)

    def test_the_planner_row_names_a_terminal_worker_in_plan_mode(self):
        self.assertIn("terminal worker in plan mode", table()["planner"][1])

    def test_lib_first_is_a_skill_that_each_code_writing_agent_of_p4_phi_preloads(self):
        for name in ("writer", "integrator"):
            self.assertRegex(head(PHI / "agents" / f"{name}.md"), r"(?m)^skills:\n  - p4-skillex:lib-first$", name)


class PlanPlanner(unittest.TestCase):
    def test_the_plan_is_the_one_plan_mode_writes_into_the_store_folder_of_p4_temportal(self):
        body = text(skill("plan-planner"))
        shelves = run_in(TEMPORTAL / "hooks", "import json, lifetime; print(json.dumps(list(lifetime.SHELVES)))")
        self.assertEqual(sorted(shelves), ["complete", "todo", "unplanned"])
        for place in ["`.claude/p4/temportal/plan-planner/<plan>.md`"] + [
                f"`.claude/p4/temportal/plan-planner/{shelf}/<plan>.md`" for shelf in shelves]:
            self.assertIn(place, body, place)


class Prose(unittest.TestCase):
    def test_the_prose_writes_no_parenthetical_and_each_list_item_is_one_line(self):
        for name in ("sub-agentic", "plan-planner"):
            body = text(skill(name))
            # the section rules of a plan hold a parenthesis round the evidence link, so the scan stops before them
            own = body.split("---\n", 2)[2].split("## What every section of a plan holds")[0]
            prose = re.sub(r"```.*?```", "", own, flags=re.S)
            prose = re.sub(r"`[^`]*`", "", prose)
            prose = re.sub(r"https?://\S+", "", prose)
            prose = re.sub(r"\[[^\]]*\]\([^)]*\)", "", prose)
            self.assertNotRegex(prose, r"\([^)]*\)", name)
            lines = body.split("\n")
            for i, line in enumerate(lines[:-1]):
                if re.match(r"\s*(- |\d+\. )", line):
                    self.assertTrue(lines[i + 1] == "" or re.match(r"\s*(- |\d+\. |#|\|)", lines[i + 1]), line)


if __name__ == "__main__":
    unittest.main()
