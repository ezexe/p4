---
name: skillex
description: >-
  Keeps the active repo's rubric of the skills in the anthropics/skills repo, scored against the active repo at
  the newest commit of upstream's main branch, and git-clones the skills the rubric says to clone into the active
  repo's .claude/skills/. The active repo is the git repo being worked in. Use this skill whenever a session-start
  note says anthropics/skills moved past the rubric or that the active repo has no rubric yet; whenever the user
  asks which of Anthropic's skills would help this repo, asks to clone, pull, pin or update one of them, or asks
  what changed upstream; and whenever .claude/skillex/rubric.md or a skill's clone under .claude/skills/ is about
  to be read or changed, even if the user does not name this skill.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" *)
---

# The active repo's rubric of upstream skills

**The active repo** is the git repo being worked in: the one the session's directory is inside, and its main
checkout when that directory is a worktree. Everything below is about that repo.

The repo at https://github.com/anthropics/skills holds skills, one folder each under `skills/`. This skill keeps
a **rubric** for the active repo: one row for each of those skills, with a score for how useful it is here,
written at the commit upstream's `main` branch pointed to. When that commit moves, the skills that changed are
scored again. A skill the rubric says to clone is cloned with `git clone` into the active repo's
`.claude/skills/<name>/`, where Claude Code loads it.

The script supplies the facts and runs git. You do the judging.

| Path | What it is | Who writes it |
|---|---|---|
| `.claude/skillex/rubric.md` | The rows, and the upstream commit they were written at | The script's `score` |
| `.claude/skills/<name>/` | A skill's clone: a git repo of its own, with upstream as its `origin` | The script's `apply`, and anyone who edits the skill |

## What a skill's clone is

- **It is made by `git clone`** of upstream, and it fetches upstream's newest commit alone and no file's content
  but that skill's. It keeps `origin`, so `git fetch` and `git log` work in it as in any clone.
- **Its files are the skill's folder, at its root.** Upstream keeps a skill at `skills/<name>/`, and Claude Code
  reads one from the root of `.claude/skills/<name>/`. So the clone's branch, `skill`, does not check out
  upstream's commit. It checks out a commit made from that commit's tree of the skill's folder, and the ref
  `refs/skillex/upstream` follows those commits, one for each upstream commit that changed the folder. Each
  one's message names the upstream commit it came from.
- **It may be edited.** Changes and commits made in the clone are the active repo's own work on the skill. A
  pull merges upstream's changes with them, by `git merge`. A merge that conflicts is undone and reported, and
  the clone is as it was.
- **The repo around it leaves it alone**, through one line in that repo's `.git/info/exclude`: `.claude`'s own
  repo where `.claude/` is one, and the active repo where it is not. So a clone is on this machine only. The
  rubric is what travels: on another machine, `plan` lists the same clones to make.

## Find out where the active repo stands

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" status
```

It changes nothing and prints `key=value` lines. `rubric` decides what comes next:

| `rubric` | It means | What to do |
|---|---|---|
| `none` | The active repo has no rubric | Score every skill: the steps below. |
| `behind` | Upstream moved since the rubric was written | Score what the catalog marks `stale` or `new`. Most commits change one or two skills. |
| `current` | The rubric is at upstream's commit | Run `plan` when `unscored` or `cloned` is not empty, or when the user asks. |
| `unknown` | Upstream could not be reached | Say so. The rubric and the clones stay as they are. |

`cloned` names the skills cloned here, and `edited` the ones among them that hold work of their own. When `state`
is not `active-repo`, the directory is not inside a git repo, and there is no rubric to keep: say so and stop.

## Score

1. **Read both sides.** `catalog` lists every upstream skill at the newest commit: its description, how many
   files it holds and how many of them are code, and what the rubric says of it (`new`, `stale`, `unscored`, or
   `current` with its verdict). `signals` lists what the active repo tracks: file extensions by count, dependency
   manifests, and the skills already in `.claude/skills/`. Look further into the repo wherever the signals leave
   a question open. What the active repo already has is read from its `.claude/`, not from what this session
   lists.

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" catalog
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" signals
   ```

2. **Judge each skill that is `new`, `stale` or `unscored`** by [references/rubric.md](references/rubric.md):
   a score from 0 to 10 for how well the skill fits what the active repo does, a verdict of `clone` or `skip`,
   and one line of reason that names the evidence. Rows marked `current` carry over untouched, so leave them out
   unless the repo itself has changed.

3. **Write the rows**, one line each of `name score verdict reason`, with the commit the catalog printed:

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" score --commit <commit> <<'EOF'
   pdf 8 clone The repo tracks 40 .pdf fixtures and src/extract/ parses them
   xlsx 1 skip No spreadsheet is read or written anywhere in the repo
   EOF
   ```

   It refuses when upstream is no longer at that commit: read the catalog again. A skill given no line keeps its
   row when it did not change upstream, and is marked `unscored` when it did. The file is committed in
   `.claude`'s repo when `.claude/` is one.

## Clone and pull

1. **Plan.** `sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" plan` changes nothing. It lists what `apply` would do:
   `clone:<name>` is a `git clone` of a skill whose verdict is `clone`, and `pull:<name>` is a `git fetch` and
   merge in a clone that upstream has moved past. Then it lists what is left to judgment, and its last line gives
   the plan's id.
2. **Show the user the plan and apply on their word**, unless they already asked for this clone or pull. A skill
   is instructions and often code that later sessions will follow and run, so the user decides what comes in.
   Quote the plan's lines instead of rewording them.
3. **Apply.** `sh "${CLAUDE_SKILL_DIR}/scripts/skillex.sh" apply --plan <id>` makes those changes and no others.
   It refuses when `<id>` is no longer the plan's id, which means something changed since the plan was read: plan
   again. An action that fails is reported and the ones after it still run.
4. **Report** what was cloned or pulled and at which upstream commit. A cloned skill is live in the running
   session; if it is not listed, `/reload-skills` finds it.
5. **Go through what was left to judgment or failed**, with the user:
   - *A folder of that name exists and is not a clone skillex made.* It stays. Upstream's skill can be cloned
     only once the folder is renamed or removed, which is the user's to decide.
   - *A pull conflicted.* The clone is as it was, and `refs/skillex/upstream` holds upstream's version. The
     message gives the `git merge` command to run in the clone. Resolve it there with the user, as any merge.
   - *The rubric says skip for a cloned skill, or the skill is gone upstream.* The clone stays. Removing its
     folder is the user's to decide.

## Settings, in the active repo's `.claude/`

`SKILLEX_CACHE` names a directory to keep the copy of upstream that `catalog`, `score`, `plan` and `apply` read
from. With it, a run fetches only what is new; without it, each run fetches the newest commit into a temporary
directory and removes it. It is set in the `env` block of `.claude/settings.json`, for everyone who works in the
repo, or of `.claude/settings.local.json`, for one person, and the local file wins:

```json
{
  "env": {
    "SKILLEX_CACHE": ".claude/skillex/upstream.git"
  }
}
```

A path that is not absolute is read from the active repo's root. A copy kept inside a repo is left alone by that
repo, through one line in its `.git/info/exclude`. The script reads the two files itself when the environment
does not hold the variable, so the setting also holds in a worktree, below the root and outside a session. An
empty value keeps no copy. `SKILLEX_SOURCE` and `SKILLEX_BRANCH` name another upstream and are read from the
environment alone, which Claude Code fills from the same `env` block.

## What this cannot do

- The script reads upstream over the network with git. Each `catalog`, `score`, `plan` and `apply` fetches the
  newest commit to read from, which takes a few seconds unless `SKILLEX_CACHE` is set, and each clone and pull
  is a fetch of its own.
- The session-start note is one `git ls-remote`. It says nothing when the rubric is current, when upstream
  cannot be reached, or where no repo is active, so no note does not mean upstream was checked.
- A clone is not committed anywhere but in itself. A worktree, another machine and a cloud session start
  without it, and get it by `plan` and `apply`. Work committed in a clone stays on this machine unless the user
  gives the clone a remote of their own to push to: `origin` is upstream.
- The script commits the rubric only in a `.claude` that is a git repo of its own. Anywhere else it leaves the
  rubric uncommitted for a reader to commit.
- A skill in `.claude/skills/` takes the place of a skill of the same name that Claude Code brings itself, so a
  clone of such a skill is the one this repo uses. The rubric's reason says so: see the reference.
- The script needs `sh` and `git`. On Windows it runs under Git Bash, which Git for Windows brings.
