---
name: rubric
description: >-
  Keeps the project's rubric of the terms of Claude Code's glossary, .claude/temportal/rubric.md, where a term is
  used once a session that uses it records so, with a brief and the session's key and name, and unassessed until
  then, and has the places those terms define written and kept current as the work goes, as auto memory is. Use it
  whenever a temportal note at a session's start or a turn's end names the rubric, a term, its places or its
  best-practices file; before writing into a term's place, such as .claude/skills/, .claude/agents/,
  .claude/rules/, .claude/memory/, .claude/workflows/ or CLAUDE.md; when the work makes something reusable that one
  of those places would hold; when recording a term used; when pull marks a regression or a deprecation; and when
  asked what temportal does or keeps.
allowed-tools: Bash(sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" *)
---

# The rubric of the glossary's terms

`.claude/temportal/rubric.md` holds every term of Claude Code's glossary, https://code.claude.com/docs/en/glossary.
A term is **used** once a session that uses it records so, and **unassessed** until then: the rubric records what
the project has taken up, and leaves the rest open for the work to take up when it needs it. A used entry holds the
term's **places**, the key and the name of the session that recorded it, the date, **Docs**, the hash of each page
section it was judged against, and the **brief**, one to three sentences for the agent that records it next.

## The places

A term's places are where the project keeps what the term is: the directories and files its glossary entry names,
and those named on the pages it links, such as `.claude/skills/` for Skill, `.claude/agents/` and
`.claude/agent-memory/` for Subagent, `.claude/rules/` for Rules, `.claude/memory/` for Auto memory, and
`.claude/workflows/` for Verification loop. A place written `file#key` is that key of the settings file or of the
`.local.json` beside it. Of the places, temportal writes only the `plansDirectory` and `autoMemoryDirectory` keys of
the settings files, which a settings file does not count as holding, and the copy of the project's earlier auto
memory into `.claude/memory/`; whoever first writes into any other place makes it.

Write into them as you work, without being asked, as you write auto memory, and keep them current: update what the
work changed and take out what has gone stale. What goes where:

- A procedure worked out step by step that will be needed again: a skill, `.claude/skills/<name>/SKILL.md`.
- A role handed to a subagent more than once: `.claude/agents/<name>.md`.
- An instruction the user had to state or correct: a rule in `.claude/rules/`, with `paths:` when it holds for some
  files only, or a line of `CLAUDE.md` when it is a command, a convention or a gotcha.
- A fact about the user or the project that has no better place: auto memory.
- An orchestration script worth running again: `.claude/workflows/<name>.js`.

Before writing into a place, read the term's best-practices file, `.claude/temportal/best-practices/<slug>.md`. It
holds the glossary's entry, the sections of the pages the glossary links for the term, the sections of the
best-practices page that name its places, and the example files those pages give. The examples are other projects'
files: write what fits this one, in the form the pages state.

## Recording a term used

Record a term used when the work writes into its places, or relies on what it is. A term with no place, such as
Agentic loop or Context window, is used when the work depends on it. The brief names what was seen, by path, and what
would make the record stale. A term the work has no use for stays unassessed: nothing is recorded against it.

`assess` reads entries on stdin and writes them, each with the session's key from `CLAUDE_CODE_SESSION_ID`, the
session's name as temportal's hooks recorded it, the date, and the Docs of the term as pulled:

```sh
sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" assess <<'EOF'
## Skill: used
The release procedure lives in .claude/skills/release-plugin/.
EOF
```

A term is named as the glossary writes it, or by its slug. `## <term>: drop` takes a used entry out, so the term is
unassessed again. No line of a brief begins with `#`.

## What the hooks ask

- At a turn's end, when the turn wrote into the places of a term the rubric does not mark used, record it used.
- Once a session: record used each unassessed term whose places hold what it is, and look again at each used term
  that regressed.

## Regression and deprecation

`pull` is the best-practices updater. A session's start runs it in the background and fetches the pages when its
copy is a day old; run it by hand to fetch them at once. It sets every entry against the pages and marks:

- **Regression**: the pages a used term's Docs list changed since it was recorded. Read the term's best-practices
  file and the diff of `.claude/temportal/docs/` and `.claude/temportal/best-practices/` since the entry's date,
  bring the places in line with what changed, and record the term used again.
- **Deprecation**: the glossary deprecates, renames or retires the term, or no longer has it, or the pages no longer
  name one of its places. The mark stays for as long as the docs carry it, whatever is recorded. Act on it when the
  term's places hold what it names: move that to what replaces it, such as `.claude/commands/` files into skills.
  `drop` an entry the glossary no longer has.

## What is kept where

All of `.claude/temportal/` is versioned with the rest of `.claude/` but `state/`, which the `.gitignore` beside the
rubric keeps out of every repository:

- `rubric.md`, the record.
- `docs/`, the pages pull fetched, with `terms.tsv`, which lists each term's places, Docs and deprecations. Their
  diff is the record of what changed behind a regression.
- `best-practices/`, one file per term, built from `docs/` at each pull.
- `state/`, what temportal keeps of each session: its name and transcript, when its turn began, what the stop hook
  already asked, the locks, and when pull last fetched.

## Commands

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh"` with one of:

- `status`: every term, its verdict, its places with what the project holds at each, and whether its places hold
  what it is while it is unassessed, it regressed, or it was deprecated.
- `show <term>`: one term, with its best-practices file and its entry.
- `assess`: the verdicts on stdin.
- `pull`: fetch the pages, build the best-practices files, and mark the entries.
