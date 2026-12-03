---
name: rubric
description: >-
  Keeps the project's rubric of the terms of Claude Code's glossary, .claude/temportal/rubric.md, where a term is
  adapted once a session records the files the project keeps of its own for it in the places the term defines,
  used once a session records that the project relies on it with no such file, and unassessed until then, each
  verdict with a brief and the session's key and name; and has those places written and kept current as the work
  goes, as auto memory is. Use it whenever a temportal note at a session's start, at an Agent or Workflow call or at
  a turn's end names the rubric, a term, its places or its best-practices file; before writing into a term's place,
  such as .claude/skills/, .claude/agents/, .claude/rules/, .claude/memory/, .claude/workflows/ or CLAUDE.md; when
  the work makes something reusable that one of those places would hold, such as a role handed to subagents again or
  a workflow run again; when recording a term adapted or used; when pull marks a regression or a deprecation; and
  when asked what temportal does or keeps.
allowed-tools: Bash(sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" *)
---

# The rubric of the glossary's terms

`.claude/temportal/rubric.md` holds every term of Claude Code's glossary, https://code.claude.com/docs/en/glossary,
with one of three verdicts:

- **adapted**: the project keeps files of its own for the term in the term's places, and the entry's **Places**
  list them.
- **used**: the project relies on what the term is, with no file of its own for it.
- **unassessed**: nothing is recorded. Every term starts here.

An adapted or used entry also holds the key and the name of the session that recorded it, the date, **Docs**, the
hash of each page section it was judged against, and the **brief**, one to three sentences for the agent that
records it next. The Places of every other entry are the term's places.

## The places

A term's places are where the project keeps what the term is: the directories and files its glossary entry names,
and those named on the pages it links, such as `.claude/skills/` for Skill, `.claude/agents/` and
`.claude/agent-memory/` for Subagent, `.claude/rules/` for Rules, `.claude/memory/` for Auto memory, and
`.claude/workflows/` for Verification loop. A place written `file#key` is that key of the settings file or of the
`.local.json` beside it. Of the places, temportal writes only the `plansDirectory` and `autoMemoryDirectory` keys of
the settings files, which a settings file does not count as holding, and the copy of the project's earlier auto
memory into `.claude/memory/`; whoever first writes into any other place makes it.

Write files of the project's own into them as you work, without being asked, as you write auto memory, and keep them
current: update what the work changed and take out what has gone stale. What goes where:

- A procedure worked out step by step that will be needed again: a skill, `.claude/skills/<name>/SKILL.md`.
- A role handed to a subagent more than once: `.claude/agents/<name>.md`.
- An instruction the user had to state or correct: a rule in `.claude/rules/`, with `paths:` when it holds for some
  files only, or a line of `CLAUDE.md` when it is a command, a convention or a gotcha.
- A fact about the user or the project that has no better place: auto memory.
- An orchestration script worth running again: `.claude/workflows/<name>.js`.

Before writing into a place, read the term's best-practices file, `.claude/temportal/best-practices/<slug>.md`. It
holds the glossary's entry, the sections of the pages the glossary links for the term, the sections of the
best-practices page that name its places, and the example files those pages give. The examples are other projects'
files: adapt them to this one, in the form the pages state, and do not copy them.

## Recording a verdict

Record a term **adapted** once its places hold a file of the project's own, one the work wrote or finds there, and
list on its header line every such file: a path from the project's root to a file or a directory inside one of the
term's places, such as `.claude/skills/release/` or `.claude/rules/git.md`, or a place of the term itself when all
it holds is the project's own, such as `.claude/rules/` or `.claude/settings.json#hooks`. A file the project did not
make for itself, such as a clone of another project's skill, is not its own.

Record a term **used** when the work relies on what it is and the project keeps no file of its own for it: a term
with no place, such as Agentic loop or Context window, or one whose places hold only what others made. When the work
could keep a file of its own for it, write that file and record the term adapted instead.

The brief names what was seen, by path, and what would make the record stale, in a few sentences: `assess` refuses
one over 4,000 characters. A term the work has no use for stays unassessed: nothing is recorded against it.

`assess` reads entries on stdin and writes them, each with the session's key from `CLAUDE_CODE_SESSION_ID`, the
session's name as temportal's hooks recorded it, the date, and the Docs of the term as pulled:

```sh
sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh" assess <<'EOF'
## Skill: adapted .claude/skills/release/ .claude/skills/review/
The release and review procedures of this project, one skill each. They go stale when the steps they name change.

## Subagent: adapted + .claude/agents/reviewer.md
The review role, which sessions hand to a subagent. It goes stale when the review's checks change.

## Context window: used
Long tasks go to subagents, to keep the session's context small.
EOF
```

A term is named as the glossary writes it, or by its slug. An `adapted` line replaces the entry, so it lists every
file the entry keeps. An `adapted +` line adds its files to those an adapted entry lists, dropping any the project no
longer holds, and adds its brief to the entry's; for any other entry it is an `adapted` line. When the two briefs
together would pass 4,000 characters, record the term with an `adapted` line and one brief that sums them up. `assess` refuses a path
outside the term's places, one the project does not hold, and a settings file that holds only temportal's keys.
`## <term>: drop` takes an adapted or used entry out, so the term is unassessed again. No line of a brief begins with
`#`. When a term recorded used has places that hold what it is, `assess` names them: if any of it is the project's
own, record the term adapted.

## What the hooks ask

- At a turn's end, when the turn wrote files into a term's places that its entry does not list, record the term
  adapted with the `adapted +` line the note gives, leaving out what is not the project's own. When the entry lists
  no file yet, add to the line the other files of the project's own that the term's places hold.
- At each Agent call that runs a built-in agent that does work (`general-purpose`, `claude`, a fork), and each
  Workflow call whose script is not a file of the project's own `.claude/workflows/`, the hook states the facts at
  the call: what `.claude/agents/` defines, the fields https://code.claude.com/docs/en/sub-agents.md gives a
  subagent, how many of the `agent()` calls of a script the call gave inline name an `agentType` or set an effort,
  and whether the same phases ran earlier in the session under another name. Act on them in the turn: define a role you hand out more than once in
  `.claude/agents/<name>.md` and call it by that name, and save a workflow you run again in
  `.claude/workflows/<name>.js`, as https://code.claude.com/docs/en/workflows.md#save-the-workflow-for-reuse says.
- At a turn's end, once a session, for each workflow the turn ran from a script `.claude/workflows/` does not hold,
  and for built-in agents and workflow agents with no `agentType`: save the workflow, define the role, and record
  Verification loop and Subagent adapted with those files, or used with why the work needs none.
- Once a session: settle each unassessed term whose places hold what it is, adapted with the files that are the
  project's own or used when none is, and look again at each term that regressed.

## Regression and deprecation

`pull` is the best-practices updater. A session's start runs it in the background and fetches the pages when its
copy is a day old; run it by hand to fetch them at once. It sets every entry against the pages and marks:

- **Regression**: the pages an adapted or used term's Docs list changed since it was recorded, or the places of an
  adapted term no longer hold a file its Places list. Read the term's best-practices file and the diff of
  `.claude/temportal/docs/` and `.claude/temportal/best-practices/` since the entry's date, bring the files in line
  with what changed, and record the term again with the files it keeps now.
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
- `state/`, what temportal keeps of each session: its name and transcript, when its turn began, the Agent and
  Workflow calls of its turn and the phases of its workflows, what the hooks already asked about, the locks, a run's
  own directory while it pulls or assesses, and when pull last fetched.

## Commands

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/temportal.sh"` with one of:

- `status`: every term, its verdict, its places with what the project holds at each, the files an adapted term
  lists, and whether its places hold what it is while it is unassessed, it regressed, or it was deprecated.
- `show <term>`: one term, with its best-practices file and its entry.
- `assess`: the verdicts on stdin.
- `pull`: fetch the pages, build the best-practices files, and mark the entries.
