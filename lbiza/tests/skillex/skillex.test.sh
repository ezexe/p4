#!/bin/sh
# Tests of the skillex script, for sh, git and tar alone.
#
# Every case builds its repositories in a temporary directory, the upstream one among them, and runs with a home
# directory of its own. So no test reads the network, the real ~/.claude or the real git settings.
#
# usage: sh skillex.test.sh [shell]    the shell that runs the script under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SCRIPT="$HERE/../../plugins/skillex/skills/skillex/scripts/skillex.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/skillex-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
HOME="$WORK/home"
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR SKILLEX_CACHE SKILLEX_BRANCH 2>/dev/null || :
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
    *) no "${3:-output} lacks [$2]: $(printf '%s' "$1" | head -c 600)" ;;
  esac
}
hasnt() {
  case "$1" in
    *"$2"*) no "${3:-output} holds [$2]" ;;
    *) ok ;;
  esac
}

sx() { "$SH" "$SCRIPT" "$@"; }
key() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
plan_id() { printf '%s\n' "$1" | sed -n 's/^plan: //p' | head -n 1; }
nat() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q && echo code > "$1/main.txt" && commit "$1" "c1"
}
# apply_all DIR: DIR's project, brought through plan and apply.
apply_all() {
  aa_plan=$(sx plan --project "$1")
  sx apply --project "$1" --plan "$(plan_id "$aa_plan")"
}
# score DIR LINES: the rubric, written from LINES at upstream's commit.
score() { printf '%s\n' "$2" | sx score --project "$1" --commit "$(git -C "$UP" rev-parse HEAD)"; }
hook() { printf '{"cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$(nat "$1")" "${2:-startup}" | sx hook-session; }

# ---------------------------------------------------------------------------------------------------- upstream

UP="$WORK/upstream"
mkdir -p "$UP/skills/alpha/scripts" "$UP/skills/beta" "$UP/skills/gamma" "$UP/skills/not-a-skill" "$UP/spec"
cat > "$UP/skills/alpha/SKILL.md" <<'EOF'
---
name: alpha
description: Does the alpha thing. Use it for alpha files.
license: Complete terms in LICENSE.txt
---

# Alpha
EOF
printf '#!/bin/sh\necho alpha\n' > "$UP/skills/alpha/scripts/run.sh"
echo "the license" > "$UP/skills/alpha/LICENSE.txt"
cat > "$UP/skills/beta/SKILL.md" <<'EOF'
---
name: beta
description: >-
  Does the beta thing,
  over two lines.
---

# Beta
EOF
cat > "$UP/skills/gamma/SKILL.md" <<'EOF'
---
name: gamma
description: "Does the gamma thing."
---

# Gamma
EOF
echo "no SKILL.md here" > "$UP/skills/not-a-skill/README.md"
echo "a specification" > "$UP/spec/spec.md"
git -C "$UP" init -q
commit "$UP" "upstream c1"
C1=$(git -C "$UP" rev-parse HEAD)
SKILLEX_SOURCE="$UP"
export SKILLEX_SOURCE

# ------------------------------------------------------------------------------------------------------- cases

CASE=not-a-project
mkdir -p "$WORK/plain"
st=$(sx status --project "$WORK/plain")
is "$(key "$st" state)" not-a-repository "state"
hasnt "$st" "upstream=" "status outside a project"
has "$(sx plan --project "$WORK/plain")" "This is not a project" "plan"
out=$(sx apply --project "$WORK/plain" 2>&1)
is "$?" 2 "apply's exit"
is "$(hook "$WORK/plain")" "" "session hook outside a project"

CASE=fresh
P="$WORK/fresh"
newrepo "$P"
echo "x" > "$P/data.alpha"
echo "{}" > "$P/package.json"
commit "$P" "c2"
st=$(sx status --project "$P")
is "$(key "$st" state)" project "state"
is "$(key "$st" project)" "$(nat "$P")" "project"
is "$(key "$st" claude_dir)" missing "claude_dir"
is "$(key "$st" upstream)" "$C1" "upstream"
is "$(key "$st" rubric)" none "rubric"
sg=$(sx signals --project "$P")
has "$sg" "tracked_files=3" "signals"
has "$sg" "alpha:1" "signals"
has "$sg" "manifests=package.json" "signals"
cat=$(sx catalog --project "$P")
is "$(key "$cat" commit)" "$C1" "catalog's commit"
is "$(key "$cat" skills)" 3 "catalog's skills"
has "$cat" "skill=alpha" "catalog"
has "$cat" "files=3 code_files=1" "catalog"
has "$cat" "description=Does the alpha thing. Use it for alpha files." "a plain description"
has "$cat" "description=Does the beta thing, over two lines." "a folded description"
has "$cat" "description=Does the gamma thing." "a quoted description"
has "$cat" "rubric=new" "catalog"
hasnt "$cat" "not-a-skill" "catalog"
has "$(sx plan --project "$P")" "There is no plan: This project has no rubric yet" "plan"
out=$(sx apply --project "$P" 2>&1)
is "$?" 2 "apply's exit with no rubric"
has "$(hook "$P")" "has no rubric of the skills in" "session hook with no rubric"
is "$(hook "$P" compact)" "" "session hook after a compaction"
check test ! -e "$P/.claude"

CASE=score-refusals
out=$(printf 'alpha 11 adopt too high\n' | sx score --project "$P" 2>&1)
is "$?" 2 "exit for a score out of range"
has "$out" "whole number from 0 to 10" "refusal"
out=$(printf 'alpha 7 maybe a reason\n' | sx score --project "$P" 2>&1)
is "$?" 2 "exit for a verdict that is neither"
out=$(printf 'delta 7 adopt a reason\n' | sx score --project "$P" 2>&1)
is "$?" 2 "exit for a skill upstream lacks"
has "$out" "upstream has no skill named delta" "refusal"
out=$(printf 'alpha 7 adopt\n' | sx score --project "$P" 2>&1)
is "$?" 2 "exit for a row with no reason"
out=$(printf 'alpha 7 adopt a reason\n' | sx score --project "$P" --commit 0000000000000000000000000000000000000000 2>&1)
is "$?" 2 "exit for a commit upstream is not at"
has "$out" "Run catalog again" "refusal"
check test ! -e "$P/.claude"

CASE=score
out=$(score "$P" "alpha 8 adopt The repository tracks .alpha files | and more
# a comment
beta 1 skip Nothing here is beta")
is "$?" 0 "score's exit"
is "$(key "$out" scored)" 2 "scored"
is "$(key "$out" adopt)" alpha "adopt"
is "$(key "$out" unscored)" gamma "unscored"
has "$out" "not committed: .claude is not a repository of its own" "score"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "- Commit: $C1" "rubric"
has "$rb" "| alpha | 8 | adopt | $(git -C "$UP" rev-parse HEAD:skills/alpha) | The repository tracks .alpha files / and more |" "rubric"
has "$rb" "| gamma | - | unscored |" "rubric"
st=$(sx status --project "$P")
is "$(key "$st" rubric)" current "rubric"
is "$(key "$st" unscored)" gamma "unscored"
is "$(hook "$P")" "" "session hook with a current rubric"
has "$(sx catalog --project "$P")" "rubric=current (adopt 8)" "catalog"

CASE=adopt
pl=$(sx plan --project "$P")
has "$pl" "1. [adopt:alpha] copy skills/alpha at $(printf '%s' "$C1" | cut -c1-7) (3 files, 1 of them code) to .claude/skills/alpha/" "plan"
hasnt "$pl" "adopt:beta" "plan"
hasnt "$pl" "[commit]" "plan where .claude is no repository"
has "$pl" "not scored yet, so not planned: gamma" "plan"
out=$(sx apply --project "$P" 2>&1)
is "$?" 2 "apply's exit with no plan id"
out=$(sx apply --project "$P" --plan 000000000000 2>&1)
is "$?" 2 "apply's exit with another plan's id"
check test ! -e "$P/.claude/skills"
out=$(apply_all "$P")
is "$?" 0 "apply's exit"
has "$out" "done     adopt:alpha" "apply"
has "$out" "Left uncommitted" "apply"
check test -f "$P/.claude/skills/alpha/SKILL.md"
check test -f "$P/.claude/skills/alpha/scripts/run.sh"
check test -f "$P/.claude/skills/alpha/LICENSE.txt"
refute test -e "$P/.claude/skills/beta"
is "$(cat "$P/.claude/skills/alpha/scripts/run.sh")" "$(cat "$UP/skills/alpha/scripts/run.sh")" "the copied script"
has "$(cat "$P/.claude/skillex/lock")" "alpha	$C1	$(git -C "$UP" rev-parse HEAD:skills/alpha)	" "lock"
st=$(sx status --project "$P")
is "$(key "$st" adopted)" alpha "adopted"
is "$(key "$st" edited)" "" "edited"
has "$(sx plan --project "$P")" "apply would do nothing" "second plan"
has "$(sx apply --project "$P")" "Nothing to do" "second apply"
has "$(sx catalog --project "$P")" "adopted=yes" "catalog"
has "$(sx signals --project "$P")" "project_skills=alpha" "signals"

CASE=line-endings
awk '{ printf "%s\r\n", $0 }' "$P/.claude/skills/alpha/SKILL.md" > "$P/crlf.tmp" && mv "$P/crlf.tmp" "$P/.claude/skills/alpha/SKILL.md"
is "$(key "$(sx status --project "$P")" edited)" "" "edited, with carriage returns at line ends"

CASE=upstream-moves
echo "more" >> "$UP/skills/alpha/SKILL.md"
mkdir -p "$UP/skills/delta"
printf -- '---\nname: delta\ndescription: Does the delta thing.\n---\n' > "$UP/skills/delta/SKILL.md"
commit "$UP" "upstream c2"
C2=$(git -C "$UP" rev-parse HEAD)
st=$(sx status --project "$P")
is "$(key "$st" upstream)" "$C2" "upstream"
is "$(key "$st" rubric)" behind "rubric"
hk=$(hook "$P")
has "$hk" "moved to $(printf '%s' "$C2" | cut -c1-7) on main" "session hook"
has "$hk" "Adopted here: alpha." "session hook"
has "$(sx plan --project "$P")" "There is no plan: The rubric is at" "plan"
out=$(sx apply --project "$P" 2>&1)
is "$?" 2 "apply's exit with a rubric that is behind"
cat=$(sx catalog --project "$P")
has "$cat" "rubric=stale (was adopt 8)" "catalog"
has "$cat" "adopted=behind" "catalog"
has "$cat" "rubric=current (skip 1)" "catalog"
out=$(sx score --project "$P" < /dev/null)
is "$(key "$out" scored)" 0 "scored"
is "$(key "$out" unscored)" "alpha delta gamma" "unscored after upstream moved"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "| alpha | - | unscored | $(git -C "$UP" rev-parse HEAD:skills/alpha) | it changed upstream since it was scored (it was adopt 8) |" "rubric"
has "$rb" "| beta | 1 | skip |" "a row that carried over"
has "$rb" "| delta | - | unscored |" "rubric"
pl=$(sx plan --project "$P")
has "$pl" "alpha changed upstream since it was adopted" "plan"
has "$pl" "apply would do nothing" "plan"
score "$P" "alpha 9 adopt Still the centre of the repository" >/dev/null
pl=$(sx plan --project "$P")
has "$pl" "[update:alpha] replace .claude/skills/alpha/" "plan"
out=$(apply_all "$P")
has "$out" "done     update:alpha" "apply"
has "$(cat "$P/.claude/skills/alpha/SKILL.md")" "more" "the updated skill"
has "$(cat "$P/.claude/skillex/lock")" "alpha	$C2	" "lock"
has "$(sx plan --project "$P")" "apply would do nothing" "plan after the update"

CASE=edited
echo "a local note" >> "$P/.claude/skills/alpha/SKILL.md"
is "$(key "$(sx status --project "$P")" edited)" alpha "edited"
pl=$(sx plan --project "$P")
has "$pl" "alpha was edited here since it was adopted" "plan"
echo "even more" >> "$UP/skills/alpha/SKILL.md"
commit "$UP" "upstream c3"
score "$P" "alpha 9 adopt Still the centre of the repository" >/dev/null
pl=$(sx plan --project "$P")
has "$pl" "skillex does not replace an edited skill" "plan"
hasnt "$pl" "[update:alpha]" "plan"
has "$(sx apply --project "$P")" "Nothing to do" "apply"
has "$(cat "$P/.claude/skills/alpha/SKILL.md")" "a local note" "the edited skill"
has "$(sx catalog --project "$P")" "adopted=edited,behind" "catalog"

CASE=removed
rm -rf "$P/.claude/skills/alpha"
is "$(key "$(sx status --project "$P")" removed)" alpha "removed"
score "$P" "alpha 2 skip No longer wanted" >/dev/null
pl=$(sx plan --project "$P")
has "$pl" "[forget:alpha] drop alpha from the lock" "plan"
out=$(apply_all "$P")
has "$out" "done     forget:alpha" "apply"
is "$(key "$(sx status --project "$P")" adopted)" "" "adopted"
refute test -e "$P/.claude/skills/alpha"

CASE=name-taken
mkdir -p "$P/.claude/skills/beta"
echo "the project's own beta" > "$P/.claude/skills/beta/SKILL.md"
score "$P" "beta 8 adopt Now it is wanted" >/dev/null
pl=$(sx plan --project "$P")
has "$pl" ".claude/skills/beta/ exists and skillex did not put it there" "plan"
hasnt "$pl" "[adopt:beta]" "plan"
is "$(cat "$P/.claude/skills/beta/SKILL.md")" "the project's own beta" "the project's own skill"

CASE=gone-upstream
score "$P" "gamma 7 adopt Wanted" >/dev/null
apply_all "$P" >/dev/null
check test -f "$P/.claude/skills/gamma/SKILL.md"
git -C "$UP" rm -rq skills/gamma
commit "$UP" "upstream c4"
out=$(sx score --project "$P" < /dev/null)
hasnt "$(cat "$P/.claude/skillex/rubric.md")" "| gamma |" "rubric"
pl=$(sx plan --project "$P")
has "$pl" "gamma is adopted and is no longer upstream" "plan"
check test -f "$P/.claude/skills/gamma/SKILL.md"

CASE=own-repository
Q="$WORK/own"
newrepo "$Q"
mkdir -p "$Q/.claude"
git -C "$Q/.claude" init -q
echo "# own" > "$Q/.claude/CLAUDE.md"
commit "$Q/.claude" "base"
echo "staged by a reader" > "$Q/.claude/notes.md"
git -C "$Q/.claude" add notes.md
is "$(key "$(sx status --project "$Q")" claude_dir)" repository "claude_dir"
is "$(key "$(sx status --project "$Q/.claude")" project)" "$(nat "$Q")" "project seen from .claude"
out=$(score "$Q" "alpha 9 adopt Wanted
beta 0 skip Not wanted
delta 0 skip Not wanted")
has "$out" "committed in .claude's repository" "score"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 2 ".claude's commits after score"
pl=$(sx plan --project "$Q")
has "$pl" "[commit] commit what was copied" "plan"
out=$(apply_all "$Q")
has "$out" "done     commit" "apply"
has "$out" "Committed in .claude's repository: adopt alpha." "apply"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 3 ".claude's commits after apply"
has "$(git -C "$Q/.claude" log -1 --format=%s)" "skillex: adopt alpha at" "the commit's subject"
is "$(git -C "$Q/.claude" status --porcelain)" "A  notes.md" ".claude's status: a reader's staged file stays staged and uncommitted"
check git -C "$Q/.claude" ls-files --error-unmatch skills/alpha/scripts/run.sh skillex/lock skillex/rubric.md
is "$(git -C "$Q" status --porcelain)" "?? .claude/" "the project's status"
git -C "$Q" worktree add -q "$WORK/own-w1" -b w1 2>/dev/null
is "$(key "$(sx status --project "$WORK/own-w1")" project)" "$(nat "$Q")" "project seen from a worktree"
is "$(key "$(sx status --project "$WORK/own-w1")" adopted)" alpha "adopted, seen from a worktree"

CASE=unreachable
st=$(SKILLEX_SOURCE="$WORK/nowhere" sx status --project "$Q")
is "$(key "$st" upstream)" unreachable "upstream"
is "$(key "$st" rubric)" unknown "rubric"
is "$(printf '{"cwd":"%s","source":"startup"}' "$(nat "$Q")" | SKILLEX_SOURCE="$WORK/nowhere" sx hook-session)" "" "session hook"
out=$(SKILLEX_SOURCE="$WORK/nowhere" sx catalog --project "$Q" 2>&1)
is "$?" 1 "catalog's exit"
has "$out" "could not be read" "catalog"

CASE=cache
SKILLEX_CACHE="$WORK/cache/upstream.git"
export SKILLEX_CACHE
is "$(key "$(sx catalog --project "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, first run"
check test -d "$SKILLEX_CACHE/objects"
echo "again" >> "$UP/skills/beta/SKILL.md"
commit "$UP" "upstream c5"
is "$(key "$(sx catalog --project "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, from the kept copy"
unset SKILLEX_CACHE

CASE=unsupported
R="$WORK/linked"
newrepo "$R"
echo "a file" > "$R/.claude"
out=$(score "$R" "alpha 9 adopt Wanted" 2>&1)
is "$?" 2 "score's exit where .claude is a file"
is "$(cat "$R/.claude")" "a file" ".claude"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (script run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
