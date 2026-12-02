---
name: plugio
description: >-
  Keeps the active repo's rubric of the plugins in the anthropics/claude-plugins-official catalog, scored against
  the active repo at the newest commit of upstream's main branch, and git-clones the plugins the rubric says to
  clone into the active repo's .claude/skills/, reads each clone and enables the ones the work calls for, without
  waiting to be asked. The active repo is the git repo being worked in. Use this skill in the middle of a task,
  before doing the work by hand, whenever the task turns to a kind of work a ready-made plugin may cover and the
  active repo's .claude/skills/ has none for it: a language server for a language the repo is written in, an MCP
  server for a service the task has to reach such as GitHub, GitLab, Linear, Asana, Firebase, Terraform or a
  browser, a workflow such as code review, a pull request review, feature development or commits, building a
  plugin, a skill or an MCP server, and anything else the catalog has come to hold. Use it also whenever a
  session-start note says anthropics/claude-plugins-official moved past the rubric or past a cloned plugin, that
  the rubric says to clone a plugin that is not here, or that the active repo has no rubric yet; whenever the user
  asks which of the catalog's plugins would help this repo, asks to clone, pull, enable, disable or update one of
  them, or asks what changed upstream; and whenever .claude/plugio/rubric.md or a plugin's clone under
  .claude/skills/ is about to be read or changed, even if the user does not name this skill.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" *)
---

# The active repo's rubric of upstream plugins

**The active repo** is the git repo being worked in: the one the session's directory is inside, and its main
checkout when that directory is a worktree. Everything below is about that repo.

The repo at https://github.com/anthropics/claude-plugins-official holds a catalog of plugins, one entry each in
its `.claude-plugin/marketplace.json`. An entry whose files are in the catalog's own repo, under `plugins/` or
`external_plugins/`, is a **near** entry. An entry that points at another repository is a **far** entry. At
commit `9555ab2` the catalog held 316 entries: 55 near and 261 far.

This skill keeps a **rubric** for the active repo: one row for each near entry, and one for each far entry that
was scored, with a score for how useful the plugin is here, written at the commit upstream's `main` branch
pointed to. When that commit moves, the entries that changed are scored again. A plugin the rubric says to clone
is cloned with `git clone` into the active repo's `.claude/skills/<name>/`, where Claude Code loads it once it is
enabled.

The script supplies the facts and runs git. You do the judging, and you act on it, in the turn you are in: a
plugin you score as `clone` is cloned, it arrives disabled, you read it, and you enable it when the work calls for
it and nothing you read speaks against it. Nothing here waits for the user's word. Decide on what you know, or on
what you looked up when you did not know, and say in a line what you did and why. The user is watching, and stops
or redirects you when you are off, so a question that only hands them the decision is a pause they did not ask
for. Ask one only where the user alone holds the answer.

| Path | What it is | Who writes it |
|---|---|---|
| `.claude/plugio/rubric.md` | The upstream commit the rows were written at, a row for each near entry and for each far entry that was scored, and the last search of the far ones | The script's `score` |
| `.claude/plugio/upstream.git` | The kept copy of the catalog's repo, where `PLUGIO_CACHE` says so | The script |
| `.claude/skills/<name>/` | A plugin's clone: a git repo of its own, with its source repository as `origin` | The script's `apply`, and anyone who edits the plugin |
| `.claude/settings.local.json` | Under `enabledPlugins`, `"<name>@skills-dir": false` for a clone not yet enabled, and `true` for one that is. It is the local file because a clone is on this machine only | The `claude` command, called by `apply`, which commits the change where `.claude`'s repo tracks the file |

## What a plugin's clone is

- **It is made by `git clone`**, and its `origin` is the repository its catalog entry names. For a near entry
  that is the catalog's repo. For a far entry it is another repository, most often a third party's. It keeps
  `origin`, so `git fetch` and `git log` work in it as in any clone.
- **It follows the commit the catalog pins**, not a branch's head. A far entry names a commit of its repository,
  and a clone is made at that commit. A near entry's pin is the catalog's own commit. A pull fetches the commit
  the catalog now pins.
- **Its files are the plugin's folder, at its root.** An entry may keep its plugin in a folder of its repository,
  and Claude Code reads one from the root of `.claude/skills/<name>/`. So the clone's branch does not check out
  the pinned commit. It checks out a commit made from that commit's tree of the plugin's folder, and the ref
  `refs/plugio/upstream` follows those commits. Where the entry names no folder, the folder is the whole
  repository.
- **It holds a `.claude-plugin/plugin.json`.** Claude Code loads a folder under `.claude/skills/` that holds that
  file as the plugin `<name>@skills-dir`, in place and with no install. Where the entry's repository has none,
  the entry is the manifest: the script writes the file from the entry's fields and commits it in the clone. That
  commit is the clone's own work, and a pull merges past it.
- **It may be edited.** Changes and commits made in the clone are the active repo's own work on the plugin. A
  pull merges upstream's changes with them, by `git merge`. A merge that conflicts is undone and reported, and
  the clone is as it was.
- **The repo around it leaves it alone**, through one line in that repo's `.git/info/exclude`: `.claude`'s own
  repo where `.claude/` is one, and the active repo where it is not. So a clone is on this machine only. The
  rubric is what travels: on another machine, `plan` lists the same clones to make.
- **It arrives disabled.** A plugin can bring hooks and MCP servers, and most of the catalog is third parties'
  code. A plugin in `.claude/skills/` is on unless a setting says `false`, so before it clones, `apply` runs
  `claude plugin disable <name>@skills-dir --scope local` from the active repo's root, which writes
  `"<name>@skills-dir": false` to `.claude/settings.local.json`. Where the `claude` command is not found, nothing
  is cloned. Where the clone's own manifest gives the plugin another name than its entry does, that name is
  disabled too. Claude Code does not load a clone until it is enabled, and you enable it once you have read it:
  see [Clone, read, enable and pull](#clone-read-enable-and-pull).

## In the middle of a task

When the work in front of you is of a kind a plugin may cover, and `.claude/skills/` holds none for it, stop
before doing it by hand:

1. `catalog` lists the near entries, and `search <words>` finds far ones. When no plugin covers the work, go on
   with the task.
2. When one does, the work itself is the evidence: the active repo is doing this now. Score that plugin with one
   line to `score`, as under [Score the near entries](#score-the-near-entries). A far entry is scored with
   `--searched "<words>"`. Plugins you give no line for keep their rows.
3. `apply --now` clones it, disabled, and names under the action what there is to read.
4. Read the clone, then `apply --now --enable <name>`, as under
   [Clone, read, enable and pull](#clone-read-enable-and-pull).
5. Use it for the task. Its skills and commands are files in the clone, `skills/<skill>/SKILL.md` and
   `commands/<command>.md`: read the one the work calls for and follow it now. The running session loads the
   plugin's hooks, agents and MCP and LSP servers at `/reload-plugins` or when the next session starts, and no
   tool call runs that command. So where the task needs one of those in this turn, say in your line to the user
   that `/reload-plugins` loads it, and go on with what the files alone give you.
6. Tell the user in one line what was cloned and enabled, from which repository, at which commit, and why.

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" catalog
sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" score --commit <commit> <<'EOF'
pr-review-toolkit 8 clone The task at hand reviews a pull request, and nothing in .claude/skills/ does that
EOF
sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" apply --now
sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" apply --now --enable pr-review-toolkit
```

None of these calls asks for permission, in this turn or a later one. The frontmatter's `allowed-tools` covers
the turn that invoked this skill, and the plugin's `PreToolUse` hook allows, in any turn, a Bash call that does
no more than run this script: `sh`, the script's path from the root, a command, and words of letters, digits and
`. _ , : = / + -`, on one line, or a `score` whose lines follow `<<'EOF'`. Write the calls that way. A call
joined to another, piped or redirected gets no answer from the hook, and Claude Code asks as it would without
it.

A one-off does not make a plugin worth cloning. The score still follows
[references/rubric.md](references/rubric.md): work the repo will meet again scores 7 or more, and a single stray
file does not.

## Find out where the active repo stands

```bash
sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" status
```

It changes nothing and prints `key=value` lines. `rubric` decides what comes next:

| `rubric` | It means | What to do |
|---|---|---|
| `none` | The active repo has no rubric | Score every near entry: the steps below. |
| `behind` | Upstream moved since the rubric was written | Score what the catalog marks `stale` or `new`, then `apply --now`. Upstream moves daily, and most commits move pins alone, which leaves every row current: then `score` given no lines carries every row and writes the rubric at the new commit. |
| `current` | The rubric is at upstream's commit | Score what `unscored` names, then `apply --now`: it does nothing when nothing waits. Go on to the far entries when `near_clone` is empty: see below. |
| `unknown` | Upstream could not be reached | Say so. The rubric and the clones stay as they are. |

`status` asks upstream for its commit alone, with `git ls-remote`, and does not read the catalog. So it prints
`behind` after every upstream commit, also one that changed no entry's row: `catalog --state stale,new,unscored`,
with and without `--far`, lists what there is to score, and `plan` and `apply` wait until `score` has brought the
rubric to upstream's commit.

`cloned` names the plugins cloned here, `edited` the ones among them that hold work of their own, and `disabled`
the ones that `.claude/settings.local.json` or, where that file does not name the plugin, `.claude/settings.json`
sets to `false` under `enabledPlugins`. `near_clone` names the near rows whose verdict is `clone`. `far_scored` names the far entries that have a row,
and `far_searched` is the commit the far entries were last searched at, or `never`. `cache` is where the kept
copy of upstream is. When `state` is not `active-repo`, the directory is not inside a git repo, and there is no
rubric to keep: say so and stop.

## Score the near entries

1. **Read both sides.** `catalog` counts the near entries by category and then lists each one at the newest
   commit: its description, and what the rubric says of it (`new`, `stale`, `unscored` or `current`).
   `--category NAME` and `--state a,b` narrow the list. `signals` lists what the active repo tracks: file
   extensions by count, dependency manifests and the names of the dependencies they declare, the MCP servers in
   `.mcp.json`, CI and deployment files, and the folders already in `.claude/skills/`. Look further into the repo
   wherever the signals leave a question open. What the active repo already has is read from its `.claude/`, not
   from what this session lists.

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" catalog
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" signals
   ```

2. **Judge each entry that is `new`, `stale` or `unscored`** by [references/rubric.md](references/rubric.md):
   a score from 0 to 10 for how well the plugin fits what the active repo does, a verdict of `clone` or `skip`,
   and one line of reason that names the evidence. Rows marked `current` carry over untouched, so leave them out
   unless the repo itself has changed. A row is stale by what its entry says: its name, description, category and
   where its files come from. A commit that only moves an entry's pin leaves the row current, and makes a clone
   of that entry one to pull.

3. **Write the rows**, one line each of `name score verdict reason`, with the commit the catalog printed:

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" score --commit <commit> <<'EOF'
   typescript-lsp 8 clone The repo tracks 212 .ts files and tsconfig.json, and nothing in .claude/ reads types
   gopls-lsp 0 skip No .go file is tracked anywhere in the repo
   EOF
   ```

   It refuses when upstream is no longer at that commit: read the catalog again. Every near entry has a row
   afterwards. An entry given no line keeps its row when what it says did not change upstream, and is marked
   `unscored` when it did. The file is committed in `.claude`'s repo when `.claude/` is one.

## Go on to the far entries, when the near ones were not enough

The far entries are looked into in two cases only: the rubric is `current` and `near_clone` is empty, or the work
or the user calls for something no near entry covers.

1. **Go on yourself, and say that you did.** Going on to the far entries widens what may come into the repo to
   third parties' code. That is a reason to read a far clone with more care before enabling it, not a reason to
   stop: say in one line that no near entry was enough and that you searched the far ones.
2. **Search, and do not read them all.** `search` takes words and prints the far entries whose name, description,
   category or source repository holds one, best match first. Run with no words, it uses the active repo's own:
   the names of its declared dependencies and of the MCP servers in `.mcp.json`, which `signals` lists.
   `catalog --far` lists every far entry, by `--category NAME`, for a reader who wants that.

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" search
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" search <words>
   ```

3. **Judge what the search found** by the same reference, and write a row for each far entry that was judged,
   with the words that were searched:

   ```bash
   sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" score --commit <commit> --searched "<words>" <<'EOF'
   acme-deploy 8 clone package.json depends on @acme/sdk and deploy.yml calls it, from github.com/acme/plugin
   EOF
   ```

   A far entry has a row only once it is scored. The row is marked `far`, carries a verdict of `clone` or `skip`
   like any other, and is tracked like any other from then on: stale by what its entry says, and its clone pulled
   when its pin moves. The rubric also records the commit and the words of the last search, which is what
   `far_searched` reports. A far entry that was never scored is not tracked, and the session-start note says
   nothing of it.

## Clone, read, enable and pull

1. **Apply, straight after scoring.** `sh "${CLAUDE_SKILL_DIR}/scripts/plugio.sh" apply --now` lists what the
   plan holds and makes it: `clone:<name>` is a `git clone` of a plugin whose verdict is `clone`, near or far,
   and `pull:<name>` is a `git fetch` and merge in a clone whose pin the catalog has moved. An action that fails
   is reported and the ones after it still run. The verdict in the rubric is the decision, the rubric's reason is
   the record of why, and a clone arrives disabled, so nothing it brings runs yet.
2. **Read each new clone.** Under a clone's action, `apply` names what the clone holds that Claude Code runs,
   connects to or applies without being asked once the plugin is enabled: `hooks/hooks.json`, `.mcp.json`,
   `.lsp.json`, `bin/`, `settings.json`, and the hooks and servers its `.claude-plugin/plugin.json` declares.
   Read those, and every script and command they name. A hook's command, an MCP server's command and its
   arguments, and what a script fetches or writes are what to look at. Read a far entry's clone in full: it is a
   third party's code. Where a file leaves a question open, look it up, in the clone's `README.md`, its
   repository, or the service's own documentation.
3. **Enable what the work calls for, yourself.** When what you read does what the catalog's entry says and
   nothing else, enable the clone: `apply --now --enable <name>` runs
   `claude plugin enable <name>@skills-dir --scope local` from the active repo's root, which sets
   `"<name>@skills-dir"` to `true` in `.claude/settings.local.json`. A clone is enabled by a run after the one
   that cloned it, so there is always a clone to read first. When something you read speaks against it, such as
   a hook that sends files or prompts to a host the entry does not name, a script that reads credentials, or a
   command the entry's description does not account for, leave the clone disabled, score the plugin `skip` with
   that as the reason, and go on with the task. Either way the decision is yours, and it is made in this turn.
   `--disable <name>` sets a plugin to `false` again, through `claude plugin disable <name>@skills-dir --scope
   local`. Both options may be given more than once, and they name plugio's clones alone. Neither touches the
   clone, and the script writes no settings file itself.
4. **Report, in a line or two**: what was cloned or pulled, from which repository and at which commit, what was
   enabled and what was left disabled, each with its reason. Pass on what `apply` printed under an action: that
   a clone's manifest was written from the catalog's entry and which fields it left out, and that a clone's own
   manifest gives the plugin another name. The user did not see this before it happened, so this is how they
   learn of it, and how they stop it when they disagree.
5. **Look first only when the user asks to.** `plan` changes nothing and lists the same actions with an id, then
   what is left to judgment, and its last line gives the id. `apply --plan <id>` makes them only while the plan
   is still that one, and takes the `--enable` and `--disable` options the plan was made with.
6. **Settle what was left to judgment or failed, yourself**, and say what you settled. `apply` removes no folder,
   and neither do you: a folder is left where it is, disabled where it should not load.
   - *A folder of that name exists and is not a clone plugio made.* It stays, and the catalog's plugin is not
     cloned over it. When the folder already does the work, score the plugin `skip` and name the folder as the
     reason.
   - *The entry's source is a `command`.* It is never cloned: there is no repository for git to clone. Score it
     `skip`, so the session-start note stops naming it.
   - *The catalog renamed or withdrew the entry.* The plan names the new name: score it. `--disable <old name>`
     keeps the clone under the old name from loading, and the next `score` drops a row under the old name.
   - *The catalog pins no commit for a far entry.* Its clone follows a branch, so nothing can say that it is
     behind, and no plan pulls it.
   - *A cloned plugin's entry changed upstream and is not scored.* Score it, then apply again.
   - *A pull conflicted.* The clone is as it was, and `refs/plugio/upstream` holds upstream's version. The
     message gives the `git merge` command to run in the clone. Resolve it there as any merge, keeping the
     clone's own work where the two disagree for a reason you can name. When you cannot name one, leave the
     clone as it was: it works at the commit it is at.
   - *The rubric says skip for a cloned plugin, or the entry is gone upstream.* `apply --now --disable <name>`,
     and the folder stays.
   - *A clone could not be disabled.* The clone is there, and `apply` reports the action as failed and the clone
     as not disabled. Run the command the message gives, at once, and say that you did.
   - *The `claude` command was not found.* Nothing was cloned: a clone must arrive disabled. This one is the
     user's: say that plugio needs the `claude` command on the path.

## Settings, in the active repo's `.claude/`

`PLUGIO_CACHE` names a directory to keep the copy of upstream that `catalog`, `score`, `plan` and `apply` read
from. With it, a run fetches only what is new; without it, each run fetches the newest commit into a temporary
directory and removes it. It is set in the `env` block of `.claude/settings.json`, for everyone who works in the
repo, or of `.claude/settings.local.json`, for one person, and the local file wins:

```json
{
  "env": {
    "PLUGIO_CACHE": ".claude/plugio/upstream.git"
  }
}
```

A path that is not absolute is read from the active repo's root. A copy kept inside a repo is left alone by that
repo, through one line in its `.git/info/exclude`. The script reads the two files itself when the environment
does not hold the variable, so the setting also holds in a worktree, below the root and outside a session. An
empty value keeps no copy. `PLUGIO_SOURCE` and `PLUGIO_BRANCH` name another upstream and are read from the
environment alone, which Claude Code fills from the same `env` block. `PLUGIO_CLAUDE` names a command to run in
place of `claude` when a plugin is enabled or disabled.

## What this cannot do

- No person reads a plugin before it is cloned, or before it is enabled. The pinned commit is taken as it is, it
  arrives disabled, and what stands between it and a session is the agent's reading of it. That reading can miss
  what a careful person would catch, and a plugin's hooks run with the user's own access. A user who wants to
  look first says so, and then `plan` comes before `apply`.
- The hook that allows the script's calls answers for the script alone, and for no other command. It does not
  reach Claude Code's own checks: a folder has to be trusted before a plugin in it loads, each MCP server a clone
  brings asks for approval, and a deny or ask rule in the settings still holds.
- Enabling a clone does not load it into the running session. Its skills and commands can be read and followed as
  files at once. Its hooks, agents and MCP and LSP servers load at `/reload-plugins`, which a person types, or
  when the next session starts.
- The script reads upstream over the network with git. Each `catalog`, `search`, `score`, `plan` and `apply`
  fetches the newest commit to read the catalog's one file from, which takes a few seconds unless `PLUGIO_CACHE`
  is set, and each clone and pull is a fetch of its own, from the entry's repository.
- The session-start note is one `git ls-remote`, and a read of the catalog only when upstream moved. It speaks
  when the active repo has no rubric, when the rubric says to clone a plugin that `.claude/skills/` does not
  hold here, and when upstream moved in a way that leaves something to do: an entry that has a row, or a near
  one that has none, says something new, or a clone is behind its pin. It says nothing after a move that only
  bumped the pins of plugins that are not cloned here, nothing of a move when upstream cannot be reached or read
  in time, nothing after a compaction and nothing where no repo is active, so no note does not mean upstream was
  checked. It says nothing of a far entry that was never scored.
- The far entries are not all read. A far entry that no search matched has no row, and nothing here says whether
  it would have been useful.
- The catalog's file is being reduced upstream to Anthropic's own plugins, so the far entries may leave it. A
  clone whose entry is gone stays, and is left to judgment in a plan.
- A clone is not committed anywhere but in itself. A worktree, another machine and a cloud session start
  without it, and get it by `plan` and `apply`, disabled again. Work committed in a clone stays on this machine
  unless the user gives the clone a remote of their own to push to: `origin` is the entry's repository.
- The script commits the rubric only in a `.claude` that is a git repo of its own. Anywhere else it leaves the
  rubric uncommitted for a reader to commit. It commits `.claude/settings.local.json` only where that repo
  already tracks the file and the file held no changes of its own before `apply` ran. A committed `true` reaches
  another machine before the clone does, and does nothing there: `apply` disables a plugin before it clones it.
- A plugin in `.claude/skills/` loads only after each person trusts the folder, and only when the session starts
  at the active repo's root. Its MCP servers ask for approval one by one, MCP bundles in it are skipped, and its
  background monitors do not load.
- A marketplace plugin of the same manifest name that is installed on a machine takes the clone's place on that
  machine.
- What plugio's authors have seen, with Claude Code 2.1.332: a clone in a trusted repo's `.claude/skills/`, with
  its own `.git` inside it, is listed as `<name>@skills-dir` and enabled once `apply --now --enable` has run, and
  in a folder that is not trusted it is found and held back; `claude plugin disable <name>@skills-dir --scope
  local` writes `false` to `.claude/settings.local.json`, also for a plugin whose folder is not there yet, and
  `enable` writes `true`. Not yet seen: a clone's agents, hooks and servers at work in a session after
  `/reload-plugins`.
- The script needs `sh` and `git`, and the `claude` command to disable and enable a clone. On Windows it runs
  under Git Bash, which Git for Windows brings.
