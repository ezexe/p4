"""hookio.py: what every p4-temportal hook script reads the same way, kept once here. A hook's input is the JSON
Claude Code writes on its stdin, and its project is CLAUDE_PROJECT_DIR, which Claude Code sets for a hook, else the
input's `cwd`, as the hooks reference describes both. make_link makes a folder a link to another and drop_link removes
the link itself, never by entering it. let_go starts a script in a process of its own. Only p4-temportal's hooks
import it; p4conf.py beside this file holds is_link and the store's own-repository test.
"""

import json
import os
import subprocess
import sys


def payload_from_stdin():
    """The hook's JSON input on stdin, or {} when it cannot be read."""
    try:
        return json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    except Exception:
        return {}


def project_root(payload):
    """The project a hook runs for: CLAUDE_PROJECT_DIR, else the input's cwd, else the working folder."""
    return os.environ.get("CLAUDE_PROJECT_DIR") or payload.get("cwd") or os.getcwd()


def make_link(target, link):
    """Make `link` a link to the folder `target`: a junction on Windows, which needs no privilege and reaches another
    volume, and a symlink elsewhere."""
    if os.name == "nt":
        import _winapi
        _winapi.CreateJunction(os.path.abspath(target), os.path.abspath(link))
    else:
        os.symlink(os.path.abspath(target), link, target_is_directory=True)


def drop_link(link):
    """Remove the link itself, never what it reaches: a junction is removed as a folder, which drops only its reparse
    point."""
    if os.path.islink(link):
        os.unlink(link)
    else:
        os.rmdir(link)


def let_go(script, args):
    """Start `script` with `args` in a process of its own and return at once -> True when it started. The process
    outlives the one that asked and holds none of its handles: on Windows it has a console of its own that shows no
    window, which the git it runs shares, and a process group of its own, and elsewhere a session of its own."""
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
    try:
        subprocess.Popen([sys.executable, "-I", "-X", "utf8", script, *args],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         creationflags=flags if os.name == "nt" else 0, start_new_session=os.name != "nt",
                         close_fds=True)
    except OSError:
        return False
    return True


def same(a, b):
    """True when two paths name one place."""
    return os.path.normcase(os.path.realpath(a)) == os.path.normcase(os.path.realpath(b))


def settings_store(p4):
    """The store whose p4.json holds for a session whose own store is `p4`: the main checkout's `.claude/p4` where
    `p4` lies in a git worktree, or under a folder of a repository, and the main checkout has a store, and `p4`
    itself anywhere else.

    p4.json holds what ezexe turned on for the project, and a worktree is one more checkout of that project. Claude
    Code keeps a project's own configuration the same way. https://code.claude.com/docs/en/settings.md, "Where
    Claude Code keeps the local file in a git repository": "In a worktree, it uses the file at the main checkout's
    root". https://code.claude.com/docs/en/worktrees.md, "What worktrees share with the main checkout": in a
    worktree session started from the desktop app "Claude Code reads project configuration such as settings, hooks,
    skills, agents, commands" and more "from the main checkout's root", and `${CLAUDE_PROJECT_DIR}` points at it.
    So a p4.json a worktree's own store came to hold is read by nobody, and none is written there."""
    import p4conf                                       # beside this file, where each script puts its folder first
    p4 = os.path.abspath(p4)
    if os.path.basename(p4) != "p4" or os.path.basename(os.path.dirname(p4)) != ".claude":
        return p4
    root = os.path.dirname(os.path.dirname(p4))
    main, in_git = p4conf.main_root(root)
    there = os.path.join(main, ".claude", "p4")
    return there if in_git and not same(main, root) and os.path.isdir(there) else p4
