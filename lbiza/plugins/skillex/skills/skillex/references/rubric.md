# The rubric

A row answers one question: would this skill be used in the active repo, which is the git repo being worked in?
Each row is a score, a verdict and a reason.

## The score: fit, from 0 to 10

Score how much of the skill's purpose meets work the active repo does, on evidence from the repo itself: the
files it tracks, its dependencies, its documentation, its CI, and what its `CLAUDE.md` and rules say people do in
it.

| Score | The evidence |
|---|---|
| 9-10 | The skill's subject is central to the repo: its main file types, its framework, or a task its documentation names as routine. |
| 6-8 | The repo does this work regularly, though it is not its centre: it tracks a number of such files, or a workflow in it produces them. |
| 3-5 | The work comes up now and then, or the fit is by analogy and not by evidence. |
| 0-2 | Nothing in the repo touches the skill's subject. |

A description that sounds useful in general is not evidence. A skill for spreadsheets scores low in a repo that
holds none, however capable the skill is.

Size plays no part, and neither does a license file. A skill that would be used is worth cloning whatever it
holds, and one that would not be used is not.

## The verdict: clone or skip

`clone` needs a score of 6 or more and both checks below to pass. Anything else is `skip`.

1. **The active repo's `.claude/` does not have it already.** What the repo has is what its `.claude/` holds:
   the skills in `.claude/skills/`, which `signals` lists, and the plugins that `.claude/settings.json` enables.
   When one of those covers the same purpose, a clone adds nothing: skip, and name what covers it. A skill that
   this session happens to list from somewhere else, such as the user's own account or machine, is not something
   the repo has, and does not count.
2. **Its name is free in `.claude/skills/`.** When a folder of that name is there and is not a clone skillex
   made, skip and say so.

One thing to say in the reason and not to skip for: a skill in `.claude/skills/` takes the place of a skill of
the same name that Claude Code brings itself, so a clone of upstream's `claude-api`, for one, is used in place of
the built-in one in this repo.

## The reason

One line that names the evidence, so that a reader can check it: "tracks 40 .pdf fixtures and src/extract/
parses them", not "useful for documents". For a skip caused by a check, name the check: "covered by the
document-skills plugin that .claude/settings.json enables". The reason holds no `|`, which the table uses.

## When to score again

- A skill whose folder changed upstream is marked `stale` by the catalog, and `unscored` in the rubric until it
  is scored. Read what changed in its description before carrying the old verdict over.
- A skill that is new upstream is `new`.
- When the active repo changes what it does, say a first spreadsheet pipeline lands, score the affected skills
  again by giving `score` a line for each. Nothing detects this: it is noticed in the work.
