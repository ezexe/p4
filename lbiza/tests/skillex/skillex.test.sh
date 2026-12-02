#!/bin/sh
# Tests of the skillex script, for sh and git alone.
#
# Every case builds its repos in a temporary directory, the upstream one among them, and runs with a home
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
# A clone has to keep upstream's line endings whatever the machine's own setting is.
git config --global core.autocrlf true
git config --global core.safecrlf false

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
# apply_all DIR: DIR's active repo, brought through plan and apply.
apply_all() {
  aa_plan=$(sx plan --repo "$1")
  sx apply --repo "$1" --plan "$(plan_id "$aa_plan")"
}
# score DIR LINES: the rubric, written from LINES at upstream's commit.
score() { printf '%s\n' "$2" | sx score --repo "$1" --commit "$(git -C "$UP" rev-parse HEAD)"; }
hook() { printf '{"cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$(nat "$1")" "${2:-startup}" | sx hook-session; }
up7() { git -C "$UP" rev-parse HEAD | cut -c1-7; }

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

The first paragraph.

The last paragraph.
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
git -C "$UP" config core.autocrlf false
commit "$UP" "upstream c1"
C1=$(git -C "$UP" rev-parse HEAD)
SKILLEX_SOURCE="$UP"
export SKILLEX_SOURCE

# ------------------------------------------------------------------------------------------------------- cases

CASE=no-active-repo
mkdir -p "$WORK/plain"
st=$(sx status --repo "$WORK/plain")
is "$(key "$st" state)" not-a-repo "state"
hasnt "$st" "upstream=" "status where no repo is active"
has "$(sx plan --repo "$WORK/plain")" "There is no active repo here" "plan"
out=$(sx apply --repo "$WORK/plain" 2>&1)
is "$?" 2 "apply's exit"
is "$(hook "$WORK/plain")" "" "session hook where no repo is active"

CASE=fresh
P="$WORK/fresh"
newrepo "$P"
echo "x" > "$P/data.alpha"
echo "{}" > "$P/package.json"
commit "$P" "c2"
st=$(sx status --repo "$P")
is "$(key "$st" state)" active-repo "state"
is "$(key "$st" active_repo)" "$(nat "$P")" "active_repo"
is "$(key "$st" claude_dir)" missing "claude_dir"
is "$(key "$st" upstream)" "$C1" "upstream"
is "$(key "$st" rubric)" none "rubric"
sg=$(sx signals --repo "$P")
has "$sg" "tracked_files=3" "signals"
has "$sg" "alpha:1" "signals"
has "$sg" "manifests=package.json" "signals"
cat=$(sx catalog --repo "$P")
is "$(key "$cat" commit)" "$C1" "catalog's commit"
is "$(key "$cat" skills)" 3 "catalog's skills"
has "$cat" "skill=alpha" "catalog"
has "$cat" "files=3 code_files=1" "catalog"
has "$cat" "description=Does the alpha thing. Use it for alpha files." "a plain description"
has "$cat" "description=Does the beta thing, over two lines." "a folded description"
has "$cat" "description=Does the gamma thing." "a quoted description"
has "$cat" "rubric=new" "catalog"
has "$cat" "cloned=no" "catalog"
hasnt "$cat" "not-a-skill" "catalog"
has "$(sx plan --repo "$P")" "There is no plan: The active repo has no rubric yet" "plan"
out=$(sx apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with no rubric"
has "$(hook "$P")" "has no rubric of the skills in" "session hook with no rubric"
is "$(hook "$P" compact)" "" "session hook after a compaction"
check test ! -e "$P/.claude"

CASE=score-refusals
out=$(printf 'alpha 11 clone too high\n' | sx score --repo "$P" 2>&1)
is "$?" 2 "exit for a score out of range"
has "$out" "whole number from 0 to 10" "refusal"
out=$(printf 'alpha 7 adopt a reason\n' | sx score --repo "$P" 2>&1)
is "$?" 2 "exit for a verdict that is neither"
has "$out" "the verdict is clone or skip" "refusal"
out=$(printf 'delta 7 clone a reason\n' | sx score --repo "$P" 2>&1)
is "$?" 2 "exit for a skill upstream lacks"
has "$out" "upstream has no skill named delta" "refusal"
out=$(printf 'alpha 7 clone\n' | sx score --repo "$P" 2>&1)
is "$?" 2 "exit for a row with no reason"
out=$(printf 'alpha 7 clone a reason\n' | sx score --repo "$P" --commit 0000000000000000000000000000000000000000 2>&1)
is "$?" 2 "exit for a commit upstream is not at"
has "$out" "Run catalog again" "refusal"
check test ! -e "$P/.claude"

CASE=score
out=$(score "$P" "alpha 8 clone The repo tracks .alpha files | and more
# a comment
beta 1 skip Nothing here is beta")
is "$?" 0 "score's exit"
is "$(key "$out" scored)" 2 "scored"
is "$(key "$out" clone)" alpha "clone"
is "$(key "$out" unscored)" gamma "unscored"
has "$out" "not committed: .claude is not a repo of its own" "score"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "- Commit: $C1" "rubric"
has "$rb" "| alpha | 8 | clone | $(git -C "$UP" rev-parse HEAD:skills/alpha) | The repo tracks .alpha files / and more |" "rubric"
has "$rb" "| gamma | - | unscored |" "rubric"
st=$(sx status --repo "$P")
is "$(key "$st" rubric)" current "rubric"
is "$(key "$st" unscored)" gamma "unscored"
has "$(hook "$P")" "the active repo's rubric says to clone alpha, and .claude/skills/ does not hold that here yet" "session hook with a clone that waits"
has "$(sx catalog --repo "$P")" "rubric=current (clone 8)" "catalog"

CASE=clone
pl=$(sx plan --repo "$P")
has "$pl" "1. [clone:alpha] git clone $UP into .claude/skills/alpha/, with skills/alpha at $(up7) (3 files, 1 of them code) checked out at its root" "plan"
hasnt "$pl" "clone:beta" "plan"
has "$pl" "not scored yet, so not planned: gamma" "plan"
out=$(sx apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with no plan id"
out=$(sx apply --repo "$P" --plan 000000000000 2>&1)
is "$?" 2 "apply's exit with another plan's id"
check test ! -e "$P/.claude/skills"
out=$(apply_all "$P")
is "$?" 0 "apply's exit"
has "$out" "done     clone:alpha" "apply"
has "$out" "cloned: alpha" "apply"
K="$P/.claude/skills/alpha"
check test -d "$K/.git"
check test -f "$K/SKILL.md"
check test -f "$K/scripts/run.sh"
check test -f "$K/LICENSE.txt"
refute test -e "$K/skills"
refute test -e "$K/spec"
refute test -e "$P/.claude/skills/beta"
is "$(nat "$(git -C "$K" remote get-url origin)")" "$(nat "$UP")" "the clone's origin"
is "$(git -C "$K" rev-parse refs/remotes/origin/main)" "$C1" "the clone's origin/main"
is "$(git -C "$K" symbolic-ref --short HEAD)" skill "the clone's branch"
is "$(git -C "$K" branch --format='%(refname:short)')" skill "the clone's branches"
is "$(git -C "$K" log -1 --format=%s)" "skills/alpha at $C1" "the clone's commit"
is "$(git -C "$K" rev-parse 'HEAD^{tree}')" "$(git -C "$UP" rev-parse HEAD:skills/alpha)" "the clone's tree"
is "$(git -C "$K" rev-parse HEAD)" "$(git -C "$K" rev-parse refs/skillex/upstream)" "the ref that follows upstream"
is "$(git -C "$K" status --porcelain)" "" "the clone's status"
is "$(git -C "$K" config core.autocrlf)" false "the clone's line-ending setting"
is "$(git -C "$K" config skillex.path)" skills/alpha "the clone's mark"
is "$(cat "$K/scripts/run.sh" | od -c | grep -c '\\r')" 0 "carriage returns in the cloned script"
check grep -Fxq "/.claude/skills/alpha/" "$P/.git/info/exclude"
is "$(git -C "$P" status --porcelain -uall)" "?? .claude/skillex/rubric.md" "the active repo's status"
st=$(sx status --repo "$P")
is "$(key "$st" cloned)" alpha "cloned"
is "$(key "$st" edited)" "" "edited"
has "$(sx plan --repo "$P")" "apply would do nothing" "second plan"
has "$(sx apply --repo "$P")" "Nothing to do" "second apply"
has "$(sx catalog --repo "$P")" "cloned=yes" "catalog"
is "$(hook "$P")" "" "session hook with a current rubric and its clone here"
has "$(sx signals --repo "$P")" "skills_here=alpha" "signals"
is "$(key "$(sx status --repo "$K")" active_repo)" "$(nat "$P")" "the active repo seen from inside a clone"

CASE=upstream-moves
echo "A paragraph upstream added." >> "$UP/skills/alpha/SKILL.md"
mkdir -p "$UP/skills/delta"
printf -- '---\nname: delta\ndescription: Does the delta thing.\n---\n' > "$UP/skills/delta/SKILL.md"
commit "$UP" "upstream c2"
C2=$(git -C "$UP" rev-parse HEAD)
st=$(sx status --repo "$P")
is "$(key "$st" upstream)" "$C2" "upstream"
is "$(key "$st" rubric)" behind "rubric"
hk=$(hook "$P")
has "$hk" "moved to $(up7) on main" "session hook"
has "$hk" "Cloned here: alpha." "session hook"
has "$(sx plan --repo "$P")" "There is no plan: The rubric is at" "plan"
out=$(sx apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with a rubric that is behind"
cat=$(sx catalog --repo "$P")
has "$cat" "rubric=stale (was clone 8)" "catalog"
has "$cat" "cloned=behind" "catalog"
has "$cat" "rubric=current (skip 1)" "catalog"
out=$(sx score --repo "$P" < /dev/null)
is "$(key "$out" scored)" 0 "scored"
is "$(key "$out" unscored)" "alpha delta gamma" "unscored after upstream moved"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "| alpha | - | unscored | $(git -C "$UP" rev-parse HEAD:skills/alpha) | it changed upstream since it was scored (it was clone 8) |" "rubric"
has "$rb" "| beta | 1 | skip |" "a row that carried over"
has "$rb" "| delta | - | unscored |" "rubric"
pl=$(sx plan --repo "$P")
has "$pl" "alpha changed upstream since its clone last merged it" "plan"
has "$pl" "apply would do nothing" "plan"
score "$P" "alpha 9 clone Still the centre of the repo" >/dev/null
pl=$(sx plan --repo "$P")
has "$pl" "[pull:alpha] git fetch in .claude/skills/alpha/, and merge skills/alpha at $(up7)" "plan"
out=$(apply_all "$P")
has "$out" "done     pull:alpha" "apply"
has "$(cat "$K/SKILL.md")" "A paragraph upstream added." "the pulled skill"
is "$(git -C "$K" rev-parse refs/remotes/origin/main)" "$C2" "the clone's origin/main"
is "$(git -C "$K" log -1 --format=%s)" "skills/alpha at $C2" "the clone's commit"
is "$(git -C "$K" rev-list --count HEAD)" 2 "the clone's commits"
is "$(git -C "$K" status --porcelain)" "" "the clone's status"
has "$(sx plan --repo "$P")" "apply would do nothing" "plan after the pull"

CASE=edited
echo "the repo's own notes" > "$K/NOTES.md"
is "$(key "$(sx status --repo "$P")" edited)" alpha "edited, with a file of its own"
has "$(sx catalog --repo "$P")" "cloned=edited" "catalog"
commit "$K" "notes of our own"
is "$(key "$(sx status --repo "$P")" edited)" alpha "edited, with a commit of its own"
has "$(sx plan --repo "$P")" "apply would do nothing" "plan for an edited clone upstream has not passed"
echo "Another paragraph upstream added." >> "$UP/skills/alpha/SKILL.md"
commit "$UP" "upstream c3"
score "$P" "alpha 9 clone Still the centre of the repo" >/dev/null
has "$(sx catalog --repo "$P")" "cloned=edited,behind" "catalog"
pl=$(sx plan --repo "$P")
has "$pl" "[pull:alpha]" "plan"
has "$pl" "with the work the clone holds of its own" "plan"
out=$(apply_all "$P")
is "$?" 0 "apply's exit"
has "$out" "done     pull:alpha" "apply"
has "$(cat "$K/SKILL.md")" "Another paragraph upstream added." "upstream's change, merged"
is "$(cat "$K/NOTES.md")" "the repo's own notes" "the clone's own work, kept"
has "$(git -C "$K" log -1 --format=%s)" "Merge skills/alpha at" "the merge"
is "$(git -C "$K" status --porcelain)" "" "the clone's status"
has "$(sx plan --repo "$P")" "apply would do nothing" "plan after the merge"

CASE=conflict
sed 's/^The last paragraph\.$/The last paragraph, as this repo words it./' "$K/SKILL.md" > "$K/SKILL.tmp" && mv "$K/SKILL.tmp" "$K/SKILL.md"
commit "$K" "our wording"
sed 's/^The last paragraph\.$/The last paragraph, as upstream words it./' "$UP/skills/alpha/SKILL.md" > "$UP/tmp" && mv "$UP/tmp" "$UP/skills/alpha/SKILL.md"
commit "$UP" "upstream c4"
score "$P" "alpha 9 clone Still the centre of the repo" >/dev/null
before=$(git -C "$K" rev-parse HEAD)
out=$(apply_all "$P")
is "$?" 1 "apply's exit"
has "$out" "FAILED   pull:alpha" "apply"
has "$out" "git -C .claude/skills/alpha merge refs/skillex/upstream" "apply"
is "$(git -C "$K" rev-parse HEAD)" "$before" "the clone's commit after a conflict"
is "$(git -C "$K" status --porcelain)" "" "the clone's status after a conflict"
has "$(cat "$K/SKILL.md")" "as this repo words it" "the clone's own wording"
refute git -C "$K" rev-parse -q --verify MERGE_HEAD
has "$(sx plan --repo "$P")" "[pull:alpha]" "plan after a conflict"
git -C "$K" merge -q refs/skillex/upstream >/dev/null 2>&1
git -C "$K" checkout -q --theirs SKILL.md
commit "$K" "merged by hand"
has "$(sx plan --repo "$P")" "apply would do nothing" "plan after the merge by hand"

CASE=removed
rm -rf "$K"
is "$(key "$(sx status --repo "$P")" cloned)" "" "cloned"
pl=$(sx plan --repo "$P")
has "$pl" "[clone:alpha]" "plan"
out=$(sx apply --repo "$P" --now)
is "$?" 0 "the exit of apply --now"
has "$out" "1. [clone:alpha] git clone" "apply --now lists the plan"
has "$out" "done     clone:alpha" "apply --now"
check test -f "$K/SKILL.md"
has "$(sx apply --repo "$P" --now)" "Nothing to do" "a second apply --now"
is "$(grep -c . "$P/.git/info/exclude" | tr -d ' ')" "$(grep -vc '^/.claude/skills/alpha/$' "$P/.git/info/exclude" | awk '{ print $1 + 1 }')" "the exclude line, written once"

CASE=name-taken
mkdir -p "$P/.claude/skills/beta"
echo "the repo's own beta" > "$P/.claude/skills/beta/SKILL.md"
score "$P" "beta 8 clone Now it is wanted" >/dev/null
pl=$(sx plan --repo "$P")
has "$pl" ".claude/skills/beta/ exists and is not a clone skillex made" "plan"
hasnt "$pl" "[clone:beta]" "plan"
has "$(sx catalog --repo "$P")" "cloned=foreign" "catalog"
is "$(cat "$P/.claude/skills/beta/SKILL.md")" "the repo's own beta" "the repo's own skill"

CASE=skip-and-gone
score "$P" "gamma 7 clone Wanted" >/dev/null
apply_all "$P" >/dev/null
check test -f "$P/.claude/skills/gamma/SKILL.md"
score "$P" "gamma 1 skip Not wanted after all" >/dev/null
has "$(sx plan --repo "$P")" "The rubric says skip for gamma, which is cloned" "plan"
git -C "$UP" rm -rq skills/gamma
commit "$UP" "upstream c5"
out=$(sx score --repo "$P" < /dev/null)
hasnt "$(cat "$P/.claude/skillex/rubric.md")" "| gamma |" "rubric"
pl=$(sx plan --repo "$P")
has "$pl" "gamma is cloned and is no longer upstream" "plan"
check test -f "$P/.claude/skills/gamma/SKILL.md"

CASE=rubric-of-0.1.0
sed 's/| clone |/| adopt |/' "$P/.claude/skillex/rubric.md" > "$P/rubric.tmp" && mv "$P/rubric.tmp" "$P/.claude/skillex/rubric.md"
rm -rf "$K"
has "$(sx plan --repo "$P")" "[clone:alpha]" "plan from a rubric that says adopt"

CASE=own-repo
Q="$WORK/own"
newrepo "$Q"
mkdir -p "$Q/.claude"
git -C "$Q/.claude" init -q
echo "# own" > "$Q/.claude/CLAUDE.md"
commit "$Q/.claude" "base"
echo "staged by a reader" > "$Q/.claude/notes.md"
git -C "$Q/.claude" add notes.md
is "$(key "$(sx status --repo "$Q")" claude_dir)" repo "claude_dir"
is "$(key "$(sx status --repo "$Q/.claude")" active_repo)" "$(nat "$Q")" "the active repo seen from .claude"
out=$(score "$Q" "alpha 9 clone Wanted
beta 0 skip Not wanted
delta 0 skip Not wanted")
has "$out" "committed in .claude's repo" "score"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 2 ".claude's commits after score"
out=$(apply_all "$Q")
has "$out" "done     clone:alpha" "apply"
check test -f "$Q/.claude/skills/alpha/SKILL.md"
check grep -Fxq "/skills/alpha/" "$Q/.claude/.git/info/exclude"
is "$(git -C "$Q/.claude" status --porcelain)" "A  notes.md" ".claude's status: the clone is left alone, and a reader's staged file stays staged"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 2 ".claude's commits after apply"
is "$(git -C "$Q" status --porcelain)" "?? .claude/" "the active repo's status"
is "$(key "$(sx status --repo "$Q/.claude/skills/alpha/scripts")" active_repo)" "$(nat "$Q")" "the active repo seen from inside a clone in .claude's repo"
git -C "$Q" worktree add -q "$WORK/own-w1" -b w1 2>/dev/null
is "$(key "$(sx status --repo "$WORK/own-w1")" active_repo)" "$(nat "$Q")" "the active repo seen from a worktree"
is "$(key "$(sx status --repo "$WORK/own-w1")" cloned)" alpha "cloned, seen from a worktree"

CASE=same-commit-everywhere
T="$WORK/twin"
newrepo "$T"
score "$T" "alpha 9 clone Wanted" >/dev/null
apply_all "$T" >/dev/null
is "$(git -C "$T/.claude/skills/alpha" rev-parse HEAD)" "$(git -C "$Q/.claude/skills/alpha" rev-parse HEAD)" "two clones of one skill at one upstream commit"

CASE=unreachable
st=$(SKILLEX_SOURCE="$WORK/nowhere" sx status --repo "$Q")
is "$(key "$st" upstream)" unreachable "upstream"
is "$(key "$st" rubric)" unknown "rubric"
is "$(printf '{"cwd":"%s","source":"startup"}' "$(nat "$Q")" | SKILLEX_SOURCE="$WORK/nowhere" sx hook-session)" "" "session hook"
out=$(SKILLEX_SOURCE="$WORK/nowhere" sx catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit"
has "$out" "could not be read" "catalog"

CASE=cache
SKILLEX_CACHE="$WORK/cache/upstream.git"
export SKILLEX_CACHE
is "$(key "$(sx catalog --repo "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, first run"
check test -d "$SKILLEX_CACHE/objects"
echo "again" >> "$UP/skills/beta/SKILL.md"
commit "$UP" "upstream c6"
is "$(key "$(sx catalog --repo "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, from the kept copy"
unset SKILLEX_CACHE

CASE=cache-set-in-claude
S="$WORK/set"
newrepo "$S"
mkdir -p "$S/.claude"
printf '{\n  "env": {\n    "SKILLEX_CACHE": ".claude/skillex/upstream.git"\n  }\n}\n' > "$S/.claude/settings.json"
is "$(key "$(sx catalog --repo "$S")" skills)" 3 "catalog's skills, read from a copy kept in .claude/"
check test -d "$S/.claude/skillex/upstream.git/objects"
check grep -Fxq "/.claude/skillex/upstream.git/" "$S/.git/info/exclude"
is "$(git -C "$S" status --porcelain -uall)" "?? .claude/settings.json" "the active repo's status with a kept copy in it"
mkdir -p "$S/sub"
sx catalog --repo "$S/sub" >/dev/null
refute test -e "$S/sub/.claude"
printf '{"env": {"SKILLEX_CACHE": "%s"}}\n' "$(nat "$WORK/cache2/upstream.git")" > "$S/.claude/settings.local.json"
rm -rf "$S/.claude/skillex/upstream.git"
sx catalog --repo "$S" >/dev/null
check test -d "$WORK/cache2/upstream.git/objects"
refute test -e "$S/.claude/skillex/upstream.git"
rm -rf "$WORK/cache2"
SKILLEX_CACHE="$WORK/cache3/upstream.git" sx catalog --repo "$S" >/dev/null
check test -d "$WORK/cache3/upstream.git/objects"
refute test -e "$WORK/cache2"
rm -rf "$WORK/cache3"
is "$(key "$(SKILLEX_CACHE= sx catalog --repo "$S")" skills)" 3 "catalog's skills, with the setting emptied in the environment"
refute test -e "$WORK/cache2"
refute test -e "$S/.claude/skillex/upstream.git"

CASE=unsupported
R="$WORK/linked"
newrepo "$R"
echo "a file" > "$R/.claude"
out=$(score "$R" "alpha 9 clone Wanted" 2>&1)
is "$?" 2 "score's exit where .claude is a file"
is "$(cat "$R/.claude")" "a file" ".claude"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (script run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
