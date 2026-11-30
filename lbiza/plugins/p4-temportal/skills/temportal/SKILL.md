---
name: temportal
description: Holds in the project's .claude/p4/temportal what Claude Code would write outside the project, under AppData or ~/.claude, one kind of file at a time, and is the running rubric of which kinds are held and by what. Use when asked where a kind of Claude Code's files is for this project, what temportal holds, or before another kind is picked up.
---

# temportal

One job: a file Claude Code would write outside the project is written to `.claude/p4/temportal/` instead.
Nothing here is ezexe's to set: the plugin holds a kind for this project alone, or the kind is not held.

## The state of a kind

```
whose is the place Claude Code writes the kind in?
├─ every project's at once: no part of its name is a project or a session → `shared`, not held, since holding it would mix projects
└─ one project's, or one session's
     who writes the kind?
     ├─ the model's own tools → `refused`: Claude Code refuses a tool's write that reaches `.claude/` through a link
     └─ Claude Code itself → `held`, by the first of these that fits
          ├─ a key in this project's own settings file moves it → the settings keeper of `p4conf.py` writes the key
          ├─ it is a folder → `links.py` makes Claude Code's folder a link into temportal/ at SessionStart
          └─ it is one file → `links.py` moves it into temportal/ once its session is quiet
```

## The running rubric

`~/.claude` is `%USERPROFILE%\.claude` on Windows, `<slug>` is the project's path with each character that is no letter or digit made `-`, `<name>` is the slug's last part with eight characters of its hash, and `<id>` is the first eight characters of the session's id.

| Kind | Claude Code's place | Whose | Written by | Held by | Under `temportal/` | State |
|---|---|---|---|---|---|---|
| Auto memory | `~/.claude/projects/<slug>/memory/` | project | Claude Code | the key `autoMemoryDirectory` | `memory/` | held |
| Plans, by the rules of the skill `plan-planner` | `~/.claude/plans/` | project, by the key | Claude Code | the key `plansDirectory` | `plan-planner/` | held |
| Transcripts and tool results | `~/.claude/projects/<slug>/` | project | Claude Code | a link | `projects/<name>/` | held |
| File history, the checkpoints of `/rewind` | `~/.claude/file-history/<session>/` | session | Claude Code | a link | `file-history/<session>/` | held |
| Session environment | `~/.claude/session-env/<session>/` | session | Claude Code | a link | `session-env/<session>/` | held |
| Tasks | `~/.claude/tasks/session-<id>/` | session | Claude Code | a link | `tasks/session-<id>/` | held |
| Debug logs, written only in debug mode | `~/.claude/debug/<session>.txt` | session | Claude Code | a move | `debug/<session>.txt` | held |
| Session scratchpad | `%TEMP%\claude\<project>\<session>\scratchpad\` | session | the model's tools | nothing | none | refused |
| Shell snapshots | `~/.claude/shell-snapshots/login-path-<hash>.sh` | every project | Claude Code | nothing | none | shared |
| Subagent memory of scope `user` | `~/.claude/agent-memory/<name>/` | every project | Claude Code | nothing | none | shared |

## A link, at each SessionStart

Which folders a start takes:

| The folder is | Taken |
|---|---|
| the project's, or this session's own | always |
| an earlier session's of this project, and it holds files | yes |
| an earlier session's, and it holds nothing | no |

What happens to one folder:

```
Claude Code's folder is a link to its place in temportal/?
├─ yes → nothing to do
├─ it is a link to another place, or a file → left as it is
├─ it is not there, or it is empty → the link is made
└─ it holds files
     another session wrote in it in the last 60 seconds, or is busy?
     ├─ yes → left for a later start
     └─ no  → it is renamed `<folder>.p4-moving`, the link takes its name,
              and a process of its own moves every file through the link
```

| To | Do |
|---|---|
| turn the links off for this project | `claude.links` false in `.claude/p4/p4.json` |
| move everything back and take out every key | `store.py unkeep` |
| see what is linked | `temportal/links.json` |
