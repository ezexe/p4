# Reference for the claude-directory skill

What the skill rests on. The documentation pages were read on 2026-12-01 with Claude Code 2.1.332, and the pages
about plugins again on 2026-12-02. The git behaviour was tested on 2026-12-01 with git 2.51 on Windows and git 2.43
on Linux. Claude Code changes often, so read a page again before relying on a line here.

## Contents

- [What "project" is read as](#what-project-is-read-as)
- [Where Claude Code looks for each file](#where-claude-code-looks-for-each-file)
- [What .claude/ holds once plugins work in it](#what-claude-holds-once-plugins-work-in-it)
- [The states](#the-states)
- [The quickstart's actions](#the-quickstarts-actions)
- [The hooks](#the-hooks)
- [What git does with a .claude repository](#what-git-does-with-a-claude-repository)
- [Seen in a live session](#seen-in-a-live-session)
- [Not yet seen in a live session](#not-yet-seen-in-a-live-session)
- [Sources](#sources)

## What "project" is read as

The skill, the rule file, the hooks and the script say **the active repo**: the main git repository being worked on
in the active directory. They keep the word "project" only where it is Claude Code's own token:
`${CLAUDE_PROJECT_DIR}`, `--scope project`, `memory: project` and `~/.claude/projects/`.

The documentation uses one word for three things, and a page that uses one sense seldom names the others:

| Written as | What it is | Where it is defined |
|---|---|---|
| project, in lower case | The directory of code a session works in. The sense of `your-project/`, of project settings, of `claude purge`. The skill reads this one as the active repo | Nowhere in one sentence. The glossary has no entry for it |
| Project, on claude.ai/code | One ongoing conversation in which Claude coordinates threads of work. Each thread is a session, in the cloud unless it is run on the user's computer | `claude-projects` |
| classic project | The earlier kind in claude.ai chat and Cowork: a group of conversations and reference files, with no threads | `claude-projects`, in passing |

Two pages use the second sense inside text about the first: the table of where skills load speaks of a project's
cloud threads, and the MCP page of sessions outside a project's threads.

The senses meet in one place. A Project's cloud thread starts from a clone of each repository it is given, and
from that clone it loads `CLAUDE.md`, `.claude/CLAUDE.md`, `.claude/rules/`, and the skills, subagents and
commands under `.claude/`. It does not load `.mcp.json` servers, or the hooks, permission rules and `env` of
`.claude/settings.json`. With `.claude/` kept in a repository of its own, the active repo carries none of those
files, so a cloud thread gets none of them.

"Main" in the definition is there because the active directory can be inside more than one repository. The script
settles it in `resolve`:

| The directory is | The active repo is |
|---|---|
| In a checkout, at any depth | That checkout's repository |
| In a linked worktree, also one under `.claude/worktrees/` | The main checkout |
| In `.claude/`, which is a repository of its own | The repository around `.claude/` |
| In a repository `.claude/` holds, such as a clone under `.claude/skills/` | The repository around `.claude/` |
| In a nested repository or a submodule outside `.claude/` | That repository |
| In the home directory's repository, or under `~/.claude` or `CLAUDE_CONFIG_DIR` | None |
| In a repository under a `.claude/` that no repository is around | None |

The documentation also speaks of a session in stages, which is why the skill reads "what this session has" as what
`.claude/` holds: settings declare a plugin, Claude Code fetches it to disk under `~/.claude/plugins/`, and "the
running session loads it". Only the first stage is the active repo's. The second is one machine's, and the third
is as old as the session's start or its last `/reload-plugins`.

## Where Claude Code looks for each file

Each feature finds the project, which is to say the active repo, in its own way:

| What | Where Claude Code looks | Page |
|---|---|---|
| Auto memory | A directory named after the git repository, shared by its worktrees and subdirectories. Outside a repository, the start directory | memory |
| Workspace trust | The git repository's root, and for a worktree the main checkout's | permissions |
| `.claude/settings.local.json` | The git repository's root. On Windows, the directory the session starts in | settings |
| `.claude/settings.json` and its hooks | Only the directory the session starts in, with no parent fallback | settings, permissions |
| `.claude/skills/`, `.claude/agents/`, `.claude/workflows/` | The start directory and each parent up to the repository's root | skills, sub-agents, workflows |
| `CLAUDE.md` | The start directory and every directory above it | memory |
| `.claude/rules/` | The project's `.claude/`. In a worktree, the worktree's own | memory, worktrees |
| `.mcp.json`, `.worktreeinclude`, `CLAUDE.local.md` | The project's root only | mcp, worktrees, claude-directory |
| `${CLAUDE_PROJECT_DIR}` | "The project root where the session started" | hooks |

They agree only for a session that starts at the root of a git repository, which is why the active repo is defined
as one and why sessions start at its root.

Three more facts decide where things can live:

- `autoMemoryDirectory` takes an absolute path or one that starts with `~/`, never one relative to the active
  repo. So the setting that keeps memory in `.claude/memory/` names this machine's path, and belongs in
  `settings.local.json`.
- `plansDirectory` is relative to the active repo's root, so `.claude/settings.json` can hold it.
- A skill's body is in context only once the skill is invoked, and after a compaction only its first 5,000 tokens
  return. A rule file with no `paths:` loads at every session start, is read again after a compaction, and loads
  into subagents, apart from Explore, Plan and those that set `omitClaudeMd`. That is why the routing table is in
  `.claude/rules/claude-directory.md` as well as in the skill.

`.claude/memory/` and `.claude/plans/` are plain names because what they hold is Claude Code's own: its auto
memory and its plan files, each sent there by a setting. The documentation gives neither folder a meaning of its
own under `.claude/`.

## What .claude/ holds once plugins work in it

The layout the quickstart makes is the base. Plugins that work for the active repo add to it. skillex, from the
same marketplace, is the case the skill's table was written against: it keeps a rubric of upstream skills and
plugins, and clones the ones worth having. What follows was read from skillex 0.5.0's two skills and from one
active repo's `.claude/` on 2026-12-02. It describes that plugin, and is no rule for others.

| Path under `.claude/` | What it is | Who writes it | Which repository holds it |
|---|---|---|---|
| `skillex/rubric.md` | The plugin's record about the active repo: a verdict and a transcript for each upstream entry | The plugin's `assess`, which commits it | `.claude` |
| `skills/<name>/` with a `.git` | A skill or a plugin cloned with `git clone`, with upstream as its `origin`. It may be edited, and a pull merges upstream into it | The plugin's `apply`, and whoever works on the clone | The clone. `.claude`'s repository excludes it |
| A directory a setting names, such as `skillex/skills.git` | A kept copy of an upstream | The plugin | None. `.claude`'s repository excludes it |
| `settings.json`, in `env` | The setting that names that directory | Whoever sets it, for everyone | `.claude` |
| `settings.local.json`, in `enabledPlugins` | `"<name>@skills-dir"`, `false` or `true`, for a plugin's clone | `claude plugin disable` and `enable` with `--scope local`, run by the plugin that made the clone | `.claude` |

What this asks of the claude-directory skill:

- **More than two repositories.** The active repo, `.claude`, and each clone. The quickstart's `runtime-exclude`
  finds every folder under `.claude/` that holds a `.git` and adds it to `.claude`'s exclude file, the plan lists
  them under what stays, and `status` prints them as `claude_repos`. The plugin adds a line itself when it makes a
  clone, written `/skills/<name>/`, and the quickstart counts that line as the one it would add. The plugin also
  adds a line for each kept copy, which has no `.git` folder for the quickstart to find.
- **A start inside a clone.** `git rev-parse --show-toplevel` there names the clone. The script goes on to the
  repository around `.claude/`.
- **Where a plugin in the active repo loads from.** A folder under `.claude/skills/` that holds a
  `.claude-plugin/plugin.json` loads in place as `<name>@skills-dir`. Its manifest's `defaultEnabled` decides
  whether it is on, unless a settings file sets `"<name>@skills-dir"` to `true` or `false`. The documentation
  says Claude Code does not scan a `.claude/plugins/` folder.
- **What does not travel.** A clone is on one machine. `.claude`'s repository carries the rubric and the settings,
  and the plugin makes the clones again from those.

## The states

`sh scripts/quickstart.sh status` prints one of these as `state`:

| State | When |
|---|---|
| `not-a-repository` | No git repository holds the directory, or git is not installed, or the directory is in a repository under a `.claude/` that no repository is around |
| `home-directory` | The repository's root is the home directory |
| `global-config-dir` | The repository lies in `~/.claude`, or in `CLAUDE_CONFIG_DIR` when that is set |
| `unsupported` | `.claude` is a symbolic link, a file, or a submodule that `.gitmodules` names |
| `init-required` | There is no `.claude/`, or it is a plain folder, or it is a repository with no commit yet |
| `set-up` | `.claude/` is a repository of its own with a commit |

For the last three it also prints `active_repo`, `worktree` when the start is in one, `claude_dir` and
`claude_commits`, and for the last two `claude_repos`, `plan_actions`, `plan_ids` and `memory`.

## The quickstart's actions

`plan` lists them in this order. `apply --now` makes the plan as it stands and prints it first.
`apply --plan <id>` makes it only while the plan's id is still that one. An optional action can be left out with
`--skip`.

| Action | What it does | Optional |
|---|---|---|
| `history` | `git subtree split --prefix=.claude` in the active repo, so the commits that touched `.claude/` become the new repository's history. Listed when the active repo tracks files there and git has `subtree` | Yes |
| `init` | Creates `.claude/` when it is missing, and runs `git init` in it. What the folder holds stays in place | No |
| `untrack` | `git rm -r --cached .claude` in the active repo. The files stay on disk, and the removal is staged | No |
| `gitlink` | Takes a `.claude` submodule entry that has no `.gitmodules` mapping out of the active repo's index | No |
| `exclude` | Adds `.claude/` to the active repo's `.git/info/exclude` | No |
| `runtime-exclude` | Adds to `.claude/.git/info/exclude` the paths listed below, and any repository kept inside `.claude/` | No |
| `claude-md` | Moves a root `CLAUDE.md` to `.claude/CLAUDE.md`, and puts `../` before each relative `@import` that names a file | Yes |
| `base` | Creates what is missing of: the rule file, `settings.json`, `CLAUDE.md`, and a `.gitkeep` in `skills`, `agents`, `workflows`, `output-styles`, `commands` and `agent-memory` | Yes |
| `rule` | Rewrites `.claude/rules/claude-directory.md` with the plugin's current text. Listed when the file holds another text and a commit in `.claude`'s repository holds that text | Yes |
| `local-settings` | Sets `autoMemoryDirectory` in `.claude/settings.local.json` to `<active repo>/.claude/memory`, and keeps the file's other keys. When the setting named another directory that holds memory, that memory comes along: moved when the directory is under `.claude/`, copied when it is anywhere else | Yes |
| `global-memory` | Copies the active repo's memory into `.claude/memory/` from `~/.claude/projects/<project>/memory/` | Yes |
| `agent-memory` | Switches the active repo's subagents from `memory: user` to `memory: project`, and copies their memory from `~/.claude/agent-memory/` | Yes |
| `gitignore` | Removes the lines of the active repo's `.gitignore` that speak of `.claude`. A block that held nothing else goes with its comments | Yes |
| `pre-push` | Puts a check in `.claude/.git/hooks/pre-push`. Not listed when `core.hooksPath` is set, since the hook would not run | Yes |
| `commit` | Commits in `.claude`'s repository. A repository that began in this run takes everything the folder holds. One that was set up already takes only what the run wrote | No |

What the actions hold to. These are what let `apply --now` run without a person reading the plan first:

- What exists is material to migrate. A memory setting that names any directory but `.claude/memory/` is pointed
  there, whatever it named, and the script keeps no existing layout as it found it.
- Nothing under `~/.claude` is changed or deleted, and nothing outside the active repo is. Memory found there is
  copied, and the originals stay. Memory found under `.claude/` is moved, and the folders that empties are removed.
- Nothing is committed in the active repo. `untrack`, `gitlink` and `claude-md` stage a removal, and `gitignore`
  changes the working file.
- A copy or a move never replaces a file. A memory index gains the lines it lacks, and any other file that
  differs lands beside the existing one as `<name>.from-elsewhere`.
- Memory in a directory that is a git repository of its own is left where it is, with the setting that names it,
  and the plan says so.
- An existing `settings.json` is left as written. When it lacks `plansDirectory`, the plan says so under what is
  left to judgment.
- The base files are fixed text from `assets/`. The script writes nothing a model composed.
- The rule file is the plugin's text and nothing else, so that a later version of the plugin can replace it. It is
  rewritten only when `.claude`'s repository tracks it and it has no change since the last commit, so the text it
  held is in that repository's history. A rule file with an uncommitted change is left, and the plan says so. The
  comparison ignores line endings.
- An action that fails stops the run. The ones after it do not run, and `plan` lists what is left.

The base `CLAUDE.md` starts with `@../AGENTS.md` when the active repo has an `AGENTS.md`, because Claude Code stops
reading `AGENTS.md` on its own once any `CLAUDE.md` exists.

The paths `runtime-exclude` writes are `worktrees/`, `scheduled_tasks.lock`, `scheduled_tasks.json`,
`routines/.state/`, `checkpoints/`, `mailbox/`, `agent-registry.json`, `first-run`,
`assistant-daemon-state.json`, `.venv/` and `__pycache__/`. The first nine were read from one repository's
`.git/info/exclude`, under a line that says `# claude-code-runtime`, with their `**/.claude/` prefix taken off. No
documentation lists them and it is not known what writes that block, so the list may be short of some. The last
two are there because a built environment under `.claude/` is never something to version.

## The hooks

`hooks/hooks.json` runs the same script in three modes. Each prints nothing and exits 0 when it has nothing to
say, and never stops a session by failing.

| Mode | Event | What it prints |
|---|---|---|
| `hook-session` | `SessionStart`, on every source | Which repository is the active repo, its state, where auto memory is kept when that is not `.claude/memory/`, whether the rule file holds another text than the plugin's, and whether the session is in a worktree or began below the root. The routing text too, when the session's checkout has no rule file |
| `hook-subagent` | `SubagentStart` | The active repo and the routing text, as `additionalContext`. It asks git the least of the three, since many subagents can start in one session |
| `hook-pretooluse` | `PreToolUse` for Edit and Write under `~/.claude/**`, and for the three `claude` commands below | A `deny` with a reason that names the active repo's place |

`hook-session` runs on every source, so a session is told the facts again after a resume, a clear or a compaction,
read anew each time. Where the state calls for the quickstart, the note names the command, `apply --now`.

A session that began inside `.claude/`, or inside a clone in it, began below the active repo's root too, and the
note says so with the path, though git names another repository there.

`hook-pretooluse` refuses:

- An Edit or Write to `~/.claude/CLAUDE.md`, `~/.claude/settings.json`, or anything in `skills/`, `agents/`,
  `rules/`, `commands/`, `output-styles/` or `workflows/` there.
- An Edit or Write to an installed copy: `~/.claude/plugins/cache/`, `marketplaces/`, `synced/`, or
  `~/.claude/skills/synced/`.
- `claude mcp add` without `--scope project`, and `claude plugin install` or `claude plugin marketplace add`
  without `--scope project` or `--scope local`.

It does not look at `claude plugin enable` or `disable`. Without `--scope` those find the settings file that
already names the plugin, in the order local, project, user, and write there.

It lets through everything else under `~/.claude`, such as `keybindings.json`, `themes/`, plan files, the default
memory directory, and `agent-memory/`, where a subagent the user keeps for every repo writes what it learns. A
subagent of the active repo that still says `memory: user` is caught by the quickstart's `agent-memory` action
instead. It says nothing where there is no active repo. With `P4_TEMPORTAL_GLOBAL_WRITES=ask` in the environment,
for example in a settings file's `env`, it answers `ask` instead of `deny`, so the user decides each time.

The `if` filters in `hooks.json` name `~/.claude`, so with `CLAUDE_CONFIG_DIR` set elsewhere the Edit and Write
filters do not fire. On Windows without Git Bash, Claude Code runs hook commands through PowerShell, where `sh` is
not found, and the hooks report an error instead of running. On Windows a session or subagent start costs about
0.6 seconds, since each of the script's steps starts a process.

## What git does with a .claude repository

Tested in scratch repositories:

- The active repo's `git status` lists `.claude/` as untracked until it is excluded.
- The active repo's `git add -A` fails while `.claude`'s repository has no commit, with
  `'.claude/' does not have a commit checked out`. Once it has one, `git add -A` stages `.claude` as a submodule
  entry with no `.gitmodules` mapping, and `git submodule status` then fails. The line `.claude/` in
  `.git/info/exclude` prevents both, and makes an explicit `git add .claude` refuse.
- `.claude/*` with `!.claude/skills/` in a `.gitignore` does not hide a `.claude` repository.
- Inside `.claude`'s repository the usual patterns do not apply: `**/.claude/settings.local.json` in the global
  excludes does not match `settings.local.json` there, and the active repo's `.git/info/exclude` is not read.
  Hence `runtime-exclude`.
- `git rev-parse --show-toplevel` from inside `.claude/` names `.claude`, and `--show-superproject-working-tree`
  prints nothing. Asking git from the directory around that toplevel names the active repo, which is how the
  script finds it.
- From the active repo, a file that only `.claude`'s repository tracks is unknown:
  `git ls-files --error-unmatch` fails for it.
- `git worktree add` in the active repo gives a checkout with no `.claude/`.
- `git clean -fdx` and `git stash -u` in the active repo skip a `.claude` repository. `git clean` needs `-ff` to
  remove it.
- `git subtree split --prefix=.claude -b <branch>` in the active repo, then `git init`, `git fetch .. <branch>` and
  `git reset FETCH_HEAD` inside `.claude/`, give the new repository only the commits that touched `.claude/`, with
  paths relative to it, and leave the working files untouched. `git rm -r --cached .claude` in the active repo
  then stages the removals while the files stay on disk.
- After the removal of tracked `.claude/` files is committed and another clone pulls it, that clone's copies of
  those files are deleted.

Two facts beside git's:

- The folder Claude Code keeps for a repository under `~/.claude/projects/` is named after its path, with every
  character that is not a letter or a digit replaced by `-`. Seen on Windows, where `E:/work/app` gives
  `E--work-app`.
- A relative `@` import in a `CLAUDE.md` is read from the folder of the file that holds it. So a root `CLAUDE.md`
  moved into `.claude/` needs `../` before each one, which `claude-md` writes.

`vibe5/tests/temportal/quickstart.test.sh` in the plugin's repository holds these and the script's other
behaviours as checks, for `sh` and `dash`.

## Seen in a live session

On 2026-12-02, in a session of the desktop app on Windows that started at the root of an active repo whose
`.claude/` is a repository of its own, set up by the quickstart:

- `.claude/CLAUDE.md` and `.claude/rules/claude-directory.md` were loaded as the project's instructions.
- Auto memory was read from and written to `.claude/memory/`, the directory `autoMemoryDirectory` in
  `.claude/settings.local.json` names. So that file is read where `.claude/` is a repository of its own.
- A marketplace plugin that only `.claude/settings.json` enables, with none enabled in `~/.claude/settings.json`,
  ran its `SessionStart` hook. So `.claude/settings.json` is applied there too.
- A skill's clone in `.claude/skills/`, a repository of its own, was listed as a skill. A plugin's clone there
  loaded as `<name>@skills-dir`, with `true` for it in `.claude/settings.local.json`.
- A marketplace plugin that `.claude/settings.json` enables, and that was not installed on the machine under that
  name, was absent from the session: no skill and no hook of it. That is the documentation's "enabled in project
  settings but not installed".

Whether a trust prompt came up for `.claude/` apart from the active repo's own was not seen: only the person at
the session can say.

## Not yet seen in a live session

The script, the hook modes and the pre-push check were tested by feeding them the input the documentation
describes. These need a Claude Code session with the plugin loaded:

- Whether the `if` filters `Edit(~/.claude/**)` and `Write(~/.claude/**)` fire as written on every platform.
- Whether Claude Code keeps `permissions.blockReadsOutsideWorkingDirectories` and
  `permissions.blockWritesOutsideWorkingDirectories` from stopping memory in the directory the local settings
  name. The documentation says a directory chosen by a tracked settings file is refused, so both stay off.
- Whether Claude Code still treats `.claude/settings.local.json` as the user's own file for what it writes there.
  From the active repo git reports the file as unknown, which is what an untracked file looks like.
- Whether `.worktreeinclude` can copy files out of a `.claude` repository into a new worktree, which starts with
  no `.claude/`.
- Whether the plugin's hooks run in a cloud session at all.

## Sources

All under `https://code.claude.com/docs/en/`, each with a Markdown twin at `<page>.md`. The index of every page is
`https://code.claude.com/docs/llms.txt`.

- `claude-directory`: the file reference and its Commit column, and what `~/.claude` holds
- `claude-projects`: what a Project and a classic project are, and what a cloud thread reads from a repository
- `glossary`: the `.claude` directory, auto memory and project trust entries
- `memory`: how `CLAUDE.md` and rules load, `@` imports, `AGENTS.md`, and where auto memory is stored
- `settings` and `settings-reference`: where each settings file is read, `autoMemoryDirectory`, `plansDirectory`
- `permissions` and `permission-modes`: working directories, trust, path patterns, protected paths
- `skills`: where skills load, frontmatter, `allowed-tools`, what returns after a compaction
- `hooks` and `hooks-guide`: the events, the `if` field, the input and output of `PreToolUse`
- `sub-agents`: memory scopes, and what a subagent loads when it starts
- `mcp`: the `local`, `project` and `user` scopes
- `worktrees`: what a worktree shares with the main checkout
- `plugins/components`, `plugins/cli-reference`: plugin hooks, `--scope` and its default for each command
- `plugins/loading`: the three stages of a plugin, `@skills-dir`, and a plugin enabled in project settings but not
  installed
