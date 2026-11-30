---
name: plan-planner
description: Where a plan sits in the store's .claude/p4/temportal/plan-planner, who writes it, reads it in rounds, lands it and moves it, and the line shapes p4's code parses in it. Invoke BEFORE writing, looping on, handing to workers, landing, closing, parking, dropping, reviving or reading a plan, a design doc, a top plan of briefs or a section plan of one brief. Never the repo root, the scratchpad or an ad-hoc directory.
---

# plan-planner

One job: a plan is written, read in rounds, landed and moved in p4-temportal's folder `.claude/p4/temportal/plan-planner/`, the folder p4-temportal's settings keeper names in `plansDirectory`.
Each rule is stated once, under the reader it is for: this file holds what every session needs, `planner.md` what a planner and its readers do, `orchestrator.md` what a session that hands a plan to workers does.

## Who you are, and what you do next

```
who are you?
├─ a worker landing sections of a plan
│    └─ land your sections, write your report, edit no plan file → orchestrator.md, "A worker"
├─ a reader of a plan: a teammate or subagent named fences, sources or checks, or one p4-phi:check
│    └─ read by your lens, send one list → planner.md, "The lenses"
├─ a planner: your prompt says "Write the plan for ... by the skill plan-planner"
│    ├─ it names the plan file and says the run is headless → planner.md, "How a planner starts", the print branch
│    └─ it says plan mode and ExitPlanMode                  → planner.md, "How a planner starts", the interactive branch
├─ an orchestrator: your plan's sections are briefs → orchestrator.md, "Two levels"
└─ a session ezexe is at, or any other session no planner prompt started
     what are you about to do?
     ├─ write a plan, or read one in rounds
     │    p4-phi is installed?
     │    ├─ yes → `phi.py draft "<the words>"` with the `Runner:` line the skill sub-agentic picks under
     │    │        "The vehicle", then the `draft --start` line it prints, which starts a planner
     │    │        ├─ the planner started → wait for its report; a headless planner's plan is then yours to put to ezexe
     │    │        └─ the start is refused, or the planner does not start → as "no"
     │    └─ no  → write the plan yourself and have it read as planner.md, "One reader", says
     └─ hand to workers, land, close, park, drop, revive or read a plan → the table below
```

| You are about to | Do | Rule in |
|---|---|---|
| write a plan | as the flow above routes you | `planner.md` |
| read a plan in rounds | the planner does it, never the session ezexe is at while a planner can be drafted | `planner.md` |
| hand an approved plan to workers | `phi.py coworkers "<plan>" --checkout "<checkout>" --land`, each run by its section's `Runner:` line | `orchestrator.md` |
| land sections as a worker | your brief's sections, one commit each by `phi.py commit` | `orchestrator.md` |
| close a plan | the audit, then `phi.py plan close` | `The moves`, below |
| park, drop or revive a plan | on ezexe's word only | `The moves`, below |
| read a plan | only the files directly in `plan-planner/` | `The places`, below |

`phi.py` is run by the whole line the skill `p4-phi:phi` gives, or the line a hook of p4-phi printed, never by a path found by listing the plugin cache.

## The places

| Place | What sits there | Who reads it |
|---|---|---|
| `.claude/p4/temportal/plan-planner/<plan>.md` | a plan being worked | every session working on it |
| `.claude/p4/temportal/plan-planner/complete/<plan>.md` | a plan `phi.py plan close` closed | only the session ezexe directs to that file |
| `.claude/p4/temportal/plan-planner/todo/<plan>.md` | a plan ezexe parked | only the session ezexe directs to that file |
| `.claude/p4/temportal/plan-planner/unplanned/<plan>.md` | a plan ezexe dropped | only the session ezexe directs to that file |

- A session never opens, lists, searches or hands to a subagent anything in `complete/`, `todo/` or `unplanned/` unless ezexe names that file, and a search across the project names only the files directly in `plan-planner/`.
- A plan directly in `plan-planner/` is cleared by the retention sweep once it is older than `cleanupPeriodDays`, and no age reaches the three subfolders: an edit keeps a worked plan, and a plan to keep unworked is parked.
- Plan mode gives every plan of one session the same file name, so a worked plan keeps that name and takes its title's name when it is moved.
- A session in a git worktree writes its plans into the worktree's own store, and each sweep carries them, and each move the worktree made, into the main checkout's store.

## The moves

```
a plan directly in plan-planner/
├─ every section with a `Files:` line holds its `Evidence:` → audit → `phi.py plan close` → complete/
├─ ezexe says park it → STATUS: TODO line → todo/
├─ ezexe says drop it → STATUS: UNPLANNED line → unplanned/
└─ otherwise it stays, and is cleared once older than cleanupPeriodDays
a plan in todo/ or unplanned/
└─ ezexe says revive it → its STATUS line taken out → plan-planner/
a .md in complete/, at each retention sweep
├─ complete/ holds no `.closed.jsonl` yet → the sweep stamps every plan there, and none moves
├─ its `.closed.jsonl` cannot be read → none moves
├─ its bytes match a stamp row of its name → it stays
└─ they match none → the sweep moves it back → plan-planner/, with an `Unclosed:` line
```

| Move | When | Line 2 of the plan | Who moves it |
|---|---|---|---|
| Close | every Evidence in, the audit written | `STATUS: COMPLETED <date>: <n> sections; audit <base>..<head>: <k> findings, <f> fixed, <a> answered`, written by the command | `phi.py plan close "<plan>" --checkout "<checkout>"`, alone: p4-phi's hook `plan-guard` refuses each other way into `complete/` it can read, in a session p4-phi is on in, and Unclose takes back what it could not |
| Park | ezexe's word | `STATUS: TODO <date>: <what landed>; <what did not>` | the session, by a plain move |
| Drop | ezexe's word | `STATUS: UNPLANNED <date>: <why it stopped>` | the session, by a plain move |
| Revive | ezexe's word | the STATUS line taken out | the session, back into `plan-planner/`; in plan mode it copies the content into its own plan file, the one file plan mode writes |
| Unclose | the sweep finds a `.md` of `complete/` no stamp row of its name matches | `Unclosed: <date>: moved back from complete/, since plan close did not close it`, its `STATUS: COMPLETED` line taken out | p4-temportal's retention sweep |

| A moved plan's name | Rule |
|---|---|
| title | the first `# ` heading line |
| name | the title in lower case, each run outside `a` to `z` and `0` to `9` one hyphen, hyphens at either end taken off, cut at the last hyphen within 60 characters or at 60 where no hyphen is, then `.md` |
| no heading, or an empty slug | plan mode's name |
| a prep | its own first heading; plan mode's name where line 1 is `PREP COMPLETE` and no heading follows |
| a name a place of a plan holds | `<stem>.<n>.md`, the smallest `n` from 2 no place holds |
| a revived plan | the name it was sorted under, numbered the same way where `plan-planner/` holds it |

A plan edited by hand after its close matches no stamp, so the sweep moves it back.
A plan revived in a worktree leaves its sorted copy in the main checkout's store until it is sorted again.

## Close

| Step | Who | What |
|---|---|---|
| 1 | the session that holds the plan | every section with a `Files:` line holds an `Evidence:` line that names a commit |
| 2 | that session | the audit of the merged range, by the readers the skill sub-agentic gives under "A plan's delegations" |
| 3 | the vehicle the skill sub-agentic gives under "A plan's delegations" | each fix the audit confirms, one commit each, with its check run, as `orchestrator.md` lands a section |
| 4 | that session | a finding that is no fault is answered in the plan with its reason |
| 5 | that session | the record, under `## Audit`, as the block below |
| 6 | that session | `phi.py plan close`, on the branch whose HEAD holds every Evidence and fix commit, before the PR is squash-merged, since a squash puts new shas on main and a `fixed` sha would then be no ancestor of HEAD |

```text
## Audit

Audited: <date>: <base>..<head>, code-review and p4-phi:check
- Finding: <text>: fixed, <sha>
- Finding: <text>: answered, <reason>
- Finding: none
```

`plan close` refuses, and prints why, where:

- a section with a `Files:` line holds no `Evidence:`, or its Evidence names no commit;
- the plan has no `## Audit`, or it no `Audited:` line with a `<base>..<head>` range;
- base or head is no commit of the checkout, or opens with `-`;
- a sha an Evidence line names is no commit of the checkout, or head does not contain it;
- a finding is `open`, states no outcome, is answered with no reason or is fixed with no sha;
- a `fixed` sha opens with `-`, is no commit of the checkout or is no ancestor of its HEAD;
- the audit lists no finding and no `- Finding: none`;
- the plan is in `complete/` already.

Past the gate the command writes line 2, moves the plan into `complete/` under its title's name and appends a stamp row of that name and the hash of the bytes written to `complete/.closed.jsonl`.

## Not measured

- `.claude` is a protected path, and Claude Code exempts from it the session's own plan file alone, so a write to another file of `plan-planner/` waits on ezexe. No code of p4 shows it.
