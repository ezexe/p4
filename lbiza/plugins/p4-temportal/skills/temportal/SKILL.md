---
name: temportal
description: Holds in the project's .claude/p4/temportal what Claude Code would write outside the project, under AppData or ~/.claude, one kind of file at a time, and is the running rubric of which kinds are held and by what. Use when asked where a kind of Claude Code's files is for this project, what temportal holds, or before another kind is picked up.
---

# temportal

One job: a file Claude Code would write outside the project is written to `.claude/p4/temportal/` instead.
Nothing here is ezexe's to set: the plugin holds a kind for this project alone, or the kind is not held.

## The state of a kind

```
whose is the folder Claude Code writes the kind in?
├─ every project's at once: no part of its name is a project or a session → `shared`, not held, since holding it would mix projects
└─ one project's, or one session's
     who writes the kind?
     ├─ the model's own tools → `refused`: Claude Code refuses a tool's write that reaches `.claude/` through a link
     └─ Claude Code itself
          a key in this project's own settings file moves it?
          ├─ yes → the settings keeper of `p4conf.py` writes the key → `held`
          └─ no  → `links.py` makes Claude Code's folder a link into temportal/ at SessionStart
                   ├─ kinds() of `links.py` has the kind → `held`
                   └─ it has not                       → `open`, the next to pick up
```

## The running rubric

`~/.claude` is `%USERPROFILE%\.claude` on Windows, `<slug>` is the project's path with each character that is no letter or digit made `-`, and `<name>` is the slug's last part with eight characters of its hash.

| Kind | Claude Code's place | Whose | Written by | Held by | Under `temportal/` | State |
|---|---|---|---|---|---|---|
| Auto memory | `~/.claude/projects/<slug>/memory/` | project | Claude Code | the key `autoMemoryDirectory` | `memory/` | held |
| Plans | `~/.claude/plans/` | project, by the key | Claude Code | the key `plansDirectory` | `plan-planner/` | held |
| Transcripts and tool results | `~/.claude/projects/<slug>/` | project | Claude Code | a link | `projects/<name>/` | held |
| File history, the checkpoints of `/rewind` | `~/.claude/file-history/<session>/` | session | Claude Code | a link | `file-history/<session>/` | held |
| Session scratchpad | `%TEMP%\claude\<project>\<session>\scratchpad\` | session | the model's tools | nothing | none | refused |
| Tasks | `~/.claude/tasks/session-<id>/` | session | Claude Code | no link yet | none | open |
| Session environment | `~/.claude/session-env/<session>/` | session | Claude Code | no link yet: the folder is there before SessionStart | none | open |
| Debug logs, written only in debug mode | `~/.claude/debug/<session>.txt` | session | Claude Code | no link yet: it is one file, and a link holds a folder | none | open |
| Shell snapshots | `~/.claude/shell-snapshots/login-path-<hash>.sh` | every project | Claude Code | nothing | none | shared |
| Subagent memory of scope `user` | `~/.claude/agent-memory/<name>/` | every project | Claude Code | nothing | none | shared |

## A link, at each SessionStart

```
Claude Code's folder is a link to its place in temportal/?
├─ yes → nothing to do
├─ it is a link to another place, or a file → left as it is
├─ it is not there, or it is empty → the link is made
└─ it holds files
     another session wrote in it in the last 60 seconds, or is busy?
     ├─ yes → left for a later start
     └─ no  → it is renamed `<folder>.p4-moving`, the link is made in its place,
              and a process of its own moves every file through the link
```

| To | Do |
|---|---|
| turn the links off for this project | `claude.links` false in `.claude/p4/p4.json` |
| move every linked folder back and take out every key | `store.py unkeep` |
| see what is linked | `temportal/links.json` |

## Measured

| What | On | Result |
|---|---|---|
| A transcript folder linked before a project's first session | Claude Code 2.1.331 | the transcript was written into the store, and `claude -c` resumed through the link |
| A session scratchpad linked into `.claude/` | Claude Code 2.1.331, default, accept-edits and auto modes | the Write tool was refused in all three, "resolves through a symlink" to a sensitive file, and a PreToolUse allow did not lift it |
| `CLAUDE_CODE_TMPDIR` and `CLAUDE_CONFIG_DIR` in a project's settings | settings-reference.md, "Variables Claude Code ignores in `env`" | dropped from project and local settings, so no key moves the scratchpad or `~/.claude` for one project |
