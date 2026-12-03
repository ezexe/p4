#!/bin/sh
# temportal's one script, for sh and awk, with curl to fetch Claude Code's documentation.
#
# A project is a directory with a .claude/ directory, and nothing else is one: not a directory without it, and not the
# home directory, whose .claude/ is Claude Code's own. In .claude/temportal/rubric.md temportal keeps the project's
# rubric of the terms of Claude Code's glossary, https://code.claude.com/docs/en/glossary: each term used or not-used
# in the project, with a brief of the decision and the key and the name of the session that made it, or unassessed
# until a session decides. A term's places are where the project keeps what the term is, such as .claude/skills/ for
# Skill. Agents write to them and keep them current as they work, as they do auto memory, and the hooks see to it.
#
# pull is the best-practices updater. It fetches the glossary and the pages that each term's entry links, which state
# what is best to have for the term, and builds the files: a best-practices file for each term in
# .claude/temportal/best-practices/, with what those pages state and the example files they give, and the directories
# among the places of every term the rubric does not mark not-used. It sets each entry against those pages and marks
# a regression where they changed since the decision, or where the places of a not-used term hold files, and a
# deprecation where the glossary deprecates, renames or retires the term or no longer has it, or where the docs no
# longer name one of its places.
#
# The hooks: session-start points plan files and auto memory into .claude/, records the session's name, and gives the
# model the rubric: the used terms with their places, and what is unassessed, regressed or deprecated. pull runs in the
# background beside it, and fetches the pages when its copy is a day old. prompt records the session's name and when
# its turn began. stop has a turn that wrote into the places of a term the rubric does not mark used record a verdict
# for it, and once a session has it assess what is unassessed or regressed. Each reads its hook's JSON input on stdin,
# prints its JSON output when it has something to say, and exits 0. The model runs status, show, assess and pull, as
# the plugin's rubric skill tells it.
#
# temportal writes only under the project's .claude/: the rubric and the .gitignore beside it, the pages it fetched in
# docs/, the best-practices files, what it keeps of each session in state/, the directories it builds, the
# plansDirectory key of settings.json, the autoMemoryDirectory key of settings.local.json, and a copy of the auto
# memory Claude Code kept for the project before that key sent it to memory/. All of .claude/temportal/ but state/ is
# versioned with the rest of .claude/, so the diff of docs/ and best-practices/ records what changed behind a
# regression. It writes through no symbolic link.

set -u

# Where the pages come from, and how many seconds a fetched copy stands before a session start fetches it again. The
# base may also be a directory that holds the pages, as the tests give it.
DOCS_BASE=${TEMPORTAL_DOCS_BASE:-https://code.claude.com/docs/en}
DOCS_TTL=${TEMPORTAL_DOCS_TTL:-86400}
SCHEMA=https://json.schemastore.org/claude-code-settings.json
# The version of terms.tsv and of what builds it. A terms.tsv of another version is built again from the pages as they
# are kept, so this is raised whenever EXTRA_PLACES or the reading of the pages changes.
TERMS_VERSION=1
# The places that a term's glossary entry does not spell out, each named on a page the entry links: a term's slug, then
# its places. A place that ends in / is a directory, one written file#key is that key of the settings file or of the
# .local.json beside it, and any other is a file. The paths are from the project's root.
EXTRA_PLACES='auto-memory .claude/memory/
plan-mode .claude/plans/
subagent .claude/agents/ .claude/agent-memory/
output-style .claude/output-styles/
verification-loop .claude/workflows/
settings-layers .claude/settings.json .claude/settings.local.json
hook .claude/settings.json#hooks
permission-rule .claude/settings.json#permissions
plugin .claude/settings.json#enabledPlugins
sandboxing .claude/settings.json#sandbox
worktree-isolation .worktreeinclude'
# The places of EXTRA_PLACES that temportal's own settings choose, which no page needs to name.
SET_PLACES='.claude/memory/ .claude/plans/'
NL='
'

SELF=$0
# The script as the notes name it: under the plugin's root when Claude Code gave one, and as it was run otherwise.
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then CMD_PATH="$CLAUDE_PLUGIN_ROOT/scripts/temportal.sh"; else CMD_PATH=$SELF; fi
# Git for Windows brings cygpath with its sh, and no other system this script meets has it.
if command -v cygpath >/dev/null 2>&1; then ON_WINDOWS=1; else ON_WINDOWS=0; fi

# ------------------------------------------------------------------------------------------------ small tools

say() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$*" >&2; }

# native PATH: the form the system's own programs read, which is E:/x on Windows and the path itself elsewhere.
native() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -m "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

# to_slashes PATH: SL is PATH with each backslash made a slash. It forks nothing, since the hooks that call it run on
# every prompt.
to_slashes() {
  SL=$1
  while :; do
    case $SL in
      *\\*) SL="${SL%%\\*}/${SL#*\\}" ;;
      *) return 0 ;;
    esac
  done
}

# flat PAGE: FL is the name under which PAGE is kept in docs/, with each / of it made __.
flat() {
  FL=$1
  while :; do
    case $FL in
      */*) FL="${FL%%/*}__${FL#*/}" ;;
      *) return 0 ;;
    esac
  done
}

# now: NOW is the time in seconds since 1970, from bash's own clock where there is one, and TODAY the date where the
# user is, as the rubric and the best-practices files write it.
now() {
  NOW=${EPOCHSECONDS:-$(date +%s)}
  TODAY=$(date +%Y-%m-%d)
}

# What a run holds, which cleanup lets go of however the run ends.
LOCK_PULL=
LOCK_RUBRIC=
TMPD=
cleanup() {
  [ -n "$LOCK_RUBRIC" ] && rmdir "$LOCK_RUBRIC" 2>/dev/null
  [ -n "$LOCK_PULL" ] && rmdir "$LOCK_PULL" 2>/dev/null
  [ -n "$TMPD" ] && rm -rf "$TMPD"
  LOCK_RUBRIC= LOCK_PULL= TMPD=
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

# lock DIR [WAIT]: whether DIR could be made, as a lock that one run holds, trying for up to WAIT seconds. A lock older
# than ten minutes was left by a run that died, and is taken.
lock() {
  lk_n=${2:-0}
  while ! mkdir "$1" 2>/dev/null; do
    if [ -n "$(find "$1" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then
      rmdir "$1" 2>/dev/null || return 1
      continue
    fi
    [ "$lk_n" -gt 0 ] || return 1
    lk_n=$((lk_n - 1))
    sleep 1
  done
}

# mk_tmp: TMPD is a directory of this run's own, removed when the run ends.
mk_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/temportal.XXXXXX") || { TMPD=; return 1; }
}

# add_lines FILE MARKER LINE...: each LINE that FILE lacks becomes one of its last lines, after MARKER when FILE lacks
# that too. It fails when FILE had every LINE already.
add_lines() {
  al_f=$1
  al_m=$2
  shift 2
  al_want=$(printf '%s\n' "$@")
  al_miss=$al_want
  if [ -f "$al_f" ]; then
    al_miss=$(T_WANT=$al_want LC_ALL=C awk '
      BEGIN { n = split(ENVIRON["T_WANT"], w, "\n") }
      { sub(/\r$/, ""); have[$0] = 1 }
      END { for (i = 1; i <= n; i++) if (w[i] != "" && !(w[i] in have)) print w[i] }' "$al_f")
  fi
  [ -n "$al_miss" ] || return 1
  mkdir -p "${al_f%/*}" || return 1
  {
    if [ -s "$al_f" ] && [ -n "$(tail -c 1 "$al_f")" ]; then echo; fi
    if [ ! -f "$al_f" ] || ! grep -Fxq -- "$al_m" "$al_f"; then say "$al_m"; fi
    say "$al_miss"
  } >> "$al_f"
}

# is_link PATH...: whether one of the PATHs is a symbolic link, the first of which LINK then names. A write through a
# link lands wherever the link points, which whoever made the project chose, so temportal writes through none.
is_link() {
  for LINK in "$@"; do
    [ -L "$LINK" ] && return 0
  done
  LINK=
  return 1
}

# links_in DIR: whether DIR is a symbolic link or holds one at any depth, the first of which LINK then names.
links_in() {
  LINK=$1
  [ -L "$1" ] && return 0
  LINK=
  [ -d "$1" ] || return 1
  LINK=$(find "$1" -type l 2>/dev/null | head -n 1)
  [ -n "$LINK" ]
}

# json_set FILE KEY VALUE: FILE, a JSON object, with KEY set to the string VALUE: replaced where FILE has KEY, and added
# as its first member where it does not. A FILE that is missing, or that holds an empty object, is written whole. VALUE
# is written as JSON writes a string, so a quote or a backslash in it stays part of the value and adds no key. The new
# text goes to a file beside FILE that this run creates itself, and nothing is written when FILE is a link.
json_set() {
  is_link "$1" && return 1
  js_t="$1.temportal"
  # Whatever has that name already, a link too, is removed, and with -C the shell creates the file or fails.
  rm -f "$js_t" 2>/dev/null
  (set -C; : > "$js_t") 2>/dev/null || return 1
  if [ ! -f "$1" ] || [ -z "$(tr -d ' \t\r\n{}' < "$1")" ]; then
    T_K=$2 T_V=$3 LC_ALL=C awk "$LIB_AWK"'
      BEGIN { printf "{\n  \"%s\": \"%s\"\n}\n", ENVIRON["T_K"], jesc(ENVIRON["T_V"]); exit }' >> "$js_t" &&
      mv -f "$js_t" "$1" && return 0
    rm -f "$js_t"
    return 1
  fi
  T_K=$2 T_V=$3 LC_ALL=C awk "$LIB_AWK"'
    BEGIN { k = ENVIRON["T_K"]; v = jesc(ENVIRON["T_V"]); re = "\"" k "\"[ \t]*:[ \t]*\"([^\"\\\\]|\\\\.)*\"" }
    { line[NR] = $0; if (!at && match($0, re)) at = NR }
    END {
      for (i = 1; i <= NR; i++) {
        s = line[i]
        if (at && i == at) {
          match(s, re)
          s = substr(s, 1, RSTART - 1) "\"" k "\": \"" v "\"" substr(s, RSTART + RLENGTH)
        } else if (!at && !done && (j = index(s, "{"))) {
          s = substr(s, 1, j) "\n  \"" k "\": \"" v "\"," substr(s, j + 1)
          done = 1
        }
        print s
      }
    }' "$1" >> "$js_t" && mv -f "$js_t" "$1" && return 0
  rm -f "$js_t"
  return 1
}

# ------------------------------------------------------------------------------------------- where the project is

# locate DIR [up]: P is the project DIR is in and C its .claude/, with the paths of temportal's files beside them. A
# project's .claude/ is a directory of its own, not a link to one. Claude Code reads a session's .claude/settings.json
# from the directory the session started in and from no directory above it, so the project is DIR itself, or the
# directory whose .claude/ DIR is in, as a worktree under .claude/worktrees/ is; a .claude/ further up belongs to
# another project, which a hook leaves alone. With up, as the commands give it, the project is the nearest directory
# at or above DIR with a .claude/, so they can be run from below the project's directory. Claude Code's own directory,
# ${CLAUDE_CONFIG_DIR:-~/.claude}, is no project's .claude/, the home directory is no project, and nothing inside
# Claude Code's directory is one, so locate fails for all of them. It forks nothing.
locate() {
  to_slashes "$1"
  lo_d=${SL%/}
  [ -n "$lo_d" ] || lo_d=/
  lo_any=${2:-}
  lo_global=${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}
  lo_may=1
  P=
  while :; do
    if [ "$lo_d" -ef "$lo_global" ]; then P=; return 1; fi
    if [ -n "${HOME:-}" ] && [ "$lo_d" -ef "$HOME" ]; then break; fi
    if [ -z "$P" ] && [ -n "$lo_may" ] && [ -d "$lo_d/.claude" ] && [ ! -L "$lo_d/.claude" ]; then
      if [ "$lo_d/.claude" -ef "$lo_global" ]; then return 1; fi
      P=$lo_d
    fi
    # The walk goes on above the project, only to fail when it meets Claude Code's directory.
    case $lo_d in */.claude) lo_may=1 ;; *) lo_may=$lo_any ;; esac
    case $lo_d in */*) lo_up=${lo_d%/*} ;; *) break ;; esac
    [ -n "$lo_up" ] || lo_up=/
    [ "$lo_up" != "$lo_d" ] || break
    # A drive alone, as E: is, names no directory, so the walk ends above it.
    case $lo_up in *:) break ;; esac
    lo_d=$lo_up
  done
  [ -n "$P" ] || return 1
  C="$P/.claude"
  T="$C/temportal"
  DOCS="$T/docs"
  STATE="$T/state"
  BP="$T/best-practices"
  RUBRIC="$T/rubric.md"
  TERMS="$DOCS/terms.tsv"
  return 0
}

# project: the project of a command the model runs, found from where the session started, or from the working
# directory when no session gave one.
project() {
  if locate "${CLAUDE_PROJECT_DIR:-$PWD}" up; then return 0; fi
  warn "temportal: no project here: neither ${CLAUDE_PROJECT_DIR:-$PWD} nor a directory above it has a .claude/ directory."
  return 1
}

# hook_project DIR: the project of a hook, from the directory Claude Code names the project's, or else DIR.
hook_project() {
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then locate "$CLAUDE_PROJECT_DIR"; else locate "${1:-$PWD}"; fi
}

# ready: .claude/temportal/ holds no symbolic link, and has its docs/, state/ and best-practices/ directories and the
# .gitignore that keeps state/ out of every repository, so the rest is versioned with .claude/. It fails, with LINK
# the link, when one is there.
ready() {
  if links_in "$T"; then return 1; fi
  mkdir -p "$DOCS" "$STATE" "$BP" 2>/dev/null || return 1
  add_lines "$T/.gitignore" "# what temportal keeps of each session, which no repository versions" /state/ || :
  return 0
}

# terms_ok: whether terms.tsv is there, of this version.
terms_ok() {
  [ -f "$TERMS" ] || return 1
  to_first=
  IFS= read -r to_first < "$TERMS" || return 1
  [ "$to_first" = "#v$TERMS_VERSION" ]
}

# hook_in KEY...: H1 to H4 are the string values of up to four KEYs of the hook's JSON input, which is read from stdin,
# with a path's backslashes made slashes, and STOPPING is 1 when its stop_hook_active is true. H1, the session's key,
# is emptied unless it is one.
hook_in() {
  hi_out=$(LC_ALL=C awk -v keys="$*" "$LIB_AWK"'
    { s = s $0 "\n" }
    END {
      n = split(keys, k, " ")
      for (i = 1; i <= 4; i++) {
        v = i <= n ? jfield(s, k[i]) : ""
        if (k[i] == "cwd" || k[i] ~ /_path$/) gsub(/\\/, "/", v)
        print v
      }
      print (jtrue(s, "stop_hook_active") ? 1 : 0)
    }')
  { IFS= read -r H1; IFS= read -r H2; IFS= read -r H3; IFS= read -r H4; IFS= read -r STOPPING; } <<EOF
$hi_out
EOF
  case $H1 in *[!A-Za-z0-9_-]*) H1= ;; esac
}

# emit EVENT CONTEXT [SYSTEM]: the hook output that gives CONTEXT to the model, as the additionalContext of EVENT, and
# SYSTEM to the user, as a systemMessage. Either may be empty, and with both empty nothing is printed.
emit() {
  [ -n "$2${3:-}" ] || return 0
  T_CTX=$2 T_SYS=${3:-} LC_ALL=C awk -v event="$1" "$LIB_AWK"'
    BEGIN {
      out = ""
      if (ENVIRON["T_SYS"] != "") out = "\"systemMessage\":\"" jesc(ENVIRON["T_SYS"]) "\""
      if (ENVIRON["T_CTX"] != "")
        out = out (out != "" ? "," : "") "\"hookSpecificOutput\":{\"hookEventName\":\"" event "\",\"additionalContext\":\"" jesc(ENVIRON["T_CTX"]) "\"}"
      print "{" out "}"
      exit
    }'
}

# claude_files [MARK]: the files under .claude/, a path from .claude/ a line, apart from what is inside a git
# repository's own directory, inside temportal's directory, and inside a worktree under .claude/worktrees/, where each
# worktree is listed itself. With MARK, only those changed since MARK was.
claude_files() {
  if [ -n "${1:-}" ]; then
    (cd "$C" && find . -path './worktrees/*' -prune -newer "$1" -print -o \( -name '*.git' -o -path ./temportal \) -prune \
      -o -type f -newer "$1" -print) 2>/dev/null
  else
    (cd "$C" && find . -path './worktrees/*' -prune -print -o \( -name '*.git' -o -path ./temportal \) -prune \
      -o -type f -print) 2>/dev/null
  fi
}

# run_eval PROGRAM [VAR=VALUE...]: PROGRAM, with the library and EVAL_AWK before it, run over the project with the
# environment it reads, and any VAR=VALUE beside it.
run_eval() {
  re_prog=$1
  shift
  env T_TERMS="$TERMS" T_RUBRIC="$RUBRIC" T_P="$P" T_CMD="$CMD_PATH" T_WIN="$ON_WINDOWS" "$@" \
    LC_ALL=C awk "$LIB_AWK$EVAL_AWK$re_prog"
}

# ------------------------------------------------------------------------------------------------- awk library

# LIB_AWK is the awk that the other programs share. Every program runs with LC_ALL=C, so it reads bytes.
LIB_AWK='
BEGIN {
  for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i
  DOCS_URL = "https://code.claude.com/docs/en/"
  RUBRIC_REL = ".claude/temportal/rubric.md"
  BP_REL = ".claude/temportal/best-practices/"
}

# hex4 H: the number that four hex digits write, or 32, a space, when they are not four hex digits.
function hex4(h,    i, v, d) {
  if (length(h) < 4) return 32
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1)))
    if (d == 0) return 32
    v = v * 16 + d - 1
  }
  return v
}

function utf8(c) {
  if (c < 32 || c == 127) return " "
  if (c < 128) return sprintf("%c", c)
  if (c < 2048) return sprintf("%c%c", 192 + int(c / 64), 128 + c % 64)
  if (c >= 55296 && c <= 57343) return "?"
  return sprintf("%c%c%c", 224 + int(c / 4096), 128 + int(c / 64) % 64, 128 + c % 64)
}

# jstr S P: the JSON string whose text starts at P in S, just after its opening quote, unescaped. An escaped control
# character is a space.
function jstr(s, p,    n, out, from, c, d) {
  n = length(s)
  out = ""
  from = p
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") return out substr(s, from, p - from)
    if (c == "\\") {
      out = out substr(s, from, p - from)
      d = substr(s, p + 1, 1)
      if (d == "u") {
        out = out utf8(hex4(substr(s, p + 2, 4)))
        p += 6
      } else {
        if (d == "n" || d == "t" || d == "r" || d == "b" || d == "f") out = out " "
        else out = out d
        p += 2
      }
      from = p
      continue
    }
    p++
  }
  return out substr(s, from)
}

# jfield S KEY: the string value of the first "KEY": "..." in S. Inside a JSON string every quote is written \", so
# the first match is a real key and never text inside another value.
function jfield(s, key) {
  if (!match(s, "\"" key "\"[ \t\r\n]*:[ \t\r\n]*\"")) return ""
  return jstr(s, RSTART + RLENGTH)
}

function jtrue(s, key) { return match(s, "\"" key "\"[ \t\r\n]*:[ \t\r\n]*true") > 0 }

# jesc S: S as the text of a JSON string, without its quotes.
function jesc(s,    out, c) {
  out = ""
  while (match(s, /[\\"\001-\037]/)) {
    out = out substr(s, 1, RSTART - 1)
    c = substr(s, RSTART, 1)
    if (c == "\\") out = out "\\\\"
    else if (c == "\"") out = out "\\\""
    else if (c == "\n") out = out "\\n"
    else if (c == "\t") out = out "\\t"
    else out = out " "
    s = substr(s, RSTART + 1)
  }
  return out s
}

function hex8(h) { return sprintf("%04x%04x", int(h / 65536), h % 65536) }

# hreset K, hline K LINE and hdone K: a hash kept under K, of the lines it is given, each with its runs of white space
# made one space and with none at its ends, and with the lines left empty left out, so that a page whose text did not
# change hashes the same however it was laid out. hdone is eight hex digits, from two 32-bit string hashes, so every
# awk computes the same ones.
function hreset(k) { HA[k] = 5381; HB[k] = 0 }
function hline(k, line,    i, n, a, b, c) {
  gsub(/[ \t\r]+/, " ", line)
  sub(/^ /, "", line)
  sub(/ $/, "", line)
  if (line == "") return
  line = line "\n"
  a = HA[k]
  b = HB[k]
  n = length(line)
  for (i = 1; i <= n; i++) {
    c = ORD[substr(line, i, 1)]
    a = (a * 33 + c) % 4294967296
    b = (b * 65599 + c) % 4294967296
  }
  HA[k] = a
  HB[k] = b
}
function hdone(k) { return substr(hex8(HA[k]), 5) substr(hex8(HB[k]), 5) }

# thash T: the hash of the text T, as hline makes it.
function thash(t,    n, L, i) {
  hreset("\001")
  n = split(t, L, "\n")
  for (i = 1; i <= n; i++) hline("\001", L[i])
  return hdone("\001")
}

# native P: P in the form every shell on the system reads, which on Windows is E:/x for /e/x and for E:\x.
function native(p) {
  gsub(/\\/, "/", p)
  if (ENVIRON["T_WIN"] == 1 && p ~ /^\/[A-Za-z]\//) p = toupper(substr(p, 2, 1)) ":" substr(p, 3)
  return p
}

function cmdline() { return "sh \"" native(ENVIRON["T_CMD"]) "\"" }

function trimnl(s) {
  sub(/^\n+/, "", s)
  sub(/\n+$/, "", s)
  return s
}

function slurp(f,    line, t) {
  t = ""
  while ((getline line < f) > 0) t = t line "\n"
  close(f)
  return t
}

# clip S N: S on one line, cut to N characters.
function clip(s, n) {
  gsub(/[\001-\037\177]+/, " ", s)
  if (length(s) > n) s = substr(s, 1, n - 3) "..."
  return s
}

# safe S: S as a note may name it: a term, cut at 80 characters, with each character that a term is not written with
# made a ?. Only text from the docs and the rubric passes through it, and the rubric can come from anyone.
function safe(s) {
  s = clip(s, 80)
  gsub(/[^A-Za-z0-9 ._(),`\/:+-]/, "?", s)
  return s
}

# safepath S: S as a note may name a path: cut at 100 characters, with each character that is not a letter, a digit or
# one of . _ / @ + - made a ?. A file is named by whoever wrote it.
function safepath(s) {
  s = clip(s, 100)
  gsub(/[^A-Za-z0-9._\/@+-]/, "?", s)
  return s
}

function norm(s) {
  s = tolower(s)
  gsub(/`/, "", s)
  gsub(/[ \t]+/, " ", s)
  sub(/^ /, "", s)
  sub(/ $/, "", s)
  return s
}

# slug S: the anchor the pages give the heading S: lower case, with what is between a link'\''s brackets kept and its
# address dropped, and each run of characters other than a letter, a digit or a / made one -.
function slug(s) {
  s = tolower(s)
  gsub(/\]\([^)]*\)/, "", s)
  gsub(/[`\[\]]/, "", s)
  gsub(/[^a-z0-9\/]+/, "-", s)
  gsub(/^-+|-+$/, "", s)
  return s
}

function ctx(event, t) {
  print "{\"hookSpecificOutput\":{\"hookEventName\":\"" event "\",\"additionalContext\":\"" jesc(t) "\"}}"
}
'

# GLOSSARY_AWK reads the glossary page and prints a line for each of its terms: T, then the term, its slug, the places
# its entry names in the project, the pages its entry links, each page or page#anchor, and the sentence in which the
# entry says the term is deprecated or being retired, when it says so. Then a line for each row of its table of
# deprecated and renamed terms: D, then the old term, the name it is now called, that name's slug, the notes, and the
# paths the notes name.
GLOSSARY_AWK='
function addplace(p) {
  if (p in PL) return
  PL[p] = 1
  places = places (places == "" ? "" : " ") p
}

# place TOK: the place in the project that the backticked TOK names, if it names one: a directory under .claude/, for
# a path into one; a file of .claude/ that instructions are written in; a file at the root, written ./file; or a
# dotfile at the root.
function place(tok,    t) {
  if (tok ~ /^~/) return
  t = tok
  sub(/^\.\//, "", t)
  if (match(t, /^\.claude\/[A-Za-z0-9_-]+\//)) addplace(substr(t, 1, RLENGTH))
  else if (t ~ /^\.claude\/[A-Za-z0-9_-]+\.md$/) addplace(t)
  else if (tok ~ /^\.\/[A-Za-z0-9_-]+\.[A-Za-z]+$/) addplace(t)
  else if (t ~ /^\.[a-z][a-z0-9-]*(\.[a-z0-9]+)*$/ && t != ".claude") addplace(t)
}

# addlink U: the page that U links, when U is a page of the docs, with its anchor when it has one.
function addlink(u,    i, pg, anc, key) {
  if (index(u, DOCS_URL) != 1) return
  u = substr(u, length(DOCS_URL) + 1)
  anc = ""
  if ((i = index(u, "#")) > 0) {
    anc = tolower(substr(u, i + 1))
    u = substr(u, 1, i - 1)
  }
  sub(/\.md$/, "", u)
  if (u !~ /^[a-z0-9][a-z0-9-]*(\/[a-z0-9][a-z0-9-]*)*$/) return
  if (anc !~ /^[a-z0-9][a-z0-9\/_-]*$/) anc = ""
  key = u (anc != "" ? "#" anc : "")
  if (key in LK) return
  LK[key] = 1
  links = links (links == "" ? "" : " ") key
}

# scan LINE: the places and the links of LINE. place matches on its own, so where each match ends is kept apart.
function scan(line,    s, at, len) {
  s = line
  while (match(s, /`[^`]+`/)) {
    at = RSTART
    len = RLENGTH
    place(substr(s, at + 1, len - 2))
    s = substr(s, at + len)
  }
  s = line
  while (match(s, /\]\([^) ]+\)/)) {
    at = RSTART
    len = RLENGTH
    addlink(substr(s, at + 2, len - 3))
    s = substr(s, at + len)
  }
}

function unlink(s,    out, t) {
  out = ""
  while (match(s, /\[[^]]*\]\([^)]*\)/)) {
    t = substr(s, RSTART, RLENGTH)
    sub(/\]\([^)]*\)$/, "", t)
    out = out substr(s, 1, RSTART - 1) substr(t, 2)
    s = substr(s, RSTART + RLENGTH)
  }
  return out s
}

function trim(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
}

# retired T: the sentence of T that says its term is deprecated, retired or no longer to be had.
function retired(t,    n, S, i) {
  gsub(/\n/, " ", t)
  n = split(t, S, /\.[ \t]+/)
  for (i = 1; i <= n; i++)
    if (tolower(S[i]) ~ /deprecated|being retired|is retired|no longer (available|supported|recommended)/) {
      S[i] = trim(unlink(S[i]))
      sub(/\.$/, "", S[i])
      return clip(S[i] ".", 200)
    }
  return ""
}

function flush() {
  if (name != "") print "T\t" clip(name, 80) "\t" sl "\t" places "\t" links "\t" retired(text)
  name = ""
}

# start H: the term whose heading is H, which is a place of its own when it is a file at the root, as CLAUDE.md is.
function start(h,    bare) {
  name = h
  sl = slug(h)
  text = ""
  places = ""
  links = ""
  split("", PL)
  split("", LK)
  bare = h
  gsub(/`/, "", bare)
  if (bare ~ /^[A-Za-z0-9_-]+\.[A-Za-z]+$/) addplace(bare)
}

function row(line,    n, c, old, now, nsl, notes, toks, s, t) {
  if (line ~ /^\|[ \t:|-]+$/) return
  if (++rows == 1) return
  n = split(line, c, "|")
  old = trim(unlink(c[2]))
  now = trim(c[3])
  notes = trim(c[4])
  if (old == "") return
  nsl = ""
  if (match(now, /\]\(#[^)]+\)/)) nsl = substr(now, RSTART + 3, RLENGTH - 4)
  now = trim(unlink(now))
  if (nsl == "") nsl = slug(now)
  toks = ""
  s = notes
  while (match(s, /`[^`]+`/)) {
    t = substr(s, RSTART + 1, RLENGTH - 2)
    sub(/^\.\//, "", t)
    if (t ~ /^\.?[A-Za-z0-9_.\/-]+$/) toks = toks (toks == "" ? "" : " ") t
    s = substr(s, RSTART + RLENGTH)
  }
  print "D\t" clip(old, 120) "\t" clip(now, 80) "\t" nsl "\t" clip(unlink(notes), 200) "\t" toks
}

{ sub(/\r$/, "") }
/^[ \t>]*(```|~~~)/ { fence = !fence; if (name != "") text = text $0 "\n"; next }
fence { if (name != "") text = text $0 "\n"; next }
/^#+ / {
  match($0, /^#+/)
  lv = RLENGTH
  h = substr($0, lv + 2)
  sub(/[ \t]+#*[ \t]*$/, "", h)
  if (lv <= 2) {
    flush()
    letters = lv == 2 && h ~ /^[A-Z]$/
    table = lv == 2 && slug(h) == "deprecated-and-renamed-terms"
    rows = 0
    next
  }
  if (lv == 3) {
    flush()
    if (letters) start(h)
    next
  }
}
/^\*\*\*[ \t]*$/ { flush(); letters = 0; next }
table && /^\|/ { row($0); next }
name != "" { text = text $0 "\n"; scan($0) }
END { flush() }
'

# BUILD_AWK reads the glossary's lines from GLOSSARY_AWK, in T_GLOSSARY, and the pages, the glossary among them, each a
# file named for its page. It prints terms.tsv: after its version, a line for each term, with its name, slug, places,
# sources and deprecations between tabs. A source is the term's entry in the glossary, a section that an anchored
# link of the entry names, a whole page that a link names, or a section of the best-practices page that names one of
# the term's places, each written source=hash, with gone for the hash when its page lacks the section and unfetched
# when the page could not be fetched. Into the directory T_BP it writes a best-practices file for each term, with
# what those sources state and the example files that its pages give for the term's places.
BUILD_AWK='
function opensec(key, lv) {
  OPEN[key] = lv
  SEC[key] = ""
  GOT[key] = 1
}
function closesecs(lv,    k) { for (k in OPEN) if (OPEN[k] >= lv) delete OPEN[k] }

# blocktitle INFO: the title a fence line gives its block, such as .claude/settings.json in ```json .claude/settings.json.
function blocktitle(info,    n, w, i) {
  sub(/^[ \t>]*(```|~~~)/, "", info)
  n = split(info, w, /[ \t]+/)
  for (i = 2; i <= n; i++) {
    if (w[i] ~ /[={}]/ || w[i] == "wrap" || w[i] == "expandable" || w[i] == "lines") continue
    return w[i]
  }
  return ""
}

# projpath T: whether T is a path in a project.
function projpath(t) {
  sub(/^\.\//, "", t)
  return t ~ /^\.claude\/[A-Za-z0-9_.\/<>-]+$/ || t ~ /^(CLAUDE|AGENTS|CLAUDE\.local)\.md$/ || t ~ /^\.(mcp\.json|worktreeinclude)$/
}

function heading(line,    lv, h, s) {
  match(line, /^#+/)
  lv = RLENGTH
  h = substr(line, lv + 2)
  sub(/[ \t]+#*[ \t]*$/, "", h)
  s = slug(h)
  closesecs(lv)
  if (((PG "#" s) in WANT) && !((PG "#" s) in GOT)) {
    opensec(PG "#" s, lv)
    SECH[PG "#" s] = h
  }
  lead = 0
  if (lv == 1 && TITLE[PG] == "") {
    TITLE[PG] = h
    lead = 1
  } else if (lv == 2) OUTL[PG] = OUTL[PG] (OUTL[PG] == "" ? "" : "; ") h
  if (PG == "best-practices") {
    leaf = s
    if (!(s in LEAFT)) {
      LEAFT[s] = ""
      LEAFH[s] = h
      LORD[++NLEAF] = s
    }
  }
}

function feed(line,    k) {
  for (k in OPEN) SEC[k] = SEC[k] line "\n"
  if (PG in WHOLE) hline(PG, line)
  if (lead && LEADN[PG] < 40) {
    LEAD[PG] = LEAD[PG] line "\n"
    LEADN[PG]++
  }
  if (PG == "best-practices" && leaf != "") LEAFT[leaf] = LEAFT[leaf] line "\n"
  if (PG == "claude-directory") DIRTEXT = DIRTEXT line "\n"
}

function endpage(    k) {
  for (k in OPEN) delete OPEN[k]
  if (PG in WHOLE) PH[PG] = hdone(PG)
}

BEGIN {
  f = ENVIRON["T_GLOSSARY"]
  while ((getline line < f) > 0) {
    n = split(line, a, "\t")
    if (a[1] == "T") {
      NT++
      TN[NT] = a[2]; TS[NT] = a[3]; TPL[NT] = a[4]; TL[NT] = a[5]; TR[NT] = a[6]
      BYS[a[3]] = NT
      BYN[norm(a[2])] = NT
      WANT["glossary#" a[3]] = 1
      m = split(a[5], L, " ")
      for (i = 1; i <= m; i++) {
        if (index(L[i], "#")) WANT[L[i]] = 1
        else WHOLE[L[i]] = 1
      }
    } else if (a[1] == "D") {
      ND++
      DOLD[ND] = a[2]; DNOW[ND] = a[3]; DNSL[ND] = a[4]; DNOTES[ND] = a[5]; DTOK[ND] = " " a[6] " "
    }
  }
  close(f)
  for (p in WHOLE) hreset(p)
  n = split(ENVIRON["T_EXTRA"], X, "\n")
  for (k = 1; k <= n; k++) {
    m = split(X[k], w, " ")
    if (!(w[1] in BYS)) continue
    i = BYS[w[1]]
    for (j = 2; j <= m; j++) {
      if (index(" " TPL[i] " ", " " w[j] " ")) continue
      TPL[i] = TPL[i] (TPL[i] == "" ? "" : " ") w[j]
      XP[i, w[j]] = 1
    }
  }
  split(ENVIRON["T_SET"], w, " ")
  for (k in w) SETP[w[k]] = 1
}

FNR == 1 {
  endpage()
  PG = FILENAME
  sub(/^.*\//, "", PG)
  sub(/\.md$/, "", PG)
  gsub(/__/, "/", PG)
  FETCHED[PG] = 1
  fence = 0
  inblk = 0
  lead = 0
  leaf = ""
}
{
  line = $0
  sub(/\r$/, "", line)
  isfence = line ~ /^[ \t>]*(```|~~~)/
  if (!fence && !isfence && line ~ /^#+ /) heading(line)
  feed(line)
  if (isfence) {
    if (!fence) {
      fence = 1
      bt = blocktitle(line)
      sub(/^\.\//, "", bt)
      inblk = bt != "" && projpath(bt)
      if (inblk) {
        BN[PG]++
        BT[PG, BN[PG]] = bt
        BB[PG, BN[PG]] = line "\n"
      }
    } else {
      fence = 0
      if (inblk) BB[PG, BN[PG]] = BB[PG, BN[PG]] line "\n"
      inblk = 0
    }
  } else if (fence && inblk) BB[PG, BN[PG]] = BB[PG, BN[PG]] line "\n"
}

# hasplace I T: whether T, a path, is one of the places of term I or lies in one of its directories.
function hasplace(i, t,    n, PLC, k) {
  n = split(TPL[i], PLC, " ")
  for (k = 1; k <= n; k++) {
    if (index(PLC[k], "#")) continue
    if (PLC[k] == t || (PLC[k] ~ /\/$/ && index(t, PLC[k]) == 1)) return 1
  }
  return 0
}

# toks T: the paths that text T names, in backticks or as the titles of its blocks, between spaces.
function toks(t,    s, out, x, n, L, k) {
  out = " "
  s = t
  while (match(s, /`[^`]+`/)) {
    x = substr(s, RSTART + 1, RLENGTH - 2)
    sub(/^\.\//, "", x)
    out = out x " "
    s = substr(s, RSTART + RLENGTH)
  }
  n = split(t, L, "\n")
  for (k = 1; k <= n; k++)
    if (L[k] ~ /^[ \t>]*(```|~~~)/ && (x = blocktitle(L[k])) != "") {
      sub(/^\.\//, "", x)
      out = out x " "
    }
  return out
}

# leafhit I S: whether the section S of the best-practices page names one of the places of term I. A key place is
# named when the section names its file and holds its key in quotes.
function leafhit(i, s,    n, PLC, k, p, f, key) {
  n = split(TPL[i], PLC, " ")
  for (k = 1; k <= n; k++) {
    p = PLC[k]
    if (index(p, "#")) {
      f = substr(p, 1, index(p, "#") - 1)
      key = substr(p, index(p, "#") + 1)
      if (index(LTOK[s], " " f " ") && index(LEAFT[s], "\"" key "\"")) return 1
    } else if (p ~ /\/$/) {
      if (index(LTOK[s], " " p)) return 1
    } else if (index(LTOK[s], " " p " ")) return 1
  }
  return 0
}

function deps(i,    j, hit, out, n, PLC, k) {
  out = ""
  for (j = 1; j <= ND; j++) {
    hit = DNSL[j] == TS[i] || norm(DNOW[j]) == norm(TN[i]) || norm(DNOW[j]) == norm(TN[i]) "s"
    n = split(DTOK[j], PLC, " ")
    for (k = 1; k <= n && !hit; k++) if (hasplace(i, PLC[k])) hit = 1
    if (hit) out = out (out == "" ? "" : " | ") DOLD[j] ", now called " DNOW[j] (DNOTES[j] != "" ? ": " DNOTES[j] : "")
  }
  if (TR[i] != "") out = out (out == "" ? "" : " | ") "the glossary says: " TR[i]
  if (DIRTEXT != "") {
    n = split(TPL[i], PLC, " ")
    for (k = 1; k <= n; k++)
      if (((i, PLC[k]) in XP) && !(PLC[k] in SETP) && !index(PLC[k], "#") && !index(DIRTEXT, PLC[k]))
        out = out (out == "" ? "" : " | ") "the docs no longer name " PLC[k]
  }
  gsub(/\t/, " ", out)
  return out
}

function url(key,    i) {
  if ((i = index(key, "#")) > 0) return DOCS_URL substr(key, 1, i - 1) ".md#" substr(key, i + 1)
  return DOCS_URL key ".md"
}

# body T: the text of a section without its heading line.
function body(t) {
  sub(/^[^\n]*\n/, "", t)
  return trimnl(t)
}

function fname(s) {
  gsub(/\//, "-", s)
  return s
}

function build(i,    src, n, L, k, key, pg, h, dep, f, m, PLC, b, s, today, BL, nb) {
  today = ENVIRON["T_TODAY"]
  src = "glossary#" TS[i] "=" thash(SEC["glossary#" TS[i]])
  n = split(TL[i], L, " ")
  for (k = 1; k <= n; k++) {
    key = L[k]
    pg = key
    sub(/#.*/, "", pg)
    if (!(pg in FETCHED)) h = "unfetched"
    else if (index(key, "#")) h = (key in SEC) ? thash(SEC[key]) : "gone"
    else h = PH[pg]
    src = src " " key "=" h
  }
  nb = 0
  for (k = 1; k <= NLEAF; k++) {
    s = LORD[k]
    if (("best-practices#" s) in LK_ || !leafhit(i, s)) continue
    BL[++nb] = s
    src = src " best-practices#" s "=" thash(LEAFT[s])
  }
  dep = deps(i)
  if (dep != "") src = src " deprecations=" thash(dep)
  print TN[i] "\t" TS[i] "\t" TPL[i] "\t" src "\t" dep

  f = ENVIRON["T_BP"] "/" fname(TS[i]) ".md"
  printf "# %s\n\nBuilt by temportal'\''s pull, on %s, from the pages of Claude Code'\''s documentation that the glossary links for this term: what they state is best to have for it, and the files they give. The next pull builds it again, so it is read and not written.\n", TN[i], today > f
  if (dep != "") {
    printf "\n## Deprecations\n\n" > f
    m = split(dep, PLC, " \\| ")
    for (k = 1; k <= m; k++) printf "- %s\n", PLC[k] > f
  }
  printf "\n## Places\n\n" > f
  m = split(TPL[i], PLC, " ")
  if (!m) printf "The docs name no place in a project for this term.\n" > f
  for (k = 1; k <= m; k++) printf "- `%s`\n", PLC[k] > f
  printf "\n## Glossary\n\n<%s>\n\n%s\n", DOCS_URL "glossary.md#" TS[i], body(SEC["glossary#" TS[i]]) > f
  for (k = 1; k <= n; k++) {
    key = L[k]
    pg = key
    sub(/#.*/, "", pg)
    if (!(pg in FETCHED)) printf "\n## %s\n\n<%s>\n\nThe page could not be fetched.\n", key, url(key) > f
    else if (key in SEC) printf "\n## %s\n\n<%s>\n\n%s\n", SECH[key], url(key), body(SEC[key]) > f
    else {
      if (index(key, "#"))
        printf "\n## %s\n\n<%s>\n\nThe page has no section with this anchor, so here is how it begins.\n\n%s\n", key, url(key), body(LEAD[pg]) > f
      else printf "\n## %s\n\n<%s>\n\n%s\n", (TITLE[pg] != "" ? TITLE[pg] : pg), url(key), body(LEAD[pg]) > f
      if (OUTL[pg] != "") printf "\nIts sections: %s.\n", OUTL[pg] > f
      for (b = 1; b <= BN[pg]; b++)
        if (hasplace(i, BT[pg, b]) || (index(TPL[i], "#") && index(" " TPL[i], " " BT[pg, b] "#")))
          printf "\nThe page gives this `%s`:\n\n%s", BT[pg, b], BB[pg, b] > f
    }
  }
  for (k = 1; k <= nb; k++)
    printf "\n## Best practices: %s\n\n<%s>\n\n%s\n", LEAFH[BL[k]], DOCS_URL "best-practices.md#" BL[k], body(LEAFT[BL[k]]) > f
  close(f)
}

END {
  endpage()
  for (k = 1; k <= NLEAF; k++) LTOK[LORD[k]] = toks(LEAFT[LORD[k]])
  print "#v" ENVIRON["T_VERSION"]
  for (i = 1; i <= NT; i++) {
    split("", LK_)
    n = split(TL[i], L, " ")
    for (k = 1; k <= n; k++) LK_[L[k]] = 1
    build(i)
  }
}
'

# EVAL_AWK holds what the programs that read the rubric share. load reads the terms in T_TERMS and the rubric in
# T_RUBRIC, and counts what the project, at T_P, holds at each place: a directory's files from the paths addfile was
# given, each from .claude/, and a file or a key from the file itself. verdict, regress and deprec then say what an
# entry is, and write_rubric writes the rubric whole.
EVAL_AWK='
function addfile(f,    b) {
  sub(/\r$/, "", f)
  sub(/^\.\//, "", f)
  if (f == "" || f == ".") return
  b = f
  sub(/^.*\//, "", b)
  if (b == ".gitkeep") return
  CF[++NCF] = ".claude/" f
}

function nonempty(f,    line, r) {
  r = (getline line < f) > 0
  close(f)
  return r
}

# held P: what the project holds at the place P: the files in a directory, and 1 or 0 for a file or a key.
function held(p,    f, key, t, n, j) {
  if (index(p, "#")) {
    f = substr(p, 1, index(p, "#") - 1)
    key = substr(p, index(p, "#") + 1)
    t = slurp(ENVIRON["T_P"] "/" f)
    sub(/\.json$/, ".local.json", f)
    t = t slurp(ENVIRON["T_P"] "/" f)
    return match(t, "\"" key "\"[ \t\r\n]*:") ? 1 : 0
  }
  if (p ~ /\/$/) {
    n = 0
    for (j = 1; j <= NCF; j++) if (index(CF[j], p) == 1) n++
    return n
  }
  return nonempty(ENVIRON["T_P"] "/" p)
}

function load(    f, line, a, part, j, nf, ph, k, n, i, PLC) {
  f = ENVIRON["T_TERMS"]
  while ((getline line < f) > 0) {
    if (line ~ /^#/) continue
    if (split(line, a, "\t") < 4) continue
    NT++
    TN[NT] = a[1]; TS[NT] = a[2]; TP[NT] = a[3]; TSRC[NT] = a[4]; TDEP[NT] = a[5]
    BYN[norm(a[1])] = NT
    BYS[a[2]] = NT
  }
  close(f)
  f = ENVIRON["T_RUBRIC"]
  part = ""
  j = 0
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^## /) { part = substr(line, 4); j = 0; continue }
    if (part != "Terms") continue
    if (line ~ /^### /) {
      k = norm(substr(line, 5))
      j = 0
      # A second entry of a term is left out.
      if (k == "" || (k in ENT)) continue
      NE++
      j = NE
      EN[j] = substr(line, 5)
      ENT[k] = j
      EB[j] = ""
      nf = 0
      ph = 0
      continue
    }
    if (!j) continue
    if (!ph) {
      if (match(line, /^- [A-Z][a-z]+: /)) { EF[j, substr(line, 3, RLENGTH - 4)] = substr(line, RLENGTH + 1); nf = 1; continue }
      if (line == "") { if (nf) ph = 1; continue }
      ph = 1
    }
    EB[j] = EB[j] line "\n"
  }
  close(f)
  for (i = 1; i <= NT; i++) {
    n = split(TP[i], PLC, " ")
    for (k = 1; k <= n; k++) if (!(PLC[k] in HOLD)) HOLD[PLC[k]] = held(PLC[k])
  }
}

# entry I: the entry of term I in the rubric, or 0.
function entry(i,    j) {
  j = ENT[norm(TN[i])] + 0
  return (j in DROPPED) ? 0 : j
}

function verdict(j,    v) {
  v = EF[j, "Verdict"]
  return (j && (v == "used" || v == "not-used")) ? v : "unassessed"
}

# changed OLD CUR: the sources of CUR whose hash is not the one OLD gives them, or that OLD lacks, and those of OLD
# that CUR lacks, at most four named.
function changed(old, cur,    n, a, k, c, O, C, OO, no, s, out, m) {
  no = split(old, a, " ")
  for (k = 1; k <= no; k++) if ((c = index(a[k], "=")) > 1) { OO[k] = substr(a[k], 1, c - 1); O[OO[k]] = substr(a[k], c + 1) }
  n = split(cur, a, " ")
  m = 0
  out = ""
  for (k = 1; k <= n; k++) {
    if ((c = index(a[k], "=")) < 2) continue
    s = substr(a[k], 1, c - 1)
    C[s] = 1
    if ((s in O) && O[s] == substr(a[k], c + 1)) continue
    if (++m <= 4) out = out (out == "" ? "" : ", ") s
  }
  for (k = 1; k <= no; k++)
    if ((k in OO) && !(OO[k] in C) && ++m <= 4) out = out (out == "" ? "" : ", ") OO[k] " (gone)"
  if (m > 4) out = out " and " m - 4 " more"
  return out
}

function heldplaces(i,    n, PLC, k, out) {
  out = ""
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) if (HOLD[PLC[k]] > 0) out = out (out == "" ? "" : ", ") PLC[k]
  return out
}

function regress(i, j,    v, r, c, h) {
  v = verdict(j)
  if (v == "unassessed") return ""
  r = ""
  c = changed(EF[j, "Docs"], TSRC[i])
  if (c != "") r = "the docs changed since the decision: " c
  if (v == "not-used" && (h = heldplaces(i)) != "") r = r (r == "" ? "" : "; ") "not-used, but " h (index(h, ",") ? " hold" : " holds") " what it is"
  return r
}

function deprec(i,    d) {
  d = TDEP[i]
  gsub(/ \| /, "; ", d)
  return d
}

# counts I: the places of term I with what the project holds at each.
function counts(i,    n, PLC, k, p, h, out) {
  out = ""
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) {
    p = PLC[k]
    h = HOLD[p] + 0
    if (index(p, "#")) h = h ? "set" : "unset"
    else if (p ~ /\/$/) h = h ? h " file" (h > 1 ? "s" : "") : "empty"
    else h = h ? "present" : "missing"
    out = out (out == "" ? "" : ", ") p " " h
  }
  return out
}

function fld(j, k,    s) {
  s = EF[j, k]
  gsub(/[\001-\037]/, " ", s)
  return s == "" ? "none" : s
}

function head() {
  return "# Rubric\n\n" \
    "This file is the temportal plugin\047s rubric of the terms of Claude Code\047s glossary for the project it is in.\n" \
    "Each term is `used` or `not-used` here, with a brief of the decision and the key and the name of the session\n" \
    "that made it, or `unassessed` until a session decides. A term\047s places are where the project keeps what the\n" \
    "term is, such as `.claude/skills/` for Skill. Agents write to them and keep them current as they work, as they\n" \
    "do auto memory, following the term\047s file in `.claude/temportal/best-practices/`, which holds what Claude Code\047s\n" \
    "documentation states is best to have for it. A place written `file#key` is that key of the settings file or of\n" \
    "the `.local.json` beside it.\n\n" \
    "temportal\047s `pull` sets each entry against that documentation. It marks a regression where the pages listed\n" \
    "under Docs changed since the decision, or where a not-used term\047s places hold what it is, and a deprecation\n" \
    "where the glossary deprecates, renames or retires the term or no longer has it, or the documentation no longer\n" \
    "names one of its places. temportal\047s `assess` writes the verdicts, so an entry is changed through it and not\n" \
    "by hand.\n"
}

function write_rubric(out,    i, j, v, r, d, b) {
  printf "%s", head() > out
  printf "\n## Terms\n\n- Source: %sglossary\n", DOCS_URL > out
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    if (j) DONE[j] = 1
    v = verdict(j)
    printf "\n### %s\n\n- Verdict: %s\n", TN[i], v > out
    if (TP[i] != "") printf "- Places: %s\n", TP[i] > out
    if (v != "unassessed")
      printf "- Session: %s\n- Name: %s\n- Decided: %s\n- Docs: %s\n", fld(j, "Session"), fld(j, "Name"), fld(j, "Decided"), fld(j, "Docs") > out
    if ((r = regress(i, j)) != "") printf "- Regression: %s\n", r > out
    if ((d = deprec(i)) != "") printf "- Deprecation: %s\n", d > out
    b = trimnl(EB[j])
    if (v != "unassessed" && b != "") printf "\n%s\n", b > out
  }
  for (j = 1; j <= NE; j++) {
    if ((j in DONE) || (j in DROPPED)) continue
    v = verdict(j)
    printf "\n### %s\n\n- Verdict: %s\n", EN[j], v > out
    if (v != "unassessed")
      printf "- Session: %s\n- Name: %s\n- Decided: %s\n- Docs: %s\n", fld(j, "Session"), fld(j, "Name"), fld(j, "Decided"), fld(j, "Docs") > out
    printf "- Deprecation: the glossary no longer has this term.\n" > out
    b = trimnl(EB[j])
    if (v != "unassessed" && b != "") printf "\n%s\n", b > out
  }
  close(out)
}

# gone J: whether entry J is of a term the glossary no longer has.
function gone(j) { return !(j in DROPPED) && !(norm(EN[j]) in BYN) }

# tally: NU, NX, NUN, NRG and NDP count the used, the not-used, the unassessed, the regressed and the deprecated, with
# U, X, UN, RG and DP listing them as the notes name them, and BUILD the directories to build.
function tally(    i, j, v, r, d, n, PLC, k) {
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    v = verdict(j)
    r = regress(i, j)
    d = deprec(i)
    if (v == "used") {
      U = U (NU++ ? "; " : "") safe(TN[i]) (TP[i] != "" ? " (" counts(i) ")" : "")
      if (d != "") DP = DP (NDP++ ? "; " : "") safe(TN[i]) " (" clip(d, 300) ")"
    } else if (v == "not-used") X = X (NX++ ? ", " : "") safe(TN[i])
    else {
      if (NUN < 8) UN = UN (NUN ? ", " : "") safe(TN[i])
      NUN++
    }
    if (r != "") RG = RG (NRG++ ? "; " : "") safe(TN[i]) " (" r ")"
    if (v != "not-used") {
      n = split(TP[i], PLC, " ")
      for (k = 1; k <= n; k++)
        if (PLC[k] ~ /^\.claude\/[A-Za-z0-9_-]+\/$/ && !(PLC[k] in BUILD)) { BUILD[PLC[k]] = 1; BORD[++NB] = PLC[k] }
    }
  }
  for (j = 1; j <= NE; j++) if (gone(j)) DP = DP (NDP++ ? "; " : "") safe(EN[j]) " (the glossary no longer has this term)"
}

function unassessed_note() {
  return NUN " term" (NUN > 1 ? "s" : "") " unassessed: " UN (NUN > 8 ? " and " NUN - 8 " more" : "")
}

function howto(    c) {
  c = cmdline()
  return "temportal\047s rubric skill says how to judge a term and what goes in each place. `" c " status` lists every term with its places, `" c " show <term>` prints one, and `" c " assess` records verdicts from stdin, a line `## <term>: used` or `## <term>: not-used` with a brief of the decision under it for each, and adds this session\047s key and name."
}

# digest: what a session start tells the model of the rubric.
function digest(    t) {
  t = "temportal: " RUBRIC_REL " is this project\047s rubric of the terms of Claude Code\047s glossary, each used or not-used here, with a brief and the key and name of the session that decided. As with auto memory, the places of the terms are yours to write to and to keep current without being asked: when this session\047s work makes something reusable that one of them holds, write it there as the term\047s file in " BP_REL " says the docs state is best, and update or remove what goes stale there."
  t = t " Used: " (NU ? U : "none yet") "."
  if (NX) t = t " Not used: " X "."
  if (NUN) t = t " " unassessed_note() "."
  if (NRG) t = t " Regressed: " RG "."
  if (NDP) t = t " Deprecated: " DP "."
  return t " " howto()
}
'

# STOP_AWK reads, on stdin, the files this turn changed, after #new-claude those under .claude/ and after #new-root
# those at the project's root, and after #all-claude every file under .claude/. It prints the hook output that keeps
# the turn going: once for each term whose places the turn wrote into while the rubric does not mark it used, and once
# a session for what is unassessed or regressed, when T_NUDGE is 1. What it told is added to T_TOLD.
STOP_AWK='
{
  line = $0
  sub(/\r$/, "", line)
  if (line ~ /^#(new|all)-/) { sect = line; next }
  sub(/^\.\//, "", line)
  if (line == "") next
  if (sect == "#new-claude") NEWF[++NN] = ".claude/" line
  else if (sect == "#new-root" && !index(line, "/")) NEWF[++NN] = line
  else if (sect == "#all-claude") addfile(line)
}

function inplaces(i, f,    n, PLC, k) {
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) {
    if (index(PLC[k], "#")) continue
    if (PLC[k] == f || (PLC[k] ~ /\/$/ && index(f, PLC[k]) == 1)) return 1
  }
  return 0
}

END {
  load()
  told = ENVIRON["T_TOLD"]
  while ((getline l < told) > 0) TOLD[l] = 1
  close(told)
  w = ""
  nw = 0
  for (i = 1; i <= NT; i++) {
    v = verdict(entry(i))
    if (v == "used" || (TS[i] in TOLD)) continue
    fl = ""
    nf = 0
    for (k = 1; k <= NN; k++) if (inplaces(i, NEWF[k])) { if (nf < 3) fl = fl (nf ? ", " : "") safepath(NEWF[k]); nf++ }
    if (!nf) continue
    w = w (nw++ ? "; " : "") safe(TN[i]) " (" v "): " fl (nf > 3 ? " and " nf - 3 " more" : "")
    print TS[i] >> told
  }
  a = ""
  if (ENVIRON["T_NUDGE"] == 1) {
    print "*" >> told
    tally()
    if (NUN || NRG) {
      a = "Before this session ends, assess what " RUBRIC_REL " leaves open:"
      if (NUN) a = a " " unassessed_note() (NRG ? ";" : ".")
      if (NRG) a = a " " NRG " regressed: " RG "."
      a = a " Each term\047s file in " BP_REL " holds what the docs state is best to have for it. " howto()
    }
  }
  close(told)
  if (w == "" && a == "") exit
  t = "temportal:"
  if (w != "") t = t " This turn wrote into the places of glossary terms that " RUBRIC_REL " does not mark used: " w ". Record a verdict for each with `" cmdline() " assess`: `## <term>: used` with a brief of the decision under it, as the term\047s file in " BP_REL " bears out, or `## <term>: not-used`, taking out what was written."
  if (a != "") t = t " " a
  ctx("Stop", t)
}
'

# --------------------------------------------------------------------------------------- what session start does

# tell_once KEY TEXT: TEXT joins what this session start tells the user, unless an earlier one told KEY already.
tell_once() {
  [ -f "$STATE/told" ] && grep -Fxq -- "$1" "$STATE/told" && return 0
  say "$1" >> "$STATE/told"
  SYS_NOTE="$SYS_NOTE$2 "
}

# ensure_plans: Claude Code writes plan files to .claude/plans, by .claude/settings.json, unless that sends them
# elsewhere already.
ensure_plans() {
  ep_f="$C/settings.json"
  # A value in settings.local.json is the user's, and would win over one written here.
  [ -f "$C/settings.local.json" ] && grep -q '"plansDirectory"[[:space:]]*:' "$C/settings.local.json" && return 0
  if is_link "$ep_f"; then
    tell_once "link $LINK" "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so it does not set where plan files go."
    return 0
  fi
  if [ ! -f "$ep_f" ] || [ -z "$(tr -d ' \t\r\n{}' < "$ep_f")" ]; then
    printf '{\n  "$schema": "%s",\n  "plansDirectory": ".claude/plans"\n}\n' "$SCHEMA" > "$ep_f" || return 0
  elif grep -q '"plansDirectory"[[:space:]]*:' "$ep_f"; then
    return 0
  else
    json_set "$ep_f" plansDirectory .claude/plans || return 0
  fi
  SETTINGS_NOTE="${SETTINGS_NOTE}.claude/settings.json now sends plan files to .claude/plans. "
}

# ensure_memory OLD: Claude Code keeps the project's auto memory in .claude/memory, by .claude/settings.local.json,
# which names the folder by its full path, as that setting needs. A value that names the memory folder of another
# .claude/ is one the project left behind when it moved, and is set again; any other value is the user's, and stays.
# When the setting is first written, the memory Claude Code kept for the project until then, in OLD, is copied in.
# Later sessions copy what Claude Code wrote there since, before it read the setting.
ensure_memory() {
  em_f="$C/settings.local.json"
  em_want="$(native "$C")/memory"
  em_cur=
  if is_link "$em_f" "$C/memory"; then
    tell_once "link $LINK" "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so it leaves the auto memory setting and .claude/memory as they are."
    return 0
  fi
  # The value is read as JSON writes it, so one that holds an escaped quote or backslash is read whole.
  [ -f "$em_f" ] && em_cur=$(LC_ALL=C awk "$LIB_AWK"'{ s = s $0 "\n" } END { print jfield(s, "autoMemoryDirectory") }' "$em_f")
  if [ -z "$em_cur" ] && [ -f "$C/settings.json" ] && grep -q '"autoMemoryDirectory"' "$C/settings.json"; then return 0; fi
  em_from=${1:-}
  em_mark="$STATE/memory-copied"
  if [ -n "$em_cur" ]; then
    if [ "$em_cur" != "$em_want" ]; then
      to_slashes "$em_cur"
      em_cur=$SL
      while :; do case $em_cur in *//*) em_cur="${em_cur%%//*}/${em_cur#*//}" ;; *) break ;; esac; done
    fi
    if [ "$em_cur" = "$em_want" ]; then
      [ -f "$em_mark" ] || { : > "$em_mark"; return 0; }
      [ -n "$em_from" ] && [ -d "$em_from" ] || return 0
      em_list=$(cd "$em_from" && find . -type f -newer "$em_mark" 2>/dev/null)
      [ -n "$em_list" ] || return 0
      copy_memory "$em_from" "$em_list" && : > "$em_mark"
      return 0
    fi
    case $em_cur in */.claude/memory) ;; *) return 0 ;; esac
  fi
  json_set "$em_f" autoMemoryDirectory "$em_want" || return 0
  mkdir -p "$C/memory"
  em_n=0
  if [ -n "$em_from" ] && [ -d "$em_from" ]; then
    em_list=$(cd "$em_from" && find . -type f 2>/dev/null)
    if [ -n "$em_list" ]; then copy_memory "$em_from" "$em_list" || :; fi
  fi
  : > "$em_mark"
  SETTINGS_NOTE="${SETTINGS_NOTE}.claude/settings.local.json now sends auto memory to .claude/memory"
  if [ "$em_n" -gt 0 ]; then SETTINGS_NOTE="$SETTINGS_NOTE, where $em_n files of it were copied from $(native "$em_from")"; fi
  SETTINGS_NOTE="$SETTINGS_NOTE. "
}

# copy_memory FROM LIST: the files of LIST, paths under FROM a line, come into .claude/memory. A file it lacks is
# copied; the index, MEMORY.md, gains the lines it lacks; any other file that differs lands beside its own. Nothing is
# copied, and it fails, when .claude/memory holds a symbolic link, since a copy onto one lands where it points.
copy_memory() {
  em_n=0
  if links_in "$C/memory"; then
    tell_once "link $LINK" "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so it copies no memory into .claude/memory."
    return 1
  fi
  while IFS= read -r cm_f; do
    cm_f=${cm_f#./}
    [ -n "$cm_f" ] || continue
    cm_d="$C/memory/$cm_f"
    mkdir -p "${cm_d%/*}" || continue
    if [ ! -e "$cm_d" ]; then
      cp -p "$1/$cm_f" "$cm_d" && em_n=$((em_n + 1))
    elif cmp -s "$1/$cm_f" "$cm_d"; then
      :
    elif [ "${cm_f##*/}" = MEMORY.md ]; then
      if [ -s "$cm_d" ] && [ -n "$(tail -c 1 "$cm_d")" ]; then echo >> "$cm_d"; fi
      grep -Fxv -f "$cm_d" "$1/$cm_f" >> "$cm_d"
      em_n=$((em_n + 1))
    else
      cp -p "$1/$cm_f" "$cm_d.from-elsewhere" && em_n=$((em_n + 1))
    fi
  done <<EOF
$2
EOF
  return 0
}

# record_session KEY NAME TRANSCRIPT: what assess needs to name the session KEY, a line each: its NAME, which is kept
# when NAME is empty and the session has one already, and the path of its TRANSCRIPT.
record_session() {
  case $1 in '' | *[!A-Za-z0-9_-]*) return 0 ;; esac
  is_link "$STATE/$1" && return 0
  if [ -n "$2" ] || [ ! -f "$STATE/$1" ]; then printf '%s\n%s\n' "$2" "$3" > "$STATE/$1"; fi
}

mode_session_start() {
  hook_in session_id cwd transcript_path session_title
  hook_project "$H2" || return 0
  if ! ready; then
    emit SessionStart "" "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so it keeps no rubric in $(native "$C")."
    return 0
  fi
  SETTINGS_NOTE=
  SYS_NOTE=
  ensure_plans
  em_old=
  [ -n "$H3" ] && em_old="${H3%/*}/memory"
  ensure_memory "$em_old"
  record_session "$H1" "$H4" "$H3"
  # What a session that ended over a week ago left.
  find "$STATE" -type f -mtime +7 ! -name told ! -name memory-copied -exec rm -f {} + 2>/dev/null
  if terms_ok && [ -f "$RUBRIC" ]; then
    ss_ctx=$(claude_files | run_eval '{ addfile($0) } END { load(); tally(); print digest() }')
  elif [ -f "$RUBRIC" ]; then
    ss_ctx="temportal: temportal is pulling Claude Code's glossary and the pages it links in the background, to set $(native "$RUBRIC") against them, and tells you what it finds."
  else
    ss_ctx="temportal: this project has no rubric of the terms of Claude Code's glossary yet. temportal is pulling the glossary and the pages it links in the background, to build $(native "$RUBRIC") and the best-practices file of each term, and tells you when it is done."
  fi
  if [ -n "$SETTINGS_NOTE" ]; then ss_ctx="$ss_ctx ${SETTINGS_NOTE% }"; fi
  emit SessionStart "$ss_ctx" "${SYS_NOTE% }"
}

# ------------------------------------------------------------------------------------------- the turn's hooks

mode_prompt() {
  hook_in session_id cwd session_title transcript_path
  hook_project "$H2" || return 0
  [ -n "$H1" ] && [ -d "$STATE" ] || return 0
  is_link "$T" "$STATE" "$STATE/$H1.turn" && return 0
  record_session "$H1" "$H3" "$H4"
  : > "$STATE/$H1.turn"
}

mode_stop() {
  hook_in session_id cwd permission_mode
  hook_project "$H2" || return 0
  [ -n "$H1" ] || return 0
  # A turn that a stop hook kept going is not kept going again, and plan mode writes nothing.
  [ "$STOPPING" = 1 ] && return 0
  [ "$H3" = plan ] && return 0
  terms_ok && [ -f "$RUBRIC" ] || return 0
  is_link "$T" "$STATE" "$STATE/$H1.told" && return 0
  st_mark="$STATE/$H1.turn"
  st_nudge=1
  [ -f "$STATE/$H1.told" ] && grep -Fxq '*' "$STATE/$H1.told" && st_nudge=0
  {
    if [ -f "$st_mark" ]; then
      say '#new-claude'
      claude_files "$st_mark"
      say '#new-root'
      (cd "$P" && find . -maxdepth 1 -type f -newer "$st_mark" -print) 2>/dev/null
    fi
    if [ "$st_nudge" = 1 ]; then
      say '#all-claude'
      claude_files
    fi
  } | run_eval "$STOP_AWK" T_TOLD="$STATE/$H1.told" T_NUDGE="$st_nudge"
}

# ------------------------------------------------------------------------------------------------ the pull

# fetch PAGE...: each PAGE fetched into docs/, and each kept as it was when its fetch fails. GOT and MISSED count those
# that came and those that did not, and MISSED_LIST names the second.
fetch() {
  GOT=0
  MISSED=0
  MISSED_LIST=
  [ $# -gt 0 ] || return 0
  fe_list=$*
  case $DOCS_BASE in
    *://*)
      command -v curl >/dev/null 2>&1 || { MISSED=$#; MISSED_LIST=$fe_list; return 1; }
      for fe_p in $fe_list; do
        flat "$fe_p"
        rm -f "$STATE/$FL.md.part"
        set -- "$@" -o "$STATE/$FL.md.part" "$DOCS_BASE/$fe_p.md"
      done
      # The pages came first in the list, and the curl arguments after them.
      for fe_p in $fe_list; do shift; done
      curl -fsSL --max-time 30 --max-filesize 8000000 --proto-redir =https "$@" 2>/dev/null
      ;;
    *)
      for fe_p in $fe_list; do
        flat "$fe_p"
        rm -f "$STATE/$FL.md.part"
        cp "$DOCS_BASE/$fe_p.md" "$STATE/$FL.md.part" 2>/dev/null
      done
      ;;
  esac
  for fe_p in $fe_list; do
    flat "$fe_p"
    if [ -s "$STATE/$FL.md.part" ]; then
      GOT=$((GOT + 1))
      if cmp -s "$STATE/$FL.md.part" "$DOCS/$FL.md"; then rm -f "$STATE/$FL.md.part"; else mv -f "$STATE/$FL.md.part" "$DOCS/$FL.md"; fi
    else
      rm -f "$STATE/$FL.md.part"
      MISSED=$((MISSED + 1))
      MISSED_LIST="$MISSED_LIST $fe_p"
    fi
  done
}

# pages: the pages that the glossary's terms link, a line each, with the best-practices page and the page of the
# .claude directory, which builds read for every term. Each is a name the docs could give a page, and nothing else.
pages() {
  {
    say best-practices
    say claude-directory
    LC_ALL=C awk -F '\t' '$1 == "T" { n = split($5, a, " "); for (i = 1; i <= n; i++) { sub(/#.*/, "", a[i]); print a[i] } }' "$DOCS/glossary.tsv"
  } | LC_ALL=C awk '/^[a-z0-9][a-z0-9-]*(\/[a-z0-9][a-z0-9-]*)*$/ && !($0 in s) { s[$0] = 1; print }'
}

parse_glossary() {
  LC_ALL=C awk "$LIB_AWK$GLOSSARY_AWK" "$DOCS/glossary.md" > "$STATE/glossary.tsv.part" &&
    mv -f "$STATE/glossary.tsv.part" "$DOCS/glossary.tsv"
}

# fetch_docs: the glossary fetched, then the pages it links, and the pages that no term links any more let go. It fails
# when there is no glossary, fetched now or before.
fetch_docs() {
  fetch glossary
  [ -s "$DOCS/glossary.md" ] || return 1
  parse_glossary || return 1
  fd_pages=$(pages)
  # shellcheck disable=SC2086
  fetch $fd_pages
  fd_flats=glossary
  for fd_p in $fd_pages; do
    flat "$fd_p"
    fd_flats="$fd_flats$NL$FL"
  done
  for fd_f in "$DOCS"/*.md; do
    [ -f "$fd_f" ] && [ ! -L "$fd_f" ] || continue
    fd_p=${fd_f##*/}
    case "$NL$fd_flats$NL" in *"$NL${fd_p%.md}$NL"*) ;; *) rm -f "$fd_f" ;; esac
  done
  now
  printf '%s\n%s\n' "$NOW" "$TODAY" > "$STATE/fetched"
}

# build_terms: terms.tsv and the best-practices files, built from the pages as they are kept. The best-practices file
# of a term the glossary no longer has is let go.
build_terms() {
  [ -s "$DOCS/glossary.md" ] || return 1
  [ -f "$DOCS/glossary.tsv" ] || parse_glossary || return 1
  set -- "$DOCS/glossary.md"
  for bt_p in $(pages); do
    flat "$bt_p"
    [ -f "$DOCS/$FL.md" ] && set -- "$@" "$DOCS/$FL.md"
  done
  now
  T_GLOSSARY="$DOCS/glossary.tsv" T_BP=$BP T_EXTRA=$EXTRA_PLACES T_SET=$SET_PLACES T_VERSION=$TERMS_VERSION T_TODAY=$TODAY \
    LC_ALL=C awk "$LIB_AWK$BUILD_AWK" "$@" > "$STATE/terms.tsv.part" || { rm -f "$STATE/terms.tsv.part"; return 1; }
  mv -f "$STATE/terms.tsv.part" "$TERMS" || return 1
  bt_slugs=$(LC_ALL=C awk -F '\t' '!/^#/ { s = $2; gsub(/\//, "-", s); print s ".md" }' "$TERMS")
  for bt_f in "$BP"/*.md; do
    [ -f "$bt_f" ] || continue
    case "$NL$bt_slugs$NL" in *"$NL${bt_f##*/}$NL"*) ;; *) rm -f "$bt_f" ;; esac
  done
}

# merge [PROGRAM-VARS...]: the rubric written whole from the terms and from what it held, with the directories built
# among the places of every term it does not mark not-used, and nothing written when it is as it was. The program
# that writes it reads, on stdin, what assess was given, when assess runs it. MERGED lists, a line each, the
# directories built, and SUMMARY and NOTE are what the program said.
merge() {
  mg_files="$TMPD/files"
  claude_files > "$mg_files"
  mg_out=$(run_eval "$MERGE_AWK" T_FILES="$mg_files" T_OUT="$TMPD/rubric.md" "$@") || return 1
  SUMMARY=
  NOTE=
  MERGED=
  while IFS= read -r mg_l; do
    case $mg_l in
      summary=*) SUMMARY=${mg_l#summary=} ;;
      note=*) NOTE=${mg_l#note=} ;;
      build=*)
        mg_d=${mg_l#build=}
        case $mg_d in .claude/*/) ;; *) continue ;; esac
        [ -d "$P/$mg_d" ] && continue
        is_link "$P/${mg_d%/}" && continue
        mkdir -p "$P/$mg_d" 2>/dev/null && MERGED="$MERGED$mg_d$NL"
        ;;
    esac
  done <<EOF
$mg_out
EOF
  if ! cmp -s "$TMPD/rubric.md" "$RUBRIC"; then cp "$TMPD/rubric.md" "$RUBRIC" || return 1; fi
}

# MERGE_AWK writes the rubric to T_OUT, and prints a build= line for each directory to build, a summary= line, and, for
# the hook, a note= line with what the model is told: the digest when the rubric is new, or what regressed, was
# deprecated or came into the glossary since it was last written. With T_ASSESS it reads assess's entries on stdin
# first, a header line, ## <term>: used, ## <term>: not-used or ## <term>: drop, and a brief under each, and writes
# nothing when one is wrong.
MERGE_AWK='
function bad(msg) {
  print "temportal: assess: " msg > "/dev/stderr"
  BAD = 1
}
ENVIRON["T_ASSESS"] == 1 {
  sub(/\r$/, "")
  if ($0 ~ /^## /) {
    rest = substr($0, 4)
    sub(/^ +/, "", rest)
    if (!match(rest, /: +(used|not-used|drop) *$/)) {
      bad("a header line reads ## <term>: used, ## <term>: not-used or ## <term>: drop, and this one does not: " $0)
      cur = 0
      next
    }
    vd = substr(rest, RSTART)
    sub(/^: +/, "", vd)
    sub(/ +$/, "", vd)
    NA++
    AT[NA] = substr(rest, 1, RSTART - 1)
    AV[NA] = vd
    AB[NA] = ""
    cur = NA
    next
  }
  if ($0 ~ /^#/) { bad("no line of a brief begins with #: " $0); next }
  if (cur) AB[cur] = AB[cur] $0 "\n"
  else if ($0 ~ /[^ \t]/) pre = 1
}
END {
  f = ENVIRON["T_FILES"]
  while ((getline line < f) > 0) addfile(line)
  close(f)
  load()
  before = NE
  for (j = 1; j <= NE; j++) { OLDR[j] = EF[j, "Regression"]; OLDD[j] = EF[j, "Deprecation"] }
  if (ENVIRON["T_ASSESS"] == 1) {
    if (pre) bad("text comes before the first ## line")
    if (!NA) bad("no entries came on stdin")
    today = ENVIRON["T_TODAY"]
    for (a = 1; a <= NA; a++) {
      k = norm(AT[a])
      i = (k in BYN) ? BYN[k] : ((AT[a] in BYS) ? BYS[AT[a]] : 0)
      j = i ? ENT[norm(TN[i])] + 0 : ENT[k] + 0
      if (!i && !j) { bad(AT[a] ": no term of the glossary, and no entry of the rubric, is called that; status lists them"); continue }
      key = i ? "t" i : "e" j
      if (key in TWICE) { bad(AT[a] ": assessed twice"); continue }
      TWICE[key] = 1
      AB[a] = trimnl(AB[a])
      if (AV[a] == "drop") {
        if (!j) bad(AT[a] ": drop takes an entry out, and the rubric has none for it")
        continue
      }
      if (AB[a] !~ /[^ \t\n]/) bad(AT[a] ": the verdict has no brief under it")
    }
    if (BAD) exit 1
    nu = nx = nd = 0
    for (a = 1; a <= NA; a++) {
      k = norm(AT[a])
      i = (k in BYN) ? BYN[k] : ((AT[a] in BYS) ? BYS[AT[a]] : 0)
      j = i ? ENT[norm(TN[i])] + 0 : ENT[k] + 0
      if (AV[a] == "drop") { DROPPED[j] = 1; nd++; continue }
      if (!j) {
        j = ++NE
        EN[j] = TN[i]
        ENT[norm(TN[i])] = j
      }
      EF[j, "Verdict"] = AV[a]
      EF[j, "Session"] = ENVIRON["T_SID"]
      EF[j, "Name"] = ENVIRON["T_SNAME"]
      EF[j, "Decided"] = today
      EF[j, "Docs"] = i ? TSRC[i] : EF[j, "Docs"]
      EB[j] = AB[a] "\n"
      if (AV[a] == "used") nu++
      else nx++
    }
  }
  write_rubric(ENVIRON["T_OUT"])
  tally()
  for (k = 1; k <= NB; k++) print "build=" BORD[k]
  print "summary=" NT " terms: " NU + 0 " used, " NX + 0 " not-used, " NUN + 0 " unassessed, " NRG + 0 " regressed, " NDP + 0 " deprecated" \
    (ENVIRON["T_ASSESS"] == 1 ? "; this assessment: " nu + 0 " used, " nx + 0 " not-used, " nd + 0 " dropped" : "")
  if (ENVIRON["T_HOOK"] != 1) exit
  if (ENVIRON["T_FIRST"] == 1) { print "note=" digest(); exit }
  t = ""
  n = 0
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    r = regress(i, j)
    d = deprec(i)
    if (!j && before) { t = t (n++ ? "; " : "") safe(TN[i]) ": new in the glossary, unassessed"; continue }
    if (r != "" && r != OLDR[j]) t = t (n++ ? "; " : "") safe(TN[i]) ": regressed, " r
    if (d != "" && d != OLDD[j] && verdict(j) == "used") t = t (n++ ? "; " : "") safe(TN[i]) ": deprecated, " clip(d, 300)
  }
  for (j = 1; j <= NE; j++)
    if (gone(j) && OLDD[j] != "the glossary no longer has this term.") t = t (n++ ? "; " : "") safe(EN[j]) ": the glossary no longer has this term"
  if (n) print "note=temportal: the pull of Claude Code\047s glossary and the pages it links found what " RUBRIC_REL " has to answer: " t ". Each term\047s file in " BP_REL " holds what the docs now state is best to have for it. " howto()
}
'

# pull [--hook]: the best-practices updater. As the hook it reads the hook's input, fetches the pages only when its
# copy is older than DOCS_TTL, and tells the model what the pull found; run by the model, it fetches them each time and
# says what it did.
cmd_pull() {
  pl_hook=0
  case ${1:-} in
    --hook) pl_hook=1 ;;
    '') ;;
    *) warn "temportal: pull takes --hook, or nothing"; return 2 ;;
  esac
  if [ "$pl_hook" = 1 ]; then
    hook_in session_id cwd
    hook_project "$H2" || return 0
  else
    project || return 1
  fi
  if ! ready; then
    [ "$pl_hook" = 1 ] && return 0
    warn "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so it pulls nothing into $(native "$T")."
    return 1
  fi
  if ! lock "$STATE/pull.lock"; then
    [ "$pl_hook" = 1 ] && return 0
    warn "temportal: another pull is running in $(native "$T")."
    return 1
  fi
  LOCK_PULL="$STATE/pull.lock"
  mk_tmp || return 1
  pl_due=1
  if [ "$pl_hook" = 1 ] && [ -s "$DOCS/glossary.md" ] && [ -f "$STATE/fetched" ]; then
    now
    read -r pl_at < "$STATE/fetched" || pl_at=
    case $pl_at in '' | *[!0-9]*) ;; *) [ $((NOW - pl_at)) -lt "$DOCS_TTL" ] && pl_due=0 ;; esac
  fi
  pl_built=0
  if [ "$pl_due" = 1 ]; then
    if ! fetch_docs; then
      [ "$pl_hook" = 1 ] && return 0
      warn "temportal: the glossary could not be fetched from $DOCS_BASE/glossary.md, and none was fetched before."
      return 1
    fi
    build_terms && pl_built=1
  fi
  if [ "$pl_built" = 0 ] && ! terms_ok; then build_terms || return 1; fi
  terms_ok || return 1
  pl_first=0
  [ -f "$RUBRIC" ] || pl_first=1
  if ! lock "$STATE/rubric.lock" 30; then
    [ "$pl_hook" = 1 ] && return 0
    warn "temportal: the rubric is being written by another run; pull again in a moment."
    return 1
  fi
  LOCK_RUBRIC="$STATE/rubric.lock"
  now
  merge T_HOOK="$pl_hook" T_FIRST="$pl_first" T_TODAY="$TODAY" < /dev/null || return 1
  if [ "$pl_hook" = 1 ]; then
    pl_note=$NOTE
    if [ -n "$MERGED" ]; then
      pl_note="$pl_note${pl_note:+ }temportal built these directories, places of glossary terms that the rubric does not mark not-used: $(printf '%s' "$MERGED" | tr '\n' ' ' | sed 's/ $//')."
    fi
    emit SessionStart "$pl_note"
    return 0
  fi
  if [ "$pl_due" = 1 ]; then
    pl_n=$(pages | wc -l | tr -d ' ')
    say "temportal: fetched the glossary and $pl_n pages from $DOCS_BASE; $MISSED could not be fetched${MISSED_LIST:+:$MISSED_LIST}."
  fi
  say "temportal: $RUBRIC_REL_SH: $SUMMARY."
  say "temportal: the best-practices file of each term is in $(native "$BP")."
  if [ -n "$MERGED" ]; then say "temportal: built $(printf '%s' "$MERGED" | tr '\n' ' ' | sed 's/ $//')."; fi
  return 0
}
RUBRIC_REL_SH=.claude/temportal/rubric.md

# ------------------------------------------------------------------------------------------------- commands

cmd_status() {
  project || return 1
  say "project=$(native "$P")"
  if [ -f "$RUBRIC" ]; then say "rubric=$RUBRIC_REL_SH"; else say "rubric="; fi
  cs_at=
  cs_day=
  [ -f "$STATE/fetched" ] && { read -r cs_at; read -r cs_day; } < "$STATE/fetched"
  say "pulled=${cs_day:-never}"
  say "best-practices=$(native "$BP")"
  terms_ok || { say "terms=0"; return 0; }
  claude_files | run_eval '
    { addfile($0) }
    END {
      load()
      tally()
      print "terms=" NT " used=" NU + 0 " not-used=" NX + 0 " unassessed=" NUN + 0 " regressed=" NRG + 0 " deprecated=" NDP + 0
      for (i = 1; i <= NT; i++) {
        j = entry(i)
        r = regress(i, j)
        d = deprec(i)
        print verdict(j) "\t" TN[i] "\t" counts(i) "\t" (r != "" ? "regression: " r : "") (r != "" && d != "" ? "; " : "") (d != "" ? "deprecation: " d : "")
      }
      for (j = 1; j <= NE; j++) if (gone(j)) print verdict(j) "\t" EN[j] "\t\tdeprecation: the glossary no longer has this term"
    }'
}

cmd_show() {
  [ -n "${1:-}" ] || { warn "temportal: show takes a term, as status lists them"; return 2; }
  project || return 1
  terms_ok || { warn "temportal: the glossary has not been pulled into $(native "$DOCS") yet; run pull."; return 1; }
  claude_files | run_eval '
    { addfile($0) }
    END {
      load()
      w = ENVIRON["T_WANT"]
      k = norm(w)
      i = (k in BYN) ? BYN[k] : ((w in BYS) ? BYS[w] : 0)
      j = i ? entry(i) : ENT[k] + 0
      if (!i && !j) { print "temportal: no term of the glossary, and no entry of the rubric, is called " w "; status lists them" > "/dev/stderr"; exit 1 }
      if (i) {
        print "term: " TN[i]
        print "verdict: " verdict(j)
        print "places: " (TP[i] != "" ? counts(i) : "none")
        f = TS[i]
        gsub(/\//, "-", f)
        print "best-practices: " BP_REL f ".md"
        s = TSRC[i]
        gsub(/=[^ ]*/, "", s)
        print "sources: " s
        if ((r = regress(i, j)) != "") print "regression: " r
        if ((d = deprec(i)) != "") print "deprecation: " d
      } else {
        print "term: " EN[j]
        print "verdict: " verdict(j)
        print "deprecation: the glossary no longer has this term"
      }
      if (!j) { print "--- no entry in " RUBRIC_REL; exit }
      print "--- the entry in " RUBRIC_REL
      print "- Verdict: " verdict(j)
      if (verdict(j) != "unassessed") {
        print "- Session: " fld(j, "Session")
        print "- Name: " fld(j, "Name")
        print "- Decided: " fld(j, "Decided")
        print ""
        print trimnl(EB[j])
      }
    }' T_WANT="$1"
}

# session_name KEY: SNAME is the name of the session KEY: the one a hook recorded, or else the last one its transcript
# gives, as /rename and the desktop app write it, or none.
session_name() {
  SNAME=
  sn_tp=
  if [ -n "$1" ] && [ -f "$STATE/$1" ]; then
    { IFS= read -r SNAME; IFS= read -r sn_tp; } < "$STATE/$1"
  fi
  if [ -z "$SNAME" ] && [ -n "$sn_tp" ] && [ -f "$sn_tp" ]; then
    SNAME=$(LC_ALL=C awk "$LIB_AWK"'index($0, "\"type\":\"custom-title\"") { t = jfield($0, "customTitle") } END { print t }' "$sn_tp")
  fi
  SNAME=$(printf '%s' "$SNAME" | tr -d '\000-\037' | cut -c 1-120)
  [ -n "$SNAME" ] || SNAME=none
}

cmd_assess() {
  [ $# -eq 0 ] || { warn "temportal: assess takes its entries on stdin, and no argument"; return 2; }
  project || return 1
  terms_ok || { warn "temportal: the glossary has not been pulled into $(native "$DOCS") yet; run pull first."; return 1; }
  if links_in "$T"; then
    warn "temportal: $(native "$LINK") is a symbolic link, and temportal writes through none, so the rubric is not written."
    return 1
  fi
  ready || return 1
  mk_tmp || return 1
  cat > "$TMPD/in"
  as_sid=${CLAUDE_CODE_SESSION_ID:-}
  case $as_sid in '' | *[!A-Za-z0-9_-]*) as_sid=none ;; esac
  if [ "$as_sid" = none ]; then session_name ""; else session_name "$as_sid"; fi
  if ! lock "$STATE/rubric.lock" 30; then
    warn "temportal: the rubric is being written by another run; assess again in a moment."
    return 1
  fi
  LOCK_RUBRIC="$STATE/rubric.lock"
  now
  merge T_ASSESS=1 T_SID="$as_sid" T_SNAME="$SNAME" T_TODAY="$TODAY" < "$TMPD/in" || return 1
  say "temportal: $RUBRIC_REL_SH written for session $as_sid ($SNAME): $SUMMARY."
  if [ -n "$MERGED" ]; then say "temportal: built $(printf '%s' "$MERGED" | tr '\n' ' ' | sed 's/ $//')."; fi
  return 0
}

cmd_help() {
  cat <<'EOF'
temportal: a project's rubric of the terms of Claude Code's glossary, the places those terms define, and what the
documentation states is best to have in them.

usage: sh temportal.sh <command>
  status     the project, its rubric and when the glossary was pulled, as key=value lines, then a line for each
             term: its verdict, its name, its places with what the project holds at each, and what regressed or
             was deprecated
  show TERM  a term: its verdict, places, best-practices file, sources, regression, deprecation and entry
  assess     reads verdicts on stdin and writes them to .claude/temportal/rubric.md, each with this session's key
             and name and the date
  pull       the best-practices updater: fetches the glossary and the pages it links, builds the best-practices file
             of each term and the directories among the places of every term not marked not-used, and marks each
             entry's regression and deprecation
  help       this text

assess reads entries like these, a header line and a brief of a few lines under each:

  ## Skill: used
  The release and review procedures live in .claude/skills/, one folder each.

  ## Channel: not-used
  Nothing here pushes events into a session; no MCP server of this repo is a channel.

  ## Dispatch: drop
  The glossary no longer has it.

A term is named as the glossary writes it, or by its slug. drop takes an entry out. No line of a brief begins
with #. The session's key comes from CLAUDE_CODE_SESSION_ID, and its name from the hooks or its transcript.
EOF
}

# ------------------------------------------------------------------------------------------------------ main

case ${1:-help} in
  session-start) mode_session_start; exit 0 ;;
  prompt) mode_prompt; exit 0 ;;
  stop) mode_stop; exit 0 ;;
  pull)
    shift
    if [ "${1:-}" = --hook ]; then cmd_pull --hook; exit 0; fi
    cmd_pull "$@"
    ;;
  status) cmd_status ;;
  show) shift; cmd_show "$@" ;;
  assess) shift; cmd_assess "$@" ;;
  help | -h | --help) cmd_help ;;
  *) warn "temportal: there is no command $1."; cmd_help >&2; exit 2 ;;
esac
