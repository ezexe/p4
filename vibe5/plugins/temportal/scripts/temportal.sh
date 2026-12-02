#!/bin/sh
# temportal's one script, for sh, git and awk, with curl to fetch Claude Code's reference pages.
#
# A project is a directory with a .claude/ directory, and nothing else is one: not a directory without it, and not
# the home directory, whose .claude/ is Claude Code's own. temportal makes a project's .claude/ a git repository of its
# own and commits it at the end of each turn and session. So .claude/ is to the project what weights are to a model,
# and each commit is a checkpoint of them. In .claude/temportal/rubric.md it keeps a running rubric in two parts. Docs
# holds what was judged of the items of Claude Code's reference pages: whether the project has each in the place those
# pages define for it, such as a hook or an environment variable in .claude/settings.json. Turns holds what was judged
# of the calls and requests that recur across the project's sessions: whether a file in .claude/ now takes each off
# the turns to come.
#
# The plugin's hooks run the hook modes at the points of a turn where it can be seen repeating itself: session-start
# and docs when a session starts, prompt when a prompt is submitted, batch after each batch of tool calls, stop when a
# turn ends and session-end when the session does. Each reads its hook's JSON input on stdin, prints the hook's JSON
# output when it has something to say, and exits 0. The model runs the commands status, catalog, show, assess and
# help. The hooks start checkpoint and index-past in the background.
#
# Outside .claude/, temportal adds one line to the local exclude file of the git repository around the project, so that
# repository does not take .claude/ for files of its own. It stages, commits and pushes nothing there. In .claude/ it
# commits, and it never pushes.

set -u

# Where the reference pages come from, which of them, and how many seconds a fetched copy stands before it is fetched
# again. The base may also be a directory that holds the pages, as the tests give it.
DOCS_BASE=${TEMPORTAL_DOCS_BASE:-https://code.claude.com/docs/en}
DOCS_PAGES=${TEMPORTAL_DOCS_PAGES:-glossary cli-reference commands env-vars tools-reference interactive-mode checkpointing hooks channels-reference}
DOCS_TTL=${TEMPORTAL_DOCS_TTL:-86400}
# How many earlier sessions a call, or a sentence of the user's, has to have come up in before a turn is told of it. A
# sentence takes fewer, since the user wrote it again by hand.
CALLS_MIN=${TEMPORTAL_CALLS_MIN:-3}
SAID_MIN=${TEMPORTAL_SAID_MIN:-2}
# How many of the latest sessions from before temportal ran in them are read for the calls and sentences they held.
PAST_SESSIONS=${TEMPORTAL_PAST_SESSIONS:-30}
# 1 runs in the foreground what the hooks start in the background, as the tests do.
SYNC=${TEMPORTAL_SYNC:-0}
# Paths under .claude/ that hold running state or a built environment, which no repository versions. The first nine
# were read from one repository's .git/info/exclude, under a line that says claude-code-runtime. No documentation
# lists them, so the list may be short of some.
RUNTIME_PATHS="worktrees/ scheduled_tasks.lock scheduled_tasks.json routines/.state/ checkpoints/ mailbox/ agent-registry.json first-run assistant-daemon-state.json .venv/ __pycache__/"
SCHEMA="https://json.schemastore.org/claude-code-settings.json"
RUBRIC_REL=".claude/temportal/rubric.md"
# The version of how items are read from the pages. An index of another version is built again.
ITEMS_VERSION=1
NL='
'

SELF=$0
case $SELF in */*) HERE=${SELF%/*} ;; *) HERE=. ;; esac
ASSETS="$HERE/../assets"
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

# to_slashes PATH: SL is PATH with each backslash made a slash, the form in which paths are walked here. It forks
# nothing, since the hooks that call it run after every prompt and tool batch.
to_slashes() {
  SL=$1
  while :; do
    case $SL in
      *\\*) SL="${SL%%\\*}/${SL#*\\}" ;;
      *) return 0 ;;
    esac
  done
}

# now: NOW is the time in seconds since 1970, from bash's own clock where there is one.
now() { NOW=${EPOCHSECONDS:-$(date +%s)}; }

# lock DIR: DIR made, as a lock that only one run holds. A lock older than ten minutes was left by a run that died.
lock() {
  if mkdir "$1" 2>/dev/null; then LOCK=$1; return 0; fi
  if [ -n "$(find "$1" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then
    rmdir "$1" 2>/dev/null
    if mkdir "$1" 2>/dev/null; then LOCK=$1; return 0; fi
  fi
  return 1
}
unlock() {
  [ -n "${LOCK:-}" ] && rmdir "$LOCK" 2>/dev/null
  LOCK=
}

# mk_tmp: TMPD is a directory of this run's own, removed when the run ends.
mk_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/temportal.XXXXXX") || return 1
  trap 'rm -rf "$TMPD"' EXIT
}

# spawn ARGS...: this script run with ARGS apart from the hook that starts it, so the hook returns at once and the run
# outlives it. Its output goes nowhere, so Claude Code does not wait on it.
spawn() {
  if [ "$SYNC" = 1 ]; then
    sh "$SELF" "$@"
    return 0
  fi
  (sh "$SELF" "$@" </dev/null >/dev/null 2>&1 &)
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

# json_set FILE KEY VALUE: FILE, a JSON object, with KEY set to the string VALUE: replaced where FILE has KEY, and added
# as its first member where it does not. A FILE that is missing, or that holds an empty object, is written whole.
json_set() {
  if [ ! -f "$1" ] || [ -z "$(tr -d ' \t\r\n{}' < "$1")" ]; then
    printf '{\n  "%s": "%s"\n}\n' "$2" "$3" > "$1"
    return
  fi
  T_K=$2 T_V=$3 LC_ALL=C awk '
    BEGIN { k = ENVIRON["T_K"]; v = ENVIRON["T_V"]; re = "\"" k "\"[ \t]*:[ \t]*\"[^\"]*\"" }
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
    }' "$1" > "$1.temportal" && mv -f "$1.temportal" "$1"
}

# ------------------------------------------------------------------------------------------- where the project is

# locate DIR [up]: P is the project DIR is in, C its .claude/ and G the git directory that .claude/ would have. A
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
  G="$C/.git"
  DOCS="$C/temportal/docs"
  RUBRIC="$C/temportal/rubric.md"
  BASELINE="$C/temportal/catalog.tsv"
  EV="$G/temportal"
  return 0
}

# claude_state: STATE names what .claude/ is. repository: a git repository of its own, with its git directory in it.
# foreign: a checkout whose git directory is elsewhere, as a submodule's or a linked worktree's is, which temportal
# leaves to whatever made it. tracked: files that the git repository around the project tracks, which temportal leaves
# to that repository. plain: none of these, so temportal makes it a repository.
claude_state() {
  if [ -d "$G" ] && [ -f "$G/HEAD" ]; then
    STATE=repository
  elif [ -e "$G" ]; then
    STATE=foreign
  elif [ -n "$(git -C "$P" ls-files -- .claude 2>/dev/null | head -n 1)" ]; then
    STATE=tracked
  else
    STATE=plain
  fi
}

# project: the project of a command the model runs, found from where the session started, or from the working
# directory when no session gave one.
project() {
  if locate "${CLAUDE_PROJECT_DIR:-$PWD}" up; then return 0; fi
  warn "temportal: no project here: neither ${CLAUDE_PROJECT_DIR:-$PWD} nor a directory above it has a .claude/ directory."
  return 1
}

# hook_project: the project of a hook that reads and writes only what is under .claude/.git, and only when .claude/
# is a repository already. It forks nothing unless the evidence directory has to be made.
hook_project() {
  locate "${CLAUDE_PROJECT_DIR:-$PWD}" || return 1
  [ -f "$G/HEAD" ] || return 1
  [ -d "$EV" ] || mkdir -p "$EV" || return 1
}

# read_hook KEY...: IN is the hook input, and H1, H2, H3 and H4 the string values of the KEYs in it, in order. A path's
# backslashes become slashes.
read_hook() {
  IN=$(cat)
  H1= H2= H3= H4=
  rh_out=$(printf '%s' "$IN" | LC_ALL=C awk -v keys="$*" "$LIB_AWK"'
    { s = s $0 "\n" }
    END {
      n = split(keys, k, " ")
      for (i = 1; i <= n; i++) {
        v = jfield(s, k[i])
        if (k[i] == "cwd" || k[i] ~ /_path$/) gsub(/\\/, "/", v)
        print v
      }
    }')
  { IFS= read -r H1; IFS= read -r H2; IFS= read -r H3; IFS= read -r H4; } <<EOF
$rh_out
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

# ------------------------------------------------------------------------------------------------- awk library

# LIB_AWK is the awk that the other programs share. Every program runs with LC_ALL=C, so it reads bytes.
LIB_AWK='
BEGIN {
  for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i
  RUBRIC_REL = ".claude/temportal/rubric.md"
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

# jstr S P: the JSON string whose text starts at P in S, just after its opening quote, unescaped. JEND is where it
# ends, after its closing quote. An escaped control character is a space, and \n is a newline when JNL is 1.
function jstr(s, p,    n, out, from, c, d) {
  n = length(s)
  out = ""
  from = p
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") {
      JEND = p + 1
      return out substr(s, from, p - from)
    }
    if (c == "\\") {
      out = out substr(s, from, p - from)
      d = substr(s, p + 1, 1)
      if (d == "u") {
        out = out utf8(hex4(substr(s, p + 2, 4)))
        p += 6
      } else {
        if (d == "n") out = out (JNL ? "\n" : " ")
        else if (d == "t" || d == "r" || d == "b" || d == "f") out = out " "
        else out = out d
        p += 2
      }
      from = p
      continue
    }
    p++
  }
  JEND = n + 1
  return out substr(s, from)
}

# jfield S KEY: the string value of the first "KEY": "..." in S. Inside a JSON string every quote is written \", so
# the first match is a real key and never text inside another value.
function jfield(s, key) {
  if (!match(s, "\"" key "\"[ \t\r\n]*:[ \t\r\n]*\"")) return ""
  return jstr(s, RSTART + RLENGTH)
}

function jtrue(s, key) { return match(s, "\"" key "\"[ \t\r\n]*:[ \t\r\n]*true") > 0 }

# jskip S P: JEND is where the JSON string whose text starts at P ends.
function jskip(s, p,    n, c) {
  n = length(s)
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") { JEND = p + 1; return }
    p += (c == "\\") ? 2 : 1
  }
  JEND = n + 1
}

# jend S P: where the object or array that opens at P in S closes.
function jend(s, p,    n, c, depth) {
  n = length(s)
  depth = 0
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") { jskip(s, p + 1); p = JEND; continue }
    if (c == "{" || c == "[") depth++
    else if (c == "}" || c == "]") { depth--; if (depth == 0) return p }
    p++
  }
  return n
}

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

# hash S: sixteen hex digits that stand for S, from two 32-bit string hashes, so every awk computes the same ones.
function hash(s,    i, n, c, h1, h2) {
  h1 = 5381
  h2 = 0
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = ORD[substr(s, i, 1)]
    h1 = (h1 * 33 + c) % 4294967296
    h2 = (h2 * 65599 + c) % 4294967296
  }
  return hex8(h1) hex8(h2)
}

# ymd T: the date, in UTC, of T seconds since 1970.
function ymd(t,    z, era, doe, yoe, y, doy, mp, d, m) {
  z = int(t / 86400) + 719468
  era = int(z / 146097)
  doe = z - era * 146097
  yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
  y = yoe + era * 400
  doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
  mp = int((5 * doy + 2) / 153)
  d = doy - int((153 * mp + 2) / 5) + 1
  m = mp < 10 ? mp + 3 : mp - 9
  if (m <= 2) y++
  return sprintf("%04d-%02d-%02d", y, m, d)
}

# native P: P in the form every shell on the system reads, which on Windows is E:/x for /e/x and for E:\x.
function native(p) {
  gsub(/\\/, "/", p)
  if (ENVIRON["T_WIN"] == 1 && p ~ /^\/[A-Za-z]\//) p = toupper(substr(p, 2, 1)) ":" substr(p, 3)
  return p
}

function cmdline() { return "sh \"" native(ENVIRON["T_CMD"]) "\"" }

function squash(v) {
  gsub(/[ \t\r\n]+/, " ", v)
  sub(/^ /, "", v)
  sub(/ $/, "", v)
  return substr(v, 1, 300)
}

# tracked TOOL: whether calls of TOOL are told apart by a signature, and so can be seen recurring.
function tracked(tool) { return tool ~ /^(Bash|PowerShell|Read|Grep|Glob|WebFetch|WebSearch|Skill|Agent|Task)$/ }

# sig TOOL INPUT: the signature of a call, the tool and what it was called on, by which the same call is known in
# another session. Calls of this script are not signed, since they are the rubric being kept.
function sig(tool, o,    v, w) {
  if (tool == "Bash" || tool == "PowerShell") v = jfield(o, "command")
  else if (tool == "Read") { v = jfield(o, "file_path"); gsub(/\\/, "/", v) }
  else if (tool == "Grep" || tool == "Glob") {
    v = jfield(o, "pattern")
    w = jfield(o, "path")
    gsub(/\\/, "/", w)
    if (w != "") v = v " in " w
  } else if (tool == "WebFetch") v = jfield(o, "url")
  else if (tool == "WebSearch") v = jfield(o, "query")
  else if (tool == "Skill") v = jfield(o, "skill")
  else if (tool == "Agent" || tool == "Task") {
    v = jfield(o, "subagent_type")
    w = jfield(o, "description")
    if (v != "" && w != "") v = v ": " w
    else v = v w
  } else return ""
  v = squash(v)
  if (v == "" || index(v, "temportal.sh")) return ""
  return tool "(" v ")"
}

# clean T: what of a prompt the user wrote, without fenced code, quoted lines, and blocks that open with a tag, such as
# pasted content, task notifications and reminders.
function clean(t,    k, L, i, out, tag, skip, fence) {
  k = split(t, L, "\n")
  out = ""
  skip = ""
  fence = 0
  for (i = 1; i <= k; i++) {
    if (skip != "") { if (index(L[i], "</" skip ">")) skip = ""; continue }
    if (L[i] ~ /^[ \t]*(```|~~~)/) { fence = !fence; continue }
    if (fence || L[i] ~ /^[ \t]*>/) continue
    if (match(L[i], /^[ \t]*<[A-Za-z][A-Za-z0-9_-]*/)) {
      tag = substr(L[i], RSTART, RLENGTH)
      sub(/^[ \t]*</, "", tag)
      if (!index(L[i], "</" tag ">")) skip = tag
      continue
    }
    out = out L[i] "\n"
  }
  return out
}

# sentences T OUT: the sentences of T of five words or more, in OUT from 1, lower case and without punctuation, so a
# sentence written again is the same text. It returns how many there are.
function sentences(t, out,    n, k, L, i, line, m, S, j, w, x) {
  n = 0
  k = split(t, L, "\n")
  for (i = 1; i <= k; i++) {
    line = L[i]
    gsub(/[.!?]+[ \t]+/, "\n", line)
    sub(/[.!?]+$/, "", line)
    m = split(line, S, "\n")
    for (j = 1; j <= m; j++) {
      x = tolower(S[j])
      gsub(/[^a-z0-9\200-\377]+/, " ", x)
      sub(/^ +/, "", x)
      sub(/ +$/, "", x)
      if (split(x, w, " ") >= 5) out[++n] = substr(x, 1, 300)
    }
  }
  return n
}

# read_rubric F RAW: the rubric in F. DOC and TURN hold the ids of its two parts, DORD and TORD their order and DN and
# TN their counts, F[id, field] each field of an entry, with V, INTO, ITEM and AT its verdict, place, item hash and
# date, and HDR[field] the fields of the Docs part. With RAW set, RAW[id] holds each entry as written.
function read_rubric(f, raw,    line, part, id, ph, k, v) {
  part = ""
  id = ""
  ph = 0
  while ((getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^## /) { part = substr(line, 4); id = ""; continue }
    if (line ~ /^### /) {
      id = substr(line, 5)
      ph = 0
      if (part == "Turns") { TURN[id] = 1; TORD[++TN] = id }
      else { DOC[id] = 1; DORD[++DN] = id }
      if (raw) RAW[id] = ""
      continue
    }
    if (id == "") {
      if (part == "Docs" && match(line, /^- [A-Z][a-z]+: /)) HDR[substr(line, 3, RLENGTH - 4)] = substr(line, RLENGTH + 1)
      continue
    }
    if (raw) RAW[id] = RAW[id] line "\n"
    if (ph < 2) {
      if (match(line, /^- [A-Z][a-z]+: /)) {
        ph = 1
        k = substr(line, 3, RLENGTH - 4)
        v = substr(line, RLENGTH + 1)
        F[id, k] = v
        if (k == "Verdict") V[id] = v
        else if (k == "Into") INTO[id] = v
        else if (k == "Item") ITEM[id] = v
        else if (k == "Assessed") AT[id] = v
      } else if (line == "" && ph == 1) ph = 2
    }
  }
  close(f)
}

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

function ctx(event, t) {
  print "{\"hookSpecificOutput\":{\"hookEventName\":\"" event "\",\"additionalContext\":\"" jesc(t) "\"}}"
}
'

# ITEMS_AWK reads pages and finds their items: each heading of the first four levels, and each table row whose first
# cell opens with a name in backticks. A heading's id is page#slug, its slug as the pages make it; a row's is
# page#slug/name, under the heading above it. A heading's text runs to the next heading, without the rows that are
# items of their own. With mode index it prints the index, a line for each item: its id, the hash of its text, its
# kind, its page, its line and its name, between tabs. With mode show it prints the text of the item want, and with
# mode grep the ids of the items whose id, name or text hold ENVIRON T_PAT, in any case.
ITEMS_AWK='
function slug(s) {
  s = tolower(s)
  gsub(/\]\([^)]*\)/, "", s)
  gsub(/[^a-z0-9]+/, "-", s)
  gsub(/^-+|-+$/, "", s)
  return s
}
function tslug(t) {
  gsub(/<[^>]*>/, "", t)
  gsub(/\[[^]]*\]/, "", t)
  gsub(/^[ \t]+|[ \t]+$/, "", t)
  gsub(/[ \t]+/, "-", t)
  gsub(/[^A-Za-z0-9_.+\/@=-]/, "", t)
  return t
}
function squeeze(t) {
  gsub(/[ \t]+/, " ", t)
  gsub(/ *\n */, "\n", t)
  gsub(/\n\n+/, "\n", t)
  return trimnl(t)
}
function uniq(id,    k) {
  if (!(id in used)) { used[id] = 1; return id }
  for (k = 2; (id "-" k) in used; k++) ;
  used[id "-" k] = 1
  return id "-" k
}
function item(id, kind, name, line, text) {
  if (mode == "index") print id "\t" hash(squeeze(text)) "\t" kind "\t" page "\t" line "\t" name
  else if (mode == "show") { if (id == want) { print text; found = 1 } }
  else if (index(tolower(id "\n" name "\n" text), pat)) print id
}
function flush() {
  if (hid != "") item(hid, "heading", hname, hline, htext)
  hid = ""
}
BEGIN {
  pat = tolower(ENVIRON["T_PAT"])
  if (mode == "index") print "#v" version
}
FNR == 1 {
  flush()
  page = FILENAME
  sub(/^.*\//, "", page)
  sub(/\.md$/, "", page)
  split("", used)
  fence = 0
  sect = ""
}
{ sub(/\r$/, "") }
/^[ \t>]*(```|~~~)/ { fence = !fence; if (hid != "") htext = htext "\n" $0; next }
fence { if (hid != "") htext = htext "\n" $0; next }
/^#+ / {
  match($0, /^#+/)
  if (RLENGTH <= 4) {
    flush()
    name = substr($0, RLENGTH + 2)
    sub(/[ \t]+#*[ \t]*$/, "", name)
    sect = slug(name)
    # A letter of the glossary and a list of links are no items.
    if (sect == "" || length(name) < 2 || name ~ /^(See also|Related resources|Next steps|Learn more)$/) next
    hid = uniq(page "#" sect)
    sect = substr(hid, length(page) + 2)
    hname = name
    hline = FNR
    htext = $0
    next
  }
}
/^\|[ \t]*`/ {
  tok = $0
  sub(/^\|[ \t]*`/, "", tok)
  sub(/`.*$/, "", tok)
  t = tslug(tok)
  if (t != "") {
    item(uniq(page "#" (sect == "" ? "top" : sect) "/" t), "row", tok, FNR, $0)
    next
  }
}
{ if (hid != "") htext = htext "\n" $0 }
END {
  flush()
  if (mode == "show" && !found) exit 1
}
'

# CATALOG_AWK sets the index of the pages beside the rubric, the baseline and the settings, and gives each item a
# state. With an entry: stale, a clone verdict whose item changed since it was assessed; missing, a clone verdict
# whose item is not in place; current, one that holds; changed, a skip verdict whose item changed since the baseline;
# gone, an entry whose item the pages no longer have. With none: unrecorded, an item in place in the settings; new,
# one the baseline lacks; changed, one that changed since the baseline; seen, one the baseline holds as it is. In
# place is known for three kinds of item only: a hook event, whose name is a key of the settings; an environment
# variable, likewise; and a tool, whose name opens a string there, such as a permission rule. out is list for a line
# an item, counts for key=value lines, and hook for the note a session start gives, as hook output.
CATALOG_AWK='
function detect(i,    nm, pg, k) {
  nm = INAME[i]
  pg = IP[i]
  if (pg == "hooks" && IK[i] == "heading" && nm ~ /^[A-Z][A-Za-z]+$/ && ((pg SUBSEP nm) in ROWNAME)) k = "e"
  else if (pg == "env-vars" && IK[i] == "row" && nm ~ /^[A-Z][A-Z0-9_]+$/) k = "v"
  else if (pg == "tools-reference" && IK[i] == "row" && nm ~ /^[A-Z][A-Za-z]+$/) k = "t"
  else return 0
  if ((k SUBSEP nm) in DSEEN) return 0
  DSEEN[k, nm] = 1
  if (k == "t") return (index(SET, "\"" nm "\"") || index(SET, "\"" nm "(")) ? 2 : 1
  return match(SET, "\"" nm "\"[ \t\r\n]*:") ? 2 : 1
}
function state(i,    id, h, d) {
  id = IID[i]
  h = IH[i]
  d = detect(i)
  if (id in DOC) {
    if (V[id] == "clone") {
      if (ITEM[id] != h) return "stale"
      if (d == 1) return "missing"
      return "current"
    }
    if (ITEM[id] == h || ((id in BASE) && BASE[id] == h)) return "current"
    return "changed"
  }
  if (d == 2) return "unrecorded"
  if (!(id in BASE)) return "new"
  if (BASE[id] != h) return "changed"
  return "seen"
}
function tally(st, id) {
  CNT[st]++
  if (CNT[st] <= 5) SAMPLE[st] = SAMPLE[st] (CNT[st] > 1 ? ", " : "") id
}
function listed(st, id, pg) {
  if (useSt && !(st in WANTST)) return 0
  if (wpage != "" && pg != wpage) return 0
  if (useIds && !(id in WANTID)) return 0
  return 1
}
# some ST WHAT: how many items are in the state ST, with up to five of them, and WHAT that state is.
function some(st, what) {
  return st " " CNT[st] " (" SAMPLE[st] (CNT[st] > 5 ? " and more" : "") "), " what
}
BEGIN {
  read_rubric(ENVIRON["T_RUBRIC"], 0)
  f = ENVIRON["T_BASE"]
  while ((getline line < f) > 0) {
    if (line ~ /^#/) continue
    split(line, a, "\t")
    BASE[a[1]] = a[2]
    haveBase = 1
  }
  close(f)
  SET = slurp(ENVIRON["T_SET1"]) slurp(ENVIRON["T_SET2"])
  if (ENVIRON["T_IDS"] != "") {
    useIds = 1
    f = ENVIRON["T_IDS"]
    while ((getline line < f) > 0) WANTID[line] = 1
    close(f)
  }
  if (ENVIRON["T_STATES"] != "") {
    useSt = 1
    n = split(ENVIRON["T_STATES"], a, ",")
    for (i = 1; i <= n; i++) WANTST[a[i]] = 1
  }
  wpage = ENVIRON["T_PAGE"]
  # With no baseline every item is new, so the list that names what calls for a verdict leaves new out.
  if (ENVIRON["T_DEFAULT"] == 1 && !haveBase && ("new" in WANTST)) { delete WANTST["new"]; leftnew = 1 }
  f = ENVIRON["T_ITEMS"]
  while ((getline line < f) > 0) {
    if (line ~ /^#/) continue
    split(line, a, "\t")
    N++
    IID[N] = a[1]; IH[N] = a[2]; IK[N] = a[3]; IP[N] = a[4]; INAME[N] = a[6]
    CUR[a[1]] = 1
    if (a[3] == "row") ROWNAME[a[4], a[6]] = 1
  }
  close(f)
  shown = 0
  for (i = 1; i <= N; i++) {
    st = state(i)
    tally(st, IID[i])
    if (out == "list" && listed(st, IID[i], IP[i])) { print st "\t" IID[i] "\t" INAME[i]; shown++ }
  }
  for (j = 1; j <= DN; j++) {
    id = DORD[j]
    if (id in CUR) continue
    tally("gone", id)
    pg = id
    sub(/#.*/, "", pg)
    if (out == "list" && listed("gone", id, pg)) { print "gone\t" id "\t"; shown++ }
  }
  fetched = ENVIRON["T_FETCHED"] != "" ? ymd(ENVIRON["T_FETCHED"] + 0) : "never"
  basedate = haveBase ? (HDR["Fetched"] != "" ? HDR["Fetched"] : "an unknown date") : "none"
  if (out == "list") {
    t = "# " shown " listed of " N " items; pages fetched " fetched "; baseline " basedate
    if (leftnew && CNT["new"]) t = t "; the " CNT["new"] " new items are left out until there is a baseline, and --state new lists them"
    print t
  } else if (out == "counts") {
    print "docs.fetched=" fetched
    print "docs.items=" N
    print "baseline=" basedate
    split("stale missing gone unrecorded changed new current seen", a, " ")
    for (i = 1; i <= 8; i++) print "catalog." a[i] "=" (CNT[a[i]] + 0)
    print "rubric.docs=" (DN + 0)
    print "rubric.turns=" (TN + 0)
  } else if (out == "hook") {
    cmd = cmdline()
    if (!haveBase) {
      t = "temportal: " RUBRIC_REL " has no baseline of Claude Code\047s reference pages yet. The pages (" ENVIRON["T_PAGES"] "), fetched " fetched ", define " N " items: their headings, and the rows of their tables that open with a name, such as a hook event, an environment variable, a CLI flag, a command or a tool, each with the place the pages give it."
      if (CNT["unrecorded"]) t = t " Of them, " some("unrecorded", "an item in place in the settings of .claude/ already, with no entry") "."
      t = t (CNT["unrecorded"] ? " `" cmd " catalog --state unrecorded` lists those," : " `" cmd " catalog --grep <word>` finds items by a word,") " `" cmd " show <id>` prints an item, and `" cmd " assess --seen` reads verdicts on stdin, writes them to the rubric and makes the pages as fetched its baseline, after which a session start names only the items that are new, that changed, or that are out of step with their verdict. `" cmd " help` gives the format."
      ctx("SessionStart", t)
      exit
    }
    parts = ""
    if (CNT["stale"]) parts = parts "; " some("stale", "a clone verdict whose item changed since it was assessed")
    if (CNT["missing"]) parts = parts "; " some("missing", "a clone verdict whose item is not in place")
    if (CNT["gone"]) parts = parts "; " some("gone", "an entry whose item the pages no longer have")
    if (CNT["unrecorded"]) parts = parts "; " some("unrecorded", "an item in place with no entry")
    if (CNT["changed"]) parts = parts "; " some("changed", "an item that changed since the baseline")
    if (CNT["new"]) parts = parts "; " some("new", "an item the baseline lacks")
    if (parts == "") exit
    t = "temportal: Claude Code\047s reference pages as fetched " fetched " differ from the baseline of " basedate " in " RUBRIC_REL ": " substr(parts, 3) ". `" cmd " catalog` lists them, `" cmd " show <id>` prints an item beside its baseline text and its entry, and `" cmd " assess --seen` records verdicts and moves the baseline to the pages as fetched."
    ctx("SessionStart", t)
  }
  exit
}
'

# EVIDENCE_AWK is what the prompt and batch hooks share. CUR holds this turn's signatures or sentences by id, in the
# order ORDER gives, and evidence adds those this session lacks to the index of their kind. Then it tells the turn of
# those that came up in at least MIN earlier sessions with no verdict, and of those with a clone verdict that came up
# in at least MIN sessions after its date. Each id is told once a session, and not in a subagent, whose evidence is
# recorded all the same. The ids told are added to the turn file, which the stop hook reads.
EVIDENCE_AWK='
function evidence(kind, min, event,    f, line, a, id, i, shownf, turnf, fresh, after, nf, na, disp, t) {
  read_rubric(ENVIRON["T_RUBRIC"], 0)
  f = ENVIRON["T_EV"] "/" kind
  while ((getline line < f) > 0) {
    split(line, a, "\t")
    id = a[3]
    if (!(id in CUR)) continue
    if (a[1] == SID) { MINE[id] = 1; continue }
    if ((id SUBSEP a[1]) in SEEN) continue
    SEEN[id, a[1]] = 1
    CNT[id]++
    if ((id in AT) && a[2] > AT[id]) AFTER[id]++
  }
  close(f)
  for (i = 1; i <= NCUR; i++) if (!(ORDER[i] in MINE)) print SID "\t" TODAY "\t" ORDER[i] "\t" CUR[ORDER[i]] >> f
  close(f)
  if (AGENT != "") return
  shownf = ENVIRON["T_EV"] "/shown-" SID
  while ((getline line < shownf) > 0) SHOWN[line] = 1
  close(shownf)
  turnf = ENVIRON["T_EV"] "/turn-" SID
  fresh = ""
  after = ""
  nf = 0
  na = 0
  for (i = 1; i <= NCUR && nf + na < 5; i++) {
    id = ORDER[i]
    if (id in SHOWN) continue
    disp = kind == "calls" ? CUR[id] : "\"" CUR[id] "\""
    if (id in V) {
      if (V[id] != "clone" || AFTER[id] + 0 < min) continue
      after = after (na++ ? "; " : "") disp " [" id "] in " AFTER[id] " sessions since the clone verdict of " AT[id] " put it into " INTO[id]
    } else {
      if (CNT[id] + 0 < min) continue
      fresh = fresh (nf++ ? "; " : "") disp " [" id "] in " CNT[id] " earlier sessions"
    }
    print id >> shownf
    print id "\t" disp >> turnf
  }
  close(shownf)
  close(turnf)
  if (nf + na == 0) return
  t = "temportal:"
  if (nf) t = t " " (kind == "calls" ? (nf > 1 ? "These calls ran" : "This call ran") : "The user said " (nf > 1 ? "these" : "this")) " in earlier sessions of this project as well, and " RUBRIC_REL " has no verdict for " (nf > 1 ? "them" : "it") ": " fresh "."
  if (na) t = t " " (kind == "calls" ? "These calls" : "These sentences") " came up again after a clone verdict, so that clone has not taken " (na > 1 ? "them" : "it") " off the turns: " after "."
  t = t " A file in .claude/ can take such " (kind == "calls" ? "work" : "a request") " off the turns to come: a permission rule, a hook, an environment variable, a command or a rule, each in the place Claude Code\047s reference pages define for it. `" cmdline() " catalog --grep <word>` searches those pages, and `" cmdline() " assess` records the verdict, clone with where or skip, for the next assessor."
  ctx(event, t)
}
'

BATCH_AWK='
{ s = s $0 "\n" }
END {
  SID = jfield(s, "session_id")
  if (SID == "" || SID ~ /[^A-Za-z0-9_-]/) exit
  AGENT = jfield(s, "agent_id")
  TODAY = ymd(ENVIRON["T_NOW"] + 0)
  pos = 1
  while (match(substr(s, pos), /"tool_name"[ \t\r\n]*:[ \t\r\n]*"/)) {
    tool = jstr(s, pos + RSTART + RLENGTH - 1)
    pos = JEND
    if (!tracked(tool)) continue
    rest = substr(s, pos)
    ti = match(rest, /"tool_input"[ \t\r\n]*:[ \t\r\n]*\{/) ? pos + RSTART + RLENGTH - 2 : 0
    tn = match(rest, /"tool_name"[ \t\r\n]*:/) ? pos + RSTART - 1 : 0
    if (!ti || (tn && tn < ti)) continue
    e = jend(s, ti)
    v = sig(tool, substr(s, ti, e - ti + 1))
    pos = e + 1
    if (v == "") continue
    id = "call-" substr(hash(v), 1, 12)
    if (!(id in CUR)) { CUR[id] = v; ORDER[++NCUR] = id }
  }
  if (NCUR) evidence("calls", ENVIRON["T_MIN"] + 0, "PostToolBatch")
}
'

PROMPT_AWK='
{ s = s $0 "\n" }
END {
  SID = jfield(s, "session_id")
  if (SID == "" || SID ~ /[^A-Za-z0-9_-]/) exit
  AGENT = jfield(s, "agent_id")
  TODAY = ymd(ENVIRON["T_NOW"] + 0)
  if (AGENT == "") {
    turnf = ENVIRON["T_EV"] "/turn-" SID
    printf "" > turnf
    close(turnf)
  }
  JNL = 1
  text = jfield(s, "prompt")
  JNL = 0
  k = sentences(clean(text), ST)
  for (i = 1; i <= k; i++) {
    id = "said-" substr(hash(ST[i]), 1, 12)
    if (!(id in CUR)) { CUR[id] = ST[i]; ORDER[++NCUR] = id }
  }
  if (NCUR) evidence("said", ENVIRON["T_MIN"] + 0, "UserPromptSubmit")
}
'

# STOP_AWK prints the hook output that keeps the turn going when it was told of recurrences that still have no verdict
# from today, and sid: and the session id when the turn may end. It keeps a turn going once: not when the stop hook
# already did, and not in plan mode, where no file is written.
STOP_AWK='
{ s = s $0 "\n" }
END {
  SID = jfield(s, "session_id")
  if (SID == "" || SID ~ /[^A-Za-z0-9_-]/) exit
  if (jtrue(s, "stop_hook_active") || jfield(s, "permission_mode") == "plan") { print "sid:" SID; exit }
  TODAY = ymd(ENVIRON["T_NOW"] + 0)
  read_rubric(ENVIRON["T_RUBRIC"], 0)
  f = ENVIRON["T_EV"] "/turn-" SID
  n = 0
  list = ""
  while ((getline line < f) > 0) {
    split(line, a, "\t")
    if ((a[1] in AT) && AT[a[1]] >= TODAY) continue
    list = list (n++ ? "; " : "") a[2] " [" a[1] "]"
  }
  close(f)
  if (!n) { print "sid:" SID; exit }
  ctx("Stop", "temportal: this turn met " (n == 1 ? "a recurrence" : n " recurrences") " with no verdict yet in " RUBRIC_REL ": " list ". `" cmdline() " assess` records a verdict for each, clone with the file in .claude/ that now takes it off the turns to come, or skip, each with a transcript for the next assessor. `" cmdline() " help` gives the format.")
}
'

# PAST_AWK reads the transcripts of earlier sessions, a JSON line an entry, for the sentences the user typed and the
# calls the model made, and adds them to the indexes as the prompt and batch hooks would have. Each transcript read is
# added to the past file, so none is read twice. A forked or resumed session's transcript holds copies of the prompts
# and calls of the one it came from, under the same ids. So each line it adds keeps the id of its prompt or call in a
# fifth column, and a prompt or call whose id was read already is a copy, which is not counted as coming up again.
PAST_AWK='
BEGIN {
  for (k = 1; k <= 2; k++) {
    f = ENVIRON["T_EV"] "/" (k == 1 ? "calls" : "said")
    while ((getline line < f) > 0) if (split(line, a, "\t") >= 5 && a[5] != "") ORIG[a[5]] = 1
    close(f)
  }
}
function done_file() { if (FILE != "") print FILE >> (ENVIRON["T_EV"] "/past") }
FNR == 1 {
  done_file()
  FILE = FILENAME
  sub(/^.*\//, "", FILE)
  sub(/\.jsonl$/, "", FILE)
  DATE = ""
  split("", DONE)
}
DATE == "" && match($0, /"timestamp":"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) { DATE = substr($0, RSTART + 13, 10) }
index($0, "\"kind\":\"human\"") && index($0, "\"type\":\"user\"") {
  o = jfield($0, "promptId")
  if (o == "") o = jfield($0, "uuid")
  if (o != "") {
    if ((o in ORIG) && ORIG[o] != FILE) next
    ORIG[o] = FILE
  }
  text = ""
  JNL = 1
  if (match($0, /"message":\{"role":"user","content":"/)) text = jstr($0, RSTART + RLENGTH)
  else if (match($0, /"message":\{"role":"user","content":\[/)) {
    q = RSTART + RLENGTH - 1
    blk = substr($0, q, jend($0, q) - q + 1)
    while (match(blk, /"text":"/)) {
      text = text jstr(blk, RSTART + RLENGTH) "\n"
      blk = substr(blk, JEND)
    }
  }
  JNL = 0
  k = sentences(clean(text), ST)
  for (i = 1; i <= k; i++) {
    id = "said-" substr(hash(ST[i]), 1, 12)
    if (!(id in DONE)) { DONE[id] = 1; print FILE "\t" DATE "\t" id "\t" ST[i] "\t" o >> (ENVIRON["T_EV"] "/said") }
  }
}
index($0, "\"type\":\"tool_use\"") {
  pos = 1
  while (match(substr($0, pos), /"type":"tool_use"/)) {
    pos += RSTART + RLENGTH - 1
    o = ""
    if (match(substr($0, pos), /^,"id":"/)) {
      o = jstr($0, pos + RLENGTH)
      pos = JEND
    }
    if (o != "") {
      if ((o in ORIG) && ORIG[o] != FILE) continue
      ORIG[o] = FILE
    }
    if (!match(substr($0, pos), /"name":"/)) break
    tool = jstr($0, pos + RSTART + RLENGTH - 1)
    pos = JEND
    if (!tracked(tool)) continue
    if (!match(substr($0, pos), /"input":\{/)) break
    q = pos + RSTART + RLENGTH - 2
    e = jend($0, q)
    pos = e + 1
    v = sig(tool, substr($0, q, e - q + 1))
    if (v == "") continue
    id = "call-" substr(hash(v), 1, 12)
    if (!(id in DONE)) { DONE[id] = 1; print FILE "\t" DATE "\t" id "\t" v "\t" o >> (ENVIRON["T_EV"] "/calls") }
  }
}
END { done_file() }
'

# ASSESS_AWK reads entries on stdin and writes the rubric whole to ENVIRON T_OUT. An entry is a header line, ## <id>:
# clone <where>, ## <id>: skip or ## <id>: drop, and a transcript under it. drop takes an entry out of the rubric.
# Nothing is written when an entry is wrong, and each fault is named.
ASSESS_AWK='
function evread(f,    line, a) {
  while ((getline line < f) > 0) {
    split(line, a, "\t")
    EVT[a[3]] = a[4]
    if (!((a[3] SUBSEP a[1]) in EVS)) { EVS[a[3], a[1]] = 1; EVN[a[3]]++ }
  }
  close(f)
}
function bad(msg) {
  print "temportal: assess: " msg > "/dev/stderr"
  BAD = 1
}
function head() {
  return "# Rubric\n\n" \
    "This file is the temportal plugin\047s running rubric for the project it is in. A project is a directory with a\n" \
    "`.claude/` directory, and that `.claude/` is a git repository of its own, which temportal commits at the end of\n" \
    "each turn and session as checkpoints of what the project has come to hold there. Under Docs is what was judged of\n" \
    "the items of Claude Code\047s reference pages, each a heading or a named row of a table: `clone` when the project\n" \
    "has the item in the place the pages define for it, such as a hook or an environment variable in\n" \
    "`.claude/settings.json`, and `skip` when the project does without it. `catalog.tsv` beside this file is the\n" \
    "baseline that the pages are set against when they are fetched again. Under Turns is what was judged of the calls\n" \
    "and requests that recurred across the project\047s sessions: `clone` when a file in `.claude/` now takes one off\n" \
    "the turns to come, and `skip` when nothing should. Each entry ends with a compressed transcript of its\n" \
    "assessment, written for the agent that assesses next: what was weighed, what was taken on trust, and what would\n" \
    "change the verdict. temportal\047s `assess` writes this file, so an entry is changed through it and not by hand.\n"
}
function entry(id,    b) {
  if (id in DROP) return
  b = (id in NEW) ? NEW[id] : trimnl(RAW[id])
  printf "\n### %s\n\n%s\n", id, b > OUT
}
BEGIN {
  TODAY = ymd(ENVIRON["T_NOW"] + 0)
  SEEN_ = ENVIRON["T_SEEN"] == 1
  read_rubric(ENVIRON["T_RUBRIC"], 1)
  f = ENVIRON["T_ITEMS"]
  while ((getline line < f) > 0) {
    if (line ~ /^#/) continue
    split(line, a, "\t")
    IH[a[1]] = a[2]
  }
  close(f)
  evread(ENVIRON["T_EV"] "/calls")
  evread(ENVIRON["T_EV"] "/said")
}
{ sub(/\r$/, "") }
/^## / {
  rest = substr($0, 4)
  sub(/^ +/, "", rest)
  if (match(rest, /: +clone( +|$)/)) { id = substr(rest, 1, RSTART - 1); vd = "clone"; wh = substr(rest, RSTART + RLENGTH) }
  else if (match(rest, /: +skip *$/)) { id = substr(rest, 1, RSTART - 1); vd = "skip"; wh = "" }
  else if (match(rest, /: +drop *$/)) { id = substr(rest, 1, RSTART - 1); vd = "drop"; wh = "" }
  else {
    bad("a header line reads ## <id>: clone <where>, ## <id>: skip or ## <id>: drop, and this one does not: " $0)
    cur = 0
    next
  }
  sub(/ +$/, "", wh)
  NE++
  EID[NE] = id; EVD[NE] = vd; EWH[NE] = wh; ETX[NE] = ""
  cur = NE
  next
}
/^###/ { bad("no transcript line begins with ###: " $0); next }
{
  if (cur) ETX[cur] = ETX[cur] $0 "\n"
  else if ($0 ~ /[^ \t]/) pre = 1
}
END {
  if (pre) bad("text comes before the first ## line")
  for (i = 1; i <= NE; i++) {
    id = EID[i]
    ETX[i] = trimnl(ETX[i])
    if (id in TWICE) { bad(id ": assessed twice"); continue }
    TWICE[id] = 1
    if (id ~ /^(call|said)-[0-9a-f]+$/) {
      EK[i] = "t"
      if (!(id in EVT) && !(id in TURN)) { bad(id ": no recurrence has that id"); continue }
    } else if (id ~ /^[a-z0-9-]+#[^ ]+$/) {
      EK[i] = "d"
      if (!(id in IH) && !(id in DOC)) { bad(id ": the pages have no item with that id, and the rubric has no entry for it"); continue }
    } else { bad(id ": not an id; an item has page#section or page#section/name, a recurrence call-... or said-..."); continue }
    if (EVD[i] == "drop") {
      if (!(id in DOC) && !(id in TURN)) bad(id ": drop takes an entry out, and the rubric has none for it")
      continue
    }
    if (EVD[i] == "clone" && EWH[i] == "") bad(id ": clone takes the place the item went into, as in ## " id ": clone .claude/settings.json")
    if (ETX[i] == "") bad(id ": the entry has no transcript")
  }
  if (!NE && !SEEN_) bad("no entries came on stdin")
  if (BAD) exit 1
  nc = ns = nd = 0
  for (i = 1; i <= NE; i++) {
    id = EID[i]
    if (EVD[i] == "drop") { DROP[id] = 1; nd++; continue }
    b = "- Verdict: " EVD[i] "\n"
    if (EVD[i] == "clone") b = b "- Into: " EWH[i] "\n"
    if (EK[i] == "d") b = b "- Item: " ((id in IH) ? IH[id] : "gone") "\n"
    else {
      k = id ~ /^call-/ ? "Call" : "Said"
      b = b "- " k ": " ((id in EVT) ? EVT[id] : F[id, k]) "\n"
      b = b "- Sessions: " ((id in EVN) ? EVN[id] : F[id, "Sessions"]) "\n"
    }
    NEW[id] = b "- Assessed: " TODAY "\n\n" ETX[i]
    if (EK[i] == "d" && !(id in DOC)) { DOC[id] = 1; DORD[++DN] = id }
    if (EK[i] == "t" && !(id in TURN)) { TURN[id] = 1; TORD[++TN] = id }
    if (EVD[i] == "clone") nc++
    else ns++
  }
  OUT = ENVIRON["T_OUT"]
  fetched = SEEN_ ? ymd(ENVIRON["T_FETCHED"] + 0) : HDR["Fetched"]
  printf "%s", head() > OUT
  if (DN || (fetched != "" && fetched != "never")) {
    printf "\n## Docs\n\n- Source: %s\n- Pages: %s\n- Fetched: %s\n- Written: %s\n", ENVIRON["T_SOURCE"], ENVIRON["T_PAGES"], (fetched == "" ? "never" : fetched), TODAY > OUT
    for (j = 1; j <= DN; j++) entry(DORD[j])
  }
  if (TN) {
    printf "\n## Turns\n\n- Written: %s\n", TODAY > OUT
    for (j = 1; j <= TN; j++) entry(TORD[j])
  }
  close(OUT)
  print "temportal: " RUBRIC_REL " written: " nc " clone, " ns " skip, " nd " dropped."
}
'

# --------------------------------------------------------------------------------------- what session start does

# ensure_excludes: .claude's repository leaves out Claude Code's running state and temportal's copy of the pages.
ensure_excludes() {
  # shellcheck disable=SC2086
  add_lines "$G/info/exclude" "# temportal: what Claude Code writes while it runs, and temportal's copy of the pages" \
    $RUNTIME_PATHS /temportal/docs/ || :
}

# exclude_nested: .claude's repository leaves out the repositories inside .claude/ that are not its own: a clone, which
# git lists as a directory, and a bare repository, whose HEAD and config it lists as files.
exclude_nested() {
  en_new=$(git -C "$C" -c core.quotePath=false status --porcelain --untracked-files=all 2>/dev/null | LC_ALL=C awk '
    /^\?\? / {
      p = substr($0, 4)
      if (p ~ /\/$/) want["/" p] = 1
      else files[p] = 1
    }
    END {
      for (p in files) if (p ~ /\/HEAD$/) {
        d = substr(p, 1, length(p) - 5)
        if ((d "/config") in files) want["/" d "/"] = 1
      }
      for (w in want) print w
    }')
  [ -n "$en_new" ] || return 0
  en_ifs=$IFS
  IFS=$NL
  set -f
  # shellcheck disable=SC2086
  set -- $en_new
  set +f
  IFS=$en_ifs
  add_lines "$G/info/exclude" "# temportal: repositories of their own inside .claude/" "$@" || :
}

ensure_pre_push() {
  [ -f "$ASSETS/pre-push.tmpl" ] || return 0
  [ -z "$(git -C "$C" config core.hooksPath 2>/dev/null)" ] || return 0
  ep_f="$G/hooks/pre-push"
  if [ -f "$ep_f" ]; then
    # Another hook is someone else's, and an up-to-date one needs nothing.
    grep -q 'temportal' "$ep_f" || return 0
    cmp -s "$ASSETS/pre-push.tmpl" "$ep_f" && return 0
  fi
  mkdir -p "$G/hooks" && cp "$ASSETS/pre-push.tmpl" "$ep_f" && chmod +x "$ep_f"
}

# ensure_outer_exclude: the git repository around the project, if there is one, ignores .claude/ through its own local
# exclude file, unless something ignores it there already.
ensure_outer_exclude() {
  oe_pre=$(git -C "$P" rev-parse --show-prefix 2>/dev/null) || return 0
  git -C "$P" check-ignore -q .claude/ 2>/dev/null && return 0
  oe_ex=$(git -C "$P" rev-parse --git-path info/exclude 2>/dev/null) || return 0
  case $oe_ex in /* | [A-Za-z]:*) ;; *) oe_ex="$P/$oe_ex" ;; esac
  add_lines "$oe_ex" "# temportal: .claude/ is a git repository of its own" "/${oe_pre}.claude/" || :
}

# ensure_plans: Claude Code writes plan files to .claude/plans, by .claude/settings.json, unless that sends them
# elsewhere already.
ensure_plans() {
  ep_f="$C/settings.json"
  # A value in settings.local.json is the user's, and would win over one written here.
  [ -f "$C/settings.local.json" ] && grep -q '"plansDirectory"[[:space:]]*:' "$C/settings.local.json" && return 0
  if [ ! -f "$ep_f" ] || [ -z "$(tr -d ' \t\r\n{}' < "$ep_f")" ]; then
    printf '{\n  "$schema": "%s",\n  "plansDirectory": ".claude/plans"\n}\n' "$SCHEMA" > "$ep_f" || return 0
  elif grep -q '"plansDirectory"[[:space:]]*:' "$ep_f"; then
    return 0
  else
    json_set "$ep_f" plansDirectory .claude/plans || return 0
  fi
  SETTINGS_NOTE="${SETTINGS_NOTE}.claude/settings.json now sends plan files to .claude/plans. "
}

# ensure_memory: Claude Code keeps the project's auto memory in .claude/memory, by .claude/settings.local.json, which
# names the folder by its full path, as that setting needs. A value that names the memory folder of another .claude/
# is one the project left behind when it moved, and is set again; any other value is the user's, and stays. When the
# setting is first written, the memory Claude Code kept for the project until now, beside the session's transcript,
# is copied in. Later sessions copy what Claude Code wrote there since, before it read the setting.
ensure_memory() {
  em_f="$C/settings.local.json"
  em_want="$(native "$C")/memory"
  em_cur=
  [ -f "$em_f" ] && em_cur=$(sed -n 's/.*"autoMemoryDirectory"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$em_f" | head -n 1)
  if [ -z "$em_cur" ] && [ -f "$C/settings.json" ] && grep -q '"autoMemoryDirectory"' "$C/settings.json"; then return 0; fi
  em_from=
  [ -n "$H3" ] && em_from="${H3%/*}/memory"
  em_mark="$EV/memory-copied"
  if [ -n "$em_cur" ]; then
    to_slashes "$em_cur"
    em_cur=$SL
    while :; do case $em_cur in *//*) em_cur="${em_cur%%//*}/${em_cur#*//}" ;; *) break ;; esac; done
    if [ "$em_cur" = "$em_want" ]; then
      [ -f "$em_mark" ] || { : > "$em_mark"; return 0; }
      [ -n "$em_from" ] && [ -d "$em_from" ] || return 0
      em_list=$(cd "$em_from" && find . -type f -newer "$em_mark" 2>/dev/null)
      [ -n "$em_list" ] || return 0
      copy_memory "$em_from" "$em_list"
      : > "$em_mark"
      return 0
    fi
    case $em_cur in */.claude/memory) ;; *) return 0 ;; esac
  fi
  json_set "$em_f" autoMemoryDirectory "$em_want" || return 0
  mkdir -p "$C/memory"
  em_n=0
  if [ -n "$em_from" ] && [ -d "$em_from" ]; then
    em_list=$(cd "$em_from" && find . -type f 2>/dev/null)
    [ -n "$em_list" ] && copy_memory "$em_from" "$em_list"
  fi
  : > "$em_mark"
  SETTINGS_NOTE="${SETTINGS_NOTE}.claude/settings.local.json now sends auto memory to .claude/memory"
  if [ "$em_n" -gt 0 ]; then SETTINGS_NOTE="$SETTINGS_NOTE, where $em_n files of it were copied from $(native "$em_from")"; fi
  SETTINGS_NOTE="$SETTINGS_NOTE. "
}

# copy_memory FROM LIST: the files of LIST, paths under FROM a line, come into .claude/memory. A file it lacks is
# copied; the index, MEMORY.md, gains the lines it lacks; any other file that differs lands beside its own.
copy_memory() {
  em_n=0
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
}

mode_session_start() {
  read_hook session_id cwd transcript_path source
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then locate "$CLAUDE_PROJECT_DIR"; else locate "${H2:-$PWD}"; fi || return 0
  claude_state
  case $STATE in
    foreign)
      emit SessionStart "" "temportal: $(native "$C")/.git is not a directory, as a submodule's or a linked worktree's is not, so temportal leaves .claude/ as it is."
      return 0
      ;;
    tracked)
      emit SessionStart "" "temportal: the git repository around $(native "$P") tracks files in .claude/, so temportal leaves .claude/ to it. With them untracked there (git rm -r --cached .claude), temportal makes .claude/ a repository of its own."
      return 0
      ;;
  esac
  ss_new=0
  if [ "$STATE" = plain ]; then
    git init -q "$C" >/dev/null 2>&1 || return 0
    ss_new=1
  fi
  mkdir -p "$EV"
  SETTINGS_NOTE=
  ensure_excludes
  ensure_pre_push
  ensure_outer_exclude
  ensure_plans
  ensure_memory
  # This session's evidence comes from its own hooks, so the transcript reader never reads it.
  if [ -n "$H1" ]; then
    { [ -f "$EV/past" ] && grep -Fxq -- "$H1" "$EV/past"; } || say "$H1" >> "$EV/past"
  fi
  find "$EV" \( -name 'turn-*' -o -name 'shown-*' \) -mtime +1 -exec rm -f {} + 2>/dev/null
  spawn checkpoint SessionStart "$H1" "$P"
  [ -n "$H3" ] && spawn index-past "${H3%/*}" "$H1" "$P"
  ss_ctx=
  ss_sys=
  if [ "$ss_new" = 1 ]; then
    ss_sys="temportal: $(native "$C") is now a git repository of its own, which temportal commits at the end of each turn and session and never pushes."
    ss_ctx="temportal: the .claude/ of this session's project, $(native "$P"), is now a git repository of its own. temportal commits it at the end of each turn and session, as checkpoints of what the project has come to hold there, and never pushes it; the git repository around the project ignores .claude/ through its local exclude file."
  fi
  if [ -n "$SETTINGS_NOTE" ]; then
    if [ -n "$ss_ctx" ]; then ss_ctx="$ss_ctx ${SETTINGS_NOTE% }"; else ss_ctx="temportal: ${SETTINGS_NOTE% }"; fi
  fi
  emit SessionStart "$ss_ctx" "$ss_sys"
}

# ------------------------------------------------------------------------------------------------ the pages

# fetch_pages: the pages, fetched into DOCS, each kept as it was when its fetch fails. FETCHED_NEW is 1 when one of
# them changed. It fails when none could be fetched.
fetch_pages() {
  FETCHED_NEW=0
  fp_any=0
  case $DOCS_BASE in
    *://*)
      command -v curl >/dev/null 2>&1 || return 1
      set --
      for fp_p in $DOCS_PAGES; do set -- "$@" -o "$DOCS/$fp_p.md.part" "$DOCS_BASE/$fp_p.md"; done
      curl -fsSL --max-time 30 "$@" 2>/dev/null
      ;;
    *)
      for fp_p in $DOCS_PAGES; do cp "$DOCS_BASE/$fp_p.md" "$DOCS/$fp_p.md.part" 2>/dev/null; done
      ;;
  esac
  for fp_p in $DOCS_PAGES; do
    fp_f="$DOCS/$fp_p.md"
    if [ -s "$fp_f.part" ]; then
      fp_any=1
      if cmp -s "$fp_f.part" "$fp_f"; then rm -f "$fp_f.part"; else mv -f "$fp_f.part" "$fp_f" && FETCHED_NEW=1; fi
    else
      rm -f "$fp_f.part"
    fi
  done
  [ "$fp_any" = 1 ]
}

build_items() {
  set --
  for bi_p in $DOCS_PAGES; do [ -f "$DOCS/$bi_p.md" ] && set -- "$@" "$DOCS/$bi_p.md"; done
  [ $# -gt 0 ] || return 1
  LC_ALL=C awk -v mode=index -v version="$ITEMS_VERSION" "$LIB_AWK$ITEMS_AWK" "$@" > "$DOCS/items.tsv.part" &&
    mv -f "$DOCS/items.tsv.part" "$DOCS/items.tsv"
}

# catalog OUT: CATALOG_AWK run over the project, listing only the states CAT_STATES names, the page CAT_PAGE and the
# ids in the file CAT_IDS, where the caller set them.
CAT_STATES=
CAT_PAGE=
CAT_IDS=
CAT_DEFAULT=0
catalog() {
  ca_fetched=
  [ -f "$DOCS/fetched" ] && read -r ca_fetched < "$DOCS/fetched"
  T_RUBRIC=$RUBRIC T_BASE=$BASELINE T_ITEMS="$DOCS/items.tsv" T_SET1="$C/settings.json" T_SET2="$C/settings.local.json" \
    T_FETCHED=$ca_fetched T_PAGES=$(printf '%s' "$DOCS_PAGES" | tr ' ' ',' | sed 's/,/, /g') T_CMD=$CMD_PATH \
    T_WIN=$ON_WINDOWS T_STATES=$CAT_STATES T_PAGE=$CAT_PAGE T_IDS=$CAT_IDS T_DEFAULT=$CAT_DEFAULT \
    LC_ALL=C awk -v out="$1" "$LIB_AWK$CATALOG_AWK"
}

# The docs hook runs apart from the session, so it may take its time. It fetches the pages when its copy is older than
# DOCS_TTL, indexes their items when they changed, and tells the session what of them is out of step with the rubric.
mode_docs() {
  read_hook session_id cwd
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then locate "$CLAUDE_PROJECT_DIR"; else locate "${H2:-$PWD}"; fi || return 0
  claude_state
  case $STATE in repository | plain) ;; *) return 0 ;; esac
  mkdir -p "$DOCS" || return 0
  now
  dm_fetched=
  [ -f "$DOCS/fetched" ] && read -r dm_fetched < "$DOCS/fetched"
  dm_due=0
  case $dm_fetched in '' | *[!0-9]*) dm_due=1 ;; *) [ $((NOW - dm_fetched)) -ge "$DOCS_TTL" ] && dm_due=1 ;; esac
  for dm_p in $DOCS_PAGES; do [ -f "$DOCS/$dm_p.md" ] || dm_due=1; done
  dm_built=0
  if [ "$dm_due" = 1 ] && fetch_pages; then
    say "$NOW" > "$DOCS/fetched"
    [ "$FETCHED_NEW" = 1 ] && build_items && dm_built=1
  fi
  dm_v=
  [ -f "$DOCS/items.tsv" ] && read -r dm_v < "$DOCS/items.tsv"
  if [ "$dm_built" = 0 ] && [ "$dm_v" != "#v$ITEMS_VERSION" ]; then build_items || return 0; fi
  [ -f "$DOCS/items.tsv" ] || return 0
  catalog hook
}

# -------------------------------------------------------------------------------------------- the turn's hooks

mode_prompt() {
  hook_project || { cat >/dev/null; return 0; }
  now
  T_EV=$EV T_RUBRIC=$RUBRIC T_NOW=$NOW T_MIN=$SAID_MIN T_CMD=$CMD_PATH T_WIN=$ON_WINDOWS \
    LC_ALL=C awk "$LIB_AWK$EVIDENCE_AWK$PROMPT_AWK"
}

mode_batch() {
  hook_project || { cat >/dev/null; return 0; }
  now
  T_EV=$EV T_RUBRIC=$RUBRIC T_NOW=$NOW T_MIN=$CALLS_MIN T_CMD=$CMD_PATH T_WIN=$ON_WINDOWS \
    LC_ALL=C awk "$LIB_AWK$EVIDENCE_AWK$BATCH_AWK"
}

mode_stop() {
  hook_project || { cat >/dev/null; return 0; }
  now
  st_out=$(T_EV=$EV T_RUBRIC=$RUBRIC T_NOW=$NOW T_CMD=$CMD_PATH T_WIN=$ON_WINDOWS LC_ALL=C awk "$LIB_AWK$STOP_AWK")
  case $st_out in
    '{'*) say "$st_out" ;;
    sid:*) spawn checkpoint Stop "${st_out#sid:}" "$P" ;;
  esac
}

mode_session_end() {
  read_hook session_id cwd
  hook_project || return 0
  [ -n "$H1" ] && rm -f "$EV/turn-$H1" "$EV/shown-$H1"
  spawn checkpoint SessionEnd "$H1" "$P"
}

# ------------------------------------------------------------------------------------------ background runs

# checkpoint EVENT SESSION DIR: everything .claude/ holds that its repository does not leave out, committed, with
# EVENT and SESSION in the message. It commits only on a branch and between other operations, never during a merge,
# a rebase or the like, and with git's own hooks and signing as they are set.
cmd_checkpoint() {
  ck_event=${1:-Checkpoint}
  ck_sid=${2:-}
  locate "${3:-${CLAUDE_PROJECT_DIR:-$PWD}}" || return 0
  [ -f "$G/HEAD" ] || return 0
  read -r ck_head < "$G/HEAD" || return 0
  case $ck_head in "ref: refs/heads/"*) ;; *) return 0 ;; esac
  for ck_f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG rebase-merge rebase-apply; do
    [ -e "$G/$ck_f" ] && return 0
  done
  mkdir -p "$EV" || return 0
  lock "$EV/commit.lock" || return 0
  exclude_nested
  git -C "$C" add -A >/dev/null 2>&1
  if git -C "$C" diff --cached --quiet >/dev/null 2>&1; then
    unlock
    return 0
  fi
  ck_subject=$(git -C "$C" diff --cached --name-only --no-renames 2>/dev/null | LC_ALL=C awk -v ev="$ck_event" '
    NR <= 3 { s = s (NR > 1 ? ", " : "") $0 }
    END { if (NR > 3) s = s " (+" NR - 3 " more)"; print ev ": " s }')
  ck_body="Temportal-Event: $ck_event"
  [ -n "$ck_sid" ] && ck_body="$ck_body${NL}Temportal-Session: $ck_sid"
  # A repository whose user has no identity yet is given temportal's for its commits.
  if [ -n "$(git -C "$C" config user.email 2>/dev/null)" ]; then
    git -C "$C" commit -q -m "$ck_subject" -m "$ck_body" </dev/null >/dev/null 2>&1
  else
    git -c user.name=temportal -c user.email=temportal@localhost -C "$C" commit -q -m "$ck_subject" -m "$ck_body" \
      </dev/null >/dev/null 2>&1
  fi
  unlock
}

# index-past TRANSCRIPTS SESSION DIR: the latest PAST_SESSIONS transcripts in TRANSCRIPTS, apart from SESSION's and
# those read before, read into the indexes.
cmd_index_past() {
  ip_tdir=$1
  ip_sid=${2:-}
  locate "${3:-${CLAUDE_PROJECT_DIR:-$PWD}}" || return 0
  [ -f "$G/HEAD" ] && [ -d "$ip_tdir" ] || return 0
  mkdir -p "$EV" || return 0
  lock "$EV/index.lock" || return 0
  ip_past=
  [ -f "$EV/past" ] && ip_past=$(cat "$EV/past")
  set --
  for ip_f in $(ls -t "$ip_tdir" 2>/dev/null | grep '\.jsonl$' | head -n "$PAST_SESSIONS"); do
    ip_id=${ip_f%.jsonl}
    [ "$ip_id" = "$ip_sid" ] && continue
    case "$NL$ip_past$NL" in *"$NL$ip_id$NL"*) continue ;; esac
    set -- "$@" "$ip_tdir/$ip_f"
  done
  if [ $# -gt 0 ]; then
    T_EV=$EV LC_ALL=C awk "$LIB_AWK$PAST_AWK" "$@"
  fi
  unlock
}

# ------------------------------------------------------------------------------------------------- commands

cmd_status() {
  project || return 1
  claude_state
  say "project=$(native "$P")"
  say "claude=$STATE"
  if [ "$STATE" = repository ]; then
    read -r cs_head < "$G/HEAD"
    case $cs_head in "ref: refs/heads/"*) say "branch=${cs_head#ref: refs/heads/}" ;; *) say "branch=" ;; esac
    say "checkpoints=$(git -C "$C" rev-list --count HEAD 2>/dev/null || echo 0)"
    say "uncommitted=$(git -C "$C" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
  fi
  if [ -f "$RUBRIC" ]; then say "rubric=$RUBRIC_REL"; else say "rubric="; fi
  if [ -f "$DOCS/items.tsv" ]; then catalog counts; else say "docs.fetched=never"; fi
  for cs_k in calls said; do
    if [ -f "$EV/$cs_k" ]; then
      LC_ALL=C awk -F '\t' -v k="$cs_k" '{ id[$3] = 1; s[$1] = 1 } END { n = 0; m = 0; for (i in id) n++; for (j in s) m++; print "evidence." k "=" n " in " m " sessions" }' "$EV/$cs_k"
    else
      say "evidence.$cs_k=0 in 0 sessions"
    fi
  done
}

cmd_catalog() {
  cc_states=
  cc_page=
  cc_grep=
  cc_set=0
  while [ $# -gt 0 ]; do
    case $1 in
      --state) cc_states=${2:-}; cc_set=1; shift ;;
      --page) cc_page=${2:-}; shift ;;
      --grep) cc_grep=${2:-}; shift ;;
      *) warn "temportal: catalog takes --state STATES, --page PAGE and --grep WORD"; return 2 ;;
    esac
    [ $# -gt 0 ] && shift
  done
  project || return 1
  if [ ! -f "$DOCS/items.tsv" ]; then
    warn "temportal: the reference pages are not in $(native "$DOCS") yet; the next session start fetches them."
    return 1
  fi
  if [ "$cc_set" = 0 ]; then
    if [ -n "$cc_page$cc_grep" ]; then
      cc_states=all
    else
      cc_states=stale,missing,gone,unrecorded,changed,new
      CAT_DEFAULT=1
    fi
  fi
  [ "$cc_states" = all ] && cc_states=
  CAT_STATES=$cc_states
  CAT_PAGE=$cc_page
  if [ -n "$cc_grep" ]; then
    mk_tmp || return 1
    set --
    for cc_p in $DOCS_PAGES; do [ -f "$DOCS/$cc_p.md" ] && set -- "$@" "$DOCS/$cc_p.md"; done
    T_PAT=$cc_grep LC_ALL=C awk -v mode=grep "$LIB_AWK$ITEMS_AWK" "$@" > "$TMPD/ids"
    CAT_IDS="$TMPD/ids"
  fi
  catalog list
}

cmd_show() {
  cs_id=${1:-}
  [ -n "$cs_id" ] || { warn "temportal: show takes an id, as catalog lists them"; return 2; }
  project || return 1
  case $cs_id in
    call-* | said-*) show_turn "$cs_id" ;;
    *'#'*) show_doc "$cs_id" ;;
    *) warn "temportal: $cs_id is no id: an item's reads page#section or page#section/name, a recurrence's call-... or said-..."; return 2 ;;
  esac
}

show_doc() {
  sd_page=${1%%#*}
  sd_anchor=${1#*#}
  sd_anchor=${sd_anchor%%/*}
  mk_tmp || return 1
  say "$1" > "$TMPD/ids"
  sd_state=
  if [ -f "$DOCS/items.tsv" ]; then
    CAT_IDS="$TMPD/ids"
    sd_state=$(catalog list | sed -n '1{/^#/!p;}')
    sd_tab=$(printf '\t')
    sd_state=${sd_state%%"$sd_tab"*}
  fi
  case $DOCS_BASE in *://*) sd_url="$DOCS_BASE/$sd_page#$sd_anchor" ;; *) sd_url="$DOCS_BASE/$sd_page.md" ;; esac
  say "id: $1"
  say "state: $sd_state"
  say "page: $sd_url"
  if [ -f "$DOCS/$sd_page.md" ]; then
    say "--- in the pages as fetched"
    LC_ALL=C awk -v mode=show -v want="$1" "$LIB_AWK$ITEMS_AWK" "$DOCS/$sd_page.md" || say "(not there)"
  fi
  if [ -f "$DOCS/base/$sd_page.md" ] && [ "$sd_state" != seen ] && [ "$sd_state" != current ]; then
    say "--- in the pages as the baseline had them"
    LC_ALL=C awk -v mode=show -v want="$1" "$LIB_AWK$ITEMS_AWK" "$DOCS/base/$sd_page.md" || say "(not there)"
  fi
  show_entry "$1"
}

show_turn() {
  T_ID=$1 T_EV=$EV LC_ALL=C awk '
    BEGIN {
      id = ENVIRON["T_ID"]
      f = ENVIRON["T_EV"] "/" (id ~ /^call-/ ? "calls" : "said")
      n = 0
      while ((getline line < f) > 0) {
        split(line, a, "\t")
        if (a[3] != id) continue
        text = a[4]
        if (!(a[1] in s)) {
          s[a[1]] = 1
          n++
          if (first == "" || a[2] < first) first = a[2]
          if (a[2] > last) last = a[2]
        }
      }
      close(f)
      print "id: " id
      if (!n) { print "evidence: none in this checkout"; exit }
      print (id ~ /^call-/ ? "call: " : "said: ") text
      print "sessions: " n ", from " first " to " last
    }'
  show_entry "$1"
}

show_entry() {
  [ -f "$RUBRIC" ] || { say "--- no entry in $RUBRIC_REL"; return 0; }
  T_ID=$1 LC_ALL=C awk '
    BEGIN { id = ENVIRON["T_ID"] }
    /^### / { on = (substr($0, 5) == id); if (on) { print "--- the entry in .claude/temportal/rubric.md"; found = 1 }; next }
    /^## / { on = 0; next }
    on { print }
    END { if (!found) print "--- no entry in .claude/temportal/rubric.md" }' "$RUBRIC"
}

cmd_assess() {
  ca_seen=0
  case ${1:-} in
    --seen) ca_seen=1 ;;
    '') ;;
    *) warn "temportal: assess takes --seen, or nothing, and its entries on stdin"; return 2 ;;
  esac
  project || return 1
  mk_tmp || return 1
  cat > "$TMPD/in"
  if [ "$ca_seen" = 1 ] && [ ! -f "$DOCS/items.tsv" ]; then
    warn "temportal: the reference pages are not in $(native "$DOCS") yet, so there is no baseline to take; the next session start fetches them."
    return 1
  fi
  ca_fetched=
  [ -f "$DOCS/fetched" ] && read -r ca_fetched < "$DOCS/fetched"
  now
  mkdir -p "$C/temportal" || return 1
  T_RUBRIC=$RUBRIC T_ITEMS="$DOCS/items.tsv" T_EV=$EV T_NOW=$NOW T_SEEN=$ca_seen T_FETCHED=$ca_fetched \
    T_SOURCE=$DOCS_BASE T_PAGES=$(printf '%s' "$DOCS_PAGES" | tr ' ' ',' | sed 's/,/, /g') T_OUT="$TMPD/rubric.md" \
    LC_ALL=C awk "$LIB_AWK$ASSESS_AWK" < "$TMPD/in" || return 1
  cp "$TMPD/rubric.md" "$RUBRIC" || return 1
  if [ "$ca_seen" = 1 ]; then
    LC_ALL=C awk -F '\t' '!/^#/ { print $1 "\t" $2 }' "$DOCS/items.tsv" > "$BASELINE" || return 1
    mkdir -p "$DOCS/base"
    for ca_p in $DOCS_PAGES; do [ -f "$DOCS/$ca_p.md" ] && cp "$DOCS/$ca_p.md" "$DOCS/base/$ca_p.md"; done
    say "temportal: the baseline in .claude/temportal/catalog.tsv is now the pages as fetched, $(grep -vc '^#' "$DOCS/items.tsv") items."
  fi
}

cmd_help() {
  cat <<'EOF'
temportal: a project's .claude/ as a git repository of its own, and a running rubric of what is cloned into it.

usage: sh temportal.sh <command>
  status                     what the project, its .claude/ repository and its rubric are at, as key=value lines
  catalog [--state S,S] [--page PAGE] [--grep WORD]
                             the items of Claude Code's reference pages, a line each: state, id and name. With no
                             option it lists the states that call for a verdict; --state all lists every one
  show ID                    an item's text, beside its baseline text and its entry, or a recurrence's evidence
  assess [--seen]            reads entries on stdin and writes them to .claude/temportal/rubric.md; --seen also
                             makes the pages as fetched the baseline that later fetches are set against
  help                       this text

An item's state, with an entry: stale (a clone verdict whose item changed since it was assessed), missing (a clone
verdict whose item is not in place), changed (a skip verdict whose item changed since the baseline), gone (the
pages no longer have the item), current (the entry holds). With none: unrecorded (in place in the settings of
.claude/), new (not in the baseline), changed (changed since the baseline), seen (in the baseline as it is).

assess reads entries like these, a header line and a transcript of a few lines each:

  ## hooks#posttoolbatch: clone .claude/settings.json hooks.PostToolBatch
  The ledger module was re-read after each batch of edits in four sessions; a PostToolBatch hook now names it.

  ## call-0123456789ab: skip
  git status opens most sessions and costs nothing; no file in .claude/ would take it off them.

  ## env-vars#environment-variables/OLD_VAR: drop
  The pages no longer have it, and nothing here set it.

An item's id is page#section or page#section/name, and a recurrence's is call-... or said-..., as the hooks and
catalog name them. clone takes the place the item or the file went into, and skip and drop take none. drop takes
an entry out. No transcript line begins with ###.
EOF
}

# ------------------------------------------------------------------------------------------------------ main

case ${1:-help} in
  session-start) mode_session_start; exit 0 ;;
  docs) mode_docs; exit 0 ;;
  prompt) mode_prompt; exit 0 ;;
  batch) mode_batch; exit 0 ;;
  stop) mode_stop; exit 0 ;;
  session-end) mode_session_end; exit 0 ;;
  status) cmd_status ;;
  catalog) shift; cmd_catalog "$@" ;;
  show) shift; cmd_show "$@" ;;
  assess) shift; cmd_assess "$@" ;;
  checkpoint) shift; cmd_checkpoint "$@" ;;
  index-past) shift; cmd_index_past "$@" ;;
  help | -h | --help) cmd_help ;;
  *) warn "temportal: there is no command $1."; cmd_help >&2; exit 2 ;;
esac
