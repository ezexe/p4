---
name: skillex
description: >-
  Keeps a project's rubric of the skills in the anthropics/skills repository, scored against the project at the
  newest commit of its main branch, and copies the skills the rubric says to adopt into the project's
  .claude/skills/. Use this skill whenever a session-start note says anthropics/skills moved past the project's
  rubric or that the project has no rubric yet; whenever the user asks which of Anthropic's skills would help
  this project, asks to adopt, vendor, clone, pin or update one of them, or asks what changed upstream; and
  whenever .claude/skillex/rubric.md or .claude/skillex/lock is about to be read or changed, even if the user
  does not name this skill.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" *)
---

# A project's rubric of upstream skills

The repository at https://github.com/anthropics/skills holds skills, one folder each under `skills/`. This skill
keeps a **rubric** for the project being worked in: one row for each of those skills, with a score for how useful
it is to this project, written at the commit the upstream `main` branch pointed to. When that commit moves, the
skills that changed are scored again. A skill the rubric says to adopt is copied, whole and unchanged, into the
project's `.claude/skills/<name>/`, where Claude Code loads it as a project skill.

The script supplies the facts and does the copying. You do the judging.

| File | What it holds | Who writes it |
|---|---|---|
| `.claude/skillex/rubric.md` | The rows, and the upstream commit they were written at | The script's `score` |
| `.claude/skillex/lock` | Each adopted skill, with the commit and tree it was copied at | The script's `apply` |
| `.claude/skills/<name>/` | An adopted skill, as upstream has it | The script's `apply` |

Change none of the three by hand.

## Find out where the project stands

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" status
```

It changes nothing and prints `key=value` lines. `rubric` decides what comes next:

| `rubric` | It means | What to do |
|---|---|---|
| `none` | The project has no rubric | Score every skill: the steps below. |
| `behind` | Upstream moved since the rubric was written | Score what the catalog marks `stale` or `new`. Most commits change one or two skills. |
| `current` | The rubric is at upstream's commit | Run `plan` when `unscored` or `adopted` is not empty, or when the user asks. |
| `unknown` | Upstream could not be reached | Say so. The rubric and the adopted skills stay as they are. |

`edited` names adopted skills whose files differ from the copy that was made, and `removed` names ones whose
folder is gone. When `state` is not `project`, the directory is not inside a git repository, and there is no
rubric to keep: say so and stop.

## Score

1. **Read both sides.** `catalog` lists every upstream skill at the newest commit: its description, how many
   files it holds and how many of them are code, and what the rubric says of it (`new`, `stale`, `unscored`, or
   `current` with its verdict). `signals` lists what the project's repository tracks: file extensions by count,
   dependency manifests, and the skills already in `.claude/skills/`. Look further into the project wherever the
   signals leave a question open.

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" catalog
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" signals
   ```

2. **Judge each skill that is `new`, `stale` or `unscored`** by [references/rubric.md](references/rubric.md):
   a score from 0 to 10 for how well the skill fits what this project does, a verdict of `adopt` or `skip`, and
   one line of reason that names the evidence. Rows marked `current` carry over untouched, so leave them out
   unless the project itself has changed.

3. **Write the rows**, one line each of `name score verdict reason`, with the commit the catalog printed:

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" score --commit <commit> <<'EOF'
   pdf 8 adopt The repository tracks 40 .pdf fixtures and src/extract/ parses them
   xlsx 1 skip No spreadsheet is read or written anywhere in the repository
   EOF
   ```

   It refuses when upstream is no longer at that commit: read the catalog again. A skill given no line keeps its
   row when it did not change upstream, and is marked `unscored` when it did. The file is committed in
   `.claude`'s repository when `.claude` is one.

## Adopt and update

1. **Plan.** `sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" plan` changes nothing. It lists what `apply` would do:
   `adopt:<name>` copies a skill whose verdict is `adopt`, `update:<name>` replaces an adopted skill that changed
   upstream, `forget:<name>` drops a skill whose folder is gone from the lock, and `commit` commits the result
   in `.claude`'s repository. Then it lists what is left to judgment, and its last line gives the plan's id.
2. **Show the user the plan and apply on their word**, unless they already asked for this adoption or update. A
   skill is instructions and often code that later sessions will follow and run, so the user decides what comes
   in. Quote the plan's lines instead of rewording them.
3. **Apply.** `sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" apply --plan <id>` makes those changes and no others.
   It refuses when `<id>` is no longer the plan's id, which means something changed since the plan was read: plan
   again.
4. **Report** what was copied and at which commit. A copied skill is live in the running session; if it is not
   listed, `/reload-skills` finds it.
5. **Go through what was left to judgment**, with the user:
   - *A folder of that name exists and skillex did not put it there.* It stays. Upstream's skill can be adopted
     only once the folder is renamed or removed, which is the user's to decide.
   - *An adopted skill was edited here.* It stays as it is and no update replaces it. When upstream changed too,
     the user merges the two, or removes the folder so that the skill can be adopted anew.
   - *The rubric says skip for an adopted skill, or the skill is gone upstream.* The copy stays. Removing it is
     the user's to decide; after the folder is removed, the next plan drops it from the lock.

## What this cannot do

- The script reads upstream over the network with `git`. Each `catalog`, `score`, `plan` and `apply` fetches the
  newest commit, which takes a few seconds. Setting `SKILLEX_CACHE` to a directory keeps the copy between runs.
- The session-start note is one `git ls-remote`. It says nothing when the rubric is current, when upstream
  cannot be reached, or outside a project, so no note does not mean upstream was checked.
- A worktree and a cloud session do not carry `.claude/`, so an adopted skill is absent there unless the
  project's own repository tracks `.claude/`.
- The script commits only in a `.claude` that is a git repository of its own. In any other project it leaves the
  rubric, the lock and the copies uncommitted for a reader to commit.
- A project skill takes the place of a skill of the same name that Claude Code brings itself. That is why the
  rubric skips a skill whose name is taken: see the reference.
- The script needs `sh`, `git` and `tar`. On Windows it runs under Git Bash, which Git for Windows brings.
