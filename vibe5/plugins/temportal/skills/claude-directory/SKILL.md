---
name: claude-directory
description: >-
  Decides where a Claude Code file belongs for the active repo, and sets that repo up without waiting to be asked.
  The active repo is the main git repository being worked on in the active directory, which is what Claude Code
  calls the project. Its CLAUDE.md, rules, settings, skills, subagents, workflows, memory and plans live in a
  .claude/ directory that is a git repository of its own, and never in ~/.claude. Use this skill whenever you are
  about to create, move or edit CLAUDE.md, a rule, settings.json, settings.local.json, .mcp.json, a skill, a
  subagent, a hook, a workflow, an output style or memory; whenever the question is "project or global?", "where
  does this go?", "should this be committed?" or "which repository?", also for a file inside a skill or a plugin
  cloned into .claude/skills/; whenever "project", "project scope" or "what this session has" needs to be read as
  something that can be pointed at; whenever a session-start note says the active repo's Claude Code files have no
  repository of their own yet, or that its rule file or its memory setting is behind; and whenever the user asks to
  set up, initialize, migrate or tidy .claude, even if they do not name this skill. A Project on claude.ai/code and
  a classic project in claude.ai chat are other things.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" *)
---

# Where the active repo's Claude Code files belong

Claude Code's documentation says "project" for a directory of code without defining it, and it looks for that
project's files in different places: auto memory and trust follow the git repository, `.claude/settings.json` is
read only from the directory a session starts in, and skills are found from that directory up to the repository's
root. Those places are one and the same only when a session starts at the root of a git repository. This skill
names that repository **the active repo** and settles everything on it, so that nothing meant for one repo ends up
in `~/.claude`, and so that it is always clear which repository a change belongs to.

The script supplies the facts and makes the changes. You do the judging, and you act on it in the turn you are in.
Nothing here waits for the user's word, and what makes that safe is in the script: see [The
quickstart](#the-quickstart).

## The active repo

**The active repo is the main git repository being worked on in the active directory**, the directory the session
works in. A directory can be inside more than one repository, and the main one is meant:

- In a worktree, it is the main checkout.
- Inside `.claude/`, it is the repository around `.claude/`. It is not `.claude`'s own repository, and not a skill
  or a plugin cloned into `.claude/skills/`.
- In a nested repository or a submodule that is not under `.claude/`, it is that repository, since that is the one
  being worked on.
- A directory with no git repository has no active repo, and neither has the home directory or anything under
  `~/.claude`. Only git counts: under any other version control, Claude Code itself falls back to the directory a
  session starts in.

Where Claude Code, its documentation or a plugin says "project", read the active repo:

| Claude Code says | Read it as |
|---|---|
| project, `your-project/`, the project root | The active repo, and its root |
| project scope, project settings, `--scope project` | The active repo's `.claude/settings.json`, and for an MCP server its `.mcp.json` |
| local scope, `--scope local` | The active repo's `.claude/settings.local.json` |
| user scope, global | `~/.claude`, which reaches every repo on this machine |
| `memory: project` | `.claude/agent-memory/<name>/` in the active repo |
| `~/.claude/projects/<project>/` | The folder Claude Code names after the active repo's path |
| `${CLAUDE_PROJECT_DIR}` | The directory the session started in, which is the active repo's root only when the session started there |
| the running session, what this session has | What the active repo's `.claude/` holds: see the next section |

The documentation uses the same word for two other things, which this skill is not about:

- **A Project**, on claude.ai/code: one ongoing conversation in which Claude coordinates threads of work, each
  thread a session of its own. Its instructions and settings are kept on claude.ai, not in `.claude/`.
- **A classic project**, in claude.ai chat and Cowork: a group of conversations and reference files.

When the user speaks of a Project's threads, coordinator or instructions, or of a classic project, the tables here
do not apply. When their words fit more than one sense, take the one the work at hand points to, say in a line
which one you took, and go on. The one place the senses meet is what a Project's cloud threads read from a
repository, which is under [What this cannot do](#what-this-cannot-do).

## What the active repo has

What the active repo has is what its `.claude/` holds: its skills, plugins, settings, rules, memory and plans. What
a session lists is something else. It also holds what `~/.claude` and the app bring, it lacks what this machine has
not fetched, and it is as old as the session's start or its last reload. So:

- **Read it from `.claude/`.** A skill the active repo has is a folder in `.claude/skills/`. A plugin it has is a
  key under `enabledPlugins` in `.claude/settings.json` or `.claude/settings.local.json`, or a folder in
  `.claude/skills/` that holds a `.claude-plugin/plugin.json`. `status` below names the repositories `.claude/`
  holds.
- **Read it again before saying what is there.** The user and other sessions change the repo between turns, so
  what a file held when it was last read is not what it holds now. `status` and `plan` read everything anew each
  time, and `apply --plan` refuses a plan that has changed since it was listed.
- **What is there is not the design.** A file that one checkout keeps to itself, such as `settings.local.json` or
  `.git/info/exclude`, says what that checkout holds and not what the layout should be. The layout is the table
  below, and what exists and does not fit it is material to migrate.
- **A session can lack what `.claude/` declares.** A marketplace plugin that `.claude/settings.json` enables is
  fetched for each machine, into `~/.claude/plugins/`, and loads only once it is installed there:
  `claude plugin install <name>@<marketplace> --scope project`, then `/reload-plugins`. A clone under
  `.claude/skills/` is on one machine only. Neither makes the settings wrong.

## Where a change belongs

| The change is | It belongs in | Repository |
|---|---|---|
| An instruction or convention for this codebase | `.claude/CLAUDE.md`, or a topic file in `.claude/rules/` | `.claude` |
| A permission, hook or environment variable for this codebase | `.claude/settings.json` | `.claude` |
| A plugin's setting for the active repo, such as where skillex keeps its copy of an upstream | The `env` block of `.claude/settings.json`, or of `.claude/settings.local.json` for one person | `.claude` |
| A skill, subagent, workflow or output style written for this codebase | The folder of that name under `.claude/` | `.claude` |
| A skill or a plugin cloned from an upstream repo | `.claude/skills/<name>/`, which is a git repository of its own with upstream as its `origin` | The clone |
| Turning such a clone's plugin on or off | `"<name>@skills-dir"` under `enabledPlugins` in `.claude/settings.local.json`, with `claude plugin enable` or `disable` and `--scope local` | `.claude` |
| What a plugin records about the active repo, such as skillex's rubric | The path that plugin names under `.claude/`, written with the plugin's own command and not by hand | `.claude` |
| What one of the active repo's subagents learns | `.claude/agent-memory/<name>/`, with `memory: project` in its frontmatter | `.claude` |
| A personal override or approval for the active repo | `.claude/settings.local.json` | `.claude` |
| Memory and plans for the active repo | `.claude/memory/` and `.claude/plans/` | `.claude` |
| An MCP server the codebase needs | `.mcp.json` at the active repo's root, with `claude mcp add --scope project` | The active repo |
| Source, documentation, CI, `.worktreeinclude`, `AGENTS.md` | The active repo's own tree | The active repo |
| A change to an installed plugin or a synced skill | Its source repository, not the copy under `~/.claude/` | Its own |
| A preference the user wants in every repo | `~/.claude/`, and only when the user asks for that | None |

Three things follow:

- A change under `.claude/` is committed in `.claude`'s repository (`git -C .claude add`, `git -C .claude commit`),
  never in the active repo.
- A folder under `.claude/` that holds a `.git` of its own is not `.claude`'s to commit. Work on a cloned skill or
  plugin is committed in the clone, and `.claude`'s repository leaves the clone alone through its
  `.git/info/exclude`. When it is not plain which repository a file is in, git says:
  `git -C <the file's folder> rev-parse --show-toplevel`.
- A write to `~/.claude` is for what the user has said they want in every repo. When they have not said so, write
  it in the active repo's `.claude/` and say so in a line. They can ask for it everywhere.

## Find out where the active repo stands

Run this first, with the Bash tool. It reads and changes nothing:

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" status
```

It prints `key=value` lines, and `state` decides what comes next:

| `state` | It means | What to do |
|---|---|---|
| `set-up` | `.claude/` is its own repository | Follow the table above. When `plan_actions` is not `0`, something is missing or behind: `apply --now`. |
| `init-required` | The active repo has no `.claude/`, or has one that is not a repository of its own yet | `apply --now`, before writing any Claude Code file, so the file lands in the right repository from the start. |
| `not-a-repository`, `home-directory`, `global-config-dir` | There is no active repo here | Create no `.claude/` here, and do not fall back to `~/.claude`. Say that the directory has no repository of its own and that `git init` would give it one. Running `git init` is the user's to do. |
| `unsupported` | `.claude` is a symbolic link, a file, or a registered submodule | Leave it as it is, and tell the user what `reason` says. |

`active_repo` is the active repo's root, also when the script is run from inside `.claude/` or from a clone in it.
`claude_repos` names the repositories `.claude/` holds, each of which takes its own commits.

When `worktree` is printed, or the session began below `active_repo`, `.claude/settings.json` and its hooks are not
loaded in this session. Say so: the fix is to start the session at the active repo's root, or to move there with
`/cd`.

The script needs `sh` and `git`. On Windows it runs under Git Bash, which Git for Windows brings. Where there is
no `sh`, it cannot run: say so, and follow the table by hand.

## The quickstart

The quickstart brings the active repo to this layout. What already exists is material to migrate, not something to
build around: an existing `.claude/` folder becomes the repository's content, the files the active repo tracks
under `.claude/` move over with their history, a root `CLAUDE.md` moves in, and memory kept anywhere else is
brought into `.claude/memory/`: moved when it lies under `.claude/`, copied when it lies outside it.

1. **Apply.** `sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" apply --now` lists the plan and makes it: the actions
   in order, then the matters left to judgment, which it never touches, then what stays where it is. It does not
   wait for the user. What makes that safe is what the script holds to:
   - Nothing under `~/.claude` is changed or deleted, and nothing outside the active repo is. Memory found there
     is copied, and the originals stay.
   - Nothing is committed in the active repo. What changes there is staged or left in the working tree, by
     `untrack`, `gitlink`, `claude-md` and `gitignore`, and `apply` says which.
   - A copy or a move never replaces a file. A file that differs lands beside the one that is there.
   - The rule file is rewritten only when a commit in `.claude`'s repository holds the text it had.
   - A `.claude` that is a symbolic link, a file or a registered submodule is left alone.
   - An action that fails stops the run, and the ones after it do not run. `plan` lists what is left.
2. **Report**, in a line or two: what was set up or migrated, and what `apply` printed about the active repo.
   Committing and pushing what was staged there is the user's to do, because once the removal of tracked
   `.claude/` files is pushed, every other clone that pulls it loses its copies. The user did not see any of this
   before it happened, so the report is how they learn of it.
3. **Look first only when the user asks to.** `plan` changes nothing and lists the same plan with an id.
   `apply --plan <id>` makes it only while the plan is still that one, and refuses when something changed since
   it was listed. `--skip id,id` leaves out actions marked `[optional]`, with `--now` too.
4. **Settle what was left to judgment.** Act where the change is inside `.claude/`, whose history can undo it.
   Where it would take something out of `~/.claude`, or change what the active repo tracks, name it in the report
   and leave it:
   - *The existing `settings.json` sets no `plansDirectory`.* Add the key the plan names, so plans stop going to
     `~/.claude/plans`.
   - *Both `CLAUDE.md` and `.claude/CLAUDE.md` exist.* Claude Code loads both, and both stay. Say so.
   - *`@` references that name no file.* They stay as written. Check that each still means what it meant, and name
     the ones that do not.
   - *The rule file differs and no commit holds its text.* It stays: someone's change is in it. Once a commit
     holds it, the next `apply` rewrites it, so a rule of the repo's own goes in another file in `.claude/rules/`.
   - *Memory that is a git repository of its own.* It stays where it is, and so does the setting that names it.
   - *Files under `~/.claude` that name the active repo's path.* Read each. Name the ones that are for this repo
     alone, with the folder under `.claude/` each belongs in. They stay where they are.
   - *`.claude/` folders below the root.* They load for work in those folders, and they stay.
   - *MCP servers added at the default scope.* The plan cannot list these: they are in `~/.claude.json` beside the
     account's details, which the script does not read. `claude mcp list` shows them. Name the ones the codebase
     calls for. Adding one to `.mcp.json` changes what every clone of the active repo loads, so it follows the
     user's word, and one that carries a credential is never added.

A second `plan` after a clean apply says that apply would do nothing. Run with `--repo <dir>` to look at an active
repo other than the one the session is in.

## What goes to `~/.claude` unless it is told otherwise

| What | Where it goes by default | What keeps it in the active repo |
|---|---|---|
| Auto memory | `~/.claude/projects/<project>/memory/` | `autoMemoryDirectory` in `.claude/settings.local.json`, which the quickstart points at `.claude/memory/`. The value is an absolute path, so on another machine the quickstart sets it again |
| Plan files | `~/.claude/plans` | `"plansDirectory": ".claude/plans"` in `.claude/settings.json` |
| `claude mcp add` | `~/.claude.json` | `--scope project`, which writes `.mcp.json`. That file is tracked by the active repo, so a server whose credentials are private stays at the default scope, added by the user |
| `claude plugin install`, `claude plugin marketplace add` | `~/.claude/settings.json` | `--scope project` or `--scope local` |
| A subagent with `memory: user` | `~/.claude/agent-memory/<name>/` | `memory: project` |
| A saved workflow, a new skill, subagent or rule | Wherever it is saved | The matching folder under `.claude/` |

The plugin's hook refuses an Edit or Write under `~/.claude` that has a place in the active repo, and the three
commands above when they lack the scope. Its reason names the active repo's place: write there, and go on. When a
refusal stands in the way of something the user asked for in every repo, tell them: the write is theirs to make,
or they can set `P4_TEMPORTAL_GLOBAL_WRITES=ask` to be asked each time instead.

## What this cannot do

- Session transcripts, prompt history, trust decisions and `/config` choices always go to `~/.claude`. Only
  `CLAUDE_CONFIG_DIR` moves them, and it moves all of `~/.claude` at once.
- A shell command can still write under `~/.claude`. The hook reads Edit and Write calls and the three commands
  above, and nothing else. Claude Code's sandbox is what limits where shell commands write.
- A worktree is a checkout of the active repo, which does not carry `.claude/`. There, Claude Code still loads
  skills, subagents and commands from the main checkout, but not rules or settings, so the session-start note
  carries the table instead.
- A cloud session, such as a thread of a Project on claude.ai/code, starts from a clone of the active repo and has
  no main checkout to fall back on. So it has nothing of `.claude/`: no `CLAUDE.md`, rules, skills, subagents or
  commands. Hooks and permission rules in `settings.json` and servers in `.mcp.json` do not load in a cloud thread
  in any case. What a cloud session needs has to be in a repository it clones.
- Sharing `.claude/` takes a remote of its own: `git -C .claude remote add origin <url>`. Its pre-push check
  refuses a push whose commits hold credential-like values, since local settings and memory can hold them. On
  another machine, clone that repository into the active repo as `.claude` and run the quickstart, which fits it
  in. The clones under `.claude/skills/` do not come with it: each is a repository of its own, and the plugin that
  made them, such as skillex, makes them again from what `.claude/` records.
- The rule file tells a session all of this only once the plugin is loaded there. A plugin that
  `.claude/settings.json` enables loads on a machine after it is installed on that machine.

## More

[references/reference.md](references/reference.md) holds what this rests on: what "project" is read as, where
Claude Code looks for each file, what `.claude/` holds once plugins work in it, each quickstart action and what it
writes, the git behaviour that was tested, what was seen in a live session and what was not, and the documentation
pages with the date they were read. Read it when a case is not covered here, or before changing the script.
