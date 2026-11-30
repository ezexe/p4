---
name: temportal
description: Holds in the project's .claude/p4/temportal what Claude Code would write outside the project, under ~/.claude, and is the table of each location there, Claude Code's own place it stands for and what holds it. Use when asked where a kind of Claude Code's files is for this project or what temportal holds.
---

# temportal

One job: a file Claude Code would write outside the project is written to `.claude/p4/temportal/` instead.

`~/.claude` is `%USERPROFILE%\.claude` on Windows, `<slug>` is the project's path with each character that is no letter or digit made `-`, `<name>` is the slug's last part, 24 characters of it at most, with eight characters of the slug's hash, `<session>` is the session's id and `<id>` is its first eight characters.

| Under `temportal/` | Claude Code's place | Held by |
|---|---|---|
| `memory/` | `~/.claude/projects/<slug>/memory/` | the settings key `autoMemoryDirectory` |
| `plan-planner/` | `~/.claude/plans/` | the settings key `plansDirectory` |
| `plan-planner/complete/`, `plan-planner/todo/`, `plan-planner/unplanned/` | none | the plugin's own folders, by the skill `plan-planner` |
| `projects/<name>/` | `~/.claude/projects/<slug>/` | a link |
| `file-history/<session>/` | `~/.claude/file-history/<session>/` | a link |
| `session-env/<session>/` | `~/.claude/session-env/<session>/` | a link |
| `tasks/session-<id>/` | `~/.claude/tasks/session-<id>/` | a link |
| `debug/<session>.txt` | `~/.claude/debug/<session>.txt` | a move, once the session is quiet |
| `links.json` | none | the plugin's own file: each linked folder and its place |
| `expires.json` | none | the plugin's own file: each cookie and its expiry |
| `claude-code-watch.md`, `claude-code-watch.pending.json` | none | the plugin's own files: the lines of Claude Code's changelog that name what the plugin watches, and the versions still owed |
| `.layout-conflicts/` | none | the plugin's own folder: the older of two differing copies a layout move met |
