---
name: rubric
description: >-
  Keeps the project's rubric of the terms of Claude Code's glossary, .claude/temportal/rubric.md, where each term is
  used or not-used in the project with a brief and the key and name of the session that decided, and has the places
  those terms define written and kept current as the work goes, as auto memory is. Use it whenever a temportal note
  at a session's start or a turn's end names the rubric, a term, its places or its best-practices file; before
  writing into a term's place, such as .claude/skills/, .claude/agents/, .claude/rules/, .claude/memory/,
  .claude/workflows/ or CLAUDE.md; when the work makes something reusable that one of those places would hold; when
  assessing a term; when pull marks a regression or a deprecation; and when asked what temportal does or keeps.
allowed-tools: Bash(sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" *)
---

# The rubric of the glossary's terms

`.claude/temportal/rubric.md` holds every term of Claude Code's glossary, https://code.claude.com/docs/en/glossary,
as the project stands with it. An entry's **verdict** is `used`, `not-used`, or `unassessed` until a session
decides. Under it are the term's **places**, the key and the name of the session that decided, the date, and
**Docs**: the hash of each page section the decision was judged against. Then the **brief**, one to three sentences
for the agent that assesses next.

## The places

A term's places are where the project keeps what the term is: the directories and files its glossary entry names,
and those named on the pages it links, such as `.claude/skills/` for Skill, `.claude/agents/` and
`.claude/agent-memory/` for Subagent, `.claude/rules/` for Rules, `.claude/memory/` for Auto memory, and
`.claude/workflows/` for Verification loop. A place written `file#key` is that key of the settings file or of the
`.local.json` beside it. `pull` makes the directories among the places of every term not marked `not-used`.

Write into them as you work, without being asked, as you write auto memory, and keep them current: update what
the work changed and take out what has gone stale. What goes where:

- A procedure worked out step by step that will be needed again: a skill, `.claude/skills/<name>/SKILL.md`.
- A role handed to a subagent more than once: `.claude/agents/<name>.md`.
- An instruction the user had to state or correct: a rule in `.claude/rules/`, with `paths:` when it holds for some
  files only, or a line of `CLAUDE.md` when it is a command, a convention or a gotcha.
- A fact about the user, the project or a decision: auto memory.
- An orchestration script worth running again: `.claude/workflows/<name>.js`.

Before writing into a place, read the term's best-practices file, `.claude/temportal/best-practices/<slug>.md`. It
holds the glossary's entry, the sections of the pages the glossary links for the term, the sections of the
best-practices page that name its places, and the example files those pages give. The examples are other projects'
files: write what fits this one, in the form the pages state.

## Assessing a term

- **used**: the project keeps what the term is in its places, or its work relies on it. A term with no place, such
  as Agentic loop or Context window, is used when the work depends on it.
- **not-used**: the project does without it. Its places hold nothing, and pull marks a regression when they do.
- **The brief** names what was seen, by path, and what would change the verdict.

`assess` reads entries on stdin and writes them, each with the session's key from `CLAUDE_CODE_SESSION_ID`, the
session's name as temportal's hooks recorded it, the date, and the Docs of the term as pulled:

```sh
sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" assess <<'EOF'
## Skill: used
The release procedure lives in .claude/skills/release-plugin/.

## Channel: not-used
No MCP server of this project pushes events into a session.
EOF
```

A term is named as the glossary writes it, or by its slug. `## <term>: drop` takes an entry out. No line of a brief
begins with `#`.

## Regression and deprecation

`pull` is the best-practices updater. A session's start runs it in the background and fetches the pages when its
copy is a day old; run it by hand to fetch them at once. It sets every entry against the pages and marks:

- **Regression**: the pages listed under Docs changed since the decision. Read the term's best-practices file and
  the diff of `.claude/temportal/docs/` and `.claude/temportal/best-practices/` since the entry's date, check that
  the places still follow it, and assess the term again. Or a `not-used` term's places hold files: assess it `used`,
  or take the files out.
- **Deprecation**: the glossary deprecates, renames or retires the term, or no longer has it, or the pages no longer
  name one of its places. Move what the places hold to what replaces it, such as `.claude/commands/` files into
  skills, and assess again, or `drop` an entry the glossary no longer has.

## What is kept where

All of `.claude/temportal/` is versioned with the rest of `.claude/` but `state/`, which the `.gitignore` beside the
rubric keeps out of every repository:

- `rubric.md`, the verdicts.
- `docs/`, the pages pull fetched, with `terms.tsv`, which lists each term's places, Docs and deprecations. Their
  diff is the record of what changed behind a regression.
- `best-practices/`, one file per term, built from `docs/` at each pull.
- `state/`, what temportal keeps of each session: its name and transcript, when its turn began, what the stop hook
  already asked, the locks, and when pull last fetched.

## Commands

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh"` with one of:

- `status`: every term, its verdict, its places with what the project holds at each, and what regressed or was
  deprecated.
- `show <term>`: one term, with its best-practices file and its entry.
- `assess`: the verdicts on stdin.
- `pull`: fetch the pages, build the best-practices files and the places, and mark the entries.
