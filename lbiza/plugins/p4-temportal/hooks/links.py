#!/usr/bin/env python3
"""links.py: what p4-temportal holds of `~/.claude`. Each folder Claude Code writes there for one project or one session
is made a link into the store's `temportal/`, so Claude Code writes there by its own path and no setting is asked of
anyone. A kind that is one file is moved there once its session is quiet.

  kind           Claude Code's place                    under temportal/             whose     held by
  projects       ~/.claude/projects/<slug>/             projects/<name>/             project   a link
  file-history   ~/.claude/file-history/<session>/      file-history/<session>/      session   a link
  session-env    ~/.claude/session-env/<session>/       session-env/<session>/       session   a link
  tasks          ~/.claude/tasks/session-<id>/          tasks/session-<id>/          session   a link
  debug          ~/.claude/debug/<session>.txt          debug/<session>.txt          session   a move

<name> is short_name(<slug>): a slug is the project's whole path, and the store's path with it in full passes the 260
characters a Windows path holds. <id> is the first eight characters of the session's id. The sessions of a project
are the transcripts its folder holds, so what an earlier session left is held too.

Which folders a start links:

  the folder is this session's own                  -> always, so what Claude Code writes next lands in the store
  it is another session's of this project, and it
  holds files                                       -> yes, unless that session wrote in it in the last QUIET_S
                                                       seconds or is busy
  it is another session's and holds nothing         -> no

The state of one folder, by hold():

  the folder is a link to its place in the store?
  |- yes -> held, and moving while a `.p4-moving` folder beside it still holds what it held before
  |- it is a link to another place, or a file -> other: left as it is
  |- it is not there, or it is empty -> the link is made -> linked
  `- it holds files
       |- its guard says another session is writing in it -> busy: tried again at a later start
       `- it is renamed `<folder>.p4-moving`, the link takes its name, and the process let go of moves every file
          through the link -> moving

Never linked: a folder the model's own tools write in. A tool's write that reaches `.claude/` through a link is
refused as a sensitive file, which claude_code_limits.json holds for the session scratchpad.

`store.py make` calls session() at each SessionStart, after the store is made. `store.py unkeep` calls release(), which
moves everything back. Either switch of the `claude` section of p4.json turns it off: `keep` and `links`.

  finish <store> [<session>]   what session() lets go of: moves what each `.p4-moving` folder holds through its link,
                               that session's files first, then moves the debug log of each quiet session of the
                               project into the store
"""

import glob
import hashlib
import json
import os
import re
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import p4conf  # noqa: E402 - the store's layout and its switches
import hookio  # noqa: E402 - the hook input, the link helpers and the process let go of

MOVING = ".p4-moving"       # beside a linked folder: what it held before the link, until every file has moved
SWAP = ".p4-link"           # the link under its first name, for the moment before it takes the folder's
PART = ".p4-part"           # a file being written whole before it takes its name
BEFORE = ".before-link"     # a file that differs from the one of its name the link already holds, kept beside it
RECORD = "links.json"       # in temportal/: {Claude Code's folder: its place in the store}
QUIET_S = 60                # another session's folder or file is moved only once nothing wrote it for this long
SESSION = re.compile(r"[0-9a-fA-F-]{8,64}")
# Each kind of folder Claude Code keeps for one session, and its name there for the session's id.
SESSION_KINDS = (("file-history", lambda sid: sid), ("session-env", lambda sid: sid),
                 ("tasks", lambda sid: "session-" + sid[:8]))
DEBUG = "debug"             # the kind that is one file for a session, `<session>.txt`


def slug_of(cwd):
    """The name of a project's folder under `~/.claude/projects/`, as p4conf.default_memory builds it."""
    return re.sub(r"[^A-Za-z0-9]", "-", os.path.normpath(cwd))


def short_name(slug):
    """A project folder's name in the store: the slug's last part, 24 characters of it at most, and eight characters
    of the hash of the slug in lower case, so two folders that differ only in the path before it stay apart."""
    tail = slug.strip("-").rsplit("-", 1)[-1][:24] or "project"
    return f"{tail}-{hashlib.sha1(slug.lower().encode('utf-8')).hexdigest()[:8]}"


def project_folder(payload):
    """Claude Code's folder of the project a hook's input is for, the one its transcript lies in, or None unless that
    is a folder of `~/.claude/projects/`, as a session Claude Code runs has it."""
    transcript = payload.get("transcript_path")
    if not (isinstance(transcript, str) and transcript):
        return None
    folder = os.path.dirname(os.path.abspath(transcript))
    home = os.path.join(p4conf._config_dir(), "projects")
    return folder if hookio.same(os.path.dirname(folder), home) else None


def session_folders(sid):
    """[(kind, Claude Code's folder for the session `sid`, its name under temportal/<kind>/)]."""
    home = p4conf._config_dir()
    return [(kind, os.path.join(home, kind, name(sid)), name(sid)) for kind, name in SESSION_KINDS]


def sessions_of(*folders):
    """The ids of the sessions whose transcript one of `folders` holds."""
    out = []
    for folder in folders:
        try:
            names = os.listdir(folder)
        except OSError:
            continue
        out += [n[:-6] for n in names if n.endswith(".jsonl") and SESSION.fullmatch(n[:-6])]
    return list(dict.fromkeys(out))


def live_busy(own):
    """({session id}, {slug in lower case}) of every live session other than `own` whose status is busy, read from
    `~/.claude/sessions/`, where Claude Code keeps one file for each process."""
    sids, slugs = set(), set()
    for f in glob.glob(os.path.join(p4conf._config_dir(), "sessions", "*.json")):
        d = p4conf.read_json(f) or {}
        sid, cwd, pid = d.get("sessionId"), d.get("cwd"), d.get("pid")
        if sid == own or d.get("status") != "busy" or not (isinstance(pid, int) and p4conf.exe_of_pid(pid)):
            continue
        if isinstance(sid, str):
            sids.add(sid)
        if isinstance(cwd, str):
            slugs.add(slug_of(cwd).lower())
    return sids, slugs


def recent(path, own=""):
    """True when `path`, or an entry of the folder `path` that is not `own`'s, changed in the last QUIET_S seconds, and
    when it cannot be read."""
    now = time.time()
    try:
        if not os.path.isdir(path):
            return now - os.path.getmtime(path) < QUIET_S
        for e in os.scandir(path):
            if not (own and e.name.startswith(own)) and now - e.stat().st_mtime < QUIET_S:
                return True
    except OSError:
        return True
    return False


def _inside(path, folder):
    a, b = os.path.normcase(os.path.realpath(path)), os.path.normcase(os.path.realpath(folder))
    return a == b or a.startswith(b + os.sep)


def hold(link, target, guard=None):
    """Bring Claude Code's folder `link` to a link into the store's `target` -> its state, one of the module's flow:
    held, moving, other, linked, busy or failed. `guard` is asked before a folder that holds files is moved. The
    link is made under another name first and takes the folder's name by one rename, so the name is missing for no
    longer than the two calls between."""
    aside, swap = link + MOVING, link + SWAP
    if p4conf.is_link(link):
        if not hookio.same(link, target):
            return "other"
        return "moving" if os.path.isdir(aside) else "held"
    if os.path.lexists(link) and not os.path.isdir(link):
        return "other"
    if _inside(target, link):
        return "other"                                  # the store lies in the folder itself
    if os.path.isdir(aside):                            # a start cut between the rename and the link
        if os.path.lexists(link):
            merge(aside, link)
        else:
            os.rename(aside, link)
    there = os.path.isdir(link)
    full = there and bool(os.listdir(link))
    if full and guard is not None and guard():
        return "busy"
    try:
        os.makedirs(target, exist_ok=True)
        os.makedirs(os.path.dirname(link), exist_ok=True)
        if p4conf.is_link(swap):
            hookio.drop_link(swap)
        hookio.make_link(target, swap)
    except OSError:
        return "failed"
    try:
        if full:
            os.rename(link, aside)                      # refused while a file in it is held open
        elif there:
            os.rmdir(link)
        os.rename(swap, link)
    except OSError:
        if full and not os.path.lexists(link) and os.path.isdir(aside):
            os.rename(aside, link)
        if p4conf.is_link(swap):
            hookio.drop_link(swap)
        return "busy"
    return "moving" if full else "linked"


def _starts(a, b):
    """True when the file `a` begins with everything the file `b` holds."""
    try:
        n = os.path.getsize(b)
        if os.path.getsize(a) < n:
            return False
        with open(a, "rb") as fa, open(b, "rb") as fb:
            while n > 0:
                x = fb.read(min(n, 1 << 20))
                if not x or fa.read(len(x)) != x:
                    return False
                n -= len(x)
    except OSError:
        return False
    return True


def _carry(s, t):
    """The file `s` takes the name `t`, whole or not at all: one rename on one volume, else a copy that takes the name
    once it is complete."""
    try:
        os.replace(s, t)
        return
    except OSError:
        pass
    shutil.copy2(s, t + PART)
    os.replace(t + PART, t)
    os.remove(s)


def _merge_file(s, t, later=False):
    """One file of a move, by what `t` already holds:

      nothing                                        -> `s` takes the name
      everything `s` holds, and maybe more           -> `s` goes
      only the start of `s`                          -> `s` takes the name
      other lines, and `later`                       -> `s` was written after them: its lines come last
      other lines, of a `.jsonl`                     -> they were written since, through a link: the lines of `s`
                                                        come first
      anything else                                  -> `s` is kept beside it as `<name>.before-link`"""
    if not os.path.lexists(t):
        os.makedirs(os.path.dirname(t), exist_ok=True)
        _carry(s, t)
    elif _starts(t, s):
        os.remove(s)
    elif _starts(s, t):
        _carry(s, t)
    elif later or t.endswith(".jsonl"):
        with open(t + PART, "wb") as out:
            for p in ((t, s) if later else (s, t)):
                with open(p, "rb") as f:
                    shutil.copyfileobj(f, out)
        os.replace(t + PART, t)
        os.remove(s)
    else:
        keep = t + BEFORE
        if os.path.lexists(keep):
            keep += time.strftime(".%Y%m%d-%H%M%S")
        _carry(s, keep)


def _long(p):
    """`p` as Windows takes a path of any length, since a file deep in a project's folder passes 260 characters."""
    p = os.path.abspath(p)
    return p if os.name != "nt" or p.startswith("\\\\") else "\\\\?\\" + p


def merge(src, dst, first=()):
    """Move every file of `src` into `dst`, the files whose path begins with a name of `first` before the rest, and
    remove the folders it emptied -> the number of files it could not move, which stay in `src`."""
    src, dst = _long(src), _long(dst)
    names = []
    for d, _dirs, files in os.walk(src):
        names += [os.path.relpath(os.path.join(d, n), src) for n in files]
    names.sort(key=lambda r: (not any(f and r.startswith(f) for f in first), r))
    left = 0
    for r in names:
        try:
            _merge_file(os.path.join(src, r), os.path.join(dst, r))
        except OSError:
            left += 1
    for d, _dirs, _files in os.walk(src, topdown=False):
        try:
            os.rmdir(d)
        except OSError:
            pass
    return left


def record_path(p4):
    return p4conf.sub(p4, "temportal", RECORD)


def read(p4):
    d = p4conf.read_json(record_path(p4))
    return {k: v for k, v in (d or {}).items() if isinstance(k, str) and isinstance(v, str)}


def write(p4, rec):
    os.makedirs(os.path.dirname(record_path(p4)), exist_ok=True)
    p4conf.replace_text(record_path(p4), json.dumps(rec, indent=1, sort_keys=True, ensure_ascii=False) + "\n")


def on(p4):
    return os.path.isdir(p4) and p4conf.own_switch(p4, "keep") and p4conf.own_switch(p4, "links")


def debug_file(sid):
    return os.path.join(p4conf._config_dir(), DEBUG, sid + ".txt")


def session(payload, p4, let_go=None):
    """At SessionStart: the project's folder and each session's folders are held by the module's flow, and a link
    Claude Code removed, or whose place in the store is gone, leaves the record -> the lines for ezexe, one for a
    project's folder that began to move."""
    folder = project_folder(payload)
    if folder is None or not on(p4):
        return []
    let_go = let_go or (lambda args: hookio.let_go(os.path.abspath(__file__), args))
    own = payload.get("session_id") if isinstance(payload.get("session_id"), str) else ""
    own = own if SESSION.fullmatch(own) else ""
    busy_sids, busy_slugs = live_busy(own)
    rec = read(p4)
    new, lines, due = dict(rec), [], False
    place = p4conf.sub(p4, "projects", short_name(os.path.basename(folder)))
    sids = sessions_of(folder, folder + MOVING, place)
    began = not os.path.isdir(folder + MOVING)

    def took(link, target, guard):
        nonlocal due
        got = hold(link, target, guard)
        if got in ("held", "linked", "moving"):
            new[p4conf.fwd(link)] = p4conf.fwd(target)
        due = due or got == "moving"
        return got

    got = took(folder, place, lambda: os.path.basename(folder).lower() in busy_slugs or recent(folder, own))
    if got == "moving" and began:
        lines.append(f"Claude Code's folder {p4conf.fwd(folder)} is now a link into the store, and what it held is "
                     f"moving to {p4conf.fwd(place)}")
    for sid in dict.fromkeys(([own] if own else []) + sids):
        for kind, link, name in session_folders(sid):
            mine = sid == own
            if not mine and not p4conf.is_link(link) and not (os.path.isdir(link) and os.listdir(link)):
                continue                                # another session's, and nothing in it
            took(link, p4conf.sub(p4, kind, name), None if mine else (lambda: sid in busy_sids or recent(link)))
        due = due or (sid != own and os.path.isfile(debug_file(sid)))
    for link, target in list(new.items()):
        if not p4conf.is_link(link):
            new.pop(link)                               # Claude Code removed it, or a person made it a folder again
        elif not os.path.isdir(target):
            hookio.drop_link(link)                      # its place in the store was cleared: no link is left dangling
            new.pop(link)
    if new != rec:
        write(p4, new)
    if due:
        let_go(["finish", p4, own])
    return lines


def finish(p4, own=""):
    """What session() lets go of: every `.p4-moving` folder of the record is moved through its link, `own`'s files
    first, and the debug log of each quiet session of the project is moved into the store, its lines after the ones
    the store already holds -> the number of files left where they were."""
    left = 0
    for link in read(p4):
        if os.path.isdir(link + MOVING):
            left += merge(link + MOVING, link, (own,) if own else ())
    busy_sids, _slugs = live_busy(own)
    for sid in sessions_of(*glob.glob(os.path.join(p4conf.sub(p4, "projects"), "*"))):
        f = debug_file(sid)
        if sid == own or sid in busy_sids or not os.path.isfile(f) or recent(f):
            continue
        try:
            _merge_file(_long(f), _long(p4conf.sub(p4, DEBUG, sid + ".txt")), later=True)
        except OSError:
            left += 1
    return left


def release(p4):
    """Every folder the record holds is made a folder again, with what the store held for it moved back, and every
    debug log goes back to Claude Code's folder -> one line for each. `store.py unkeep` runs it."""
    out = []
    for link, target in read(p4).items():
        if not (p4conf.is_link(link) and hookio.same(link, target)):
            continue
        hookio.drop_link(link)
        os.makedirs(link, exist_ok=True)
        left = merge(target, link)
        out.append(f"moved {target} back to {link}" + (f", but for {left} files that stay in the store" if left else ""))
    logs = p4conf.sub(p4, DEBUG)
    if os.path.isdir(logs) and os.listdir(logs):
        left = merge(logs, os.path.join(p4conf._config_dir(), DEBUG))
        out.append(f"moved the debug logs of {logs} back" + (f", but for {left} that stay in the store" if left else ""))
    try:
        os.remove(record_path(p4))
    except OSError:
        pass
    return out


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) >= 2 and argv[0] == "finish":
        finish(argv[1], argv[2] if len(argv) > 2 else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
