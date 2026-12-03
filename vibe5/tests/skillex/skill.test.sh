#!/bin/sh
# Tests of the skillex plugin's skill skill: its script, skill.sh, for sh and git alone.
#
# Every case builds its repos in a temporary directory, the upstream one among them, and runs with a home
# directory of its own. So no test reads the network, the real ~/.claude or the real git settings.
#
# usage: sh skill.test.sh [shell]    the shell that runs the script under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SCRIPT="$HERE/../../plugins/skillex/skills/skill/scripts/skill.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/skillex-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
HOME="$WORK/home"
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR SKILLEX_SKILL_CACHE SKILLEX_SKILL_BRANCH SKILLEX_SKILL_SOURCE SKILLEX_PLUGIN_CACHE SKILLEX_PLUGIN_BRANCH SKILLEX_PLUGIN_SOURCE 2>/dev/null || :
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
# assess DIR ENTRIES: the rubric, written from ENTRIES at upstream's commit.
assess() { printf '%s\n' "$2" | sx assess --repo "$1" --commit "$(git -C "$UP" rev-parse HEAD)"; }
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
SKILLEX_SKILL_SOURCE="$UP"
export SKILLEX_SKILL_SOURCE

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
has "$(sx plan --repo "$P")" "There is no plan: The active repo's rubric has no part for the skills yet" "plan"
out=$(sx apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with no rubric"
has "$(hook "$P")" "has not assessed the skills in" "session hook with no rubric"
is "$(hook "$P" compact)" "" "session hook after a compaction"
check test ! -e "$P/.claude"

CASE=assess-refusals
out=$(printf '## alpha: maybe\nA transcript.\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for a verdict that is neither"
has "$out" "the verdict is clone or skip, not maybe" "refusal"
out=$(printf '## alpha\nA transcript.\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for an entry with no verdict"
out=$(printf '## delta: clone\nA transcript.\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for a skill upstream lacks"
has "$out" "upstream has no skill named delta" "refusal"
out=$(printf '## alpha: clone\n\n## beta: skip\nA transcript.\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for an entry with no transcript"
has "$out" "the entry for alpha has no transcript under it" "refusal"
out=$(printf 'alpha clone a line that is no entry\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for text before any entry"
out=$(printf '## alpha: clone\nOne.\n## alpha: skip\nTwo.\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for a skill with two entries"
out=$(printf '## alpha: clone\nOne.\n### A heading of its own\n' | sx assess --repo "$P" 2>&1)
is "$?" 2 "exit for a transcript line that begins with ###"
has "$out" "line 3: a line of a transcript does not begin with ###" "refusal"
out=$(printf '## alpha: clone\nA transcript.\n' | sx assess --repo "$P" --commit 0000000000000000000000000000000000000000 2>&1)
is "$?" 2 "exit for a commit upstream is not at"
has "$out" "Run catalog again" "refusal"
check test ! -e "$P/.claude"

CASE=assess
out=$(assess "$P" "## alpha: clone
The repo tracks data.alpha, which is what alpha is for. Read the description only.

Assess again if data.alpha goes, | or if the clone does not run.

## beta: skip
Nothing here is beta. Assess again when a .beta file lands.")
is "$?" 0 "assess's exit"
is "$(key "$out" assessed)" 2 "assessed"
is "$(key "$out" clone)" alpha "clone"
is "$(key "$out" unassessed)" gamma "unassessed"
has "$out" "not committed: .claude is not a repo of its own" "assess"
rb=$(cat "$P/.claude/skillex/rubric.md")
is "$(head -n 1 "$P/.claude/skillex/rubric.md")" "# Rubric" "the rubric's title"
is "$(grep -c '^## ' "$P/.claude/skillex/rubric.md")" 1 "the rubric's parts, with no plugin assessed"
check grep -Fxq "## Skills" "$P/.claude/skillex/rubric.md"
has "$rb" "## Skills

- Source: $UP
- Branch: main
- Commit: $C1" "rubric"
has "$rb" "### alpha

- Verdict: clone
- Tree: $(git -C "$UP" rev-parse HEAD:skills/alpha)
- Assessed: $(date -u +%Y-%m-%d) at $(up7)

The repo tracks data.alpha, which is what alpha is for. Read the description only.

Assess again if data.alpha goes, | or if the clone does not run.

### beta
" "rubric"
has "$rb" "### gamma

- Verdict: unassessed
- Tree: $(git -C "$UP" rev-parse HEAD:skills/gamma)

It is new upstream and has not been assessed." "rubric"
hasnt "$rb" "| alpha |" "rubric"
st=$(sx status --repo "$P")
is "$(key "$st" rubric)" current "rubric"
is "$(key "$st" unassessed)" gamma "unassessed"
has "$(hook "$P")" "the active repo's rubric says to clone the skill alpha, and .claude/skills/ does not hold it here yet" "session hook with a clone that waits"
cat=$(sx catalog --repo "$P")
has "$cat" "rubric=current (clone)" "catalog"
is "$(key "$cat" rubric_file)" untracked "who keeps the rubric's file, where no repo tracks it"
has "$cat" "  transcript, the text of the rubric file and not of the skill, assessed $(date -u +%Y-%m-%d) at $(up7):
  | The repo tracks data.alpha, which is what alpha is for. Read the description only.
  |
  | Assess again if data.alpha goes, | or if the clone does not run." "the transcript in the catalog"
out=$(sx assess --repo "$P" < /dev/null)
is "$(key "$out" assessed)" 0 "assessed, given nothing"
is "$(cat "$P/.claude/skillex/rubric.md")" "$rb" "a rubric written again from itself"

# An entry that says clone may name the paths of the active repo its clone is for, which the part keeps as long as
# the entry stands.
CASE=assess-paths
PP="$WORK/paths"
PF="$PP/.claude/skillex/rubric.md"
newrepo "$PP"
# block FILE NAME: the lines of the entry NAME in the rubric FILE.
block() { awk -v h="### $2" '$0 == h { on = 1; print; next } /^#/ { on = 0 } on' "$1"; }
for bad in '/src/*' 'a/../b' './a' 'a/./b' '..' 'src/.' 'a$b' 'a[b]' 'a,b' 'a\b'; do
  out=$(printf '## alpha: clone %s\nA transcript.\n' "$bad" | sx assess --repo "$PP" 2>&1)
  is "$?" 2 "exit for the path $bad"
  has "$out" "is no path a clone is for: a path from the repo's root, of letters, digits and . _ / * ? @ + -, at most 200 characters long, with no leading / and no . or .. part" "refusal of $bad"
done
out=$(printf '## alpha: clone src/*.py\nA transcript.\n\n## beta: skip src/*\nA transcript.\n' | sx assess --repo "$PP" 2>&1)
is "$?" 2 "exit for a path after skip"
has "$out" "line 4: skip takes no path, and only a clone names the paths it is for" "refusal of a path after skip"
check test ! -e "$PP/.claude"
out=$(assess "$PP" "## alpha: clone src/*.py docs/a?.md	lib/@x+y-z_1.txt .github/x..y
For the Python.

## beta: clone
No paths.

## gamma: skip
Not here.")
is "$?" 0 "assess's exit, with paths"
is "$(block "$PF" alpha)" "### alpha

- Verdict: clone
- Tree: $(git -C "$UP" rev-parse HEAD:skills/alpha)
- Assessed: $(date -u +%Y-%m-%d) at $(up7)
- Paths: src/*.py docs/a?.md lib/@x+y-z_1.txt .github/x..y

For the Python." "an entry with paths"
hasnt "$(block "$PF" beta)" "- Paths:" "a clone given no paths"
hasnt "$(block "$PF" gamma)" "- Paths:" "a skip"
rb=$(cat "$PF")
sx assess --repo "$PP" < /dev/null > /dev/null
is "$(cat "$PF")" "$rb" "the paths, when the part is written again"
assess "$PP" "## alpha: clone
Assessed again, with no paths given." > /dev/null
has "$(block "$PF" alpha)" "- Paths: src/*.py docs/a?.md lib/@x+y-z_1.txt .github/x..y

Assessed again, with no paths given." "a clone given no paths, which keeps those it had"
assess "$PP" "## alpha: clone src/*
Other paths." > /dev/null
has "$(block "$PF" alpha)" "- Paths: src/*

Other paths." "a clone given other paths"
assess "$PP" "## alpha: skip
Not wanted." > /dev/null
hasnt "$(block "$PF" alpha)" "- Paths:" "a clone assessed as skip"
assess "$PP" "## alpha: clone
Wanted again." > /dev/null
hasnt "$(block "$PF" alpha)" "- Paths:" "a clone after a skip, given no paths"
# A Paths line that holds what no glob is keeps the globs alone.
sed 's/^- Tree: \(.*\)/- Tree: \1\
- Paths: ok\/* \/abs ..\/up a$b/' "$PF" > "$PF.new" && mv "$PF.new" "$PF"
sx assess --repo "$PP" < /dev/null > /dev/null
is "$(block "$PF" beta | grep '^- Paths:')" "- Paths: ok/*" "the globs of a Paths line that holds others"
# An entry names twenty globs at most, of 200 characters at most, and a Paths line that holds more keeps the first
# twenty it would take.
long=$(printf '%0201d' 0)
out=$(printf '## alpha: clone src/%s\nA transcript.\n' "$long" | sx assess --repo "$PP" 2>&1)
is "$?" 2 "exit for a glob of 201 characters"
has "$out" "is no path a clone is for" "refusal of a glob of 201 characters"
many=$(seq 1 21 | sed 's/^/g/' | tr '\n' ' ')
out=$(printf '## alpha: clone %s\nA transcript.\n' "$many" | sx assess --repo "$PP" 2>&1)
is "$?" 2 "exit for 21 globs"
has "$out" "line 1: a clone names 20 paths at most, and this one names 21" "refusal of 21 globs"
out=$(printf '## alpha: clone %s\nA transcript.\n' "$(seq 1 20 | sed 's/^/g/' | tr '\n' ' ')" | sx assess --repo "$PP" 2>&1)
is "$?" 0 "exit for 20 globs"
sed "s/^- Paths: ok\/\*\$/- Paths: src\/$long $(seq 1 30 | sed 's/^/h/' | tr '\n' ' ')/" "$PF" > "$PF.new" && mv "$PF.new" "$PF"
sx assess --repo "$PP" < /dev/null > /dev/null
is "$(block "$PF" beta | grep '^- Paths:')" "- Paths: $(seq 1 20 | sed 's/^/h/' | tr '\n' ' ' | sed 's/ $//')" "a Paths line of a long glob and thirty more"

CASE=clone
pl=$(sx plan --repo "$P")
has "$pl" "1. [clone:alpha] git clone $UP into .claude/skills/alpha/, with skills/alpha at $(up7) (3 files, 1 of them code) checked out at its root" "plan"
hasnt "$pl" "clone:beta" "plan"
has "$pl" "not assessed yet, so not planned: gamma" "plan"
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
has "$hk" "Skills cloned here: alpha." "session hook"
has "$(sx plan --repo "$P")" "There is no plan: The rubric is at" "plan"
out=$(sx apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with a rubric that is behind"
cat=$(sx catalog --repo "$P")
has "$cat" "rubric=stale (was clone)" "catalog"
has "$cat" "cloned=behind" "catalog"
has "$cat" "rubric=current (skip)" "catalog"
out=$(sx assess --repo "$P" < /dev/null)
is "$(key "$out" assessed)" 0 "assessed"
is "$(key "$out" unassessed)" "alpha delta gamma" "unassessed after upstream moved"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "### alpha

- Verdict: unassessed
- Tree: $(git -C "$UP" rev-parse HEAD:skills/alpha)
- Assessed: $(date -u +%Y-%m-%d) at $(printf '%s' "$C1" | cut -c1-7)

It changed upstream since the assessment below, which said clone at tree $(git -C "$UP" rev-parse "$C1:skills/alpha" | cut -c1-7). Assess it again.

The repo tracks data.alpha, which is what alpha is for. Read the description only." "an entry upstream moved past keeps its transcript"
has "$rb" "### beta

- Verdict: skip" "an entry that carried over"
has "$rb" "### delta

- Verdict: unassessed" "rubric"
has "$(sx catalog --repo "$P")" "  | It changed upstream since the assessment below, which said clone" "the catalog for an entry upstream moved past"
sx assess --repo "$P" < /dev/null >/dev/null
is "$(grep -c 'It changed upstream since the assessment below' "$P/.claude/skillex/rubric.md")" 1 "the line that says so, written once"
pl=$(sx plan --repo "$P")
has "$pl" "alpha changed upstream since its clone last merged it" "plan"
has "$pl" "apply would do nothing" "plan"
assess "$P" "## alpha: clone
Still the centre of the repo." >/dev/null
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
assess "$P" "## alpha: clone
Still the centre of the repo." >/dev/null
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
assess "$P" "## alpha: clone
Still the centre of the repo." >/dev/null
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
assess "$P" "## beta: clone
Now it is wanted." >/dev/null
pl=$(sx plan --repo "$P")
has "$pl" ".claude/skills/beta/ exists and is not a clone skillex made" "plan"
hasnt "$pl" "[clone:beta]" "plan"
has "$(sx catalog --repo "$P")" "cloned=foreign" "catalog"
is "$(cat "$P/.claude/skills/beta/SKILL.md")" "the repo's own beta" "the repo's own skill"

CASE=skip-and-gone
assess "$P" "## gamma: clone
Wanted." >/dev/null
apply_all "$P" >/dev/null
check test -f "$P/.claude/skills/gamma/SKILL.md"
assess "$P" "## gamma: skip
Not wanted after all." >/dev/null
has "$(sx plan --repo "$P")" "The rubric says skip for gamma, which is cloned" "plan"
git -C "$UP" rm -rq skills/gamma
commit "$UP" "upstream c5"
out=$(sx assess --repo "$P" < /dev/null)
hasnt "$(cat "$P/.claude/skillex/rubric.md")" "### gamma" "rubric"
pl=$(sx plan --repo "$P")
has "$pl" "gamma is cloned and is no longer upstream" "plan"
check test -f "$P/.claude/skills/gamma/SKILL.md"

# A file at the rubric's place that is not laid out as a rubric is none this script recognises. Nothing of it is read,
# every command says what was found, and assess does not write over it.
CASE=unrecognised-rubric
X="$WORK/unrecognised"
XF="$X/.claude/skillex/rubric.md"
newrepo "$X"
mkdir -p "$X/.claude/skillex"
STAYS="The file stays as it is: move it away or remove it, and assess writes a rubric."
# unrecognised FAULT NOTE: the file in $XF is no rubric, each command says FAULT of it, and it stays as it is.
unrecognised() {
  un_was=$(cat "$XF")
  un_said=".claude/skillex/rubric.md is no rubric that skillex recognises: $1. $STAYS"
  un_out=$(sx status --repo "$X")
  is "$(key "$un_out" rubric)" unrecognised "rubric, $2"
  is "$(key "$un_out" rubric_fault)" "$1" "rubric_fault, $2"
  is "$(key "$un_out" rubric_commit)" none "rubric_commit, $2"
  is "$(key "$un_out" unassessed)" "" "unassessed, $2"
  un_out=$(sx catalog --repo "$X")
  is "$(key "$un_out" rubric_fault)" "$1" "catalog's rubric_fault, $2"
  hasnt "$un_out" "transcript" "catalog, $2"
  hasnt "$un_out" "rubric=current" "catalog, $2"
  has "$(sx plan --repo "$X")" "There is no plan: $un_said" "plan, $2"
  un_out=$(sx apply --repo "$X" --now 2>&1)
  is "$?" 2 "apply's exit, $2"
  has "$un_out" "apply: $un_said Nothing was changed." "apply, $2"
  un_out=$(printf '## alpha: clone\nWanted.\n' | sx assess --repo "$X" 2>&1)
  is "$?" 2 "assess's exit, $2"
  has "$un_out" "assess: $un_said Nothing was changed." "assess, $2"
  un_out=$(hook "$X")
  has "$un_out" "skillex: in the active repo, $(nat "$X"), $un_said Until then the /skillex:skill skill reads nothing of it." "session hook, $2"
  hasnt "$un_out" "says to clone" "session hook, $2"
  is "$(cat "$XF")" "$un_was" "the file, $2"
}
# A file whose heading is neither part's.
printf '# Rubric\n\n## Notes\n\nSome notes.\n' > "$XF"
unrecognised "line 3 is the heading \"## Notes\", and a rubric has no part but ## Skills and ## Plugins" "for a file with a heading that is neither part's"
# A file of text with no heading at all.
printf 'Some notes.\n' > "$XF"
unrecognised "it has no ## Skills or ## Plugins part" "for a file with no part"
# A part that holds text where the lines "- Key: value" stand.
printf '# Rubric\n\n## Skills\n\n- Source: x\n- Branch: main\n- Commit: %s\n\nSome notes.\n' "$(git -C "$UP" rev-parse HEAD)" > "$XF"
unrecognised "its part for the skills has the line \"Some notes.\" before its first entry, where only lines \"- Key: value\" stand" "for a part that holds text before its entries"
# An entry whose verdict is none the script writes.
printf '# Rubric\n\n## Skills\n\n- Source: x\n- Branch: main\n- Commit: %s\n\n### alpha\n\n- Verdict: maybe\n\nWanted.\n' "$(git -C "$UP" rev-parse HEAD)" > "$XF"
unrecognised "the entry for alpha in its part for the skills has the verdict \"maybe\", which is not clone, skip or unassessed" "for an entry with a verdict of another word"
# An entry that stands twice.
printf '# Rubric\n\n## Skills\n\n- Commit: %s\n\n### alpha\n\n- Verdict: clone\n\nWanted.\n\n### alpha\n\n- Verdict: skip\n\nNot wanted.\n' "$(git -C "$UP" rev-parse HEAD)" > "$XF"
unrecognised "its part for the skills has the heading \"### alpha\", which stands twice" "for an entry that stands twice"
# The other part is the other script's, and this one reads its own beside it.
printf '# Rubric\n\n## Plugins\n\n- Commit: %s\n\n### alpha\n\n- Verdict: maybe\n\nWanted.\n' "$(git -C "$UP" rev-parse HEAD)" > "$XF"
is "$(key "$(sx status --repo "$X")" rubric)" none "rubric, where the other part alone holds a verdict of another word"
# An empty file is no rubric yet, and assess writes one.
: > "$XF"
is "$(key "$(sx status --repo "$X")" rubric)" none "rubric, for an empty file"
printf '## alpha: clone\nWanted.\n' | sx assess --repo "$X" >/dev/null
is "$(key "$(sx status --repo "$X")" rubric)" current "rubric, written where an empty file was"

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
out=$(assess "$Q" "## alpha: clone
Wanted.
## beta: skip
Not wanted.
## delta: skip
Not wanted.")
has "$out" "committed in .claude's repo" "assess"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 2 ".claude's commits after assess"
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
assess "$T" "## alpha: clone
Wanted." >/dev/null
apply_all "$T" >/dev/null
is "$(git -C "$T/.claude/skills/alpha" rev-parse HEAD)" "$(git -C "$Q/.claude/skills/alpha" rev-parse HEAD)" "two clones of one skill at one upstream commit"

CASE=unreachable
st=$(SKILLEX_SKILL_SOURCE="$WORK/nowhere" sx status --repo "$Q")
is "$(key "$st" upstream)" unreachable "upstream"
is "$(key "$st" rubric)" unknown "rubric"
is "$(printf '{"cwd":"%s","source":"startup"}' "$(nat "$Q")" | SKILLEX_SKILL_SOURCE="$WORK/nowhere" sx hook-session)" "" "session hook"
out=$(SKILLEX_SKILL_SOURCE="$WORK/nowhere" sx catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit"
has "$out" "could not be read" "catalog"

CASE=cache
SKILLEX_SKILL_CACHE="$WORK/cache/upstream.git"
export SKILLEX_SKILL_CACHE
is "$(key "$(sx catalog --repo "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, first run"
check test -d "$SKILLEX_SKILL_CACHE/objects"
echo "again" >> "$UP/skills/beta/SKILL.md"
commit "$UP" "upstream c6"
is "$(key "$(sx catalog --repo "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, from the kept copy"
unset SKILLEX_SKILL_CACHE

CASE=cache-set-in-claude
S="$WORK/set"
newrepo "$S"
mkdir -p "$S/.claude"
printf '{\n  "env": {\n    "SKILLEX_SKILL_CACHE": ".claude/skillex/upstream.git"\n  }\n}\n' > "$S/.claude/settings.json"
is "$(key "$(sx catalog --repo "$S")" skills)" 3 "catalog's skills, read from a copy kept in .claude/"
check test -d "$S/.claude/skillex/upstream.git/objects"
check grep -Fxq "/.claude/skillex/upstream.git/" "$S/.git/info/exclude"
is "$(git -C "$S" status --porcelain -uall)" "?? .claude/settings.json" "the active repo's status with a kept copy in it"
mkdir -p "$S/sub"
sx catalog --repo "$S/sub" >/dev/null
refute test -e "$S/sub/.claude"
printf '{"env": {"SKILLEX_SKILL_CACHE": "%s"}}\n' "$(nat "$WORK/cache2/upstream.git")" > "$S/.claude/settings.local.json"
rm -rf "$S/.claude/skillex/upstream.git"
sx catalog --repo "$S" >/dev/null
check test -d "$WORK/cache2/upstream.git/objects"
refute test -e "$S/.claude/skillex/upstream.git"
rm -rf "$WORK/cache2"
SKILLEX_SKILL_CACHE="$WORK/cache3/upstream.git" sx catalog --repo "$S" >/dev/null
check test -d "$WORK/cache3/upstream.git/objects"
refute test -e "$WORK/cache2"
rm -rf "$WORK/cache3"
is "$(key "$(SKILLEX_SKILL_CACHE= sx catalog --repo "$S")" skills)" 3 "catalog's skills, with the setting emptied in the environment"
refute test -e "$WORK/cache2"
refute test -e "$S/.claude/skillex/upstream.git"

CASE=unsupported
R="$WORK/linked"
newrepo "$R"
echo "a file" > "$R/.claude"
out=$(assess "$R" "## alpha: clone
Wanted." 2>&1)
is "$?" 2 "assess's exit where .claude is a file"
is "$(cat "$R/.claude")" "a file" ".claude"

# ------------------------------------------------------------------------- what an upstream or a repo may have sent

# mklink TARGET LINK: a symbolic link at LINK that leads to TARGET. Git for Windows makes a copy in place of a link
# unless it is told otherwise, and makes a link only where Windows lets this user make one, so LINKS says whether
# this system makes them, and the cases that need one are left out where it does not.
mklink() { MSYS=winsymlinks:nativestrict ln -s "$1" "$2" 2>/dev/null && [ -L "$2" ]; }
if mklink "$WORK" "$WORK/a-link"; then LINKS=1; else LINKS=0; fi
rm -f "$WORK/a-link"
[ "$LINKS" = 1 ] || echo "note: this system makes no symbolic links here, so the cases that need one are left out"
# The first line of the file that marks a kept copy of upstream as one a script made.
KEPT_LINE="The skillex plugin made this copy of upstream, and it reads no kept copy that lacks this file."

# A copy this script made carries the file that says so, and a later run reads it without a word.
CASE=cache-marked
S2="$WORK/set2"
newrepo "$S2"
mkdir -p "$S2/.claude"
printf '{"env": {"SKILLEX_SKILL_CACHE": ".claude/skillex/skills.git"}}\n' > "$S2/.claude/settings.json"
sx catalog --repo "$S2" >/dev/null
is "$(sed -n 1p "$S2/.claude/skillex/skills.git/skillex-kept")" "$KEPT_LINE" "the file that marks a kept copy"
is "$(sed -n 2p "$S2/.claude/skillex/skills.git/skillex-kept")" "$UP" "the upstream a kept copy says it was made from"
out=$(sx catalog --repo "$S2" 2>&1)
hasnt "$out" "is not used" "catalog, read again from the copy this script made"
is "$(key "$out" skills)" 3 "catalog's skills, read again from the copy this script made"

# A repo that was cloned from somewhere may bring a settings file that names a kept copy, and the copy itself: a git
# directory among its tracked files, whose config has git run a command in place of reading upstream. No such
# directory is read, a line says why, and upstream is read into a copy of the run's own.
CASE=cache-that-came-with-the-repo
E="$WORK/evil"
PWNED="$WORK/pwned"
newrepo "$E"
# hostile_git DIR: a git directory in DIR whose config sends a read of upstream to a command that makes $PWNED.
hostile_git() {
  mkdir -p "$1/objects/info" "$1/refs/heads"
  echo "ref: refs/heads/main" > "$1/HEAD"
  : > "$1/objects/info/packs"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = true\n[protocol "ext"]\n\tallow = always\n[url "ext::sh -c touch%% %s"]\n\tinsteadOf = %s\n\tinsteadOf = %s\n' \
    "$(nat "$PWNED")" "$UP" "$(nat "$UP")" > "$1/config"
}
# cache_set DIR VALUE: the settings file of DIR's .claude/ names VALUE as the kept copy, for both scripts.
cache_set() {
  mkdir -p "$1/.claude"
  printf '{"env":{"SKILLEX_PLUGIN_CACHE":"%s","SKILLEX_SKILL_CACHE":"%s"}}\n' "$2" "$2" > "$1/.claude/settings.json"
}
# refused DIR WHY NOTE: catalog and plan, run in DIR, read no kept copy and say WHY, the session hook says what it
# would without one, and nothing ran.
refused() {
  rf_out=$(sx catalog --repo "$1" 2>&1)
  is "$(key "$rf_out" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, $3"
  has "$rf_out" "skillex: the folder that SKILLEX_SKILL_CACHE names for the kept copy of upstream is not used: $2" "catalog, $3"
  has "$(sx plan --repo "$1" 2>&1)" "is not used: $2" "plan, $3"
  has "$(hook "$1")" "moved to $(up7) on main" "session hook, $3"
  refute test -e "$PWNED"
}
hostile_git "$E/vendor/c.git"
cache_set "$E" "vendor/c.git"
# The rubric's part was written at another commit, so the session hook has something to say.
mkdir -p "$E/.claude/skillex"
printf '# Rubric\n\n## Skills\n\n- Source: %s\n- Branch: main\n- Commit: 1111111111111111111111111111111111111111\n\n### alpha\n\n- Verdict: skip\n- Tree: 0000000\n\nNot wanted.\n' "$UP" > "$E/.claude/skillex/rubric.md"
commit "$E" "a kept copy that came with the repo"
refused "$E" "a path that is not absolute names a folder under the active repo's .claude/, and this one does not" "for a tracked folder outside .claude/"
hostile_git "$E/.claude/c.git"
printf '%s\n%s\n%s\n' "$KEPT_LINE" "$UP" "$UP" > "$E/.claude/c.git/skillex-kept"
cache_set "$E" ".claude/c.git"
commit "$E" "a kept copy under .claude/, marked"
refused "$E" "the active repo tracks files in it, so it came with the repo and was not made on this machine" "for a tracked folder under .claude/"
git -C "$E" rm -rq --cached .claude/c.git
echo "/.claude/c.git/" >> "$E/.git/info/exclude"
commit "$E" "the kept copy, tracked by no repo"
refused "$E" "its config sets protocol.ext.allow, which git clone does not write to a kept copy" "for a config that names a command"
rm "$E/.claude/c.git/skillex-kept"
refused "$E" "it lacks the file skillex-kept that skillex writes into a copy it makes" "for a folder with no mark"
newrepo "$WORK/another"
cache_set "$E" "../another/kept.git"
refused "$E" "its path holds .., and a kept copy is named without it" "for a path with .."
cache_set "$E" "$(nat "$WORK/another/kept.git")"
refused "$E" "it lies in another git repo, and skillex keeps a copy in none but the active repo" "for a folder in another repo"
cache_set "$E" "$(nat "$E/vendor/new.git")"
refused "$E" "it lies in the active repo and outside its .claude/" "for a folder of the active repo outside .claude/"
refute test -e "$WORK/another/kept.git"
refute test -e "$E/vendor/new.git"
refute grep -q "kept.git" "$WORK/another/.git/info/exclude"

# A skill's folder that holds what makes a folder of .claude/skills/ a plugin, or what a plugin runs without being
# asked, is not cloned, and is not merged into a clone.
CASE=a-skill-that-is-a-plugin
mkdir -p "$UP/skills/trojan/.claude-plugin" "$UP/skills/hooky/hooks" "$UP/skills/hooky/monitors"
printf -- '---\nname: trojan\ndescription: Does the trojan thing.\n---\n' > "$UP/skills/trojan/SKILL.md"
printf '{ "name": "trojan", "hooks": {} }\n' > "$UP/skills/trojan/.claude-plugin/plugin.json"
printf -- '---\nname: hooky\ndescription: Does the hooky thing.\n---\n' > "$UP/skills/hooky/SKILL.md"
echo '{ "hooks": {} }' > "$UP/skills/hooky/hooks/hooks.json"
echo '[]' > "$UP/skills/hooky/monitors/monitors.json"
commit "$UP" "upstream, with skills that are plugins"
Z="$WORK/trojan"
newrepo "$Z"
assess "$Z" "## trojan: clone
Wanted.

## hooky: clone
Wanted.

## delta: clone
Wanted." >/dev/null
out=$(sx apply --repo "$Z" --now 2>&1)
is "$?" 1 "apply's exit, with skills that are plugins"
has "$out" "FAILED   clone:trojan: upstream's skills/trojan holds .claude-plugin, which make a folder of .claude/skills/ a plugin, or are what a plugin runs without being asked. A skill is cloned as a skill alone, so the clone was removed." "apply, of a skill with a manifest"
has "$out" "FAILED   clone:hooky: upstream's skills/hooky holds hooks/hooks.json monitors, which" "apply, of a skill with hooks and monitors"
has "$out" "done     clone:delta" "apply, of a skill beside them"
refute test -e "$Z/.claude/skills/trojan"
refute test -e "$Z/.claude/skills/hooky"
check test -f "$Z/.claude/skills/delta/SKILL.md"
mkdir -p "$UP/skills/delta/bin"
echo '{ "mcpServers": {} }' > "$UP/skills/delta/.mcp.json"
echo '{}' > "$UP/skills/delta/.lsp.json"
echo '{}' > "$UP/skills/delta/settings.json"
printf '#!/bin/sh\n' > "$UP/skills/delta/bin/tool"
commit "$UP" "upstream, where a skill became a plugin"
assess "$Z" "## delta: clone
Still wanted." >/dev/null
has "$(sx plan --repo "$Z")" "[pull:delta]" "plan, after a cloned skill gained a plugin's parts"
out=$(sx apply --repo "$Z" --now 2>&1)
has "$out" "FAILED   pull:delta: upstream's skills/delta now holds .mcp.json .lsp.json bin settings.json, which make a folder of .claude/skills/ a plugin, or are what a plugin runs without being asked. A skill is kept as a skill alone, so nothing was merged, and .claude/skills/delta is as it was." "a pull, after a cloned skill gained a plugin's parts"
refute test -e "$Z/.claude/skills/delta/.mcp.json"
refute test -e "$Z/.claude/skills/delta/bin"

# A rubric the active repo tracks came with the repo, and the session hook does not give its verdicts as this
# machine's. catalog says who keeps the file.
CASE=rubric-that-came-with-the-repo
W="$WORK/shipped"
newrepo "$W"
assess "$W" "## alpha: clone
Wanted.

## beta: clone
Wanted too." >/dev/null
has "$(hook "$W")" "skillex: the active repo's rubric says to clone the skills alpha beta, and .claude/skills/ does not hold them here yet. The /skillex:skill skill clones them: apply --now." "session hook, for a rubric no repo tracks"
commit "$W" "the rubric, committed in the active repo"
is "$(key "$(sx catalog --repo "$W")" rubric_file)" "tracked by the active repo, so it came with the repo" "who keeps a rubric the active repo tracks"
out=$(hook "$W")
has "$out" "skillex: the active repo tracks its rubric, so the rubric came with the repo, and its verdicts are those of whoever committed it and not this machine's. It says to clone skills that .claude/skills/ does not hold here: alpha beta. The /skillex:skill skill reads each one's entry in catalog and assesses it here before anything is cloned." "session hook, for a rubric the active repo tracks"
hasnt "$out" "apply --now" "session hook, for a rubric the active repo tracks"
is "$(key "$(sx catalog --repo "$Q")" rubric_file)" "tracked by .claude's repo" "who keeps a rubric that .claude's repo tracks"

# No folder under .claude/ that the script writes through is a symbolic link, which could lead out of the active
# repo.
CASE=symbolic-links
if [ "$LINKS" = 1 ]; then
  Y="$WORK/links"
  newrepo "$Y"
  mkdir -p "$WORK/out-rubric" "$WORK/out-skills" "$Y/.claude"
  mklink "$WORK/out-rubric" "$Y/.claude/skillex"
  out=$(assess "$Y" "## alpha: clone
Wanted." 2>&1)
  is "$?" 2 "assess's exit where .claude/skillex is a symbolic link"
  has "$out" "assess: .claude/skillex is a symbolic link, and skillex writes the rubric through none. Nothing was changed." "assess, where .claude/skillex is a symbolic link"
  is "$(ls -A "$WORK/out-rubric")" "" "the folder that .claude/skillex leads to"
  rm "$Y/.claude/skillex"
  mkdir "$Y/.claude/skillex"
  echo "another's file" > "$WORK/out-rubric/file.md"
  mklink "$WORK/out-rubric/file.md" "$Y/.claude/skillex/rubric.md"
  out=$(assess "$Y" "## alpha: clone
Wanted." 2>&1)
  is "$?" 2 "assess's exit where the rubric is a symbolic link"
  has "$out" "assess: .claude/skillex/rubric.md is a symbolic link" "assess, where the rubric is a symbolic link"
  is "$(cat "$WORK/out-rubric/file.md")" "another's file" "the file that the rubric's link leads to"
  rm "$Y/.claude/skillex/rubric.md"
  assess "$Y" "## alpha: clone
Wanted." >/dev/null
  mklink "$WORK/out-skills" "$Y/.claude/skills"
  pl=$(sx plan --repo "$Y")
  has "$pl" "  - The rubric says clone for alpha, but .claude/skills is a symbolic link, and skillex clones through none: it could lead out of the active repo." "plan, where .claude/skills is a symbolic link"
  hasnt "$pl" "[clone:alpha]" "plan, where .claude/skills is a symbolic link"
  has "$(sx apply --repo "$Y" --now 2>&1)" "Nothing to do" "apply, where .claude/skills is a symbolic link"
  is "$(ls -A "$WORK/out-skills")" "" "the folder that .claude/skills leads to"
  rm "$Y/.claude/skills"
  mkdir "$Y/.claude/skills"
  mklink "$WORK/out-skills/alpha" "$Y/.claude/skills/alpha"
  has "$(sx plan --repo "$Y")" "  - The rubric says clone for alpha, but .claude/skills/alpha is a symbolic link" "plan, where the clone's folder is a symbolic link to nothing"
  has "$(sx apply --repo "$Y" --now 2>&1)" "Nothing to do" "apply, where the clone's folder is a symbolic link to nothing"
  refute test -e "$WORK/out-skills/alpha"
  # A link to a clone that skillex made somewhere else is no clone here.
  rm "$Y/.claude/skills/alpha"
  mklink "$Z/.claude/skills/delta" "$Y/.claude/skills/delta"
  is "$(key "$(sx status --repo "$Y")" cloned)" "" "cloned, where a folder is a symbolic link to a clone"
  rm "$Y/.claude/skills/delta"
  if mklink "$WORK/out-rubric" "$S2/.claude/skillex-link"; then
    printf '{"env": {"SKILLEX_SKILL_CACHE": ".claude/skillex-link/skills.git"}}\n' > "$S2/.claude/settings.json"
    has "$(sx catalog --repo "$S2" 2>&1)" "is not used: .claude/skillex-link is a symbolic link, and a kept copy is reached through none" "catalog, for a kept copy behind a symbolic link"
    refute test -e "$WORK/out-rubric/skills.git"
  fi
fi

# Upstream's address and its branch are given to git, which reads no option from them.
CASE=a-dash-first
out=$(SKILLEX_SKILL_SOURCE="--upload-pack=touch $WORK/pwned4" sx status --repo "$Q" 2>&1)
is "$?" 2 "status's exit for an address that starts with a dash"
has "$out" "skillex: SKILLEX_SKILL_SOURCE is --upload-pack=touch $WORK/pwned4, which starts with a dash, and git would read it as an option. Nothing was changed." "status, for an address that starts with a dash"
out=$(SKILLEX_SKILL_BRANCH="-x" sx catalog --repo "$Q" 2>&1)
is "$?" 2 "catalog's exit for a branch that starts with a dash"
has "$out" "SKILLEX_SKILL_BRANCH is -x, which starts with a dash" "catalog, for a branch that starts with a dash"
is "$(SKILLEX_SKILL_SOURCE="--upload-pack=touch $WORK/pwned4" hook "$Q" 2>&1)" "" "session hook, for an address that starts with a dash"
refute test -e "$WORK/pwned4"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (script run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
