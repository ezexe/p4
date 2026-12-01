---
name: claude-directory
description: >-
  Decides where a Claude Code file belongs for the project being worked in, and sets that project up. A project is
  the root of a git repository; its CLAUDE.md, rules, settings, skills, subagents, workflows, memory and plans live
  in a .claude/ directory that is a git repository of its own, and never in ~/.claude. Use this skill whenever you
  are about to create, move or edit CLAUDE.md, a rule, settings.json, settings.local.json, .mcp.json, a skill, a
  subagent, a hook, a workflow, an output style or memory; whenever the question is "project or global?", "where
  does this go?", "should this be committed?" or "which repository?"; whenever a session-start note says a
  project's Claude Code files have no repository of their own yet; and whenever the user asks to set up,
  initialize, migrate or tidy .claude, even if they do not name this skill. "Project" here means a repository of
  code, not a Project on claude.ai/code or a classic project in claude.ai chat.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" *)
---

# Where a project's Claude Code files belong

Claude Code's documentation uses "project" for a directory of code without defining it, and it looks for that
project's files in different places: auto memory and trust follow the git repository, `.claude/settings.json` is
read only from the directory a session starts in, and skills are found from that directory up to the repository's
root. Those places are one and the same only when a session starts at the root of a git repository. This skill
settles on that, so that nothing meant for one project ends up in `~/.claude`, and so that it is always clear
which repository a change belongs to.

## Which "project" this is

The documentation uses the word for three different things, and a page that uses one rarely says which. This
skill is about the first only:

- **A project**, in lower case: the directory of code a session works in. This is the sense of `.claude/` "in
  your project", of project settings, and of `claude purge`. It is what the rest of this skill means.
- **A Project**, on claude.ai/code: one ongoing conversation in which Claude coordinates threads of work, each
  thread a session of its own. Its instructions and settings are kept on claude.ai, not in `.claude/`.
- **A classic project**, in claude.ai chat and Cowork: a group of conversations and reference files.

When the user speaks of a Project's threads, coordinator or instructions, or of a classic project, the table
below does not apply. Say which sense you take them to mean, and ask when it is unclear. The one place the senses
meet is what a Project's cloud threads read from a repository, which is under [What this cannot
do](#what-this-cannot-do).

## The definition

- **A project is the root of a git repository.** In a worktree, the project is the main checkout. A nested
  repository or a submodule is a project of its own. A directory with no repository is not a project, and neither
  is the home directory or anything under `~/.claude`. Only git counts: under any other version control, Claude
  Code itself falls back to the directory a session starts in.
- **A project's Claude Code files live in `.claude/`, which is a git repository of its own.** The project's
  repository leaves that directory alone through one line in its `.git/info/exclude`, so no `.gitignore` is
  involved. `.claude`'s repository versions the local settings and the memory too. It leaves out only what Claude
  Code writes while it runs, such as `worktrees/`.
- **`~/.claude` holds what the user wants in every project**, and nothing that belongs to one.

## Where a change belongs

| The change is | It belongs in | Repository |
|---|---|---|
| An instruction or convention for this codebase | `.claude/CLAUDE.md`, or a topic file in `.claude/rules/` | `.claude` |
| A permission, hook or environment variable for this codebase | `.claude/settings.json` | `.claude` |
| A skill, subagent, workflow or output style for this codebase | The folder of that name under `.claude/` | `.claude` |
| What one of this project's subagents learns | `.claude/agent-memory/<name>/`, with `memory: project` in its frontmatter | `.claude` |
| A personal override or approval for this project | `.claude/settings.local.json` | `.claude` |
| Memory and plans for this project | `.claude/memory/` and `.claude/plans/` | `.claude` |
| An MCP server the codebase needs | `.mcp.json` at the project's root, with `claude mcp add --scope project` | The project's |
| Source, documentation, CI, `.worktreeinclude`, `AGENTS.md` | The project's own tree | The project's |
| A change to an installed plugin or a synced skill | Its source repository, not the copy under `~/.claude/` | Its own |
| A preference the user wants in every project | `~/.claude/`, and only when the user asks for that | None |

Two things follow. A change under `.claude/` is committed in `.claude`'s repository (`git -C .claude add`,
`git -C .claude commit`), never in the project's. And a write to `~/.claude` needs the user to have said they want
the thing in every project: when they have not said so, ask before writing there.

## Find out where you are

Run this first, with the Bash tool. It reads and changes nothing:

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" status
```

It prints `key=value` lines, and `state` decides what comes next:

| `state` | It means | What to do |
|---|---|---|
| `set-up` | `.claude/` is its own repository | Follow the table above. When `plan_actions` is not `0`, something is missing: run the quickstart. |
| `init-required` | The project has no `.claude/`, or has one that is not a repository of its own yet | Run the quickstart before writing any Claude Code file, so the file lands in the right repository from the start. |
| `not-a-repository`, `home-directory`, `global-config-dir` | This is not a project | Create no `.claude/` here, and do not fall back to `~/.claude`. Say that the directory has no repository of its own and that `git init` would make it a project. Running `git init` is the user's decision. |
| `unsupported` | `.claude` is a symbolic link, a file, or a registered submodule | Leave it as it is, and tell the user what `reason` says. |

When `worktree` is printed, or the session began below `project`, `.claude/settings.json` and its hooks are not
loaded in this session. Say so: the fix is to start the session at the project's root, or to move there with `/cd`.

The script needs `sh` and `git`. On Windows it runs under Git Bash, which Git for Windows brings. Where there is
no `sh`, it cannot run: say so, and follow the table by hand.

## The quickstart

The quickstart brings a project to this layout. What already exists is material to migrate, not something to build
around: an existing `.claude/` folder becomes the repository's content, the files the project's repository tracks
under `.claude/` move over with their history, a root `CLAUDE.md` moves in, and memory kept anywhere else is
brought into `.claude/memory/`: moved when it lies under `.claude/`, copied when it lies outside it.

1. **Plan.** `sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" plan` changes nothing. It lists the actions `apply`
   would take, in order, then the matters left to judgment, which `apply` never touches, then what stays where it
   is. Its last lines give the plan's id.
2. **Decide whether to ask first.** Each line states its own consequence. When no line changes the project's
   repository and none copies from outside the project, go straight to apply: nothing of the user's changes. That
   is the case for `init`, `exclude`, `runtime-exclude`, `base`, `pre-push` and `commit`, and for `local-settings`
   unless its line says it copies. When a line does change the project's repository (`history`, `untrack`,
   `gitlink`, `claude-md`, `gitignore`) or copies from outside the project (`global-memory`, `agent-memory`), show
   the user the plan and apply on their word, unless they have already asked for the migration. Quote the lines
   instead of rewording them.
3. **Apply.** `sh "${CLAUDE_SKILL_DIR}/scripts/quickstart.sh" apply --plan <id>` makes those changes and no
   others. It refuses when `<id>` is no longer the plan's id, which means something changed since the plan was
   read: plan again. `--skip id,id` leaves out actions marked `[optional]`.
4. **Report.** Say what was done, and pass on what `apply` printed about the project's repository. Changes there
   are staged or left in the working tree, never committed. Committing and pushing them is the user's to do,
   because once the removal of tracked `.claude/` files is pushed, every other clone that pulls it loses its copies.
5. **Go through what was left to judgment**, with the user:
   - *The existing `settings.json` sets no `plansDirectory`.* Add the key the plan names, so plans stop going to
     `~/.claude/plans`.
   - *Both `CLAUDE.md` and `.claude/CLAUDE.md` exist.* Claude Code loads both. Propose one merged file in `.claude/`.
   - *`@` references that name no file.* They stay as written. Check each one still means what it meant.
   - *Memory that is a git repository of its own.* It stays where it is, and so does the setting that names it.
     Bringing it into `.claude/memory/` is the user's call.
   - *Files under `~/.claude` that name this project's path.* Read each, and ask whether it is for every project
     or for this one. One for this project moves into the matching folder under `.claude/`.
   - *`.claude/` folders below the root.* They load for work in those folders, and they stay.
   - *MCP servers added at the default scope.* The plan cannot list these: they are in `~/.claude.json` beside the
     account's details, which the script does not read. `claude mcp list` shows them. One the codebase needs moves
     to `.mcp.json` with `--scope project` on the user's word, and never one that carries a credential.

A second `plan` after a clean apply says that apply would do nothing. Run with `--project <dir>` to look at a
project other than the one the session is in.

## What goes to `~/.claude` unless it is told otherwise

| What | Where it goes by default | What keeps it in the project |
|---|---|---|
| Auto memory | `~/.claude/projects/<project>/memory/` | `autoMemoryDirectory` in `.claude/settings.local.json`, which the quickstart points at `.claude/memory/`. The value is an absolute path, so on another machine the quickstart sets it again |
| Plan files | `~/.claude/plans` | `"plansDirectory": ".claude/plans"` in `.claude/settings.json` |
| `claude mcp add` | `~/.claude.json` | `--scope project`, which writes `.mcp.json`. That file is shared with the project's repository, so a server whose credentials are private stays at the default scope, added by the user |
| `claude plugin install`, `claude plugin marketplace add` | `~/.claude/settings.json` | `--scope project` or `--scope local` |
| A subagent with `memory: user` | `~/.claude/agent-memory/<name>/` | `memory: project` |
| A saved workflow, a new skill, subagent or rule | Wherever it is saved | The matching folder under `.claude/` |

The plugin's hook refuses an Edit or Write under `~/.claude` that has a place in the project, and the three
commands above when they lack the scope, and its reason names the project's place. When a refusal stands in the
way of something the user asked for in every project, tell them: the write is theirs to make, or they can set
`P4_TEMPORTAL_GLOBAL_WRITES=ask` to be asked each time instead.

## What this cannot do

- Session transcripts, prompt history, trust decisions and `/config` choices always go to `~/.claude`. Only
  `CLAUDE_CONFIG_DIR` moves them, and it moves all of `~/.claude` at once.
- A shell command can still write under `~/.claude`. The hook reads Edit and Write calls and the three commands
  above, and nothing else. Claude Code's sandbox is what limits where shell commands write.
- A worktree is a checkout of the project's repository, which does not carry `.claude/`. There, Claude Code still
  loads skills, subagents and commands from the main checkout, but not rules or settings, so the session-start
  note carries the table instead.
- A cloud session, such as a thread of a Project on claude.ai/code, starts from a clone of the project's
  repository and has no main checkout to fall back on. So it has nothing of `.claude/`: no `CLAUDE.md`, rules,
  skills, subagents or commands. Hooks and permission rules in `settings.json` and servers in `.mcp.json` do not
  load in a cloud thread in any case. What a cloud session needs has to be in a repository it clones.
- Sharing `.claude/` takes a remote of its own: `git -C .claude remote add origin <url>`. Its pre-push check
  refuses a push whose commits hold credential-like values, since local settings and memory can hold them. On
  another machine, clone that repository into the project as `.claude` and run the quickstart, which fits it in.

## More

[references/reference.md](references/reference.md) holds what this rests on: the three senses of "project",
where Claude Code looks for each file, each quickstart action and what it writes, the git behaviour that was
tested, what has not been tested in a live session, and the documentation pages with the date they were read.
Read it when a case is not covered here, or before changing the script.
