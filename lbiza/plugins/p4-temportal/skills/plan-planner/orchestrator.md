# plan-planner: handing a plan to workers

For the session that hands an approved plan to workers, the orchestrator of a top plan, a planner that builds and each worker.

## The flow

```
ezexe approved the plan
the plan is a top plan of briefs?
├─ yes → "Two levels", below
└─ no
     phi.py coworkers "<plan>" --checkout "<checkout>" --land
     each run by its section's `Runner:` line, as the skill sub-agentic's "What p4-phi starts" gives
     ├─ a section that changes files with no `Runner:` line, or a bare `print` → refused, naming the heading of the
     │        skill sub-agentic that picks it: the planner writes the line, and --land is run again
     └─ every section holds its line
          prints, for each run whose dependencies are met and that has a slot of the pool its line names, a node
          with its start file, brief and report, and the call that starts its worker;
          a run with no slot of its pool is printed as waiting for one
          → start each → phi.py coworkers --wait --report <each report>, which returns at the first of:
               ├─ done: a report is there → write its sections' Evidence into the plan from it
               ├─ ended: a worker ended with no report → continue it with its resume file, and wait again
               └─ long: no report is there after an hour → look at the terminal tab
          → --land again: it starts what that frees, names each run that reported and holds no Evidence, and
            once every section holds Evidence prints the `plan close` line → the merge row → Close, in SKILL.md
```

| To | Do |
|---|---|
| start a run again whose worker reported and its section holds no Evidence | `--land --rerun <N>` |
| continue a worker that ended with no report | its `resume-<name>` file, by the line `--land` printed for it, in a Terminal tab |
| start the offscreen workers as background processes where every terminal tab is held | `--land --background` |
| have the planner that wrote a section plan build it, where a store or a session sets `build_in_planner` true | `--land --planner <name>`, which starts what the skill sub-agentic gives under "What p4-phi starts" |
| print an approved plan's starts and write their nodes from the folder you are in | `phi.py sections "<plan>"`, the same as `coworkers --land` with the checkout left out |

## Cutting a plan into sections

Each section is the brief of one worker, so the cutting is decided while the plan is written, and the `Distribution` is written before the sections.

| Rule | |
|---|---|
| a section stands alone | its objective, `**Files:**`, `**Checks:**` and a `Done when:` line, so a worker with that section and the Context can land it; no code reads `Done when:`, and the worker's brief says done as every fence landed and its `Checks:` passing |
| a section's size | at least one code change with its own test, at most about three code files with their tests; a docs-only edit joins the section it documents |
| a section that changes no file | no `**Files:**` line or `**Files:** none`, and no worker: the Context and the Distribution are such sections |
| one file, two sections | in one section, or the later states `**Depends on:**` the earlier |
| the README, each `SKILL.md`, `plugin.json` and the version | one closing section that depends on every section that changes code |
| runs | sections that share a file are one run, landed in the plan's order; every other section is a run of its own |
| waves | a run with no open `Depends on:` starts at once, the rest follow in waves |
| the `Distribution` | each wave's runs, each run's sections, files and `Runner:` line with its model and effort as the skill sub-agentic picks them under "A plan's delegations", and the groups the readers read them by |
| the merge row, last | the session that started the planner reads each run's commits, raises the version, runs the test files of the paths the runs touched once on the merged commit, and the whole test folder only where no workflow runs it after a push, then closes the plan by Close in `SKILL.md` |

A plan's measured run starts each route its Distribution names live, in a checkout ezexe trusted, and reports a route that never ran as unverified.

## A worker

| A worker | |
|---|---|
| its brief, checkout and commits | the skill sub-agentic, "The brief", the row for a terminal worker |
| its sections | each by number, with their `Files:` line and their `Checks:` command as what done looks like, one commit a section |
| a fence that does not fit the tree | it stops and reports, writing no approach of its own |
| the plan file | never edited: its report holds the lines each fence landed at and each check's output |
| versions | none |

The session that holds the plan writes each section's Evidence from the report; a section that holds its Evidence is landed and left out of the next `--land`.
A subagent that lands a run keeps the same rules, and the session that started it mends a fence it reports as not fitting and sends the mend by `SendMessage`.

## Two levels

```
the orchestrator writes a top plan: each section a brief of an objective, `Files:`, `Depends on:`, a `Runner:` line
as the skill sub-agentic picks it under "The vehicle" and a done-when line, and no intents, research, fences or
Evidence of its own
→ phi.py coworkers "<top plan>" --checkout "<checkout>" --plan-sections
     a brief with no `Runner:` line, or a bare `print`, is refused, naming the heading of the skill sub-agentic
     that picks it;
     a planner for each brief whose `Depends on:` hold no open plan, by the `Runner:` line of its brief, as the
     skill sub-agentic's "What p4-phi starts" gives: `print api` or `print max` a headless planner that ends at its
     report, `interactive` or `team` an interactive one that ends at ExitPlanMode;
     each sees its own brief alone and writes it as a whole plan by planner.md
→ phi.py coworkers --wait --report <reports> → --plan-sections again to start what that frees
→ every planner reported → phi.py coworkers "<top plan>" --checkout "<checkout>" --collect
     each section's plan file, its report and its Read: line
→ the orchestrator reads each, mends a mismatch by a message to the planner whose section holds it,
  and puts the whole set to ezexe; ezexe approves each plan only after that, an interactive planner's by its card,
  whichever vehicle wrote it
→ each approved section: --land, as the flow above, each run by its section's `Runner:` line
→ each section plan closed → under its brief the orchestrator writes the closed plan's name and the commits its
  report names as the brief's Evidence → the top plan closes by Close
```

### A planner that builds

A planner that `--land --planner` chose builds its sections as a terminal worker of the skill sub-agentic's "The brief", one commit a section, raises no version, writes each section's Evidence into its plan as the one line `planner.md`, "What a section holds", shapes, and once every check passes writes `report-<name>-built.md` and ends its turn.

## Who decides

- The orchestrator decides what its context covers: the split into pull requests, the order of runs, the fix for a finding and what a report means, and a run's vehicle and pool by the skill sub-agentic's "The vehicle" and "The pool"; a planner decides what its own section's context covers.
- ezexe is asked four things only: a change to what a plan is meant to do, the approval of a new plan, spend beyond the pools, and an action outside the repo that cannot be undone.
- A report states the decision made, and holds no line asking whether ezexe wants something.

## Not measured

- A worker spends about four turns, fifteen seconds and eight cents before it does anything, and the runs of 76 and 88 turns ran alone for twenty minutes, by 16 workers measured on 2026-11-24; the measure is in no file of the repository, and it is why a section holds one code change at least and about three code files at most.
