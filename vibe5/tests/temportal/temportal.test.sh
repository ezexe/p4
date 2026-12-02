#!/bin/sh
# Tests of temportal's script, for sh, git and awk alone.
#
# Every case builds its repositories in a temporary directory and runs with a home directory of its own, so no test
# reads or writes the real ~/.claude or the real git settings. The reference pages are small ones the test writes, read
# from a directory in place of the site, and the transcripts of earlier sessions are ones it writes too. What the hooks
# start in the background runs in the foreground here, with TEMPORTAL_SYNC=1.
#
# usage: sh temportal.test.sh [shell]    the shell that runs the script under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SCRIPT="$HERE/../../plugins/temportal/scripts/temportal.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/temportal-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
# The script looks for a project no higher than the home directory, so with WORK for home, no case can reach a
# .claude/ outside WORK, such as one that something left in the system's temporary directory.
HOME=$WORK
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT TEMPORTAL_CALLS_MIN TEMPORTAL_SAID_MIN \
  TEMPORTAL_PAST_SESSIONS TEMPORTAL_DOCS_TTL 2>/dev/null || :
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$WORK"
TEMPORTAL_SYNC=1
TEMPORTAL_DOCS_BASE="$WORK/pages"
TEMPORTAL_DOCS_PAGES="hooks env-vars tools-reference"
export GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES TEMPORTAL_SYNC TEMPORTAL_DOCS_BASE TEMPORTAL_DOCS_PAGES
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main

PASS=0
FAILS=0
CASE=

ok() { PASS=$((PASS + 1)); }
no() {
  FAILS=$((FAILS + 1))
  printf 'FAIL [%s] %s\n' "$CASE" "$1"
}
check() { if "$@" >/dev/null 2>&1; then ok; else no "not true: $*"; fi; }
refute() { if "$@" >/dev/null 2>&1; then no "true, and it should not be: $*"; else ok; fi; }
is() { if [ "$1" = "$2" ]; then ok; else no "${3:-value}: expected [$2], got [$1]"; fi; }
has() {
  case "$1" in
    *"$2"*) ok ;;
    *) no "${3:-output} lacks [$2]: $(printf '%s' "$1" | head -c 600)" ;;
  esac
}
hasnt() {
  case "$1" in
    *"$2"*) no "${3:-output} holds [$2]" ;;
    *) ok ;;
  esac
}

tp() { "$SH" "$SCRIPT" "$@"; }
key() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
nat() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
json_ok() {
  if command -v node >/dev/null 2>&1; then
    printf '%s' "$1" | node -e 'JSON.parse(require("fs").readFileSync(0, "utf8"))' 2>/dev/null
  elif command -v python3 >/dev/null 2>&1 && python3 -c 'import json' >/dev/null 2>&1; then
    printf '%s' "$1" | python3 -c 'import json, sys; json.load(sys.stdin)' 2>/dev/null
  else
    return 0
  fi
}
# hook MODE DIR JSON: the hook MODE run for the session whose project directory is DIR, with JSON as its input. Its
# output must be nothing or one JSON object.
hook() {
  hk_out=$(printf '%s' "$3" | CLAUDE_PROJECT_DIR=$2 "$SH" "$SCRIPT" "$1")
  [ -z "$hk_out" ] || json_ok "$hk_out" || no "the $1 hook printed what is not JSON: $hk_out"
  printf '%s' "$hk_out"
}
start_input() { printf '{"session_id":"%s","cwd":"%s","transcript_path":"%s","source":"startup"}' "$1" "$(nat "$2")" "$(nat "$3")"; }
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q && echo code > "$1/main.txt" && commit "$1" "c1"
}
count_sessions() { awk -F '\t' -v id="$2" '$3 == id { s[$1] = 1 } END { n = 0; for (k in s) n++; print n }' "$1"; }

# --------------------------------------------------------------------------------------------- the pages

mkdir -p "$WORK/pages"
cat > "$WORK/pages/hooks.md" <<'EOF'
> ## Documentation Index
> Fetch the complete documentation index at: https://code.claude.com/docs/llms.txt

# Hooks reference

> Reference for hooks.

## Hook lifecycle

| Event | When it fires |
| :- | :- |
| `SessionStart` | When a session begins |
| `PostToolBatch` | After a batch of tool calls |
| `Stop` | When Claude finishes |

## Hook events

### SessionStart

Runs when a session starts.

### PostToolBatch

Runs once after every tool call in a batch has resolved.

```json
# not a heading
| `not_a_row` | inside a fence |
```

#### PostToolBatch input

| Field | Description |
| :- | :- |
| `tool_calls` | The calls of the batch |

### Stop

Runs when Claude finishes responding.

## See also

- [Hooks guide](https://example.invalid)
EOF
cat > "$WORK/pages/env-vars.md" <<'EOF'
# Environment variables

## Variables

| Variable | Purpose |
| :- | :- |
| `ANTHROPIC_API_KEY` | API key |
| `CLAUDE_CODE_FOO` | Foo |
| `CLAUDE_CODE_BAR` | Bar |
EOF
cat > "$WORK/pages/tools-reference.md" <<'EOF'
# Tools reference

## Tools

| Tool | Description | Permission required |
| :- | :- | :- |
| `Bash` | Runs shell commands | Yes |
| `Read` | Reads files | No |
EOF

# ------------------------------------------------------------------------------------------------------- cases

CASE=no-project
P="$WORK/plain"
newrepo "$P"
out=$(hook session-start "$P" "$(start_input s0 "$P" "$HOME/.claude/projects/x/s0.jsonl")")
is "$out" "" "session start where there is no .claude/"
check test ! -e "$P/.claude"
out=$(cd "$P" && "$SH" "$SCRIPT" status 2>&1)
check test $? -ne 0
has "$out" "no project here" "status where there is no .claude/"
is "$(printf '{"session_id":"s0","tool_calls":[]}' | CLAUDE_PROJECT_DIR=$P tp batch)" "" "a batch where there is no project"

CASE=home
out=$(hook session-start "$HOME" "$(start_input s0 "$HOME" "$HOME/.claude/projects/x/s0.jsonl")")
is "$out" "" "session start in the home directory"
check test ! -e "$HOME/.claude/.git"
mkdir -p "$HOME/.claude/skills/x/.claude"
out=$(hook session-start "$HOME/.claude/skills/x" "$(start_input s0 "$HOME/.claude/skills/x" "$HOME/.claude/projects/x/s0.jsonl")")
is "$out" "" "session start inside Claude Code's own directory"
check test ! -e "$HOME/.claude/skills/x/.claude/.git"

CASE=fresh
P="$WORK/fresh"
newrepo "$P"
mkdir -p "$P/.claude"
printf '{\n  "permissions": {"allow": []}\n}\n' > "$P/.claude/settings.json"
outer_head=$(git -C "$P" rev-parse HEAD)
TD="$HOME/.claude/projects/fresh"
mkdir -p "$TD/memory"
printf -- '- [A](a.md) — a fact\n' > "$TD/memory/MEMORY.md"
printf 'a fact\n' > "$TD/memory/a.md"
out=$(hook session-start "$P" "$(start_input s1 "$P" "$TD/s1.jsonl")")
has "$out" "is now a git repository of its own" "the first session start"
has "$out" "\"systemMessage\"" "the first session start"
has "$out" ".claude/settings.json now sends plan files to .claude/plans" "the first session start"
has "$out" "where 2 files of it were copied from" "the first session start"
check test -f "$P/.claude/.git/HEAD"
has "$(cat "$P/.claude/.git/info/exclude")" "/temportal/docs/" ".claude's exclude"
has "$(cat "$P/.claude/.git/info/exclude")" "worktrees/" ".claude's exclude"
has "$(cat "$P/.git/info/exclude")" "/.claude/" "the outer repository's exclude"
is "$(git -C "$P" status --porcelain)" "" "the outer repository's status"
is "$(git -C "$P" rev-parse HEAD)" "$outer_head" "the outer repository's HEAD"
has "$(cat "$P/.claude/settings.json")" '"plansDirectory": ".claude/plans"' "settings.json"
has "$(cat "$P/.claude/settings.json")" '"permissions"' "settings.json keeps what it held"
check json_ok "$(cat "$P/.claude/settings.json")"
has "$(cat "$P/.claude/settings.local.json")" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"" "settings.local.json"
check json_ok "$(cat "$P/.claude/settings.local.json")"
check test -f "$P/.claude/memory/a.md"
check test -f "$P/.claude/memory/MEMORY.md"
check test -x "$P/.claude/.git/hooks/pre-push"
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits"
log=$(git -C "$P/.claude" log -1 --format='%s%n%b')
has "$log" "SessionStart: " "the first checkpoint"
has "$log" "Temportal-Event: SessionStart" "the first checkpoint"
has "$log" "Temportal-Session: s1" "the first checkpoint"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status after the first checkpoint"
out=$(hook session-start "$P" "$(start_input s2 "$P" "$TD/s2.jsonl")")
is "$out" "" "a second session start"
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits after a second session start"
# Memory Claude Code wrote beside the transcripts before it read the setting comes in at the next start.
sleep 1
printf 'b fact\n' > "$TD/memory/b.md"
hook session-start "$P" "$(start_input s3 "$P" "$TD/s3.jsonl")" >/dev/null
check test -f "$P/.claude/memory/b.md"
rm -f "$P/.claude/memory/a.md"
hook session-start "$P" "$(start_input s4 "$P" "$TD/s4.jsonl")" >/dev/null
check test ! -e "$P/.claude/memory/a.md"
out=$(cd "$P" && tp status)
is "$(key "$out" claude)" repository "status"
is "$(key "$out" branch)" main "status"

CASE=subdir
P="$WORK/outer"
newrepo "$P"
mkdir -p "$P/sub/.claude"
hook session-start "$P/sub" "$(start_input s1 "$P/sub" "$HOME/.claude/projects/sub/s1.jsonl")" >/dev/null
check test -d "$P/sub/.claude/.git"
has "$(cat "$P/.git/info/exclude")" "/sub/.claude/" "the outer repository's exclude"
is "$(git -C "$P" status --porcelain)" "" "the outer repository's status"
mkdir -p "$P/sub/src/deep"
out=$(cd "$P/sub/src/deep" && tp status)
is "$(key "$out" project)" "$(nat "$P/sub")" "the project seen from below it"

CASE=below
# A session that starts below a project's directory is not in that project: Claude Code reads no .claude/ above the
# directory it starts in, so neither do the hooks. The commands, run by hand, look up.
P="$WORK/above"
mkdir -p "$P/.claude" "$P/src"
out=$(hook session-start "$P/src" "$(start_input s1 "$P/src" "$HOME/.claude/projects/above/s1.jsonl")")
is "$out" "" "a session start below a project"
check test ! -e "$P/.claude/.git"
check test ! -e "$P/.claude/settings.json"
out=$(printf '{"session_id":"s1","tool_calls":[]}' | CLAUDE_PROJECT_DIR=$P/src tp batch)
is "$out" "" "a batch below a project"
check test ! -e "$P/.claude/.git"
out=$(cd "$P/src" && tp status)
is "$(key "$out" project)" "$(nat "$P")" "status below a project"
is "$(key "$out" claude)" plain "status below a project"

CASE=no-outer
P="$WORK/lone"
mkdir -p "$P/.claude"
printf '{\n  "plansDirectory": "elsewhere"\n}\n' > "$P/.claude/settings.local.json"
out=$(hook session-start "$P" "$(start_input s1 "$P" "$HOME/.claude/projects/lone/s1.jsonl")")
has "$out" "is now a git repository of its own" "a project in no git repository"
hasnt "$out" "plan files" "a session start where settings.local.json sends plans elsewhere"
check test -d "$P/.claude/.git"
check test ! -e "$P/.claude/settings.json"
has "$(cat "$P/.claude/settings.local.json")" '"plansDirectory": "elsewhere"' "settings.local.json"
has "$(cat "$P/.claude/settings.local.json")" '"autoMemoryDirectory"' "settings.local.json"
check json_ok "$(cat "$P/.claude/settings.local.json")"

CASE=tracked
P="$WORK/tracked"
newrepo "$P"
mkdir -p "$P/.claude"
echo '{}' > "$P/.claude/settings.json"
commit "$P" "settings"
out=$(hook session-start "$P" "$(start_input s1 "$P" "$HOME/.claude/projects/tracked/s1.jsonl")")
has "$out" "tracks files in .claude/" "a tracked .claude"
check test ! -e "$P/.claude/.git"
is "$(git -C "$P" status --porcelain)" "" "the outer repository's status"

CASE=foreign
P="$WORK/foreign"
mkdir -p "$P/.claude"
echo "gitdir: /elsewhere" > "$P/.claude/.git"
out=$(hook session-start "$P" "$(start_input s1 "$P" "$HOME/.claude/projects/foreign/s1.jsonl")")
has "$out" "is not a directory" "a .claude whose .git is a file"
is "$(cat "$P/.claude/.git")" "gitdir: /elsewhere" "the .git file"
check test ! -e "$P/.claude/settings.json"

CASE=nested
P="$WORK/fresh"
newrepo "$P/.claude/skills/x"
git init -q --bare "$P/.claude/cache.git"
echo "rule" > "$P/.claude/rule.md"
CLAUDE_PROJECT_DIR=$P tp checkpoint Test s9
ex=$(cat "$P/.claude/.git/info/exclude")
has "$ex" "/skills/x/" ".claude's exclude"
has "$ex" "/cache.git/" ".claude's exclude"
files=$(git -C "$P/.claude" ls-files)
has "$files" "rule.md" ".claude's files"
hasnt "$files" "skills/x" ".claude's files"
hasnt "$files" "cache.git" ".claude's files"
is "$(git -C "$P/.claude" log -1 --format=%s)" "Test: rule.md" "the checkpoint's subject"
git -C "$P" worktree add -q "$P/.claude/worktrees/w1" -b w1 2>/dev/null
out=$(cd "$P/.claude/worktrees/w1" && tp status)
is "$(key "$out" project)" "$(nat "$P")" "the project seen from a worktree inside .claude"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status with a worktree in it"
# A session in that worktree is in the project whose .claude/ holds it.
echo "from the worktree" > "$P/.claude/rule2.md"
CLAUDE_PROJECT_DIR=$P/.claude/worktrees/w1 tp checkpoint Test s9
is "$(git -C "$P/.claude" log -1 --format=%s)" "Test: rule2.md" "a checkpoint from a session in a worktree"

CASE=guards
echo "one" > "$P/.claude/guarded.md"
touch "$P/.claude/.git/MERGE_HEAD"
n=$(git -C "$P/.claude" rev-list --count HEAD)
CLAUDE_PROJECT_DIR=$P tp checkpoint Test s9
is "$(git -C "$P/.claude" rev-list --count HEAD)" "$n" "commits during a merge"
rm -f "$P/.claude/.git/MERGE_HEAD"
git -C "$P/.claude" checkout -q --detach
CLAUDE_PROJECT_DIR=$P tp checkpoint Test s9
is "$(git -C "$P/.claude" rev-list --count HEAD)" "$n" "commits on a detached HEAD"
git -C "$P/.claude" checkout -q main
CLAUDE_PROJECT_DIR=$P tp checkpoint Test s9
is "$(git -C "$P/.claude" rev-list --count HEAD)" "$((n + 1))" "commits on a branch"

CASE=docs
P="$WORK/docs"
newrepo "$P"
mkdir -p "$P/.claude"
cat > "$P/.claude/settings.json" <<'EOF'
{
  "env": {"CLAUDE_CODE_FOO": "1"},
  "permissions": {"allow": ["Bash(npm test)"]},
  "hooks": {"Stop": []}
}
EOF
IN=$(start_input s1 "$P" "$HOME/.claude/projects/docs/s1.jsonl")
hook session-start "$P" "$IN" >/dev/null
out=$(hook docs "$P" "$IN")
has "$out" "has no baseline" "the first docs note"
has "$out" "define 20 items" "the first docs note"
has "$out" "unrecorded 3 (" "the first docs note"
D="$P/.claude/temportal/docs"
is "$(head -n 1 "$D/items.tsv")" "#v1" "the index's version"
items=$(cut -f 1 "$D/items.tsv")
for id in hooks#hooks-reference hooks#hook-lifecycle hooks#hook-lifecycle/SessionStart hooks#posttoolbatch \
  hooks#posttoolbatch-input/tool_calls hooks#stop env-vars#variables/ANTHROPIC_API_KEY tools-reference#tools/Bash; do
  has "$items" "$id" "the index"
done
hasnt "$items" "not_a_row" "the index"
hasnt "$items" "not-a-heading" "the index"
hasnt "$items" "see-also" "the index"
is "$(git -C "$P/.claude" ls-files temportal)" "" ".claude's files under temportal/ before an assessment"
out=$(cd "$P" && tp catalog)
has "$out" "unrecorded	hooks#stop	Stop" "the catalog"
has "$out" "unrecorded	env-vars#variables/CLAUDE_CODE_FOO" "the catalog"
has "$out" "unrecorded	tools-reference#tools/Bash" "the catalog"
hasnt "$out" "new	" "the catalog with no baseline"
has "$out" "the 17 new items are left out" "the catalog with no baseline"
out=$(cd "$P" && tp catalog --grep 'after every tool')
has "$out" "hooks#posttoolbatch" "a search of the pages"
hasnt "$out" "hooks#stop" "a search of the pages"
out=$(cd "$P" && tp show hooks#posttoolbatch)
has "$out" "Runs once after every tool call" "show"
has "$out" "state: new" "show"
has "$out" "no entry" "show"
for bad in '## hooks#nothing: skip
Nothing.' '## hooks#stop: clone
No place.' '## hooks#stop: skip' '## hooks#stop: skip
### a heading' 'text first
## hooks#stop: skip
Text.'; do
  out=$(cd "$P" && printf '%s\n' "$bad" | tp assess 2>&1)
  check test $? -ne 0
  has "$out" "temportal: assess:" "a wrong entry"
done
check test ! -e "$P/.claude/temportal/rubric.md"
out=$(cd "$P" && tp assess --seen <<'EOF'
## hooks#stop: clone .claude/settings.json hooks.Stop
Set by hand before the rubric.

## env-vars#variables/CLAUDE_CODE_FOO: clone .claude/settings.json env
Set by hand before the rubric.

## tools-reference#tools/Bash: clone .claude/settings.json permissions.allow
npm test is allowed.

## env-vars#variables/ANTHROPIC_API_KEY: skip
The project signs in another way.
EOF
)
has "$out" "3 clone, 1 skip" "the assessment"
has "$out" "the pages as fetched, 20 items" "the assessment"
R=$(cat "$P/.claude/temportal/rubric.md")
has "$R" "## Docs" "the rubric"
has "$R" "- Fetched: " "the rubric"
has "$R" "### hooks#stop" "the rubric"
has "$R" "- Into: .claude/settings.json hooks.Stop" "the rubric"
is "$(grep -c . "$P/.claude/temportal/catalog.tsv")" 20 "the baseline's lines"
check test -f "$D/base/hooks.md"
out=$(cd "$P" && tp catalog)
has "$out" "# 0 listed of 20 items" "the catalog after the baseline"
is "$(hook docs "$P" "$IN")" "" "the docs note when nothing differs"
sed -e 's/^Runs once after every tool call in a batch has resolved\./Runs once, after every tool call of a batch resolved./' \
  -e 's/^Runs when Claude finishes responding\./Runs when Claude finishes its response./' "$WORK/pages/hooks.md" > "$WORK/hooks.md.new"
mv "$WORK/hooks.md.new" "$WORK/pages/hooks.md"
sed -e '/ANTHROPIC_API_KEY/d' -e 's/^| `CLAUDE_CODE_BAR` | Bar |$/&\n| `CLAUDE_CODE_NEW` | New |/' "$WORK/pages/env-vars.md" > "$WORK/env.md.new"
mv "$WORK/env.md.new" "$WORK/pages/env-vars.md"
sed -e 's/"env": {"CLAUDE_CODE_FOO": "1"},/"env": {},/' "$P/.claude/settings.json" > "$WORK/s.new"
mv "$WORK/s.new" "$P/.claude/settings.json"
# Until the fetched copy is a day old, only the settings are read again.
out=$(hook docs "$P" "$IN")
has "$out" "missing 1 (env-vars#variables/CLAUDE_CODE_FOO)" "the docs note while the fetched copy stands"
hasnt "$out" "stale" "the docs note while the fetched copy stands"
hasnt "$out" "gone" "the docs note while the fetched copy stands"
out=$(TEMPORTAL_DOCS_TTL=0 hook docs "$P" "$IN")
has "$out" "stale 1 (hooks#stop)" "the docs note after the pages changed"
has "$out" "missing 1 (env-vars#variables/CLAUDE_CODE_FOO)" "the docs note after the pages changed"
has "$out" "gone 1 (env-vars#variables/ANTHROPIC_API_KEY)" "the docs note after the pages changed"
has "$out" "changed 1 (hooks#posttoolbatch)" "the docs note after the pages changed"
has "$out" "new 1 (env-vars#variables/CLAUDE_CODE_NEW)" "the docs note after the pages changed"
out=$(cd "$P" && tp show hooks#stop)
has "$out" "state: stale" "show"
has "$out" "finishes its response" "show, the pages as fetched"
has "$out" "finishes responding" "show, the baseline"
has "$out" "- Verdict: clone" "show, the entry"
out=$(cd "$P" && printf '## env-vars#variables/ANTHROPIC_API_KEY: drop\nThe pages no longer have it.\n' | tp assess)
has "$out" "1 dropped" "a drop"
hasnt "$(cat "$P/.claude/temportal/rubric.md")" "ANTHROPIC_API_KEY" "the rubric after a drop"
out=$(cd "$P" && tp status)
is "$(key "$out" catalog.stale)" 1 "status"
is "$(key "$out" catalog.gone)" 0 "status"
is "$(key "$out" rubric.docs)" 3 "status"
if command -v curl >/dev/null 2>&1; then
  out=$(TEMPORTAL_DOCS_TTL=0 TEMPORTAL_DOCS_BASE="file:///$(nat "$WORK/pages" | sed 's|^/||')" hook docs "$P" "$IN")
  has "$out" "stale 1 (hooks#stop)" "the docs note from pages fetched with curl"
fi

CASE=evidence
P="$WORK/evidence"
newrepo "$P"
mkdir -p "$P/.claude"
TD="$HOME/.claude/projects/evidence"
mkdir -p "$TD"
# t1, t2 and t3 are three sessions of the user's; t4 is a fork of t3, which holds copies of its prompt and call.
for t in t1 t2 t3 t4; do
  src=$t
  [ "$t" = t4 ] && src=t3
  {
    printf '{"type":"summary","summary":"x"}\n'
    printf '{"parentUuid":null,"promptId":"p-%s","type":"user","message":{"role":"user","content":"Please run the whole test suite before you commit anything. Thanks!\\n<pasted_content id=\\"1\\">\\nnot what the user said in this many words\\n</pasted_content>"},"uuid":"u-%s","timestamp":"2026-11-20T10:00:00.000Z","origin":{"kind":"human"}}\n' "$src" "$src"
    printf '{"parentUuid":"u1","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_%s_1","name":"Bash","input":{"command":"npm test","description":"Run tests"}}]},"type":"assistant","timestamp":"2026-11-20T10:00:01.000Z"}\n' "$src"
    printf '{"parentUuid":"u2","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_%s_2","name":"Write","input":{"file_path":"x","content":"\\"type\\":\\"tool_use\\",\\"name\\":\\"Bash\\",\\"input\\":{\\"command\\":\\"hidden\\"}"}}]},"type":"assistant","timestamp":"2026-11-20T10:00:02.000Z"}\n' "$src"
    if [ "$t" = t1 ] || [ "$t" = t2 ]; then
      printf '{"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_%s_3","name":"Bash","input":{"command":"ls -la"}}]},"type":"assistant","timestamp":"2026-11-20T10:00:03.000Z"}\n' "$src"
    fi
  } > "$TD/$t.jsonl"
done
hook session-start "$P" "$(start_input live "$P" "$TD/live.jsonl")" >/dev/null
E="$P/.claude/.git/temportal"
check test -f "$E/calls"
npm_id=$(awk -F '\t' '$4 == "Bash(npm test)" { print $3; exit }' "$E/calls")
said_id=$(awk -F '\t' '$4 == "please run the whole test suite before you commit anything" { print $3; exit }' "$E/said")
is "$(count_sessions "$E/calls" "$npm_id")" 3 "sessions with npm test, the fork's copy left out"
is "$(count_sessions "$E/said" "$said_id")" 3 "sessions with the request, the fork's copy left out"
hasnt "$(cat "$E/calls")" "hidden" "the calls index"
hasnt "$(cat "$E/said")" "pasted" "the said index"
has "$(cat "$E/past")" "t4" "the transcripts read"
hasnt "$(cat "$E/past" | grep -v '^live$')" "live" "the transcripts read"
batch() {
  printf '{"session_id":"%s"%s,"cwd":"x","permission_mode":"default","hook_event_name":"PostToolBatch","tool_calls":[{"tool_name":"Read","tool_input":{"file_path":"C:\\\\x\\\\y.txt"},"tool_use_id":"a","tool_response":"1\\tfoo \\"tool_name\\":\\"Bash\\""},{"tool_name":"Bash","tool_input":{"command":"%s","description":"x"},"tool_use_id":"b","tool_response":"ok"}]}' "$1" "$2" "$3"
}
out=$(hook batch "$P" "$(batch live "" "npm  test")")
has "$out" "This call ran in earlier sessions" "a recurring call"
has "$out" "Bash(npm test) [$npm_id] in 3 earlier sessions" "a recurring call"
has "$out" "\"hookEventName\":\"PostToolBatch\"" "a recurring call"
is "$(hook batch "$P" "$(batch live "" "npm test")")" "" "the same call again in the session"
is "$(hook batch "$P" "$(batch live "" "ls -la")")" "" "a call from two earlier sessions"
is "$(hook batch "$P" "$(batch sub ',"agent_id":"ag1"' "npm test")")" "" "a recurring call in a subagent"
has "$(cat "$E/calls")" "sub	" "the calls index takes a subagent's calls"
hook batch "$P" "$(batch live "" "sh /x/temportal.sh catalog")" >/dev/null
hasnt "$(cat "$E/calls")" "temportal.sh" "the calls index"
out=$(hook prompt "$P" '{"session_id":"live","prompt":"please run the WHOLE test suite, before you commit anything!\nAnd another thing here.","permission_mode":"default"}')
has "$out" "The user said this in earlier sessions" "a recurring request"
has "$out" "[$said_id] in 3 earlier sessions" "a recurring request"
is "$(cat "$E/turn-live")" "$said_id	\"please run the whole test suite before you commit anything\"" "the turn file"
out=$(hook stop "$P" '{"session_id":"live","stop_hook_active":true,"permission_mode":"default"}')
is "$out" "" "a stop that the stop hook already kept going"
out=$(hook stop "$P" '{"session_id":"live","stop_hook_active":false,"permission_mode":"plan"}')
is "$out" "" "a stop in plan mode"
out=$(hook stop "$P" '{"session_id":"live","stop_hook_active":false,"permission_mode":"default"}')
has "$out" "\"hookEventName\":\"Stop\"" "a stop with a recurrence left"
has "$out" "[$said_id]" "a stop with a recurrence left"
out=$(cd "$P" && tp show "$said_id")
has "$out" "sessions: 4" "show of a recurrence"
out=$(cd "$P" && printf '## %s: clone .claude/CLAUDE.md\nAsked for in three sessions; CLAUDE.md says it now.\n\n## %s: skip\nnpm test is cheap.\n' "$said_id" "$npm_id" | tp assess)
has "$out" "1 clone, 1 skip" "the assessment of recurrences"
n=$(git -C "$P/.claude" rev-list --count HEAD)
out=$(hook stop "$P" '{"session_id":"live","stop_hook_active":false,"permission_mode":"default"}')
is "$out" "" "a stop with every recurrence assessed"
is "$(git -C "$P/.claude" rev-list --count HEAD)" "$((n + 1))" ".claude's commits after the stop"
log=$(git -C "$P/.claude" log -1 --format='%s%n%b')
has "$log" "Stop: temportal/rubric.md" "the stop's checkpoint"
has "$log" "Temportal-Session: live" "the stop's checkpoint"
R=$(cat "$P/.claude/temportal/rubric.md")
has "$R" "## Turns" "the rubric"
has "$R" "- Said: please run the whole test suite before you commit anything" "the rubric"
has "$R" "- Call: Bash(npm test)" "the rubric"
# A clone verdict that did not take the call off the turns: it came up in three sessions after the verdict's date.
sed -e "/^### $npm_id\$/,/^### /s/^- Verdict: skip\$/- Verdict: clone/" -e "/^### $npm_id\$/,/^### /s/^- Assessed: .*/- Assessed: 2000-01-01/" \
  "$P/.claude/temportal/rubric.md" > "$WORK/r.new"
mv "$WORK/r.new" "$P/.claude/temportal/rubric.md"
out=$(hook batch "$P" "$(batch other "" "npm test")")
has "$out" "came up again after a clone verdict" "a call after its clone verdict"
hook session-end "$P" '{"session_id":"live","reason":"exit"}' >/dev/null
check test ! -e "$E/turn-live"
check test ! -e "$E/shown-live"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status after the session ends"
is "$(git -C "$P/.claude" log -1 --format=%s)" "SessionEnd: temportal/rubric.md" "the session end's checkpoint"

CASE=commands
out=$(tp help)
has "$out" "usage: sh temportal.sh" "help"
out=$(tp nothing 2>&1)
check test $? -eq 2

CASE=pre-push
P="$WORK/fresh"
git init -q --bare "$WORK/remote.git"
git -C "$P/.claude" remote add origin "$WORK/remote.git"
out=$(git -C "$P/.claude" push -q origin HEAD 2>&1)
is "$?" 0 "a push with no credential in it: $out"
printf '{\n  "env": {"GITHUB_TOKEN": "ghp_abcdefghijklmnopqrstuvwxyz0123456789"}\n}\n' > "$P/.claude/settings.local.json"
commit "$P/.claude" "a token slips in"
out=$(git -C "$P/.claude" push -q origin HEAD 2>&1)
check test "$?" -ne 0
has "$out" "credential-like values" "the refused push"
has "$out" "a token slips in" "the refused push names the commit"
hasnt "$out" "ghp_abcdefghijklmnopqrstuvwxyz0123456789" "the refused push does not print the value"
git -C "$P/.claude" reset -q --hard HEAD~1
printf '{\n  "env": {"my_api_key": "0123456789abcdef"}\n}\n' > "$P/.claude/settings.json"
commit "$P/.claude" "a named secret slips in"
out=$(git -C "$P/.claude" push -q origin HEAD 2>&1)
check test "$?" -ne 0
has "$out" "a named secret slips in" "the refused push names the commit"
out=$(git -C "$P/.claude" push -q --no-verify origin HEAD 2>&1)
is "$?" 0 "a push with --no-verify: $out"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (script run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
