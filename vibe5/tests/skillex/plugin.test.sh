#!/bin/sh
# Tests of the skillex plugin's plugin skill: its script, plugin.sh, for sh, awk and git alone.
#
# Every case builds its repos in a temporary directory, the upstream one among them, and runs with a home
# directory of its own. So no test reads the network, the real ~/.claude or the real git settings.
#
# usage: sh plugin.test.sh [shell]    the shell that runs the script under test, which is sh when not given

set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SCRIPT="$HERE/../../plugins/skillex/skills/plugin/scripts/plugin.sh"
SH=${1:-sh}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/skillex-plugin-test.XXXXXX") || exit 2
WORK=$(CDPATH= cd -- "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

cd "$WORK" || exit 2
HOME="$WORK/home"
export HOME
mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR SKILLEX_PLUGIN_CACHE SKILLEX_PLUGIN_BRANCH SKILLEX_PLUGIN_SOURCE SKILLEX_SKILL_CACHE SKILLEX_SKILL_BRANCH SKILLEX_SKILL_SOURCE 2>/dev/null || :
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$WORK"
export GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
# A key has to be the same whatever the machine's own line-ending setting is.
git config --global core.autocrlf true
git config --global core.safecrlf false

# The claude command is a stand-in, which the script under test is told of through SKILLEX_CLAUDE, so no test runs
# the real one. It adds a line to a log for each call: the directory it ran in, whether the plugin's folder was in
# .claude/skills/ then, and its arguments. `plugin disable ID --scope local` sets ID to false under enabledPlugins
# in .claude/settings.local.json of the directory it runs in, and `plugin enable ID --scope local` sets it to true,
# as the real command was seen to, also for a plugin whose folder is not there yet. No fixture keeps anything else
# in that file, so the stand-in writes it whole. STUB_FAIL=always makes every call fail, and STUB_FAIL=early the
# calls for a plugin whose folder is not there yet, which the real command does not do: it is the failure that
# apply's second try is for.
mkdir -p "$WORK/bin"
STUB_LOG="$WORK/claude.log"
STUB_FAIL=
SKILLEX_CLAUDE="$WORK/bin/claude"
export STUB_LOG STUB_FAIL SKILLEX_CLAUDE
cat > "$SKILLEX_CLAUDE" <<'EOF'
#!/bin/sh
id=${3:-}
if [ -e ".claude/skills/${id%@*}" ]; then there=present; else there=absent; fi
printf '%s\t%s\t%s\n' "$(pwd -P)" "$there" "$*" >> "$STUB_LOG"
[ "${1:-}" = plugin ] && [ "${4:-}" = --scope ] && [ "${5:-}" = local ] && [ $# -eq 5 ] || exit 2
case "${2:-}" in enable | disable) ;; *) exit 2 ;; esac
case "$STUB_FAIL" in
  always)
    echo "stub: refused" >&2
    exit 1
    ;;
  early)
    if [ "$there" = absent ]; then
      echo "stub: $id is no plugin it knows" >&2
      exit 1
    fi
    ;;
esac
f=.claude/settings.local.json
mkdir -p .claude
if [ "$2" = disable ]; then value=false; else value=true; fi
{
  [ ! -f "$f" ] || sed -n 's/^    "\(.*\)": \([a-z]*\),\{0,1\}$/\1 \2/p' "$f" | awk -v id="$id" '$1 != id'
  printf '%s %s\n' "$id" "$value"
} | LC_ALL=C sort > "$f.ids"
awk '
  BEGIN { printf "{\n  \"enabledPlugins\": {" }
  NF == 2 { printf "%s\n    \"%s\": %s", (n++ ? "," : ""), $1, $2 }
  END { printf "%s}\n}\n", (n ? "\n  " : "") }' "$f.ids" > "$f"
rm -f "$f.ids"
EOF
chmod +x "$SKILLEX_CLAUDE"
: > "$STUB_LOG"
# calls: what the stand-in was called with since the log was last emptied, a call to a line: whether the plugin's
# folder was there, and the arguments.
calls() { cut -f2,3 "$STUB_LOG" | tr '\t' ' '; }
# ran_in: the directories the stand-in ran in.
ran_in() { cut -f1 "$STUB_LOG" | LC_ALL=C sort -u | while IFS= read -r ri_d; do nat "$ri_d"; done; }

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

px() { "$SH" "$SCRIPT" "$@"; }
key() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }
nat() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q && echo code > "$1/main.txt" && commit "$1" "c1"
}
# mklink TARGET LINK: a symbolic link at LINK that leads to TARGET. Git for Windows makes a copy in place of a link
# unless it is told otherwise, and makes a link only where Windows lets this user make one, so LINKS says whether
# this system makes them, and the cases that need one are left out where it does not.
mklink() { MSYS=winsymlinks:nativestrict ln -s "$1" "$2" 2>/dev/null && [ -L "$2" ]; }
if mklink "$WORK" "$WORK/a-link"; then LINKS=1; else LINKS=0; fi
rm -f "$WORK/a-link"
[ "$LINKS" = 1 ] || echo "note: this system makes no symbolic links here, so the cases that need one are left out"
# The first line of the file that marks a kept copy of upstream as one a script made.
KEPT_LINE="The skillex plugin made this copy of upstream, and it reads no kept copy that lacks this file."
# entries LINES: each of LINES, "name verdict transcript", as an entry that assess reads: a line "## name: verdict",
# and the transcript under it.
entries() {
  printf '%s\n' "$1" | awk 'NF {
    t = $0
    sub(/^[^ ]+ [^ ]+ /, "", t)
    print "## " $1 ": " $2
    print t
    print ""
  }'
}
# assess DIR LINES [option...]: the plugins' part of the rubric, written from LINES at upstream's commit.
assess() {
  as_dir=$1
  as_lines=$2
  shift 2
  entries "$as_lines" | px assess --repo "$as_dir" --commit "$(git -C "$UP" rev-parse HEAD)" "$@"
}
# TODAY: the day an assessment made now is dated by. at7 COMMIT: the first seven characters of COMMIT.
TODAY=$(date -u +%Y-%m-%d)
at7() { printf '%s\n' "$1" | cut -c1-7; }
# part FILE: the plugins' part of the rubric in FILE, without its heading.
part() { awk '/^## Plugins$/ { on = 1; next } /^## / { on = 0 } on' "$1"; }
hook() { printf '{"cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$(nat "$1")" "${2:-startup}" | px hook-session; }
# entry OUTPUT NAME: the lines catalog or search printed for the plugin NAME.
entry() { printf '%s\n' "$1" | awk -v n="plugin=$2" '$0 == n { on = 1 } on && $0 == "" { exit } on { print }'; }
# first OUTPUT: the first plugin catalog or search listed.
first() { printf '%s\n' "$1" | sed -n 's/^plugin=//p' | head -n 1; }
# entry_key NAME DESCRIPTION CATEGORY KIND URL PATH: the key of an entry that says so.
entry_key() { printf '%s\n' "$@" | git hash-object --stdin; }
# edit_catalog SED-SCRIPT MESSAGE: upstream's catalog, changed and committed.
edit_catalog() {
  sed "$1" "$CATALOG" > "$UP/catalog.tmp" && mv "$UP/catalog.tmp" "$CATALOG"
  commit "$UP" "$2"
}

# ---------------------------------------------------------------------------------------------------- upstream

UP="$WORK/upstream"
CATALOG="$UP/.claude-plugin/marketplace.json"
mkdir -p "$UP/.claude-plugin" "$UP/plugins/alpha/.claude-plugin" "$UP/plugins/alpha/skills/alpha" \
  "$UP/external_plugins/beta/.claude-plugin"
printf '{ "name": "alpha", "version": "1.0.0" }\n' > "$UP/plugins/alpha/.claude-plugin/plugin.json"
printf -- '---\nname: alpha\ndescription: Does the alpha thing.\n---\n' > "$UP/plugins/alpha/skills/alpha/SKILL.md"
printf '{ "name": "beta" }\n' > "$UP/external_plugins/beta/.claude-plugin/plugin.json"
cat > "$CATALOG" <<'EOF'
{
  "$schema": "https://example.invalid/marketplace.schema.json",
  "name": "fixture-catalog",
  "description": "A catalog for the test. It says \"plugins\": [ {\"name\": \"trap\"} ] in its own text.",
  "owner": { "name": "owner-name", "email": "owner@example.invalid" },
  "renames": { "old-alpha": "alpha", "retired": null },
  "plugins": [
    { "name": "alpha", "description": "Does the alpha thing.", "version": "1.0.0", "author": { "name": "Anthropic" }, "category": "development", "source": "./plugins/alpha" },
    { "source": "./external_plugins/beta/", "category": "productivity", "description": "Does the beta thing\nover two lines,\tand a tab.", "name": "beta" },
    { "name": "gamma", "description": "Does the gamma thing for the gammadb service.", "category": "database", "source": { "source": "url", "url": "https://example.invalid/gamma/gamma-plugin.git", "sha": "1111111111111111111111111111111111111111" }, "homepage": "https://example.invalid/gamma" },
    { "name": "delta", "description": "Does the delta thing.", "category": "monitoring", "source": { "sha": "2222222222222222222222222222222222222222", "ref": "release", "path": "plugins/delta", "url": "https://example.invalid/delta/mono.git", "source": "git-subdir" } },
    { "name": "quoted", "description": "Says \"hello\" from C:\\tools\\bin and a\/b.", "category": "productivity", "source": { "source": "url", "url": "https://example.invalid/quoted.git", "sha": "3333333333333333333333333333333333333333" } },
    { "name": "xtool", "description": "Works with xtool.", "category": "development", "source": { "source": "command", "command": "xtool plugin path --format claude", "mode": "link" } },
    { "name": "accent", "description": "Café déjà vu — 日本語, then caf\u00e9 \u4e2d\u6587 \ud83d\ude00.", "source": { "source": "github", "repo": "accent-org/accent-plugin", "sha": "4444444444444444444444444444444444444444" } },
    { "author": { "name": "inner-author", "description": "Not the entry's description." }, "lspServers": { "x": { "command": "x-ls", "args": ["--stdio", "{\"a\": [1, 2]}"], "name": "inner-server" } }, "skills": ["./a", "./b"], "strict": false, "tags": [], "name": "nested", "description": "Has objects and arrays before its name.", "category": "development", "source": { "source": "url", "url": "https://example.invalid/nested.git", "sha": "5555555555555555555555555555555555555555" } }
  ]
}
EOF
git -C "$UP" init -q
git -C "$UP" config core.autocrlf false
commit "$UP" "upstream c1"
C1=$(git -C "$UP" rev-parse HEAD)
SKILLEX_PLUGIN_SOURCE="$UP"
export SKILLEX_PLUGIN_SOURCE

# ------------------------------------------------------------------------------------------------------- cases

CASE=no-active-repo
mkdir -p "$WORK/plain"
st=$(px status --repo "$WORK/plain")
is "$(key "$st" state)" not-a-repo "state"
hasnt "$st" "upstream=" "status where no repo is active"
hasnt "$st" "cache=" "status where no repo is active"
has "$(px catalog --repo "$WORK/plain")" "There is no active repo here" "catalog"
has "$(px search word --repo "$WORK/plain")" "There is no active repo here" "search"
has "$(px plan --repo "$WORK/plain")" "There is no active repo here" "plan"
out=$(px apply --repo "$WORK/plain" 2>&1)
is "$?" 2 "apply's exit"
is "$(hook "$WORK/plain")" "" "session hook where no repo is active"
out=$(px catalog --nonsense 2>&1)
is "$?" 2 "exit for an option it does not know"
out=$(px catalog word 2>&1)
is "$?" 2 "exit for a word given to a command that takes none"

CASE=fresh
P="$WORK/fresh"
newrepo "$P"
mkdir -p "$P/.github/workflows" "$P/infra" "$P/node_modules/dep"
cat > "$P/package.json" <<'EOF'
{
  "name": "fixture",
  "scripts": { "build": "tsc" },
  "dependencies": { "gamma": "^1.0.0", "@scope/left-pad": "1.3.0" },
  "peerDependencies": { "peer-only": "1" },
  "devDependencies": { "typescript": "^5.0.0" }
}
EOF
echo '{ "dependencies": { "vendored": "1" } }' > "$P/node_modules/dep/package.json"
cat > "$P/requirements.txt" <<'EOF'
# a comment
-r other.txt
requests>=2.0
Flask[async]==3.0  # the web part
EOF
cat > "$P/pyproject.toml" <<'EOF'
[project]
name = "fixture"
dependencies = [
  "httpx>=0.27",
  'tomli; python_version < "3.11"',
]

[project.optional-dependencies]
dev = ["pytest"]

[tool.poetry.dependencies]
python = "^3.11"
rich = "^13"
EOF
cat > "$P/Cargo.toml" <<'EOF'
[package]
name = "fixture"

[dependencies]
serde = { version = "1", features = ["derive"] }

[dev-dependencies]
tempfile = "3"

[dependencies.tokio]
version = "1"
EOF
cat > "$P/go.mod" <<'EOF'
module example.invalid/fixture

go 1.22

require example.invalid/single v1.0.0

require (
	github.com/acme/widget/v2 v2.1.0 // indirect
)
EOF
cat > "$P/.mcp.json" <<'EOF'
{ "mcpServers": { "deltasrv": { "command": "deltasrv", "args": ["--stdio"], "env": { "inner": "x" } }, "other-srv": {} } }
EOF
echo "on: push" > "$P/.github/workflows/ci.yml"
echo "FROM scratch" > "$P/Dockerfile"
echo "# terraform" > "$P/infra/main.tf"
commit "$P" "c2"
st=$(px status --repo "$P")
is "$(key "$st" state)" active-repo "state"
is "$(key "$st" active_repo)" "$(nat "$P")" "active_repo"
is "$(key "$st" claude_dir)" missing "claude_dir"
is "$(key "$st" upstream)" "$C1" "upstream"
is "$(key "$st" rubric)" none "rubric"
is "$(key "$st" unassessed)" "" "unassessed"
is "$(key "$st" near_clone)" "" "near_clone"
is "$(key "$st" far_assessed)" "" "far_assessed"
is "$(key "$st" far_searched)" never "far_searched"
is "$(key "$st" cache)" none "cache"
has "$(px plan --repo "$P")" "There is no plan: The active repo's rubric has no part for the plugins yet" "plan"
out=$(px apply --repo "$P" 2>&1)
is "$?" 2 "apply's exit with no rubric"
has "$(hook "$P")" "has not assessed the plugins in" "session hook with no rubric"
is "$(hook "$P" compact)" "" "session hook after a compaction"
check test ! -e "$P/.claude"

CASE=signals
sg=$(px signals --repo "$P")
has "$sg" "tracked_files=11" "signals"
has "$sg" "json:3" "signals"
has "$sg" "manifests=.mcp.json Cargo.toml Dockerfile go.mod infra/main.tf node_modules/dep/package.json package.json pyproject.toml requirements.txt" "signals"
is "$(key "$sg" skills_here)" "" "skills_here"
is "$(key "$sg" dependencies)" "@scope/left-pad Flask example.invalid/single gamma github.com/acme/widget/v2 httpx pytest requests rich serde tempfile tokio tomli typescript" "dependencies"
is "$(key "$sg" mcp_servers)" "deltasrv other-srv" "mcp_servers"
is "$(key "$sg" ci)" ".github/workflows *.tf Dockerfile" "ci"
is "$(key "$(px signals --repo "$WORK/upstream")" ci)" "" "ci where none is tracked"
is "$(key "$(px signals --repo "$WORK/upstream")" dependencies)" "" "dependencies where none is declared"

CASE=reader
cat=$(px catalog --repo "$P")
is "$(key "$cat" commit)" "$C1" "catalog's commit"
is "$(key "$cat" rubric_commit)" none "catalog's rubric commit"
is "$(key "$cat" plugins)" 8 "catalog's plugins"
is "$(key "$cat" near)" 2 "catalog's near entries"
is "$(key "$cat" far)" 6 "catalog's far entries"
is "$(key "$cat" scope)" near "catalog's scope"
is "$(key "$cat" categories)" "development:1 productivity:1" "the near entries by category"
is "$(key "$cat" listed)" 2 "listed"
hasnt "$cat" "plugin=gamma" "the near entries"
hasnt "$cat" "gone_upstream" "catalog"
blk=$(entry "$cat" alpha)
ALPHA_KEY=$(entry_key alpha "Does the alpha thing." development local "" plugins/alpha)
is "$blk" "plugin=alpha
  scope=near
  kind=local
  category=development
  path=plugins/alpha
  pin=$(git -C "$UP" rev-parse HEAD:plugins/alpha)
  key=$ALPHA_KEY
  rubric=new
  cloned=no
  description=Does the alpha thing." "a near entry"
blk=$(entry "$cat" beta)
has "$blk" "  path=external_plugins/beta
  pin=$(git -C "$UP" rev-parse HEAD:external_plugins/beta)" "a near entry whose keys come in another order"
has "$blk" "  description=Does the beta thing over two lines, and a tab." "a description with a newline and a tab"
far=$(px catalog --far --repo "$P")
is "$(key "$far" scope)" far "catalog's scope"
is "$(key "$far" categories)" "development:2 (none):1 database:1 monitoring:1 productivity:1" "the far entries by category"
is "$(key "$far" listed)" 6 "listed"
hasnt "$far" "plugin=alpha" "the far entries"
for n in fixture-catalog trap owner-name old-alpha retired inner-author inner-server x; do
  hasnt "$far" "plugin=$n
" "a name that is no entry's"
done
GAMMA_KEY=$(entry_key gamma "Does the gamma thing for the gammadb service." database url https://example.invalid/gamma/gamma-plugin.git "")
is "$(entry "$far" gamma)" "plugin=gamma
  scope=far
  kind=url
  category=database
  url=https://example.invalid/gamma/gamma-plugin.git
  pin=1111111111111111111111111111111111111111
  key=$GAMMA_KEY
  rubric=unassessed-far
  cloned=no
  description=Does the gamma thing for the gammadb service." "an entry in another repo"
is "$(entry "$far" delta)" "plugin=delta
  scope=far
  kind=git-subdir
  category=monitoring
  url=https://example.invalid/delta/mono.git
  path=plugins/delta
  ref=release
  pin=2222222222222222222222222222222222222222
  key=$(entry_key delta "Does the delta thing." monitoring git-subdir https://example.invalid/delta/mono.git plugins/delta)
  rubric=unassessed-far
  cloned=no
  description=Does the delta thing." "an entry in a folder of another repo"
blk=$(entry "$far" xtool)
has "$blk" "  kind=command
  category=development
  pin=none" "an entry with a command for a source"
blk=$(entry "$far" quoted)
has "$blk" '  description=Says "hello" from C:\tools\bin and a/b.' "a description with an escaped quote and a backslash"
has "$blk" "  pin=3333333333333333333333333333333333333333" "the entry after an escaped quote"
blk=$(entry "$far" accent)
has "$blk" "  description=Café déjà vu — 日本語, then café 中文 😀." "a description that is not ASCII"
has "$blk" "  kind=github
  category=(none)
  url=https://github.com/accent-org/accent-plugin.git
  pin=4444444444444444444444444444444444444444" "an entry on GitHub with no category"
blk=$(entry "$far" nested)
has "$blk" "  kind=url
  category=development
  url=https://example.invalid/nested.git
  pin=5555555555555555555555555555555555555555" "an entry with objects and arrays before its name"
has "$blk" "  description=Has objects and arrays before its name." "an entry with objects and arrays before its name"

CASE=catalog-filters
out=$(px catalog --repo "$P" --category development)
is "$(key "$out" listed)" 1 "the near entries of one category"
is "$(key "$out" categories)" "development:1 productivity:1" "the count, which a filter leaves as it is"
is "$(first "$out")" alpha "the near entry of that category"
out=$(px catalog --repo "$P" --far --category database)
is "$(key "$out" listed)" 1 "the far entries of one category"
is "$(first "$out")" gamma "the far entry of that category"
is "$(first "$(px catalog --repo "$P" --far --category "(none)")")" accent "the far entry with no category"
is "$(key "$(px catalog --repo "$P" --state new)" listed)" 2 "the near entries that are new"
is "$(key "$(px catalog --repo "$P" --state current,stale)" listed)" 0 "the near entries that are assessed"
is "$(key "$(px catalog --repo "$P" --far --state unassessed-far)" listed)" 6 "the far entries with no entry in the rubric"
is "$(key "$(px catalog --repo "$P" --far --state new,unassessed)" listed)" 0 "the far entries, of which none is new or unassessed"
is "$(key "$(px catalog --repo "$P" --far --category development --state unassessed-far)" listed)" 2 "both filters"

CASE=search
out=$(px search gammadb --repo "$P")
is "$(key "$out" commit)" "$C1" "search's commit"
is "$(key "$out" own_words)" no "own_words"
is "$(key "$out" words)" gammadb "words"
is "$(key "$out" matches)" 1 "matches"
has "$(entry "$out" gamma)" "  rubric=unassessed-far
  cloned=no
  matched=gammadb" "the entry that holds the word"
is "$(printf '%s\n' "$out" | grep -c '^plugin=')" 1 "the entries a word found"
is "$(first "$(px search --repo "$P" GAMMADB)")" gamma "a word in another case"
out=$(px search alpha --repo "$P")
is "$(key "$out" matches)" 0 "a word that a near entry alone holds"
hasnt "$out" "plugin=" "a search of the far entries"
out=$(px search thing delta --repo "$P")
is "$(key "$out" matches)" 2 "matches for two words"
is "$(first "$out")" delta "the entry that holds both words"
has "$(entry "$out" delta)" "  matched=thing delta" "the words an entry holds"
has "$(entry "$out" gamma)" "  matched=thing" "the words an entry holds"
out=$(px search "gammadb xtool" --repo "$P")
is "$(printf '%s\n' "$out" | sed -n 's/^plugin=//p' | tr '\n' ' ')" "xtool gamma " "a name that holds a word, before a description that does"
is "$(first "$(px search mono --repo "$P")")" delta "a word in an entry's url"
is "$(first "$(px search database --repo "$P")")" gamma "a word in an entry's category"
out=$(px search --repo "$P")
is "$(key "$out" own_words)" yes "own_words"
is "$(key "$out" words)" "scope left-pad flask single gamma acme widget httpx pytest requests rich serde tempfile tokio tomli typescript deltasrv other-srv" "the active repo's own words"
is "$(key "$out" matches)" 1 "matches for the active repo's own words"
is "$(first "$out")" gamma "the far entry named after a dependency"
out=$(px search --repo "$WORK/upstream")
is "$(key "$out" words)" "" "the own words of a repo that declares none"
is "$(key "$out" matches)" 0 "matches for no words"
is "$(key "$(px status --repo "$P")" far_searched)" never "far_searched after a search"
check test ! -e "$P/.claude"

CASE=assess-refusals
out=$(printf '## alpha: maybe\nA transcript.\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for a verdict that is neither"
has "$out" "the verdict is clone or skip, not maybe" "refusal"
out=$(printf '## omega: clone\nA transcript.\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for a plugin upstream lacks"
has "$out" "upstream has no plugin named omega" "refusal"
out=$(printf '## old-alpha: clone\nA transcript.\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for a name the renames map alone holds"
out=$(printf '## alpha: clone\n\n## beta: skip\nA transcript.\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for an entry with no transcript"
has "$out" "the entry for alpha has no transcript under it" "refusal"
out=$(printf 'alpha clone a line that is no entry\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for text before any entry"
has "$out" "line 1: text stands before the first line" "refusal"
out=$(printf '## alpha: clone\nOne.\n### beta\n' | px assess --repo "$P" 2>&1)
is "$?" 2 "exit for a transcript line that begins with ###"
out=$(printf '## alpha: clone\nA transcript.\n' | px assess --repo "$P" --commit 0000000000000000000000000000000000000000 2>&1)
is "$?" 2 "exit for a commit upstream is not at"
has "$out" "Run catalog again" "refusal"
check test ! -e "$P/.claude"

CASE=assess
BETA_KEY=$(entry_key beta "Does the beta thing over two lines, and a tab." productivity local "" external_plugins/beta)
out=$(assess "$P" "alpha skip Not yet")
is "$?" 0 "assess's exit"
is "$(key "$out" assessed)" 1 "assessed"
is "$(key "$out" clone)" "" "clone"
is "$(key "$out" unassessed)" beta "unassessed"
is "$(key "$out" far_searched)" never "far_searched"
has "$out" "not committed: .claude is not a repo of its own" "assess"
rb=$(cat "$P/.claude/skillex/rubric.md")
is "$(head -n 1 "$P/.claude/skillex/rubric.md")" "# Rubric" "the rubric's title"
is "$(grep '^## ' "$P/.claude/skillex/rubric.md")" "## Plugins" "the rubric's parts, with no skill assessed"
has "$rb" "## Plugins

- Source: $UP
- Branch: main
- Commit: $C1
- Written: $TODAY

### alpha" "rubric"
hasnt "$rb" "Far searched" "rubric"
has "$rb" "### alpha

- Verdict: skip
- Scope: near
- Key: $ALPHA_KEY
- Assessed: $TODAY at $(at7 "$C1")

Not yet" "rubric"
has "$rb" "### beta

- Verdict: unassessed
- Scope: near
- Key: $BETA_KEY

It is new upstream and has not been assessed." "a near entry that was given none"
is "$(grep -c '^### ' "$P/.claude/skillex/rubric.md" | tr -d ' ')" 2 "entries, of which no far plugin has one"
st=$(px status --repo "$P")
is "$(key "$st" rubric)" current "rubric"
is "$(key "$st" rubric_commit)" "$C1" "rubric_commit"
is "$(key "$st" unassessed)" beta "unassessed"
is "$(key "$st" near_clone)" "" "near_clone when no near entry says clone"
is "$(key "$st" far_assessed)" "" "far_assessed"
is "$(hook "$P")" "" "session hook with a current rubric"
out=$(assess "$P" "alpha clone The repo tracks alpha files | and more
beta skip Nothing here is beta")
is "$(key "$out" assessed)" 2 "assessed"
is "$(key "$out" clone)" alpha "clone"
is "$(key "$out" unassessed)" "" "unassessed"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "### alpha

- Verdict: clone
- Scope: near
- Key: $ALPHA_KEY
- Assessed: $TODAY at $(at7 "$C1")

The repo tracks alpha files | and more

### beta

- Verdict: skip" "rubric"
st=$(px status --repo "$P")
is "$(key "$st" near_clone)" alpha "near_clone"
is "$(key "$st" unassessed)" "" "unassessed, which no far plugin without an entry is counted in"
cat=$(px catalog --repo "$P")
has "$(entry "$cat" alpha)" "  rubric=current (clone)" "catalog"
has "$(entry "$cat" beta)" "  rubric=current (skip)" "catalog"
has "$cat" "  transcript, the text of the rubric file and not of the plugin, assessed $TODAY at $(at7 "$C1"):
  | The repo tracks alpha files | and more" "the transcript in the catalog"
is "$(key "$cat" rubric_file)" untracked "who keeps the rubric's file, where no repo tracks it"
is "$(key "$(px catalog --repo "$P" --state current)" listed)" 2 "the near entries that are current"
has "$(px plan --repo "$P")" "[clone:alpha]" "plan"
out=$(hook "$P")
has "$out" "skillex: the active repo's rubric says to clone the plugin alpha, and .claude/skills/ does not hold it here yet." "session hook with a clone that waits"
hasnt "$out" "moved to" "session hook with a current rubric"

CASE=assess-far
out=$(assess "$P" "gamma clone Its gammadb package is a dependency, from example.invalid/gamma." --searched "gamma  db")
is "$(key "$out" assessed)" 1 "assessed"
is "$(key "$out" clone)" "alpha gamma" "clone"
is "$(key "$out" far_searched)" "$C1 gamma  db" "far_searched"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "- Far searched: $C1 gamma  db" "rubric"
has "$rb" "### gamma

- Verdict: clone
- Scope: far
- Key: $GAMMA_KEY
- Assessed: $TODAY at $(at7 "$C1")

Its gammadb package is a dependency, from example.invalid/gamma." "a far plugin that was assessed"
has "$rb" "The repo tracks alpha files | and more" "an entry that carried over"
has "$rb" "### beta

- Verdict: skip" "an entry that carried over"
hasnt "$rb" "### delta" "a far plugin that was not assessed"
is "$(grep -c '^### ' "$P/.claude/skillex/rubric.md" | tr -d ' ')" 3 "entries"
st=$(px status --repo "$P")
is "$(key "$st" far_assessed)" gamma "far_assessed"
is "$(key "$st" far_searched)" "$C1" "far_searched"
is "$(key "$st" near_clone)" alpha "near_clone, which holds no far plugin"
is "$(key "$st" unassessed)" "" "unassessed"
far=$(px catalog --far --repo "$P")
has "$(entry "$far" gamma)" "  rubric=current (clone)" "catalog"
has "$(entry "$far" delta)" "  rubric=unassessed-far" "catalog"
is "$(first "$(px catalog --far --repo "$P" --state current)")" gamma "the far entries that are current"
is "$(key "$(px catalog --far --repo "$P" --state unassessed-far)" listed)" 5 "the far entries with no entry in the rubric"
has "$(entry "$(px search gammadb --repo "$P")" gamma)" "  rubric=current (clone)" "search"
has "$(entry "$(px search gammadb --repo "$P")" gamma)" "  | Its gammadb package is a dependency, from example.invalid/gamma." "the transcript in a search"
has "$(px search gammadb --repo "$P")" "far_searched=$C1 gamma  db" "search"
out=$(px assess --repo "$P" < /dev/null)
is "$(key "$out" assessed)" 0 "assessed"
is "$(key "$out" far_searched)" "$C1 gamma  db" "the last search, kept"
is "$(grep -c '^### ' "$P/.claude/skillex/rubric.md" | tr -d ' ')" 3 "entries after an assess given none"
is "$(cat "$P/.claude/skillex/rubric.md")" "$rb" "a rubric written again from itself"
out=$(px assess --repo "$P" --searched "" < /dev/null)
is "$(key "$out" far_searched)" "$C1" "a search with no words of its own"
has "$(cat "$P/.claude/skillex/rubric.md")" "- Far searched: $C1
" "rubric"
is "$(key "$(px status --repo "$P")" far_searched)" "$C1" "far_searched"

CASE=pins-move
echo "A file upstream added." > "$UP/plugins/alpha/README.md"
edit_catalog 's/2222222222222222222222222222222222222222/6666666666666666666666666666666666666666/
s/1111111111111111111111111111111111111111/7777777777777777777777777777777777777777/' "upstream c2"
C2=$(git -C "$UP" rev-parse HEAD)
st=$(px status --repo "$P")
is "$(key "$st" upstream)" "$C2" "upstream"
is "$(key "$st" rubric)" behind "rubric"
is "$(key "$st" near_clone)" alpha "near_clone"
has "$(px plan --repo "$P")" "There is no plan: The rubric is at" "plan"
out=$(printf '## alpha: clone\nA transcript.\n' | px assess --repo "$P" --commit "$C1" 2>&1)
is "$?" 2 "assess's exit for the commit upstream left"
cat=$(px catalog --repo "$P")
blk=$(entry "$cat" alpha)
has "$blk" "  pin=$(git -C "$UP" rev-parse HEAD:plugins/alpha)" "a near entry's pin after its folder changed"
hasnt "$blk" "  pin=$(git -C "$UP" rev-parse "$C1:plugins/alpha")" "a near entry's pin after its folder changed"
has "$blk" "  key=$ALPHA_KEY" "a near entry's key after its folder changed"
has "$blk" "  rubric=current (clone)" "a near entry after its pin moved"
far=$(px catalog --far --repo "$P")
blk=$(entry "$far" gamma)
has "$blk" "  pin=7777777777777777777777777777777777777777" "a far entry's pin"
has "$blk" "  key=$GAMMA_KEY" "a far entry's key after its pin moved"
has "$blk" "  rubric=current (clone)" "a far entry after its pin moved"
is "$(key "$(px catalog --repo "$P" --state stale,new,unassessed)" listed)" 0 "the near entries to assess after pins moved"
is "$(key "$(px catalog --far --repo "$P" --state stale,new,unassessed)" listed)" 0 "the far entries to assess after pins moved"
out=$(px assess --repo "$P" < /dev/null)
is "$(key "$out" commit)" "$C2" "assess's commit"
is "$(key "$out" unassessed)" "" "unassessed after pins moved"
is "$(key "$out" clone)" "alpha gamma" "clone after pins moved"
is "$(key "$out" far_searched)" "$C1" "the last search, which was at another commit"
rb=$(cat "$P/.claude/skillex/rubric.md")
has "$rb" "- Commit: $C2" "rubric"
has "$rb" "### gamma

- Verdict: clone
- Scope: far
- Key: $GAMMA_KEY
- Assessed: $TODAY at $(at7 "$C1")" "an entry carried past a commit that moved its pin"
is "$(key "$(px status --repo "$P")" rubric)" current "rubric"

CASE=entries-change
assess "$P" "delta skip Nothing here is monitored
quoted skip Nothing here says hello" >/dev/null
is "$(key "$(px status --repo "$P")" far_assessed)" "delta gamma quoted" "far_assessed"
LONG=$(awk 'BEGIN { for (i = 0; i < 400; i++) printf "é" }')
mkdir -p "$UP/plugins/epsilon/.claude-plugin"
printf '{ "name": "epsilon" }\n' > "$UP/plugins/epsilon/.claude-plugin/plugin.json"
{
  printf '    { "name": "epsilon", "description": "Does the epsilon thing.", "category": "testing", "source": "./plugins/epsilon" },\n'
  printf '    { "name": "zeta", "description": "x%s", "category": "testing", "source": { "source": "url", "url": "https://example.invalid/zeta.git" } },\n' "$LONG"
} > "$WORK/more.json"
edit_catalog "s/for the gammadb service/for the gammadb service, and more/
/\"plugins\": \\[/r $WORK/more.json" "upstream c3"
C3=$(git -C "$UP" rev-parse HEAD)
cat=$(px catalog --repo "$P")
is "$(key "$cat" plugins)" 10 "catalog's plugins"
is "$(key "$cat" near)" 3 "catalog's near entries"
has "$(entry "$cat" epsilon)" "  rubric=new" "a near entry that is new"
has "$(entry "$cat" alpha)" "  rubric=current (clone)" "a near entry that did not change"
far=$(px catalog --far --repo "$P")
blk=$(entry "$far" gamma)
has "$blk" "  rubric=stale (was clone)" "a far entry whose description changed"
hasnt "$blk" "  key=$GAMMA_KEY" "a far entry whose description changed"
has "$(entry "$far" delta)" "  rubric=current (skip)" "a far entry that did not change"
blk=$(entry "$far" zeta)
has "$blk" "  rubric=unassessed-far" "a far entry that is new"
has "$blk" "  pin=none" "a far entry with no sha"
is "$(printf '%s\n' "$blk" | sed -n 's/^  description=//p')" "x$(awk 'BEGIN { for (i = 0; i < 349; i++) printf "é" }') ..." "a long description, cut between two characters"
is "$(first "$(px catalog --far --repo "$P" --state stale)")" gamma "the far entries that are stale"
is "$(first "$(px catalog --repo "$P" --state new)")" epsilon "the near entries that are new"
out=$(px assess --repo "$P" < /dev/null)
is "$(key "$out" unassessed)" "epsilon gamma" "unassessed after entries changed"
is "$(key "$out" clone)" alpha "clone after entries changed"
rb=$(cat "$P/.claude/skillex/rubric.md")
GAMMA_KEY2=$(entry_key gamma "Does the gamma thing for the gammadb service, and more." database url https://example.invalid/gamma/gamma-plugin.git "")
GAMMA_STALE="### gamma

- Verdict: unassessed
- Scope: far
- Key: $GAMMA_KEY2
- Assessed: $TODAY at $(at7 "$C1")

Its entry changed upstream since the assessment below, which said clone at key $(at7 "$GAMMA_KEY"). Assess it again.

Its gammadb package is a dependency, from example.invalid/gamma."
has "$rb" "$GAMMA_STALE" "an entry that changed upstream, which keeps its transcript"
has "$rb" "### epsilon

- Verdict: unassessed
- Scope: near
- Key: $(entry_key epsilon "Does the epsilon thing." testing local "" plugins/epsilon)

It is new upstream and has not been assessed." "rubric"
has "$rb" "### delta

- Verdict: skip
- Scope: far" "a far entry that carried over"
has "$rb" "### alpha

- Verdict: clone
- Scope: near
- Key: $ALPHA_KEY" "a near entry that carried over"
hasnt "$rb" "### zeta" "a far plugin that is new and was not assessed"
st=$(px status --repo "$P")
is "$(key "$st" unassessed)" "epsilon gamma" "unassessed"
is "$(key "$st" far_assessed)" "delta gamma quoted" "far_assessed"
has "$(entry "$(px catalog --far --repo "$P")" gamma)" "  rubric=unassessed" "catalog"
has "$(entry "$(px catalog --far --repo "$P")" gamma)" "  | Its entry changed upstream since the assessment below" "the catalog for an entry that changed"
is "$(key "$(px catalog --far --repo "$P" --state unassessed)" listed)" 1 "the far entries that are unassessed"
px assess --repo "$P" < /dev/null >/dev/null
has "$(cat "$P/.claude/skillex/rubric.md")" "$GAMMA_STALE" "an unassessed entry, kept as it is"
is "$(grep -c 'Its entry changed upstream since the assessment below' "$P/.claude/skillex/rubric.md")" 1 "the line that says so, written once"
assess "$P" "gamma skip The package is no longer used" >/dev/null
has "$(entry "$(px catalog --far --repo "$P")" gamma)" "  rubric=current (skip)" "catalog"
hasnt "$(cat "$P/.claude/skillex/rubric.md")" "Its entry changed upstream" "an entry assessed again"

CASE=renamed-and-withdrawn
{
  printf '    { "name": "delta-two", "description": "Does the delta thing.", "category": "monitoring", "source": { "source": "url", "url": "https://example.invalid/delta-two.git" } },\n'
} > "$WORK/more.json"
edit_catalog "/\"name\": \"delta\"/d
/\"name\": \"quoted\"/d
s/\"retired\": null/\"retired\": null, \"delta\": \"delta-two\", \"quoted\": null/
/\"plugins\": \\[/r $WORK/more.json" "upstream c4"
far=$(px catalog --far --repo "$P")
is "$(key "$far" plugins)" 9 "catalog's plugins"
hasnt "$far" "plugin=delta
" "an entry that was renamed"
has "$(entry "$far" delta-two)" "  rubric=unassessed-far" "the entry under its new name"
is "$(key "$far" gone_upstream)" "delta quoted" "gone_upstream"
is "$(key "$far" renamed)" "delta>delta-two" "renamed"
is "$(key "$far" withdrawn)" "quoted" "withdrawn"
out=$(px assess --repo "$P" < /dev/null)
rb=$(cat "$P/.claude/skillex/rubric.md")
hasnt "$rb" "### delta
" "the entry of a plugin that is gone"
hasnt "$rb" "### quoted" "the entry of a plugin that is gone"
hasnt "$rb" "### delta-two" "a far plugin that was not assessed"
hasnt "$(px catalog --repo "$P")" "gone_upstream" "catalog"
is "$(key "$(px status --repo "$P")" far_assessed)" gamma "far_assessed"

CASE=name-taken
mkdir -p "$P/.claude/skills/beta"
echo "the repo's own beta" > "$P/.claude/skills/beta/SKILL.md"
has "$(entry "$(px catalog --repo "$P")" beta)" "  cloned=foreign" "catalog"
has "$(entry "$(px catalog --repo "$P")" alpha)" "  cloned=no" "catalog"
is "$(key "$(px signals --repo "$P")" skills_here)" beta "skills_here"
is "$(key "$(px status --repo "$P")" cloned)" "" "cloned"

CASE=own-repo
Q="$WORK/own"
newrepo "$Q"
mkdir -p "$Q/.claude"
git -C "$Q/.claude" init -q
echo "# own" > "$Q/.claude/CLAUDE.md"
commit "$Q/.claude" "base"
echo "staged by a reader" > "$Q/.claude/notes.md"
git -C "$Q/.claude" add notes.md
is "$(key "$(px status --repo "$Q")" claude_dir)" repo "claude_dir"
is "$(key "$(px status --repo "$Q/.claude")" active_repo)" "$(nat "$Q")" "the active repo seen from .claude"
out=$(assess "$Q" "alpha clone Wanted
beta skip Not wanted
epsilon skip Not wanted")
has "$out" "committed in .claude's repo" "assess"
is "$(git -C "$Q/.claude" rev-list --count HEAD)" 2 ".claude's commits after assess"
is "$(git -C "$Q/.claude" status --porcelain)" "A  notes.md" ".claude's status: a reader's staged file stays staged"
is "$(git -C "$Q" status --porcelain)" "?? .claude/" "the active repo's status"
git -C "$Q" worktree add -q "$WORK/own-w1" -b w1 2>/dev/null
st=$(px status --repo "$WORK/own-w1")
is "$(key "$st" active_repo)" "$(nat "$Q")" "the active repo seen from a worktree"
is "$(key "$st" near_clone)" alpha "near_clone, seen from a worktree"

CASE=unreachable
st=$(SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" px status --repo "$Q")
is "$(key "$st" upstream)" unreachable "upstream"
is "$(key "$st" rubric)" unknown "rubric"
is "$(key "$st" near_clone)" alpha "near_clone"
out=$(printf '{"cwd":"%s","source":"startup"}' "$(nat "$Q")" | SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" px hook-session)
has "$out" "the active repo's rubric says to clone the plugin alpha, and .claude/skills/ does not hold it here yet." "session hook, which needs no upstream to say what waits here"
hasnt "$out" "moved to" "session hook when upstream cannot be reached"
is "$(printf '%s\n' "$out" | grep -c .)" 1 "the lines of the session hook's note"
out=$(SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" px catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit"
has "$out" "could not be read" "catalog"
out=$(SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" px search word --repo "$Q" 2>&1)
is "$?" 1 "search's exit"

CASE=no-catalog
B="$WORK/broken"
newrepo "$B"
out=$(SKILLEX_PLUGIN_SOURCE="$B" px catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit where upstream has no catalog"
has "$out" "lists no plugin" "catalog"
mkdir -p "$B/.claude-plugin"
printf '{ "plugins": [ { "name": "cut", "description": "It ends he' > "$B/.claude-plugin/marketplace.json"
commit "$B" "a catalog that is cut short"
out=$(SKILLEX_PLUGIN_SOURCE="$B" px catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit where the catalog is not JSON"
printf '{ "plugins": [ ], "renames": { "a": "b" } }\n' > "$B/.claude-plugin/marketplace.json"
commit "$B" "a catalog with no entry"
out=$(SKILLEX_PLUGIN_SOURCE="$B" px catalog --repo "$Q" 2>&1)
is "$?" 1 "catalog's exit where the catalog lists no plugin"
printf '{ "plugins": [ { "name": "../up", "source": "./x" }, { "name": "fine", "source": "./../x" }, { "name": "fine", "source": "./y" }, "a string", 7 ] }\n' > "$B/.claude-plugin/marketplace.json"
commit "$B" "a catalog with a name that is no folder's"
out=$(SKILLEX_PLUGIN_SOURCE="$B" px catalog --repo "$Q" 2>&1)
is "$(key "$out" plugins)" 1 "the entries of a catalog with a name that is no folder's, and one name twice"
has "$(entry "$out" fine)" "  pin=none" "a near entry whose folder upstream lacks"

CASE=cache
SKILLEX_PLUGIN_CACHE="$WORK/cache/upstream.git"
export SKILLEX_PLUGIN_CACHE
is "$(key "$(px catalog --repo "$Q")" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, first run"
check test -d "$SKILLEX_PLUGIN_CACHE/objects"
is "$(key "$(px status --repo "$Q")" cache)" "$(nat "$SKILLEX_PLUGIN_CACHE")" "cache"
edit_catalog 's/Does the alpha thing\./Does the alpha thing, again./' "upstream c5"
cat=$(px catalog --repo "$Q")
is "$(key "$cat" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, from the kept copy"
has "$(entry "$cat" alpha)" "  description=Does the alpha thing, again." "the catalog, read from the kept copy"
has "$(entry "$cat" alpha)" "  rubric=stale (was clone)" "a near entry whose description changed"
unset SKILLEX_PLUGIN_CACHE

CASE=cache-set-in-claude
S="$WORK/set"
newrepo "$S"
mkdir -p "$S/.claude"
printf '{\n  "env": {\n    "SKILLEX_PLUGIN_CACHE": ".claude/skillex/plugins.git"\n  }\n}\n' > "$S/.claude/settings.json"
is "$(key "$(px catalog --repo "$S")" plugins)" 9 "catalog's plugins, read from a copy kept in .claude/"
check test -d "$S/.claude/skillex/plugins.git/objects"
check grep -Fxq "/.claude/skillex/plugins.git/" "$S/.git/info/exclude"
is "$(git -C "$S" status --porcelain -uall)" "?? .claude/settings.json" "the active repo's status with a kept copy in it"
is "$(key "$(px status --repo "$S")" cache)" "$(nat "$S/.claude/skillex/plugins.git")" "cache"
# The copy carries the file that says this script made it, and a later run reads it without a word.
is "$(sed -n 1p "$S/.claude/skillex/plugins.git/skillex-kept")" "$KEPT_LINE" "the file that marks a kept copy"
is "$(sed -n 2p "$S/.claude/skillex/plugins.git/skillex-kept")" "$UP" "the upstream a kept copy says it was made from"
out=$(px catalog --repo "$S" 2>&1)
hasnt "$out" "is not used" "catalog, read again from the copy this script made"
hasnt "$(px status --repo "$S")" "cache_refused=" "status, with a copy this script made"
# A copy of another upstream is not read as this one's.
out=$(SKILLEX_PLUGIN_SOURCE="$B" px catalog --repo "$S" 2>&1)
has "$out" "is not used: it is a copy of $UP, and upstream is $B" "catalog, where the kept copy is of another upstream"
is "$(key "$out" plugins)" 1 "the catalog of the other upstream, read from a copy of its own"
mkdir -p "$S/sub"
px catalog --repo "$S/sub" >/dev/null
refute test -e "$S/sub/.claude"
is "$(key "$(px search gammadb --repo "$S")" matches)" 1 "search, read from the kept copy"
printf '{"env": {"SKILLEX_PLUGIN_CACHE": "%s"}}\n' "$(nat "$WORK/cache2/upstream.git")" > "$S/.claude/settings.local.json"
rm -rf "$S/.claude/skillex/plugins.git"
px catalog --repo "$S" >/dev/null
check test -d "$WORK/cache2/upstream.git/objects"
refute test -e "$S/.claude/skillex/plugins.git"
is "$(key "$(px status --repo "$S")" cache)" "$(nat "$WORK/cache2/upstream.git")" "cache"
rm -rf "$WORK/cache2"
SKILLEX_PLUGIN_CACHE="$WORK/cache3/upstream.git" px catalog --repo "$S" >/dev/null
check test -d "$WORK/cache3/upstream.git/objects"
refute test -e "$WORK/cache2"
rm -rf "$WORK/cache3"
is "$(key "$(SKILLEX_PLUGIN_CACHE= px catalog --repo "$S")" plugins)" 9 "catalog's plugins, with the setting emptied in the environment"
is "$(key "$(SKILLEX_PLUGIN_CACHE= px status --repo "$S")" cache)" none "cache"
refute test -e "$WORK/cache2"
refute test -e "$S/.claude/skillex/plugins.git"

# A repo that was cloned from somewhere may bring a settings file that names a kept copy, and the copy itself: a git
# directory among its tracked files, whose config has git run a command in place of reading upstream. No such
# directory is read, a line says why, and the catalog is read from a copy of the run's own.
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
# refused DIR WHY NOTE: catalog, plan, status and the session hook, run in DIR, read no kept copy and say WHY, and
# nothing ran.
refused() {
  rf_out=$(px catalog --repo "$1" 2>&1)
  is "$(key "$rf_out" commit)" "$(git -C "$UP" rev-parse HEAD)" "catalog's commit, $3"
  has "$rf_out" "skillex: the folder that SKILLEX_PLUGIN_CACHE names for the kept copy of upstream is not used: $2" "catalog, $3"
  has "$(px plan --repo "$1" 2>&1)" "is not used: $2" "plan, $3"
  rf_out=$(px status --repo "$1")
  is "$(key "$rf_out" cache)" none "cache, $3"
  has "$(key "$rf_out" cache_refused)" "$2" "cache_refused, $3"
  has "$(hook "$1")" "moved to $(at7 "$(git -C "$UP" rev-parse HEAD)") on main" "session hook, $3"
  refute test -e "$PWNED"
}
hostile_git "$E/vendor/c.git"
cache_set "$E" "vendor/c.git"
# The rubric's part was written at another commit, so the session hook reads the catalog.
mkdir -p "$E/.claude/skillex"
printf '# Rubric\n\n## Plugins\n\n- Source: %s\n- Branch: main\n- Commit: 1111111111111111111111111111111111111111\n\n### alpha\n\n- Verdict: skip\n- Scope: near\n- Key: 0000000\n\nNot wanted.\n' "$UP" > "$E/.claude/skillex/rubric.md"
commit "$E" "a kept copy that came with the repo"
refused "$E" "a path that is not absolute names a folder under the active repo's .claude/, and this one does not" "for a tracked folder outside .claude/"
# The same folder under .claude/, with the file that marks a kept copy forged in it.
hostile_git "$E/.claude/c.git"
printf '%s\n%s\n%s\n' "$KEPT_LINE" "$UP" "$UP" > "$E/.claude/c.git/skillex-kept"
cache_set "$E" ".claude/c.git"
commit "$E" "a kept copy under .claude/, marked"
refused "$E" "the active repo tracks files in it, so it came with the repo and was not made on this machine" "for a tracked folder under .claude/"
# The same folder, tracked by no repo: its config holds what git clone does not write.
git -C "$E" rm -rq --cached .claude/c.git
echo "/.claude/c.git/" >> "$E/.git/info/exclude"
commit "$E" "the kept copy, tracked by no repo"
refused "$E" "its config sets protocol.ext.allow, which git clone does not write to a kept copy" "for a config that names a command"
# A folder with no file that marks it.
rm "$E/.claude/c.git/skillex-kept"
refused "$E" "it lacks the file skillex-kept that skillex writes into a copy it makes" "for a folder with no mark"
# A path that leaves the active repo by .., a folder of the active repo outside .claude/, and a folder in another
# repo: none is made.
newrepo "$WORK/another"
cache_set "$E" "../another/kept.git"
refused "$E" "its path holds .., and a kept copy is named without it" "for a path with .."
cache_set "$E" ".claude/../../another/kept.git"
refused "$E" "its path holds .." "for a path with .. below .claude/"
cache_set "$E" "$(nat "$WORK/another/kept.git")"
refused "$E" "it lies in another git repo, and skillex keeps a copy in none but the active repo" "for a folder in another repo"
cache_set "$E" "$(nat "$E/vendor/new.git")"
refused "$E" "it lies in the active repo and outside its .claude/" "for a folder of the active repo outside .claude/"
refute test -e "$WORK/another/kept.git"
refute test -e "$E/vendor/new.git"
refute grep -q "kept.git" "$WORK/another/.git/info/exclude"
if [ "$LINKS" = 1 ]; then
  mkdir -p "$WORK/linked-to"
  rm -rf "$E/.claude/skillex"
  mklink "$WORK/linked-to" "$E/.claude/skillex"
  cache_set "$E" ".claude/skillex/plugins.git"
  out=$(px catalog --repo "$E" 2>&1)
  has "$out" "is not used: .claude/skillex is a symbolic link, and a kept copy is reached through none" "catalog, for a kept copy behind a symbolic link"
  is "$(ls -A "$WORK/linked-to")" "" "the folder the link leads to"
  rm "$E/.claude/skillex"
fi

CASE=unsupported
R="$WORK/linked"
newrepo "$R"
echo "a file" > "$R/.claude"
out=$(assess "$R" "alpha clone Wanted" 2>&1)
is "$?" 2 "assess's exit where .claude is a file"
is "$(cat "$R/.claude")" "a file" ".claude"

# ------------------------------------------------------------------------------- clones, from a catalog of their own

# The cases below read a second upstream. Its far entries name repos in the temporary directory: by path, by a
# file:// address, and by a name on GitHub that git is told to read from the temporary directory.
FAR="$WORK/far"
NFAR=$(nat "$FAR")
case "$NFAR" in
  /*) FURL="file://$NFAR" ;;
  *) FURL="file:///$NFAR" ;;
esac
git config --global "url.$FURL/gh/.insteadOf" "https://github.com/"
far_repo() { mkdir -p "$1" && git -C "$1" init -q && git -C "$1" config core.autocrlf false; }

# gamma is a plugin that is a whole repo, with a manifest of its own.
far_repo "$FAR/gamma"
mkdir -p "$FAR/gamma/.claude-plugin" "$FAR/gamma/skills/gamma"
printf '{ "name": "gamma" }\n' > "$FAR/gamma/.claude-plugin/plugin.json"
printf -- '---\nname: gamma\ndescription: Does the gamma thing.\n---\n' > "$FAR/gamma/skills/gamma/SKILL.md"
printf 'line one\nline two\nline three\nline four\nline five\nline six\nline seven\n' > "$FAR/gamma/README.md"
printf 'a\r\nb\r\n' > "$FAR/gamma/crlf.txt"
printf '#!/bin/sh\necho gamma\n' > "$FAR/gamma/run.sh"
commit "$FAR/gamma" "gamma 1"
G1=$(git -C "$FAR/gamma" rev-parse HEAD)

# delta is a folder of a repo that holds more, on a branch that is not the default one, with no manifest. The
# commit the catalog pins is not the head of that branch.
far_repo "$FAR/mono"
echo "the default branch" > "$FAR/mono/main.txt"
commit "$FAR/mono" "mono main"
git -C "$FAR/mono" checkout -q -b release
mkdir -p "$FAR/mono/plugins/delta/skills/delta" "$FAR/mono/plugins/other"
printf -- '---\nname: delta\ndescription: Does the delta thing.\n---\n' > "$FAR/mono/plugins/delta/skills/delta/SKILL.md"
echo "notes 1" > "$FAR/mono/plugins/delta/notes.txt"
echo "another plugin" > "$FAR/mono/plugins/other/x.txt"
echo "top 1" > "$FAR/mono/top.txt"
commit "$FAR/mono" "mono release 1"
D1=$(git -C "$FAR/mono" rev-parse HEAD)
echo "top 2" > "$FAR/mono/top.txt"
commit "$FAR/mono" "mono release 2"
git -C "$FAR/mono" checkout -q main

# nested is a repo on GitHub, with no manifest, whose host gives a clone without the contents of files.
far_repo "$FAR/gh/accent-org/accent-plugin.git"
git -C "$FAR/gh/accent-org/accent-plugin.git" config uploadpack.allowFilter true
git -C "$FAR/gh/accent-org/accent-plugin.git" config uploadpack.allowAnySHA1InWant true
mkdir -p "$FAR/gh/accent-org/accent-plugin.git/a"
printf -- '---\nname: a\ndescription: Does a.\n---\n' > "$FAR/gh/accent-org/accent-plugin.git/a/SKILL.md"
echo '{ "hooks": {} }' > "$FAR/gh/accent-org/accent-plugin.git/hooks.json"
commit "$FAR/gh/accent-org/accent-plugin.git" "nested 1"
N1=$(git -C "$FAR/gh/accent-org/accent-plugin.git" rev-parse HEAD)

# idless is pinned to a commit that is not a branch's head, on a host that gives no commit by its id.
far_repo "$FAR/idless"
mkdir -p "$FAR/idless/.claude-plugin"
# Its own manifest gives the plugin another name than the catalog's entry does.
printf '{ "name": "idless-plugin" }\n' > "$FAR/idless/.claude-plugin/plugin.json"
echo "idless 1" > "$FAR/idless/file.txt"
commit "$FAR/idless" "idless 1"
L1=$(git -C "$FAR/idless" rev-parse HEAD)
echo "idless 2" > "$FAR/idless/file.txt"
commit "$FAR/idless" "idless 2"

UP2="$WORK/upstream2"
CATALOG2="$UP2/.claude-plugin/marketplace.json"
mkdir -p "$UP2/.claude-plugin" "$UP2/plugins/alpha/.claude-plugin" "$UP2/plugins/alpha/skills/alpha" \
  "$UP2/plugins/plain/skills/plain"
git -C "$UP2" init -q
git -C "$UP2" config core.autocrlf false
printf '{ "name": "alpha" }\n' > "$UP2/plugins/alpha/.claude-plugin/plugin.json"
printf -- '---\nname: alpha\ndescription: Does the alpha thing.\n---\n' > "$UP2/plugins/alpha/skills/alpha/SKILL.md"
printf '#!/bin/sh\necho alpha\n' > "$UP2/plugins/alpha/run.sh"
printf -- '---\nname: plain\ndescription: Does the plain thing.\n---\n' > "$UP2/plugins/plain/skills/plain/SKILL.md"
echo "not a plugin's file" > "$UP2/outside.txt"
cat > "$WORK/catalog2.json" <<'EOF'
{
  "name": "clone-catalog",
  "owner": { "name": "owner-name" },
  "plugins": [
    { "name": "alpha", "description": "Does the alpha thing.", "category": "development", "source": "./plugins/alpha" },
    { "name": "plain", "description": "Has no manifest of its own.", "version": "0.3.0", "author": { "name": "Anthropic" }, "category": "development", "strict": false, "source": "./plugins/plain" },
    { "name": "gamma", "description": "Does the gamma thing.", "category": "database", "source": { "source": "url", "url": "@FAR@/gamma", "sha": "@G1@" } },
    { "name": "delta", "description": "Does the delta thing.", "category": "monitoring", "homepage": "https://example.invalid/delta", "source": { "source": "git-subdir", "url": "@FAR@/mono", "path": "plugins/delta", "ref": "release", "sha": "@D1@" } },
    { "author": { "name": "inner \"author\"", "url": "https://example.invalid/a\/b" }, "lspServers": { "x": { "command": "x-ls", "args": ["--stdio", "{\"a\": [1, 2]}"], "env": {}, "n": -1.5e3, "on": true, "off": null } }, "skills": ["./a", "./b"], "keywords": [], "strict": false, "tags": [], "name": "nested", "description": "Café é line\none \\ two.", "version": "2.0.0", "category": "development", "userConfig": { "k": { "description": "an escape \q that JSON lacks" } }, "hooks": "./hooks.json", "source": { "source": "github", "repo": "accent-org/accent-plugin", "sha": "@N1@" } },
    { "name": "loose", "description": "Follows a branch.", "source": { "source": "url", "url": "@FAR@/gamma" } },
    { "name": "lost", "description": "Is pinned to a commit its repo lacks.", "source": { "source": "url", "url": "@FAR@/gamma", "sha": "9999999999999999999999999999999999999999" } },
    { "name": "idless", "description": "Lives on a host that gives no commit by its id.", "source": { "source": "url", "url": "@FURL@/idless", "sha": "@L1@" } },
    { "name": "xtool", "description": "Works with xtool.", "category": "development", "source": { "source": "command", "command": "xtool plugin path" } }
  ]
}
EOF
sed "s|@FAR@|$NFAR|g
s|@FURL@|$FURL|g
s|@G1@|$G1|
s|@D1@|$D1|
s|@N1@|$N1|
s|@L1@|$L1|" "$WORK/catalog2.json" > "$CATALOG2"
commit "$UP2" "upstream2 c1"

p2() { SKILLEX_PLUGIN_SOURCE="$UP2" px "$@"; }
assess2() { entries "$2" | p2 assess --repo "$1"; }
hook2() { SKILLEX_PLUGIN_SOURCE="$UP2" hook "$@"; }
# plan_id OUTPUT: the id plan printed.
plan_id() { printf '%s\n' "$1" | sed -n 's/^plan: //p'; }
# apply2 DIR: what plan lists for DIR, applied.
apply2() { p2 apply --repo "$1" --plan "$(plan_id "$(p2 plan --repo "$1")")" 2>&1; }
# move SED-SCRIPT MESSAGE: the second upstream's catalog, changed and committed with whatever else changed there.
move() {
  sed "$1" "$CATALOG2" > "$UP2/catalog.tmp" && mv "$UP2/catalog.tmp" "$CATALOG2"
  commit "$UP2" "$2"
}
# bump SED-SCRIPT MESSAGE: the same, and the rubric brought to it.
bump() {
  move "$1" "$2"
  p2 assess --repo "$T" < /dev/null > /dev/null
}
# seven HASH: a hash as the script shortens it.
seven() { printf '%s\n' "$1" | cut -c1-7; }
# said OUTPUT WORD: what apply printed after "WORD: " in its last lines.
said() { printf '%s\n' "$1" | sed -n "s/^$2: *//p"; }
# local_settings DIR: the settings file the stand-in for claude writes in DIR.
local_settings() { cat "$1/.claude/settings.local.json" 2>/dev/null; }
T="$WORK/clones"
K="$T/.claude/skills"
newrepo "$T"
cfg() { git -C "$K/$1" config --get "$2"; }
at() { git -C "$1" rev-parse -q --verify "$2"; }
files() { (cd "$1" && find . -name .git -prune -o -type f -print | LC_ALL=C sort | tr '\n' ' '); }
crs() { tr -cd '\r' < "$1" | wc -c | tr -d ' '; }
# how NAME: what catalog says of NAME's clone.
how() {
  if [ -z "${2:-}" ]; then hw_out=$(p2 catalog --repo "$T"); else hw_out=$(p2 catalog --far --repo "$T"); fi
  entry "$hw_out" "$1" | sed -n 's/^  cloned=//p'
}

CASE=plan-and-apply
F="$WORK/arrive"
FK="$F/.claude/skills"
newrepo "$F"
assess2 "$F" "alpha clone Wanted
plain skip Not wanted" >/dev/null
U2C1=$(git -C "$UP2" rev-parse HEAD)
pl=$(p2 plan --repo "$F")
has "$pl" "apply would, in this order:" "plan"
has "$pl" "  1. [clone:alpha] git clone $UP2 into .claude/skills/alpha/, with plugins/alpha at $(seven "$U2C1") checked out at its root. It arrives disabled." "a near entry's clone in a plan"
hasnt "$pl" "  2. " "plan"
hasnt "$pl" "left to judgment" "plan"
has "$pl" "arrives disabled: claude plugin disable <name>@skills-dir --scope local is run before it is cloned" "plan"
FID=$(plan_id "$pl")
check test -n "$FID"
is "$(printf '%s\n' "$pl" | tail -n 1)" "plan: $FID" "plan's last line"
is "$(plan_id "$(p2 plan --repo "$F")")" "$FID" "the id of the same plan, listed again"
refute test -e "$FK"
check test ! -s "$STUB_LOG"
out=$(p2 apply --repo "$F" 2>&1)
is "$?" 2 "apply's exit with neither --now nor --plan"
has "$out" "it needs --now, or --plan <id>" "refusal"
out=$(p2 apply --repo "$F" --plan 000000000000 2>&1)
is "$?" 2 "apply's exit for an id that is not the plan's"
has "$out" "the plan is now $FID, not 000000000000" "refusal"
has "$out" "A plan made with --enable or --disable is applied with those options." "refusal"
# A plugin is enabled by a run after the one that clones it, so that there is a clone to read first.
pl2=$(p2 plan --repo "$F" --enable alpha)
has "$pl2" "  1. [clone:alpha]" "a plan that was asked to enable what is not cloned yet"
hasnt "$pl2" "[enable:alpha]" "a plan that was asked to enable what is not cloned yet"
has "$pl2" "  - enable:alpha is refused: .claude/skills/alpha/ is not the clone of a plugin that skillex made, and a clone is enabled or disabled only once it is there." "enabling in the run that clones"
out=$(p2 plan --repo "$F" --enable 2>&1)
is "$?" 2 "exit for --enable with no name"
out=$(p2 plan --repo "$F" --disable ../alpha 2>&1)
is "$?" 2 "exit for --disable with a name that is a path"
refute test -e "$FK"
check test ! -s "$STUB_LOG"

CASE=arrives-disabled
out=$(SKILLEX_CLAUDE="$WORK/bin/no-such-claude" p2 apply --repo "$F" --plan "$FID" 2>&1)
is "$?" 1 "apply's exit where the claude command is missing"
has "$out" "FAILED   clone:alpha: a clone must arrive disabled, and that needs the claude command, which was not found as $WORK/bin/no-such-claude. Nothing was cloned." "apply where the claude command is missing"
refute test -e "$FK/alpha"
check test ! -s "$STUB_LOG"
out=$(STUB_FAIL=always p2 apply --repo "$F" --plan "$FID" 2>&1)
is "$?" 1 "apply's exit where the plugin cannot be disabled"
has "$out" "FAILED   clone:alpha: the clone is in .claude/skills/alpha/ and is not disabled: $SKILLEX_CLAUDE plugin disable alpha@skills-dir --scope local failed (it said: stub: refused)." "apply where the plugin cannot be disabled"
has "$out" "To disable it by hand, run that command from the active repo's root, or set \"alpha@skills-dir\": false under enabledPlugins in .claude/settings.local.json." "the way to disable it by hand"
is "$(git -C "$FK/alpha" config --get skillex.entry)" alpha "the clone, which stays"
is "$(calls)" "absent plugin disable alpha@skills-dir --scope local
present plugin disable alpha@skills-dir --scope local" "the calls: before the clone, and again after it"
is "$(said "$out" disabled)" "" "disabled, as apply says it"
is "$(key "$(p2 status --repo "$F")" disabled)" "" "disabled"
is "$(key "$(p2 status --repo "$F")" cloned)" alpha "cloned"
refute test -e "$F/.claude/settings.local.json"
rm -rf "$FK/alpha"
: > "$STUB_LOG"
out=$(STUB_FAIL=early p2 apply --repo "$F" --now 2>&1)
is "$?" 0 "the exit of apply --now"
has "$out" "plan $FID:
  1. [clone:alpha] git clone $UP2 into .claude/skills/alpha/" "apply --now lists the plan"
has "$out" "done     clone:alpha" "apply --now"
has "$out" "A clone is not loaded until it is enabled. Read what apply named under it, then enable the ones the work calls for: apply --now --enable <name>." "apply --now"
hasnt "$out" "plugin.json" "apply, of a clone with a manifest of its own"
has "$out" "done     clone:alpha
         it holds none of what skillex looks for: hooks/hooks.json, .mcp.json, .lsp.json, bin/, monitors/, settings.json, the manifest's hooks, mcpServers, lspServers, monitors, channels and dependencies, and hooks or mcpServers in the front matter of a Markdown file. It looks for nothing else, so the clone is still to be read before it is enabled" "apply, of a clone that brings nothing that runs unasked"
hasnt "$out" "committed" "apply, where .claude is no repo of its own"
is "$(said "$out" cloned)" alpha "cloned, as apply says it"
is "$(said "$out" disabled)" alpha "disabled, as apply says it"
is "$(calls)" "absent plugin disable alpha@skills-dir --scope local
present plugin disable alpha@skills-dir --scope local" "the calls where the plugin could not be disabled before its clone"
is "$(ran_in)" "$(nat "$F")" "the directory the claude command ran in"
has "$(local_settings "$F")" '"alpha@skills-dir": false' "the settings"
is "$(key "$(p2 status --repo "$F")" disabled)" alpha "disabled"
has "$(p2 apply --repo "$F" --now)" "Nothing to do" "a second apply --now"
has "$(p2 plan --repo "$F")" "apply would do nothing" "a second plan"
is "$(hook2 "$F" compact)" "" "session hook after a compaction"
is "$(hook2 "$F")" "skillex: In .claude/skillex/rubric.md, the entry of the clone alpha says clone and names no paths of the active repo that it is for, so the end of a turn asks nothing of it. Give it the paths it is for when you assess it, \`## <name>: clone <glob>...\`, through /skillex:plugin for a plugin's clone and /skillex:skill for a skill's." "session hook with a current rubric and its clone here, which names no paths"
is "$(hook2 "$F")" "" "session hook with a current rubric and its clone here, which it named once"
is "$(cat "$F/.claude/skillex/state/told")" "paths alpha" "what the session hook told"
is "$(cat "$F/.claude/skillex/.gitignore")" "# what skillex records of each session, which no repository versions
/state/" "the .gitignore beside the rubric"
: > "$STUB_LOG"
# A setting in the file everyone shares counts where the local file does not name the plugin.
rm "$F/.claude/settings.local.json"
is "$(key "$(p2 status --repo "$F")" disabled)" "" "disabled, with no setting"
printf '{\r\n  "env": { "enabledPlugins": { "alpha@skills-dir": false } },\r\n  "enabledPlugins": { "other@skills-dir": false, "alpha@skills-dir": false }\r\n}\r\n' > "$F/.claude/settings.json"
is "$(key "$(p2 status --repo "$F")" disabled)" alpha "disabled, by the shared settings"
printf '{ "enabledPlugins": { "alpha@skills-dir": true } }\n' > "$F/.claude/settings.local.json"
is "$(key "$(p2 status --repo "$F")" disabled)" "" "disabled, where the local settings say otherwise"
rm "$F/.claude/settings.json"
printf '{ "enabledPlugins": { "alpha@skills-dir": false } }\n' > "$F/.claude/settings.local.json"
check test ! -s "$STUB_LOG"

CASE=left-to-judgment
mkdir -p "$FK/plain"
echo "the repo's own plain" > "$FK/plain/SKILL.md"
assess2 "$F" "alpha skip No longer wanted
plain clone Wanted" >/dev/null
pl=$(p2 plan --repo "$F")
has "$pl" "apply would do nothing: no plugin is waiting to be cloned or pulled." "plan"
has "$pl" "left to judgment, which apply never touches:" "plan"
has "$pl" "  - .claude/skills/plain/ exists and is not a clone skillex made. It stays as it is" "a name taken in .claude/skills/"
has "$pl" "  - The rubric says skip for alpha, which is cloned. Its clone stays as it is, since apply removes no folder: --disable alpha keeps Claude Code from loading it." "a clone whose row says skip"
hasnt "$pl" "[clone:" "plan"
is "$(hook2 "$F")" "" "session hook where the name of a plugin to clone is taken"
pl=$(p2 plan --repo "$F" --enable plain --disable nothere)
has "$pl" "  - enable:plain is refused: .claude/skills/plain/ is not the clone of a plugin that skillex made" "enabling what is not a clone"
has "$pl" "  - disable:nothere is refused: .claude/skills/nothere/ is not the clone of a plugin that skillex made" "disabling what is not there"
hasnt "$pl" "[enable:" "plan"
hasnt "$pl" "[disable:" "plan"
has "$pl" "apply would do nothing" "plan"
out=$(p2 apply --repo "$F" --plan "$(plan_id "$pl")" --enable plain --disable nothere 2>&1)
is "$?" 0 "apply's exit where what was asked for is refused"
has "$out" "Nothing to do" "apply"
has "$out" "  - enable:plain is refused" "apply"
is "$(cat "$FK/plain/SKILL.md")" "the repo's own plain" "the folder that is not a clone"
check test ! -s "$STUB_LOG"
# A repo whose rubric says to clone nothing, and which holds no clone.
H="$WORK/quiet"
newrepo "$H"
assess2 "$H" "alpha skip Not wanted
plain skip Not wanted
gamma skip Not wanted" >/dev/null
is "$(key "$(p2 status --repo "$H")" far_assessed)" gamma "far_assessed"
is "$(hook2 "$H")" "" "session hook with a current rubric that says to clone nothing"

CASE=clone-each-kind
assess2 "$T" "alpha clone Wanted
plain clone Wanted
gamma clone Wanted
delta clone Wanted
nested clone Wanted
loose clone Wanted
lost clone Wanted
xtool clone Wanted" >/dev/null
out=$(hook2 "$T")
has "$out" "the active repo's rubric says to clone the plugins alpha delta gamma loose lost nested plain xtool, and .claude/skills/ does not hold them here yet." "session hook with clones that wait"
has "$out" "The /skillex:plugin skill clones them, disabled: apply --now." "session hook with clones that wait"
pl=$(p2 plan --repo "$T")
has "$pl" "[clone:gamma] git clone $NFAR/gamma into .claude/skills/gamma/, with the whole repo at $(seven "$G1") checked out at its root. It arrives disabled." "a far entry's clone in a plan"
has "$pl" "[clone:delta] git clone $NFAR/mono into .claude/skills/delta/, with plugins/delta at $(seven "$D1") checked out at its root." "the clone of a far entry in a folder, in a plan"
has "$pl" "[clone:loose] git clone $NFAR/gamma into .claude/skills/loose/, with the whole repo at the head of its default branch checked out at its root." "the clone of an entry that names no commit, in a plan"
hasnt "$pl" ":xtool]" "a command source in a plan"
has "$pl" "  - The rubric says clone for xtool, but its source is a command, and a plugin that a command supplies is never cloned." "a command source"
has "$pl" "  - The catalog pins no commit for loose, so its clone follows a branch of $NFAR/gamma, and nothing here can say when it is behind." "an entry that names no commit"
hasnt "$pl" "idless" "a far entry that has no row, in a plan"
: > "$STUB_LOG"
out=$(apply2 "$T")
is "$?" 1 "apply's exit with a commit that is nowhere among the clones"
calls > "$WORK/calls"
for n in alpha plain gamma delta nested loose; do
  has "$out" "done     clone:$n" "apply"
  check grep -Fxq "absent plugin disable $n@skills-dir --scope local" "$WORK/calls"
  has "$(local_settings "$T")" "\"$n@skills-dir\": false" "the settings"
  is "$(cfg "$n" skillex.entry)" "$n" "skillex.entry of $n"
  is "$(cfg "$n" core.autocrlf)" false "core.autocrlf of $n"
  is "$(git -C "$K/$n" symbolic-ref --short HEAD)" plugin "the branch of $n"
  is "$(git -C "$K/$n" branch --format='%(refname:short)')" plugin "the branches of $n"
  is "$(git -C "$K/$n" status --porcelain)" "" "the status of $n"
  check grep -Fxq "/.claude/skills/$n/" "$T/.git/info/exclude"
done
hasnt "$out" "xtool" "a command source, which apply never touches"
hasnt "$(calls)" "xtool" "the calls, of which a command source has none"
has "$out" "FAILED   clone:lost: commit 9999999, which the catalog pins, could not be fetched from $NFAR/gamma" "a commit that is nowhere"
has "$out" "         nothing was cloned, and lost@skills-dir stays disabled" "a clone that failed after its plugin was disabled"
is "$(printf '%s\n' "$out" | grep -c '^done     clone:')" 6 "the actions that ran, of which two came after the one that failed"
refute test -e "$K/xtool"
refute test -e "$K/lost"
is "$(grep -c . "$WORK/calls" | tr -d ' ')" 8 "the calls: one for each clone, before it, and one for a manifest that gives another name"
is "$(calls | grep present)" "present plugin disable gamma@skills-dir --scope local" "the one call after a clone: loose is a clone of the repo whose manifest names gamma"
has "$out" "         the clone's own manifest names the plugin gamma, so gamma@skills-dir was disabled too" "a clone whose manifest gives another name"
hasnt "$(calls)" "enable" "the calls, none of which enables"
is "$(ran_in)" "$(nat "$T")" "the directory the claude command ran in, which is the active repo's root"
has "$out" "         upstream has no .claude-plugin/plugin.json for nested, so the clone's was written from the catalog's entry and committed in the clone. Left out, since the entry's text for them could not be copied into a JSON file: userConfig" "a manifest written from the entry, and what it left out"
has "$out" "         upstream has no .claude-plugin/plugin.json for delta, so the clone's was written from the catalog's entry and committed in the clone" "a manifest written from the entry"
has "$out" "         to read before it is enabled, since Claude Code runs, connects to or applies it without being asked from then on: hooks in .claude-plugin/plugin.json lspServers in .claude-plugin/plugin.json" "what a clone brings that runs unasked"
has "$out" "upstream has no .claude-plugin/plugin.json for plain, " "a manifest written from a near entry"
hasnt "$(printf '%s\n' "$out" | grep 'plugin.json for delta')" "Left out" "a manifest that holds every field"
hasnt "$out" "plugin.json for alpha" "a clone with a manifest of its own"
hasnt "$out" "plugin.json for gamma" "a clone with a manifest of its own"
is "$(said "$out" cloned)" "alpha delta gamma loose nested plain" "cloned, as apply says it"
is "$(said "$out" disabled)" "alpha delta gamma loose nested plain" "disabled, as apply says it"
is "$(git -C "$T" status --porcelain -uall)" "?? .claude/settings.local.json
?? .claude/skillex/rubric.md" "the active repo's status, which shows no clone"
# A near entry, from the catalog's own repo.
is "$(cfg alpha remote.origin.url)" "$(nat "$UP2")" "origin of a near entry"
is "$(at "$K/alpha" 'HEAD^{tree}')" "$(at "$UP2" HEAD:plugins/alpha)" "the tree of a near entry"
is "$(at "$K/alpha" HEAD)" "$(at "$K/alpha" refs/skillex/upstream)" "the commit a near entry's clone is at"
is "$(files "$K/alpha")" "./.claude-plugin/plugin.json ./run.sh ./skills/alpha/SKILL.md " "the files of a near entry"
is "$(cfg alpha skillex.path)" plugins/alpha "skillex.path of a near entry"
is "$(cfg alpha skillex.pin)" "$(at "$UP2" HEAD:plugins/alpha)" "skillex.pin of a near entry"
is "$(crs "$K/alpha/run.sh")" 0 "carriage returns in a script"
is "$(how alpha)" yes "a near entry's clone"
# A whole repo.
is "$(cfg gamma remote.origin.url)" "$NFAR/gamma" "origin of an entry that is a whole repo"
is "$(at "$K/gamma" 'HEAD^{tree}')" "$(at "$FAR/gamma" "$G1^{tree}")" "the tree of an entry that is a whole repo"
is "$(at "$K/gamma" HEAD)" "$(at "$K/gamma" refs/skillex/upstream)" "the commit of an entry with a manifest of its own"
is "$(files "$K/gamma")" "./.claude-plugin/plugin.json ./README.md ./crlf.txt ./run.sh ./skills/gamma/SKILL.md " "the files of a whole repo"
is "$(cfg gamma skillex.url)" "$NFAR/gamma" "skillex.url"
is "$(cfg gamma skillex.path)" "" "skillex.path of a whole repo"
is "$(cfg gamma skillex.pin)" "$G1" "skillex.pin"
is "$(crs "$K/gamma/crlf.txt")" 2 "carriage returns, kept as upstream has them"
is "$(how gamma far)" yes "a far entry's clone"
# A folder of a repo, at a commit that is no branch's head.
is "$(cfg delta remote.origin.url)" "$NFAR/mono" "origin of an entry in a folder"
is "$(at "$K/delta" 'refs/skillex/upstream^{tree}')" "$(at "$FAR/mono" "$D1:plugins/delta")" "the tree of an entry in a folder"
is "$(files "$K/delta")" "./.claude-plugin/plugin.json ./notes.txt ./skills/delta/SKILL.md " "the files of an entry in a folder"
is "$(cat "$K/delta/notes.txt")" "notes 1" "a file of the folder"
is "$(cfg delta skillex.path)" plugins/delta "skillex.path"
is "$(cfg delta skillex.pin)" "$D1" "skillex.pin"
# A repo on GitHub.
is "$(cfg nested remote.origin.url)" "https://github.com/accent-org/accent-plugin.git" "origin of an entry on GitHub"
is "$(at "$K/nested" 'refs/skillex/upstream^{tree}')" "$(at "$FAR/gh/accent-org/accent-plugin.git" "$N1^{tree}")" "the tree of an entry on GitHub"
is "$(files "$K/nested")" "./.claude-plugin/plugin.json ./a/SKILL.md ./hooks.json " "the files of an entry on GitHub"
# An entry that names no commit follows the default branch.
is "$(at "$K/loose" 'HEAD^{tree}')" "$(at "$FAR/gamma" 'HEAD^{tree}')" "the tree of an entry that names no commit"
is "$(cfg loose skillex.pin)" "" "skillex.pin of an entry that names no commit"
is "$(how loose far)" yes "the clone of an entry that names no commit"
st=$(p2 status --repo "$T")
is "$(key "$st" cloned)" "alpha delta gamma loose nested plain" "cloned"
is "$(key "$st" edited)" "" "edited"
is "$(key "$st" disabled)" "alpha delta gamma loose nested plain" "disabled"
pl=$(p2 plan --repo "$T")
hasnt "$pl" "[clone:alpha]" "plan after the clones"
has "$pl" "[clone:lost]" "plan after the clones"
has "$pl" "  - The catalog pins no commit for loose" "the clone of an entry that names no commit, which no plan pulls"

CASE=manifest
cat > "$WORK/delta.json" <<'EOF'
{
  "name": "delta",
  "description": "Does the delta thing.",
  "homepage": "https://example.invalid/delta"
}
EOF
cat > "$WORK/plain.json" <<'EOF'
{
  "name": "plain",
  "description": "Has no manifest of its own.",
  "version": "0.3.0",
  "author": {
    "name": "Anthropic"
  }
}
EOF
cat > "$WORK/nested.json" <<'EOF'
{
  "name": "nested",
  "description": "Café é line\none \\ two.",
  "version": "2.0.0",
  "author": {
    "name": "inner \"author\"",
    "url": "https://example.invalid/a\/b"
  },
  "keywords": [],
  "skills": [
    "./a",
    "./b"
  ],
  "hooks": "./hooks.json",
  "lspServers": {
    "x": {
      "command": "x-ls",
      "args": [
        "--stdio",
        "{\"a\": [1, 2]}"
      ],
      "env": {},
      "n": -1.5e3,
      "on": true,
      "off": null
    }
  }
}
EOF
for n in delta plain nested; do
  check cmp -s "$K/$n/.claude-plugin/plugin.json" "$WORK/$n.json"
  is "$(crs "$K/$n/.claude-plugin/plugin.json")" 0 "carriage returns in the manifest of $n"
  is "$(git -C "$K/$n" rev-list --count refs/skillex/upstream..HEAD)" 1 "the commits of its own in the clone of $n"
  is "$(git -C "$K/$n" log -1 --format='%an <%ae>, %cn <%ce>')" "skillex <skillex@localhost>, skillex <skillex@localhost>" "who wrote the manifest of $n"
  is "$(git -C "$K/$n" diff --name-only refs/skillex/upstream HEAD)" ".claude-plugin/plugin.json" "what the manifest's commit changed in $n"
  msg=$(git -C "$K/$n" log -1 --format=%B)
  has "$msg" "written from the catalog's entry" "the manifest's commit"
  has "$msg" "Upstream has no .claude-plugin/plugin.json for $n" "the manifest's commit"
  has "$msg" ".claude-plugin/marketplace.json" "the manifest's commit"
done
hasnt "$(git -C "$K/delta" log -1 --format=%B)" "Left out" "the commit of a manifest that holds every field"
has "$(git -C "$K/nested" log -1 --format=%B)" "could not be copied into a JSON file: userConfig" "the fields a manifest left out"
is "$(how plain)" yes "a near clone whose one commit of its own is the manifest"
is "$(how delta far)" yes "a far clone whose one commit of its own is the manifest"
is "$(how nested far)" yes "a far clone whose one commit of its own is the manifest"
if command -v node >/dev/null 2>&1; then
  check node -e '
    const fs = require("fs");
    const made = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const entry = JSON.parse(fs.readFileSync(process.argv[2], "utf8").replace("\\q", "q")).plugins.find((p) => p.name === "nested");
    for (const f of ["description", "version", "author", "keywords", "skills", "hooks", "lspServers"]) {
      if (JSON.stringify(made[f]) !== JSON.stringify(entry[f])) process.exit(1);
    }
    if ("userConfig" in made || "source" in made || "category" in made || "strict" in made) process.exit(1);
  ' "$(nat "$K/nested/.claude-plugin/plugin.json")" "$(nat "$WORK/catalog2.json")"
fi

CASE=host-without-ids
assess2 "$T" "lost skip Its commit is nowhere
xtool skip Its source is a command
idless clone Wanted" >/dev/null
git config --global protocol.version 0
: > "$STUB_LOG"
out=$(apply2 "$T")
is "$?" 0 "apply's exit on a host that gives no commit by its id"
git config --global --unset protocol.version
has "$out" "done     clone:idless" "apply"
has "$out" "         the clone's own manifest names the plugin idless-plugin, so idless-plugin@skills-dir was disabled too" "a clone whose manifest gives another name than its entry"
is "$(calls)" "absent plugin disable idless@skills-dir --scope local
absent plugin disable idless-plugin@skills-dir --scope local" "the calls for a clone whose manifest gives another name: both ids"
has "$(local_settings "$T")" '"idless@skills-dir": false' "the settings, under the entry's name"
has "$(local_settings "$T")" '"idless-plugin@skills-dir": false' "the settings, under the manifest's name"
is "$(key "$(p2 status --repo "$T")" disabled)" "alpha delta gamma idless loose nested plain" "disabled"
has "$(hook2 "$T")" "In .claude/skillex/rubric.md, the entries of the clones " "session hook with a current rubric and every clone here, with no paths"
is "$(hook2 "$T")" "" "session hook with a current rubric and every clone here"
is "$(cfg idless remote.origin.url)" "$FURL/idless" "origin"
is "$(at "$K/idless" 'HEAD^{tree}')" "$(at "$FAR/idless" "$L1^{tree}")" "the tree, which is the pinned commit's and not the branch's"
is "$(cat "$K/idless/file.txt")" "idless 1" "a file at the pinned commit"
is "$(cfg idless skillex.pin)" "$L1" "skillex.pin"
is "$(how idless far)" yes "the clone"

CASE=enable-and-disable
AH=$(at "$K/alpha" HEAD)
pl=$(p2 plan --repo "$T" --enable alpha --enable alpha)
has "$pl" "  1. [enable:alpha] claude plugin enable alpha@skills-dir --scope local, run from the active repo's root" "enabling, in a plan"
hasnt "$pl" "  2. " "a name given twice"
hasnt "$pl" "arrives disabled" "a plan with no clone"
EID=$(plan_id "$pl")
has "$pl" "This plan is applied with the options it was made with: apply --plan $EID --enable alpha" "plan"
is "$(printf '%s\n' "$pl" | tail -n 1)" "plan: $EID" "plan's last line"
has "$(p2 plan --repo "$T")" "apply would do nothing" "a plan that was not asked to enable"
: > "$STUB_LOG"
out=$(p2 apply --repo "$T" --plan "$EID" 2>&1)
is "$?" 0 "apply's exit for an enabling plan's id without its option"
has "$out" "Nothing to do" "apply"
has "$out" "A plan made with --enable or --disable is applied with those options." "apply"
out=$(p2 apply --repo "$T" --plan 000000000000 --enable alpha 2>&1)
is "$?" 2 "apply's exit for an id that is not the enabling plan's"
check test ! -s "$STUB_LOG"
has "$(local_settings "$T")" '"alpha@skills-dir": false' "the settings before enabling"
out=$(p2 apply --repo "$T" --plan "$EID" --enable alpha 2>&1)
is "$?" 0 "apply's exit for an enabling plan"
has "$out" "done     enable:alpha" "apply"
hasnt "$out" "A clone is not loaded" "apply with no clone"
is "$(calls)" "present plugin enable alpha@skills-dir --scope local" "the call that enables"
is "$(ran_in)" "$(nat "$T")" "the directory the claude command ran in"
has "$(local_settings "$T")" '"alpha@skills-dir": true' "the settings after enabling"
has "$(local_settings "$T")" '"gamma@skills-dir": false' "the settings of another clone"
is "$(said "$out" disabled)" "delta gamma idless loose nested plain" "disabled, as apply says it"
is "$(key "$(p2 status --repo "$T")" disabled)" "delta gamma idless loose nested plain" "disabled after enabling"
is "$(at "$K/alpha" HEAD)" "$AH" "the clone's commit after enabling"
is "$(git -C "$K/alpha" status --porcelain)" "" "the clone's status after enabling"
is "$(how alpha)" yes "the clone after enabling"
: > "$STUB_LOG"
out=$(p2 apply --repo "$T" --now --disable alpha --disable gamma 2>&1)
is "$?" 0 "the exit of apply --now with --disable"
has "$out" "  1. [disable:alpha] claude plugin disable alpha@skills-dir --scope local, run from the active repo's root" "apply --now lists the plan"
has "$out" "done     disable:alpha" "apply"
has "$out" "done     disable:gamma" "apply"
is "$(calls)" "present plugin disable alpha@skills-dir --scope local
present plugin disable gamma@skills-dir --scope local" "the calls that disable"
has "$(local_settings "$T")" '"alpha@skills-dir": false' "the settings after disabling"
is "$(key "$(p2 status --repo "$T")" disabled)" "alpha delta gamma idless loose nested plain" "disabled after disabling"
is "$(at "$K/alpha" HEAD)" "$AH" "the clone's commit after disabling"
is "$(files "$K/alpha")" "./.claude-plugin/plugin.json ./run.sh ./skills/alpha/SKILL.md " "the clone's files after disabling"
# apply --now enables as well, in the same run that lists it: an agent enables a clone it has read without a plan
# that someone was shown.
: > "$STUB_LOG"
out=$(p2 apply --repo "$T" --now --enable alpha 2>&1)
is "$?" 0 "the exit of apply --now with --enable"
has "$out" "  1. [enable:alpha] claude plugin enable alpha@skills-dir --scope local, run from the active repo's root" "apply --now lists the enabling"
has "$out" "done     enable:alpha" "apply --now with --enable"
is "$(calls)" "present plugin enable alpha@skills-dir --scope local" "the call that enables, from apply --now"
has "$(local_settings "$T")" '"alpha@skills-dir": true' "the settings after apply --now with --enable"
is "$(key "$(p2 status --repo "$T")" disabled)" "delta gamma idless loose nested plain" "disabled after apply --now with --enable"
p2 apply --repo "$T" --now --disable alpha >/dev/null 2>&1
# A clone whose manifest gives another name is enabled under that name, and the entry's name with it.
pl=$(p2 plan --repo "$T" --enable idless)
has "$pl" "[enable:idless] claude plugin enable idless-plugin@skills-dir --scope local" "enabling a clone whose manifest gives another name"
: > "$STUB_LOG"
out=$(p2 apply --repo "$T" --plan "$(plan_id "$pl")" --enable idless 2>&1)
is "$?" 0 "apply's exit"
is "$(calls)" "absent plugin enable idless-plugin@skills-dir --scope local
present plugin enable idless@skills-dir --scope local" "the calls that enable both ids"
has "$(local_settings "$T")" '"idless-plugin@skills-dir": true' "the settings after enabling both ids"
has "$(local_settings "$T")" '"idless@skills-dir": true' "the settings after enabling both ids"
hasnt "$(local_settings "$T")" 'idless@skills-dir": false' "the settings after enabling both ids"
is "$(key "$(p2 status --repo "$T")" disabled)" "alpha delta gamma loose nested plain" "disabled"
out=$(p2 apply --repo "$T" --now --disable idless 2>&1)
has "$(local_settings "$T")" '"idless-plugin@skills-dir": false' "the settings after disabling under the manifest's name"
has "$(local_settings "$T")" '"idless@skills-dir": true' "the entry's name, which disabling leaves as it was"
is "$(key "$(p2 status --repo "$T")" disabled)" "alpha delta gamma idless loose nested plain" "disabled, read under the manifest's name"
# The claude command fails, or is missing.
out=$(STUB_FAIL=always p2 apply --repo "$T" --now --disable nested --disable plain 2>&1)
is "$?" 1 "apply's exit where disabling fails"
has "$out" "FAILED   disable:nested: $SKILLEX_CLAUDE plugin disable nested@skills-dir --scope local failed (it said: stub: refused)" "apply"
has "$out" "FAILED   disable:plain: " "the action after one that failed"
out=$(SKILLEX_CLAUDE="$WORK/bin/no-such-claude" p2 apply --repo "$T" --now --disable nested 2>&1)
is "$?" 1 "apply's exit where the claude command is missing"
has "$out" "FAILED   disable:nested: it needs the claude command, which was not found as $WORK/bin/no-such-claude" "apply"
is "$(key "$(p2 status --repo "$T")" disabled)" "alpha delta gamma idless loose nested plain" "disabled, which a failure left as it was"

CASE=pins-move-clones
printf 'line one\nline two\nline three\nline four\nline five\nline six\nline 7\n' > "$FAR/gamma/README.md"
echo "new upstream" > "$FAR/gamma/new.txt"
commit "$FAR/gamma" "gamma 2"
G2=$(git -C "$FAR/gamma" rev-parse HEAD)
D2=$(git -C "$FAR/mono" rev-parse release)
echo "more" > "$UP2/plugins/alpha/more.txt"
# A copy of upstream that was kept before upstream moved.
(SKILLEX_PLUGIN_CACHE="$WORK/kept/upstream.git" p2 catalog --repo "$H" >/dev/null)
check test -d "$WORK/kept/upstream.git/objects"
move "s/$G1/$G2/
s/$D1/$D2/" "upstream2 c2"
U2C2=$(git -C "$UP2" rev-parse HEAD)
# The move bumps pins and changes a near entry's folder, and no entry says anything new.
out=$(hook2 "$T")
has "$out" "skillex: $UP2 moved to $(seven "$U2C2") on main, and the plugins' part of the active repo's rubric in .claude/skillex/rubric.md was written at $(seven "$U2C1")." "session hook after pins moved, with clones"
has "$out" "No plugin is new or changed what the catalog says of it, so assess given no entries brings the plugins' part to that commit." "session hook after pins moved"
has "$out" "Cloned here and behind the commit the catalog pins: alpha delta gamma." "the clones the session hook names"
hasnt "$out" "To assess" "session hook after pins moved"
hasnt "$out" "says to clone" "session hook after pins moved"
is "$(printf '%s\n' "$out" | grep -c .)" 1 "the lines of the session hook's note"
is "$(hook2 "$T" compact)" "" "session hook after a compaction"
is "$(SKILLEX_PLUGIN_CACHE="$WORK/kept/upstream.git" hook2 "$T")" "$out" "session hook, read through the kept copy"
is "$(git --git-dir="$WORK/kept/upstream.git" rev-parse refs/heads/main)" "$U2C2" "the kept copy, brought up to date"
is "$(SKILLEX_PLUGIN_CACHE="$WORK/unkept/upstream.git" hook2 "$T")" "$out" "session hook, where the kept copy is not there yet"
refute test -e "$WORK/unkept"
is "$(SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" hook "$T")" "" "session hook after pins moved, when upstream cannot be reached"
is "$(git -C "$T" status --porcelain -uall)" "?? .claude/settings.local.json
?? .claude/skillex/.gitignore
?? .claude/skillex/rubric.md" "the active repo's status after the session hook, which keeps state/ out of it"
is "$(hook2 "$H")" "" "session hook after pins moved, where nothing is cloned"
is "$(SKILLEX_PLUGIN_SOURCE="$WORK/nowhere" hook "$H")" "" "session hook where upstream cannot be reached and nothing waits"
st=$(p2 status --repo "$H")
is "$(key "$st" rubric)" behind "rubric after pins moved, which status asks git ls-remote alone for"
is "$(key "$(p2 catalog --repo "$H" --state stale,new,unassessed)" listed)" 0 "the near entries to assess after pins moved"
is "$(key "$(p2 catalog --far --repo "$H" --state stale,new,unassessed)" listed)" 0 "the far entries to assess after pins moved"
out=$(p2 assess --repo "$H" < /dev/null)
is "$(key "$out" commit)" "$U2C2" "the commit of an assess given no entries"
is "$(key "$out" assessed)" 0 "assessed"
is "$(key "$out" unassessed)" "" "unassessed"
has "$(cat "$H/.claude/skillex/rubric.md")" "### gamma

- Verdict: skip
- Scope: far" "an entry that an assess given no entries carried"
is "$(key "$(p2 status --repo "$H")" rubric)" current "rubric after an assess given no entries"
has "$(p2 plan --repo "$T")" "There is no plan: The rubric is at" "plan before the rubric is brought to upstream's commit"
p2 assess --repo "$T" < /dev/null > /dev/null
is "$(hook2 "$T")" "" "session hook once the rubric is at upstream's commit, which leaves the pulls to plan"
is "$(how alpha)" behind "a near clone whose folder changed upstream"
is "$(how plain)" yes "a near clone whose folder did not change"
is "$(how gamma far)" behind "a far clone whose pin moved"
is "$(how delta far)" behind "a far clone whose pin moved over a folder that did not change"
is "$(how loose far)" yes "the clone of an entry that names no commit"
pl=$(p2 plan --repo "$T")
has "$pl" "[pull:alpha]" "plan"
has "$pl" "[pull:gamma]" "plan"
has "$pl" "[pull:delta]" "plan"
hasnt "$pl" ":loose]" "plan"
hasnt "$pl" ":plain]" "plan"
DH=$(at "$K/delta" HEAD)
DM=$(at "$K/delta" refs/skillex/upstream)
out=$(apply2 "$T")
is "$?" 0 "apply's exit"
has "$out" "done     pull:alpha" "apply"
has "$out" "done     pull:gamma" "apply"
has "$out" "done     pull:delta" "apply"
is "$(at "$K/alpha" 'HEAD^{tree}')" "$(at "$UP2" HEAD:plugins/alpha)" "the tree of a near clone after a pull"
is "$(cat "$K/alpha/more.txt")" "more" "a file upstream added"
is "$(how alpha)" yes "a near clone after a pull"
is "$(at "$K/gamma" 'HEAD^{tree}')" "$(at "$FAR/gamma" "$G2^{tree}")" "the tree of a far clone after a pull"
is "$(at "$K/gamma" HEAD)" "$(at "$K/gamma" refs/skillex/upstream)" "a pull into a clone with no work of its own, which merges nothing"
is "$(cfg gamma skillex.pin)" "$G2" "skillex.pin after a pull"
is "$(how gamma far)" yes "a far clone after a pull"
is "$(at "$K/delta" HEAD)" "$DH" "the commit of a clone whose folder did not change"
is "$(at "$K/delta" refs/skillex/upstream)" "$DM" "upstream's commit in a clone whose folder did not change"
is "$(cfg delta skillex.pin)" "$D2" "skillex.pin after a pin moved over the same folder"
is "$(how delta far)" yes "a clone after a pin moved over the same folder"
hasnt "$(p2 plan --repo "$T")" "[pull:" "plan after the pulls"

CASE=pull-past-manifest
git -C "$FAR/mono" checkout -q release
echo "notes 2" > "$FAR/mono/plugins/delta/notes.txt"
commit "$FAR/mono" "mono release 3"
D3=$(git -C "$FAR/mono" rev-parse HEAD)
git -C "$FAR/mono" checkout -q main
bump "s/$D2/$D3/" "upstream2 c3"
is "$(how delta far)" behind "a clone with a written manifest, after its folder changed"
out=$(apply2 "$T")
is "$?" 0 "apply's exit"
has "$out" "done     pull:delta" "apply"
is "$(cat "$K/delta/notes.txt")" "notes 2" "the file upstream changed"
check cmp -s "$K/delta/.claude-plugin/plugin.json" "$WORK/delta.json"
is "$(at "$K/delta" 'refs/skillex/upstream^{tree}')" "$(at "$FAR/mono" "$D3:plugins/delta")" "upstream's tree in the clone"
is "$(git -C "$K/delta" rev-list --parents -1 HEAD | wc -w | tr -d ' ')" 3 "the merge past the manifest, which has two parents"
is "$(git -C "$K/delta" status --porcelain)" "" "the clone's status"
is "$(cfg delta skillex.pin)" "$D3" "skillex.pin"
is "$(how delta far)" yes "a clone that merged past its manifest, which is not edited by it"
is "$(key "$(p2 status --repo "$T")" edited)" "" "edited"

CASE=edits-kept
echo "the repo's own" > "$K/gamma/local.txt"
printf '#!/bin/sh\necho gamma, here\n' > "$K/gamma/run.sh"
commit "$K/gamma" "work of its own"
is "$(how gamma far)" edited "a clone with a commit of its own"
is "$(key "$(p2 status --repo "$T")" edited)" gamma "edited"
printf 'line one\nline two\nline three\nline four\nline five\nline six\nline seven, again\n' > "$FAR/gamma/README.md"
commit "$FAR/gamma" "gamma 3"
G3=$(git -C "$FAR/gamma" rev-parse HEAD)
bump "s/$G2/$G3/" "upstream2 c4"
is "$(how gamma far)" "edited,behind" "an edited clone whose pin moved"
out=$(apply2 "$T")
is "$?" 0 "apply's exit"
is "$(cat "$K/gamma/local.txt")" "the repo's own" "a file of the clone's own, after a pull"
has "$(cat "$K/gamma/run.sh")" "echo gamma, here" "a change of the clone's own, after a pull"
has "$(cat "$K/gamma/README.md")" "line seven, again" "upstream's change, after a pull"
is "$(crs "$K/gamma/crlf.txt")" 2 "carriage returns after a merge"
is "$(git -C "$K/gamma" status --porcelain)" "" "the clone's status"
is "$(how gamma far)" edited "an edited clone after a pull"

CASE=conflict
printf 'line one, here\nline two\nline three\nline four\nline five\nline six\nline seven, again\n' > "$K/gamma/README.md"
commit "$K/gamma" "a change to the first line"
printf 'line one, there\nline two\nline three\nline four\nline five\nline six\nline seven, again\n' > "$FAR/gamma/README.md"
commit "$FAR/gamma" "gamma 4"
G4=$(git -C "$FAR/gamma" rev-parse HEAD)
bump "s/$G3/$G4/" "upstream2 c5"
GH=$(at "$K/gamma" HEAD)
out=$(apply2 "$T")
is "$?" 1 "apply's exit after a merge that conflicts"
has "$out" "FAILED   pull:gamma: upstream's changes conflict with the work in .claude/skills/gamma, which is as it was." "apply"
has "$out" "git -C .claude/skills/gamma merge refs/skillex/upstream" "the command to merge by hand"
is "$(at "$K/gamma" HEAD)" "$GH" "the clone's commit after a merge that conflicts"
is "$(git -C "$K/gamma" status --porcelain)" "" "the clone's status after a merge that conflicts"
has "$(cat "$K/gamma/README.md")" "line one, here" "the clone's file after a merge that conflicts"
refute git -C "$K/gamma" rev-parse -q --verify MERGE_HEAD
is "$(at "$K/gamma" 'refs/skillex/upstream^{tree}')" "$(at "$FAR/gamma" "$G4^{tree}")" "upstream's tree, kept for the merge by hand"
is "$(how gamma far)" "edited,behind" "a clone whose pull conflicted"

CASE=hook-entries-change
p2 assess --repo "$H" < /dev/null > /dev/null
is "$(hook2 "$H")" "" "session hook with a current rubric that says to clone nothing"
# A far entry says something new. It has a row in one repo and none in the other.
move 's/Follows a branch\./Follows a branch, still./' "upstream2 c6"
is "$(hook2 "$H")" "" "session hook after a far entry changed that has no row"
out=$(hook2 "$T")
has "$out" "To assess, as new or as changed in what the catalog says of it: loose." "session hook after a far entry changed that has a row"
has "$out" "Cloned here and behind the commit the catalog pins: gamma." "session hook, of a clone whose pull conflicted"
hasnt "$out" "assess given no entries" "session hook after an entry changed"
# A near entry says something new, and its folder changes with it.
echo "again" > "$UP2/plugins/alpha/again.txt"
move 's/Does the alpha thing\./Does the alpha thing, again./' "upstream2 c7"
out=$(hook2 "$H")
has "$out" "skillex: $UP2 moved to $(seven "$(git -C "$UP2" rev-parse HEAD)") on main" "session hook after a near entry changed"
has "$out" "To assess, as new or as changed in what the catalog says of it: alpha." "session hook after a near entry changed"
hasnt "$out" "loose" "session hook, of a far entry that has no row"
hasnt "$out" "Cloned here" "session hook where nothing is cloned"
is "$(printf '%s\n' "$out" | grep -c .)" 1 "the lines of the session hook's note"
has "$(hook2 "$T")" "To assess, as new or as changed in what the catalog says of it: alpha loose." "session hook after two entries changed"

CASE=unassessed-and-behind
p2 assess --repo "$T" < /dev/null > /dev/null
is "$(how alpha)" behind "a near clone whose entry and folder changed"
pl=$(p2 plan --repo "$T")
has "$pl" "not assessed yet, so not planned: alpha loose" "plan"
has "$pl" "  - alpha changed upstream since its clone last merged it, and its new entry is not assessed. Assess it, then plan again." "a clone that is behind and whose row is unassessed"
hasnt "$pl" "[pull:alpha]" "plan"
hasnt "$pl" "pins no commit for loose" "a clone whose row is unassessed and that is not behind"
has "$pl" "[pull:gamma] git fetch in .claude/skills/gamma/, and merge the whole repo at $(seven "$G4") with the work the clone holds of its own. A merge that conflicts is undone and reported." "the pull of an edited far clone, in a plan"

CASE=renamed-withdrawn-gone
move "s/\"name\": \"clone-catalog\",/\"name\": \"clone-catalog\", \"renames\": { \"delta\": \"delta-two\", \"plain\": null, \"elder\": \"alpha\", \"retired\": null },/
s/\"name\": \"delta\"/\"name\": \"delta-two\"/
/\"name\": \"plain\"/d
/\"name\": \"loose\"/d" "upstream2 c8"
cat=$(p2 catalog --far --repo "$T")
is "$(key "$cat" renamed)" "delta>delta-two" "renamed"
is "$(key "$cat" withdrawn)" "plain" "withdrawn"
p2 assess --repo "$T" < /dev/null > /dev/null
rb=$(cat "$T/.claude/skillex/rubric.md")
hasnt "$rb" "### delta
" "the entry of a plugin that was renamed"
hasnt "$rb" "### loose" "the entry of a plugin that is gone"
for n in elder:near:clone retired:far:skip zzz-gone:far:clone; do
  printf '\n### %s\n\n- Verdict: %s\n- Scope: %s\n- Key: 0\n\nWritten by the test.\n' \
    "${n%%:*}" "${n##*:}" "$(printf '%s' "$n" | cut -d: -f2)" >> "$T/.claude/skillex/rubric.md"
done
pl=$(p2 plan --repo "$T")
has "$pl" "  - delta is cloned, and the catalog renamed it to delta-two. Its clone stays as it is, under the old name, since apply removes no folder: assess delta-two, and --disable delta keeps Claude Code from loading the old one." "a clone whose entry was renamed"
has "$pl" "  - plain is cloned, and the catalog withdrew it. Its clone stays as it is, since apply removes no folder: --disable plain keeps Claude Code from loading it." "a clone whose entry was withdrawn"
has "$pl" "  - loose is cloned and is no longer upstream. Its clone stays as it is." "a clone whose entry is gone"
has "$pl" "  - The rubric has an entry for elder, which the catalog renamed to alpha. Assess alpha: the next assess drops the entry for elder." "a row whose entry was renamed"
has "$pl" "  - The rubric has an entry for retired, which the catalog withdrew. The next assess drops the entry." "a row whose entry was withdrawn"
hasnt "$pl" "zzz-gone" "a row whose entry is gone and that the renames map does not name"
hasnt "$pl" ":delta]" "plan"
hasnt "$pl" ":plain]" "plan"
hasnt "$pl" ":elder]" "plan"
is "$(printf '%s\n' "$pl" | grep -c ' is cloned')" 3 "the clones whose entry is gone, each said once"
check test -d "$K/delta/.git"
check test -d "$K/plain/.git"

# ------------------------------------------------------------------------- the settings, where .claude tracks them

# Where .claude's repo tracks settings.local.json, apply commits what the claude command changed in it, and nothing
# that was left in the file before.
CASE=settings-tracked
G="$WORK/tracked"
newrepo "$G"
mkdir -p "$G/.claude"
git -C "$G/.claude" init -q
printf '{\n  "enabledPlugins": {}\n}\n' > "$G/.claude/settings.local.json"
commit "$G/.claude" "base"
assess2 "$G" "alpha clone Wanted" >/dev/null
out=$(p2 apply --repo "$G" --now 2>&1)
is "$?" 0 "the exit of apply --now"
has "$out" "done     clone:alpha" "apply"
has "$out" "committed in .claude's repo: settings.local.json" "apply, where .claude tracks the settings"
has "$(git -C "$G/.claude" show HEAD:settings.local.json)" '"alpha@skills-dir": false' "the settings, as committed"
is "$(git -C "$G/.claude" log -1 --format=%s)" "skillex: the plugins enabled and disabled in settings.local.json" "the commit's subject"
is "$(git -C "$G/.claude" show --name-only --format= HEAD)" "settings.local.json" "the files of that commit"
is "$(git -C "$G/.claude" status --porcelain)" "" ".claude's status after apply: the clone is left alone, and nothing waits"
out=$(p2 apply --repo "$G" --now --enable alpha 2>&1)
has "$out" "done     enable:alpha" "apply --now with --enable"
has "$out" "committed in .claude's repo: settings.local.json" "enabling, where .claude tracks the settings"
has "$(git -C "$G/.claude" show HEAD:settings.local.json)" '"alpha@skills-dir": true' "the settings, as committed after enabling"
GN=$(git -C "$G/.claude" rev-list --count HEAD)
has "$(p2 apply --repo "$G" --now)" "Nothing to do" "apply with nothing to do"
is "$(git -C "$G/.claude" rev-list --count HEAD)" "$GN" ".claude's commits after an apply that changed nothing"
# A change a person left in the file is not committed with the claude command's.
printf '{\n  "enabledPlugins": {\n    "alpha@skills-dir": true,\n    "mine@skills-dir": true\n  }\n}\n' > "$G/.claude/settings.local.json"
out=$(p2 apply --repo "$G" --now --disable alpha 2>&1)
has "$out" "done     disable:alpha" "apply"
has "$out" "not committed: .claude/settings.local.json held changes of its own before this run, so it is left as it is in .claude's repo" "apply over a file with changes of its own"
is "$(git -C "$G/.claude" rev-list --count HEAD)" "$GN" ".claude's commits, where the file held changes of its own"
is "$(git -C "$G/.claude" status --porcelain)" " M settings.local.json" ".claude's status, where the file held changes of its own"
# A .claude repo that does not track the file is left without a commit of it.
G2="$WORK/untracked"
newrepo "$G2"
mkdir -p "$G2/.claude"
git -C "$G2/.claude" init -q
echo "# own" > "$G2/.claude/CLAUDE.md"
commit "$G2/.claude" "base"
assess2 "$G2" "alpha clone Wanted" >/dev/null
out=$(p2 apply --repo "$G2" --now 2>&1)
has "$out" "done     clone:alpha" "apply"
hasnt "$out" "settings.local.json" "apply, where .claude does not track the settings"
is "$(git -C "$G2/.claude" status --porcelain)" "?? settings.local.json" ".claude's status, where it does not track the settings"

# ------------------------------------------------------------------------------- a file that is no rubric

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
  un_out=$(p2 status --repo "$X")
  is "$(key "$un_out" rubric)" unrecognised "rubric, $2"
  is "$(key "$un_out" rubric_fault)" "$1" "rubric_fault, $2"
  is "$(key "$un_out" rubric_commit)" none "rubric_commit, $2"
  is "$(key "$un_out" unassessed)" "" "unassessed, $2"
  un_out=$(p2 catalog --repo "$X")
  is "$(key "$un_out" rubric_fault)" "$1" "catalog's rubric_fault, $2"
  hasnt "$un_out" "transcript" "catalog, $2"
  hasnt "$un_out" "rubric=current" "catalog, $2"
  has "$(p2 plan --repo "$X")" "There is no plan: $un_said" "plan, $2"
  un_out=$(p2 apply --repo "$X" --now 2>&1)
  is "$?" 2 "apply's exit, $2"
  has "$un_out" "apply: $un_said Nothing was changed." "apply, $2"
  un_out=$(printf '## alpha: clone\nWanted.\n' | p2 assess --repo "$X" 2>&1)
  is "$?" 2 "assess's exit, $2"
  has "$un_out" "assess: $un_said Nothing was changed." "assess, $2"
  un_out=$(hook2 "$X")
  has "$un_out" "skillex: in the active repo, $(nat "$X"), $un_said Until then the /skillex:plugin skill reads nothing of it." "session hook, $2"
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
printf '# Rubric\n\n## Plugins\n\n- Source: x\n- Branch: main\n- Commit: %s\n\nSome notes.\n' "$(git -C "$UP2" rev-parse HEAD)" > "$XF"
unrecognised "its part for the plugins has the line \"Some notes.\" before its first entry, where only lines \"- Key: value\" stand" "for a part that holds text before its entries"
# An entry whose verdict is none the script writes.
printf '# Rubric\n\n## Plugins\n\n- Source: x\n- Branch: main\n- Commit: %s\n\n### alpha\n\n- Verdict: maybe\n\nWanted.\n' "$(git -C "$UP2" rev-parse HEAD)" > "$XF"
unrecognised "the entry for alpha in its part for the plugins has the verdict \"maybe\", which is not clone, skip or unassessed" "for an entry with a verdict of another word"
# An entry that stands twice.
printf '# Rubric\n\n## Plugins\n\n- Commit: %s\n\n### alpha\n\n- Verdict: clone\n\nWanted.\n\n### alpha\n\n- Verdict: skip\n\nNot wanted.\n' "$(git -C "$UP2" rev-parse HEAD)" > "$XF"
unrecognised "its part for the plugins has the heading \"### alpha\", which stands twice" "for an entry that stands twice"
# The other part is the other script's, and this one reads its own beside it.
printf '# Rubric\n\n## Skills\n\n- Commit: %s\n\n### alpha\n\n- Verdict: maybe\n\nWanted.\n' "$(git -C "$UP2" rev-parse HEAD)" > "$XF"
is "$(key "$(p2 status --repo "$X")" rubric)" none "rubric, where the other part alone holds a verdict of another word"
# An empty file is no rubric yet, and assess writes one.
: > "$XF"
is "$(key "$(p2 status --repo "$X")" rubric)" none "rubric, for an empty file"
printf '## alpha: clone\nWanted.\n' | p2 assess --repo "$X" >/dev/null
is "$(key "$(p2 status --repo "$X")" rubric)" current "rubric, written where an empty file was"

# ------------------------------------------------------------------------- what an upstream or a repo may have sent

# The cases below read a third upstream, which is named by an https:// address that git is told to read from the
# temporary directory: so it is a catalog that is not read from this machine, as the real one is not.
UP3="$FAR/gh/catalog-org/catalog3"
SOURCE3="https://github.com/catalog-org/catalog3"
PWNED3="$WORK/pwned3"
far_repo "$UP3"
git -C "$UP3" config uploadpack.allowFilter true
git -C "$UP3" config uploadpack.allowAnySHA1InWant true
for n in dup esc odd nameless mon moves; do mkdir -p "$UP3/plugins/$n/.claude-plugin"; done
mkdir -p "$UP3/.claude-plugin" "$UP3/plugins/mon/monitors" "$UP3/plugins/mon/agents" "$UP3/plugins/mon/skills/s" \
  "$UP3/plugins/mon/commands"
printf '%s\n' '{ "name": "dup", "version": "1.0.0", "name": "other" }' > "$UP3/plugins/dup/.claude-plugin/plugin.json"
printf '%s\n' '{ "name": "esc", "name": "other" }' > "$UP3/plugins/esc/.claude-plugin/plugin.json"
printf '%s\n' '{ "name": "odd one" }' > "$UP3/plugins/odd/.claude-plugin/plugin.json"
printf '%s\n' '{ "version": "1.0.0" }' > "$UP3/plugins/nameless/.claude-plugin/plugin.json"
printf '%s\n' '{ "name": "moves" }' > "$UP3/plugins/moves/.claude-plugin/plugin.json"
printf '%s\n' '{ "name": "mon", "monitors": "./monitors/monitors.json", "author": { "hooks": "not the manifest'"'"'s" }, "channels": [ { "server": "x" } ], "dependencies": [ "another" ] }' > "$UP3/plugins/mon/.claude-plugin/plugin.json"
echo '[]' > "$UP3/plugins/mon/monitors/monitors.json"
printf -- '---\nname: a\nhooks:\n  PreToolUse: []\n---\n\nAn agent.\n' > "$UP3/plugins/mon/agents/a.md"
printf -- '---\r\nname: s\r\ndescription: Does s.\r\nmcpServers: [x]\r\n---\r\n' > "$UP3/plugins/mon/skills/s/SKILL.md"
printf -- '---\ndescription: A command.\n---\n\nhooks: a line of the body, and no front matter.\n' > "$UP3/plugins/mon/commands/c.md"
printf 'hooks: a line of a file with no front matter.\n' > "$UP3/plugins/mon/README.md"
cat > "$WORK/catalog3.json" <<'EOF'
{
  "name": "third-catalog",
  "owner": { "name": "owner-name" },
  "plugins": [
    { "name": "dup", "description": "Names itself twice.", "source": "./plugins/dup" },
    { "name": "esc", "description": "Names itself twice, once by an escape.", "source": "./plugins/esc" },
    { "name": "odd", "description": "Has a name no command takes.", "source": "./plugins/odd" },
    { "name": "nameless", "description": "Has a manifest with no name.", "source": "./plugins/nameless" },
    { "name": "mon", "description": "Brings monitors.", "source": "./plugins/mon" },
    { "name": "moves", "description": "Is named anew later.", "source": "./plugins/moves" },
    { "name": "pathy", "description": "Is a path on this machine.", "source": { "source": "url", "url": "@FAR@/gamma" } },
    { "name": "filey", "description": "Is a file address.", "source": { "source": "url", "url": "@FURL@/idless" } },
    { "name": "exty", "description": "Is a command.", "source": { "source": "url", "url": "ext::sh -c touch% @PWNED@" } },
    { "name": "hub", "description": "Is a repo on GitHub.", "source": { "source": "github", "repo": "accent-org/accent-plugin", "sha": "@N1@" } }
  ]
}
EOF
sed "s|@FAR@|$NFAR|g
s|@FURL@|$FURL|g
s|@PWNED@|$(nat "$PWNED3")|
s|@N1@|$N1|" "$WORK/catalog3.json" > "$UP3/.claude-plugin/marketplace.json"
commit "$UP3" "upstream3 c1"
p3() { SKILLEX_PLUGIN_SOURCE="$SOURCE3" px "$@"; }

CASE=far-addresses
V="$WORK/third"
VK="$V/.claude/skills"
newrepo "$V"
entries "dup clone x
esc clone x
odd clone x
nameless clone x
mon clone x
moves clone x
pathy clone x
filey clone x
exty clone x
hub clone x" | p3 assess --repo "$V" >/dev/null
pl=$(p3 plan --repo "$V")
SAID="which is no https://, ssh:// or git@ address, and a far plugin is cloned from no other kind unless the catalog itself is read from this machine"
has "$pl" "  - The rubric says clone for pathy, but its source names $NFAR/gamma, $SAID." "plan, for a far entry that names a path"
has "$pl" "  - The rubric says clone for filey, but its source names $FURL/idless, $SAID." "plan, for a far entry that names a file address"
has "$pl" "  - The rubric says clone for exty, but its source names ext::sh -c touch% $(nat "$PWNED3"), $SAID." "plan, for a far entry that names a command"
hasnt "$pl" "[clone:pathy]" "plan, for a far entry that names a path"
hasnt "$pl" "[clone:filey]" "plan, for a far entry that names a file address"
hasnt "$pl" "[clone:exty]" "plan, for a far entry that names a command"
has "$pl" "[clone:hub] git clone https://github.com/accent-org/accent-plugin.git into .claude/skills/hub/" "plan, for a far entry that names an https address"
: > "$STUB_LOG"
out=$(p3 apply --repo "$V" --now 2>&1)
is "$?" 1 "the exit of apply, with clones that are not kept"
has "$out" "done     clone:hub" "apply, of a far entry that names an https address"
check test -d "$VK/hub/.git"
refute test -e "$VK/pathy"
refute test -e "$VK/filey"
refute test -e "$VK/exty"
refute test -e "$PWNED3"
hasnt "$(calls)" "pathy@" "the plugins disabled, where a far entry's address was refused"
hasnt "$(calls)" "exty@" "the plugins disabled, where a far entry's address was refused"

# A clone's own manifest names the plugin, and the clone is disabled by that name. One that gives two names, a name
# no command takes, or none, is removed again.
CASE=manifest-names
KEPT_NOT=", so the name Claude Code would load it under cannot be told, and a plugin that cannot be disabled by its name is not kept. The clone was removed."
has "$out" "FAILED   clone:dup: its own .claude-plugin/plugin.json gives the plugin 2 names, and one reader of JSON takes the first where another takes the last$KEPT_NOT
         nothing was cloned, and dup@skills-dir stays disabled" "apply, of a clone whose manifest gives two names"
has "$out" "FAILED   clone:esc: its own .claude-plugin/plugin.json gives the plugin 2 names" "apply, of a clone whose manifest gives a second name by an escape"
has "$out" "FAILED   clone:odd: its own .claude-plugin/plugin.json gives the plugin a name that is not of letters, digits and . _ - alone$KEPT_NOT" "apply, of a clone whose manifest gives a name no command takes"
has "$out" "FAILED   clone:nameless: its own .claude-plugin/plugin.json gives the plugin no name$KEPT_NOT" "apply, of a clone whose manifest gives no name"
for n in dup esc odd nameless; do refute test -e "$VK/$n"; done
has "$(calls)" "absent plugin disable dup@skills-dir --scope local" "the plugin disabled before a clone that was not kept"
hasnt "$(calls)" "other@" "the plugins disabled, where a manifest gives two names"
has "$out" "done     clone:moves" "apply, of a clone whose manifest gives one name"
# A pull stops where upstream names the plugin anew: it would load under a name that nothing disabled.
printf '%s\n' '{ "name": "moved" }' > "$UP3/plugins/moves/.claude-plugin/plugin.json"
commit "$UP3" "upstream3 c2"
p3 assess --repo "$V" < /dev/null > /dev/null
has "$(p3 plan --repo "$V")" "[pull:moves]" "plan, after upstream named a plugin anew"
out2=$(p3 apply --repo "$V" --now 2>&1)
has "$out2" "FAILED   pull:moves: upstream's .claude-plugin/plugin.json now names the plugin moved, where it was moves, and Claude Code would load it under a name that nothing disabled. The clone stays as it is" "a pull, after upstream named a plugin anew"
is "$(cat "$VK/moves/.claude-plugin/plugin.json")" '{ "name": "moves" }' "the clone's manifest after a pull that stopped"
printf '%s\n' '{ "name": "moves", "name": "moved" }' > "$UP3/plugins/moves/.claude-plugin/plugin.json"
commit "$UP3" "upstream3 c3"
p3 assess --repo "$V" < /dev/null > /dev/null
has "$(p3 apply --repo "$V" --now 2>&1)" "FAILED   pull:moves: upstream's .claude-plugin/plugin.json now gives the plugin 2 names" "a pull, after upstream gave a plugin two names"
is "$(cat "$VK/moves/.claude-plugin/plugin.json")" '{ "name": "moves" }' "the clone's manifest after a second pull that stopped"

# What apply names to read before a clone is enabled: monitors, the manifest's keys that name what runs or bring
# another plugin, and what an agent or a skill declares in its front matter.
CASE=unasked
has "$out" "done     clone:mon
         to read before it is enabled, since Claude Code runs, connects to or applies it without being asked from then on: monitors monitors in .claude-plugin/plugin.json channels in .claude-plugin/plugin.json dependencies in .claude-plugin/plugin.json hooks in the front matter of agents/a.md mcpServers in the front matter of skills/s/SKILL.md" "apply, of a clone that brings monitors and more"
hasnt "$out" "commands/c.md" "apply, of a clone with a line of a body that is no front matter"
hasnt "$out" "README.md" "apply, of a clone with a file that has no front matter"

# A rubric the active repo tracks came with the repo, and the session hook does not give its verdicts as this
# machine's. catalog says who keeps the file.
CASE=rubric-that-came-with-the-repo
W="$WORK/shipped"
newrepo "$W"
assess2 "$W" "alpha clone Wanted" >/dev/null
is "$(key "$(p2 catalog --repo "$W")" rubric_file)" untracked "who keeps a rubric that no repo tracks"
has "$(hook2 "$W")" "skillex: the active repo's rubric says to clone the plugin alpha, and .claude/skills/ does not hold it here yet. The /skillex:plugin skill clones it, disabled: apply --now." "session hook, for a rubric no repo tracks"
commit "$W" "the rubric, committed in the active repo"
is "$(key "$(p2 catalog --repo "$W")" rubric_file)" "tracked by the active repo, so it came with the repo" "who keeps a rubric the active repo tracks"
out=$(hook2 "$W")
has "$out" "skillex: the active repo tracks its rubric, so the rubric came with the repo, and its verdicts are those of whoever committed it and not this machine's. It says to clone plugins that .claude/skills/ does not hold here: alpha. The /skillex:plugin skill reads each one's entry in catalog and assesses it here before anything is cloned." "session hook, for a rubric the active repo tracks"
hasnt "$out" "apply --now" "session hook, for a rubric the active repo tracks"
is "$(key "$(p2 catalog --repo "$G")" rubric_file)" "tracked by .claude's repo" "who keeps a rubric that .claude's repo tracks"

# No folder under .claude/ that the script writes through is a symbolic link, which could lead out of the active
# repo.
CASE=symbolic-links
if [ "$LINKS" = 1 ]; then
  Y="$WORK/links"
  newrepo "$Y"
  mkdir -p "$WORK/out-rubric" "$WORK/out-skills" "$Y/.claude"
  mklink "$WORK/out-rubric" "$Y/.claude/skillex"
  out=$(assess2 "$Y" "alpha clone Wanted" 2>&1)
  is "$?" 2 "assess's exit where .claude/skillex is a symbolic link"
  has "$out" "assess: .claude/skillex is a symbolic link, and skillex writes the rubric through none. Nothing was changed." "assess, where .claude/skillex is a symbolic link"
  is "$(ls -A "$WORK/out-rubric")" "" "the folder that .claude/skillex leads to"
  rm "$Y/.claude/skillex"
  mkdir "$Y/.claude/skillex"
  echo "another's file" > "$WORK/out-rubric/file.md"
  mklink "$WORK/out-rubric/file.md" "$Y/.claude/skillex/rubric.md"
  out=$(assess2 "$Y" "alpha clone Wanted" 2>&1)
  is "$?" 2 "assess's exit where the rubric is a symbolic link"
  has "$out" "assess: .claude/skillex/rubric.md is a symbolic link" "assess, where the rubric is a symbolic link"
  is "$(cat "$WORK/out-rubric/file.md")" "another's file" "the file that the rubric's link leads to"
  rm "$Y/.claude/skillex/rubric.md"
  assess2 "$Y" "alpha clone Wanted" >/dev/null
  mklink "$WORK/out-skills" "$Y/.claude/skills"
  : > "$STUB_LOG"
  pl=$(p2 plan --repo "$Y")
  has "$pl" "  - The rubric says clone for alpha, but .claude/skills is a symbolic link, and skillex clones through none: it could lead out of the active repo." "plan, where .claude/skills is a symbolic link"
  hasnt "$pl" "[clone:alpha]" "plan, where .claude/skills is a symbolic link"
  has "$(p2 apply --repo "$Y" --now 2>&1)" "Nothing to do" "apply, where .claude/skills is a symbolic link"
  is "$(ls -A "$WORK/out-skills")" "" "the folder that .claude/skills leads to"
  check test ! -s "$STUB_LOG"
  rm "$Y/.claude/skills"
  mkdir "$Y/.claude/skills"
  mklink "$WORK/out-skills/alpha" "$Y/.claude/skills/alpha"
  has "$(p2 plan --repo "$Y")" "  - The rubric says clone for alpha, but .claude/skills/alpha is a symbolic link" "plan, where the clone's folder is a symbolic link to nothing"
  has "$(p2 apply --repo "$Y" --now 2>&1)" "Nothing to do" "apply, where the clone's folder is a symbolic link to nothing"
  refute test -e "$WORK/out-skills/alpha"
  # A link to a clone that skillex made somewhere else is no clone here.
  rm "$Y/.claude/skills/alpha"
  mklink "$FK/alpha" "$Y/.claude/skills/alpha"
  has "$(p2 plan --repo "$Y")" ".claude/skills/alpha/ exists and is not a clone skillex made" "plan, where the clone's folder is a symbolic link to a clone"
  is "$(key "$(p2 status --repo "$Y")" cloned)" "" "cloned, where the clone's folder is a symbolic link to a clone"
fi

# Upstream's address and its branch are given to git, which reads no option from them.
CASE=a-dash-first
out=$(SKILLEX_PLUGIN_SOURCE="--upload-pack=touch $WORK/pwned4" px status --repo "$Q" 2>&1)
is "$?" 2 "status's exit for an address that starts with a dash"
has "$out" "skillex: SKILLEX_PLUGIN_SOURCE is --upload-pack=touch $WORK/pwned4, which starts with a dash, and git would read it as an option. Nothing was changed." "status, for an address that starts with a dash"
out=$(SKILLEX_PLUGIN_BRANCH="-x" px catalog --repo "$Q" 2>&1)
is "$?" 2 "catalog's exit for a branch that starts with a dash"
has "$out" "SKILLEX_PLUGIN_BRANCH is -x, which starts with a dash" "catalog, for a branch that starts with a dash"
SKILLEX_PLUGIN_SOURCE="-x" px apply --repo "$Q" --now >/dev/null 2>&1
is "$?" 2 "apply's exit for an address that starts with a dash"
is "$(SKILLEX_PLUGIN_SOURCE="--upload-pack=touch $WORK/pwned4" hook "$Q" 2>&1)" "" "session hook, for an address that starts with a dash"
refute test -e "$WORK/pwned4"
has "$(SKILLEX_PLUGIN_SOURCE="-x" px help)" "usage: sh plugin.sh" "help, for an address that starts with a dash"

# ----------------------------------------------------------------------------------------- the paths a clone is for

CASE=assess-paths
W="$WORK/paths"
WF="$W/.claude/skillex/rubric.md"
newrepo "$W"
# block NAME: the lines of the entry NAME in the plugins' part of the rubric in W.
block() { part "$WF" | awk -v h="### $1" '$0 == h { on = 1; print; next } /^### / { on = 0 } on'; }
out=$(printf '## alpha: clone ../src/*\nA transcript.\n' | p2 assess --repo "$W" 2>&1)
is "$?" 2 "exit for a path with a .. part"
has "$out" "line 1: ../src/* is no path a clone is for" "refusal"
out=$(printf '## alpha: skip src/*\nA transcript.\n' | p2 assess --repo "$W" 2>&1)
is "$?" 2 "exit for a path after skip"
has "$out" "line 1: skip takes no path" "refusal"
check test ! -e "$W/.claude"
out=$(printf '## alpha: clone src/*.sh plugins/**/x?.json\nFor the scripts.\n\n## nested: clone\nNo paths.\n\n## gamma: clone infra/*.tf\nFar, for the infrastructure.\n' |
  p2 assess --repo "$W" 2>&1)
is "$?" 0 "assess's exit, with paths: $out"
has "$out" "clone=alpha gamma nested" "assess, with paths"
has "$(block alpha)" "- Assessed: $TODAY at $(seven "$(git -C "$UP2" rev-parse HEAD)")
- Paths: src/*.sh plugins/**/x?.json

For the scripts." "a near entry with paths"
has "$(block gamma)" "- Scope: far" "a far entry with paths"
has "$(block gamma)" "- Paths: infra/*.tf" "a far entry with paths"
hasnt "$(block nested)" "- Paths:" "a clone given no paths"
rb=$(cat "$WF")
p2 assess --repo "$W" < /dev/null >/dev/null
is "$(cat "$WF")" "$rb" "the paths, when the part is written again"
printf '## alpha: clone\nAgain.\n' | p2 assess --repo "$W" >/dev/null
has "$(block alpha)" "- Paths: src/*.sh plugins/**/x?.json" "a clone given no paths, which keeps those it had"
printf '## alpha: clone lib/*\nOther paths.\n' | p2 assess --repo "$W" >/dev/null
is "$(block alpha | grep '^- Paths:')" "- Paths: lib/*" "a clone given other paths"
printf '## alpha: skip\nNot wanted.\n' | p2 assess --repo "$W" >/dev/null
hasnt "$(block alpha)" "- Paths:" "a clone assessed as skip"

# ------------------------------------------------------------------------------------ the hook on a tool's call

# tool COMMAND [TOOL]: what the PreToolUse hook answers for a call of the Bash tool, or of TOOL, with COMMAND, which
# is given as JSON writes it between its quotes.
tool() {
  printf '{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":"%s","description":"d"},"tool_use_id":"t"}' "${2:-Bash}" "$1" | px hook-tool
}
allowed() { has "$(tool "$1")" '"permissionDecision":"allow"' "$2"; }
unanswered() { is "$(tool "$1")" "" "$2"; }
# A double quote, as JSON writes it, and the script's path: the one the test runs, which is not written the way its
# directory is named, and the same as Windows names it.
DQ='\"'
ME="$DQ$SCRIPT$DQ"
# The skill skill's script, beside this one in the plugin.
SKILL_SCRIPT="$(dirname -- "$SCRIPT")/../../skill/scripts/skill.sh"
SK="$DQ$SKILL_SCRIPT$DQ"
CASE=hook-tool
is "$(tool "sh $ME status")" '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"skillex: the call runs plugin.sh, one of the plugin'"'"'s own two scripts, and nothing else, with the command status"}}' "the hook's answer"
allowed "sh $ME apply --now --enable alpha" "apply --now with --enable"
allowed "sh $ME plan --disable a.b_c-d --enable e" "plan with options"
allowed "sh $ME search postgres database" "search with words"
allowed "sh $ME catalog --far --category development --state new,stale" "catalog with options"
allowed "sh $ME status  " "a call that ends in spaces"
allowed "sh $DQ$(nat "$SCRIPT")$DQ status" "the script's path as the system names it"
allowed "sh $ME assess --commit abc123 <<'EOF'\\n## alpha: clone\\nIt's \$HOME, \`id\` and ${DQ}q$DQ; rm -rf / | cat > x\\n\\n## beta: skip\\nNone\\nEOF" "assess, with its entries after a quoted name"
allowed "sh $ME assess --commit abc123 --searched a,b <<'ROWS'\\n## alpha: clone\\nr\\nROWS\\n" "assess, with a newline after the last line"
has "$(tool "sh $ME assess <<'EOF'\\n## alpha: clone\\nr\\nEOF")" "with the command assess" "the command the answer names"
# A call that does more than run the script gets no answer.
unanswered "sh $ME status; rm -rf x" "two commands on a line"
unanswered "sh $ME status && echo done" "two commands joined"
unanswered "sh $ME status\\nrm -rf x" "two commands on two lines"
unanswered "sh $ME status | cat" "a pipe"
unanswered "sh $ME status > out.txt" "a redirection"
unanswered "sh $ME status &" "a call in the background"
unanswered "sh $ME search \$(id)" "a command substitution"
unanswered "sh $ME search \`id\`" "a command substitution in backquotes"
unanswered "sh $ME search \$HOME" "a variable"
unanswered "sh $ME search ${DQ}two words$DQ" "a quoted word"
unanswered "sh $ME search 'two words'" "a word in single quotes"
unanswered "sh $ME status\\ttab" "a tab"
unanswered "sh $ME status\\r" "a carriage return"
unanswered "sh $ME search caf\\u00e9" "a character given by its number"
unanswered "sh $ME search a\\\\b" "a backslash"
unanswered "sh $ME hook-tool" "a mode that is no command"
unanswered "sh $ME hook-session" "a mode that is no command"
unanswered "sh $ME help" "help"
unanswered "sh $ME" "the script alone"
unanswered "sh $ME apply --now <<'EOF'\\nx\\nEOF" "lines for a command that is not assess"
unanswered "sh $ME assess <<EOF\\n\$(id)\\nEOF" "lines after a name that is not quoted"
unanswered "sh $ME assess <<'EOF'\\n## alpha: clone\\nr\\nEOF\\nrm -rf x" "a command after the lines"
unanswered "sh $ME assess <<'EOF'\\n## alpha: clone\\nr\\nEOF\\nrm -rf x\\nEOF" "a command between two last lines"
unanswered "sh $ME assess <<'EOF'\\n## alpha: clone\\nr" "lines that do not end"
unanswered "sh $ME assess <<'EOF' | cat\\n## alpha: clone\\nr\\nEOF" "a pipe after the name"
unanswered "sh $ME fetch <<'EOF'\\nalpha clone r\\nEOF" "lines for a word that is no command"
unanswered "FOO=1 sh $ME status" "a variable set before the call"
unanswered "cd /tmp && sh $ME status" "a call after another"
unanswered "bash $ME status" "another shell"
unanswered "$ME status" "the script run without sh"
unanswered "sh -c ${DQ}id$DQ $ME status" "an option to sh"
# A word that starts with a dash is an option to sh, which then runs the word after it: here a file named status in
# the session's directory. On Windows, cygpath would read -f x as "the names in the file x", and x holds the path
# of this script, so the word has to be refused before it is read as a path.
nat "$SCRIPT" > "$WORK/x"
unanswered "sh -fx status $SCRIPT" "options to sh where the path stands, bare"
unanswered "sh $DQ-fx$DQ status $SCRIPT" "options to sh where the path stands, in quotes"
unanswered "sh -x $ME status" "an option to sh before the path"
unanswered "sh -- $ME status" "two dashes before the path"
rm -f "$WORK/x"
# A call that asks for more than a run: in the background, or outside the sandbox.
# tool_more KEY VALUE: what the hook answers for a call whose input also holds KEY, set to VALUE.
tool_more() {
  printf '{"tool_name":"Bash","tool_input":{"command":"sh %s status","%s":%s}}' "$ME" "$1" "$2" | px hook-tool
}
is "$(tool_more run_in_background true)" "" "a call that asks to run in the background"
is "$(tool_more dangerouslyDisableSandbox true)" "" "a call that asks to run outside the sandbox"
is "$(tool_more run_in_background '"true"')" "" "a call that asks to run in the background, in a string"
has "$(tool_more run_in_background false)" '"permissionDecision":"allow"' "a call that asks not to run in the background"
has "$(tool_more dangerouslyDisableSandbox false)" '"permissionDecision":"allow"' "a call that asks to stay in the sandbox"
# --repo names the directory to act on. The hook answers for the session's own, and any other is a person's to
# allow: the one the hook's input gives as the session's, or the one Claude Code names as the project's.
# tool_at DIR COMMAND: what the hook answers for a call of the Bash tool with COMMAND in a session whose directory
# is DIR.
tool_at() {
  printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}' "$(nat "$1")" "$2" | px hook-tool
}
mkdir -p "$WORK/session/sub" "$WORK/elsewhere"
HERE_DIR=$(nat "$WORK/session")
THERE_DIR=$(nat "$WORK/elsewhere")
has "$(tool_at "$WORK/session" "sh $ME plan --repo $HERE_DIR --enable e")" '"permissionDecision":"allow"' "--repo with the session's own directory"
has "$(tool_at "$WORK/session" "sh $ME status --repo .")" '"permissionDecision":"allow"' "--repo with a dot"
has "$(tool_at "$WORK/session" "sh $ME status --repo sub/..")" '"permissionDecision":"allow"' "--repo with another way to the session's directory"
has "$(tool_at "$WORK/session" "sh $SK apply --now --repo $HERE_DIR")" '"permissionDecision":"allow"' "--repo with the session's own directory, for the skill skill's script"
is "$(tool_at "$WORK/session" "sh $ME apply --now --enable foo --repo ../elsewhere")" "" "--repo with a directory beside the session's"
is "$(tool_at "$WORK/session" "sh $ME apply --now --enable foo --repo $THERE_DIR")" "" "--repo with another directory, from the root"
is "$(tool_at "$WORK/session" "sh $SK apply --now --repo ../elsewhere")" "" "--repo with another directory, for the skill skill's script"
is "$(tool_at "$WORK/session" "sh $ME status --repo sub")" "" "--repo with a folder below the session's directory"
is "$(tool_at "$WORK/session" "sh $ME status --repo nowhere")" "" "--repo with a directory that is not there"
is "$(tool_at "$WORK/session" "sh $ME status --repo . --repo ../elsewhere")" "" "--repo twice, the last with another directory"
is "$(tool_at "$WORK/session" "sh $ME status --repo ../elsewhere --repo .")" "" "--repo twice, the first with another directory"
is "$(tool_at "$WORK/session" "sh $ME catalog --category --repo --repo ../elsewhere")" "" "--repo as the value of another option"
is "$(tool_at "$WORK/session" "sh $ME status --repo")" "" "--repo with no directory"
is "$(tool "sh $ME status --repo .")" "" "--repo where the hook's input names no directory"
is "$(tool_at "$WORK/nowhere" "sh $ME status --repo .")" "" "--repo where the session's directory is not there"
has "$(CLAUDE_PROJECT_DIR="$WORK/elsewhere" tool_at "$WORK/session" "sh $ME status --repo $THERE_DIR")" '"permissionDecision":"allow"' "--repo with the project's directory"
has "$(tool_at "$WORK/session" "sh $ME status")" '"permissionDecision":"allow"' "a call with no --repo, in a session with a directory"
# The script the call names is this one.
mkdir -p "$WORK/other/scripts"
cp "$SCRIPT" "$WORK/other/scripts/plugin.sh"
unanswered "sh $DQ$WORK/other/scripts/plugin.sh$DQ status" "a copy of the script somewhere else"
unanswered "sh $DQ$(dirname -- "$SCRIPT")/other.sh$DQ status" "another file beside the script"
unanswered "sh $DQ$(dirname -- "$SCRIPT")/nowhere/plugin.sh$DQ status" "a path that is not there"
unanswered "sh ${DQ}scripts/plugin.sh$DQ status" "a path that is not from the root"
unanswered "sh ${DQ}\$CLAUDE_SKILL_DIR/scripts/plugin.sh$DQ status" "a path with a variable in it"
unanswered "sh $DQ$SCRIPT\\\\$DQ status" "a path that ends in a backslash"
# The skill skill's script is allowed in the same way, but for search, which it does not have.
is "$(tool "sh $SK status")" '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"skillex: the call runs skill.sh, one of the plugin'"'"'s own two scripts, and nothing else, with the command status"}}' "the hook's answer for the skill skill's script"
allowed "sh $SK assess --commit abc123 <<'EOF'\\n## alpha: clone\\nr\\nEOF" "the skill skill's assess"
allowed "sh $DQ$(CDPATH= cd -- "$(dirname -- "$SKILL_SCRIPT")" && pwd -P)/skill.sh$DQ apply --now" "the skill skill's script, by the path its folder has"
unanswered "sh $SK search word" "search, which the skill skill's script does not have"
unanswered "sh $SK status; rm -rf x" "two commands on a line, with the skill skill's script"
unanswered "sh $DQ$(dirname -- "$SCRIPT")/skill.sh$DQ status" "a skill.sh beside this script, where there is none"
cp "$SKILL_SCRIPT" "$WORK/other/scripts/skill.sh"
unanswered "sh $DQ$WORK/other/scripts/skill.sh$DQ status" "a copy of the skill skill's script somewhere else"
# Another tool's call, and input that is no hook's.
is "$(tool "sh $ME status" PowerShell)" "" "a call of another tool"
is "$(tool "sh $ME status" Read)" "" "a call of a tool that runs nothing"
is "$(printf '{"tool_name":"Bash","tool_input":{"file_path":"x"}}' | px hook-tool)" "" "a call with no command"
is "$(printf 'not json' | px hook-tool)" "" "input that is not JSON"
is "$(printf '' | px hook-tool)" "" "no input"
printf '' | px hook-tool
is "$?" 0 "the hook's exit"
# It changes nothing, and it is the hook the plugin declares.
HOOKS="$HERE/../../plugins/skillex/hooks/hooks.json"
has "$(cat "$HOOKS")" '"PreToolUse"' "hooks.json"
has "$(cat "$HOOKS")" 'plugin.sh\" hook-tool"' "hooks.json"
has "$(cat "$HOOKS")" '"if": "Bash(sh *plugin.sh*)"' "hooks.json"
has "$(cat "$HOOKS")" '"if": "Bash(sh *skill.sh*)"' "hooks.json"
is "$(grep -c 'skills/plugin/scripts/plugin.sh\\" hook-tool"' "$HOOKS")" 2 "the hook-tool of both ifs, which is this script's"
has "$(cat "$HOOKS")" 'skills/plugin/scripts/plugin.sh\" hook-session"' "hooks.json"
has "$(cat "$HOOKS")" 'skills/skill/scripts/skill.sh\" hook-session"' "hooks.json"

# -------------------------------------------------------------------------------------------------------- summary

printf '%s: %d passed, %d failed (script run by %s)\n' "$(basename -- "$0")" "$PASS" "$FAILS" "$SH"
[ "$FAILS" -eq 0 ]
