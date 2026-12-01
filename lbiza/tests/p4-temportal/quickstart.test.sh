#!/bin/sh
# Tests of the claude-directory quickstart, for sh and git alone.
#
# Every case builds its repositories in a temporary directory and runs with a home directory of its own, so no
# test reads or writes the real ~/.claude or the real git settings.
#
# usage: sh quickstart.test.sh [shell]    the shell that runs the script under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SCRIPT="$HERE/../../plugins/p4-temportal/skills/claude-directory/scripts/quickstart.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/quickstart-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
HOME="$WORK/home"
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR P4_TEMPORTAL_GLOBAL_WRITES 2>/dev/null || :
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$WORK"
export GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES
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
    *) no "${3:-output} lacks [$2]: $(printf '%s' "$1" | head -c 400)" ;;
  esac
}
hasnt() {
  case "$1" in
    *"$2"*) no "${3:-output} holds [$2]" ;;
    *) ok ;;
  esac
}

qs() { "$SH" "$SCRIPT" "$@"; }
key() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
plan_id() { printf '%s\n' "$1" | sed -n 's/^plan: //p' | head -n 1; }
nat() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
json_ok() {
  if command -v node >/dev/null 2>&1; then
    printf '%s' "$1" | node -e 'JSON.parse(require("fs").readFileSync(0, "utf8"))' 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    printf '%s' "$1" | python3 -c 'import json, sys; json.load(sys.stdin)' 2>/dev/null
  else
    return 0
  fi
}
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q && echo code > "$1/main.txt" && commit "$1" "c1"
}
# apply_all DIR: DIR's project, brought through plan and apply.
apply_all() {
  aa_plan=$(qs plan --project "$1")
  qs apply --project "$1" --plan "$(plan_id "$aa_plan")"
}

# ------------------------------------------------------------------------------------------------------- cases

CASE=fresh
P="$WORK/fresh"
newrepo "$P"
st=$(qs status --project "$P")
is "$(key "$st" state)" init-required "state"
is "$(key "$st" claude_dir)" missing "claude_dir"
is "$(key "$st" project)" "$(nat "$P")" "project"
before=$(git -C "$P" status --porcelain)
pl=$(qs plan --project "$P")
has "$pl" "create .claude/ and run git init" "plan"
has "$pl" "plan: " "plan"
out=$(apply_all "$P")
is "$?" 0 "apply's exit"
has "$out" "done     init" "apply"
has "$out" "The project's repository is as it was" "apply"
check test -d "$P/.claude/.git"
check test -f "$P/.claude/rules/claude-directory.md"
check test -f "$P/.claude/settings.json"
check test -f "$P/.claude/CLAUDE.md"
check test -f "$P/.claude/settings.local.json"
check test -d "$P/.claude/memory"
check test -f "$P/.claude/.git/hooks/pre-push"
for d in skills agents workflows output-styles commands agent-memory; do check test -f "$P/.claude/$d/.gitkeep"; done
is "$(git -C "$P" status --porcelain)" "$before" "the project's status after apply"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status after apply"
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits"
has "$(cat "$P/.claude/settings.local.json")" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"" "local settings"
has "$(cat "$P/.claude/settings.json")" '"plansDirectory": ".claude/plans"' "base settings"
has "$(cat "$P/.claude/CLAUDE.md")" "# fresh" "base CLAUDE.md"
check json_ok "$(cat "$P/.claude/settings.json")"
check json_ok "$(cat "$P/.claude/settings.local.json")"
st=$(qs status --project "$P")
is "$(key "$st" state)" set-up "state after apply"
is "$(key "$st" plan_actions)" 0 "actions left after apply"
has "$(qs plan --project "$P")" "apply would do nothing" "second plan"
has "$(qs apply --project "$P")" "Nothing to do" "second apply"
echo x > "$P/new.txt"
git -C "$P" add -A
hasnt "$(git -C "$P" diff --cached --name-only)" ".claude" "the project's index after add -A"
git -C "$P" reset -q
rm -f "$P/new.txt"

CASE=inside
is "$(key "$(qs status --project "$P/.claude")" project)" "$(nat "$P")" "project seen from .claude"
is "$(key "$(qs status --project "$P/.claude/rules")" project)" "$(nat "$P")" "project seen from .claude/rules"
mkdir -p "$P/src/deep"
is "$(key "$(qs status --project "$P/src/deep")" project)" "$(nat "$P")" "project seen from a subdirectory"
is "$(key "$(qs status --project "$P/.claude")" state)" set-up "state seen from .claude"

CASE=worktree
git -C "$P" worktree add -q "$P/.claude/worktrees/w1" -b w1 2>/dev/null
st=$(qs status --project "$P/.claude/worktrees/w1")
is "$(key "$st" project)" "$(nat "$P")" "project seen from a worktree"
is "$(key "$st" worktree)" "$(nat "$P/.claude/worktrees/w1")" "worktree"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status with a worktree in it"
is "$(key "$st" plan_actions)" 0 "actions with a worktree in .claude"
hk=$(printf '{"cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' "$(nat "$P/.claude/worktrees/w1")" | qs hook-session)
has "$hk" "is a worktree of that project" "session hook in a worktree"
has "$hk" "Where this project's Claude Code files belong" "session hook in a worktree"

CASE=repair
rm -f "$P/.claude/rules/claude-directory.md"
echo "work in progress" > "$P/.claude/notes.md"
st=$(qs status --project "$P")
is "$(key "$st" state)" set-up "state"
is "$(key "$st" plan_ids)" "base commit" "plan ids"
apply_all "$P" >/dev/null
check test -f "$P/.claude/rules/claude-directory.md"
is "$(git -C "$P/.claude" status --porcelain)" "?? notes.md" ".claude's status: the reader's own file stays uncommitted"
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits: the file put back is the one committed"
rm -f "$P/.claude/notes.md"
echo "# another rule" > "$P/.claude/rules/mine.md"
rm -f "$P/.claude/skills/.gitkeep"
rmdir "$P/.claude/skills"
git -C "$P/.claude" commit -qam "skills goes"
apply_all "$P" >/dev/null
is "$(git -C "$P/.claude" status --porcelain)" "?? rules/mine.md" ".claude's status: only what the run wrote is committed"
is "$(git -C "$P/.claude" log -1 --format=%s)" "The quickstart brings .claude up to date" ".claude's last commit"
rm -f "$P/.claude/rules/mine.md"

CASE=plain
P="$WORK/plain"
newrepo "$P"
printf '# venv\n.venv/\n\n# what Claude writes\n# in two lines\n.claude/*\n!.claude/skills/\n\n# python\n__pycache__/\n' > "$P/.gitignore"
commit "$P" "ignore"
# The memory setting names another folder under .claude/, as an earlier layout did. That memory is moved.
mkdir -p "$P/.claude/old/store/memory/topics" "$P/.claude/worktrees/old" "$P/.claude/old/.venv/lib"
printf '{\n  "autoMemoryDirectory": "%s/.claude/old/store/memory"\n}\n' "$(nat "$P")" > "$P/.claude/settings.local.json"
echo "- a note" > "$P/.claude/old/store/memory/MEMORY.md"
echo "a topic" > "$P/.claude/old/store/memory/topics/one.md"
echo junk > "$P/.claude/worktrees/old/file"
echo junk > "$P/.claude/old/.venv/lib/x.py"
st=$(qs status --project "$P")
is "$(key "$st" state)" init-required "state"
is "$(key "$st" claude_dir)" plain "claude_dir"
is "$(key "$st" plan_ids)" "init exclude runtime-exclude base local-settings gitignore pre-push commit" "plan ids"
pl=$(qs plan --project "$P")
has "$pl" "run git init in the existing .claude/" "plan"
has "$pl" "(lines 4 5 6 7 8)" "plan"
has "$pl" "instead of $(nat "$P")/.claude/old/store/memory, and move the 2 memory file(s) there into .claude/memory/" "plan"
apply_all "$P" >/dev/null
is "$(cat "$P/.claude/memory/MEMORY.md")" "- a note" "the moved index"
is "$(cat "$P/.claude/memory/topics/one.md")" "a topic" "the moved topic file"
refute test -e "$P/.claude/old/store"
check test -f "$P/.claude/old/.venv/lib/x.py"
has "$(cat "$P/.claude/settings.local.json")" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"" "local settings"
is "$(cat "$P/.gitignore")" "$(printf '# venv\n.venv/\n\n# python\n__pycache__/')" ".gitignore after apply"
is "$(git -C "$P" status --porcelain)" " M .gitignore" "the project's status"
tracked=$(git -C "$P/.claude" ls-files)
has "$tracked" "settings.local.json" ".claude's files"
has "$tracked" "memory/MEMORY.md" ".claude's files"
has "$tracked" "memory/topics/one.md" ".claude's files"
hasnt "$tracked" "old/store" ".claude's files"
hasnt "$tracked" "worktrees/" ".claude's files"
hasnt "$tracked" ".venv" ".claude's files"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"
is "$(key "$(qs status --project "$P")" plan_actions)" 0 "actions left"

CASE=tracked
P="$WORK/tracked"
mkdir -p "$P/.claude/skills/x"
git -C "$P" init -q
echo code > "$P/main.txt"
echo '{"a":1}' > "$P/.claude/settings.json"
echo "# skill" > "$P/.claude/skills/x/SKILL.md"
commit "$P" "c1 adds settings"
echo '{"a":2}' > "$P/.claude/settings.json"
commit "$P" "c2 changes settings"
echo more >> "$P/main.txt"
commit "$P" "c3 source only"
cp -R "$P" "$WORK/tracked-nohist"
cp -R "$P" "$WORK/tracked-refuse"
# git subtree is a part of git that some systems package apart. Without it the history stays behind.
if [ -f "$(git --exec-path)/git-subtree" ]; then SUBTREE=yes; else SUBTREE=no; fi
st=$(qs status --project "$P")
pl=$(qs plan --project "$P")
if [ "$SUBTREE" = yes ]; then
  has "$(key "$st" plan_ids)" "history init untrack exclude" "plan ids"
  has "$pl" "carry the 2 commit(s)" "plan"
else
  has "$(key "$st" plan_ids)" "init untrack exclude" "plan ids"
  hasnt "$pl" "carry the" "plan"
fi
has "$pl" "Another clone that pulls that commit loses its copies" "plan"
out=$(apply_all "$P")
has "$out" "left uncommitted for a reader to commit: the removal of .claude/ files is staged" "apply"
log=$(git -C "$P/.claude" log --format=%s)
if [ "$SUBTREE" = yes ]; then
  has "$log" "c1 adds settings" ".claude's history"
  has "$log" "c2 changes settings" ".claude's history"
fi
hasnt "$log" "c3 source only" ".claude's history"
check test -f "$P/.claude/settings.json"
check test -f "$P/.claude/skills/x/SKILL.md"
status=$(git -C "$P" status --porcelain)
has "$status" "D  .claude/settings.json" "the project's status"
has "$status" "D  .claude/skills/x/SKILL.md" "the project's status"
hasnt "$status" "??" "the project's status"
is "$(git -C "$P" branch --list 'p4-temportal-*')" "" "the temporary branch is gone"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"
has "$(cat "$P/.claude/settings.json")" '{"a":2}' "the existing settings.json is kept"
has "$(qs plan --project "$P")" "sets no plansDirectory" "plan after apply"

CASE=tracked-nohist
P="$WORK/tracked-nohist"
pl=$(qs plan --project "$P")
if [ "$SUBTREE" = yes ]; then
  qs apply --project "$P" --plan "$(plan_id "$pl")" --skip history >/dev/null
else
  qs apply --project "$P" --plan "$(plan_id "$pl")" >/dev/null
fi
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits without the history"
has "$(git -C "$P" status --porcelain)" "D  .claude/settings.json" "the project's status"

CASE=tracked-refuse
P="$WORK/tracked-refuse"
pl=$(qs plan --project "$P")
out=$(qs apply --project "$P" --plan "$(plan_id "$pl")" --skip untrack 2>&1)
is "$?" 2 "exit when a required action is skipped"
has "$out" "untrack is not optional" "refusal"
refute test -e "$P/.claude/.git"
out=$(qs apply --project "$P" --plan "$(plan_id "$pl")" --skip nosuch 2>&1)
is "$?" 2 "exit when an unknown action is skipped"
out=$(qs apply --project "$P" --plan 000000000000 2>&1)
is "$?" 2 "exit when the plan id is not the plan's"
has "$out" "Run plan again" "refusal"
out=$(qs apply --project "$P" 2>&1)
is "$?" 2 "exit with no plan id"
refute test -e "$P/.claude/.git"
is "$(git -C "$P" status --porcelain)" "" "the project's status after the refusals"
echo "# late" > "$P/CLAUDE.md"
out=$(qs apply --project "$P" --plan "$(plan_id "$pl")" 2>&1)
is "$?" 2 "exit when the project changed after the plan"

CASE=claude-md
P="$WORK/md"
newrepo "$P"
mkdir -p "$P/docs"
echo guide > "$P/docs/guide.md"
echo readme > "$P/README.md"
{
  printf '# Proj\n\n'
  printf 'See @README.md and @docs/guide.md, also @missing/file.md and mail user@example.com.\n'
  printf 'In code `@docs/guide.md` stays.\n\n'
  printf '```\n@docs/guide.md\n```\n'
  printf -- '- @~/.claude/mine.md\n'
} > "$P/CLAUDE.md"
commit "$P" "docs"
pl=$(qs plan --project "$P")
has "$pl" "move CLAUDE.md to .claude/CLAUDE.md, with ../ put before its 2 relative @import(s)" "plan"
has "$pl" "missing/file.md" "plan"
hasnt "$(key "$(qs status --project "$P")" plan_ids)" "nosuch" "plan ids"
apply_all "$P" >/dev/null
refute test -e "$P/CLAUDE.md"
md=$(cat "$P/.claude/CLAUDE.md")
has "$md" "See @../README.md and @../docs/guide.md, also @missing/file.md and mail user@example.com." "moved CLAUDE.md"
has "$md" 'In code `@docs/guide.md` stays.' "moved CLAUDE.md"
has "$md" "$(printf '```\n@docs/guide.md\n```')" "moved CLAUDE.md"
has "$md" "- @~/.claude/mine.md" "moved CLAUDE.md"
has "$(git -C "$P" status --porcelain)" "D  CLAUDE.md" "the project's status"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"

CASE=agents-md
P="$WORK/agentsmd"
newrepo "$P"
echo "# for every agent" > "$P/AGENTS.md"
commit "$P" "agents"
pl=$(qs plan --project "$P")
has "$pl" "AGENTS.md stays at the project's root" "plan"
apply_all "$P" >/dev/null
is "$(head -n 1 "$P/.claude/CLAUDE.md")" "@../AGENTS.md" "the base CLAUDE.md's first line"
check test -f "$P/AGENTS.md"

CASE=not-a-repository
P="$WORK/norepo"
mkdir -p "$P"
st=$(qs status --project "$P")
is "$(key "$st" state)" not-a-repository "state"
has "$(qs plan --project "$P")" "There is no plan" "plan"
out=$(qs apply --project "$P" --plan x 2>&1)
is "$?" 2 "apply's exit"
has "$out" "Nothing was changed" "apply"
refute test -e "$P/.claude"

CASE=home
H2="$WORK/home2"
mkdir -p "$H2/.claude/plugins/marketplaces/m"
git -C "$H2" init -q
is "$(key "$(export HOME="$H2"; qs status --project "$H2")" state)" home-directory "state at the home directory"
rm -rf "$H2/.git"
git -C "$H2/.claude/plugins/marketplaces/m" init -q
is "$(key "$(export HOME="$H2"; qs status --project "$H2/.claude/plugins/marketplaces/m")" state)" global-config-dir "state under ~/.claude"

CASE=memory
P="$WORK/memory"
newrepo "$P"
gkey=$(nat "$P" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$HOME/.claude/projects/$gkey/memory" "$WORK/elsewhere"
printf -- '- [role](user_role.md)\n' > "$HOME/.claude/projects/$gkey/memory/MEMORY.md"
echo "the user is a tester" > "$HOME/.claude/projects/$gkey/memory/user_role.md"
echo "an old note" > "$WORK/elsewhere/old.md"
printf -- '- [old](old.md)\n' > "$WORK/elsewhere/MEMORY.md"
mkdir -p "$P/.claude"
printf '{\n  "permissions": {"allow": ["Bash(ls *)"]},\n  "autoMemoryDirectory": "%s"\n}\n' "$(nat "$WORK/elsewhere")" > "$P/.claude/settings.local.json"
pl=$(qs plan --project "$P")
has "$pl" "instead of $(nat "$WORK/elsewhere"), and copy the 2 memory file(s) there into .claude/memory/. The originals stay" "plan"
has "$pl" "copy this project's 2 memory file(s) from $(nat "$HOME/.claude/projects/$gkey/memory") into .claude/memory/" "plan"
is "$(key "$(qs status --project "$P")" plan_ids)" "init exclude runtime-exclude base local-settings global-memory pre-push commit" "plan ids"
apply_all "$P" >/dev/null
M="$P/.claude/memory"
check test -f "$M/user_role.md"
check test -f "$M/old.md"
idx=$(cat "$M/MEMORY.md")
has "$idx" "[role](user_role.md)" "the merged index"
has "$idx" "[old](old.md)" "the merged index"
check test -f "$HOME/.claude/projects/$gkey/memory/user_role.md"
check test -f "$WORK/elsewhere/old.md"
ls=$(cat "$P/.claude/settings.local.json")
has "$ls" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"" "local settings"
has "$ls" '"permissions": {"allow": ["Bash(ls *)"]}' "local settings keep their other keys"
check json_ok "$ls"
is "$(key "$(qs status --project "$P")" plan_actions)" 0 "actions left"

CASE=memory-unset
P="$WORK/memunset"
newrepo "$P"
mkdir -p "$P/.claude"
printf '{\n  "permissions": {"allow": ["Bash(ls *)"]}\n}\n' > "$P/.claude/settings.local.json"
apply_all "$P" >/dev/null
ls=$(cat "$P/.claude/settings.local.json")
has "$ls" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"," "local settings"
has "$ls" '"permissions": {"allow": ["Bash(ls *)"]}' "local settings keep their other keys"
check json_ok "$ls"

CASE=memory-moved-later
# A project that is set up, whose setting is then pointed at another folder its repository tracks.
P="$WORK/memlater"
newrepo "$P"
apply_all "$P" >/dev/null
mkdir -p "$P/.claude/notes/mem"
echo "- kept" > "$P/.claude/memory/MEMORY.md"
printf -- '- kept\n- newer\n' > "$P/.claude/notes/mem/MEMORY.md"
echo "a clash, new" > "$P/.claude/notes/mem/clash.md"
echo "a clash, old" > "$P/.claude/memory/clash.md"
echo "only there" > "$P/.claude/notes/mem/only.md"
printf '{\n  "autoMemoryDirectory": "%s/.claude/notes/mem"\n}\n' "$(nat "$P")" > "$P/.claude/settings.local.json"
commit "$P/.claude" "memory kept in notes/mem"
echo "the reader's own" > "$P/.claude/draft.md"
out=$(printf '{"cwd":"%s"}' "$(nat "$P")" | qs hook-session)
has "$out" "Auto memory is kept in $(nat "$P")/.claude/notes/mem, not in the project's .claude/memory/" "the session hook"
is "$(key "$(qs status --project "$P")" plan_ids)" "local-settings commit" "plan ids"
has "$(qs plan --project "$P")" "and move the 3 memory file(s) there into .claude/memory/" "plan"
apply_all "$P" >/dev/null
is "$(cat "$P/.claude/memory/MEMORY.md")" "$(printf -- '- kept\n- newer')" "the index gained the line it lacked"
is "$(cat "$P/.claude/memory/clash.md")" "a clash, old" "a file that differs is not replaced"
is "$(cat "$P/.claude/memory/clash.md.from-elsewhere")" "a clash, new" "and the other lands beside it"
is "$(cat "$P/.claude/memory/only.md")" "only there" "a file the folder lacked"
refute test -e "$P/.claude/notes"
is "$(git -C "$P/.claude" status --porcelain)" "?? draft.md" ".claude's status: the move is committed, the reader's file is not"
hasnt "$(git -C "$P/.claude" ls-files)" "notes/mem" ".claude's files"
is "$(key "$(qs status --project "$P")" plan_actions)" 0 "actions left"
rm -f "$P/.claude/draft.md"

CASE=memory-around
# A setting that names .claude itself holds the project's folder, so nothing is moved out of it.
P="$WORK/memaround"
newrepo "$P"
mkdir -p "$P/.claude"
printf '{\n  "autoMemoryDirectory": "%s/.claude"\n}\n' "$(nat "$P")" > "$P/.claude/settings.local.json"
echo "- at the top" > "$P/.claude/MEMORY.md"
pl=$(qs plan --project "$P")
has "$pl" "instead of $(nat "$P")/.claude [optional]" "plan"
hasnt "$pl" "memory file(s) there" "plan"
apply_all "$P" >/dev/null
check test -f "$P/.claude/MEMORY.md"
check test -f "$P/.claude/settings.json"
has "$(cat "$P/.claude/settings.local.json")" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/memory\"" "local settings"

CASE=memory-repository
# Memory that is a git repository of its own stays where it is.
P="$WORK/memrepo"
newrepo "$P"
mkdir -p "$P/.claude/mine"
git -C "$P/.claude/mine" init -q
echo "- versioned apart" > "$P/.claude/mine/MEMORY.md"
commit "$P/.claude/mine" "memory"
printf '{\n  "autoMemoryDirectory": "%s/.claude/mine"\n}\n' "$(nat "$P")" > "$P/.claude/settings.local.json"
pl=$(qs plan --project "$P")
has "$pl" "which is a git repository of its own. apply leaves it, and the setting that names it, as they are" "plan"
hasnt "$(key "$(qs status --project "$P")" plan_ids)" "local-settings" "plan ids"
apply_all "$P" >/dev/null
check test -f "$P/.claude/mine/MEMORY.md"
check test -d "$P/.claude/mine/.git"
refute test -e "$P/.claude/memory"
has "$(cat "$P/.claude/settings.local.json")" "\"autoMemoryDirectory\": \"$(nat "$P")/.claude/mine\"" "local settings are left as written"
hasnt "$(git -C "$P/.claude" ls-files)" "mine/" ".claude's files"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"
is "$(key "$(qs status --project "$P")" plan_actions)" 0 "actions left"

CASE=agent-memory
P="$WORK/agentmem"
newrepo "$P"
mkdir -p "$P/.claude/agents" "$HOME/.claude/agent-memory/reviewer"
printf -- '---\nname: reviewer\ndescription: Reviews code\nmemory: user\n---\n\nReview with memory: user in mind.\n' > "$P/.claude/agents/rev.md"
printf -- '---\nname: plain\ndescription: No memory\n---\n\nbody\n' > "$P/.claude/agents/plain.md"
echo "- learned" > "$HOME/.claude/agent-memory/reviewer/MEMORY.md"
pl=$(qs plan --project "$P")
has "$pl" "subagent(s) reviewer from memory: user to memory: project" "plan"
apply_all "$P" >/dev/null
agent=$(cat "$P/.claude/agents/rev.md")
has "$agent" "$(printf 'description: Reviews code\nmemory: project\n---')" "the subagent's frontmatter"
has "$agent" "Review with memory: user in mind." "the subagent's body is left as written"
check test -f "$P/.claude/agent-memory/reviewer/MEMORY.md"
check test -f "$HOME/.claude/agent-memory/reviewer/MEMORY.md"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"

CASE=skip
P="$WORK/skip"
newrepo "$P"
pl=$(qs plan --project "$P")
out=$(qs apply --project "$P" --plan "$(plan_id "$pl")" --skip base,pre-push,local-settings)
has "$out" "skipped  base" "apply"
refute test -e "$P/.claude/rules"
refute test -e "$P/.claude/.git/hooks/pre-push"
is "$(git -C "$P/.claude" rev-list --count HEAD)" 1 ".claude's commits"
is "$(key "$(qs status --project "$P")" plan_ids)" "base local-settings pre-push commit" "what the skipped run left"

CASE=spaces
P="$WORK/my proj & co"
newrepo "$P"
apply_all "$P" >/dev/null
is "$?" 0 "apply's exit"
is "$(key "$(qs status --project "$P")" state)" set-up "state"
has "$(cat "$P/.claude/CLAUDE.md")" "# my proj & co" "base CLAUDE.md"
check json_ok "$(cat "$P/.claude/settings.local.json")"

CASE=gitlink
P="$WORK/gitlink"
newrepo "$P"
mkdir -p "$P/.claude"
git -C "$P/.claude" init -q
echo '{}' > "$P/.claude/settings.json"
commit "$P/.claude" "own"
git -C "$P" add -A 2>/dev/null
commit "$P" "embedded by mistake"
has "$(key "$(qs status --project "$P")" plan_ids)" "gitlink exclude" "plan ids"
apply_all "$P" >/dev/null
is "$(git -C "$P" status --porcelain)" "D  .claude" "the project's status"

CASE=unsupported
P="$WORK/unsupported"
newrepo "$P"
echo "not a directory" > "$P/.claude"
st=$(qs status --project "$P")
is "$(key "$st" state)" unsupported "state"
out=$(qs apply --project "$P" --plan x 2>&1)
is "$?" 2 "apply's exit"

CASE=nested-repository
P="$WORK/nestedrepo"
newrepo "$P"
mkdir -p "$P/.claude/skills/vendored"
git -C "$P/.claude/skills/vendored" init -q
echo "# v" > "$P/.claude/skills/vendored/SKILL.md"
commit "$P/.claude/skills/vendored" "v"
pl=$(qs plan --project "$P")
has "$pl" "holds repositories of their own, which its repository leaves alone: skills/vendored/" "plan"
apply_all "$P" >/dev/null
hasnt "$(git -C "$P/.claude" ls-files -s)" "160000" ".claude's index"
is "$(git -C "$P/.claude" status --porcelain)" "" ".claude's status"

CASE=hook-pretooluse
P="$WORK/fresh"
G=$(nat "$HOME/.claude")
GB=$(printf '%s' "$G" | sed 's|/|\\\\|g')
pre() { printf '%s' "$1" | qs hook-pretooluse; }
write() { printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"file_path":"%s","content":"x"}}' "$(nat "$P")" "$1" "$2"; }
bash_in() { printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":"%s","description":"d"}}' "$(nat "$P")" "$1" "$2"; }
out=$(pre "$(write Write "$G/skills/foo/SKILL.md")")
has "$out" '"permissionDecision":"deny"' "a write to a global skill"
has "$out" ".claude/skills/foo/SKILL.md" "a write to a global skill"
has "$out" "$(nat "$P")" "a write to a global skill"
check json_ok "$out"
out=$(pre "$(write Edit "$GB\\\\CLAUDE.md")")
has "$out" '"permissionDecision":"deny"' "an edit of the global CLAUDE.md, with backslashes"
has "$out" ".claude/CLAUDE.md or a topic file in .claude/rules/" "an edit of the global CLAUDE.md"
check json_ok "$out"
out=$(pre "$(write Write "$G/settings.json")")
has "$out" ".claude/settings.local.json" "a write to the global settings"
out=$(pre "$(write Write "$G/plugins/cache/m/p/1.0.0/skills/a/SKILL.md")")
has "$out" "an installed copy of a plugin" "a write to an installed plugin"
out=$(pre "$(write Write "$G/skills/synced/a/SKILL.md")")
has "$out" "synced from the user's claude.ai account" "a write to a synced skill"
is "$(pre "$(write Write "$(nat "$P")/.claude/skills/foo/SKILL.md")")" "" "a write to the project's .claude"
is "$(pre "$(write Write "$G/keybindings.json")")" "" "a write to a file only ~/.claude holds"
is "$(pre "$(write Write "$G/projects/x/memory/a.md")")" "" "a write to auto memory"
is "$(pre "$(write Write "$G/plans/a.md")")" "" "a write to a plan"
is "$(pre "$(write Write "$G/agent-memory/reviewer/MEMORY.md")")" "" "a write to the memory of a subagent kept for every project"
has "$(pre "$(write Write "$G/agents/reviewer.md")")" '"permissionDecision":"deny"' "a write to a global subagent"
is "$(pre "$(write Read "$G/skills/foo/SKILL.md")")" "" "a read of a global skill"
decoy=$(printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s/notes.md","content":"{\\"file_path\\":\\"%s/skills/x/SKILL.md\\"}"}}' "$(nat "$P")" "$(nat "$P")" "$G")
is "$(pre "$decoy")" "" "a path named only inside a file's content"
big=$(printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s/skills/big/SKILL.md","content":"%s"}}' "$(nat "$P")" "$G" "$(head -c 200000 /dev/zero | tr '\0' 'a')")
has "$(pre "$big")" '"permissionDecision":"deny"' "a write with a large content"
out=$(export P4_TEMPORTAL_GLOBAL_WRITES=ask; pre "$(write Write "$G/agents/a.md")")
has "$out" '"permissionDecision":"ask"' "a write when the user chose to be asked"
norepo=$(printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s/skills/foo/SKILL.md","content":"x"}}' "$(nat "$WORK/norepo")" "$G")
is "$(pre "$norepo")" "" "a write to a global skill from outside any project"
out=$(pre "$(bash_in Bash "claude mcp add sentry -- npx -y sentry-mcp")")
has "$out" '"permissionDecision":"deny"' "claude mcp add"
has "$out" "--scope project" "claude mcp add"
check json_ok "$out"
is "$(pre "$(bash_in Bash "claude mcp add --scope project sentry -- npx -y -s sentry-mcp")")" "" "claude mcp add --scope project"
has "$(pre "$(bash_in Bash "claude mcp add --scope user sentry -- npx x")")" '"deny"' "claude mcp add --scope user"
has "$(pre "$(bash_in PowerShell "claude plugin install fmt@market")")" '"deny"' "claude plugin install"
is "$(pre "$(bash_in Bash "claude plugin install fmt@market --scope local")")" "" "claude plugin install --scope local"
is "$(pre "$(bash_in Bash "cd x && claude plugin marketplace add o/r -s project")")" "" "claude plugin marketplace add -s project"
has "$(pre "$(bash_in Bash "cd x && claude plugin marketplace add o/r")")" '"deny"' "claude plugin marketplace add"
is "$(pre "$(bash_in Bash "claude mcp list")")" "" "claude mcp list"
is "$(pre "$(bash_in Bash "git status")")" "" "git status"
is "$(pre "$(bash_in Bash "echo myclaude mcp add")")" "" "another program's name"
is "$(pre "")" "" "no input at all"
is "$(pre "not json")" "" "input that is not JSON"

CASE=hook-session
ses() { printf '{"session_id":"s","cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$(nat "$1")" "${2:-startup}" | qs hook-session; }
out=$(ses "$WORK/fresh")
has "$out" "p4-temportal: this session's project is $(nat "$WORK/fresh"), a git repository, and its .claude/ directory is a git repository of its own" "a project that is set up"
hasnt "$out" "Where this project's Claude Code files belong" "a project that is set up"
hasnt "$out" "Auto memory is not kept" "a project that is set up"
is "$(printf '%s\n' "$out" | grep -c .)" 1 "lines for a project that is set up"
is "$(ses "$WORK/fresh" compact)" "$out" "the same facts after a compaction"
out=$(ses "$WORK/tracked-refuse")
has "$out" "have no repository of their own yet: .claude/ is a plain folder" "a project that needs the init"
has "$out" "/p4-temportal:claude-directory" "a project that needs the init"
has "$out" "Where this project's Claude Code files belong" "a project that needs the init"
out=$(ses "$WORK/norepo")
has "$out" "is not inside a git repository, so it is not a project" "a directory outside any repository"
out=$(ses "$WORK/skip")
has "$out" "Auto memory is not kept in the project" "a project with no memory setting"
out=$(export CLAUDE_PROJECT_DIR="$WORK/fresh/src/deep"; printf '{"cwd":"%s"}' "$(nat "$WORK/fresh")" | qs hook-session)
has "$out" "The session started in src/deep/, below the project's root" "a session begun in a subdirectory"
out=$(export CLAUDE_PROJECT_DIR="$WORK/fresh"; printf '' | qs hook-session)
has "$out" "this session's project is $(nat "$WORK/fresh")" "a session hook with no input"
out=$(ses "$WORK/unsupported")
has "$out" ".claude is a file, not a directory, which the quickstart" "an unsupported .claude"

CASE=hook-subagent
out=$(printf '{"session_id":"s","cwd":"%s","hook_event_name":"SubagentStart","agent_id":"a","agent_type":"Explore"}' "$(nat "$WORK/fresh")" | qs hook-subagent)
check json_ok "$out"
has "$out" '"hookEventName":"SubagentStart"' "the subagent hook"
has "$out" "Where this project's Claude Code files belong" "the subagent hook"
has "$out" '\n' "the subagent hook joins its lines inside the string"
is "$(printf '%s\n' "$out" | grep -c .)" 1 "the subagent hook prints one line"
out=$(printf '{"cwd":"%s","agent_type":"Explore"}' "$(nat "$WORK/norepo")" | qs hook-subagent)
is "$out" "" "the subagent hook outside any project"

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
