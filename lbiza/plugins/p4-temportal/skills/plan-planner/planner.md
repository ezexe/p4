# plan-planner: the planner and its readers

For a planner, the readers of its plan and the one session that writes a plan where no planner can be drafted.

## How a planner starts

```
phi.py draft "<the words>", then phi.py draft --start <draft id>
     the mode, first that is set: the session's workerMode, phi.json's worker_mode, the brief's `Runner:` line,
     else by the brief's words: interactive where it asks for an agent team, where it says its session starts in
     plan mode and that ezexe approves or names ExitPlanMode, or where it says ezexe steers or watches it or names an interactive tab or session; else print
├─ print → a headless planner: `claude -p` in bypassPermissions; its prompt names the plan file
│          `.claude/p4/temportal/plan-planner/<name>.md` of the starter's store
│          → write → read in rounds with three subagents → report → end; no ExitPlanMode
└─ interactive → an interactive planner: a Terminal tab in plan mode with the team variable set
           → write in plan mode → read in rounds with three teammates → report → ExitPlanMode
```

| Both planners | |
|---|---|
| model and effort | the kind `plan`'s: Fable at the starter's own effort, with the brief's own `Model:` and `Effort:` lines laid over it |
| settings file in its node | p4-phi off; p4-temportal and p4-skillex on, so this skill is in the session; `plansDirectory` naming the starter store's `plan-planner/`; `claudeMdExcludes` listing each `CLAUDE.local.md` above the checkout that imports the store |
| its prompt | one line with no quote and no shell character, naming the plan's title, the plan file for a headless planner, and the brief file |
| what it edits | the plan file and its report, nothing else, until ezexe approves the plan |
| what it starts | no worker: once ezexe approves the plan, the session that started it lands it, or an interactive planner builds it where `--land --planner` chose it, as `orchestrator.md` says |

## Writing the plan

- Each section is researched before it is written: the checkout, and the upstream pages read live on the web by a research agent, and where the two speak of one thing the upstream page wins and the section gains a fence that brings the checkout's doc in step.
- A doc a fence writes says only what is this code's own and links the upstream page as `See more: <url>`.
- Research only reads: a search or a read across files goes to a read-only subagent, and the planner is the one writer of the plan file.
- A check is a command its worker runs as written: the interpreter by its full path, the folder it is run from and the test files; the planner runs that interpreter once to see it holds the test runner.
- A check tests what code does, never what a sentence says: a section that only edits prose names no test.
- A section puts no choice to ezexe: where the writer wants to, it goes back to the upstream sources and writes the documented approach, naming the others in its Derivation; a choice reaches ezexe only where no source settles it, with each source searched and what it said.
- The plan is whole when every edit is a fence in it and its `Distribution` gives each section that changes files to a run, as `orchestrator.md` cuts them.

### What a section holds

| Line or block | Holds | Parsed by |
|---|---|---|
| intents | what the section means to change, one line each | |
| Research | each reference found, the live page with its link and then the file and line, and what it recommends | |
| `**Observed:**` | what the research saw, one line each, ending with the file and line, command and output, or page and quote that showed it | |
| `**Assumed:**` | what is taken to be so beyond what was seen, one line each with why it could not be seen, or `none` | `sections.py`, `ASSUMED` |
| `Docs read: <url or file:line>; Lib: <name>; Seam: <where>` | for a section that changes code, by the skill `lib-first` | |
| a fence | every edit, a fenced block with its intent, `Documented:` its source and `Derivation:` why this approach | `sections.py`, `FENCE` |
| `**Files:**` | the paths it writes, or `none` | `sections.py`, `starts.files_of` |
| `**Depends on:**` | the section numbers that land before it, or `none` | `sections.py`, `DEPENDS` |
| `**Checks:**` | the commands that prove it | `sections.py`, `CHECKS` |
| `**Runner:**` | `print api`, `print max`, `print`, `interactive` or `team`, with `Model:` and `Effort:` lines where it needs others | `sections.py`, `RUNNERS` |
| `**Evidence:**` | written once landed, as one line under the section's heading: the commit sha, the lines landed as `<path:line>` or as `[path:N-M](../../../../path:N-M)` links, and each check's result | `sections.py`, `EVIDENCE`; `planclose.py`, `SHA` |

A fence, a comment and a sentence state as fact only what an Observed line holds, and one that rests on an Assumed line says so.
The links of Evidence are written from `plan-planner/`, where `../../../../` is the project root, and no code rewrites them when the plan moves.

### The plan's head and end

| Line | Where | Holds |
|---|---|---|
| `# <title>` | line 1, or after a `PREP COMPLETE` line | the title the moved plan is named by |
| `Read: ...` | under the title | each group and who read it, the rounds, the held findings of each, whether each ended clean or stopped, and what `phi.py spend` printed |
| `Assumed: ...` | under `Read:` | each assumption no round could show with its section's number, or `Assumed: none` |
| `## Loop log` | the last heading | the rounds, as below |

```text
## Loop log

- Round <n>: <k> held, <m> minutes: <what the mends changed>
  - group <name>: <k> held, <m> minutes
  - group <name>: clean, <m> minutes
  - <section>: <the finding>: mended, <how>
  - <section>: <the finding>: answered, <why it is no fault>
- Round <n>: clean, <m> minutes
- Ended: <the groups that stopped and the groups that ended clean>
```

`<k>` counts every group that read in the round and `<m>` is the longest group's minutes by the clock; `- Ended:` closes the log only where the last round held findings.

### A prep

A prep is research one session hands to the planner after it: it is written as that session's plan file with `PREP COMPLETE <subject>` on line 1 once whole, and the planner reads it as findings to check and reads each source before a fence rests on it.
A prep has no close of its own: `phi.py plan close` is the one way into `complete/` and wants an audit, so a prep leaves `plan-planner/` by age, or parked or dropped on ezexe's word, as `The moves` of `SKILL.md` has it.

## Reading in rounds

```
phi.py coworkers "<plan>" --checkout "<checkout>"      only prints each group: its sections, fences, whether it earns a team
phi.py sections "<plan>" --lint                        what the readers flag, run before each round
each group earns a team?
├─ no: the plan's one group holds fewer than five fences and names no check
│    └─ one p4-phi:check reads it, the planner mends, one more reads the mends, and no read follows
└─ yes
     the planner is headless?
     ├─ yes → three read-only subagents fences, sources and checks, each on Sonnet at high
     └─ no  → three teammates fences, sources and checks, each on Sonnet, that only read
     round 1: each group whole with the plan's Context
     a later round: only what the last mends changed and what those changes touch
     the group's held findings this round?
     ├─ none                       → the group's loop ends clean
     ├─ as many as before, or fewer → mend, then a next round
     └─ more than before            → mend, and the group reads no further round
     every group's loop has ended → the Loop log, the Read: and Assumed: lines, phi.py spend → the report
```

| Rule | |
|---|---|
| a group | the plan's runs in its order joined until it holds five fences; a last group under five joins the one before; no count bounds the groups |
| a finding counts | only where the planner opened the file and line it names and it held; one that does not is dropped and counted in no round |
| the planner mends | each held finding, in the plan, or answers it there with why it is no fault |
| an assumption a round touched | shown: moved to Observed with its source; shown wrong: corrected with every fence on it; not shown: stays under Assumed |
| a finding on another group's section | listed on a line that opens `Other` with that section's number, mended as any, read in that group's next round |
| a live page a Documented line names | the teammate `sources` sends the planner the page and the words; one `web-fetch` subagent of the planner reads them and the planner hands the answers back before the challenge |
| a teammate an API error stopped | one message to carry on from where it stopped; no count of teams is lowered for it |
| a teammate that ended | where its name is gone from `ListAgents` or a request brought no list, one `p4-phi:check` reads that group's mends as its last round |
| a reader that returned a partial read | the same agent is told by `SendMessage` with its id to go on from where it stopped |
| idle notices | none asked for: a planner's turn ends with a round's result, a mend or a question for ezexe |
| the spend | `phi.py spend` prints what the planner and each agent under it spent, once the loop has ended |
| the approval | until ezexe approves the whole plan, no session that writes starts and no file but the plan is edited |

### The lenses

| Lens | Reads |
|---|---|
| `fences` | whether each fence applies to the file it names as that file stands; two sections no `Depends on:` orders that write one file |
| `sources` | each Documented line against its source; each Observed line against what showed it; tries to show each Assumed line; a file another section writes named with no `Depends on:`; a `Depends on:` naming no section; two sections with one number |
| `checks` | each `Checks:` line and what it would not prove; the live path of each new hook from Claude Code's event through every wrapper to the handler; a section with no check |

Each lens names what would stop the build: a fence that fails to apply, a new test that fails, a test that passes now and would fail, a feature that would not work in a real session, a decision left to a worker, and a section that lacks a fence, a source, a file or a check.
In every round each reader tries once to break the others' findings, so its list holds only what held, and each closes its list with the minutes the round took.

A later round's message to a reader, with the round's number for `N`:

```text
Round N. The plan's section Loop log now holds the round before, with each finding and how it was mended or answered. Read that log first, then only the sections of your group its last round names and what those changes touch, by your lens, and test each mend against its finding. Challenge the other two readers once and drop what does not hold. Send one list of the findings that held, each on one line with its section and its reason, or the one word clean, and close it with the minutes the round took by the clock.
```

## One reader

Where no planner can be drafted, the session writes the plan itself, one reader that has not seen the writing reads it whole, `p4-phi:check` where p4-phi is installed, the session mends, and one more such reader reads the mends, with no read after it, as rule 11 of the skill `sub-agentic` has it.
The plan's `Read:` line then says why no planner was drafted.
A brief that asks for rounds until one is clean does not lengthen this read, and the report says those rounds were not run.

## The planner's end

| Planner | Ends with |
|---|---|
| headless | its report, holding the plan's path; the session that started it puts the plan to ezexe and, on approval, lands it as `orchestrator.md` says |
| interactive | its report, holding a line `Plan file: <path>` and its rounds, written before `ExitPlanMode`, whose card ezexe answers in its tab |
| interactive, approved, chosen to build | builds as `orchestrator.md`, "A planner that builds", says |

A session whose plan mode ended with no approval, as when its mode was changed from outside, edits only its plan file and asks ezexe to approve the plan before it edits any other file.

## Not measured

- A teammate on a model other than the lead's: agent-teams.md says a teammate on the lead's model inherits its effort, and nothing was read for another model. See more: https://code.claude.com/docs/en/agent-teams.md
- A teammate was seen once with no tool that fetches a page; no code of p4 shows it.
