# Reference for the claude-directory skill

What the skill rests on. The documentation pages were read on 2026-12-01 with Claude Code 2.1.332, and the git
behaviour was tested the same day with git 2.51 on Windows and git 2.43 on Linux. Claude Code changes often, so
read a page again before relying on a line here.

## Contents

- [The three senses of "project"](#the-three-senses-of-project)
- [Where Claude Code looks for each file](#where-claude-code-looks-for-each-file)
- [The states](#the-states)
- [The quickstart's actions](#the-quickstarts-actions)
- [The hooks](#the-hooks)
- [What git does with a .claude repository](#what-git-does-with-a-claude-repository)
- [Not yet tested in a live session](#not-yet-tested-in-a-live-session)
- [Sources](#sources)

## The three senses of "project"

The documentation uses one word for three things, and a page that uses one sense seldom names the others:

| Written as | What it is | Where it is defined |
|---|---|---|
| project, in lower case | The directory of code a session works in. The sense of `your-project/`, of project settings, of `claude purge` | Nowhere in one sentence. The glossary has no entry for it |
| Project, on claude.ai/code | One ongoing conversation in which Claude coordinates threads of work. Each thread is a session, in the cloud unless it is run on the user's computer | `claude-projects` |
| classic project | The earlier kind in claude.ai chat and Cowork: a group of conversations and reference files, with no threads | `claude-projects`, in passing |

The skill, the rule file and the hooks mean the first. Two pages use the second sense inside text about the
first: the table of where skills load speaks of a project's cloud threads, and the MCP page of sessions outside a
project's threads.

The senses meet in one place. A Project's cloud thread starts from a clone of each repository it is given, and
from that clone it loads `CLAUDE.md`, `.claude/CLAUDE.md`, `.claude/rules/`, and the skills, subagents and
commands under `.claude/`. It does not load `.mcp.json` servers, or the hooks, permission rules and `env` of
`.claude/settings.json`. With `.claude/` kept in a repository of its own, the project's repository carries none of
those files, so a cloud thread gets none of them.

## Where Claude Code looks for each file

Each feature finds the project, in the first sense, in its own way:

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

They agree only for a session that starts at the root of a git repository, which is the skill's definition.

Three more facts decide where things can live:

- `autoMemoryDirectory` takes an absolute path or one that starts with `~/`, never one relative to the project. So
  the setting that keeps memory in `.claude/memory/` names this machine's path, and belongs in
  `settings.local.json`.
- `plansDirectory` is relative to the project's root, so `.claude/settings.json` can hold it.
- A skill's body is in context only once the skill is invoked, and after a compaction only its first 5,000 tokens
  return. A rule file with no `paths:` loads at every session start, is read again after a compaction, and loads
  into subagents, apart from Explore, Plan and those that set `omitClaudeMd`. That is why the routing table is in
  `.claude/rules/claude-directory.md` as well as in the skill.

`.claude/memory/` and `.claude/plans/` are plain names because what they hold is Claude Code's own: its auto
memory and its plan files, each sent there by a setting. The documentation gives neither folder a meaning of its
own under a project's `.claude/`.

## The states

`sh scripts/quickstart.sh status` prints one of these as `state`:

| State | When |
|---|---|
| `not-a-repository` | No git repository holds the directory, or git is not installed |
| `home-directory` | The repository's root is the home directory |
| `global-config-dir` | The repository lies in `~/.claude`, or in `CLAUDE_CONFIG_DIR` when that is set |
| `unsupported` | `.claude` is a symbolic link, a file, or a submodule that `.gitmodules` names |
| `init-required` | There is no `.claude/`, or it is a plain folder, or it is a repository with no commit yet |
| `set-up` | `.claude/` is a repository of its own with a commit |

A start inside `.claude/` resolves to the project around it, because `git rev-parse --show-toplevel` there names
`.claude` itself. A start inside a worktree resolves to the main checkout, and `worktree` is printed too.

## The quickstart's actions

`plan` lists them in this order, and `apply` runs the ones the plan listed. An optional action can be left out with
`--skip`.

| Action | What it does | Optional |
|---|---|---|
| `history` | `git subtree split --prefix=.claude` in the project, so the commits that touched `.claude/` become the new repository's history. Listed when the project tracks files there and git has `subtree` | Yes |
| `init` | Creates `.claude/` when it is missing, and runs `git init` in it. What the folder holds stays in place | No |
| `untrack` | `git rm -r --cached .claude` in the project. The files stay on disk, and the removal is staged | No |
| `gitlink` | Takes a `.claude` submodule entry that has no `.gitmodules` mapping out of the project's index | No |
| `exclude` | Adds `.claude/` to the project's `.git/info/exclude` | No |
| `runtime-exclude` | Adds to `.claude/.git/info/exclude` the paths listed below, and any repository kept inside `.claude/` | No |
| `claude-md` | Moves a root `CLAUDE.md` to `.claude/CLAUDE.md`, and puts `../` before each relative `@import` that names a file | Yes |
| `base` | Creates what is missing of: the rule file, `settings.json`, `CLAUDE.md`, and a `.gitkeep` in `skills`, `agents`, `workflows`, `output-styles`, `commands` and `agent-memory` | Yes |
| `local-settings` | Sets `autoMemoryDirectory` in `.claude/settings.local.json` to `<project>/.claude/memory`, and keeps the file's other keys. When the setting named another directory that holds memory, that memory comes along: moved when the directory is under `.claude/`, copied when it is anywhere else | Yes |
| `global-memory` | Copies this project's memory into `.claude/memory/` from `~/.claude/projects/<project>/memory/` | Yes |
| `agent-memory` | Switches the project's subagents from `memory: user` to `memory: project`, and copies their memory from `~/.claude/agent-memory/` | Yes |
| `gitignore` | Removes the lines of the project's `.gitignore` that speak of `.claude`. A block that held nothing else goes with its comments | Yes |
| `pre-push` | Puts a check in `.claude/.git/hooks/pre-push`. Not listed when `core.hooksPath` is set, since the hook would not run | Yes |
| `commit` | Commits in `.claude`'s repository. A repository that began in this run takes everything the folder holds. One that was set up already takes only what the run wrote | No |

What the actions hold to:

- What exists is material to migrate. A memory setting that names any directory but `.claude/memory/` is pointed
  there, whatever it named, and the script keeps no existing layout as it found it.
- Nothing under `~/.claude` is changed or deleted, and nothing outside the project is. Memory found there is
  copied, and the originals stay. Memory found under `.claude/` is moved, and the folders that empties are removed.
- Nothing is committed in the project's repository. `untrack`, `gitlink` and `claude-md` stage a removal, and
  `gitignore` changes the working file.
- A copy or a move never replaces a file. A memory index gains the lines it lacks, and any other file that
  differs lands beside the existing one as `<name>.from-elsewhere`.
- Memory in a directory that is a git repository of its own is left where it is, with the setting that names it,
  and the plan says so.
- An existing `settings.json` is left as written. When it lacks `plansDirectory`, the plan says so under what is
  left to judgment.
- The base files are fixed text from `assets/`. The script writes nothing a model composed.

The base `CLAUDE.md` starts with `@../AGENTS.md` when the project has an `AGENTS.md`, because Claude Code stops
reading `AGENTS.md` on its own once any `CLAUDE.md` exists.

The paths `runtime-exclude` writes are `worktrees/`, `scheduled_tasks.lock`, `scheduled_tasks.json`,
`routines/.state/`, `checkpoints/`, `mailbox/`, `agent-registry.json`, `first-run`,
`assistant-daemon-state.json`, `.venv/` and `__pycache__/`. The first nine were read from one project's
`.git/info/exclude`, under a line that says `# claude-code-runtime`, with their `**/.claude/` prefix taken off. No
documentation lists them and it is not known what writes that block, so the list may be short of some. The last
two are there because a built environment under `.claude/` is never something to version.

## The hooks

`hooks/hooks.json` runs the same script in three modes. Each prints nothing and exits 0 when it has nothing to
say, and never stops a session by failing.

| Mode | Event | What it prints |
|---|---|---|
| `hook-session` | `SessionStart`, on every source | The project, its state, where auto memory is kept when that is not `.claude/memory/`, and whether the session is in a worktree or began below the root. The routing text too, when the session's checkout has no rule file |
| `hook-subagent` | `SubagentStart` | The project and the routing text, as `additionalContext`. It asks git the least of the three, since many subagents can start in one session |
| `hook-pretooluse` | `PreToolUse` for Edit and Write under `~/.claude/**`, and for the three `claude` commands below | A `deny` with a reason that names the project's place |

`hook-pretooluse` refuses:

- An Edit or Write to `~/.claude/CLAUDE.md`, `~/.claude/settings.json`, or anything in `skills/`, `agents/`,
  `rules/`, `commands/`, `output-styles/` or `workflows/` there.
- An Edit or Write to an installed copy: `~/.claude/plugins/cache/`, `marketplaces/`, `synced/`, or
  `~/.claude/skills/synced/`.
- `claude mcp add` without `--scope project`, and `claude plugin install` or `claude plugin marketplace add`
  without `--scope project` or `--scope local`.

It lets through everything else under `~/.claude`, such as `keybindings.json`, `themes/`, plan files, the default
memory directory, and `agent-memory/`, where a subagent the user keeps for every project writes what it learns. A
project's own subagent that still says `memory: user` is caught by the quickstart's `agent-memory` action instead.
It says nothing outside a project. With `P4_TEMPORTAL_GLOBAL_WRITES=ask` in the environment, for example in a
settings file's `env`, it answers `ask` instead of `deny`, so the user decides each time.

The `if` filters in `hooks.json` name `~/.claude`, so with `CLAUDE_CONFIG_DIR` set elsewhere the Edit and Write
filters do not fire. On Windows without Git Bash, Claude Code runs hook commands through PowerShell, where `sh` is
not found, and the hooks report an error instead of running. On Windows a session or subagent start costs about
0.6 seconds, since each of the script's steps starts a process.

## What git does with a .claude repository

Tested in scratch repositories:

- The project's `git status` lists `.claude/` as untracked until it is excluded.
- The project's `git add -A` fails while `.claude`'s repository has no commit, with
  `'.claude/' does not have a commit checked out`. Once it has one, `git add -A` stages `.claude` as a submodule
  entry with no `.gitmodules` mapping. The line `.claude/` in `.git/info/exclude` prevents both, and makes an
  explicit `git add .claude` refuse.
- `.claude/*` with `!.claude/skills/` in a `.gitignore` does not hide a `.claude` repository.
- Inside `.claude`'s repository the usual patterns do not apply: `**/.claude/settings.local.json` in the global
  excludes does not match `settings.local.json` there, and the project's `.git/info/exclude` is not read. Hence
  `runtime-exclude`.
- `git worktree add` in the project gives a checkout with no `.claude/`.
- `git clean -fdx` and `git stash -u` in the project skip a `.claude` repository. `git clean` needs `-ff` to
  remove it.
- After the removal of tracked `.claude/` files is committed and another clone pulls it, that clone's copies of
  those files are deleted.

`lbiza/tests/p4-temportal/quickstart.test.sh` in the plugin's repository holds these and the script's other
behaviours as checks, for `sh` and `dash`.

## Not yet tested in a live session

The script, the hook modes and the pre-push check were tested by feeding them the input the documentation
describes. These need a Claude Code session with the plugin enabled, which was not run:

- Whether a session started at the project's root applies `.claude/settings.json` without a second trust prompt
  when `.claude/` is a repository of its own. A changelog entry says nested repositories no longer inherit trust
  from a parent.
- Whether Claude Code still treats `.claude/settings.local.json` as the user's own file. From the project's
  repository git reports the file as unknown, which is what an untracked file looks like.
- Whether the `if` filters `Edit(~/.claude/**)` and `Write(~/.claude/**)` fire as written on every platform.
- Whether Claude Code keeps `permissions.blockReadsOutsideWorkingDirectories` and
  `permissions.blockWritesOutsideWorkingDirectories` from stopping memory in the directory the local settings
  name. The documentation says a directory chosen by a tracked settings file is refused, so both stay off.
- Whether the plugin's hooks run in a cloud session at all.

## Sources

All under `https://code.claude.com/docs/en/`, each with a Markdown twin at `<page>.md`:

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
- `plugins/components`, `plugins/loading`, `plugins/cli-reference`: plugin hooks, plugin files on disk, `--scope`
