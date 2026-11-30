#!/usr/bin/env python3
"""links.py: p4-temportal's links. A folder Claude Code writes under `~/.claude` for one project or one session is made
a link into the store's `temportal/`, so Claude Code writes there by its own path and no setting is asked of
anyone. It covers what Claude Code itself writes. A folder the model's own tools write in is never linked: a write
through a link into `.claude/` is refused as a sensitive file, measured on Claude Code 2.1.331 for the session
scratchpad in the default, accept-edits and auto modes.

  kind           Claude Code's folder                  under temportal/             whose     when
  projects       ~/.claude/projects/<slug>/            projects/<name>/             project   SessionStart
  file-history   ~/.claude/file-history/<session>/     file-history/<session>/      session   SessionStart

<name> is short_name(<slug>), the last part of the slug and eight characters of its hash: a slug is the project's
whole path, and the store's path with it in full passes the 260 characters a Windows path holds, measured.

The state of one folder, by hold():

  the folder is a link to its place in the store?
  |- yes -> held; a `.p4-moving` folder beside it is what an earlier start had not finished moving -> moving
  |- it is a link to another place, or a file -> other: left as it is
  |- it is not there, or it is empty -> the link is made -> linked
  `- it holds files
       |- another session wrote in it in the last QUIET_S seconds, or is busy -> busy: tried again at a later start
       `- it is renamed to `<folder>.p4-moving`, the link is made in its place, and a process let go of moves every
          file through the link -> moving

`store.py make` calls session() at each SessionStart, after the store is made. `store.py unkeep` calls release(), which
moves every linked folder back. Both switches of the `claude` section of p4.json turn it off: `keep` and `links`.

  merge <from> <into> [<first>]   move every file of <from> into <into>, the ones named <first>... first; the command
                                  session() lets go of, and nothing a hook runs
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
PART = ".p4-part"           # a file being written whole before it takes its name
BEFORE = ".before-link"     # a file that differs from the one of its name the link already holds, kept beside it
RECORD = "links.json"       # in temportal/: {Claude Code's folder: its place in the store}
QUIET_S = 60                # a project's folder is moved only when no other session wrote in it for this long
SESSION = re.compile(r"[0-9a-fA-F-]{8,64}")


def slug_of(cwd):
    """The name of a project's folder under `~/.claude/projects/`, as p4conf.default_memory builds it."""
    return re.sub(r"[^A-Za-z0-9]", "-", os.path.normpath(cwd))


def short_name(slug):
    """A project folder's name in the store: the slug's last part, 24 characters of it at most, and eight characters
    of the hash of the slug in lower case, so two folders that differ only in the path before it stay apart."""
    tail = slug.strip("-").rsplit("-", 1)[-1][:24] or "project"
    return f"{tail}-{hashlib.sha1(slug.lower().encode('utf-8')).hexdigest()[:8]}"


def kinds(payload):
    """[(kind, Claude Code's folder, its name under temportal/<kind>/)] for the session of a hook's input:
    none unless its transcript lies in a folder of `~/.claude/projects/`, as a session Claude Code runs has it."""
    home = p4conf._config_dir()
    transcript = payload.get("transcript_path")
    if not (isinstance(transcript, str) and transcript):
        return []
    folder = os.path.dirname(os.path.abspath(transcript))
    if not hookio.same(os.path.dirname(folder), os.path.join(home, "projects")):
        return []
    out = [("projects", folder, short_name(os.path.basename(folder)))]
    sid = payload.get("session_id")
    if isinstance(sid, str) and SESSION.fullmatch(sid):
        out.append(("file-history", os.path.join(home, "file-history", sid), sid))
    return out


def busy(folder, own):
    """True while another session writes in the project's folder: a file of another session changed in the last
    QUIET_S seconds, or `~/.claude/sessions/` holds a live session of this folder whose status is busy."""
    now = time.time()
    try:
        for e in os.scandir(folder):
            if not (own and e.name.startswith(own)) and now - e.stat().st_mtime < QUIET_S:
                return True
    except OSError:
        return True
    slug = os.path.basename(folder).lower()
    for f in glob.glob(os.path.join(p4conf._config_dir(), "sessions", "*.json")):
        d = p4conf.read_json(f) or {}
        cwd, pid = d.get("cwd"), d.get("pid")
        if d.get("sessionId") == own or d.get("status") != "busy" or not isinstance(cwd, str):
            continue
        if slug_of(cwd).lower() == slug and isinstance(pid, int) and p4conf.exe_of_pid(pid):
            return True
    return False


def _inside(path, folder):
    a, b = os.path.normcase(os.path.realpath(path)), os.path.normcase(os.path.realpath(folder))
    return a == b or a.startswith(b + os.sep)


def hold(link, target, guard=None):
    """Bring Claude Code's folder `link` to a link into the store's `target` -> its state, one of the module's flow:
    held, moving, other, linked, busy or failed. `guard` is asked before a folder that holds files is moved."""
    aside = link + MOVING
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
    full = os.path.isdir(link) and bool(os.listdir(link))
    if full and guard is not None and guard():
        return "busy"
    os.makedirs(target, exist_ok=True)
    try:
        if full:
            os.rename(link, aside)                      # refused while a file in it is held open
        elif os.path.isdir(link):
            os.rmdir(link)
        else:
            os.makedirs(os.path.dirname(link), exist_ok=True)
    except OSError:
        return "busy"
    try:
        hookio.make_link(target, link)
    except OSError:
        if full:
            try:
                os.rename(aside, link)
            except OSError:
                pass
        return "failed"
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


def _merge_file(s, t):
    """One file of a move, by what `t` already holds:

      nothing                              -> `s` takes the name
      everything `s` holds, and maybe more -> `s` goes
      only the start of `s`                -> `s` takes the name
      other lines, and it is a `.jsonl`    -> they were written through the link since: the lines of `s` come first
      anything else                        -> `s` is kept beside it as `<name>.before-link`"""
    if not os.path.lexists(t):
        os.makedirs(os.path.dirname(t), exist_ok=True)
        _carry(s, t)
    elif _starts(t, s):
        os.remove(s)
    elif _starts(s, t):
        _carry(s, t)
    elif t.endswith(".jsonl"):
        with open(t + PART, "wb") as out:
            for p in (s, t):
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


def session(payload, p4, let_go=None):
    """At SessionStart: each folder of kinds() is held, and a folder Claude Code removed, or whose place in the store
    is gone, leaves the record, its dangling link with it -> the lines for ezexe, one for each folder that began to
    move."""
    if not on(p4):
        return []
    let_go = let_go or (lambda args: hookio.let_go(os.path.abspath(__file__), args))
    own = payload.get("session_id") if isinstance(payload.get("session_id"), str) else ""
    rec = read(p4)
    new, lines = dict(rec), []
    for kind, link, name in kinds(payload):
        target = p4conf.sub(p4, kind, name)
        began = not os.path.isdir(link + MOVING)
        got = hold(link, target, (lambda: busy(link, own)) if kind == "projects" else None)
        if got in ("held", "linked", "moving"):
            new[p4conf.fwd(link)] = p4conf.fwd(target)
        if got == "moving":
            let_go(["merge", link + MOVING, link, own])     # through the link, by the paths Claude Code writes
            if began:
                lines.append(f"Claude Code's folder {p4conf.fwd(link)} is now a link into the store, and what it "
                             f"held is moving to {p4conf.fwd(target)}")
    for link, target in list(new.items()):
        if not p4conf.is_link(link):
            new.pop(link)                               # Claude Code removed it, or a person made it a folder again
        elif not os.path.isdir(target):
            hookio.drop_link(link)                      # its place in the store was cleared: no link is left dangling
            new.pop(link)
    if new != rec:
        write(p4, new)
    return lines


def release(p4):
    """Every folder the record holds is made a folder again, with what the store held for it moved back -> one line for
    each. `store.py unkeep` runs it."""
    out = []
    for link, target in read(p4).items():
        if not (p4conf.is_link(link) and hookio.same(link, target)):
            continue
        hookio.drop_link(link)
        os.makedirs(link, exist_ok=True)
        left = merge(target, link)
        out.append(f"moved {target} back to {link}" + (f", but for {left} files that stay in the store" if left else ""))
    try:
        os.remove(record_path(p4))
    except OSError:
        pass
    return out


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) >= 3 and argv[0] == "merge":
        merge(argv[1], argv[2], tuple(a for a in argv[3:] if a))
    return 0


if __name__ == "__main__":
    sys.exit(main())
