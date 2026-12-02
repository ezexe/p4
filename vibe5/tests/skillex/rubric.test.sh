#!/bin/sh
# Tests of the rubric that the skillex plugin's two skills share, for sh and git alone: skill.sh writes its part for
# the skills, plugin.sh its part for the plugins, each into the one file .claude/skillex/rubric.md and each leaving the
# other's part as it is, and the clones of both share the names in .claude/skills/.
#
# Every case builds its repos in a temporary directory, both upstreams among them, and runs with a home directory of
# its own, and a stand-in runs in place of the claude command. So no test reads the network, the real ~/.claude or
# the real git settings.
#
# usage: sh rubric.test.sh [shell]    the shell that runs the scripts under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SKILLS_SH="$HERE/../../plugins/skillex/skills/skill/scripts/skill.sh"
PLUGINS_SH="$HERE/../../plugins/skillex/skills/plugin/scripts/plugin.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/skillex-rubric-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
HOME="$WORK/home"
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR SKILLEX_SKILL_CACHE SKILLEX_SKILL_BRANCH SKILLEX_PLUGIN_CACHE \
  SKILLEX_PLUGIN_BRANCH 2>/dev/null || :
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$WORK"
export GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
git config --global core.autocrlf false

# The claude command's stand-in does nothing and says it did it.
mkdir -p "$WORK/bin"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/claude"
chmod +x "$WORK/bin/claude"
SKILLEX_CLAUDE="$WORK/bin/claude"
export SKILLEX_CLAUDE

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

sk() { "$SH" "$SKILLS_SH" "$@"; }
pl() { "$SH" "$PLUGINS_SH" "$@"; }
key() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
nat() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q && echo code > "$1/main.txt" && commit "$1" "c1"
}
hook() { printf '{"cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' "$(nat "$1")" | "$SH" "$2" hook-session; }
# part FILE NAME: the lines of the part NAME, Skills or Plugins, in the rubric FILE, without its heading.
part() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1"; }
RUBRIC_OF() { printf '%s\n' "$1/.claude/skillex/rubric.md"; }

# ---------------------------------------------------------------------------------------------------- upstreams

# The skills' upstream holds alpha and shared, and the catalog holds the plugins beta, shared and alpha: so alpha
# and shared are each the name of a skill and of a plugin.
SUP="$WORK/skills-upstream"
for n in alpha shared; do
  mkdir -p "$SUP/skills/$n"
  printf -- '---\nname: %s\ndescription: Does the %s thing.\n---\n\nThe body.\n' "$n" "$n" > "$SUP/skills/$n/SKILL.md"
done
git -C "$SUP" init -q
commit "$SUP" "skills c1"
SKILLEX_SKILL_SOURCE="$SUP"

PUP="$WORK/plugins-upstream"
mkdir -p "$PUP/.claude-plugin"
for n in alpha beta shared; do
  mkdir -p "$PUP/plugins/$n/.claude-plugin"
  printf '{ "name": "%s" }\n' "$n" > "$PUP/plugins/$n/.claude-plugin/plugin.json"
done
cat > "$PUP/.claude-plugin/marketplace.json" <<'EOF'
{
  "name": "fixture-catalog",
  "owner": { "name": "owner-name" },
  "plugins": [
    { "name": "alpha", "description": "Does the alpha thing, as a plugin.", "category": "development", "source": "./plugins/alpha" },
    { "name": "beta", "description": "Does the beta thing.", "category": "development", "source": "./plugins/beta" },
    { "name": "shared", "description": "Does the shared thing, as a plugin.", "category": "development", "source": "./plugins/shared" }
  ]
}
EOF
git -C "$PUP" init -q
commit "$PUP" "plugins c1"
SKILLEX_PLUGIN_SOURCE="$PUP"
export SKILLEX_SKILL_SOURCE SKILLEX_PLUGIN_SOURCE

# ------------------------------------------------------------------------------------------------------- cases

CASE=two-parts
A="$WORK/active"
newrepo "$A"
F=$(RUBRIC_OF "$A")
printf '## alpha: clone\nThe repo does the alpha thing.\n\n## shared: skip\nThe plugin of that name does it here.\n' |
  sk assess --repo "$A" >/dev/null
is "$(grep '^## ' "$F")" "## Skills" "the parts, after the skills alone were assessed"
SKILLS_PART=$(part "$F" Skills)
has "$(hook "$A" "$PLUGINS_SH")" "has not assessed the plugins in" "the plugins' hook, with the skills' part alone"
is "$(key "$(pl status --repo "$A")" rubric)" none "the plugins' part, before it is written"
printf '## beta: clone\nThe repo does the beta thing.\n\n## shared: clone\nThe repo does the shared thing.\n\n## alpha: skip\nThe skill of that name does it here.\n' |
  pl assess --repo "$A" >/dev/null
is "$(grep '^## ' "$F" | tr '\n' ' ')" "## Skills ## Plugins " "the parts, skills first"
is "$(part "$F" Skills)" "$SKILLS_PART" "the skills' part, which the plugin skill left as it was"
PLUGINS_PART=$(part "$F" Plugins)
has "$PLUGINS_PART" "### beta

- Verdict: clone
- Scope: near" "the plugins' part"
is "$(grep -c '^### ' "$F" | tr -d ' ')" 5 "the entries of both parts"
is "$(grep -c '^# Rubric$' "$F" | tr -d ' ')" 1 "the title, once"
sk assess --repo "$A" < /dev/null >/dev/null
is "$(part "$F" Plugins)" "$PLUGINS_PART" "the plugins' part, which the skill skill left as it was"
is "$(part "$F" Skills)" "$SKILLS_PART" "the skills' part, written again from itself"
pl assess --repo "$A" < /dev/null >/dev/null
is "$(part "$F" Skills)" "$SKILLS_PART" "the skills' part, after the plugins' was written again"
is "$(key "$(sk status --repo "$A")" rubric)" current "the skills' part"
is "$(key "$(pl status --repo "$A")" rubric)" current "the plugins' part"
is "$(key "$(sk status --repo "$A")" unassessed)" "" "the skills unassessed"
is "$(key "$(pl status --repo "$A")" unassessed)" "" "the plugins unassessed"
is "$(key "$(pl status --repo "$A")" near_clone)" "beta shared" "the plugins to clone"

CASE=clones-share-names
out=$(sk apply --repo "$A" --now)
has "$out" "done     clone:alpha" "the skill skill's apply"
out=$(pl apply --repo "$A" --now 2>&1)
has "$out" "done     clone:beta" "the plugin skill's apply"
has "$out" "done     clone:shared" "the plugin skill's apply"
hasnt "$out" "clone:alpha" "the plugin skill's apply, of a skill's clone"
is "$(key "$(sk status --repo "$A")" cloned)" alpha "the skills cloned, which are not the plugins'"
is "$(key "$(pl status --repo "$A")" cloned)" "beta shared" "the plugins cloned, which are not the skills'"
has "$(sk catalog --repo "$A")" "cloned=plugin" "the skill shared, whose name a plugin's clone holds"
has "$(pl catalog --repo "$A")" "  cloned=skill" "the plugin alpha, whose name a skill's clone holds"
is "$(hook "$A" "$SKILLS_SH")" "" "the skills' hook, with every clone here"
is "$(hook "$A" "$PLUGINS_SH")" "" "the plugins' hook, with every clone here"
is "$(git -C "$A/.claude/skills/alpha" config --get skillex.path)" skills/alpha "the skill's clone"
refute git -C "$A/.claude/skills/alpha" config --get skillex.entry
is "$(git -C "$A/.claude/skills/shared" config --get skillex.entry)" shared "the plugin's clone"
# Each says the other's clone of a name stays, when its own part says to clone that name too.
printf '## shared: clone\nWanted after all.\n' | sk assess --repo "$A" >/dev/null
out=$(sk plan --repo "$A")
has "$out" ".claude/skills/shared/ holds the clone of the plugin shared, which the plugin skill made, and one name holds one clone." "the skill skill's plan"
hasnt "$out" "[clone:shared]" "the skill skill's plan"
has "$out" "apply would do nothing" "the skill skill's plan"
printf '## alpha: clone\nWanted after all.\n' | pl assess --repo "$A" >/dev/null
out=$(pl plan --repo "$A")
has "$out" ".claude/skills/alpha/ holds the clone of the skill alpha, which the skill skill made, and one name holds one clone." "the plugin skill's plan"
hasnt "$out" "[clone:alpha]" "the plugin skill's plan"
out=$(pl plan --repo "$A" --enable alpha)
has "$out" "enable:alpha is refused: .claude/skills/alpha/ is not the clone of a plugin that skillex made" "enabling a skill's clone"
is "$(hook "$A" "$SKILLS_SH")" "" "the skills' hook, where a plugin's clone holds the name"
is "$(hook "$A" "$PLUGINS_SH")" "" "the plugins' hook, where a skill's clone holds the name"
printf '## shared: skip\nThe plugin of that name does it here.\n' | sk assess --repo "$A" >/dev/null
printf '## alpha: skip\nThe skill of that name does it here.\n' | pl assess --repo "$A" >/dev/null

CASE=upstreams-move
echo "More." >> "$SUP/skills/alpha/SKILL.md"
commit "$SUP" "skills c2"
out=$(hook "$A" "$SKILLS_SH")
has "$out" "the skills' part of the active repo's rubric" "the skills' hook after the skills moved"
is "$(hook "$A" "$PLUGINS_SH")" "" "the plugins' hook after the skills moved"
is "$(key "$(pl status --repo "$A")" rubric)" current "the plugins' part after the skills moved"
PLUGINS_PART=$(part "$F" Plugins)
sk assess --repo "$A" < /dev/null >/dev/null
is "$(part "$F" Plugins)" "$PLUGINS_PART" "the plugins' part, which the skills' upstream moving leaves as it is"
has "$(part "$F" Skills)" "### alpha

- Verdict: unassessed" "the skill that moved"
has "$(part "$F" Plugins)" "### beta

- Verdict: clone" "the plugins' part after the skills' was written again"

CASE=legacy
# A rubric that skillex 0.4.0 wrote holds the skills alone, under "## name". The plugin skill writes first here: the
# skills' entries are kept, under "### name", and the skill skill reads them as before.
L="$WORK/legacy"
newrepo "$L"
mkdir -p "$L/.claude/skillex"
cat > "$L/.claude/skillex/rubric.md" <<EOF
# Skill rubric

Each skill of the upstream repo, assessed against the active repo.

- Source: $SUP
- Branch: main
- Commit: $(git -C "$SUP" rev-parse HEAD)
- Written: 2026-12-02

## alpha

- Verdict: clone
- Tree: $(git -C "$SUP" rev-parse HEAD:skills/alpha)
- Assessed: 2026-12-02 at 1234567

Wanted, as 0.4.0 wrote it.

## shared

- Verdict: skip
- Tree: $(git -C "$SUP" rev-parse HEAD:skills/shared)
- Assessed: 2026-12-02 at 1234567

Not wanted.
EOF
before=$(sk catalog --repo "$L")
is "$(key "$(sk status --repo "$L")" rubric)" current "the skills' part, read from 0.4.0's rubric"
printf '## beta: skip\nNot wanted.\n' | pl assess --repo "$L" >/dev/null
LF=$(RUBRIC_OF "$L")
is "$(grep '^## ' "$LF" | tr '\n' ' ')" "## Skills ## Plugins " "0.4.0's rubric, written in parts"
is "$(grep -c '^## alpha$' "$LF" | tr -d ' ')" 0 "0.4.0's headings"
has "$(part "$LF" Skills)" "### alpha

- Verdict: clone
- Tree: $(git -C "$SUP" rev-parse HEAD:skills/alpha)
- Assessed: 2026-12-02 at 1234567

Wanted, as 0.4.0 wrote it." "the skills' entries, kept"
is "$(sk catalog --repo "$L")" "$before" "the skill skill's catalog, the same after the plugin skill wrote the file"
is "$(key "$(sk status --repo "$L")" rubric)" current "the skills' part, read as before"

CASE=one-file-only
# A file that holds a part the scripts do not know of, or none, is read as what it holds.
O="$WORK/only"
newrepo "$O"
mkdir -p "$O/.claude/skillex"
printf '# Rubric\n\n## Plugins\n\n- Source: %s\n- Branch: main\n- Commit: %s\n- Written: 2026-12-02\n' \
  "$PUP" "$(git -C "$PUP" rev-parse HEAD)" > "$O/.claude/skillex/rubric.md"
is "$(key "$(sk status --repo "$O")" rubric)" none "the skills' part, where the file holds the plugins' alone"
has "$(hook "$O" "$SKILLS_SH")" "has not assessed the skills in" "the skills' hook, where the file holds the plugins' part alone"
is "$(key "$(pl status --repo "$O")" rubric)" current "the plugins' part, with no entry yet"

# One file holds both parts, so both scripts say the same of who keeps it: a rubric the active repo tracks came with
# the repo, and neither hook gives its verdicts as this machine's.
CASE=came-with-the-repo
N="$WORK/shipped"
newrepo "$N"
printf '## alpha: clone\nThe repo does the alpha thing.\n' | sk assess --repo "$N" >/dev/null
printf '## beta: clone\nThe repo does the beta thing.\n' | pl assess --repo "$N" >/dev/null
is "$(key "$(sk catalog --repo "$N")" rubric_file)" untracked "who keeps the rubric, as the skills' script says it"
is "$(key "$(pl catalog --repo "$N")" rubric_file)" untracked "who keeps the rubric, as the plugins' script says it"
has "$(hook "$N" "$SKILLS_SH")" "the active repo's rubric says to clone the skill alpha" "the skills' hook, for a rubric no repo tracks"
has "$(hook "$N" "$PLUGINS_SH")" "the active repo's rubric says to clone the plugin beta" "the plugins' hook, for a rubric no repo tracks"
commit "$N" "the rubric, committed in the active repo"
is "$(key "$(sk catalog --repo "$N")" rubric_file)" "tracked by the active repo, so it came with the repo" "who keeps a tracked rubric, as the skills' script says it"
is "$(key "$(pl catalog --repo "$N")" rubric_file)" "tracked by the active repo, so it came with the repo" "who keeps a tracked rubric, as the plugins' script says it"
has "$(hook "$N" "$SKILLS_SH")" "the rubric came with the repo, and its verdicts are those of whoever committed it and not this machine's. It says to clone skills that .claude/skills/ does not hold here: alpha." "the skills' hook, for a rubric the active repo tracks"
has "$(hook "$N" "$PLUGINS_SH")" "the rubric came with the repo, and its verdicts are those of whoever committed it and not this machine's. It says to clone plugins that .claude/skills/ does not hold here: beta." "the plugins' hook, for a rubric the active repo tracks"
has "$(sk catalog --repo "$N")" "  transcript, the text of the rubric file and not of the skill, assessed" "a transcript's heading, as the skills' script prints it"
has "$(pl catalog --repo "$N")" "  transcript, the text of the rubric file and not of the plugin, assessed" "a transcript's heading, as the plugins' script prints it"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (scripts run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
