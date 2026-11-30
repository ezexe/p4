# p4-phi

What linked Claude Code sessions hand each other, in one plugin.
The skill `skills/phi/SKILL.md` lists the commands a session runs and what p4-phi does not do.
This page holds how to install p4-phi, the docs sentences its delegation rests on, the model and effort a worker starts with, what sets a subagent's, what p4-phi does for a puppeteer, and the settings, none of which has to be set.

## Install

The marketplace `p4-marketplace` is the repository ezexe/p4, whose root holds the catalog `.claude-plugin/marketplace.json`, so add it by the repository's name, then install each plugin by its own from your shell:

```bash
claude plugin marketplace add ezexe/p4
claude plugin install p4-phi@p4-marketplace
claude plugin install p4-temportal@p4-marketplace
claude plugin install p4-skillex@p4-marketplace
```

p4-phi lists p4-skillex, which holds the skills `lib-first`, `sub-agentic` and `native`, in the `dependencies` of its `plugin.json`, so installing p4-phi installs it.
Each install is a copy in Claude Code's plugin cache, `~/.claude/plugins/cache/p4-marketplace/<plugin>/<version>/`, at user scope unless `--scope project` or `--scope local` says otherwise.
Claude Code updates installed plugins only from a marketplace whose auto-update is on, and it is off by default for a marketplace like this one: turn it on in a session with `/plugin`, the **Marketplaces** tab, `p4-marketplace`, **Enable auto-update**, or update by hand with `claude plugin update <plugin>@p4-marketplace`.
With auto-update on, a new version reaches the installed copy at the pass Claude Code runs after a session's first message, and by the docs a session that is running keeps the version it loaded until `/reload-plugins` or its next start.
Source: https://code.claude.com/docs/en/plugins/install.md, Keep plugins updated, and https://code.claude.com/docs/en/plugins/loading.md, When auto-update runs.
A session of the desktop app is not to be counted on to keep the copy it started with, by what was seen on Claude Code 2.1.326: a session whose process had run for four hours ran the command hooks, the scripts and the hooks module of p4-phi 0.11.130 five minutes after `claude plugin update p4-phi@p4-marketplace --scope user` was run from another session, with no `/reload-plugins` typed in it and no line of a reload in its transcript.
Its module was shown to be the new one by what a `PostToolBatch` command hook was handed there, the field the module adds from 0.11.116 on, which was committed two hours after that process started.
What carried the update into the running session was not found.

## Delegation

Every behaviour below rests on a sentence of the Claude Code docs at `https://code.claude.com/docs/en/<page>`.

| What the plugin does | The page | The sentence it rests on |
| :- | :- | :- |
| Decides whether to delegate, how many agents, and each one's type, model and effort by the skill `sub-agentic` of p4-skillex, whose table of roles each agent and each drafted start follows | `plugins/components.md`, "Skills", and `sub-agents.md`, "Choose a model" | A plugin's skill is "One `<name>/SKILL.md` per skill", and the model order puts "The `model` field in the subagent's definition" after the call's own `model` |
| Has every session learn the documentation, reuse a library and build a generic piece before it writes code, by the skill `lib-first` of p4-skillex, which `p4-phi:writer` and `p4-phi:integrator` preload as `p4-skillex:lib-first` by their `skills` field | `sub-agents.md`, frontmatter fields, and `skills.md` | The `skills` field holds "Skills to preload into the subagent's context at startup", and "the `description` helps Claude decide when to load the skill automatically" |
| Sends a search or a read across files to its own read-only subagent `p4-phi:finder`, the skill's evidence finder, with `model: haiku` and `effort: medium` in its file | `sub-agents.md`, "Built-in subagents" and "Choose a model" | The built-in Explore's model is "the parent conversation's model", so it runs small only while each call names a model; a definition's `model` field holds with nothing on the call |
| Ships `p4-phi:writer` on `opus` at `medium` and `p4-phi:integrator` on `sonnet` at `high`, the skill's writer and integrator | `plugins/components.md`, "Agents" | "Each Markdown file under `agents/` defines one" and "The name form is `<plugin>:<name>`" |
| Sends a review of a code change to the bundled skill `code-review`, run without `--fix` | `code-review-local.md`, "Let Claude start the review" and "What the review reads and edits" | "Claude can start `/code-review` on its own, without you typing the command" and "without `--fix`, the review's instructions ask Claude for a report only." |
| Keeps a reviewer of its own only for a result that is no code change | `code-review-local.md`, "Choose what to review" and "Change or build on the review" | "A target can be a pull request number, a branch name, a file path, or a Git revision range." and "Build your own reviewer: write a reviewer subagent or a review skill" |
| Ships its reviewer in `agents/`, named `p4-phi:check`, the skill's cross-check for a result that is no code change | `plugins/components.md`, "Agents" | "Each Markdown file under `agents/` defines one" and "The name form is `<plugin>:<name>`" |
| Sets `model` and `effort` on each of its agents, and `maxTurns`, `tools` and `background` where the agent needs them, and none of `hooks`, `mcpServers` or `permissionMode` | `plugins/components.md`, "Frontmatter fields in plugin agents" | "Supported fields: `name`, `description`, `model`, `effort`, `maxTurns`, ... `tools`, ... `background`" and "Ignored fields: `permissionMode`, `hooks`, `mcpServers`, and `initialPrompt`" |
| Keeps that agent in the background | `sub-agents.md`, "Supported frontmatter fields" | "Set to `true` to keep this subagent in the background even when Claude asks to wait for it." |
| Runs the readings of an under-determined message as one workflow it ships in `workflows/`, named `p4-phi:readings`, and keeps no explore or merge of its own | `workflows.md`, its opening and "Distribute a workflow in a plugin" | The page names drafting a hard plan from several independent angles as a use of a workflow, and has a script in a `workflows/` folder at the plugin root run as `/<plugin>:<name>`. |
| Has a reading return its question as data, for the session to ask once after the run | `workflows.md`, "Behavior and limits", and `sub-agents.md`, "Available tools" | A run takes no input from a person while it runs, and `AskUserQuestion` is taken from every subagent. |
| Tells a session to start a long command with `run_in_background: true` | `tools-reference.md`, "Background commands" | "Claude can set `run_in_background: true` to start the command as a background task and continue working while it runs." |
| Ships no agent that runs a command, since the session reads the command's output file itself | `interactive-mode.md`, "How backgrounding works" | "Output is written to a file and Claude can retrieve it using the Read tool" |
| Lets a long foreground command run as sent, an orchestrator's too, since the app moves it to the background at its timeout | `tools-reference.md`, "Foreground commands that move to the background" | "When a foreground command reaches its timeout without finishing, Claude Code moves it to the background instead of stopping it" |
| Drafts every start with `use_worktree: false`, so each session it starts works in its starter's checkout, on the paths of its `Files:` line, and asks about a start that passes `true` | `agent-teams.md`, "Avoid file conflicts", and `desktop.md`, "Run a session in its own worktree" | "Two teammates editing the same file leads to overwrites. Break the work so each teammate owns a different set of files." and "By default, **Worktree** is off and Claude works in the project folder itself." |
| Refuses a start whose paths overlap a running session's that is not above its starter, or whose brief that writes names none, an edit by Edit, Write or NotebookEdit outside a started session's paths, and a `phi.py commit` of such a path, and names a shell command's stray writes where Claude Code reports what a Bash command changed | `hooks.md`, "PreToolUse decision control" and `PreToolUse`, "Bash" | "`\"deny\"` prevents the tool call." and "Use the list to find what to review, not to enforce a policy." |
| Keeps the python its runners proved on Windows in the plugin's data folder | `plugins/manifest-reference.md`, "Environment variables" | "`${CLAUDE_PLUGIN_ROOT}` changes when the plugin updates, so don't write state there." and `${CLAUDE_PLUGIN_DATA}` is "kept across plugin updates" |
| Runs a hooks module, `hooks/register.ts`, inside Claude Code, named in `hooks/hooks.json` beside the command hooks | `plugins/mods/reference.md`, "Files" | "`modules`: an array with one path, relative to this file, to the hooks module" and "Can also hold settings hooks under `hooks`." |
| Reads the proved python in the module from the plugin's data folder, which the engine names as `CLAUDE_PLUGIN_DATA` of `$.process.hookEnv`, and which it finds under the plugins root by the plugin's name where the engine gives none | `plugins/loading.md`, "Find plugins on disk" | `data/<plugin-id>/` is "The plugin's persistent directory, exposed as `${CLAUDE_PLUGIN_DATA}`." |
| Hands each python child of the module the variables a command hook of the session gets, so a script the module runs and a command hook read one store | the types of `claude-code`, `$.process.hookEnv` | "Returns the variables that name the session and this plugin, as its command hook gets them, to pass as a child's `env`" |
| Runs an orchestrator's watcher from the module's timer, and starts no process that outlives a look | `plugins/mods/api.md`, "Run work in the background" | "`$.clock.every` and `$.clock.after` take the place of `setInterval` and `setTimeout`" and "The timer's callback runs outside any event, so it keeps running between turns and doesn't start one." |
| Runs each look of the watcher, `phi.py look`, as one command that ends | `plugins/mods/api.md`, "Reach files, processes, and the network" | "`run(['git', 'status'])` starts a command and resolves when it exits." |
| Asks for a look at a turn's end and at a message's arrival | `plugins/mods/reference.md`, "Events" | `turn.complete` fires when "A turn ended", and `session.receive` when "A message arrives from, or is about to go to, another agent or session." |
| Keeps a session's context fill and plan limits in `usage.json` in the session's folder, written by the module at the session's start and at each whole point a figure moves | `plugins/mods/reference.md`, "Mods API methods" and "Events" | "`usage()` returns `{ startedAt, context, rateLimits, cost }`: `context` has `tokens`, `window`, and `percent`, and `rateLimits` is a list of `{ kind, percentUsed, resetsAt }`.", and `session.measure` fires "After each turn, and when a plan limit's percent used changes" |
| Keeps the origin Claude Code stamps on each prompt in `origin.json`, written by the module before that prompt's UserPromptSubmit command hooks run, which are given the prompt's text and no origin | the types of `claude-code`, `PromptOrigin`, which `prompt.submit` carries as `e.origin` | "A hooks module reads `e.origin.kind` to tell the user's own Enter from a notification, a peer session, a schedule or another plugin", and the kinds are "a closed set, never a text prefix" |
| Asks the desktop app's own tools for sessions, `mcp__ccd_session_mgmt__get_session` for the session and `mcp__ccd_session_mgmt__list_sessions` for the sessions linked to it, unless the store's `phi.json` turns `app_tools` off, and keeps what they answer in `app.json`, which `phi.py` reads ahead of the app's record files | the types of `claude-code`, `$.tool.call` | "Calls a tool: the event `tool.call`, the same call the engine makes for the model's tool calls, under a `tool_use_id` of its own." and "The check opens no dialog and asks no classifier: every ask becomes an allow" |

| Does not offer a session another session started `EnterPlanMode`, where no person answers a plan's approval, unless `phi.plan_mode` is false in `p4.json` | `tools-reference.md`, the tools table, and `docs/plugin-development.html`, "Plan mode for a worker" | `EnterPlanMode` "Switches to plan mode to design an approach before coding", `ExitPlanMode` "Presents a plan for approval and exits plan mode", and the page has the approval card seen in the desktop app, which ezexe alone answered. |
| Binds a subagent to the Agent call that launched it, in a file hook.py reads at the subagent's `SubagentStart`, so a start gets its own launch's lines whatever the order of launches | `plugins/mods/reference.md`, "Events", and the types of Claude Code 2.1.326 | `agent.spawn` fires when "A subagent or an agent team teammate is about to start", carries "The Agent tool call this spawn belongs to" and answers "The started subagent's id: the same string its loop's `tool.call` events carry as `agentId`" |
| Sends the report of a turn of a session another session started to that session, from the module, where the turn ends with no agent of its own at work and no prompt ezexe typed began it, so no worker is asked for a closing line | `plugins/mods/api.md`, "Send and receive messages between sessions", and `cross-session-messaging.md`, "Message delivery" | "To send one, call `$.session.send({ to, text })`, which makes the same delivery the SendMessage tool makes." and "When the receiving session is idle, Claude Code starts a new turn with the message." |
| Checks a tool call before it runs from the module, at `tool.check`, and starts python only for a call python has a check for, so no `PreToolUse` entry runs for every tool and no hook stands on `tool.call` | the types of `claude-code`, `tool.check` and the remarks of `tool.run` | `tool.check` is raised when the engine decides whether a tool call may run, after the PreToolUse hooks, and "As at `tool.call`, a hook that may match a tool, even one that only passes `next(e)` on, turns off for that tool what would carry its output past the hook: the move to the background, a served call's live output, Code Mode's wait for a stopped result." |
| Gives a session `phi.py note`, `phi.py done`, `phi.py tree` and `phi.py goal ask` as the tools `mcp__p4-phi__note`, `mcp__p4-phi__done`, `mcp__p4-phi__tree` and `mcp__p4-phi__goal`, which the module declares at a session's start and runs itself once a call is allowed, at `tool.run` or at `tool.call` as "The module on each Claude Code" says, so a session keeps a finding with no shell line | the types of `claude-code`, `$.tool.register` | "Declares a tool the model can call from the next prompt on: the name, description and input schema of `mcp__<plugin>__<name>`" |
| Shows a puppeteer's board, the ledger of ezexe's requests and an orchestrator's ledger of its sessions in a pane beside the chat, which the command `/phi-pane` opens and no session start does. The module reads `board.md`, `asks.md` and `ledger.md` from the session's folder into `$.state` when the command runs and after each look while the pane is open, and the pane draws them from there, each page whole as markdown, or one line a page as the desktop app's widget. The values are declared in `types/index.d.ts`, which `plugin.json` names as `types` | the types of `claude-code`, `$.ui.open`, `RenderViewport` and the `Pane` props | "one the plugin makes on its own waits undrawn below 144 terminal columns", and of the fact that says whether a surface docks a pane, which only a drawing and a command's run carry: "so a pane a plugin opens unasked is a sidebar, not a takeover; absent is unknown" |
| Draws a view named Progress above those pages: each session of the tree with its goal as asked for, set, met, failed or cleared, its steps with the one in progress, and the plan it works with the loop's round and its sections. `phi.py progress` writes the tree into `progress.json` in the session's folder from `session.json`, `plan.json`, `upkeep.json`, `team.json` and the plan file of each session, the module runs it when the command runs, after this session's own task-list call, and whenever one of those files changed, which it checks once a second while the pane is open | `plugins/mods/interface.md`, "Redraw when your data changes" | "writing the value redraws the sites that read it" |

The pane's pages are read anew after each look while the pane is open, and its Progress view follows the records inside a turn, with no look between.
Once a second the module lists each session's folder and compares the times and sizes of `session.json`, `plan.json`, `log.jsonl`, `turns.jsonl`, `upkeep.json` and `team.json`, and of each plan file.
A tick that finds none changed starts no process, and a change costs one run of `phi.py progress`, so an open pane over working sessions can cost one run a second, since each hook of a session grows its `log.jsonl`.
A pane that holds no tree yet, as for a session whose folder is not made, asks again every ten seconds.

The pane's first page, Workers, holds one block for each `claude -p` worker this session started, read from the stream-json log `log-<name>.jsonl` in its node by `scripts/workerlog.py`: an error such as a credit refusal first and in bold, then its name and task, its turn and the tool it is running, its cost and turns, its goal's state, its latest text, and its end, `done` or `failed`, once its `result` row arrives, with links to its log and report.
`phi.py progress` writes the page as `workers.md` beside `progress.json` and lists each log among the files the module watches, so the page follows a worker while its log grows. A worker's `goal` line reads `set` while it runs, `ended` where its log's last JSON row is a `result` that is no error, and `cleared` where that result is an error: a `claude -p` log holds no row that marks a goal met or cleared, and its final `result` row comes once the goal's loop has ended (`goal.md`, "Setting a goal with `-p` runs the loop to completion in a single invocation"). The pane only reads: it changes no log and no node.
See more: https://code.claude.com/docs/en/headless.md

`phi.py tree` and the tool `mcp__p4-phi__tree` print each session as `- <address> <level> "<title>" `<id>`: <state>, <n> turns`, and under it one line `- <kind> <name>: <state>` for each leaf: a subagent, from the agent tasks of its `plan.json`, a teammate, from its `team.json`, and a terminal session, from each node whose `node.json` names the session as its starter with the kind `worker`, which `phi.py draft --start` and `coworkers --land` claim, with the node's address, `reported` for a worker whose report file is in its node and else `started`. A session is a puppeteer where it is a session nobody started that started a session, and an orchestrator otherwise; a session whose parent has no record in the store is a top session. A session's address is that of its node. A session another session started, and each terminal worker, is given a node by `relay.claim`: a folder `phi/tree/<parent id>/<id>/` of the root store, nested by parent (a node whose parent is no node sits at `phi/tree/<id>`), with its `node.json` naming its id, kind, starter, place and time, and every file the node has in it, so a session's folder is its node's folder and a worker's brief, start, resume, settings, log and report are in its own. That is one folder for each node under the root store and no `.claude/p4` inside a `.claude/p4`, which ezexe asked for on 2026-11-24 in place of ezexe/phi's `nested-store.md`. A top session is `1` and a node has its parent node's address (`1` where its parent is no node) with one `0` more for each node of that parent made before it and then a `1` (`101`, `1001`, `10101`), by the rule of ezexe/phi's `tree.py`, which `node.py` holds again, from the `place` in its `node.json`; one longer than 32 characters prints as `1/` and its places. A store made before p4-phi 0.11.172 held each node in a store of its own, `.claude/p4` or `.claude/<i>/.claude/p4` under its starter's: `relay.migrate_nested` moves each into `phi/tree` once, at the first read of the store, and removes the emptied `.claude` folders, and no other code reads the old layout. A top session, a session whose folder was made before nodes, and one whose folder a hook that failed before `ensure_session` made, stay flat in `phi/sessions` at `1`; a reparented session keeps its node. Every session still works in the checkout, and its node is found from its id, never from its folder: a session started inside a nested folder would wait at Claude Code's trust question for every new folder. `phi.py node [sessionId]` prints one session's record as JSON.
A session's plan file is the first its own Write or Edit wrote directly in the store's `temportal/plan-planner`, kept on `session.json` as `planFile` while that file is there, and a worker's is the plan its brief names.
A goal ezexe typed shows where the store's `phi.json` turns `goal` on, since only then is the session's transcript path kept, and a goal p4-phi set shows in every store.
The loop's round and the findings that held in it are read from the plan's last heading, `## Loop log`, as p4-temportal's skill `plan-planner` shapes it, and a loop that goes on is drawn as its round and its held findings with no bar, since no count of rounds bounds it; a bar is drawn once the loop has ended.
A plan's path and a session's title are drawn as text, since no page documents a link that opens a file or a session from a pane.
A worker's run has p4-phi turned off, so its steps and its goal are not shown, and its state turns to ended at the tree's next change, since no watched file changes when its run ends.
A session that leads an agent team keeps its teammates in `team.json` in its folder, asking `$.agent.list()` when a teammate starts, when one takes a message and when a turn ends, so a state shows at the next of those: a teammate's name, the task its lead gave it, its state and its latest progress summary.
A lead that died leaves its last `team.json`, so its row stays until p4-phi holds that session as closed, and a teammate that ended leaves Claude Code's list within seconds.
A teammate's own steps and the task of the shared task list it works are not shown: the list's folder is documented and its files are not, and no hook event tells a task's claim or its start.
Nothing records which session typed a lead's start line, so a lead no session of the tree started is a row of its own, marked a terminal session, while one of its teammates is not over.
A teammate in a terminal pane of its own that died keeps its last state in Claude Code's list, and a `/resume` of the lead restores no in-process teammate.
An orchestrator's ledger lists each team of the store whose teammates are not all over under `## Agent teams`, with each teammate's name, state and task, read from the same `team.json`.
A team was seen live on Claude Code 2.1.328: a lead started by the start file formed two teammates, with a folder under `~/.claude/teams/` and both in `team.json`.
See more: https://code.claude.com/docs/en/agent-teams.md
See more: https://code.claude.com/docs/en/plugins/mods/interface.md
The module hears the pane close at `ui.close`, which by the types of `claude-code` every close raises with the pane's `id` and an `origin`, `person` for the person's close mark or key and `plugin` for a plugin's `$.ui.close`.
Until p4-phi 0.11.130 a look asked `$.ui.panes` whether the pane was still there, once after each look, and the module lists no pane now.
At an `unload` a pane's own opener is not told, by the same types, and p4-phi's drawing answers for its own faults, so its pane goes that way only with the plugin itself.
Seen in the desktop app on Claude Code 2.1.326, with a probe plugin: a person's click on a placed pane's own close mark raised `ui.close` at a hook of the plugin, by name and by glob, with the origin `person`, and the pane was gone from `$.ui.panes` at the next turn.
Seen in scripted sessions on Claude Code 2.1.326, 2.1.328 and 2.1.330 and in the desktop app, with the same probe: a `$.ui.close` asked for inside an event raised `ui.close` at a hook of the plugin, with the origin `plugin`.
A plugin's own `$.ui.close` asked for outside an event, as from a timer, closed the pane and reached no hook on 2.1.326, 2.1.328 and 2.1.330, and p4-phi's module makes no such call, since it closes no pane.
The watcher keeps one look in flight at most and `phi.watch_s` seconds between two looks.
A session that is no orchestrator pays one check, and its timer's wait then doubles to ten minutes at most.
`phi.usage_of` in `scripts/phi.py` reads `usage.json` back for the python scripts, since a command hook's input holds neither figure.
`P4_PHI_RULES=0` and `rules: false` in `phi.json` leave out the lines on a feedback or user memory that changed.
No hook event tells of a change of the permission mode, so p4-phi keeps whether a session plans at each call of `EnterPlanMode` and `ExitPlanMode`, by a record of its own after each, and reads that ahead of the mode it kept at the last prompt.
A change of the mode by hand inside a turn is seen at the next prompt.
Where Claude Code has the event `tool.offer`, from 2.1.328 on, the hooks module keeps `EnterPlanMode` from the model of a session another session started, unless `phi.plan_mode` is false: `phi.py rules` answers the module with the tools the session's model is not offered, and the module answers the offer of that tool with `isOffered` false under its one glob `tool.*`.
By the types of `claude-code` a hook of that event answers "whether the loop's model is offered the tool, in its tool list and at its call".
`ExitPlanMode` is offered as before, so where ezexe types `/plan` in such a session the plan is still put to ezexe, and in a session ezexe is at, with `phi.plan_mode` false, or with no answer from python, every tool is offered.
On a build with no such event the glob is handed none and every tool is offered.
Seen in a scripted session on Claude Code 2.1.328 and on 2.1.330, with a probe plugin that answered `isOffered` false for `Read` under a glob `tool.*`: the model replied that it has no such tool, while the session's own tool list still held it.
Seen on the app's own records: `phi.py rules` answered `EnterPlanMode` for a session another session started and nothing for the session that started it.
Not seen: `EnterPlanMode` withheld in a session, since a scripted run has no such tool and the desktop app's sessions run Claude Code 2.1.326, which has no such event.
What would settle `ExitPlanMode` with no person in a started session is not built: seen in the desktop app on Claude Code 2.1.326, an allow at `classic.PermissionRequest` with the input handed back as `updatedInput` settled it, and an allow at `tool.check` or at `classic.PreToolUse` did not, but a hook that answers that card would be a part of the set of what p4-phi settles with no approval card, which is ezexe's to say yes to.
The upkeep's check of a short context reads each session's share there, so no session is asked for its usage, and only a session with no measure kept is named for a `get_usage` read.

The module holds a prompt's origin while its `prompt.submit` is in flight and writes it at `classic.UserPromptSubmit`, inside which that prompt's UserPromptSubmit command hooks run, as `{"promptId": <the prompt's prompt_id>, "kind": <kind>}` with what else the kind carries.
In a project whose store has a `p4.json` the record is `.claude/p4/phi/served/start-<CLI session id>/origin.json`, in the folder that holds a launch's text and a subagent's binding, which git ignores and the `layout` hook sweeps at a session's start.
In a project with no store it is `origin.json` in the session's own folder in the tree's store, beside `usage.json`, once a look has answered where that folder is: no prompt waits for python, so a prompt submitted before that keeps no record.
`rows.origin_of` in `scripts/rows.py` returns the record whose `promptId` equals the hook input's `prompt_id`, and `rows.whose` names whose words the prompt is: `composer`, `bridge`, `slack-ping`, and `plugin` with `asUser` are ezexe's own, `peer`, `peer-send-message`, `coordinator` and `projects-relay` are another session's, `plugin` without `asUser` is a plugin's prompt, p4-phi's own upkeep turn among them, `task-notification` is an event, and `scheduled-trigger` is a prompt a schedule fired.
A prompt a schedule fired is no message of ezexe's, whoever stored its words: the types give the kind as "A scheduled task or /loop firing its stored prompt", so it holds no request, is routed nowhere and drafts no start, and the turn it begins counts as one no person began.
Seen in the desktop app on Claude Code 2.1.326, for a one-shot `CronCreate` of a session's own: the module was handed `scheduled-trigger`, and the transcript's row of the prompt reads `promptSource` "system", `turnOrigin` "scheduled" and `wakeupSource` "schedule_wakeup".
Left to the marks before, the sweep's own prompt was routed as a message of ezexe's and drafted a session.
The scripts ask the origin first for the request a message holds, for who began a turn, for a puppeteer's request rows and its usage line, so a typed message of ezexe's that opens with `<` or with a mark is ezexe's own where the origin says `composer`.
For every other kind, and for a prompt with no record, the marks at the head of the text are read: `sdk` is the SDK host's own turn, which the desktop app's unstamped deliveries share with a scripted run's prompt, so a handed-over brief, a `<side-sessions-event>`, a Stop hook's feedback and "This session is being continued" are told by their marks, `unclassified` is what the app's own `[Cross-session delivery notice]` and `[Cross-session idle notice]` are, and no mark tells `auto-continuation`, `channel`, `observer` or `observer-activity` from ezexe's words.
One mark is p4-phi's own: a prompt that opens with the sweep's words, `plans.SWEEP_MARK`, is the sweep a schedule fires, on a build whose module kept no origin for it too.
The origin names no sender, so the sender of a cross-session message is read from the wrapper Claude Code puts around it, by `rows.sender_of`: the `from-session` attribute where the wrapper has one, as on a report a hooks module sent with `$.session.send`, whose `from` is the sender's socket, and `from` otherwise.
A hook of the module at an event whose answer can refuse what was asked, `session.receive`, `prompt.submit`, `classic.UserPromptSubmit`, `agent.spawn`, `classic.SubagentStart`, `tool.check`, `classic.PostToolUse` or `classic.PostToolUseFailure`, lets the event through where it fails.
Seen on Claude Code 2.1.328, in a `claude -p` run of the plugin from a scratch project: the module wrote `{"promptId":"0ab0519e-…","kind":"sdk"}` before the UserPromptSubmit command hooks ran, the debug log has `classic.UserPromptSubmit settled in 532.4ms` inside `prompt.submit settled in 617.4ms`, and the request's `cc_prompt_id` is the record's id.
Seen in the desktop app on 2.1.326: another session's message is `peer` at `prompt.submit`, and a background task's notice is `task-notification`.
Not seen at the event: ezexe's own typing in the desktop app, whose transcript rows carry the origin `human`, which Claude Code 2.1.328 maps to `composer`, or to `bridge` for a Remote Control client.

The module asks python once who started the session, with the question of where its folder is, and sends that session the turn's last message at `turn.complete`, cut to 4,000 characters.
Claude Code raises `turn.complete` once a turn, after its last Stop hook answered, so a turn the Stop hook blocks raises no report.
A turn ezexe stopped sends none.
A turn that Claude Code's own `[Cross-session delivery notice]` began sends none either, since that notice says a message of this session was held, refused or dropped, and a report of it would be held in its turn.
A turn that ends while a subagent or teammate of the session's own is `pending`, `running` or `waiting` by `$.agent.list()` sends none, since the turn that follows that agent's report speaks, and a surface whose list fails or is absent sends the report as before.
A turn that a prompt ezexe typed in the session began, of the kind `composer`, `bridge` or `slack-ping` that `rows.OWN_KINDS` names, sends none, since a session ezexe talks to is ezexe's to follow and tells its starter what it wants told with its own SendMessage.
The desktop app sends the starter its own note of each turn's end of a session it started, so the report is kept for the turns whose end is worth a turn of the starter: one its brief, another session's message, a background event or a plugin's prompt began.
By `cross-session-messaging.md`, "Control inbound messages", a session that bypasses permission prompts holds each message of one that does not, and the other way round, so a worker in another class of permission mode than its starter reaches it only once ezexe approves each message or `crossSessionInbound` is `accept`.
p4-phi still keeps each report for the starter's next message, and names one that the message already holds without repeating it.
It keeps them because a send is only queued: `plugins/mods/api.md` says the call "resolves once the message is queued", and `cross-session-messaging.md` says the receiving session may hold or refuse it and that a message reaches only a running session.
A session's own send is told the same where it matters.
In the desktop app a message to a session whose turn is running waits for that turn to end: the send tool's own text gives "queued" as "waiting behind that session's current work", and its answer then ends with `(delivery: queued; ...)`.
At such an answer the module hands the sender one line beside the result, with no process started: the message waits for that session's turn to end, and where that session waits only on the message and the sender started it, `mcp__ccd_session_mgmt__stop_session` ends that turn and the queued message runs next.
That is the stop tool's own text, "a message already queued in it runs next", and "Usually no prompt when the target is a session this session started".
The line names what the stop costs too: by `plugins/mods/api.md`, "Calls and background work after the user interrupts a turn", calls that start new work in a stopped session "are refused until the user's next input", so until a person types there p4-phi sets no goal in that session and begins no turn of its own in it.
p4-phi calls that tool nowhere, and an answer that says `delivered` is told nothing.
Seen on 2026-11-19 and on 2026-11-22: a worker waited inside its turn for an answer that sat queued behind that wait, fifteen minutes the first time, until its starter stopped the turn.

Where a project turns `phi.upkeep` on, the look also answers upkeep that is due while every started session is idle, and the module starts one turn for it, as "Upkeep of a session tree" below says.
Each such turn counts against `phi.keep_going_max`, the turns the hooks module starts for upkeep in a row, until a turn begins that the module did not start.

The module checks a tool call at `tool.check`, which Claude Code raises after the PreToolUse hooks, and runs `scripts/hook.py lookup-check` only for a call python has a check for, with a PreToolUse hook's input on stdin and 10 seconds at most, so the check starts no shell, and no python for any other call.
Python has no check for a web call. It has one for a message to another session, a session archiving itself and a session's start, for an edit where a running session holds paths, which `phi/.paths/on` in the project's store marks, and for every call of a subagent phi.py marked open with `phi/.agents/<agent id>`.
It has one for a Bash or PowerShell call whose tool and input hold `git` as a word, `push`, `merge` or the program `gh`, whose command starts in the background, whose session that marker names, and for no other shell call: python has no failure model that weighs one.
A `deny` of python's is the verdict `deny`, which the model reads as the call's error, `Permission to use <tool> denied by plugins <names>: <reason>`, where the names are every plugin hooked on `tool.check`, and an `ask` is the verdict `ask`, which Claude Code puts to ezexe and marks with the plugin's name.
Python's words for the model are added beside the call's result by the module's hooks at `classic.PostToolUse` and `classic.PostToolUseFailure`, after the command hooks' own context, and are appended to the reason of a `deny`.
The engine's verdict stands for a call it already refused, for a plugin's `$.tool.check` question about a call nobody made, and where the check fails, as with no python found or at its timeout.
The module hooks no `tool.call`: a subagent may call any tool, and a hook there that may match a tool turns off that tool's move to the background and its live output.
It hooks no function at `classic.PreToolUse` either, whose input holds no agent id, which phi.py's checks of a subagent's call read.
The check does not obey `P4_PHI=0`: phi.py's own checks read the switch themselves.
The `Agent` entry of `PreToolUse` stays a command hook, and so do the entries of `PostToolUse`, `PostToolUseFailure` and `PostToolBatch` that record a call.
After a call that worked, the call waits on a shell only for a tool whose record can answer, which the one matcher of `PostToolUse` names: `Bash`, `PowerShell`, `Write`, `Edit`, `TaskStop`, `mcp__ccd_turn__update_plan` and `mcp__ccd_turn__wrap_up`, with the entry `lookup-record`.
A call of any other tool starts no process of its own once it ran, so nothing stands between the call and its result.
The tie of a memory to the issue a call filed is made by one async entry of `PostToolBatch`, `lookup-batch`, which by `hooks.md`, "PostToolBatch", "fires exactly once with the full batch", so a batch of parallel calls starts one process.
Until p4-phi 0.11.116 each call had an async `PostToolUse` entry of its own, one process a call.
Seen on Claude Code 2.1.328 and 2.1.330 in a scripted run: the event came once a batch, for a batch of one call too and for a subagent's batch with its `agent_id`, and after the `PostToolUse` and `PostToolUseFailure` entries of its calls had answered.
A call of `tool_calls` carries its tool, its input, its id and its response, and a call that failed stood there with its error's text as the response and nothing that marks it.
So the hooks module, which hears each failed call at `classic.PostToolUseFailure`, names the failed calls of a batch by their ids under `p4_failed` in the input of the `PostToolBatch` command hooks, and the batch's entry leaves those to their own entry.
Where no module loads, a row is still written once by its id, so the row the `PostToolUseFailure` entry wrote stays as it is.
A call's response in a batch is what the model reads, a string or a list of content blocks, where `PostToolUse` hands the tool's own object, so a row's text is the model's text.
A call that failed has the `lookup-record` entry of `PostToolUseFailure` whatever its tool.
These stay command hooks where the hooks module loads too: a function hook at `classic.PostToolUse` runs above the command hooks and cannot keep its own plugin's entry out, since Claude Code has a module's `plugin.register` judged by the modules admitted before it and never by itself, so a function that made the record would run beside the shell that makes it.
A call a plugin's hooks module makes itself, with `$.tool.call` or `$.session.send`, runs those entries too, under an id that begins `toolu_plugin_`: the shell ends at once for such an id, and no record of `phi.py` is kept of it, since no model reads its result.
Seen on Claude Code 2.1.328, in a `claude -p` run of the plugin beside a probe mod from a scratch project: no shell started before any of four Bash calls, `tool.check` settled in 44.5 ms and 28.2 ms for two plain commands with no python started and in 523.3 ms for `git status`, where `hook.py lookup-check` ran, a `tool.check` hook's `deny` reached the model as `Permission to use Bash denied by plugins p4-four-probe, p4-phi, cc-plugin-privacy: <reason>`, and context a function hook added at `classic.PostToolUse` reached the model beside the result.
Seen in the desktop app on 2.1.326: a function hook at `classic.PreToolUse` was handed the tool, the call's id and the tool's arguments and no agent id, and in a `claude -p` run a subagent's call carried `agentId` at `tool.check` and none at `classic.PreToolUse`.

Unless a store's `phi.json` sets `goal` false, a worker gets Claude Code's own goal.
The line `Done looks like:` of its brief is the goal's condition, and the module sets it once the worker's first turn has ended, by running `/goal <condition>` with `$.command.run`.
Where the brief asks for changes and `phi.goal_review` is on, as it is by default, the condition also asks for a review of the change by a reader that has not seen the conversation: the skill `code-review` at the level `low` and without `--fix` for a change to code, and the agent `p4-phi:check` for anything else.
Each finding is mended or answered with the reason it is no fault, one second review reads a mended change, and there is no third, since by `best-practices.md` "A reviewer that's asked to find problems will always find something".
Seen in scripted runs of Claude Code 2.1.328 whose whole prompt was `/goal`: with those words the goal's check judged the goal met at its first pass after two reviews, and with words that asked for no unmended "confirmed" finding and capped the rounds at two, the check held out for a review that came back clean and the run ended with the goal unmet.
`$.command.run` queues the command until the session is idle, so it waits through a turn that begins at once, and a stop of that turn drops it: `plugins/mods/api.md`, "Work your mod started before the interruption", gives the call as rejected with `the command was removed from the queue before it ran`, and as refused from then until the session's next input.
So a condition that was answered and is not set is answered again, to the look after a later turn's end and to three looks in all, and never while the module's command has not answered.
A command a stop took counts as none of the three.
One the stop dropped is answered again after a later turn's end, and one Claude Code refused with `the session was stopped and nobody has sent input since` waits for the end of a turn a person's own words began, which the prompt's origin and the opening of its text tell.
Seen in the desktop app on Claude Code 2.1.326, after a starter ended a worker's turn with `mcp__ccd_session_mgmt__stop_session`: the starter's own message began a turn there and the command was refused still, so another session's message is not that input.
A person's own message there lifted the refusal, seen once: the command of the look at the end of the turn it began set the goal.
The goal and the ask on a session's record are the goal commands' alone to change, so a hook that read the record before one of them ran saves over neither.
The module tells `phi.py` what a command that set no goal said, and `phi.py goal` prints it with how many of the three looks count against the condition.
A goal the transcript's own goal row shows as set is marked set with no word from the module, so no second command starts a second turn on it.
The condition of a session another session started ends with sentences p4-phi adds: that the condition is judged by its own words and no part of it waits on a message from another session, the id of the session that started it, and that one more way a part is met, never a requirement, is a message from that session in the conversation that says that session does that part itself or takes that part or the whole work as done.
The evaluator "judges your condition against what Claude has surfaced in the conversation", by `goal.md`, so a brief's line cannot follow a later change of orders unless the condition says such a message counts.
Seen in the desktop app on 2026-11-19, on Claude Code 2.1.326, without those sentences: a worker whose line named a start and a push that its starter then made itself was sent back nine times at the end of every turn, until its starter stopped the turn.
Seen there on 2026-11-23, with those sentences worded as a rule, "counts as met once a message from that session": the evaluator took the starter's message as required and answered a planner that had sent its report "only the starter's acceptance is missing" at three turn ends, so the sentences now say first that nothing waits on such a message.
No other route sets a goal with nobody at the prompt: `goal.md` names the typed command alone, `SetGoal` is no tool of a session, a brief that begins with `/goal` runs no command since the app writes a started session's first message itself, and a `/goal` in another session's message arrives as text.
The evaluator "does not call tools, so it can only judge what Claude has already surfaced in the conversation", by `goal.md`, so the checks a script makes stay in the Stop hook: the regression test of a worker's issue, the commits on the default branch and the open issue.
Claude Code writes a goal's verdict to the transcript after the Stop hooks have answered, so the look that follows a turn's end reads it: a goal met marks the turn done with the evaluator's reason, and a goal met, judged impossible or cleared is over.
With `goal` false no worker is given a goal, and `phi.py goal` prints how a session's goal stands.
Any session may also ask for a goal of its own, one no session started too, with the condition it states: the tool `mcp__p4-phi__goal`, or `phi.py goal ask`, keeps the condition, the look at that turn's end answers it, and the module sets it by the same `/goal <condition>`.
That ask needs no `goal` in `phi.json`, since the key is for the goal a worker is given unasked, and it takes the place of a goal the session has, as `goal.md` says of a second `/goal`.
A condition under 12 characters is refused, so no word that clears a goal is ever sent as one.
The page `docs/plugin-development.html` holds what the live probes behind this showed.

The module declares four tools with `$.tool.register`, at a session's start and at each reload of the module: `mcp__p4-phi__note`, `mcp__p4-phi__done`, `mcp__p4-phi__tree` and `mcp__p4-phi__goal`.
`note` requires `claim` and `source` and takes `kind`, `done` requires `text`, `tree` takes nothing, and `goal` requires `condition`.
`note` and `done` are in a session's tool list from its start, and `tree` and `goal` wait behind ToolSearch, as an MCP server's tool does, where a session loads each before its first call.
One hook of the module serves each call once Claude Code has allowed it: it runs `phi.py note`, `phi.py done`, `phi.py tree` or `phi.py goal ask` through `$.process.run`, for this session, in the session's working folder, with the python the runners proved and 30 seconds at most.
The words of a call come after `--`, so a finding that opens with a dash is still the finding.
What the command prints is the tool's result, and what it says on a failure is the call's error: `done` with a text shorter than eight characters answers `phi: say what was run and what it showed`.
A hook that fails answers the call's error too, since nothing runs beneath it.
The four commands still run from a shell, which is how a session whose Claude Code loads no hooks module runs them, and how a call for another session or store goes, since no tool takes `--session` or `--p4`.
`P4_PHI=0` declares no tool.

The module on each Claude Code.
The lowest build the module was seen to load on is 2.1.311.
Seen in a scripted `claude -p` run of a development copy on 2.1.311 and on 2.1.322: the debug log holds `hooks module p4-phi@inline loaded` with its events, the first look, the rules and the prompt's origin ran, and the run answered.
On both, `claude plugin validate --strict` passes and `claude plugin test` passes all 107 cases, as on 2.1.326, 2.1.328 and 2.1.330.
Until p4-phi 0.11.108 both older builds refused the module whole, since it named the event `tool.run`, which is in the API types from 2.1.326 on, and it called `$.session.info`, which those builds lack.
The four tools are declared on Claude Code 2.1.326 and later, read by `$.session.version`, and on an older build none is declared, where nothing was seen to serve one once its call is allowed: a session there runs the four commands from a shell.
No source can name `tool.run` and load on the older builds, so the hook that serves the tools stands on the glob `tool.*` under the four names and reads `next.event`.
On 2.1.326 to 2.1.328 that glob is handed `tool.run`, and the command runs there.
On 2.1.330 no glob is handed `tool.run`, `tool.*` and `*` alike: the allowed call comes to its run, finds no hook, and Claude Code answers "p4-phi registered the tool note but no hook answered this call", which comes back up to `tool.call`, where the module runs the command in its place.
A call the permission check refused comes back with its refusal and goes up as it came, so the check stands on every build.
This rests on the words of that answer: a build that words it another way answers a call with its own error and runs no command, which fails closed.
Tried and refused by the builds: a hook that names `tool.run` inside a `try`, a second file under `modules` in `hooks.json`, and an event name that is no string literal.
A python child of the module is started with the variables `$.process.hookEnv` gives, on Claude Code 2.1.326 and later, which are the ones a command hook of the session gets.
So in a session whose folder is a git worktree, where a command hook's `CLAUDE_PROJECT_DIR` is the main checkout's root by `worktrees.md`, "What worktrees share with the main checkout", the module's scripts read and write the main checkout's store as the hooks do, and the files the module keeps for python land there.
Until p4-phi 0.11.113 the module named the session's own folder as the project, so in such a session its scripts kept a second store in the worktree.
The input of the check before a call still carries the session's own folder as `cwd`, which is the worktree.
On 2.1.311 and 2.1.322, which have no such method, the module names the session's id and its folder as before.
p4-phi's module hands the SessionStart command hooks no settings, and p4-phi's `hooks.json` has no ConfigChange entry and no `watch` entry: p4-temportal's module hands the settings as `p4_settings`, and its `hooks.json` runs the settings watch at a ConfigChange and at a start. See more: https://code.claude.com/docs/en/hooks.md
The check before a tool call hands python the transcript's path from `$.session.info`, and none on a build with no such method, where a session's brief is then read from the task p4-phi kept.

p4-phi asks the keeper for no allow rule for the tools until the set of cards below is in force, so in a permission mode that asks, Claude Code asks about a tool's first call as it does for any MCP tool.
Seen on Claude Code 2.1.328, in a `claude -p` run of the plugin from a scratch project, told to use no shell command: `mcp__p4-phi__note` and `mcp__p4-phi__done` were in the model's tool list from the start and `mcp__p4-phi__tree` was loaded with ToolSearch, the note tool answered `kept` and `notes.jsonl` held the claim, which opened with a dash, with its source and kind, the done tool, given the text `ok`, answered the error `phi: say what was run and what it showed`, and the tree tool printed the session.
Seen in the desktop app on 2.1.326: a probe mod's registered tool was listed behind ToolSearch, and a `tool.run` hook served it.

Without a data folder, as when a test runs a hook, the proved python is kept in the plugin's own folder.

A worker starts with the model and the effort of its step's role in p4-skillex's skill `sub-agentic`, and `phi.child_levels` in `p4.json` sets them for each kind of step.
The start tool takes `model` as a model id, "Same family or cheaper than yours; anything higher is ignored", and `effort` "at or below yours", and inherits each it is not given.
These are the defaults:

| Kind of step | Role | Model | Effort |
| :- | :- | :- | :- |
| `static`: docs pages, a rename, a version bump and other mechanical work that names no code | integrator | `claude-sonnet-5-5` | `high` |
| `build`: every other step, such as a change to behaviour or anything that names code | writer | `claude-opus-5-5` | `medium` |
| `design`: a design or a decision with its sources | writer | `claude-opus-5-5` | `medium` |
| `plan`: a brief that says its session starts in plan mode, and a step that plans | planner | `claude-fable-5-2` | `high` |
| `review`: a review, an audit or a check of another's work | cross-check | `claude-sonnet-5-5` | `high` |
| `top`: a brief that says its session is an orchestrator under the session that started it | orchestrator | the parent session's own | the parent session's own |

Each model starts at the effort `choosing-a-model.md` gives it by default: "On Claude Opus 5.5 and Claude Haiku 5.5, the default is `medium`", and `high` on Sonnet 5.5 and Fable 5.2.
The skill `sub-agentic`, "Model and effort", says how the levels follow, each row from `choosing-a-model.md` or the models overview.
A terminal planner, started by `draft --start` or by `coworkers --plan-sections`, starts on the kind `plan`: `coworker.planner_level` gives it `--model claude-fable-5-2 --effort high`, and a `Model:` or `Effort:` line of its brief wins over either.
A terminal start's `--effort` sets "the effort level for the current session" (cli-reference.md), so no terminal worker or planner is held to its starter's effort; only a desktop start by the start tool is.
A terminal worker that lands, and the lead of a team, start on the kind `static`, `coworker.level`.

No start is named above the effort of the session that makes it.
p4-phi reads that session's level from the hook input's `effort.level`, or from `CLAUDE_EFFORT`, keeps the last level seen on the session's record, and holds each start's `effort` to it.
The level is Claude Code's own: `hooks.md`, "Common input fields", calls `effort` an "Object whose `level` is the effort level setting when the hook runs" and says "`$CLAUDE_EFFORT` holds the same level."
The limit is the app's and no docs page states it: a started session's effort is at most its starter's, which p4-temportal's `hooks/claude_code_limits.json` logs.

p4-phi has no setting for a subagent's model or effort, since Claude Code sets both.
`sub-agents.md`, "Choose a model", gives the order of the sources: "The per-invocation `model` parameter, which Claude can pass when it starts the subagent", then "The `model` field in the subagent's definition, including `inherit`", then "The `CLAUDE_CODE_SUBAGENT_MODEL` environment variable", then "The main conversation's model, or the spawning subagent's model for a nested subagent".

| Subagent | What sets its model and effort | How a project or ezexe sets another |
| :- | :- | :- |
| `p4-phi:finder`, the plugin's own | `model: haiku` and `effort: medium` in `agents/finder.md` | A `model` or an `effort` on the Agent call |
| `p4-phi:writer` and `p4-phi:integrator`, the plugin's own | `model: opus` with `effort: medium` and `model: sonnet` with `effort: high`, in their files | A `model` or an `effort` on the Agent call |
| `p4-phi:check`, the plugin's own | `model: sonnet` and `effort: high` in `agents/check.md` | A `model` or an `effort` on the Agent call: "The parameter overrides the `effort` field", and for the effort "The `CLAUDE_CODE_EFFORT_LEVEL` environment variable takes precedence over both." |
| Every subagent | One model under `env` of a settings file: "set `CLAUDE_CODE_SUBAGENT_MODEL` to that model and `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` to `1`" | "While `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` is on, Claude Code ignores the `model` field in subagent definitions, and Claude can't pass a model when it starts a subagent." |

### The round for what a subagent wrote

What a subagent wrote is read once before it counts, by `p4-phi:check` or, for a code change, by the skill `code-review` without `--fix`, and what the read finds goes back to the same agent with `SendMessage`, which continues it with its context.
A finding is mended or answered with the reason it is no fault, one second read follows a mend, and there is no third.
The skill `sub-agentic` holds it under "The one read".
A subagent cannot run the round itself, since `sub-agents.md`, "Available tools", takes `ScheduleWakeup` from every subagent, so the session that started it does.
A worker's own goal asks for the same round on its own change where `phi.goal_review` is on.

### A team in a terminal session

Agent teams run in the terminal `claude` command and not in the desktop app, so a desktop session that wants one starts a terminal session to lead it, from the app's Terminal panel, and talks to that lead by message.
The skill's section "A team in a terminal session" gives the start file the session writes, the one line it types and their conditions: the project's root as the folder, the starting session's own permission mode, and two screens that are ezexe's to answer once.
The start file clears the variables a desktop session's shell hands down, as a terminal worker's start script does, so the lead is a session of its own in p4-phi's records.
The skill `sub-agentic` says under "The vehicle" when a question goes to a team and when one `p4-phi:check` stays the reader, and under "A plan's delegations" who reads a plan's rounds.
A plan is read by groups of its sections, by the planner's own agent team where its draft's `Runner:` line says `interactive`: the planner is a terminal worker that `phi.py draft --start <draft id>` starts in plan mode, for a draft whose brief says its session starts in plan mode, with the team variable set, in the checkout with no worktree, and it forms its three reading teammates in its own session.
Where it says `print`, the planner is headless: it runs as `claude -p` in `bypassPermissions`, writes the plan into the plan-planner file `draft --start` names, reads it in rounds with three read-only subagents named fences, sources and checks, each on Sonnet at high, since agent teams do not form under `-p`, edits nothing else, calls no `ExitPlanMode`, writes its report and ends, and the starting session puts the plan to ezexe and lands it with `phi.py coworkers "<plan>" --checkout "<checkout>" --land` on approval.
`--background`, on `draft --start` and on `coworkers --land` and `--plan-sections`, starts each `-p` worker as a detached process, not in a tab, and prints its log's path; a session uses it where every Terminal tab is held and `mcp__terminal__open_terminal_tab` is refused. An interactive worker is never started so: it is named as needing a tab. `coworkers "<plan>" --land --rerun <n>` withdraws the run of section `n` where that run has a report and the plan holds no `Evidence:` for the section, and the next `--land` starts it again.
See more: https://code.claude.com/docs/en/agent-teams.md `phi.py coworkers <plan file>` puts the plan's runs into groups of five fences and prints them, the groups a team reads in rounds; landing never packs runs into groups. `phi.py sections <plan file> --lint` prints what the three readers check in a plan written as pieces, two sections no `Depends on:` orders that write one file, a file named that another section writes with no `Depends on:` either way, and a section with no check.
A terminal worker starts with p4-phi, p4-temportal and p4-skillex off, and a planner with p4-temportal on for its skill `plan-planner` and p4-skillex on for the skills that skill cites, by the settings file the command writes into its node, which also lists in `claudeMdExcludes` each `CLAUDE.local.md` above the checkout that imports the store, since Claude Code otherwise asks about that external import and starts nothing: p4-phi hands it nothing at its start, the first lead started this way ran with p4-phi and p4-temportal off and got no store, and what Claude Code itself loads in it was not seen. Once ezexe approved the plan its sections are landed by a terminal worker, which `phi.py coworkers <plan file> --land` gives a node and writes a start file and a brief into, and prints the terminal call of. The worker starts in `bypassPermissions` mode whatever its starter's mode and runs in the checkout with no worktree, no team and no `--add-dir`, reaching its node's files by their whole paths, its first prompt is its `/goal`, it commits in the one checkout only by `phi.py commit -m <message> -- <path> ...`, which takes just the paths it is given by `git commit --only` and waits for git's `index.lock`, and it writes one report file in its node, which `--wait --report <file>` waits for, written after the wait began. A second start of one name writes nothing and names the node. A section that holds its `Evidence:` is left out. Sections that share a file are one worker's run, and a `Depends on:` joins none: it puts the later run in a later wave, so every run whose needs are met starts at once. A run is `landed` where each of its sections holds its `Evidence:`, `done` where its worker's report is in its node, `ended` where its log ended on a final result with no report, `running`, `ready` or `waiting`, and it keeps its name from wave to wave. Each ready run takes a slot of a pool, and both pools fill at the same time: `worker_slots` of `phi.json`, `{"api": 4, "max": 2}` unless set, less the workers running on each (a start row with no outcome, no report and no final result, for two hours at most), and none on a low pool; with `worker_api_budget_usd` set, the API credit has no more slots than what is left buys at the mean landing cost. A `print` run takes an API-credit slot while one is free, else a Max-plan slot, still as `-p` with its profile off; an `interactive` or `team` run takes only a Max-plan slot; a section's `Runner:` (`print api`, `print max`, `interactive`, `team`), a session's `workerProfile` and `phi.json`'s `worker_profile` keep their pool and wait for a slot of it. With both pools low there are no slots and `worker_settings`' answer stands. A run with no slot is printed as waiting for one, and the next `--land` starts it. Each start prints the `mcp__terminal__open_terminal_tab` call that opens the worker's tab and shows the panel, then the `mcp__terminal__run_in_terminal` call that types its start line into that tab by its `tab_id`, since `run_in_terminal` alone adds a tab without opening the panel. A tab stays open once its worker or lead is through, whether it ran interactive or `-p`: no session closes it unless ezexe asks. `--wait --report` takes the reports of a wave and returns at the first that is through, so the next wave starts as soon as one worker finishes, not the last.

A plan closes only through `phi.py plan close <plan file> --checkout <repo>`, which needs no store. It refuses, exiting 2 and printing each reason, unless every section with a `Files:` line holds its `Evidence:`, the plan's `## Audit` holds an `Audited: <date>: <base>..<head>, code-review and p4-phi:check` line whose head contains each Evidence commit, no `- Finding:` line is `open`, and each `fixed, <sha>` commit exists and is an ancestor of the checkout's HEAD; `- Finding: none` is a clean audit, and `answered, <reason>` a finding that is no fault. It then writes line 2 as `STATUS: COMPLETED <date>: <n> sections; audit <base>..<head>: <k> findings, <f> fixed, <a> answered` and moves the plan into `plan-planner/complete/` under its title's name, numbered where that name is taken, and stamps it with a row of its name and the sha256 of the bytes written in `complete/.closed.jsonl`. The p4-temportal retention sweep moves any plan of `complete/` that has no stamp of its name back into `plan-planner/`, with its `STATUS: COMPLETED` line taken out and an `Unclosed:` line on line 2, and stamps what `complete/` holds on its first sweep; the guard is the first check and the stamp the record. The `plan-guard` PreToolUse check denies every other way in, an edit of a path under `plan-planner/complete/` and a shell command that names the folder and is not a `phi.py plan close` line; a read-only shell line may name `complete/`, and `run_in_terminal` lines are guarded too. The hooks module routes each such call to it. Where every run of a plan is landed, `coworkers --land` prints the audit step: `code-review` on the plan's merged range, one `p4-phi:check` that has not seen the conversation, the fixes as `-p` workers, then `phi.py plan close`.
The same teammates read every round of their group, so a later round reads only what the mends changed.
See more: https://code.claude.com/docs/en/worktrees.md
A teammate was seen with no tool that fetches a page, so the lead reads each live page through one `web-fetch` subagent.
The start file's last line names the lead's model and effort, Sonnet at high, Sonnet's own default, and a teammate on the lead's model inherits its effort: the teams seen live ran under a lead on the terminal's own model, Fable 5.2, with no effort recorded for a teammate, and a lead on Sonnet was not seen.
`phi.py spend <session>` prints what a session and each teammate and subagent under it spent, from the transcripts Claude Code keeps: a teammate's finish notice held no token count, and on Claude Code 2.1.328 each teammate's transcript was beside its lead's, in the folder `subagents` under the lead's session id, with a `.meta.json` that names it.
A terminal session has no record in the store, so `phi.py spend <name>` reads it by the transcripts of the session id its node keeps.
The read of one plan on 2026-11-23 by three Sonnet teammates and one page subagent, one round, took 140 API calls, 18,613,450 tokens in, 17,759,246 of them read from the cache, and 125,587 tokens out.
See more: https://code.claude.com/docs/en/costs.md
p4-phi writes `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` into no settings file, since every session of the project reads that file, and the start files of `print` workers no longer set it either, since `-p` spawns no teammate.

## The readings of an unclear message

A message that leaves two or more distinct readings open gets no start draft, since one draft would have to guess between them.
Routing writes the readings, and p4-phi hands the session one line that names the workflow the plugin ships in `workflows/readings.js`, which runs as `/p4-phi:readings`.
The session passes it `args`: `{"words": "<the message, whole>", "readings": ["<a reading>", "<another reading>"]}`.
Claude Code runs the script: one agent for each of up to four readings, none of which changes a file, each with a result schema, and their results compared in the script.
p4-phi starts no session for a reading, keeps no group of readings and merges nothing itself.

| The run returns | What the session does |
| :- | :- |
| `collapsed`, with the `result` the readings came to | Carries the result on as the answer, and puts no question to ezexe |
| `forked`, with one `question`, an option for each reading and a `default` | Puts that one question to ezexe with `AskUserQuestion`, then starts the chosen reading as an ordinary child session, with the call `phi.py draft "<the chosen reading>"` prints |
| `lost` | Runs the readings again if the answer is still wanted, since no agent gave a result |

What the workflow lacks, each by the page that says so:

- A run takes no input from a person, by `workflows.md`, "Behavior and limits", and a subagent has no `AskUserQuestion`, by `sub-agents.md`, "Available tools". A reading that cannot go on without ezexe returns its question in the field `question`, and the session asks once after the run.
- A hook cannot start a run. The session makes the `Workflow` call, and outside bypass permissions the app shows its approval card until ezexe picks Always, by `workflows.md`, "Approve the plan before it runs".
- A reading is an agent and no session, so it has no row in the sidebar or the ledger and no issue. The chosen reading goes on as a session for that reason, and that session does the writing in the one checkout.

Seen in a desktop session on Claude Code 2.1.326, in a scratch project that loaded a copy of p4-phi at 7669deb with the workflow added:

- The session listed `p4-phi:readings` among its skills and ran it by the `Workflow` tool with that `name`, and the `args` reached the script as an object.
- `SubagentStart` and `SubagentStop` fired for each agent of the run, with `agent_type` `workflow-subagent`. p4-phi bound each agent to the session's step in progress and closed it at its stop.
- No `PreToolUse` of the Agent tool comes before such an agent, so p4-phi hands it no lines at its start.

## Upkeep of a session tree

A session that started others keeps them by itself unless the project turns `phi.upkeep` off, and with it off everything stays as the other sections say.
`phi.py upkeep on` and `phi.py upkeep off` set it in the store's `p4.json` and write what p4-phi asks the keeper for, they do not run the keeper, and `phi.py upkeep` prints what is due.
With it on, beside every message such a session gets, p4-phi hands the acts that are due for the sessions it started, and the setting is ezexe's standing word for each, so none waits on ezexe.

- Archive: a started session that is finished, with no open step and its last report handed, and whose commits are all on its repository's default branch on the remote, is taken through a closing ceremony, one act at a time, and then named by its whole title with the call `mcp__ccd_session_mgmt__archive_session` and its `session_id`. The ceremony is the plan it wrote moved into `complete` with its STATUS line, one closing message the starter sends it, which has the session stop every background task, watch and subscription it started and say what was still running, and its row of unfinished work settled in the ledger. No rule of p4 asks for a card before the call, since the plan in `complete` is the record ezexe goes back to. A background task that still runs after the answer brings one second closing message, and after that ezexe is told once and no archive is handed. A session that does not answer is archived where its last turn's end listed no background task. An archive the app answers with "was not archived" is taken as a session still busy: the app's words are passed on to ezexe as they stand, the call is handed once more after the session has been idle for two minutes, and after a second refusal ezexe is told once. Seen on 2026-11-23: each refusal fell while the session's own records showed a turn open or a background task running, and the same call went through minutes later. A session that made no commit of its own has nothing to land, so it is named only while nobody but its starter drives it: not after a turn that another live session's message began, nor after one the prompt of a plugin other than p4-phi began. One whose work is not landed gets the landing line first. That line and the push line follow the repository's own test workflow: where a workflow under `.github/workflows/` runs its tests on every push to the default branch, the checks the task named and the test files of the touched paths run before the push, and that workflow's run on the pushed commit is read after it with `gh run watch <run id> --exit-status` and kept by a note that says the workflow was green at that hash. Where the repository holds no such workflow, the full suite runs once on the commit being pushed, since a local run is then the only run.
- Follow-through: what a finished worker's report lists as found and not fixed, or as left, is kept as open items in `upkeep.json` in the orchestrator's folder. Each goes back to that worker by message while it is live and its context is short, and otherwise to a successor, and it closes only on a commit on the default branch that names it, on a note that says why it is left, or on ezexe's word. Every open item is listed at every turn.
- Steps that wait: a step kept with the session it waits on is handed as due once that session's work is on the default branch.
- Steps that fall due when no session is open: a step that waits on a time, and not on a session, is kept by `upkeep wait "<the step>" --at "<when>"`, which prints the scheduled run of Claude Code that fits it with the prompt written, and p4-phi makes none, since making one starts sessions later and is ezexe's. A step that needs only the repository gets `/schedule <when>, <prompt>` on a line of its own, for ezexe to type: a cloud scheduled task, which works in a fresh clone with this machine on or off, and whose own flow asks ezexe for the repository and confirms the time. With `--local`, a step that needs the project's local store, which no clone holds, gets a Desktop scheduled task's instructions: the session puts it to ezexe once and, on ezexe's yes alone, makes it with `mcp__scheduled-tasks__create_scheduled_task`, or ezexe makes it under Scheduled, New task. Such a wait is handed as due by no line, `upkeep` lists it until `upkeep close` closes it, and `/loop` is no answer to it, since a loop needs an open session.
- The sweep's wake-ups: what brings a session back to the sessions it has out is an event wherever Claude Code has one, and p4-phi hands no `/loop`. A session the desktop app started is told of by the app's own note of its turn end.
- The sweep's schedule: for what no event tells, a session that stalls with no turn's end, a session with any session out and no schedule kept is handed one line, once: read the tasks with `CronList`, and where none holds the sweep's words, call `CronCreate` with the expression `upkeep.CRON`, each half hour off the marks 0 and 30, `recurring` true and the words `upkeep.SWEEP`, which no session writes by hand. Each sweep reads the live sessions, sends on one that stopped with work left and verifies one that reports done. A session a puppeteer controls and did not start counts as out while it is inside a turn: the app's note of a turn's end and the report a session's hooks module sends both go to the session that started it, and no idle notice can be asked of a session the app runs, so the schedule is what brings its puppeteer back. Once no session is live the session is handed, once, the end: `CronList`, and `CronDelete` with the id of the task that holds those words, which the line gives where the session's own `CronCreate` call answered with one.
- Leftovers on disk: after an archive, a clean worktree and its merged branch are named for removal by `git worktree remove` with no force and `git branch -d`, never `-D`, and so is the worktree of a subagent whose branch is merged. Anything dirty or unmerged is named to ezexe once and left, and so is a worktree that holds another checkout or a link, while one a live session still works in is passed over until that session is archived.

What the app and Claude Code already do is configured or called, and p4-phi builds only the rest:

- The archive is the app's tool, and https://code.claude.com/docs/en/desktop.md, "Work across sessions", says "You get an approval card before Claude archives a session, except in Auto mode and Bypass permissions mode". So p4-phi archives nothing: it names the call, and p4-phi asks the keeper for no ask rule on the tool, with the setting on or off, and p4-temportal's keeper takes its own entry out.
- The app removes the worktree it made for a session at its archive, and Claude Code removes a subagent's worktree that holds no changes and sweeps the others once they are older than `cleanupPeriodDays`, by https://code.claude.com/docs/en/worktrees.md, "Clean up subagent and background-session worktrees". p4-phi names what neither removes: the merged branch, a worktree a session made itself with `git worktree add`, and a merged subagent worktree before that sweep.
- A message between sessions is `SendMessage`, and a new session is the app's start tool or its card, so p4-phi sends and starts nothing for an item or a step: it names the call.
- The scheduled runs are Claude Code's own: https://code.claude.com/docs/en/scheduled-tasks.md, "Compare scheduling options", gives a cloud scheduled task "No (fresh clone)" for access to local files and no need of the machine or of an open session, a Desktop scheduled task the machine's files and no need of an open session, and `/loop` the need of one, and says "Use cloud tasks for work that should run reliably without your machine. Use Desktop tasks when you need access to local files and tools." https://code.claude.com/docs/en/routines.md says "Run `/schedule` in any session to create a scheduled task conversationally. You can also pass a description directly", and https://code.claude.com/docs/en/desktop-scheduled-tasks.md says "Tasks only run while the desktop app is running and your computer is awake" and "You can also ask Claude in any Desktop session to set the schedule". The desktop tool's own text says "an approval prompt may or may not appear depending on the user's permission settings", so the line asks for ezexe's yes before the call. The case this came from: ezexe/p4's `tests` workflow ran on a push and on a pull request alone and installs the newest Claude Code each time, so a new build that turned `main` red showed only at the next push. That case needs no session at all, so it is no scheduled run of Claude Code's: the workflow runs once a day by its own `schedule` trigger, which is GitHub's, and GitHub's notice of a failed run goes to the account that last changed that schedule. A step that takes a session's reading and needs only the repository is a cloud scheduled task's, by `upkeep wait "<the step>" --at "every day at 7:17am"`, whose `/schedule` line ezexe types.
- The sweep is brought back by events and by no loop: https://code.claude.com/docs/en/scheduled-tasks.md opens with "Reacting to events as they happen instead of polling: see Channels", https://code.claude.com/docs/en/best-practices.md, "Start runs on a schedule or an event", says of a scheduled prompt "Each run is another turn in the same session, so don't leave one going in a long conversation", and https://code.claude.com/docs/en/cross-session-messaging.md, "Get a notice when another session goes idle", says "Claude can ask one of your sessions on this machine to send back one notice when that session next goes idle or exits" and "If the asking session is idle, Claude Code starts a new turn with the notice".
- The sweep's fixed schedule is Claude Code's own: the scheduled-tasks page, "Manage session-scoped scheduled tasks", gives "`CronCreate` | Schedule a new task. Accepts a 5-field cron expression, the prompt to run, and whether it recurs or fires once", and "How late a recurring task runs" says "Unless it runs every five minutes, a recurring task starts each run late by up to half the gap to the next run, and by at most 30 minutes", so a prompt each half hour comes thirty to forty-five minutes apart, inside the hour the prompt cache lasts on a subscription. The expression is off the marks 0 and 30, as the tool's own description asks: "Avoid the :00 and :30 minute marks when the task allows it". Seen in the desktop app on Claude Code 2.1.326: `CronCreate` with `7,37 * * * *`, the sweep's words and `recurring` true answered "Scheduled recurring job 72f3dc05 (7,37 * * * *). Next run: Nov 22 1:44pm.", `CronList` listed the task with its id and the first eighty characters of its prompt, and `CronDelete` with that id answered "Cancelled job 72f3dc05." Whether the schedule runs is read off the session's own `CronCreate` and `CronDelete` calls, until the seven days after which Claude Code ends a recurring task by itself. The call is made by itself and not through the skill `loop`, so the question that skill puts to the person for an interval of an hour or more is never reached.
- The turn for upkeep that is due while every started session is idle is `$.prompt.submit` of the hooks module, the call that starts a turn from the module, inside `phi.keep_going_max`.

The session runs every command itself, so its own permission rules hold for each: p4-phi asks git only what is true and removes nothing in its own process.
Where a step or an item wants a new session on a turn no person began, which the app refuses a start on, it goes by message to a live session whose task covers it, and otherwise is shown as the app's card with one line to ezexe.
The skill page lists what upkeep cannot do, a start on a turn no person began among them.

## Approval cards and a session's start

A session another session started stops on no approval card for work its brief covers, once ezexe has said yes to the set of what p4-phi settles with no card.
What needs ezexe is settled by the top session before the start, and never by the started session in the middle of its work.
The page `docs/claude-settings.html`, "Approval cards and a session's start", lists every kind of card, what raises it, and how it is settled before a start or why it stays.

- The set is `p4conf.CARD_SET`, kept in `p4conf.py` and nowhere else: an allow rule for each tool a p4 hooks module declares, the leftover ask rule on the archive tool taken out where `phi.upkeep` is on, a worktree's own branch moved unasked, a push made unasked where the brief tells the session to push, a refusal with the session to ask in place of every other card a guard of p4-phi raised, a refusal of a start that would leave its session cut off or waiting, and an allow rule for `Edit`, `Write` and git, with a guard that asks ezexe before a git command that forces, that deletes work found nowhere else or that reads or writes a stored login.
- It is in force for a store only while `phi.cards` in that store's `p4.json` holds the set's name, which `phi.py cards` prints with the set and every kind of card, and the store's `phi/cards.json` holds ezexe's yes to that set.
- `phi.py cards on <id>` asks for it and `phi.py cards off` takes it out, each by `phi.cards` in the store's `p4.json` and by what p4-phi asks the keeper for, and neither runs the keeper. For the first, p4-phi's guard raises one approval card in every permission mode, with the set whole as its text, and p4-phi's hook after that call keeps the yes, so the yes is ezexe's own press in the top session. A session another session started is refused the command.
- The key alone puts nothing in force. Written by an edit of `p4.json`, or by the command run where no hook of p4-phi runs, such as the app's Terminal panel, it has no yes beside it and the set stays off.
- A yes the keeper's record `claude-settings.json` held before `phi/cards.json` existed is carried over once, with no card, at the first read of that file, which then holds the date it was carried. A key written later with no press leaves the set off.
- A copy of p4-phi whose set differs has another name, so a changed set is in force nowhere until ezexe has said yes to it.
- With the set off nothing changes: each guard raises Claude Code's approval card as before.

p4-phi writes the allow rules it wants into the store's `.claude/p4/settings.local.json`, and p4-temportal's keeper copies them into the project's `.claude/settings.local.json` when the store's file changes, at a prompt and at a start.
See more: https://code.claude.com/docs/en/settings.md

What Claude Code and the app already do is configured or called.
The rules are entries of `permissions.allow` in the project's local settings file, which a new session reads at its start, by `permissions.md`.
The card for the yes is a hook's `ask`, which Claude Code puts to a person in every mode.
A started session's mode is the start call's own `permission_mode`, left out so that it inherits its starter's, since `cross-session-messaging.md` holds every message between a session that bypasses permission prompts and one that does not.

## A puppeteer and the sessions it controls

A puppeteer is a session nobody started that started an orchestrator, and it controls the orchestrators it started, which stay attached under it.
An orchestrator never writes the section plans itself: it writes the top plan, hands each section to a team planner with `phi.py coworkers --plan-sections`, reads each planner's plan and report back with `--collect`, and puts the set to ezexe. Agents decide the calls their context covers and report the decision; ezexe is asked about a change to what the plan is meant to do, a new plan, spending beyond the pools and an action outside the repository that cannot be undone.

| What the plugin does | How |
| :- | :- |
| Knows a puppeteer | By the session tree: a session nobody started that started a session which is still live, by the store's records of its children and by the app's newest records for one that has sent no message yet. Nothing of the app's sidebar is read. |
| Knows which sessions it controls | The live sessions that name it as their starter, read each time and never recorded, each with the store its tree lives in. A controlled session's own hook finds the puppeteer and keeps `puppeteer` on its own record. Each side reads the other's store and writes nothing into it. |
| Tells the controlled session | Once that the session that started it is its puppeteer. |
| Keeps the board | `board.md` in the puppeteer's folder. |
| Lets one session publish a tree's issues | `gh issue create` runs only in the session that publishes for a tree: the session nobody started at its top, a puppeteer or an orchestrator. In any other session p4-phi's check before the call refuses it with one line naming the `Finding:` form and that session by full title. A permission rule cannot do this, since it holds in every session that reads its settings file: `permissions.md`, "Manage permissions", has the dialog list "all permission rules and the `settings.json` file each rule comes from", and "Extend permissions with hooks" names hooks for what is decided "at runtime". |
| Hands a puppeteer the open issues no session holds | The puppeteer's watcher lists the open issues of the repositories its controlled sessions work in at its slow looks, one `gh issue list` a repository, and keeps the ones no live session's record holds as its issue in `open-issues.json` in the puppeteer's folder. When a controlled session reports done, the puppeteer gets one line naming each once, beside the running orchestrator whose topic covers it or as the start of a new orchestrator, to close what a landed commit covers and to route or start the rest. None is put to ezexe as a choice, and no hook reads GitHub for it. |

What p4-phi does not do here is on the skill's last section.

## The files a brief covers

A brief names the files its session covers on a line `Files: <paths>`, and `Files: none` for a session that writes none.
p4-phi keeps the line on the session's record and page and in the address book, where a message about one of those files is routed by it.
The line is the session's paths, and every session works in the one checkout: p4-phi keeps no lock on a file, and refuses a start whose paths overlap those of a running session that is not above its starter, an edit outside a started session's paths, and a `phi.py commit` of a path outside them.
`phi.py shard` claims more paths and refuses one a running session holds. No command releases the line, and a puppeteer's message is warned about for no file.
See more: https://code.claude.com/docs/en/agent-teams.md

## Kept beside a native feature

Each passage names a thing of p4-phi that stands beside a thing Claude Code or the desktop app does, and what the native thing lacks for p4-phi to stand on it alone.

### Findings in `notes.jsonl`, beside the app's shared notes folder

The desktop app names one folder to the sessions of a group of linked sessions, in the first message it writes for a started session: `Shared notes folder for this group of sessions`, a folder `side-session-notes/<the starting session's id>` in the app's own data folder.
p4-phi keeps a finding in `notes.jsonl` in its writer's folder in the store, by `phi.py note` and the tool `mcp__p4-phi__note`, and moves none into that folder.

- No page of the Claude Code docs states the folder. `desktop.md` and `cross-session-messaging.md` hold no sentence on it, as read on 2026-11-19, so where it is, how long it stays and who clears it rest on the words of the app's message alone.
- It is named in a message the app writes for a session of the desktop app. A scripted `claude -p` worker, a session in a terminal and a subagent are handed no such message.
- It is a folder on one machine, outside the repository and outside the store, so the store's sync carries nothing of it to another machine.
- A file in it is free text. A row of `notes.jsonl` holds its claim, its source, its kind, its time and its writer, a finding with no source is refused, and a claim may open with `deprecates:` or `replaces:`, the marks a tree's anchors are made from and by which a newer note supersedes a finished child's work.
- Nothing hands a file in it to a session. A row of `notes.jsonl` reaches every session below its writer in the background beside that session's first message.

p4-phi uses the folder for what it gives: the id in its path names a started session's starter before the app's record does.

### The check before a second background copy, beside Claude Code's list of background tasks

Claude Code keeps the list of a session's running background tasks itself.
`/tasks` shows it to a person, and a Stop hook's input holds it as `background_tasks`, each task with its `id`, `type`, `status`, `description` and, for a shell task, its `command`, by `hooks.md`, "Stop input".
p4-phi makes no list of its own.
Its Stop hook keeps that input's list on `session.json`, an entry leaves it when its completion notice arrives or a `TaskStop` call stops it, and before a shell call with `run_in_background` the check `restart-check` refuses a command the kept list still holds as running, once for each copy, with the id to wait on.

- Nothing of Claude Code refuses or warns of a second start of a command that still runs in the background. `tools-reference.md`, "Background commands", and `interactive-mode.md`, "How backgrounding works", name no such check.
- The list reaches a hook at `Stop` and `SubagentStop` and at no other event. The input of `PreToolUse` and of the module's `tool.check` lists no running task, so a check before a call has only what the last Stop kept.
- `/tasks` is a view for a person, which no hook reads and no tool of a session returns, and `TaskList` is the list of to-dos.
- The hooks module's API has no method that returns the list: the 80 methods of Claude Code 2.1.326, as the frozen record `docs/native/weighed.json` lists them, hold none for a background task.

So the kept list and the check stay, and they rest on the native list alone: where the Stop input held no `background_tasks`, the check refuses nothing.

## No setup

The plugin works in any project it is enabled in.
It needs no key in `p4.json`, no entry in a project's `settings.json` or `settings.local.json`, no environment variable and no existing `.claude/p4` store, and it writes to no settings file that Claude Code reads.

- p4-temportal's SessionStart hook `store make` makes the store `.claude/p4/` at the first session of a project, with its `.gitignore`, its git repository and a `CLAUDE.md` of the p4 plugins' text for the project, and writes `p4.json` with the defaults `p4conf.py` holds, which leave out `child_levels` and `clear_at`: those two are read when a project sets them. A value it wrote follows a later change of its default, and a value set by hand stays. A value set by hand moves only when it equals the value recorded as written, at the next generation, or, in a store from before the record, a past default.
- p4-phi's `layout` hook only finds the store: where there is none it does nothing, and where there is one it writes what p4-phi asks the keeper for into the store's `settings.local.json` and sweeps its served records.
- p4-temportal's settings keeper, in its `p4conf.py`, writes one line, `@.claude/p4/CLAUDE.md`, into the project's `CLAUDE.local.md`, which gives a session started at the project's root the store's text, and records that line as it records a settings key. `claude.importLine` false in `p4.json` takes it out.
- `python -I -X utf8 <p4-temportal's hooks folder>/store.py unkeep` takes out everything the keeper wrote, deletes a file it made and emptied, and sets `claude.keep` false, so no later start writes them again. `store.py keep` sets it true and runs the keeper. A key or a line a person changed is left and named.
- The plugin ships no `settings.json`, a file no plugin page of the docs describes.

### `p4.json`, section `phi`

Every key is optional.

| Key | Default | What `false` or a value does |
| :- | :- | :- |
| `child_levels` | the table under Delegation | an object: a kind, `static`, `build`, `design`, `review`, `plan` or `top`, with its `model`, an id or `inherit`, and its `effort`, a level or `inherit` |
| `plan_mode` | `true` | `false`: a session another session started is offered `EnterPlanMode` |
| `goal_review` | `true` | `false`: the goal p4-phi sets for a worker whose work changes files asks for no review of that change by a reader that has not seen the conversation |
| `worktree_python` | none | the project's Python interpreter, a path from the main checkout's root: each session that starts in a worktree is told to run Python and the tests with it by its full path and to build no environment in the worktree; left out where that file is not on disk |
| `worktree_lines` | none | a list of the project's own sentences on what its worktrees share, such as how `node_modules` is filled from the shared store, each said after the interpreter's line, with `{main}` for the main checkout's root |
| `issues` | `true` | `false`: no issue loop: a worker takes no open issue its brief names, gets no line on a commit that closes no issue, runs no regression test at Stop and is given no push line |
| `new_issues` | `true` | `false`: no session is told to publish a new issue, `gh issue create` is asked about in the top session and refused in a started one, and an open issue a brief names is still taken with its commit line and its push line |
| `clear_at` | 60 | the percent of its context, above 0 and at most 100, past which a session that keeps a state page clears itself at a turn's end; the session reads the share with the app's `get_usage` tool |
| `track` | `false` | `true`: the session tree is committed to the store |
| `home` | none | a git remote: related repositories share one session tree |
| `max_depth` | 3 | the depth, 1 to 20, at which a session starts no session of its own |
| `max_children` | 8 | the live children, 1 to 50, past which a session starts none |
| `sibling_turns` | 5 | the siblings' last turns, 0 to 50, a start background holds |
| `own_turns` | 3 | a session's own turns, 0 to 50, its background holds after a clear |
| `chain_max` | 8 | the sessions, 1 to 50, followed upward from a session |
| `turn_steps` | 12 | the steps and workers, 1 to 100, kept with a turn |
| `keep_going_max` | 2 | the most turns, 0 to 7, the hooks module starts for upkeep in a row, until ezexe's own message begins one |
| `upkeep` | true | true has a session that started others handed their upkeep as acts that wait on nobody; `phi.py upkeep on` and `off` set it |
| `cards` | none | the name of the set of what p4-phi settles with no approval card, as `phi.py cards` prints it, which asks for that set; read from the file alone, with no variable, and written by `phi.py cards on <id>` behind one approval card. The set is in force only with ezexe's yes beside it, which p4-phi's hook keeps in the store's `phi/cards.json` at the end of that call |
| `watch_s` | 5.0 | the watcher's tick in seconds, 1 to 600 |
| `stale_s` | 86400.0 | the seconds, 60 to 2,592,000, after which an orchestrator with open work and no turn is stale |

A cap's value of another type or out of its range keeps the default.

`phi.py conf` lists the settings of the `phi` section of `p4.json` as p4 reads it, with `unset` for a key no file sets, `phi.py conf <key>` prints one, and `phi.py conf <key> <value>` writes one, checked as its reader takes it, and prints it read back.
It refuses a key with a command of its own, a key of another section, which is set in `p4.json` by hand, a key p4 does not read, and any write in a session another session started.

### What a worktree shares with its main checkout

A fresh git worktree holds nothing git ignores, and with neither key set p4-phi says nothing of it, so a worktree's session installs there as Claude Code's own page has it.
See more: https://code.claude.com/docs/en/worktrees.md, "Set up the worktree environment".
A project that sets a key chooses to share instead: p4-phi then tells a worktree's session what to run on, and makes nothing in the worktree.
`shared.py` reads `worktree_python` and `worktree_lines` from the main checkout's store and returns the lines.
A session that starts in a linked worktree is told them whichever tool made the worktree, and `phi.py shared` prints them for a brief written by hand.
p4-phi copies no file and makes no link, since Claude Code has its own mechanism for each, and it sets no variable of a build tool, which is a project's own to set under `env`.
See more: https://code.claude.com/docs/en/worktrees.md for `.worktreeinclude` and what a worktree shares.
See more: https://code.claude.com/docs/en/settings-reference.md for `worktree.symlinkDirectories` and `env`.
See more: https://code.claude.com/docs/en/desktop.md for which of them a desktop session's worktree uses.
Upkeep holds a worktree that holds a link among what git does not track and names `phi.py unlink "<worktree>"`, which takes each link away, leaves its target and prints the removal to run, since Git for Windows before 2.54.0 empties a junction's target at a removal.
`phi.py remove "<worktree>"` removes a clean, landed worktree with no force and deletes its branch, and refuses before git runs where the shell that ran it stands in the worktree, since Windows deletes no folder a process stands in.
`phi.py shared` and `phi.py unlink` read the main checkout's store and need none in the worktree.
See more: https://github.com/git-for-windows/git/pull/6151

### `phi/phi.json`

Every key is optional, and the file need not exist.

| Key | Default |
| :- | :- |
| `background`, `reports`, `turns`, `book`, `rules`, `puppeteer`, `app_tools` | `true` |
| `background_chars` | 3000 |
| `reports_chars` | 6000 |
| `wait_s` | 2.0 |
| `goal` | `true` |
| `worker_profile` | unset: the mode's pair (`p4-workers` for `print`, off for `interactive`), which the pool rule may move |
| `worker_mode` | unset: a draft with no `Runner:` line takes a keyword fallback, else `print` |
| `build_in_planner` | `false`: offscreen workers build an approved section |
| `worker_slots` | `{"api": 4, "max": 2}`: terminal workers each pool runs at once |

`puppeteer` set to `false` gives an orchestrator no watcher and no start draft on ezexe's message.
`worker_profile` names the Anthropic profile that the start file of a terminal worker sets as `ANTHROPIC_PROFILE` in its tab, only where that profile's credentials file is there, so the worker's usage is billed to the Claude Console profile ezexe signed in once with `ant auth login --profile <name>`; no key is made, stored or named, and an empty string turns the line off. Off makes the tab skip `ant`'s active profile: the start and resume file point `ANTHROPIC_CONFIG_DIR` at an empty `ant-none` folder in the worker's node, since Claude Code ranks the active `ant` profile above the stored claude.ai login, and with no profile applying it signs in with that login. `phi.py worker_profile <name>` and `phi.py worker_profile off` write it, `phi.py worker_profile default` removes it so the mode's pair applies, and `phi.py worker_profile` alone prints how it stands.
`worker_mode` is `print` or `interactive`, and set, it holds for each terminal worker of the store whose draft names no `Runner:` line: `print` starts each as `claude -p ... --permission-mode bypassPermissions --output-format stream-json --verbose`, its output teed to `log-<name>.jsonl` in its node, with a `--session-id` kept in its `node.json` and a `resume-<name>` file that continues it with `--resume`; `interactive` keeps the interactive tab, and a planner there keeps plan mode, its team of three and `ExitPlanMode`. A draft's `Runner:` line, which the session agent that drafts the workers writes, decides its worker's mode whatever the key holds.
`worker_mode` combines freely with `worker_profile`: `p4-workers` bills the Console profile, and `off` uses the user's own stored claude.ai login.
`phi.py worker_mode` alone prints how it stands, and `phi.py worker_mode print` or `phi.py worker_mode interactive` writes it.
`build_in_planner` is `true` or `false`, `false` where unset: with `false` `-p` workers on the API credit build an approved section, with `true` the planner of a section builds it in its own session after ezexe approves the set and bills the Max plan, and `phi.py worker_for --build-in-planner true|false|default` sets it for one session; `phi.py build_in_planner on|off|default` writes the store's key.
A terminal worker's mode and profile are read from one place, `phi.worker_settings`, in this order. The mode: the `Runner:` line of the draft's brief or `--task` file (`print`, `print api`, `print max`, `interactive` or `team`, read as a section's by `sections.runner_of`), whatever a key holds, else the session's own `workerMode` in its `session.json`, else `worker_mode` of `phi.json`, else the keyword fallback below, else `print`; each line that prints the mode says where it came from, such as `(the draft's Runner: interactive)` or `(fallback: no Runner: line)`. The profile: a `Runner:` that names its pool, `print api` on the set profile or `p4-workers`, and `print max`, `interactive` or `team` off; else the session's own `workerProfile` (`""` for off), else `worker_profile` of `phi.json` where it is set, else the pair of the mode, `p4-workers` for `print` and none for `interactive`, which is the user's own claude.ai login. So two orchestrators of one store can start their workers with different settings at once. Where the profile comes from the pair, a `print` worker moves to profile off when the API credit is low and the Max plan is not: low is the latest API-profile worker refused for credit within the last 24 hours (`REFUSAL_HOURS`), or this month's `total_cost_usd` estimates at 90% of `worker_api_budget_usd`; the Max plan is read from the freshest `usage.json` `rateLimits` of the store's sessions, which the hooks module writes from `$.session.usage()`, else from the `rate_limit_event` rows of `-p` workers on the claude.ai sign-in, and is low where a window not yet reset is at 90% or over or has status `allowed_warning` or `rejected`. See more: https://code.claude.com/docs/en/agent-sdk/typescript.md https://code.claude.com/docs/en/plugins/mods/reference.md
p4-phi does not decide which mode a piece of work needs. It states three facts, and the session agent that drafts the workers decides:
- Billing: the worker profile `p4-workers` bills a Claude Console account, and that credit covers `claude -p` but not interactive Claude Code (measured 2026-11-24).
- Purpose: `-p` is meant for headless work, such as landing changes, tests and checks.
- What you lose: under `-p` no teammates spawn, so an agent team is possible only in interactive mode (agent-teams.md: with `-p` Claude doesn't spawn teammates), and `ExitPlanMode` or a tab a person steers needs an interactive session too.

The session agent reads what each piece of work is for, picks the variant that purpose needs, and states it as the draft's `Runner:` line. Where a draft has no `Runner:` line and neither the session nor the store sets a mode, `plans.worker_mode_for` guesses by keywords of the brief as a labelled fallback (`interactive` for a brief that asks for an agent team, a planner whose brief says it starts in plan mode and that ezexe approves or names `ExitPlanMode`, or a tab ezexe steers or watches; `print` for the rest), and `draft --start` prints one line naming the three facts and asking for a `Runner:` line next time.
`phi.py worker_for [--session <sid>] [--mode print|interactive|default] [--profile <name>|off|default]` writes `workerMode` and `workerProfile` for this session or the named one, which apply to its drafts with no `Runner:` line, `default` removes the key, and with neither flag it only prints the effective mode and profile and where each came from. Each start of a terminal worker prints that same line and appends a row to `phi/worker-starts.jsonl`; `coworkers --wait --report` appends an outcome row with the last result row's cost, turns and error state; `phi.py balance` prints the starts, the done and failed counts, the total and mean cost and the mean turns per mode, and the most workers that ran at once on each pool, which is the data to tune the rule by. `draft --start` routes on the brief with its `--task` file in it, knows a planner by a planning verb anywhere in its title or task, starts the worker on the `Model:` and `Effort:` lines of the draft or the task, and starts `<name>-2` for a draft whose first worker is through.
See more: https://code.claude.com/docs/en/headless.md
`goal`, on unless set to `false`, gives a worker Claude Code's own goal, with the line `Done looks like:` of its brief as the condition.
`phi.py goal on` and `phi.py goal off` write the key and print how it stands, since a session writes nothing under `.claude` with its own tools.
Where no prompt hook saw a worker's brief, as when the plugin was loaded after the session's first message, the line is kept at the first Stop the plugin sees, where the task is.
`app_tools`, which is on unless a store sets it to `false`, has the hooks module ask the desktop app's own tools for the session and the sessions linked to it after a look, once a minute at most and never while a turn of the session runs, and write the answers to `app.json` beside the prompt's origin.
`phi.py` then reads a session's title, folders, archive state, permission mode, branch and named starter from that file while it is under five minutes old, and from the app's record file for a session the file does not hold and for everything the tools do not answer: the CLI session ids, a session with no starter named, and the worktree path.
The record files stay the fallback: a session the app did not start has no such tool, so the module's first call is refused there, it asks none again, and every read is the record's.
With it set to `false` no tool of the app is called and the record files are read alone.
`phi.py app_tools off` is the way out and `phi.py app_tools on` the way back: they write the key as `goal on` writes its own, and `phi.py app_tools` alone prints how it stands, which is on for a store that has not set it.
Seen in the desktop app on Claude Code 2.1.326: the calls reach the four tools from the module, mid-turn and idle, leave no row in the transcript and move no token count, and the page [`docs/plugin-development.html`](../../../docs/plugin-development.html) holds what each answered.
That the module's call reaches those tools in a desktop session is not yet seen, which is why the setting is off unless a project turns it on.

### Environment variables

None has to be set.
Each is for one run, a test or one machine's unusual layout.

| Variable | Unset means | Set |
| :- | :- | :- |
| `P4_PHI` | phi.py's hooks run | `0` turns off phi.py's three hook commands, the checks hook.py hands it, the watcher, the usage record, the origin kept in a session's folder, the report sent to a starter, the turn started for a wait and the four tools the module declares, while the hook that hands a launch's text to its subagent goes on with the origin kept in the store's `phi/served` folder |
| `P4_PHI_RULES`, `P4_PHI_BOOK`, `P4_PHI_GOAL`, `P4_PHI_APP_TOOLS` | as `phi.json` says | `0` or `1` for one run |
| `P4_PHI_PUPPETEER` | as `puppeteer` in `phi.json` says | `0` or `1` for one run |
| `P4_PHI_WATCH` | an orchestrator's watcher runs | `0` keeps it from starting, and with it the turn the module starts for a wait and the goal a worker is given, while a worker's report still goes to its starter |
| `P4_PHI_WATCH_S`, `P4_PHI_WATCH_NET` | a look every 5 seconds, or every 30 once nothing has changed for 10 minutes, with GitHub read | a tick in seconds, `0` for no network |
| `P4_PHI_ISSUES` | as `phi.issues` says | `0` turns the issue loop off for one run, as `phi.issues` false does |
| `P4_PHI_GH` | the `gh` on PATH, and no issue loop without one | another `gh` |
| `P4_PHI_PROOF_S` | a regression test has 15 seconds inside the Stop hook, then finishes behind it | another limit |
| `P4_PHI_WAIT` | 2 seconds for the app's record of a new session | another wait |
| `P4_PHI_APP_SESSIONS` | the app's own session folder for this system | another folder |
| `P4_PHI_MIGRATE` | the old nested stores of a store are moved into `phi/tree` at its first read | `0` moves nothing, for a store whose sessions still run an installed copy older than 0.11.172, which reads the nested stores, and its nodes are then read in `phi/tree` only |
| `P4_PHI_STORES` | `p4-stores.json` in Claude Code's configuration directory | another file |
| `P4_PHI_PLUGIN_ROOT` | `CLAUDE_PLUGIN_ROOT` | another plugin root |
| `P4_RECALL_SYNC` | a clean call's record is written behind the call | `1` waits for it |
| `P4_AGENT_ALLOW` | no permission decision on a subagent's rewritten prompt | `1` adds `allow` |

## Developing p4-phi while it is installed

A session that edits p4-phi runs with Claude Code's own features, and p4-phi builds nothing in their place.
The page `docs/plugin-development.html` in ezexe/p4 says how: a clone loaded with `claude --plugin-dir <clone>/lbiza/plugins/p4-phi --debug`, edits picked up by `/reload-plugins`, the installed copies off for the development project in a `.claude/settings.local.json` ezexe writes, each copy's `CLAUDE_PLUGIN_DATA` folder checked on disk, and the installed copy moved by Claude Code's own auto-update after a landing bumps a version, with `claude plugin update` as the move by hand.
What the plugin makes a model do is checked by the cases in `evals/`, run by hand from this folder with `claude plugin eval . --scaffold --trust-plugin --model claude-sonnet-5-5 --judge-model claude-haiku-5-5 --no-publish --max-cost-usd 5`, which gates no landing.

## What depends on the machine

- `python` 3, `sh` and `git` must be on PATH. On Windows, `sh` comes with Git.
- The issue loop needs `gh`, signed in, and a repository whose `origin` is on GitHub. Without them it does nothing.
- The session tree is read from the Claude desktop app's records: its record files of sessions, which no docs page describes, and, unless `app_tools` is off in `phi.json`, what its own session tools answered the hooks module, read first. In a plain terminal session every session is an orchestrator. A scripted run, `claude -p` started from a desktop session's shell, inherits that session's `CLAUDE_CODE_HOST_SESSION_ID`, and p4-phi holds the id against the app's record of that session, so the run is recorded as the CLI session it is and never as the desktop session that started it.
- The readings workflow needs dynamic workflows on. They are on for every paid plan, on Pro from the Dynamic workflows row in `/config`, and `disableWorkflows` or `CLAUDE_CODE_DISABLE_WORKFLOWS` turns them off. Source: https://code.claude.com/docs/en/workflows.md.
- p4-phi names no `MultiEdit` and no `KillShell` in a matcher, in its hooks module or in a script. `MultiEdit` is a legacy name by `permissions.md`, `KillShell` is a previous name of `TaskStop` by the Agent SDK's reference, which Claude Code's changelog names from 2.1.30 on, and a hook's input carries the tool's own name, so neither arrives on a build the hooks module loads on.
- The hooks module needs Claude Code v2.1.287 or later, and it does not load in a session started with `--safe-mode` or `--bare`, or where `disableAllHooks` is set. Source: https://code.claude.com/docs/en/plugins/mods/create.md. It also needs a Claude Code that knows every event it hooks, `tool.check` and `tool.run` among them: Claude Code refuses whole a module that names an event it does not know, a registration inside a `try` included, as a `claude -p` run on 2.1.328 of a module naming a made-up event showed. It was seen loading in the desktop app on 2.1.326 and in `claude -p` on 2.1.328. Where it does not load no watcher runs, and a ledger is rewritten at ezexe's message to its orchestrator and by `phi.py ledger`. No report is sent to a starter there and no turn is started for a wait, so a starter reads its workers' reports beside its next message. No origin is kept there either, so the marks at the head of a prompt's text tell whose message it is. No check runs before a tool call there, so p4-phi refuses no call, asks about none and puts no earlier finding beside a web call. No tool of p4-phi's is declared there, so a session runs `phi.py note`, `phi.py done` and `phi.py tree` by a shell line. No `/phi-pane` is declared there, so ezexe reads the three pages as files.
