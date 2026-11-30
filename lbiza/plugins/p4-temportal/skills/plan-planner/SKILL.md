---
name: plan-planner
description: Where a plan sits in the store's .claude/p4/temportal/plan-planner, how a plan is closed and named, what a section and the plan's head and Loop log hold, how a plan is read in rounds by the lenses fences, sources and checks, and a prep. Invoke BEFORE writing, reading in rounds, closing or finding a plan. Never the repo root, the scratchpad or an ad-hoc directory.
---

# plan-planner

One job: a plan is written, read in rounds and closed in p4-temportal's folder `.claude/p4/temportal/plan-planner/`, the folder p4-temportal's settings keeper names in `plansDirectory`.

```
what are you about to do with a plan?
├─ write one              → "Writing a plan", then "Reading in rounds"
├─ read one in rounds     → "Reading in rounds"
├─ close one              → "The close"
└─ find one               → "The places"
```

## The places

| Place | What sits there |
|---|---|
| `.claude/p4/temportal/plan-planner/<plan>.md` | a plan being worked |
| `.claude/p4/temportal/plan-planner/complete/<plan>.md` | a plan closed |
| `.claude/p4/temportal/plan-planner/todo/<plan>.md` | a plan parked |
| `.claude/p4/temportal/plan-planner/unplanned/<plan>.md` | a plan dropped |

- A plan directly in `plan-planner/` is cleared by the retention sweep once it is older than `cleanupPeriodDays`, and no age reaches the three subfolders: an edit keeps a worked plan.
- Plan mode gives every plan of one session the same file name, so a worked plan keeps that name and takes its title's name when it is moved.
- A session in a git worktree writes its plans into the worktree's own store, and each sweep carries them, and each move the worktree made, into the main checkout's store.

## The close

```
a plan directly in plan-planner/
├─ every section with a `Files:` line holds its `Evidence:` → the close
└─ otherwise it stays, and is cleared once older than cleanupPeriodDays
```

At the close line 2 of the plan becomes `STATUS: COMPLETED <date>: <n> sections`, and the session moves the file into `complete/` by a plain move, where it stays.

| A moved plan's name | Rule |
|---|---|
| title | the first `# ` heading line |
| name | the title in lower case, each run outside `a` to `z` and `0` to `9` one hyphen, hyphens at either end taken off, cut at the last hyphen within 60 characters or at 60 where no hyphen is, then `.md` |
| no heading, or an empty slug | plan mode's name |
| a prep | its own first heading; plan mode's name where line 1 is `PREP COMPLETE` and no heading follows |
| a name a place of a plan holds | `<stem>.<n>.md`, the smallest `n` from 2 no place holds |

## Writing a plan

- Each section is researched before it is written: the checkout, and the upstream pages read live on the web, and where the two speak of one thing the upstream page wins and the section gains a fence that brings the checkout's doc in step.
- A doc a fence writes says only what is this code's own and links the upstream page as `See more: <url>`.
- A check is a command run as written: the interpreter by its full path, the folder it is run from and the test files; the writer of the plan runs that interpreter once to see it holds the test runner.
- A check tests what code does, never what a sentence says: a section that only edits prose names no test.
- A section puts no choice to ezexe: where the writer wants to, it goes back to the upstream sources and writes the documented approach, naming the others in its Derivation; a choice reaches ezexe only where no source settles it, with each source searched and what it said.
- The plan is whole when every edit is a fence in it.

### What a section holds

| Line or block | Holds |
|---|---|
| intents | what the section means to change, one line each |
| Research | each reference found, the live page with its link and then the file and line, and what it recommends |
| `**Observed:**` | what the research saw, one line each, ending with the file and line, command and output, or page and quote that showed it |
| `**Assumed:**` | what is taken to be so beyond what was seen, one line each with why it could not be seen, or `none` |
| a fence | every edit, a fenced block with its intent, `Documented:` its source and `Derivation:` why this approach |
| `**Files:**` | the paths it writes, or `none` |
| `**Depends on:**` | the section numbers that land before it, or `none` |
| `**Checks:**` | the commands that prove it |
| `**Evidence:**` | written once landed, as one line under the section's heading: the commit sha, the lines landed as `<path:line>` or as `[path:N-M](../../../../path:N-M)` links, and each check's result |

A fence, a comment and a sentence state as fact only what an Observed line holds, and one that rests on an Assumed line says so.
The links of Evidence are written from `plan-planner/`, where `../../../../` is the project root, and nothing rewrites them when the plan moves.

### The plan's head and end

| Line | Where | Holds |
|---|---|---|
| `# <title>` | line 1, or after a `PREP COMPLETE` line | the title the moved plan is named by |
| `Read: ...` | under the title | each lens and who read it, the rounds, the held findings of each, and whether the loop ended clean or stopped |
| `Assumed: ...` | under `Read:` | each assumption no round could show with its section's number, or `Assumed: none` |
| `## Loop log` | the last heading | the rounds, as below |

```text
## Loop log

- Round <n>: <k> held, <m> minutes: <what the mends changed>
  - <section>: <the finding>: mended, <how>
  - <section>: <the finding>: answered, <why it is no fault>
- Round <n>: clean, <m> minutes
- Ended: <clean, or stopped at round n with what was still held>
```

`<k>` counts the findings that held in the round and `<m>` is the round's minutes by the clock; `- Ended:` closes the log only where the last round held findings.

### A prep

A prep is research one session hands to the writer of a plan after it: it is written as that session's plan file with `PREP COMPLETE <subject>` on line 1 once whole, and the writer reads it as findings to check and reads each source before a fence rests on it.
A prep has no close of its own: it leaves `plan-planner/` by age.

## Reading in rounds

```
round 1: the whole plan, by each lens below
a later round: only what the last mends changed and what those changes touch
the round's held findings?
├─ none                        → the loop ends clean
├─ as many as before, or fewer → mend, then a next round
└─ more than before            → mend, and the loop stops
the loop has ended → the Loop log, the Read: and Assumed: lines
```

| Rule | |
|---|---|
| a finding counts | only where the writer of the plan opened the file and line it names and it held; one that does not is dropped and counted in no round |
| the writer mends | each held finding, in the plan, or answers it there with why it is no fault |
| an assumption a round touched | shown: moved to Observed with its source; shown wrong: corrected with every fence on it; not shown: stays under Assumed |
| a live page a Documented line names | read live, and the words it rests on quoted in the finding |

### The lenses

| Lens | Reads |
|---|---|
| `fences` | whether each fence applies to the file it names as that file stands; two sections no `Depends on:` orders that write one file |
| `sources` | each Documented line against its source; each Observed line against what showed it; tries to show each Assumed line; a file another section writes named with no `Depends on:`; a `Depends on:` naming no section; two sections with one number |
| `checks` | each `Checks:` line and what it would not prove; the live path of each new hook from Claude Code's event through every wrapper to the handler; a section with no check |

Each lens names what would stop the build: a fence that fails to apply, a new test that fails, a test that passes now and would fail, a feature that would not work in a real session, a decision left to whoever builds, and a section that lacks a fence, a source, a file or a check.
In every round each lens's findings are tried once against the other lenses' reads, so the round's list holds only what held.
