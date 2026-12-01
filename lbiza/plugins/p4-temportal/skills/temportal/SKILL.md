---
name: temportal
description: Holds in the project's .claude/p4/temportal what Claude Code would write outside the project, under ~/.claude, its temp folder or AppData, one kind of file at a time, and is the running rubric of every kind, whether it is held and by what, with the upstream page each row rests on. Use when asked where a kind of Claude Code's files is for this project, what temportal holds, or before another kind is picked up.
---

# temportal

One job: a file Claude Code would write outside the project, under `~/.claude`, its temp folder or AppData, is written to the project's `.claude/p4/temportal/` instead.

A kind is looked up here before anyone is asked about it. A row names its upstream page, which is read live before code rests on it, and where the page and the row differ the page wins and the row is mended.

## The state of a kind

```
whose is the place Claude Code writes the kind in?
├─ the desktop app's own data folder → `app's`: not held, since the folder's README says nothing in it is moved
├─ every project's at once: no part of its name is a project or a session → `shared`: not held, since holding it would mix projects
└─ one project's, or one session's
     who writes the kind?
     ├─ the model's own tools → `refused`: not linked, since a tool's write that reaches `.claude/` through a link
     │                          is a protected-path write, prompted for or denied by the permission mode
     ├─ Claude Code itself, in its temp folder → `refused`: Claude Code refuses a command's output path that has
     │                          a link or a moved folder on it, and asks that nothing else manage that folder
     └─ Claude Code itself, elsewhere → `held`, by the first of these that fits
          ├─ a key in this project's own settings file moves it → the settings keeper of `p4conf.py` writes the key
          ├─ it is a folder → `links.py` makes Claude Code's folder a link into temportal/
          └─ it is one file → `links.py` moves it into temportal/ once its session is quiet
```

## The running rubric

`~/.claude` is `%USERPROFILE%\.claude` on Windows and the folder `CLAUDE_CONFIG_DIR` names where it is set. `<temp>` is Claude Code's temp folder, `%TEMP%\claude` on Windows, `/tmp/claude-<uid>` on Linux and `/private/tmp/claude-<uid>` on macOS, under `CLAUDE_CODE_TMPDIR` where it is set, and `<project>` in it is the slug, or on Windows a 16-character hash of it. `<slug>` is the project's path with each character that is no letter or digit made `-`, `<name>` is the slug's last part, 24 characters of it at most, with eight characters of the slug's hash, `<session>` is the session's id and `<id>` is its first eight characters.

| Kind | Claude Code's place | Whose | Written by | Held by | Under `temportal/` | State | Source |
|---|---|---|---|---|---|---|---|
| Auto memory | `~/.claude/projects/<slug>/memory/` | project | the model's tools, its Markdown files exempt from the protected path | the key `autoMemoryDirectory`, from the project's second session | `memory/` | held | [memory], [modes] |
| Plans, by the rules of the skill `plan-planner` | `~/.claude/plans/` | project, by the key | Claude Code | the key `plansDirectory` | `plan-planner/` | held | [dir] |
| Transcripts, subagent transcripts, tool results and MCP tasks | `~/.claude/projects/<slug>/` | project | Claude Code | a link | `projects/<name>/` | held | [dir] |
| File history, the checkpoints of `/rewind` | `~/.claude/file-history/<session>/` | session | Claude Code | a link | `file-history/<session>/` | held | [dir] |
| Session environment | `~/.claude/session-env/<session>/` | session | Claude Code | a link | `session-env/<session>/` | held | [dir] |
| Tasks | `~/.claude/tasks/session-<id>/` | session | Claude Code | a link | `tasks/session-<id>/` | held | [dir] |
| Agent team, its config and inboxes | `~/.claude/teams/session-<id>/` | session | Claude Code | a link, once Claude Code made the folder | `teams/session-<id>/` | held | [teams] |
| Debug logs, written only in debug mode | `~/.claude/debug/<session>.txt` | session | Claude Code | a move | `debug/<session>.txt` | held | [dir] |
| Attachments of a Remote Control session | `~/.claude/uploads/<session>/` | session | Claude Code | a link, once Claude Code made the folder, where it is named by the session's id | `uploads/<session>/` | held | [dir] |
| MCP server logs, on Windows | `%LOCALAPPDATA%\claude-cli-nodejs\Cache\<slug>\` | project | Claude Code | a link | `mcp-logs/<name>/` | held | none |
| Output of commands and subagents, pasted images, and a session's markers | `tasks/`, `images/` and `started/` of `<temp>/<project>/<session>/` | session | Claude Code | nothing | none | refused | [errors], [dir] |
| Background session state | `~/.claude/jobs/<job>/` | session | Claude Code, and the model's tools in its `tmp/` | nothing | none | refused | [agents], [modes] |
| Session scratchpad | `<temp>/<project>/<session>/scratchpad/` | session | the model's tools | nothing | none | refused | [dir], [modes] |
| Mods Claude wrote | `~/.claude/dev-mods/<session>/` | session | the model's tools | nothing | none | refused | [dir], [modes] |
| Running sessions, a file for each process | `~/.claude/sessions/<pid>.json` | every project | Claude Code | nothing: `links.py` reads it to tell a busy session | none | shared | [dir] |
| Prompt history | `~/.claude/history.jsonl` | every project, in one file | Claude Code | nothing | none | shared | [dir] |
| Shell snapshots | `~/.claude/shell-snapshots/` | every project | Claude Code | nothing | none | shared | [dir] |
| Account, trust and MCP servers, and its earlier copies | `~/.claude.json`, `~/.claude/backups/` | every project | Claude Code | nothing | none | shared | [dir] |
| Settings, credentials, plugins, skills, subagent memory of scope `user`, the supervisor | `settings.json`, `.credentials.json`, `plugins/`, `skills/`, `agent-memory/`, `daemon/` of `~/.claude` | every project | the user and Claude Code | nothing | none | shared | [dir] |
| Caches and reports | `cache/`, `stats-cache.json`, `paste-cache/`, `usage-data/`, `feedback/`, `feedback-bundles/`, `remote-settings.json`, `policy-limits.json` of `~/.claude` | every project | Claude Code | nothing | none | shared | [dir] |
| Folders the docs do not name | `ide/`, `spares/`, `telemetry/`, `bridge-spawn/` of `~/.claude` | every project, by their names | Claude Code | nothing | none | shared | none |
| The desktop app's data, with its folder for each session | `%LOCALAPPDATA%\Claude-Data\`, `%LOCALAPPDATA%\Claude\logs\`, `%APPDATA%\Claude\` | the app's | the desktop app | nothing | none | app's | none |

| Source | Page |
|---|---|
| [dir] | https://code.claude.com/docs/en/claude-directory.md, "Application data" |
| [memory] | https://code.claude.com/docs/en/memory.md, "Storage location" |
| [modes] | https://code.claude.com/docs/en/permission-modes.md, "Protected paths" |
| [teams] | https://code.claude.com/docs/en/agent-teams.md |
| [agents] | https://code.claude.com/docs/en/agent-view.md, "Where state is stored" |
| [errors] | https://code.claude.com/docs/en/errors.md, "Task output swap refused" |
| none | no page names it |

No key of a project's settings moves `~/.claude` or `<temp>` whole: Claude Code ignores `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_TMPDIR` set in a project's or a local settings file, as `hooks/claude_code_limits.json` holds.

## A link

Which folders are linked, at each SessionStart:

| The folder is | Linked |
|---|---|
| the project's, or this session's own | always |
| this session's team and uploads, and the project's MCP logs | once Claude Code made the folder and it holds files |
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
     ├─ yes → left for the next prompt or start
     └─ no  → it is renamed `<folder>.p4-moving`, the link takes its name, this session's
              transcript is moved before the hook returns, and a process of its own moves the rest
```

- Deleting a folder of `~/.claude` that holds a link takes the link and leaves what the store holds. Claude Code then makes the folder again and writes on in it, and the next prompt makes the link again and moves what was written since.
- Two parts of one transcript are joined in the order of the times of their lines.
- In a project's first session the memory folder is still inside the project's folder, so a memory file written then goes through the link, as a protected-path write.
- A team's folder is removed by Claude Code when its session ends, and what the store still holds of it is cleared once older than `cleanupPeriodDays`.
- No file of another linked kind is cleared by a rule of this plugin's own.

| To | Do |
|---|---|
| turn the links off for this project | `claude.links` false in `.claude/p4/p4.json` |
| move everything back and take out every key | `store.py unkeep` |
| see what is linked | `temportal/links.json` |

The plugin's own files under `temportal/` are `links.json`, `expires.json`, `claude-code-watch.md` with its `.pending.json`, and `.layout-conflicts/`.
