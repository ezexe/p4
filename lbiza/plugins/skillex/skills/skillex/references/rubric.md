# The rubric

A row answers one question: would this skill be used in this project? Each row is a score, a verdict and a
reason.

## The score: fit, from 0 to 10

Score how much of the skill's purpose meets work this project does, on evidence from the project itself: the
files it tracks, its dependencies, its documentation, its CI, and what its `CLAUDE.md` and rules say people do in
it.

| Score | The evidence |
|---|---|
| 9-10 | The skill's subject is central to the project: its main file types, its framework, or a task its documentation names as routine. |
| 6-8 | The project does this work regularly, though it is not its centre: it tracks a number of such files, or a workflow in it produces them. |
| 3-5 | The work comes up now and then, or the fit is by analogy and not by evidence. |
| 0-2 | Nothing in the project touches the skill's subject. |

A description that sounds useful in general is not evidence. A skill for spreadsheets scores low in a repository
that holds none, however capable the skill is.

Size plays no part. A skill that would be used is worth its files, and one that would not be used is not worth
copying at any size.

## The verdict: adopt or skip

`adopt` needs a score of 6 or more and both checks below to pass. Anything else is `skip`.

1. **The session does not have it already.** Look at the skills listed in this session. When one of the same
   name and purpose is there, from a plugin or from Claude Code itself, a copy in `.claude/skills/` adds nothing:
   skip, and name the skill that covers it. An exception is a project that wants the skill pinned for people who
   do not have that plugin, which is the user's to say.
2. **Its name is free.** A project skill replaces a skill of the same name that Claude Code brings itself, so
   adopting upstream's `claude-api`, for one, would take the place of the built-in one. A skill a plugin brings
   is namespaced and is not replaced. When the name is taken by a built-in skill, or by a folder already in
   `.claude/skills/` that skillex did not put there, skip and say which.

## The reason

One line that names the evidence, so that a reader can check it: "tracks 40 .pdf fixtures and src/extract/
parses them", not "useful for documents". For a skip caused by a check, name the check: "covered by
anthropic-skills:pdf in this session". The reason holds no `|`, which the table uses.

## When to score again

- A skill whose folder changed upstream is marked `stale` by the catalog, and `unscored` in the rubric until it
  is scored. Read what changed in its description before carrying the old verdict over.
- A skill that is new upstream is `new`.
- When the project changes what it does, say a first spreadsheet pipeline lands, score the affected skills again
  by giving `score` a line for each. Nothing detects this: it is noticed in the work.
