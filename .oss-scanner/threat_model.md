# Threat model

## What this project does and where untrusted input enters

p4-mothership is a Claude Code plugin marketplace: a catalog (`.claude-plugin/marketplace.json`) and the plugins it
lists under `vibe5/plugins/`, temportal and skillex. A plugin is a `hooks/hooks.json`, POSIX sh scripts that need
sh and awk (skillex also uses git, and temportal curl), and skills, which are Markdown an agent reads: two for
skillex and one for temportal. The scripts run on a developer's machine with that developer's privileges, when Claude Code fires a hook or
when an agent runs one of them.

- **temportal** (`scripts/temportal.sh`) keeps `.claude/temportal/rubric.md`, a rubric of the terms of Claude
  Code's glossary, each `used` or `not-used` in the project with a brief and the key and name of the session that
  decided. Its hooks run at the session's start, where a second one, `pull --hook`, runs in the background, on every
  prompt, and at the turn's end. `pull` fetches the glossary and the pages its entries link, writes a best-practices
  file for each term under `.claude/temportal/best-practices/`, and makes the directories among the places of every
  term the rubric does not mark `not-used`, such as `.claude/skills/`. It sets `plansDirectory` in
  `.claude/settings.json` and `autoMemoryDirectory` in `.claude/settings.local.json`, and copies the project's
  earlier auto memory into `.claude/memory/`. It writes nothing outside the project's `.claude/`, and through no
  symbolic link.
- **skillex** (`skills/skill/scripts/skill.sh`, `skills/plugin/scripts/plugin.sh`, and `scripts/rubric.sh`, which
  both source) keeps `.claude/skillex/rubric.md` and clones skills and plugins from upstream into the active repo's
  `.claude/skills/<name>/`. It can keep a copy of each upstream in a folder a setting names, and uses such a folder
  only when it holds the file `skillex-kept` that skillex wrote, no repository tracks a file under it, and its
  config holds only what `git clone` writes.

Untrusted input enters in these places:

- **Hook input on stdin.** Claude Code passes each hook a JSON object, and the scripts parse it with sh, sed and
  awk, with no JSON parser. It holds the prompt the user typed, the tool calls an agent made and their inputs, the
  working directory and the path of the session's transcript. An agent can be steered by a prompt injection, so the
  tool calls and their inputs are attacker-influenced.
- **skillex's `PreToolUse` hook** (`plugin.sh hook-tool`) reads a Bash command from that input and answers whether
  Claude Code may run it with no permission prompt. It is meant to allow a command that does no more than run
  `skill.sh` or `plugin.sh` with one of their modes and plain arguments, in the foreground and sandboxed, and with
  `--repo` only when it names the session's own project.
- **The session's transcript.** When no hook recorded the session's name, temportal's `assess` reads the last
  custom title from the transcript whose path the hooks recorded, and writes it, cut to one line of 120 characters,
  as the `Name` of the entries it writes. A transcript holds text from anything a session read.
- **The working directory.** The scripts read the repository a session starts in: file names, branch names, remote
  URLs, `.git/config`, and the contents of `.claude/` (settings, rules, the rubrics, and the names of the files in
  the places of the glossary's terms). A cloned repository is not trusted, and a `SessionStart` hook runs in it
  before the user has done anything. temportal prints into a session's context the names of rubric entries and of
  files written in a turn only with the characters a term or a path is written with, and no brief at all.
- **Upstream repositories.** `skill.sh` fetches `https://github.com/anthropics/skills` (or what
  `SKILLEX_SKILL_SOURCE` names) and reads skill folder names and `SKILL.md` front matter. `plugin.sh` fetches
  `https://github.com/anthropics/claude-plugins-official` (or what `SKILLEX_PLUGIN_SOURCE` names) and reads its
  `.claude-plugin/marketplace.json`; an entry of that catalog can point at any other repository, which `plugin.sh`
  then clones. Names, URLs, refs, paths and front matter from upstream are untrusted.
- **A cloned plugin.** `plugin.sh` enables a clone by running `claude plugin enable ... --scope local`, with no
  person asked. A clone is meant to arrive disabled, and what it holds (hooks, MCP and LSP servers, monitors,
  channels, dependencies, `bin/`, settings) is meant to be reported before it is enabled. A clone whose manifest
  has two names or a name outside `[A-Za-z0-9._-]` is meant to be refused, and so is a skill folder that holds
  plugin parts.
- **Fetched pages.** temportal fetches Claude Code's glossary with curl from `https://code.claude.com/docs/en` (or
  what `TEMPORTAL_DOCS_BASE` names), and then each page the glossary's entries link there, by a name it accepts only
  as lower-case letters, digits, hyphens and slashes between them. It reads terms, places, sections and example files
  out of them with awk, copies those into the best-practices files, and prints term names and the glossary's
  deprecation notes into a session's context.
- **Environment variables** named `SKILLEX_*`, `TEMPORTAL_*`, `CLAUDE_PLUGIN_ROOT`, `CLAUDE_PROJECT_DIR`,
  `CLAUDE_CONFIG_DIR` and `HOME`. These are the user's own and are trusted. Claude Code also fills the environment
  from the `env` block of the project's `.claude/settings.json`, which a cloned repository can supply, and skillex
  reads `SKILLEX_SKILL_CACHE` and `SKILLEX_PLUGIN_CACHE` from that file itself.

## Components that matter most / least

- Most: `vibe5/plugins/temportal/scripts/temportal.sh`, `vibe5/plugins/skillex/skills/plugin/scripts/plugin.sh`,
  `vibe5/plugins/skillex/skills/skill/scripts/skill.sh`, `vibe5/plugins/skillex/scripts/rubric.sh`, and each
  plugin's `hooks/hooks.json`.
- Also in scope: `.github/workflows/`, for what a pull request from a fork can make them do.
- Least: `.github/pages/`, `docs/`, `src/` and `tests/`, which are a static site and prose. The `SKILL.md` and
  `references/` files are instructions for an agent, not code.

## How to exercise it

- The tests are `vibe5/tests/temportal/temportal.test.sh` and, under `vibe5/tests/skillex/`, `skill.test.sh`,
  `plugin.test.sh` and `rubric.test.sh`. Run each with `sh`. They build every repository they touch under a
  temporary directory with a `HOME` of their own, and need no network. They show how to set up a project, a local
  upstream, a directory of documentation pages in place of the network, and a stub in place of the `claude` command
  (`SKILLEX_CLAUDE`).
- Each script takes a mode as its first argument. temportal's hook modes are `session-start`, `pull --hook`,
  `prompt` and `stop`, and each reads its hook's JSON on stdin. skillex's are `hook-session` and `hook-tool`, for
  example
  `printf '%s' '{"tool_name":"Bash","tool_input":{"command":"sh /x/plugin.sh status; id"}}' | sh plugin.sh hook-tool`.
- `status`, `plan`, `signals`, `catalog`, `search` and `show` report; `assess`, `apply` and temportal's `pull` write.
- Point skillex at a local repository with `SKILLEX_SKILL_SOURCE=/path/to/repo` or
  `SKILLEX_PLUGIN_SOURCE=/path/to/repo` to feed it hostile skill names or a hostile catalog, and temportal at a
  local directory of pages with `TEMPORTAL_DOCS_BASE=/path/to/dir`.

## How you rate severity

- Critical: content that the user did not write (a repository they cloned, an upstream repository or catalog, a
  fetched page, a transcript, a hook's JSON input) makes a script run a command of the attacker's choosing, with no
  further action by the user than starting a session, typing a prompt or running a skill.
- Critical: a Bash command that does more than run `skill.sh` or `plugin.sh`, or that acts on a directory other
  than the session's own project, and that `hook-tool` allows with no permission prompt.
- Critical: skillex runs git in a kept copy of upstream that it did not make.
- High: the same content makes a script write, overwrite or delete a file outside the project's root and its
  `.claude/` directory (path traversal through a name, a symlink that is followed, an unquoted expansion), or makes
  git or curl run with an attacker-chosen option or config.
- High: a plugin that `plugin.sh` enables although it did not arrive disabled, or that Claude Code loads under a
  name other than the one that was disabled, or whose hooks, servers, monitors or `bin/` were not reported before
  it was enabled.
- High: a write or a clone that follows a symbolic link under `.claude/` out of the project.
- High: a fetched page, the glossary's links or a rubric makes temportal fetch from a host other than the one
  `TEMPORTAL_DOCS_BASE` names, or write anywhere but the project's `.claude/` and its places.
- Medium: a hook prints attacker-chosen text into the session's context as if the plugin said it, beyond the term
  names, places and deprecation notes temportal reads from the glossary and the rubric.
- Medium: a workflow in `.github/workflows/` that a pull request from a fork can use to reach a secret or a token
  with write access.
- Low: a hook or script that can be made to hang, fail or print a wrong status.

## Anything to leave alone

- A user who sets a `SKILLEX_*` or `TEMPORTAL_*` variable in their own environment to something hostile is
  attacking themself.
- That temportal makes the directories among the places of the glossary's terms, under `.claude/`, with no person
  asked, is its design.
- That `plugin.sh` enables a plugin from the upstream catalog with no person asked is its design; a plugin from
  anywhere else enabled that way is a finding.
- Known: a project's `.claude/settings.json` can set `SKILLEX_SKILL_SOURCE` and `SKILLEX_PLUGIN_SOURCE` through
  Claude Code's `env` block, which lets a repository choose the upstream; and the clones of skills and plugins
  themselves do not carry the git hardening the kept copy does. A way to run a command through either is still a
  finding; that the setting is honoured is not.
- Behaviour of Claude Code itself, of git and curl, and of the skills and plugins that upstream holds is out of
  scope.
