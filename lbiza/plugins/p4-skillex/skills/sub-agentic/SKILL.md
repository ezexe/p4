---
name: sub-agentic
description: The one rubric of delegation - whether to delegate at all, the vehicle as one flow, the count and the shape line said before any launch, each role's model and effort, the brief, the loop's bound, the one read and the spend. Each role is an agent p4-phi ships with its model and effort in its file - p4-phi:writer, p4-phi:integrator, p4-phi:check, p4-phi:finder - and each session start p4-phi hands out carries its role's model and effort. Invoke BEFORE spawning any subagent, fork, workflow, session or agent team; BEFORE writing a Workflow script or choosing a model or effort for delegated work; whenever ultracode is on; and whenever ezexe asks what is running or queued.
---

# sub-agentic

One job: each choice of delegation is made here, once.
The skill `plan-planner` of p4-temportal holds a plan's own usage and names the heading of this skill that decides each delegation of a plan.
Each row names what it rests on: a page, the code, or `house rule`, which is ezexe's word.
A live page wins over a row that rests on a page, and no page overrides a house rule: the pages are under "Pages".

## The flow

```
a piece of work
→ "Whether to delegate"            here, or delegate
→ "The vehicle"                    the first branch the purpose matches
→ "The pool"                       for an offscreen run, the pool that bills it
→ "The count"                      how many, then the shape line, said before any launch
→ "Model and effort"               each role's level
→ "The brief"                      each agent's only context
→ "The loop's bound"               where each loop stops
→ "The one read"                   what an agent wrote counts once read
→ "The spend"                      what the run cost, and what the next will
```

## Whether to delegate

| The work | Where | Rests on |
|---|---|---|
| back-and-forth, phases that share much context, a quick targeted change, or latency that matters | here | sub-agents.md: "Use the **main conversation** when", for these four |
| a few tool calls, or a lookup whose target is known | here | best-practices.md: "a fresh subagent first has to gather context your conversation already had, so it can end up *slower* than doing the task where you are" |
| the same task, for a better answer | here | best-practices.md: "Handing the same task to a subagent doesn't make the answer any better." |
| verbose output kept out of context, independent pieces run at once, a reviewer that has not seen the reasoning, or a tool restriction to enforce | delegate, by "The vehicle" | best-practices.md, "Know what subagents cost": "Subagents pay off in these situations" |

## The vehicle

```
the purpose of the work, at its first branch that matches
├─ it changes a file a live session holds, as the address book names it
│    → that session changes it: SendMessage to its id, holding the change asked for                       [1]
├─ no reason of "Whether to delegate" holds                                                               → here [2]
├─ a fix, a build, a landing, a test, a search, a read, a review or a fetched page whose result returns
│  to this conversation, and no reason of the last branch holds
│    → a subagent of its role's agent type, "Model and effort", run in the background where its piece is
│      independent of the others                                                                          [3]
├─ more agents than one conversation coordinates, or one step across many items, or agents that review each
│  other's findings before a result is reported, where ezexe asked for a workflow or ultracode is on
│    → a workflow                                                                                         [4]
├─ one question read, reviewed or argued from several sides, lenses or competing explanations, whose readers
│  gain from challenging each other, and none of whom writes                                              [5]
│    this session is a terminal session whose environment sets CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS to 1?
│    ├─ yes → an agent team led here
│    └─ no                                                                                                [6]
│         the question is a group of a plan's sections?
│         ├─ yes → an agent team led by a terminal worker, `Runner: team` on its section
│         └─ no  → an agent team led by a terminal session, by the start file the skill `p4-phi:phi` gives
│                  under "A team in a terminal session"
└─ a piece that needs a session outside this one, for one of these reasons:                               [7]
   it keeps running past this session's turn, or would not fit one context window;
   its paths are held against every other writer's in a start p4-phi records;
   the Max plan, which this session and its subagents spend, reads low and the API credit ok
     a person answers it in its tab: a plan put to ezexe by ExitPlanMode, or a tab ezexe steers or watches?
     ├─ yes → an interactive Terminal tab: a draft with `Runner: interactive`                              [8]
     └─ no  → an offscreen `claude -p` run: a draft with `Runner: print max` or `Runner: print api`,
              its pool by "The pool"                                                                      [9]
```

| Branch | Rests on |
|---|---|
| [1] a file a live session holds | the address book p4-phi hands each session, `book.md` in its session folder, names each live session by id with the files its brief names on a `Files:` line and its owned paths, and a message naming such a file sent to any other session is held: `book.py` |
| [2] here | sub-agents.md: "Use the **main conversation** when", and best-practices.md: "a fresh subagent first has to gather context your conversation already had, so it can end up *slower* than doing the task where you are" |
| [3] a subagent, first of the delegated vehicles | agent-teams.md: "Before you set up a team, check whether a lighter option does the job."; sub-agents.md: "The work is self-contained and can return a summary", "**Background subagents** run concurrently while you continue working." and "A subagent that can both analyze and fix issues."; costs.md: "Running tests, fetching documentation, or processing log files can consume significant context. Delegate these to subagents" |
| [4] a workflow | workflows.md: "Reach for a workflow when a task needs more agents than one conversation can coordinate", and "it can have independent agents adversarially review each other's findings before they're reported"; its opt-in: "Claude treats a direct request as the same opt-in" |
| [5] an agent team | agent-teams.md: "Use agent teams when teammates need to share findings, challenge each other, and coordinate on their own.", and "For sequential tasks, same-file edits, or work with many dependencies, a single session or subagents are more effective." |
| [6] a team in a terminal session | agent-teams.md: "Spawning teammates also requires an interactive session." and "One team per session" |
| [7] a session outside this one | sub-agents.md: "For work that needs to keep running in parallel or won't fit in one context window, run it in separate sessions"; a start is refused where its `Files:` overlap a running session's: `starts.files_of`; the pools as "The pool" reads them |
| [8] an interactive tab | headless.md: under `--permission-prompts none` "Claude Code removes the tools that need an answer from a person, such as `AskUserQuestion`"; best-practices.md: "No amount of configuration replaces watching the first minute and stepping in when Claude heads somewhere you didn't intend." |
| [9] an offscreen run | best-practices.md, of `claude -p`: "runs once and exits, which is how Claude Code ends up in CI jobs, git hooks, and shell loops." |

A draft states its vehicle on its `Runner:` line, and its brief says the purpose that picked it: `draft --start` and `coworkers --land` start what that line says and nothing else, and refuse a draft or a section that changes files with no `Runner:` line, or with a bare `print`.

### The pool

```
an offscreen run, by the `pools:` line `phi.py balance` prints
├─ Max plan ok                         → `Runner: print max`
├─ Max plan low, API credit ok         → `Runner: print api`
└─ Max plan low, API credit low        → no run starts: the shape line names the piece as waiting for a pool,
                                         and ezexe is asked for spend beyond the pools
```

| Condition | Rests on |
|---|---|
| the `pools:` line | `phi.pools_line`: the API credit ok or low and the Max plan ok or low, each with its reason, printed by `phi.py balance` and by a start |
| Max plan ok → `print max` | house rule: two workers started on the API credit while the Max plan read 5 percent used, which was wrong |
| Max plan low, API credit ok → `print api` | the worker profile `p4-workers` bills a Claude Console credit that covers `claude -p` and not interactive Claude Code, measured on 2026-11-24, so `print api` is the one vehicle that spends it |
| both low → no run | `orchestrator.md` of the skill `plan-planner`: ezexe is asked "spend beyond the pools" |
| an interactive tab, a team, this session and its subagents | the Max plan, whatever the line reads, by the measure of 2026-11-24; best-practices.md: "every subagent sends its own requests and they count against the same usage as your main conversation" |

A run waits for a slot of the pool its `Runner:` line names, and nothing moves it to the other pool: `phi.pool_slots`.

### What each vehicle can do

| Vehicle | Can | Cannot | How it is handed the level "Model and effort" chooses |
|---|---|---|---|
| subagent | "Each subagent runs in its own context window", and returns its summary; continues with its whole history when sent a message by `SendMessage` with its id; nests "up to three layers below the main conversation" | `AskUserQuestion`, `EnterPlanMode`, `ExitPlanMode`, `ScheduleWakeup` and `Workflow` are taken from it; "the main conversation's auto memory isn't loaded" | its agent type's `model` and `effort`, or `model`, an alias, and `effort` on the Agent call, which come first: sub-agents.md, "Choose a model" |
| workflow | a script holds "the loop, the branching, and the intermediate results"; runs "in the CLI, the Desktop app, the IDE extensions, non-interactive mode with `claude -p`" | "No mid-run user input"; the keyword `ultracode` in a `-p` prompt starts none | "A model the script names for a stage counts as the per-invocation model", else the session's model: workflows.md, "Cost" |
| agent team | "teammates share a task list, claim work, and communicate directly with each other"; teammates load CLAUDE.md, MCP servers and skills | "Spawning teammates also requires an interactive session. In non-interactive mode with the `-p` flag, including Agent SDK sessions, Claude doesn't spawn teammates"; "One team per session"; "No nested teams"; "Two teammates editing the same file leads to overwrites." | "The model your spawn prompt names for that teammate", and "a teammate on the lead's model inherits the lead's effort level": agent-teams.md |
| offscreen `claude -p` | "runs once and exits"; `--resume` continues it; runs a workflow and subagents | spawns no teammate, so its several sides are read by subagents; answers no ExitPlanMode card | its brief's `Model:` and `Effort:` lines, as "What p4-phi starts" says |
| interactive Terminal tab | a person answers its prompts and its ExitPlanMode card; leads a team with the team variable set | p4-phi starts none in the background: it is named as needing a tab | as an offscreen run |

A team is never run offscreen: agent-teams.md gives teammates only to an interactive session, so a headless run that wants several sides reads them with subagents, as a headless planner does.

### What p4-phi starts

| A draft or a command | What starts | Its pool |
|---|---|---|
| `Runner: print api` | `claude -p` in `bypassPermissions`, its output teed into its node's log | the API credit, the Console profile |
| `Runner: print max` | the same | the Max plan, the claude.ai login |
| `Runner: interactive` | an interactive `claude` in a Terminal tab | the Max plan |
| `Runner: team`, on a plan's section or a draft | an interactive `claude` with the team variable set, whose lead forms the team | the Max plan |
| a bare `Runner: print` | nothing: the start is refused, and the refusal says to name `print api` or `print max` by "The pool" | none |
| a draft, a section that changes files, or a brief of `--plan-sections` with no `Runner:` line | nothing: the start is refused, and the refusal says to name a vehicle by "The vehicle" | none |
| a planner's draft, `Runner: print api` or `Runner: print max` | a headless planner, which writes the plan file `draft --start` names and reads it with subagents | the pool its line names |
| a planner's draft, `Runner: interactive` or `Runner: team` | a planner in plan mode with the team variable set, which reads with teammates and ends at ExitPlanMode | the Max plan |
| `coworkers --plan-sections` | each section planner of a top plan by the `Runner:` line of its brief: `print api` or `print max` a headless planner, `interactive` or `team` an interactive one; the approval of each plan stays ezexe's whichever vehicle wrote it | the pool its line names |
| `coworkers --land` | each run of an approved plan by its section's `Runner:` line, waiting for a slot of the pool that line names | the pool its line names |
| `coworkers --land --planner <name>` | the runs as `coworkers --land`; only where a store or a session sets `build_in_planner` true does the planner that wrote the section build it in its own tab | each run's own, or the Max plan for the planner's build |
| a draft with no parent | a desktop session, an orchestrator under its starter | the starter's |

A terminal worker starts on the integrator's level, and a planner on the planner's, unless its brief carries `Model:` and `Effort:` lines, so a draft for any other role carries its role's level on them; a desktop start takes its kind's level, `plans.child_level`, where a brief's own lines win too.
A desktop start is held to its starter's effort, a limit of `start_session` that no page states; a terminal start is not, since its `--effort` sets "the effort level for the current session" by cli-reference.md.
See more: https://code.claude.com/docs/en/headless.md

### A plan's delegations

| A plan's step | Its vehicle |
|---|---|
| research across files for a section | a `p4-phi:finder`, or a `web-fetch` subagent for a live page, one page a call |
| the read of a group that earns no team, as `phi.py coworkers` prints it | one reader, by "The one read" |
| the read of a group that earns a team, by an interactive planner | teammates, counted by "The count", on the level of "readers" below |
| the read of a group that earns a team, by a headless planner | read-only subagents, counted by "The count", on the level of "readers" below |
| a reader that ended before its list | one `p4-phi:check` reads what it was to read, as its last round |
| each section's `Runner:` line, written with the plan | the vehicle the flow under "The vehicle" picks for its run, and for `print` its pool by "The pool" |
| the landing of an approved plan's runs | `phi.py coworkers --land`, which starts each run as its section's `Runner:` line says |
| the plan's audit | the bundled skill `code-review` on the merged range and one `p4-phi:check`, the pair the plan's `Audited:` line names |
| each fix the plan's audit confirms | the vehicle the flow under "The vehicle" picks: a `p4-phi:integrator` subagent where no reason of its last branch holds, in parallel where fixes share no file |

## The count

| Vehicle | How many | Rests on |
|---|---|---|
| subagents | one a piece of independent work, a plan's run or a lens of a plan's read each a piece; 20 at most running at once by default | sub-agents.md: "when 20 subagents are running in a session, spawning another with the Agent tool fails"; workflows.md: "A few delegated tasks per turn" |
| workflow agents | the session's size guideline, `medium` by default: "Fewer than 10 agents"; past it only where ezexe's prompt asks for that scale or ultracode is on, and said so in the shape line | workflows.md: "Claude Code sends the guideline to Claude as advice, not a cap, so a prompt that calls for a different scale still overrides it." |
| teammates | three to five; a plan's read takes one a lens | agent-teams.md: "Start with 3-5 teammates for most workflows." and "Three focused teammates often outperform five scattered ones." |
| terminal workers | one a shard, its paths as "The brief" gives them; at once only as many as the pool its `Runner:` line names has free slots, four of the API credit and two of the Max plan by default, the rest printed as waiting | `phi.pool_slots` |
| any vehicle | more than ten agents only where ezexe asked for that scale or ultracode is on | house rule |

Ultracode changes the opt-in and not this rubric: workflows.md says that with it on "The `Large workflow` warning doesn't appear", the concurrent subagent limit "isn't enforced" and the first workflow launch is not asked about, and "each request uses more tokens".

The shape line is the first line of the reply about a delegation, ahead of any Agent, Workflow, `draft --start` or start call, and ahead of anything queued behind a running workflow: the vehicle and count of each role, its model and effort, the loop's bound and what each may write, such as `split: 3 print (landing the parser, the writer and their tests), 1 team (review of the format from three sides)`.

## Model and effort

Every role's level is set where its vehicle takes it, by "What each vehicle can do", and nothing is left to inherit but an orchestrator's and a fork's.

| Role | Subagent | A session start | Rests on |
|---|---|---|---|
| writer | `p4-phi:writer` / opus / medium | `claude-opus-5-5` at `medium` | choosing-a-model.md: Claude Opus 5.5 for "Complex agentic coding and enterprise work", and "On Claude Opus 5.5 and Claude Haiku 5.5, the default is `medium`; start there" |
| integrator, fixer | `p4-phi:integrator` / sonnet / high | `claude-sonnet-5-5` at `high` | choosing-a-model.md: Claude Sonnet 5.5 for "Speed and capability for everyday coding, agent, and enterprise workloads", where "On Claude Fable 5.2, Claude Fable 5.1, Claude Opus 5, and Claude Sonnet 5.5, start with the default", which models/overview gives as `high` |
| cross-check, judge, grader, truth check | `p4-phi:check` / sonnet / high, or the bundled skill `code-review` without `--fix` for a code change | `claude-sonnet-5-5` at `high` | choosing-a-model.md: Claude Sonnet 5.5 for "data analysis" and "agentic tool use", at its default |
| evidence finder | `p4-phi:finder` / haiku / medium | none: a finder is a subagent | choosing-a-model.md: Claude Haiku 5.5 for "The lowest latency and price", "high-volume intelligent processing" and "subagent tasks", at its default `medium` |
| readers | a read-only subagent with `model` sonnet and `effort` high, or a teammate on Sonnet | a team's lead, `--model sonnet --effort high` | choosing-a-model.md: Claude Sonnet 5.5 at its default; costs.md adds "Use Sonnet for teammates." |
| planner | none: a planner is a session | `claude-fable-5-2` at `high` | choosing-a-model.md: Claude Fable 5.2 for "The highest available capability", "multistep deep research, analysis carried through to a finished document", at its default, which models/overview gives as `high` |
| orchestrator, fork, a run of the day-to-day agent | the session's model | no `model` and no `effort` | models/overview: "If you're unsure which model to use, start with Claude Opus 5.5 for most workloads."; choosing-a-model.md: "an orchestrator that delegates bulk work to lower-cost workers" |

| When | Then | Rests on |
|---|---|---|
| a role's check fails at its level | the same role again at a higher effort, before another model | choosing-a-model.md: "Tuning effort is often a better lever than switching models." |
| Opus at `xhigh` or `max` still falls short on demanding reasoning or long-horizon agentic work | Claude Fable 5.2 | choosing-a-model.md: "If your evals at `xhigh` or `max` effort still fall short on demanding reasoning or long-horizon agentic work, move to Claude Fable 5.2." |
| work fans out to workers | the workers on the roles above, below the orchestrator's model | choosing-a-model.md, "Combine models": "so that most tokens are billed at the lower rate" |


## The brief

The brief is the agent's only context: sub-agents.md, "It doesn't see your conversation history, the skills you've already invoked, or the files Claude has already read."

| A brief carries | Rests on |
|---|---|
| the objective, the files and pages to read, and what done looks like as a check the agent runs, which comes back pass or fail | best-practices.md: "Give Claude something it can run that comes back pass or fail." |
| the outcome asked for whole, with every file its edits need, the code and config that would negate it included: the files named in the request are where the work starts, and what negates the outcome is changed with it, never reported as a finding with a question | house rule |
| the output form: a short summary, a file's path with a summary for a long result, a `schema` where code reads the result | best-practices.md: "Ask for short summaries back"; workflows.md: "If you pass a `schema` on an `agent()` call, that subagent returns JSON matching the shape instead of prose." |
| the paths it may write, disjoint from every other writer's, as a `Files:` line for a session; a reader writes nothing | agent-teams.md: "Break the work so each teammate owns a different set of files."; a session's start is refused where its `Files:` overlap a running session's: `starts.files_of` |
| each house rule the agent must keep, restated | sub-agents.md: "restate it in the prompt you give Claude when delegating" |
| for a subagent, the memory it needs, since it loads the CLAUDE.md files and no auto memory | sub-agents.md: "the main conversation's auto memory isn't loaded" |
| for a terminal worker, the one checkout with no worktree and no branch, commits only by `phi.py commit` naming each path, no push, and the report file it ends on | `coworker.worker`, `phi.py commit` |
| for an agent in a git worktree, the lines `phi.py shared` prints | `phi.py shared` |
| each premise about the tree, as a question with the file that answers it | house rule |
| for a brief that writes code, the repository's code-style rule in its done-when, which its reader's brief checks | house rule |
| no ask for a test of a document's or a string's wording, since a test checks what code does | house rule |
| what was asked, the files and what done looks like, and no step nobody asked for: no research or plan document, no decision log, no leftover of another session's work, no stop at a context mark | house rule |
| for a brief that adopts a skill or a document from elsewhere: build it on the feature the project already uses, name each departure from the source, and ask for no word-for-word copy | house rule |
| for a session, the ask that its first report name everything the task needs from ezexe | house rule |

A session started by `mcp__ccd_session__start_session` loads its CLAUDE.md and its memory index itself, so its brief names only the skills, plans and files of its task.

## The loop's bound

| Loop | Its bound | Rests on |
|---|---|---|
| the read of what an agent wrote | as "The one read" | |
| a plan's rounds | as the skill `plan-planner` gives them in `planner.md`, "Reading in rounds" | |
| workflows | one stage a run where its result is read before the next: the next is launched after, never queued ahead | workflows.md: "For sign-off between stages, run each stage as its own workflow" |
| a subagent | `maxTurns` in its file, after which its output is partial and it is continued | sub-agents.md: "When a subagent stops at its `maxTurns` limit, Claude Code marks the returned output as partial, and Claude can resume the subagent to continue its work." |
| a terminal worker | its goal, which p4-phi sets from its brief's done-when, and it ends once its report is written | `plans.DONE_LINE` |
| a verify-and-fix loop | its maximum rounds, named before it starts | house rule |
| loop-until-dry | it stops after two dry rounds | house rule |
| a baseline | it runs only where ezexe asked for the comparison | house rule |

## The one read

| Step | Who | Rests on |
|---|---|---|
| what an agent wrote is read once before it counts | a reader that has not seen the writing: `p4-phi:check`, or the bundled skill `code-review` without `--fix` for a code change; where p4-phi is not installed, a read-only subagent | best-practices.md: "A fresh reviewer does help, because it hasn't seen your reasoning" |
| the findings | to the agent that wrote it, by `SendMessage` with its id, which continues it with its context | sub-agents.md: "Resumed subagents retain their full conversation history" |
| each finding | mended, or answered with the reason it is no fault | best-practices.md: "If you fix every finding, you end up with extra abstraction layers and tests for cases that can't happen." |
| after a mend | one second read, and no third | best-practices.md: "A reviewer that's asked to find problems will always find *something*." |
| the round | run by the session that started the agent | sub-agents.md takes `ScheduleWakeup` from every subagent |
| a reader that returned a partial read | the same reader, told by `SendMessage` with its id to go on | sub-agents.md, as "The loop's bound" quotes it |

## The spend

| Vehicle | Its spend is read from | Rests on |
|---|---|---|
| subagent | its completion notice, and `/usage`, whose breakdown attributes usage to subagents | costs.md: "recent usage attributed to skills, subagents, plugins, and individual MCP servers" |
| workflow | `/workflows`, after a small slice is run first where the run is large | workflows.md: "The `/workflows` view shows each agent's token usage as the run progresses" |
| agent team | what `phi.py spend` prints for the lead, since a teammate's finish notice holds no token count; each teammate shut down once its work is done | costs.md: "Each active teammate continues consuming tokens until it exits or the session ends." |
| offscreen `claude -p` | the `total_cost_usd` of its result, which `phi.py spend` reads | headless.md: "the response payload includes `total_cost_usd`" |

After a run the report names the agents launched and finished, their spend, and what the next phase will cost before it starts.

## Pages

| Page | Read for |
|---|---|
| https://code.claude.com/docs/en/sub-agents.md | when a subagent helps, its context, its tools, its model order, its limits |
| https://code.claude.com/docs/en/agent-teams.md | when a team fits, its size, its interactive session, its limits |
| https://code.claude.com/docs/en/headless.md | what `claude -p` runs and reports |
| https://code.claude.com/docs/en/cli-reference.md | what `--effort` and `--model` set for a session a start file runs |
| https://code.claude.com/docs/en/workflows.md | when a workflow fits, its opt-in, its size guideline, its cost |
| https://code.claude.com/docs/en/costs.md | usage per subagent, a team's cost |
| https://code.claude.com/docs/en/best-practices.md | what subagents cost, a reviewer, checks a run can pass |
| https://platform.claude.com/docs/en/models/overview | each model's id, price and default effort |
| https://platform.claude.com/docs/en/about-claude/models/choosing-a-model | which model for which work, effort before a model switch, an orchestrator with lower-cost workers |

## Not measured

- A teammate on a model other than its lead's: agent-teams.md says a teammate on the lead's model inherits its effort, and its page for another model was not read. See more: https://code.claude.com/docs/en/agent-teams.md
- A desktop session's effort held to its starter's by `start_session`: no page states it, and p4-temportal's `hooks/claude_code_limits.json` logs it.
