#!/usr/bin/env python3
"""test_skillex.py: p4-skillex, the plugin that holds the skills no plugin's directive owns.

It holds sub-agentic and native. Each is there with its name, none is left at an old path, and no file of
the repository names one of them by the plugin that held it before, nor plan-planner by p4-skillex, which held it
until p4-temportal took it back.

    python -m pytest tests/p4-skillex/test_skillex.py
"""

import json
import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
PLUGINS = ROOT / "lbiza" / "plugins"
SKILLEX = PLUGINS / "p4-skillex"
SKILLS = ("sub-agentic", "native")
OLD = ("lbiza/plugins/p4-temportal/skills/sub-agentic",
       "lbiza/plugins/p4-skillex/skills/plan-planner", ".claude/skills/native")
# the old names, written in parts so that this file does not say them
OLD_NAMES = re.compile("|".join((r"p4-skillex:" + "plan-planner",
                                 r"\.claude/skills/" + "native",
                                 r"p4-temportal/skills/sub-agentic",
                                 r"p4-skillex/skills/" + "plan-planner",
                                 r"p4-skillex's skill (?:`|<code>)?" + "plan-planner")))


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


if __name__ == "__main__":
    unittest.main()
