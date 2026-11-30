#!/usr/bin/env python3
"""compact.py: p4-temportal's command hook at PreCompact.

  keep   prints the keep list, which Claude Code uses as the instructions of the compaction summary, by
         https://code.claude.com/docs/en/hooks.md, "PreCompact output".

  the instructions the hook is handed already hold the list, as beneath the hooks module   -> it prints nothing
  they do not, as in a session where no hooks module loads                                 -> it prints the list

The list is register.ts's KEEP word for word, held so by test_hooks_json.py.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # the runner starts python with -I
from hookio import payload_from_stdin  # noqa: E402 - the hook input p4-temportal's scripts share

KEEP = ("Keep each of these verbatim in the summary, one to a line: every session id, every file path, every branch, "
        "every commit hash, every decision with its source, every open item, and the path of every state page and "
        "hand-over note.")


def kept(payload):
    """What the hook prints for its input: the keep list, or '' when the instructions already hold it."""
    told = payload.get("custom_instructions")
    return "" if isinstance(told, str) and KEEP in told else KEEP


def main():
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    sub = sys.argv[1] if len(sys.argv) > 1 else ""
    if sub != "keep":
        print(f"compact.py: unknown subcommand {sub!r}", file=sys.stderr)   # stdout would be read as instructions
        return 0
    text = kept(payload_from_stdin())
    if text:
        print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
