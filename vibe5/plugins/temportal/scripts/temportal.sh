#!/bin/sh
# temportal's one script, for sh and awk, with curl to fetch Claude Code's documentation.
#
# A project is a directory with a .claude/ directory, and nothing else is one: not a directory without it, and not the
# home directory, whose .claude/ is Claude Code's own. In .claude/temportal/rubric.md temportal keeps the project's
# rubric of the terms of Claude Code's glossary, https://code.claude.com/docs/en/glossary: a term is adapted once a
# session records the files the project keeps of its own for it in its places, which its entry then lists, used once a
# session records that the project relies on it with no such file, and unassessed until then, and each verdict comes
# with a brief of the decision and the key and the name of that session. A term's places are where the project keeps
# what the term is, such as .claude/skills/ for Skill. Agents write files of the project's own into them as they work,
# as they do auto memory, and make a place when they first write into it, and the hooks see to it.
#
# pull is the best-practices updater. It fetches the glossary and the pages that each term's entry links, which state
# what is best to have for the term, and builds a best-practices file for each term in
# .claude/temportal/best-practices/, with what those pages state and the example files they give. It sets each entry
# against those pages and marks a regression where they changed since a term was decided, or where the places of an
# adapted term no longer hold a file its entry lists, and a deprecation where the glossary deprecates, renames or
# retires the term or no longer has it, or where the docs no longer name one of its places.
#
# The hooks: session-start points plan files and auto memory into .claude/, records the session's name, and gives the
# model the rubric: the adapted terms with their files, the used terms with their places, the unassessed terms whose
# places hold what they are, and what regressed or was deprecated. pull runs in the background beside it, and fetches
# the pages when its copy is a day old. prompt records the session's name and when its turn began. tool records each
# Agent and Workflow call of the turn, and gives the model the facts at a call that hands work to a built-in agent or
# runs a workflow from a script that .claude/workflows/ does not hold. stop has a turn that wrote files into the places
# of a term, which its entry does not list, record the term adapted with them, asks it to save such a workflow and
# define such a role, and once a session has it settle the unassessed terms whose places hold what they are and the
# terms that regressed.
# Each reads its hook's JSON input on stdin, prints its JSON output when it has something to say, and exits 0. The
# model runs status, show, assess and pull, as the plugin's rubric skill tells it.
#
# temportal writes only under the project's .claude/: the rubric and the .gitignore beside it, the pages it fetched in
# docs/, the best-practices files, what it keeps of each session in state/, the plansDirectory key of settings.json,
# the autoMemoryDirectory key of settings.local.json, and a copy of the auto memory Claude Code kept for the project
# before that key sent it to memory/. All of .claude/temportal/ but state/ is versioned with the rest of .claude/, so
# the diff of docs/ and best-practices/ records what changed behind a regression. It writes through no symbolic link.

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
CR=$(printf '\r')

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
trap 'cleanup; exit 1' HUP INT PIPE TERM

# lock DIR [WAIT]: whether DIR could be made, as a lock that one run holds, trying for up to WAIT seconds; LOCK_WHY
# says why it could not. A run locks with an empty directory, so anything else there was left by something other than
# a run, and a lock older than ten minutes was left by a run that died: either is taken, by moving it to a name of this
# run's own first, so that of several runs that found it only one takes it. What was moved is judged again where it
# now is, and removed only when it is stale there; a lock another run made after the first look is fresh, and goes
# back. A rename keeps a directory's time, so the second look sees what the first did. Where nothing is there, a run
# let go of it a moment ago, and mkdir is tried again; when it still fails with nothing there, or what is there cannot
# be taken, DIR cannot be made. DIR is in state/, which ready() found holds no link.
lock() {
  lk_n=${2:-0}
  lk_gone=0
  lk_take=0
  LOCK_WHY=
  while ! mkdir "$1" 2>/dev/null; do
    if [ ! -e "$1" ] && [ ! -L "$1" ]; then
      lk_gone=$((lk_gone + 1))
      [ "$lk_gone" -lt 3 ] || { LOCK_WHY=cannot; return 1; }
      continue
    fi
    lk_gone=0
    if stale "$1"; then
      lk_take=$((lk_take + 1))
      [ "$lk_take" -le 3 ] || { LOCK_WHY=cannot; return 1; }
      lk_t="$1.taken.$$"
      rm -rf "$lk_t" 2>/dev/null
      if mv "$1" "$lk_t" 2>/dev/null; then
        if stale "$lk_t"; then
          rm -rf "$lk_t" 2>/dev/null
        elif [ ! -e "$1" ] && mv "$lk_t" "$1" 2>/dev/null; then
          :
        else
          rmdir "$lk_t" 2>/dev/null
        fi
      fi
      continue
    fi
    [ "$lk_n" -gt 0 ] || { LOCK_WHY=busy; return 1; }
    lk_n=$((lk_n - 1))
    sleep 1
  done
}

# stale DIR: whether what is at DIR is no lock a living run holds: a link, something other than a directory, a
# directory with something in it, or one older than ten minutes.
stale() {
  [ -L "$1" ] || [ ! -d "$1" ] || [ -n "$(ls -A "$1" 2>/dev/null)" ] || [ -n "$(find "$1" -maxdepth 0 -mmin +10 2>/dev/null)" ]
}

# lock_note DIR WHAT: what a run that could not lock DIR says: that another run is WHAT, or that DIR cannot be made,
# so the run is not WHAT.
lock_note() {
  if [ "$LOCK_WHY" = cannot ]; then
    printf '%s' "temportal: $(native "$1") cannot be made, so temportal is not $2."
  else
    printf '%s' "temportal: another run is $2 in $(native "$T")."
  fi
}

# mk_tmp: TMPD is a directory of this run's own in state/, removed when the run ends. Its name is new, so nothing a
# repository brings is in it, and a file moved from it into docs/ or beside the rubric lands whole, as one rename.
mk_tmp() {
  TMPD=$(mktemp -d "$STATE/run.XXXXXX" 2>/dev/null) || { TMPD=; return 1; }
}

# mine FILE: whether FILE, one of temportal's own files, may be read or written: it is not there, or it is a regular
# file and no link. A FIFO, a directory or a link where it belongs is left as it is.
mine() { [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; }; }

# small FILE: whether FILE is a regular file of at most 4 KiB and no link, as temportal's own notes of a session are.
small() { [ ! -L "$1" ] && [ -n "$(find "$1" -prune -type f -size -4097c 2>/dev/null)" ]; }

# add_lines FILE MARKER LINE...: each LINE that FILE lacks becomes one of its last lines, after MARKER when FILE lacks
# that too. It fails when FILE had every LINE already, or is no file temportal may write.
add_lines() {
  mine "$1" || return 1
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

# linkname: LINK as a note names it: from the project's root, cut at 200 characters, with each character that is not a
# letter, a digit or one of . _ / @ + - made a ?. Whoever made the project named the link.
linkname() {
  printf '%s' "${LINK#"$P"/}" | tr -c 'A-Za-z0-9._/@+-' '?' | cut -c 1-200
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
# text goes to a file beside FILE that this run creates itself, and nothing is written when FILE is a link, or is there
# and is not a regular file.
json_set() {
  is_link "$1" && return 1
  if [ -e "$1" ] && [ ! -f "$1" ]; then return 1; fi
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

# plain FILE: whether FILE is a regular file, not a symbolic link, of at most 4 MiB, which is many times what the
# rubric and terms.tsv grow to, so a read of it ends soon.
plain() {
  [ ! -L "$1" ] && [ -n "$(find "$1" -prune -type f -size -4194305c 2>/dev/null)" ]
}

# terms_ok: whether terms.tsv is there, of this version.
terms_ok() {
  plain "$TERMS" || return 1
  to_first=
  IFS= read -r to_first < "$TERMS" || return 1
  [ "$to_first" = "#v$TERMS_VERSION" ]
}

# rubric_state: 0 when the rubric is a plain file, which temportal reads and writes; 1 when there is none; 2 when
# something else is there, which temportal neither reads nor writes.
rubric_state() {
  [ -e "$RUBRIC" ] || [ -L "$RUBRIC" ] || return 1
  plain "$RUBRIC" || return 2
  return 0
}
RUBRIC_BAD="temportal: .claude/temportal/rubric.md is not a regular file of at most 4 MiB, so temportal neither reads it nor writes it until it is moved out of the way."

# hook_in KEY...: H1 to H4 are the string values of up to four KEYs of the hook's JSON input, which is read from stdin,
# with a path's backslashes made slashes, and STOPPING is 1 when its stop_hook_active is true. H1, the session's key,
# is emptied unless it is one.
hook_in() {
  hi_out=$(LC_ALL=C awk -v keys="$*" "$LIB_AWK"'
    { A[NR] = $0 "\n" }
    END {
      s = cat(A, NR)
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
# SYSTEM to the user, as a systemMessage, each cut as cut() cuts a note. Either may be empty, and with both empty
# nothing is printed. CONTEXT goes to awk on stdin, since an environment variable holds no more than 128 KiB.
emit() {
  [ -n "$2${3:-}" ] || return 0
  printf '%s' "$2" | T_SYS=${3:-} LC_ALL=C awk -v event="$1" "$LIB_AWK"'
    { C[NR] = (NR > 1 ? "\n" : "") $0 }
    END {
      c = cut(cat(C, NR))
      out = ""
      if (ENVIRON["T_SYS"] != "") out = "\"systemMessage\":\"" jesc(cut(ENVIRON["T_SYS"])) "\""
      if (c != "")
        out = out (out != "" ? "," : "") "\"hookSpecificOutput\":{\"hookEventName\":\"" event "\",\"additionalContext\":\"" jesc(c) "\"}"
      print "{" out "}"
    }'
}

# claude_files [MARK]: the files under .claude/, a path from .claude/ a line, apart from what is inside a git
# repository's own directory, inside temportal's directory, and inside a worktree under .claude/worktrees/, where each
# worktree is listed itself, as a directory with its /. A path with a newline or a carriage return in it is left out,
# since it would read as two lines, or as a path without it. With MARK, only those changed since MARK was.
claude_files() {
  if [ -n "${1:-}" ]; then
    (cd "$C" && find . \( -path "*$NL*" -o -path "*$CR*" \) -prune -o -path './worktrees/*' -type d -prune -newer "$1" \
      -exec printf '%s/\n' {} + -o \( -name '*.git' -o -path ./temportal \) -prune -o -type f -newer "$1" -print) 2>/dev/null
  else
    (cd "$C" && find . \( -path "*$NL*" -o -path "*$CR*" \) -prune -o -path './worktrees/*' -type d -prune \
      -exec printf '%s/\n' {} + -o \( -name '*.git' -o -path ./temportal \) -prune -o -type f -print) 2>/dev/null
  fi
}

# OKPLACE is the awk function okplace P: whether P is a place as terms.tsv may name one, a path from the project's root
# of at most 200 characters, with letters, digits and . _ / @ + -, none of . or .. or empty between slashes, and then
# #key for a key of a settings file. GLOSSARY_AWK writes no other, and a cloned terms.tsv can hold anything.
OKPLACE='
function okplace(p) {
  if (length(p) > 200 || p !~ /^[A-Za-z0-9._@+-][A-Za-z0-9._\/@+-]*(#[A-Za-z0-9_]+)?$/) return 0
  p = "/" p
  sub(/#.*/, "", p)
  if (p !~ /\/$/) p = p "/"
  return p !~ /\/(\.\.?)?\//
}
'

# file_places: the files that the places in terms.tsv name, and the .local.json beside a settings file whose key is a
# place, those of them that are regular files with something in them, a path from the project's root a line: first the
# first four settings files of at most 1 MiB, which the awk programs read, then a line #, then every one of them. It
# takes the first 16 places of each of the first 500 terms that okplace takes, as load() does, and at most 64 files in
# all, the project's own .claude/settings.json and .claude/settings.local.json first, so that they are among the four
# read whatever else terms.tsv names. The awk programs open no file of the project but those settings files, so a
# directory, a device, a pipe or a file of /proc where a place is stops none of them, and a link at a place is followed
# only to a regular file.
file_places() {
  [ -f "$TERMS" ] || return 0
  fp_l=$(LC_ALL=C awk -F '\t' "$OKPLACE"'
    !/^#/ && NF >= 4 && ++nt <= 500 {
      n = split($3, a, " ")
      c = 0
      split("", t)
      for (i = 1; i <= n && c < 16; i++) {
        p = a[i]
        if (!okplace(p) || (p in t)) continue
        t[p] = 1
        c++
        if (p ~ /\/$/) continue
        k = sub(/#.*/, "", p)
        if (!(p in s)) { s[p] = 1; L[++m] = p }
        if (k && sub(/\.json$/, ".local.json", p) && !(p in s)) { s[p] = 1; L[++m] = p }
      }
    }
    END {
      if (".claude/settings.json" in s) print ".claude/settings.json"
      if (".claude/settings.local.json" in s) print ".claude/settings.local.json"
      for (i = 1; i <= m; i++) if (L[i] != ".claude/settings.json" && L[i] != ".claude/settings.local.json") print L[i]
    }' "$TERMS" | head -n 64)
  [ -n "$fp_l" ] || return 0
  set --
  while IFS= read -r fp_p; do set -- "$@" "./$fp_p"; done <<EOF
$fp_l
EOF
  (
    cd "$P" || exit 0
    find -H "$@" -prune -type f -name 'settings*.json' ! -size 0 -size -1048577c -print 2>/dev/null | head -n 4
    echo '#'
    find -H "$@" -prune -type f ! -size 0 -print 2>/dev/null
  ) | sed 's|^\./||'
}

# run_eval PROGRAM [VAR=VALUE...]: PROGRAM, with the library and EVAL_AWK before it, run over the project with the
# environment it reads, and any VAR=VALUE beside it. The rubric is read only when it is a plain file.
run_eval() {
  re_prog=$1
  shift
  re_rubric=
  rubric_state && re_rubric=$RUBRIC
  env T_TERMS="$TERMS" T_RUBRIC="$re_rubric" T_P="$P" T_CMD="$CMD_PATH" T_WIN="$ON_WINDOWS" T_REG="$(file_places)" "$@" \
    LC_ALL=C awk "$LIB_AWK$OKPLACE$EVAL_AWK$re_prog"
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
# character is a space. The pieces are joined once, so a value of many escapes costs no more than its length.
function jstr(s, p,    n, k, A, from, c, d) {
  n = length(s)
  k = 0
  from = p
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") { A[++k] = substr(s, from, p - from); return cat(A, k) }
    if (c == "\\") {
      A[++k] = substr(s, from, p - from)
      d = substr(s, p + 1, 1)
      if (d == "u") {
        A[++k] = utf8(hex4(substr(s, p + 2, 4)))
        p += 6
      } else {
        A[++k] = (d == "n" || d == "t" || d == "r" || d == "b" || d == "f") ? " " : d
        p += 2
      }
      from = p
      continue
    }
    p++
  }
  A[++k] = substr(s, from)
  return cat(A, k)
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

# cat A N: A[1] to A[N] joined into one string, in pairs and then pairs of pairs, so the time grows with the length of
# the string and not with its square, as it does when mawk adds a line at a time to a string. A is used up.
function cat(A, n,    step, i) {
  if (n < 1) return ""
  for (step = 1; step < n; step *= 2)
    for (i = 1; i + step <= n; i += 2 * step) A[i] = A[i] A[i + step]
  return A[1]
}

function slurp(f,    line, n, A) {
  n = 0
  while ((getline line < f) > 0) A[++n] = line "\n"
  close(f)
  return cat(A, n)
}

# unsplit S: S, which a cut may have ended inside a UTF-8 character, without the bytes of that one character: a last
# lead byte with fewer continuation bytes after it than it calls for, as whole8 judges a lead byte, goes with them.
# Every whole character stays, and any other byte is left for whole8.
function unsplit(s,    n, k, b, m) {
  n = length(s)
  k = 0
  while (k < 3 && k < n && substr(s, n - k, 1) ~ /[\200-\277]/) k++
  if (k >= n) return s
  b = ORD[substr(s, n - k, 1)] + 0
  m = (b >= 194 && b <= 223) ? 1 : (b >= 224 && b <= 239) ? 2 : (b >= 240 && b <= 244) ? 3 : 0
  return (m > k) ? substr(s, 1, n - k - 1) : s
}

# clip S N: S on one line, cut to N bytes, short of a character it would split.
function clip(s, n) {
  gsub(/[\001-\037\177]+/, " ", s)
  if (length(s) > n) s = unsplit(substr(s, 1, n - 3)) "..."
  return s
}

# visible S: S with each character that prints nothing made a space: NUL and the other control characters, U+0080 to
# U+009F, the line and paragraph separators U+2028 and U+2029, and the characters Unicode calls default ignorable,
# which hide text or turn its direction, as UTF-8 writes them: U+00AD, U+034F, U+061C, U+115F, U+1160, U+17B4, U+17B5,
# U+180B to U+180F, U+200B to U+200F, U+202A to U+202E, U+2060 to U+206F, U+3164, U+FE00 to U+FE0F, U+FEFF, U+FFA0,
# U+FFF0 to U+FFFB, U+13430 to U+13455, U+1BCA0 to U+1BCA3, U+1D173 to U+1D17A and U+E0000 to U+E0FFF. Then each byte
# that is no part of a whole UTF-8 character is a ?.
function visible(s,    n, A, k, p, b) {
  n = length(s)
  if (n <= 512) return visible1(s)
  # A long text goes in pieces of 512 bytes that end with a whole character, since mawk takes time in step with the
  # square of what one gsub covers.
  k = 0
  for (p = 1; p <= n; p = b + 1) {
    b = p + 511
    while (b < n && b < p + 514 && substr(s, b + 1, 1) ~ /[\200-\277]/) b++
    A[++k] = visible1(substr(s, p, b - p + 1))
  }
  return cat(A, k)
}

function visible1(s) {
  gsub(/[^\001-\377]|[\001-\037\177]/, " ", s)
  if (s !~ /[\200-\377]/) return s
  gsub(/\302[\200-\237\255]|\315\217|\330\234|\341\205[\237\240]|\341\236[\264\265]|\341\240[\213-\217]/, " ", s)
  gsub(/\342\200[\213-\217\250-\256]|\342\201[\240-\257]|\343\205\244|\357\270[\200-\217]|\357\273\277/, " ", s)
  gsub(/\357\276\240|\357\277[\260-\273]|\360\223\220[\260-\277]|\360\223\221[\200-\225]|\360\233\262[\240-\243]/, " ", s)
  gsub(/\360\235\205[\263-\272]|\363\240[\200-\277][\200-\277]/, " ", s)
  return whole8(s)
}

# whole8 S: S with each byte that is no part of a whole UTF-8 character made a ?, so no lone byte of 128 to 255, and no
# overlong, surrogate or out-of-range form, reaches a terminal, where some read one as the start of an escape. A whole
# character is one that Unicode calls well-formed: after E0 the next byte is A0 to BF, after ED 80 to 9F, after F0 90
# to BF and after F4 80 to 8F. Text that is all whole characters, as nearly all is, is returned as it is: with every
# whole character taken out of a copy, no byte of 128 to 255 is left.
function whole8(s,    n, B, i, k, m, b, c, lo, hi, ok, na, A, t) {
  if (s !~ /[\200-\377]/) return s
  t = s
  gsub(/[\302-\337][\200-\277]|\340[\240-\277][\200-\277]|[\341-\354\356\357][\200-\277][\200-\277]|\355[\200-\237][\200-\277]/, "", t)
  gsub(/\360[\220-\277][\200-\277][\200-\277]|[\361-\363][\200-\277][\200-\277][\200-\277]|\364[\200-\217][\200-\277][\200-\277]/, "", t)
  if (t !~ /[\200-\377]/) return s
  n = split(s, B, "")
  na = 0
  i = 1
  while (i <= n) {
    b = ORD[B[i]] + 0
    if (b < 128) { A[++na] = B[i]; i++; continue }
    m = (b >= 194 && b <= 223) ? 1 : (b >= 224 && b <= 239) ? 2 : (b >= 240 && b <= 244) ? 3 : 0
    lo = (b == 224) ? 160 : (b == 240) ? 144 : 128
    hi = (b == 237) ? 159 : (b == 244) ? 143 : 191
    ok = m > 0 && i + m <= n
    for (k = 1; ok && k <= m; k++) {
      c = ORD[B[i + k]] + 0
      if (k == 1 ? (c < lo || c > hi) : (c < 128 || c > 191)) ok = 0
    }
    if (!ok) { A[++na] = "?"; i++; continue }
    t = B[i]
    for (k = 1; k <= m; k++) t = t B[i + k]
    A[++na] = t
    i += m + 1
  }
  return cat(A, na)
}

# cut T: the note T, cut short of 9,000 bytes where it is longer, short of a character it would split. Claude Code puts
# a text of more than 10,000 characters from a hook in a file and shows the model 2,000 of them, so a note stays
# within what the model reads whole.
function cut(t) {
  if (length(t) <= 9000) return t
  return unsplit(substr(t, 1, 8970)) " [the note is cut here]"
}

# safe S: S as a note may name it: a term, cut at 80 characters, with each character that a term is not written with
# made a ?, and a backquote too when it would be left without its pair. Only text from the docs and the rubric passes
# through it, and the rubric can come from anyone.
function safe(s) {
  s = clip(s, 80)
  gsub(/[^A-Za-z0-9 ._(),`\/:+-]/, "?", s)
  if (gsub(/`/, "`", s) % 2) gsub(/`/, "?", s)
  return s
}

# safepath S: S as a note may name a path or a place: cut at 100 characters, with each character that is not a letter,
# a digit or one of . _ / @ + - # made a ?. A file is named by whoever wrote it.
function safepath(s) {
  s = clip(s, 100)
  gsub(/[^A-Za-z0-9._\/@+#-]/, "?", s)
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
  print "{\"hookSpecificOutput\":{\"hookEventName\":\"" event "\",\"additionalContext\":\"" jesc(cut(t)) "\"}}"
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
# A section of a page is kept as an array of its lines while it is open, SECL[key, n], and joined once with cat when it
# closes, so a section costs time in step with its length.
function opensec(key, lv) {
  OPEN[key] = lv
  SECN[key] = 0
  GOT[key] = 1
}
function shutsec(key,    i, n, A) {
  n = SECN[key]
  for (i = 1; i <= n; i++) { A[i] = SECL[key, i]; delete SECL[key, i] }
  SEC[key] = cat(A, n)
  delete OPEN[key]
}
function closesecs(lv,    k) { for (k in OPEN) if (OPEN[k] >= lv) shutsec(k) }

# alias K: the text of the section K of the page that ends, from the lines PLINE holds of it, joined once.
function alias(k,    i, n, A) {
  if (k in ATEXT) return ATEXT[k]
  n = 0
  for (i = ASTART[k]; i <= AEND[k]; i++) A[++n] = PLINE[i]
  return ATEXT[k] = cat(A, n)
}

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

function heading(line,    lv, h, s, k) {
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
  # Of a page that an anchored link names, where each of the first 4,000 sections starts and ends among its lines is
  # kept until the page ends, for an anchor it lacks.
  if ((PG in WPG) && lv >= 2) {
    for (k in AOPEN) if (AOPEN[k] >= lv) { AEND[k] = PLN; delete AOPEN[k] }
    k = PG "#" s
    if (!(k in ASTART) && AN[PG] < 4000) {
      AOPEN[k] = lv
      ASTART[k] = PLN + 1
      AEND[k] = PLN
      AH[k] = h
      AS[PG, ++AN[PG]] = s
    }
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
  for (k in OPEN) SECL[k, ++SECN[k]] = line "\n"
  if (PG in WPG) PLINE[++PLN] = line "\n"
  if (PG in WHOLE) hline(PG, line)
  if (lead && LEADN[PG] < 40) {
    LEAD[PG] = LEAD[PG] line "\n"
    LEADN[PG]++
  }
  if (PG == "best-practices" && leaf != "") LEAFT[leaf] = LEAFT[leaf] line "\n"
  if (PG == "claude-directory") DIRTEXT = DIRTEXT line "\n"
}

# endpage: the page ends. An anchor of it that a link names and that it lacks, as when the docs renamed the heading
# and kept the link, takes the section whose anchor shares the most words of five letters or more with it, each a slug
# of words between hyphens, the first of the best, which ALIAS then names; with no such section it stays without one.
# The words of the sections are indexed once, so each of the first 64 anchors a page lacks costs a look-up of each of
# its first 16 words, and the text of the section it takes is joined once.
function endpage(    k, n, K, j, a, b, bs, m, W, i, w, c, SW, WN, WI, MULT, SC, TOUCH, nt, nw) {
  for (k in OPEN) shutsec(k)
  for (k in AOPEN) { AEND[k] = PLN; delete AOPEN[k] }
  if (PG in WHOLE) PH[PG] = hdone(PG)
  if (!(PG in WPG)) return
  for (k = 1; k <= AN[PG]; k++) {
    m = split(AS[PG, k], W, "-")
    split("", SW)
    for (i = 1; i <= m; i++) {
      w = W[i]
      if (length(w) < 5 || (w in SW)) continue
      SW[w] = 1
      WI[w, ++WN[w]] = k
    }
  }
  n = split(WK[PG], K, " ")
  c = 0
  for (j = 1; j <= n; j++) {
    if (K[j] in GOT) continue
    if (++c > 64) break
    a = substr(K[j], index(K[j], "#") + 1)
    m = split(a, W, "-")
    split("", MULT)
    nw = 0
    for (i = 1; i <= m && nw < 16; i++) if (length(W[i]) >= 5) { if (!(W[i] in MULT)) nw++; MULT[W[i]]++ }
    split("", SC)
    nt = 0
    for (w in MULT)
      for (i = 1; i <= WN[w]; i++) {
        k = WI[w, i]
        if (!(k in SC)) TOUCH[++nt] = k
        SC[k] += MULT[w]
      }
    b = 0
    bs = 0
    for (i = 1; i <= nt; i++) {
      k = TOUCH[i]
      if (SC[k] > bs || (SC[k] == bs && k < b)) { bs = SC[k]; b = k }
    }
    if (!b) continue
    b = AS[PG, b]
    SEC[K[j]] = alias(PG "#" b)
    SECH[K[j]] = AH[PG "#" b]
    GOT[K[j]] = 1
    ALIAS[K[j]] = b
  }
  for (k = 1; k <= AN[PG]; k++) {
    w = PG "#" AS[PG, k]
    delete ASTART[w]; delete AEND[w]; delete AH[w]; delete ATEXT[w]
  }
  for (i = 1; i <= PLN; i++) delete PLINE[i]
  PLN = 0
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
  for (p in WANT)
    if ((k = index(p, "#")) && substr(p, 1, k - 1) != "glossary") {
      WPG[substr(p, 1, k - 1)] = 1
      WK[substr(p, 1, k - 1)] = WK[substr(p, 1, k - 1)] " " p
    }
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

function build(i,    src, n, L, k, key, pg, h, dep, f, m, PLC, b, s, BL, nb) {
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
  printf "# %s\n\nBuilt by temportal'\''s pull from the pages of Claude Code'\''s documentation that the glossary links for this term: what they state is best to have for it, and the files they give. Each pull builds it again, so it changes only when the pages do, and it is read and not written.\n", TN[i] > f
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
    else if (key in ALIAS)
      printf "\n## %s\n\n<%s>\n\nThe docs link `%s`, which the page no longer has; this is its section `%s`, whose name shares words with it.\n\n%s\n", SECH[key], url(pg "#" ALIAS[key]), key, ALIAS[key], body(SEC[key]) > f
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
# addfile F: F, a path from .claude/ that claude_files gave, among the files of the project: FILE holds each, and DIRS
# counts the files under each directory that holds one, written with its /. A .gitkeep holds nothing of the project.
function addfile(f,    b, s, c, o) {
  sub(/\r$/, "", f)
  sub(/^\.\//, "", f)
  if (f == "" || f == ".") return
  b = f
  sub(/^.*\//, "", b)
  if (b == ".gitkeep") return
  f = ".claude/" f
  if (f in FILE) return
  FILE[f] = 1
  s = f
  o = 0
  while ((c = index(s, "/")) > 0) {
    o += c
    DIRS[substr(f, 1, o)]++
    s = substr(s, c + 1)
  }
}

# regular F: whether F, a file that a place names, is a regular file of the project with something in it, which
# run_eval found without reading it.
function regular(f) { return f in REG }

# keys F: KEYS[F, K] is 1 for each name K that F, a settings file of at most 1 MiB, writes as the name of a member,
# "K" after a { or a , and before a :, and NOWN[F] counts those other than $schema and the two that temportal sets itself,
# plansDirectory and autoMemoryDirectory. Each file is read once a run, and its names are found in one pass, so a key
# place costs a look-up however many there are.
function keys(f,    t, n, Q, i, k) {
  if (f in KEYED) return
  KEYED[f] = 1
  NOWN[f] = 0
  if (!(f in RD)) return
  t = slurp(ENVIRON["T_P"] "/" f)
  n = split(t, Q, "\"")
  for (i = 2; i < n; i++) {
    k = Q[i]
    if (Q[i - 1] !~ /[{,][ \t\r\n]*$/ || Q[i + 1] !~ /^[ \t\r\n]*:/ || ((f, k) in KEYS)) continue
    KEYS[f, k] = 1
    if (k != "$schema" && k != "plansDirectory" && k != "autoMemoryDirectory") NOWN[f]++
  }
}

# held P: what the project holds at the place P: the files in a directory, and 1 or 0 for a file or a key. A key is
# held when the settings file or the .local.json beside it names it, or when one of them is too large for temportal
# to read. A settings file holds something when it names a key other than $schema, plansDirectory and
# autoMemoryDirectory, or is too large for temportal to read; any other file when it is a regular file with something
# in it.
function held(p,    f, l, key) {
  if (index(p, "#")) {
    f = substr(p, 1, index(p, "#") - 1)
    key = substr(p, index(p, "#") + 1)
    l = f
    sub(/\.json$/, ".local.json", l)
    if ((regular(f) && !(f in RD)) || (regular(l) && !(l in RD))) return 1
    keys(f)
    keys(l)
    return ((f, key) in KEYS) || ((l, key) in KEYS)
  }
  if (p ~ /\/$/) return (p in DIRS) ? DIRS[p] : 0
  if (!regular(p)) return 0
  if (p !~ /settings(\.local)?\.json$/ || !(p in RD)) return 1
  keys(p)
  return NOWN[p] > 0
}

# load: the terms of terms.tsv, each with the first 16 of its places that okplace takes, and the entries of the
# rubric, with a brief kept as lines until its entry ends, so that a long one costs no more than its length.
function load(    f, line, a, part, j, nf, ph, k, n, i, c, PLC, BL, nb, rd) {
  LISTMAX = 60
  n = split(ENVIRON["T_REG"], a, "\n")
  rd = 1
  for (k = 1; k <= n; k++) {
    if (a[k] == "#") rd = 0
    else if (a[k] != "") { if (rd) RD[a[k]] = 1; else REG[a[k]] = 1 }
  }
  f = ENVIRON["T_TERMS"]
  # The glossary has some fifty terms, so a terms.tsv of more than 500 was made by hand, and the rest are left out, as
  # is a term whose name or slug an earlier term has, since the rubric keeps one entry for a name.
  while (NT < 500 && (getline line < f) > 0) {
    if (line ~ /^#/) continue
    if (split(line, a, "\t") < 4 || (norm(a[1]) in BYN) || (a[2] in BYS)) continue
    NT++
    TN[NT] = a[1]; TS[NT] = a[2]; TP[NT] = ""; TSRC[NT] = a[4]; TDEP[NT] = substr(a[5], 1, 1000)
    n = split(a[3], PLC, " ")
    c = 0
    for (k = 1; k <= n && c < 16; k++)
      if (okplace(PLC[k]) && !((NT, PLC[k]) in TPS)) { TPS[NT, PLC[k]] = 1; TP[NT] = TP[NT] (c++ ? " " : "") PLC[k] }
    BYN[norm(a[1])] = NT
    BYS[a[2]] = NT
  }
  close(f)
  f = ENVIRON["T_RUBRIC"]
  part = ""
  j = 0
  nb = 0
  while (f != "" && (getline line < f) > 0) {
    sub(/\r$/, "", line)
    if (line ~ /^###? /) {
      if (j) EB[j] = cat(BL, nb)
      j = 0
      nb = 0
    }
    if (line ~ /^## /) { part = substr(line, 4); continue }
    if (part != "Terms") continue
    if (line ~ /^### /) {
      k = norm(substr(line, 5))
      # A second entry of a term is left out.
      if (k == "" || (k in ENT)) continue
      NE++
      j = NE
      EN[j] = substr(line, 5)
      ENT[k] = j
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
    BL[++nb] = line "\n"
  }
  if (j) EB[j] = cat(BL, nb)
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

# verdict J: what entry J records, adapted or used, and unassessed when it records neither.
function verdict(j,    v) {
  v = j ? EF[j, "Verdict"] : ""
  return (v == "adapted" || v == "used") ? v : "unassessed"
}

function recorded(j) { return verdict(j) != "unassessed" }

# placeof I P: the place of term I that the path P is or lies in, or nothing.
function placeof(i, p,    n, PLC, k) {
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++)
    if (PLC[k] == p || (PLC[k] ~ /\/$/ && index(p, PLC[k]) == 1)) return PLC[k]
  return ""
}

# inside P: whether the project holds P, a path inside a directory that is a place: a file, or a directory, written
# with its /, that holds a file or that claude_files lists itself, as it does a worktree.
function inside(p) { return (p ~ /\/$/) ? (p in DIRS) : (p in FILE) }

# present I P: whether the project holds P, a path that an entry of term I lists: a place of the term that holds what
# it is, or what inside finds in one of its directories.
function present(i, p,    q) {
  if ((q = placeof(i, p)) == "") return 0
  return (p == q) ? (HOLD[q] > 0) : inside(p)
}

# covered J F: whether the path F is one that the Places of entry J, an adapted one, list, or lies in a directory they
# list. LISTED holds the paths of each entry it was asked of.
function covered(j, f,    n, A, k, s, c, o) {
  if (verdict(j) != "adapted") return 0
  if (!(j in LISTS)) {
    LISTS[j] = 1
    n = split(EF[j, "Places"], A, " ")
    for (k = 1; k <= n; k++) LISTED[j, A[k]] = 1
  }
  if (((j, f) in LISTED) || ((j, f "/") in LISTED)) return 1
  s = f
  o = 0
  while ((c = index(s, "/")) > 0) {
    o += c
    if ((j, substr(f, 1, o)) in LISTED) return 1
    s = substr(s, c + 1)
  }
  return 0
}

# ownlist J N: the paths that the Places of entry J list, at most N named.
function ownlist(j, max,    n, A, k, B) {
  n = split(EF[j, "Places"], A, " ")
  for (k = 1; k <= n && k <= max; k++) B[k] = (k > 1 ? ", " : "") safepath(A[k])
  if (n > max) B[k++] = " and " n - max " more"
  return cat(B, k - 1)
}

# lost I J: the paths that the Places of entry J, the adapted one of term I, list and that the project no longer holds
# in the places of the term, at most four named.
function lost(i, j,    n, A, k, m, out) {
  n = split(EF[j, "Places"], A, " ")
  m = 0
  out = ""
  for (k = 1; k <= n; k++)
    if (!present(i, A[k]) && ++m <= 4) out = out (out == "" ? "" : ", ") safepath(A[k])
  if (m > 4) out = out " and " m - 4 " more"
  return out
}

# slugname I: the slug of term I, as a note may name it.
function slugname(i,    s) {
  s = clip(TS[i], 80)
  gsub(/[^a-z0-9\/-]/, "?", s)
  return s
}

# docname S: S, a source an entry names, as a note may name it: cut at 200 characters, with each character that a
# source is not written with made a ?.
function docname(s) {
  s = clip(s, 200)
  gsub(/[^A-Za-z0-9#\/_.-]/, "?", s)
  return s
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
    if (++m <= 4) out = out (out == "" ? "" : ", ") docname(s)
  }
  for (k = 1; k <= no; k++)
    if ((k in OO) && !(OO[k] in C) && ++m <= 4) out = out (out == "" ? "" : ", ") docname(OO[k]) " (gone)"
  if (m > 4) out = out " and " m - 4 " more"
  return out
}

# placelist I: the places of term I, as a note may name them.
function placelist(i,    n, PLC, k, out) {
  out = ""
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) out = out (k > 1 ? " " : "") safepath(PLC[k])
  return out
}

function heldplaces(i,    n, PLC, k, out) {
  out = ""
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) if (HOLD[PLC[k]] > 0) out = out (out == "" ? "" : ", ") safepath(PLC[k])
  return out
}

# regress I J: what regressed of term I, whose entry J records a verdict: the pages its Docs list that changed since
# the decision, and for an adapted term the paths its Places list that its places no longer hold.
function regress(i, j,    c, g, out) {
  if (!recorded(j)) return ""
  out = ""
  if ((c = changed(EF[j, "Docs"], TSRC[i])) != "") out = "the docs changed since the decision: " c
  if (verdict(j) == "adapted" && (g = lost(i, j)) != "") out = out (out == "" ? "" : "; ") "gone from its places: " g
  return out
}

# deprec I: the deprecations of term I, with each character that is not printed, a NUL among them, made a space.
function deprec(i,    d) {
  d = TDEP[i]
  gsub(/ \| /, "; ", d)
  gsub(/[^ -~\200-\377]/, " ", d)
  return visible(d)
}

# counts I: the places of term I with what the project holds at each.
function counts(i,    n, PLC, k, p, h, out) {
  out = ""
  n = split(TP[i], PLC, " ")
  for (k = 1; k <= n; k++) {
    p = PLC[k]
    h = HOLD[p] + 0
    if (index(p, "#")) h = h ? "set" : "unset"
    else if (p ~ /\/$/) h = h ? h " file" (h > 1 ? "s" : "") : "no files"
    else if (h) h = "present"
    else if (p ~ /settings(\.local)?\.json$/ && regular(p)) h = "only temportal\047s keys"
    else h = "missing"
    out = out (out == "" ? "" : ", ") safepath(p) " " h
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
    "A term is `adapted` once a session records the files the project keeps of its own for it, which its entry\047s Places\n" \
    "then list; `used` once a session records that the project relies on it with no such file; and `unassessed` until\n" \
    "then. Each verdict comes with a brief of the decision and the key and the name of the session that recorded it. The\n" \
    "Places of any other entry are the term\047s places, where the project keeps what the term is, such as `.claude/skills/`\n" \
    "for Skill. Agents write files of the project\047s own into them as they work, without being asked, as they do auto\n" \
    "memory, making a place when they first write into it, and adapt them to the project from the term\047s file in\n" \
    "`.claude/temportal/best-practices/`, which holds what Claude Code\047s documentation states is best to have for it. A\n" \
    "place written `file#key` is that key of the settings file or of the `.local.json` beside it.\n\n" \
    "temportal\047s `pull` sets each entry against that documentation. It marks a regression where the pages listed under\n" \
    "Docs changed since a term was decided, or where the places of an adapted term no longer hold a file its Places list,\n" \
    "and a deprecation where the glossary deprecates, renames or retires the term or no longer has it, or the\n" \
    "documentation no longer names one of its places. temportal\047s `assess` writes the verdicts, so an entry is changed\n" \
    "through it and not by hand.\n"
}

function write_rubric(out,    i, j, v, r, d, b) {
  printf "%s", head() > out
  printf "\n## Terms\n\n- Source: %sglossary\n", DOCS_URL > out
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    v = verdict(j)
    printf "\n### %s\n\n- Verdict: %s\n", TN[i], v > out
    if (v == "adapted") printf "- Places: %s\n", fld(j, "Places") > out
    else if (TP[i] != "") printf "- Places: %s\n", TP[i] > out
    if (v != "unassessed")
      printf "- Session: %s\n- Name: %s\n- Decided: %s\n- Docs: %s\n", fld(j, "Session"), fld(j, "Name"), fld(j, "Decided"), fld(j, "Docs") > out
    if ((r = regress(i, j)) != "") printf "- Regression: %s\n", r > out
    if ((d = deprec(i)) != "") printf "- Deprecation: %s\n", d > out
    b = trimnl(EB[j])
    if (v != "unassessed" && b != "") printf "\n%s\n", b > out
  }
  for (j = 1; j <= NE; j++) {
    if (!gone(j)) continue
    v = verdict(j)
    printf "\n### %s\n\n- Verdict: %s\n", EN[j], v > out
    if (v == "adapted") printf "- Places: %s\n", fld(j, "Places") > out
    printf "- Session: %s\n- Name: %s\n- Decided: %s\n- Docs: %s\n", fld(j, "Session"), fld(j, "Name"), fld(j, "Decided"), fld(j, "Docs") > out
    printf "- Deprecation: the glossary no longer has this term.\n" > out
    b = trimnl(EB[j])
    if (b != "") printf "\n%s\n", b > out
  }
  close(out)
}

# gone J: whether entry J records a verdict for a term the glossary no longer has. An unassessed one holds nothing to
# keep.
function gone(j) { return !(j in DROPPED) && !(norm(EN[j]) in BYN) && recorded(j) }

# add L N S: the list L, which holds N items, with S after them, while it holds fewer than LISTMAX; more N: what a note
# says of the items of a list of N that it leaves out.
function add(l, n, s) { return n < LISTMAX ? l (n ? "; " : "") s : l }
function more(n) { return n > LISTMAX ? " and " n - LISTMAX " more" : "" }

# tally: NAD, NU, NUN, NHU, NRG and NDP count the adapted terms, the used, the unassessed, the unassessed whose places
# hold what they are, the regressed and every deprecated term; AD, U, HU and RG list the first five of them as the
# notes name them, and DP, NDPU long, the deprecations of the adapted and the used terms, those the glossary no longer
# has among them. A list names at most LISTMAX items, which load sets, so no note outgrows what a hook may print.
function tally(    i, j, v, r, d, h) {
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    v = verdict(j)
    r = regress(i, j)
    d = deprec(i)
    if (d != "") NDP++
    if (v == "adapted") { AD = add(AD, NAD, safe(TN[i]) " (" ownlist(j, 4) ")"); NAD++ }
    else if (v == "used") { U = add(U, NU, safe(TN[i]) (TP[i] != "" ? " (" counts(i) ")" : "")); NU++ }
    else {
      NUN++
      if ((h = heldplaces(i)) != "") { HU = add(HU, NHU, safe(TN[i]) " (" h ")"); NHU++ }
      continue
    }
    if (d != "") { DP = add(DP, NDPU, safe(TN[i]) " (" clip(d, 300) ")"); NDPU++ }
    if (r != "") { RG = add(RG, NRG, safe(TN[i]) " (" r ")"); NRG++ }
  }
  for (j = 1; j <= NE; j++)
    if (gone(j)) {
      NDP++
      DP = add(DP, NDPU, safe(EN[j]) " (the glossary no longer has this term)")
      NDPU++
    }
}

function howto(    c) {
  c = cmdline()
  return "temportal\047s rubric skill says how to judge a term and what goes in each place. `" c " status` lists every term with its places, `" c " show <term>` prints one, and `" c " assess` records verdicts from stdin, each a line with a brief of the decision under it: `## <term>: adapted <path>...`, listing the files of the project\047s own that the places of the term hold, `## <term>: adapted + <path>...`, adding files to those its entry lists, or `## <term>: used` for a term the project relies on with none; it adds this session\047s key and name."
}

# digest: what a session start tells the model of the rubric.
function digest(    t) {
  t = "temportal: " RUBRIC_REL " is this project\047s rubric of the terms of Claude Code\047s glossary. A term is adapted once a session records the files the project keeps of its own for it in its places, which its entry then lists, used once a session records that the project relies on it with no such file, and unassessed until then. As with auto memory, the places of the terms are yours to write into and keep current without being asked: when this session\047s work makes something reusable that one of them holds, write it there as a file of the project\047s own, adapted to the project from what the term\047s file in " BP_REL " says the docs state is best, making the place if it is not there yet; record the term adapted, listing its files; and update or remove what goes stale there."
  t = t " Adapted: " (NAD ? AD more(NAD) : "none yet") "."
  if (NU) t = t " Used: " U more(NU) "."
  if (NUN) t = t " " NUN " term" (NUN == 1 ? " is" : "s are") " unassessed."
  if (NHU) t = t " Unassessed, though their places hold what they are: " HU more(NHU) "."
  if (NRG) t = t " Regressed: " RG more(NRG) "."
  if (NDPU) t = t " Deprecated: " DP more(NDPU) "."
  return t " " howto()
}
'

# STOP_AWK reads, on stdin, the files this turn changed, after #new-claude those under .claude/ and after #new-root
# those at the project's root, and after #all-claude every file under .claude/, which mode_stop sends when the program
# needs them. It prints the hook output that keeps the turn going: once for each file the turn wrote into the places of
# a term, which the term's entry does not list, with the line that adds it to the files the entry lists and records the
# term adapted, and once a session, when T_NUDGE is 1, for the unassessed terms whose places hold what they are and
# the terms that regressed. A file is told only when assess would take its path: one that holds nothing of the
# project's, such as a .gitkeep or an empty file at a file place, and one whose name has a character a path of assess
# is not written with, are not. A line names at most 30 files, each of at most 200 characters, and the lines take at
# most 6,000 bytes but for the first, and the note says how many files and terms it leaves out. After them come the
# parts of T_USE, what the turn used through its tools, each only where the note stays within 9,000 bytes with it. It
# prints the note, or an empty line, and then what the note told, a line each: a term's slug and a path for the first,
# * for the second, and the key of each part of T_USE it holds, which mode_stop adds to the session's told file,
# T_TOLD, once the note is out.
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

# item I F: what the Places of term I would list for F, a file in its places: the directory that holds F one level
# inside the place F lies in, as .claude/skills/x/ is for .claude/skills/x/SKILL.md, or else F.
function item(i, f,    q, rest, c) {
  q = placeof(i, f)
  if (q !~ /\/$/) return f
  rest = substr(f, length(q) + 1)
  return (c = index(rest, "/")) ? q substr(rest, 1, c) : f
}

# lname I: term I as the line that records it names it, in a form that assess finds term I by: as the glossary writes
# it, or by its slug when a note could not name it so or when it holds a backquote, which would end the line; nothing
# when it can be named neither way, or when a later term has the same name, since the rubric keeps one entry for both.
function lname(i,    s) {
  if (BYN[norm(TN[i])] != i) return ""
  if (safe(TN[i]) == TN[i] && !index(TN[i], "`")) return TN[i]
  s = TS[i]
  if (length(s) > 80 || s !~ /^[a-z0-9][a-z0-9\/-]*$/ || BYS[s] != i || ((norm(s) in BYN) && BYN[norm(s)] != i)) return ""
  return s
}

END {
  load()
  told = ENVIRON["T_TOLD"]
  while ((getline l < told) > 0) TOLD[l] = 1
  close(told)
  ln = ""
  tl = ""
  nw = 0
  lt = 0
  lf = 0
  for (i = 1; i <= NT; i++) {
    if (TP[i] == "") continue
    j = entry(i)
    split("", SEEN)
    ni = 0
    left = 0
    for (k = 1; k <= NN; k++) {
      f = NEWF[k]
      if (placeof(i, f) == "" || covered(j, f)) continue
      it = item(i, f)
      if (it !~ /^[A-Za-z0-9._\/@+-]+$/ || (it in SEEN) || ((TS[i] " " it) in TOLD) || !present(i, it)) continue
      SEEN[it] = 1
      if (ni < 30 && length(it) <= 200) NEWI[++ni] = it
      else left++
    }
    name = lname(i)
    if (!ni || name == "") {
      if (ni + left) { lt++; lf += ni + left }
      continue
    }
    l = "`## " name ": adapted +"
    for (k = 1; k <= ni; k++) l = l " " NEWI[k]
    l = l "`"
    if (left) l = l " (this turn wrote " left " more there, which the line leaves out)"
    if (verdict(j) != "adapted") l = l " (its entry lists no file yet: add to the line the other files of the project\047s own that its places hold)"
    if (nw && length(ln) + length(l) > 6000) {
      lt++
      lf += ni + left
      continue
    }
    ln = ln (nw++ ? "; " : "") l
    for (k = 1; k <= ni; k++) tl = tl TS[i] " " NEWI[k] "\n"
  }
  a = ""
  if (ENVIRON["T_NUDGE"] == 1) {
    tally()
    if (NHU || NRG) {
      a = "Before this session ends, settle what " RUBRIC_REL " leaves open:"
      if (NHU) a = a " these terms are unassessed though their places hold what they are, so record each adapted with the files there that are the project\047s own, or used when none is: " HU more(NHU) (NRG ? ";" : ".")
      if (NRG) a = a " these terms regressed, so check their places against what changed and record them again: " RG more(NRG) "."
      a = a " Each term\047s file in " BP_REL " holds what the docs state is best to have for it. " howto()
      # The lines come first, so where the two would pass the cut, the nudge says how many and leaves the lists to status.
      if (length(ln) + length(a) > 7400)
        a = "Before this session ends, settle what " RUBRIC_REL " leaves open: " NHU " unassessed term" (NHU == 1 ? "" : "s") " whose places hold what they are, to record adapted or used, and " NRG " that regressed, to check and record again; `" cmdline() " status` lists them. " howto()
    }
    tl = tl "*\n"
  }
  w = lt " more term" (lt > 1 ? "s" : "") ", whose places this turn wrote " lf " more file" (lf > 1 ? "s" : "") " into"
  t = ""
  if (ln != "") {
    t = " This turn wrote files into the places of glossary terms that " RUBRIC_REL " does not list as the project\047s own. Where they are the project\047s own, record their terms adapted with `" cmdline() " assess`, each with its line here and a brief of the decision under it; a line written `adapted +` adds its files to those the entry lists already: " ln "."
    if (lt) t = t " This note leaves out " w "."
    t = t " Leave out of a line what is not the project\047s own, such as a clone of another project; the term\047s file in " BP_REL " says what the docs state is best to have in its places."
  } else if (lt) t = " This turn wrote files into the places of glossary terms that no line here names: " lt " term" (lt > 1 ? "s" : "") ", whose places this turn wrote " lf " file" (lf > 1 ? "s" : "") " into, since their paths are longer than a line takes or the term has no name a line can hold. `" cmdline() " status` lists the terms and their places."
  if (a != "") t = t " " a
  # What the turn used of the terms through its tools, which USE_AWK wrote, a part a line after what it tells: a part
  # joins the note only where the note stays whole with it, and only then is what it tells kept, so a part the note
  # has no room for is told at a later stop.
  n = split(ENVIRON["T_USE"], USEP, "\n")
  for (k = 1; k <= n; k++) {
    if ((c = index(USEP[k], "\t")) < 2) continue
    if (length("temportal:" t " " substr(USEP[k], c + 1)) > 9000) continue
    t = t " " substr(USEP[k], c + 1)
    tl = tl substr(USEP[k], 1, c - 1) "\n"
  }
  # The note comes first, or an empty line, and then what it told, which mode_stop keeps once the note is out.
  if (t != "") ctx("Stop", "temportal:" t)
  else print ""
  printf "%s", tl
}
'

# --------------------------------------------------------------------------------------- what session start does

# tell_once KEY TEXT: TEXT joins what this session start tells the user, unless an earlier one told KEY already. KEY
# joins TOLD_NEW, which state/told keeps once the note is out.
tell_once() {
  case "$NL$TOLD_NEW" in *"$NL$1$NL"*) return 0 ;; esac
  plain "$STATE/told" && grep -Fxq -- "$1" "$STATE/told" && return 0
  TOLD_NEW="$TOLD_NEW$1$NL"
  SYS_NOTE="$SYS_NOTE$2 "
}

# ensure_plans: Claude Code writes plan files to .claude/plans, by .claude/settings.json, unless that sends them
# elsewhere already. A settings file that is there and is not a regular file is left as it is.
ensure_plans() {
  ep_f="$C/settings.json"
  # A value in settings.local.json is the user's, and would win over one written here.
  plain "$C/settings.local.json" &&
    grep -q '"plansDirectory"[[:space:]]*:' "$C/settings.local.json" && return 0
  if is_link "$ep_f"; then
    tell_once "link $(linkname)" "temportal: $(linkname) is a symbolic link, and temportal writes through none, so it does not set where plan files go."
    return 0
  fi
  if [ -e "$ep_f" ] && ! plain "$ep_f"; then return 0; fi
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
    tell_once "link $(linkname)" "temportal: $(linkname) is a symbolic link, and temportal writes through none, so it leaves the auto memory setting and .claude/memory as they are."
    return 0
  fi
  # A settings file that is there and is no regular file of at most 4 MiB, and a mark that is no regular file, are
  # left as they are.
  if [ -e "$em_f" ] && ! plain "$em_f"; then return 0; fi
  em_mark="$STATE/memory-copied"
  mine "$em_mark" || return 0
  # The value is read as JSON writes it, so one that holds an escaped quote or backslash is read whole.
  [ -f "$em_f" ] && em_cur=$(LC_ALL=C awk "$LIB_AWK"'{ A[NR] = $0 "\n" } END { print jfield(cat(A, NR), "autoMemoryDirectory") }' "$em_f")
  if [ -z "$em_cur" ] && plain "$C/settings.json" && grep -q '"autoMemoryDirectory"' "$C/settings.json"; then return 0; fi
  # No folder has a path this long, so the value is the user's, and is not taken apart.
  [ "${#em_cur}" -le 1024 ] || return 0
  em_from=${1:-}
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
  em_n=0
  if [ -n "$em_from" ] && [ -d "$em_from" ]; then
    em_list=$(cd "$em_from" && find . -type f 2>/dev/null)
    if [ -n "$em_list" ]; then copy_memory "$em_from" "$em_list" || :; fi
  fi
  : > "$em_mark"
  SETTINGS_NOTE="${SETTINGS_NOTE}.claude/settings.local.json now sends auto memory to .claude/memory"
  if [ "$em_n" = 1 ]; then
    SETTINGS_NOTE="$SETTINGS_NOTE, where 1 file of it was copied from $(native "$em_from")"
  elif [ "$em_n" -gt 1 ]; then
    SETTINGS_NOTE="$SETTINGS_NOTE, where $em_n files of it were copied from $(native "$em_from")"
  fi
  SETTINGS_NOTE="$SETTINGS_NOTE. "
}

# copy_memory FROM LIST: the files of LIST, paths under FROM a line, come into .claude/memory. A file it lacks is
# copied; the index, MEMORY.md, gains the lines it lacks; any other file that differs lands beside its own. Nothing is
# copied, and it fails, when .claude/memory holds a symbolic link, since a copy onto one lands where it points.
copy_memory() {
  em_n=0
  if links_in "$C/memory"; then
    tell_once "link $(linkname)" "temportal: $(linkname) is a symbolic link, and temportal writes through none, so it copies no memory into .claude/memory."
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
  mine "$STATE/$1" || return 0
  if [ -n "$2" ] || [ ! -f "$STATE/$1" ]; then printf '%s\n%s\n' "$2" "$3" > "$STATE/$1"; fi
}

# not_ready: why ready() failed, as a note says it: a link it found, or a directory of temportal's it could not make.
not_ready() {
  if [ -n "$LINK" ]; then
    printf '%s' "temportal: $(linkname) is a symbolic link, and temportal writes through none"
  else
    printf '%s' "temportal: .claude/temportal/ or its docs/, state/ or best-practices/ is not a directory that temportal can make or use"
  fi
}

mode_session_start() {
  hook_in session_id cwd transcript_path session_title
  hook_project "$H2" || return 0
  if ! ready; then
    emit SessionStart "" "$(not_ready), so it keeps no rubric in $(native "$C")."
    return 0
  fi
  SETTINGS_NOTE=
  SYS_NOTE=
  TOLD_NEW=
  ensure_plans
  em_old=
  [ -n "$H3" ] && em_old="${H3%/*}/memory"
  ensure_memory "$em_old"
  record_session "$H1" "$H4" "$H3"
  # What a session that ended over a week ago left, and the directory of a run that died over a day ago.
  find "$STATE" -type f -mtime +7 ! -name told ! -name memory-copied -exec rm -f {} + 2>/dev/null
  find "$STATE" -maxdepth 1 -type d -name 'run.*' -mmin +1440 -exec rm -rf {} + 2>/dev/null
  rubric_state
  ss_r=$?
  if odd_own; then
    ss_ctx=$ODD_NOTE
  elif [ "$ss_r" = 2 ]; then
    ss_ctx=$RUBRIC_BAD
  elif terms_ok && [ "$ss_r" = 0 ]; then
    ss_ctx=$(claude_files | run_eval '{ addfile($0) } END { load(); tally(); print digest() }')
  elif [ "$ss_r" = 0 ]; then
    ss_ctx="temportal: temportal is pulling Claude Code's glossary and the pages it links in the background, to set $(native "$RUBRIC") against them, and tells you what it finds."
  else
    ss_ctx="temportal: This project has no rubric of the terms of Claude Code's glossary yet. temportal is pulling the glossary and the pages it links in the background, to build $(native "$RUBRIC") and the best-practices file of each term, and tells you when it is done."
  fi
  # What session start set in the settings is said once, so it comes first, where no cut of a long note reaches it.
  if [ -n "$SETTINGS_NOTE" ]; then ss_ctx="temportal: ${SETTINGS_NOTE% } ${ss_ctx#temportal: }"; fi
  # What was told is kept only once the note is out, so a session start cut short, or whose note no one read, leaves
  # it untold.
  emit SessionStart "$ss_ctx" "${SYS_NOTE% }" || return 0
  if [ -n "$TOLD_NEW" ] && mine "$STATE/told"; then printf '%s' "$TOLD_NEW" >> "$STATE/told"; fi
}

# ------------------------------------------------------------------------------------------- the turn's hooks

mode_prompt() {
  hook_in session_id cwd session_title transcript_path
  hook_project "$H2" || return 0
  [ -n "$H1" ] && [ -d "$STATE" ] || return 0
  is_link "$T" "$STATE" && return 0
  mine "$STATE/$H1.turn" && mine "$STATE/$H1.tools" || return 0
  record_session "$H1" "$H3" "$H4"
  : > "$STATE/$H1.turn"
  : > "$STATE/$H1.tools"
}

# TOOL_AWK reads a PostToolUse hook's input on stdin and prints what the turn used of the glossary's terms through that
# call, a line: agent TYPE EFFORT for an Agent call, and workflow KIND NAME AGENTTYPE EFFORT CALLS TYPED SHAPE for a
# Workflow call. KIND is inline for a script the call gave, saved for a script at a path that is a file of the
# project's own .claude/workflows/, path for a script at any other path, and named for a workflow called by its name.
# Of an inline script, EFFORT and AGENTTYPE are 1 when it sets them anywhere, CALLS counts its agent() calls and TYPED
# the agentType it names, and SHAPE is the titles of its phases, joined by |; a script at a path is not read, so each of
# them is - for it. A path is named from the project's root, T_P, when it lies in the project, and is judged whole
# before it is cut. Each word has only the characters a path is written with, and at most 120 of them. Every count is
# one split, and the titles are taken until SHAPE is longer than a word holds, so the time grows with the length of
# the script.
TOOL_AWK='
function word(s) {
  gsub(/[^A-Za-z0-9._\/@+:|-]/, "?", s)
  return s == "" ? "-" : substr(s, 1, 120)
}
# count S RE: how many times RE matches in S.
function count(s, re,    A) { return s == "" ? 0 : split(s, A, re) - 1 }
# rel P: the path P, from the root of the project when it lies in the project, whose path is T_P as this shell writes
# it and T_PN as the system'\''s own programs do, which on Windows is E:/x and in either case of letters.
function rel(p,    k, r, a, R) {
  gsub(/\\/, "/", p)
  R[1] = ENVIRON["T_P"]
  R[2] = ENVIRON["T_PN"]
  a = (ENVIRON["T_WIN"] == 1) ? tolower(p) : p
  for (k = 1; k <= 2; k++) {
    r = (ENVIRON["T_WIN"] == 1) ? tolower(R[k]) : R[k]
    if (r != "" && index(a, r "/") == 1) { p = substr(p, length(r) + 2); break }
  }
  while (p ~ /^\.\//) p = substr(p, 3)
  return p
}
{ A[NR] = $0 "\n" }
END {
  s = cat(A, NR)
  tool = jfield(s, "tool_name")
  if (tool == "Agent") {
    ty = jfield(s, "subagent_type")
    print "agent " word(ty == "" ? "general-purpose" : ty) " " (jfield(s, "effort") != "" ? 1 : 0)
  } else if (tool == "Workflow") {
    sc = jfield(s, "script")
    sp = jfield(s, "scriptPath")
    nm = jfield(s, "name")
    if (sc != "") {
      nm = match(sc, /name:[ \t]*["\047][^"\047]+/) ? substr(sc, RSTART, RLENGTH) : "-"
      sub(/^name:[ \t]*["\047]/, "", nm)
      shape = ""
      m = split(sc, T, "title:[ \t]*[\"\047]")
      for (k = 2; k <= m && length(shape) <= 120; k++)
        if (match(T[k], /^[^"\047]+/)) {
          p = substr(T[k], 1, RLENGTH)
          gsub(/ /, "-", p)
          shape = shape (shape == "" ? "" : "|") p
        }
      typed = count(sc, "agentType")
      print "workflow inline " word(nm) " " (typed ? 1 : 0) " " (index(sc, "effort:") ? 1 : 0) " " count(sc, "agent\\(") " " typed " " word(shape)
    } else if (sp != "") {
      nm = rel(sp)
      print "workflow " (nm ~ /^\.claude\/workflows\/[^\/]+$/ ? "saved" : "path") " " word(nm) " - - - - -"
    } else print "workflow named " word(nm) " - - - - -"
  }
}'

# agent_list: the definitions in .claude/agents/, at most ten, each named with the first sentence of its description,
# as a note may name them.
agent_list() {
  [ -d "$C/agents" ] && [ ! -L "$C/agents" ] || return 0
  find "$C/agents" -name '*.md' -type f -size -262145c 2>/dev/null | head -n 10 | while IFS= read -r al_f; do
    LC_ALL=C awk "$LIB_AWK"'
      NR == 1 && !/^---/ { exit }
      NR > 1 && /^---/ { exit }
      /^name:/ { n = $0; sub(/^name:[ \t]*/, "", n) }
      /^description:/ { d = $0; sub(/^description:[ \t]*/, "", d) }
      END {
        if (n == "") exit
        sub(/\. .*/, "", d)
        sub(/\.$/, "", d)
        print safe(n) (d != "" ? " (" safe(clip(d, 160)) ")" : "")
      }' "$al_f"
  done | LC_ALL=C awk '{ printf "%s%s", (NR > 1 ? "; " : ""), $0 }'
}

# mode_tool: what a PostToolUse hook on the Agent and Workflow tools records of the call in state/<session>.tools,
# which the prompt hook empties at each turn and the Stop hook reads, and the facts it gives the model at the call: for
# an agent of a built-in type that does any work, and for a workflow from a script that .claude/workflows/ does not
# hold, what .claude/agents/ defines and what the docs give a subagent and a saved workflow. A shape of phases that
# ran before in this session under another name, which state/<session>.shapes keeps, is said too. Where a file a pull
# reads is a link or something other than a regular file of at most 4 MiB, as a clone can bring, the Stop hook asks
# nothing, so this hook records nothing and reads none of them.
mode_tool() {
  mt_in=$(cat)
  H1=$(printf '%s' "$mt_in" | LC_ALL=C awk "$LIB_AWK"'{ A[NR] = $0 "\n" } END { print jfield(cat(A, NR), "session_id") }')
  H2=$(printf '%s' "$mt_in" | LC_ALL=C awk "$LIB_AWK"'{ A[NR] = $0 "\n" } END { v = jfield(cat(A, NR), "cwd"); gsub(/\\/, "/", v); print v }')
  case $H1 in '' | *[!A-Za-z0-9_-]*) return 0 ;; esac
  hook_project "$H2" || return 0
  [ -d "$STATE" ] || return 0
  is_link "$T" "$STATE" "$DOCS" "$TERMS" && return 0
  odd_own && return 0
  mine "$STATE/$H1.tools" && mine "$STATE/$H1.shapes" || return 0
  mt_rec=$(printf '%s' "$mt_in" | T_P="$P" T_PN="$(native "$P")" T_WIN="$ON_WINDOWS" LC_ALL=C awk "$LIB_AWK$TOOL_AWK")
  [ -n "$mt_rec" ] || return 0
  say "$mt_rec" >> "$STATE/$H1.tools"
  set -f
  # shellcheck disable=SC2086
  set -- $mt_rec
  set +f
  mt_agents=$(agent_list)
  mt_defs="${mt_agents:+.claude/agents/ defines $mt_agents.}"
  [ -n "$mt_defs" ] || mt_defs=".claude/agents/ defines no subagent."
  mt_note=
  if [ "$1" = agent ]; then
    case $2 in
      general-purpose | claude | fork)
        mt_f=$(fields_of subagent | LC_ALL=C awk '{ for (i = 1; i <= NF; i++) printf "%s", ($i ~ /^\+/ ? " and " substr($i, 2) " more" : (i > 1 ? ", " : "") $i) }')
        mt_note="temportal: this Agent call ran a $2 agent, of a built-in type. $mt_defs A role handed out more than once is defined there and called by its name${mt_f:+, with the fields the docs give a subagent (https://code.claude.com/docs/en/sub-agents.md): $mt_f}."
        ;;
    esac
  elif [ "$1" = workflow ] && { [ "$2" = inline ] || [ "$2" = path ]; }; then
    mt_note="temportal: the script of this workflow, $3, is not in .claude/workflows/, where a workflow run again is saved as .claude/workflows/<name>.js and runs as /<name> with args (https://code.claude.com/docs/en/workflows.md#save-the-workflow-for-reuse)."
    if [ "$2" = inline ]; then
      mt_note="$mt_note Of its $6 agent() calls, the script names an agentType $7 times$( [ "$5" = 1 ] || printf '%s' " and sets no effort, so its agents run at the session's effort")."
    fi
    mt_note="$mt_note $mt_defs"
    if [ "$8" != - ]; then
      mt_prev=$(LC_ALL=C awk -F '\t' -v s="$8" -v n="$3" '$1 == s && $2 != n { print $2; exit }' "$STATE/$H1.shapes" 2>/dev/null)
      [ -z "$mt_prev" ] || mt_note="${mt_note:-temportal:} Its phases, $8, are those of $mt_prev, which ran before in this session: a shape run again is a workflow to save."
      printf '%s\t%s\n' "$8" "$3" >> "$STATE/$H1.shapes"
    fi
  fi
  emit PostToolUse "$mt_note"
}

# fields_of SLUG: the fields that a table of the pages of the term SLUG gives, one whose first column is Field, such as
# the frontmatter fields of a subagent, between spaces: at most 60 of them, each cut at 80 characters, and then +N when
# the tables give N more. It reads terms.tsv only when terms_ok takes it, and of the term's first row there, the first
# 16 pages whose names are names the docs could give a page, which are filtered before the shell sees them.
fields_of() {
  terms_ok || return 0
  fo_pages=$(LC_ALL=C awk -F '\t' -v s="$1" '
    !/^#/ && $2 == s {
      n = split($4, a, " ")
      for (i = 1; i <= n; i++) {
        p = a[i]
        sub(/[#=].*/, "", p)
        if (p ~ /^[a-z0-9][a-z0-9-]*(\/[a-z0-9][a-z0-9-]*)*$/ && !(p in o)) { o[p] = 1; print p }
      }
      exit
    }' "$TERMS" | sort | head -n 16)
  set -f
  # shellcheck disable=SC2086
  for fo_p in $fo_pages; do
    flat "$fo_p"
    plain "$DOCS/$FL.md" || continue
    LC_ALL=C awk '
      /^\| *Field *\|/ { on = 1; next }
      on && /^\| *:?-/ { next }
      on && match($0, /^\| *`[A-Za-z]+`/) { s = substr($0, RSTART, RLENGTH); gsub(/[| `]/, "", s); print substr(s, 1, 80); next }
      { on = 0 }' "$DOCS/$FL.md"
  done | LC_ALL=C awk '!($0 in s) { s[$0] = 1; if (++n <= 60) printf "%s ", $0 } END { if (n > 60) printf "+%d ", n - 60 }'
  set +f
}

# agent_fields: the frontmatter fields that the definitions in .claude/agents/ set, between spaces.
agent_fields() {
  [ -d "$C/agents" ] && [ ! -L "$C/agents" ] || return 0
  find "$C/agents" -name '*.md' -type f -size -262145c 2>/dev/null | head -n 200 | while IFS= read -r af_f; do
    LC_ALL=C awk 'NR == 1 && !/^---/ { exit } NR > 1 && /^---/ { exit } NR > 1 && match($0, /^[A-Za-z]+:/) { print substr($0, 1, RLENGTH - 1) }' "$af_f"
  done | LC_ALL=C awk '!s[$0]++' | tr '\n' ' '
}

# USE_AWK reads what the turn used through its tools, in T_TOOLS, and prints each part of what a Stop note asks of it,
# a line each, after the key that STOP_AWK keeps as told once the part is in the note and a tab: once a session for a
# workflow the turn ran from a script that .claude/workflows/ does not hold, named, and once a session for agents of
# the built-in types that do any work, general-purpose, claude and a fork, and for agents of an inline script that names
# no agentType. A script at a path was not read, so nothing is said of its agents. T_FIELDS is what the docs give a
# subagent, as fields_of gives it, and T_SET what the definitions in .claude/agents/ set of it.
USE_AWK='
function words(s) { gsub(/[^A-Za-z0-9._\/@+:-]/, "?", s); return s }
{
  n = split($0, W, " ")
  if (W[1] == "agent" && (W[2] == "general-purpose" || W[2] == "claude" || W[2] == "fork") && !(W[2] in BUILT)) { BUILT[W[2]] = 1; BL = BL (BL == "" ? "" : ", ") W[2]; NB++ }
  if (W[1] == "workflow" && (W[2] == "inline" || W[2] == "path")) {
    if (!(W[3] in WF)) { WF[W[3]] = 1; WFL[++NWF] = W[3] }
    if (W[4] == "0") NOTYPE[W[3]] = 1
    if (W[5] == "0") NOEFF[W[3]] = 1
  }
}
END {
  told = ENVIRON["T_TOLD"]
  while ((getline l < told) > 0) TOLD[l] = 1
  close(told)
  for (k = 1; k <= NWF && k <= 10; k++) {
    nm = WFL[k]
    if (("use verification-loop " nm) in TOLD) continue
    print "use verification-loop " nm "\tVerification loop: this turn ran the workflow " words(nm) " from a script that .claude/workflows/ does not hold" \
      (NOEFF[nm] ? ", and its agents set no effort" : "") (NOTYPE[nm] ? (NOEFF[nm] ? " and no agentType" : ", and its agents set no agentType") : "") \
      ". A workflow worth running again is saved as .claude/workflows/<name>.js, where it runs as /<name> and takes args (" DOCS_URL "workflows.md#save-the-workflow-for-reuse), with the model, effort and agentType of each agent() set for its stage; then record Verification loop adapted with it, or used, with why, for a run of one kind only."
    if (NOTYPE[nm]) NOT++
  }
  if ((NB || NOT) && !(("use subagent") in TOLD)) {
    split(ENVIRON["T_SET"], S, " ")
    for (k in S) SET[S[k]] = 1
    n = split(ENVIRON["T_FIELDS"], F, " ")
    un = ""
    fl = ""
    nf = 0
    more = ""
    for (k = 1; k <= n; k++) {
      if (F[k] ~ /^\+[0-9]+$/) { more = " and " substr(F[k], 2) " more"; continue }
      fl = fl (nf++ ? ", " : "") words(F[k])
      if (!(F[k] in SET)) un = un (un == "" ? "" : ", ") words(F[k])
    }
    print "use subagent\tSubagent: this turn handed work to " (NB ? "agents of the built-in types " BL : "") (NB && NOT ? ", and " : "") (NOT ? "workflow agents with no agentType" : "") \
      ". A role handed out more than once is defined in .claude/agents/<name>.md and given to its agents by that name" \
      (nf ? ", with the fields the docs give a subagent (" DOCS_URL "sub-agents.md): " fl more (un != "" ? "; of these, no file in .claude/agents/ sets " un : "") : "") \
      ". Then record Subagent adapted with the file, or used, with why the work needs none."
  }
}'

mode_stop() {
  hook_in session_id cwd permission_mode
  hook_project "$H2" || return 0
  [ -n "$H1" ] || return 0
  # A turn that a stop hook kept going is not kept going again, and plan mode writes nothing.
  [ "$STOPPING" = 1 ] && return 0
  [ "$H3" = plan ] && return 0
  is_link "$T" "$STATE" "$TERMS" "$RUBRIC" && return 0
  st_told="$STATE/$H1.told"
  st_mark="$STATE/$H1.turn"
  mine "$st_told" && mine "$st_mark" || return 0
  terms_ok && rubric_state || return 0
  # Where a file a pull reads is something else, assess refuses every line, so the turn is asked for none.
  odd_own && return 0
  st_nudge=1
  [ -f "$st_told" ] && grep -Fxq '*' "$st_told" && st_nudge=0
  st_claude=
  st_root=
  if [ -f "$st_mark" ]; then
    st_claude=$(claude_files "$st_mark")
    st_root=$(cd "$P" && find . -maxdepth 1 -type f ! -name "*$NL*" ! -name "*$CR*" -newer "$st_mark" -print 2>/dev/null)
  fi
  # What the turn used of the terms through its tools, and what of it the session has not been told.
  st_use=
  if plain "$STATE/$H1.tools" && [ -s "$STATE/$H1.tools" ]; then
    st_use=$(T_TOLD=$st_told T_FIELDS=$(fields_of subagent) T_SET=$(agent_fields) LC_ALL=C awk "$LIB_AWK$USE_AWK" "$STATE/$H1.tools")
  fi
  # A turn that wrote nothing and used nothing to tell of, in a session told already what is open, has nothing to
  # answer.
  [ -n "$st_claude$st_root$st_use" ] || [ "$st_nudge" = 1 ] || return 0
  # Every file under .claude/ is read only for a file the turn wrote there, or for what is open.
  st_out=$({
    say '#new-claude'
    [ -z "$st_claude" ] || say "$st_claude"
    say '#new-root'
    [ -z "$st_root" ] || say "$st_root"
    say '#all-claude'
    if [ -n "$st_claude" ] || [ "$st_nudge" = 1 ]; then claude_files; fi
  } | run_eval "$STOP_AWK" T_TOLD="$st_told" T_NUDGE="$st_nudge" T_USE="$st_use") || return 0
  # The note is the first line, and what it told the rest, which is kept only once the note is out, so a stop cut
  # short, or whose note no one read, leaves it untold.
  st_note=${st_out%%"$NL"*}
  case $st_out in *"$NL"*) st_new=${st_out#*"$NL"} ;; *) st_new= ;; esac
  if [ -n "$st_note" ]; then printf '%s\n' "$st_note" || return 0; fi
  [ -z "$st_new" ] || printf '%s\n' "$st_new" >> "$st_told"
}

# ------------------------------------------------------------------------------------------------ the pull

# fetch PAGE...: each PAGE fetched into this run's directory and from there into docs/, and each kept as it was when its
# fetch fails, when what came is more than the 4 MiB temportal reads, or when its copy there is not a file temportal may
# write. A page whose transfer or copy did not end well is one that did not come, however much of it did. GOT and
# MISSED count those that came and those that did not, and MISSED_LIST names the second. Each file is named to curl,
# and looked for in what curl says it wrote, in the form native gives, which is the form curl, a program of the
# system's own, names it in on Windows.
fetch() {
  GOT=0
  MISSED=0
  MISSED_LIST=
  [ $# -gt 0 ] || return 0
  fe_list=$*
  fe_d=$(native "$TMPD")
  : > "$TMPD/fetched"
  case $DOCS_BASE in
    *://*)
      command -v curl >/dev/null 2>&1 || { MISSED=$#; MISSED_LIST=" $fe_list"; return 1; }
      for fe_p in $fe_list; do
        flat "$fe_p"
        set -- "$@" -o "$fe_d/$FL.md" "$DOCS_BASE/$fe_p.md"
      done
      # The pages came first in the list, and the curl arguments after them. curl names each file it wrote, with the
      # exit code of its own transfer; a curl before 7.75 knows no exit code of a transfer, and each file it wrote
      # with something in it is taken.
      for fe_p in $fe_list; do shift; done
      curl -fsSL --max-time 30 --max-filesize 4194304 --proto-redir =https -w '%{exitcode} %{filename_effective}\n' \
        "$@" > "$TMPD/curl" 2>/dev/null
      if grep -q '^[0-9][0-9]* ' "$TMPD/curl"; then
        sed -n 's/^0 //p' "$TMPD/curl" > "$TMPD/fetched"
      else
        for fe_p in $fe_list; do
          flat "$fe_p"
          [ -s "$TMPD/$FL.md" ] && say "$fe_d/$FL.md" >> "$TMPD/fetched"
        done
      fi
      ;;
    *)
      for fe_p in $fe_list; do
        flat "$fe_p"
        cp "$DOCS_BASE/$fe_p.md" "$TMPD/$FL.md" 2>/dev/null && say "$fe_d/$FL.md" >> "$TMPD/fetched"
      done
      ;;
  esac
  for fe_p in $fe_list; do
    flat "$fe_p"
    if grep -Fxq -- "$fe_d/$FL.md" "$TMPD/fetched" && [ -s "$TMPD/$FL.md" ] && plain "$TMPD/$FL.md" &&
      mine "$DOCS/$FL.md" && { cmp -s "$TMPD/$FL.md" "$DOCS/$FL.md" || mv -f "$TMPD/$FL.md" "$DOCS/$FL.md"; }; then
      GOT=$((GOT + 1))
    else
      MISSED=$((MISSED + 1))
      MISSED_LIST="$MISSED_LIST $fe_p"
    fi
    rm -f "$TMPD/$FL.md"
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
  LC_ALL=C awk "$LIB_AWK$GLOSSARY_AWK" "$DOCS/glossary.md" > "$TMPD/glossary.tsv" &&
    mv -f "$TMPD/glossary.tsv" "$DOCS/glossary.tsv"
}

# glossary_ok: whether docs/ holds a glossary, a regular file with something in it.
glossary_ok() { [ -f "$DOCS/glossary.md" ] && [ -s "$DOCS/glossary.md" ]; }

# odd_own: whether one of the files a pull reads and writes, the glossary, glossary.tsv beside it and terms.tsv, is
# there and is no regular file, or is one too large to read; ODD_NOTE then says which, and that temportal leaves it.
odd_own() {
  for oo_f in "$DOCS/glossary.md" "$DOCS/glossary.tsv" "$TERMS"; do
    if [ -L "$oo_f" ] || { [ -e "$oo_f" ] && ! plain "$oo_f"; }; then
      ODD_NOTE="temportal: ${oo_f#"$P"/} is not a regular file of at most 4 MiB, so temportal neither reads it nor writes it, and pulls nothing, until it is moved out of the way."
      return 0
    fi
  done
  return 1
}

# fetch_docs: the glossary fetched, then the pages it links, and the pages that no term links any more let go. It fails
# when there is no glossary, fetched now or before. GLOSSARY_GOT is 1 when the glossary came, and MISSED and
# MISSED_LIST count and name the glossary among what did not, as they do the pages. When nothing came, state/fetched
# is left as it was, so the next session start fetches again.
fetch_docs() {
  fetch glossary
  GLOSSARY_GOT=$GOT
  glossary_ok || return 1
  parse_glossary || return 1
  fd_pages=$(pages)
  # shellcheck disable=SC2086
  fetch $fd_pages
  if [ "$GLOSSARY_GOT" = 0 ]; then
    MISSED=$((MISSED + 1))
    MISSED_LIST=" glossary$MISSED_LIST"
  fi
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
  if [ $((GLOSSARY_GOT + GOT)) -gt 0 ] && mine "$STATE/fetched"; then printf '%s\n%s\n' "$NOW" "$TODAY" > "$STATE/fetched"; fi
  return 0
}

# build_terms: terms.tsv and the best-practices files, built from the pages as they are kept, into this run's own
# directory first, so that each lands only where it may be written. The best-practices file of a term the glossary no
# longer has is let go.
build_terms() {
  glossary_ok || return 1
  [ -f "$DOCS/glossary.tsv" ] || parse_glossary || return 1
  set -- "$DOCS/glossary.md"
  for bt_p in $(pages); do
    flat "$bt_p"
    [ -f "$DOCS/$FL.md" ] && set -- "$@" "$DOCS/$FL.md"
  done
  rm -rf "$TMPD/bp"
  mkdir "$TMPD/bp" || return 1
  T_GLOSSARY="$DOCS/glossary.tsv" T_BP="$TMPD/bp" T_EXTRA=$EXTRA_PLACES T_SET=$SET_PLACES T_VERSION=$TERMS_VERSION \
    LC_ALL=C awk "$LIB_AWK$BUILD_AWK" "$@" > "$TMPD/terms.tsv" || return 1
  mv -f "$TMPD/terms.tsv" "$TERMS" || return 1
  for bt_f in "$TMPD/bp"/*.md; do
    [ -f "$bt_f" ] || continue
    bt_t="$BP/${bt_f##*/}"
    mine "$bt_t" || continue
    cmp -s "$bt_f" "$bt_t" || mv -f "$bt_f" "$bt_t"
  done
  rm -rf "$TMPD/bp"
  bt_slugs=$(LC_ALL=C awk -F '\t' '!/^#/ { s = $2; gsub(/\//, "-", s); print s ".md" }' "$TERMS")
  for bt_f in "$BP"/*.md; do
    [ -f "$bt_f" ] || continue
    case "$NL$bt_slugs$NL" in *"$NL${bt_f##*/}$NL"*) ;; *) rm -f "$bt_f" ;; esac
  done
}

# merge [PROGRAM-VARS...]: the rubric written whole from the terms and from what it held, and nothing written when it
# is as it was, when what is there is no plain file, which rubric_state says, or when the new one would be larger than
# temportal reads. The program that writes it reads, on stdin, what assess was given, when assess runs it. SUMMARY,
# NOTE and HINT are what the program said.
merge() {
  rubric_state
  if [ $? -eq 2 ]; then
    warn "$RUBRIC_BAD"
    return 1
  fi
  mg_files="$TMPD/files"
  claude_files > "$mg_files"
  mg_out=$(run_eval "$MERGE_AWK" T_FILES="$mg_files" T_OUT="$TMPD/rubric.md" "$@") || return 1
  SUMMARY=
  NOTE=
  HINT=
  while IFS= read -r mg_l; do
    case $mg_l in
      summary=*) SUMMARY=${mg_l#summary=} ;;
      note=*) NOTE=${mg_l#note=} ;;
      hint=*) HINT=${mg_l#hint=} ;;
    esac
  done <<EOF
$mg_out
EOF
  if ! plain "$TMPD/rubric.md"; then
    warn "temportal: the rubric would be larger than the 4 MiB temportal reads, so it is not written. Drop the entries of terms the project has no use for, or record the terms whose briefs are longest again with shorter ones."
    return 1
  fi
  if ! cmp -s "$TMPD/rubric.md" "$RUBRIC"; then mv -f "$TMPD/rubric.md" "$RUBRIC" || return 1; fi
}

# MERGE_AWK writes the rubric to T_OUT, and prints a summary= line and, for the hook, a note= line with what the model
# is told: the digest when the rubric is new, or what regressed, was deprecated or came into the glossary since it was
# last written. With T_ASSESS it reads assess's entries on stdin first, a header line, ## <term>: adapted <path>...,
# ## <term>: adapted + <path>..., ## <term>: used or ## <term>: drop, and a brief under each but drop, and writes
# nothing when one is wrong; and it prints a hint= line that names the terms it recorded used whose places hold what
# they are.
MERGE_AWK='
BEGIN { BRIEFMAX = 4000 }

# chars S: the characters of S, which UTF-8 writes, counted as the bytes that begin one.
function chars(s,    t) {
  t = s
  return length(s) - gsub(/[\200-\277]/, "", t)
}

function bad(msg) {
  print "temportal: assess: " msg > "/dev/stderr"
  BAD = 1
}

# own A I J: the paths that entry A of those assess read lists for term I, in OWN[A] as the rubric writes them: from
# the root of the project, a directory with its /, and none that a directory among them holds. With ADD[A], the paths
# that J, the adapted entry of the term, lists and the project still holds come first. Each path of A that is no path
# in the project, lies in none of the places of the term or names what the project does not hold is bad.
function own(a, i, j,    n, W, k, p, q, m, L, SEEN, s, c, o, skip) {
  m = 0
  if (ADD[a] && verdict(j) == "adapted") {
    n = split(EF[j, "Places"], W, " ")
    for (k = 1; k <= n; k++) {
      p = W[k]
      if (p !~ /^[A-Za-z0-9._\/@+#-]+$/ || p ~ /^\// || ("/" p "/") ~ /\/\.\.?\// || (p in SEEN) || !present(i, p)) continue
      SEEN[p] = 1
      L[++m] = p
    }
  }
  n = split(AP[a], W, " ")
  for (k = 1; k <= n; k++) {
    p = W[k]
    gsub(/\\/, "/", p)
    gsub(/\/\/+/, "/", p)
    while (p ~ /^\.\//) p = substr(p, 3)
    if (p !~ /^[A-Za-z0-9._\/@+#-]+$/ || p ~ /^\// || ("/" p "/") ~ /\/\.\.?\//) {
      bad(AT[a] ": " safepath(W[k]) " is no path in the project: a path goes from its root, with letters, digits and . _ / @ + - # and no . or .. between slashes")
      continue
    }
    if (placeof(i, p) == "" && placeof(i, p "/") == p "/") p = p "/"
    if ((q = placeof(i, p)) == "") { bad(AT[a] ": " p " lies in none of the places of the term: " placelist(i)); continue }
    if (p != q && p !~ /\/$/ && !inside(p) && inside(p "/")) p = p "/"
    if (!present(i, p)) { bad(AT[a] ": the project holds nothing of its own at " p); continue }
    if (p in SEEN) continue
    SEEN[p] = 1
    L[++m] = p
  }
  s = ""
  for (k = 1; k <= m; k++) {
    p = L[k]
    q = p
    o = 0
    skip = 0
    while (!skip && (c = index(q, "/")) > 0) {
      o += c
      if (o < length(p) && (substr(p, 1, o) in SEEN)) skip = 1
      q = substr(q, c + 1)
    }
    if (!skip) s = s (s == "" ? "" : " ") p
  }
  OWN[a] = s
}

ENVIRON["T_ASSESS"] == 1 {
  sub(/\r$/, "")
  if ($0 ~ /^## /) {
    rest = substr($0, 4)
    sub(/^ +/, "", rest)
    sub(/ +$/, "", rest)
    # The verdict is the last that the line names, since a path holds no : and no space, and a term may hold both.
    at = 0
    if (match(rest, /: +(used|drop)$/)) at = RSTART
    else {
      s = rest
      o = 0
      while (match(s, /: +adapted( |$)/)) {
        at = o + RSTART
        o += RSTART + RLENGTH - 1
        s = substr(rest, o + 1)
      }
      if (!at && match(rest, /: +(used|drop) /)) at = RSTART
    }
    if (!at) {
      bad("a header line reads ## <term>: adapted <path>..., ## <term>: adapted + <path>..., ## <term>: used or ## <term>: drop, and this one does not: " $0)
      cur = 0
      next
    }
    vd = substr(rest, at)
    sub(/^: +/, "", vd)
    NA++
    AT[NA] = substr(rest, 1, at - 1)
    AV[NA] = vd
    sub(/ .*/, "", AV[NA])
    AP[NA] = substr(vd, length(AV[NA]) + 1)
    sub(/^ +/, "", AP[NA])
    ADD[NA] = 0
    if (AV[NA] == "adapted" && (AP[NA] == "+" || substr(AP[NA], 1, 2) == "+ ")) {
      ADD[NA] = 1
      AP[NA] = substr(AP[NA], 2)
      sub(/^ +/, "", AP[NA])
    }
    AB[NA] = ""
    cur = NA
    next
  }
  if ($0 ~ /^#/) { bad("no line of a brief begins with #: " $0); next }
  # A brief is a few sentences, so one past the limit is not kept, only marked.
  if (cur) { if (length(AB[cur]) <= 4 * BRIEFMAX) AB[cur] = AB[cur] $0 "\n"; else LONG[cur] = 1 }
  else if ($0 ~ /[^ \t]/) pre = 1
}
END {
  f = ENVIRON["T_FILES"]
  while ((getline line < f) > 0) addfile(line)
  close(f)
  load()
  for (j = 1; j <= NE; j++) { OLDR[j] = EF[j, "Regression"]; OLDD[j] = EF[j, "Deprecation"] }
  if (ENVIRON["T_ASSESS"] == 1) {
    if (pre) bad("text comes before the first ## line")
    if (!NA) bad("no entries came on stdin")
    today = ENVIRON["T_TODAY"]
    for (a = 1; a <= NA; a++) {
      k = norm(AT[a])
      i = (k in BYN) ? BYN[k] : ((AT[a] in BYS) ? BYS[AT[a]] : 0)
      j = i ? ENT[norm(TN[i])] + 0 : ENT[k] + 0
      AI[a] = i
      AJ[a] = j
      if (!i && !j) { bad(AT[a] ": no term of the glossary, and no entry of the rubric, is called that; status lists them"); continue }
      key = i ? "t" i : "e" j
      if (key in TWICE) { bad(AT[a] ": assessed twice"); continue }
      TWICE[key] = 1
      AB[a] = trimnl(AB[a])
      if (AV[a] != "adapted" && AP[a] != "") {
        bad(AT[a] ": " AV[a] " takes no path" (AV[a] == "used" ? "; a term whose places hold files of the project\047s own is adapted, with ## <term>: adapted <path>..." : ""))
        continue
      }
      if (AV[a] == "drop") {
        if (!recorded(j)) bad(AT[a] ": drop takes an adapted or used entry out, and the rubric has none for it")
        continue
      }
      if (AB[a] !~ /[^ \t\n]/) bad(AT[a] ": the verdict has no brief under it")
      if (LONG[a] || chars(AB[a]) > BRIEFMAX) bad(AT[a] ": the brief is longer than " BRIEFMAX " characters; a brief is a few sentences")
      if (AV[a] != "adapted") continue
      if (!i) bad(AT[a] ": the glossary no longer has this term, so its entry is kept as it is or dropped")
      else if (TP[i] == "") bad(AT[a] ": the docs give this term no place in a project, so it is used and not adapted")
      else if (AP[a] == "") bad(AT[a] ": adapted lists the files of the project\047s own that the places of the term hold: " placelist(i))
      else own(a, i, j)
      b = trimnl(EB[j])
      if (ADD[a] && verdict(j) == "adapted" && b != "" && !index(b, AB[a]) && chars(b) + 2 + chars(AB[a]) > BRIEFMAX)
        bad(AT[a] ": the brief of the entry and this one are longer than " BRIEFMAX " characters together; record the term with ## <term>: adapted <path>..., listing every file it keeps, and one brief that sums them up")
    }
    if (BAD) exit 1
    nad = nu = nd = 0
    for (a = 1; a <= NA; a++) {
      i = AI[a]
      j = AJ[a]
      if (AV[a] == "drop") { DROPPED[j] = 1; nd++; continue }
      if (!j) {
        j = ++NE
        EN[j] = TN[i]
        ENT[norm(TN[i])] = j
      }
      # The brief of a line that adds files to an adapted entry follows the brief that entry has, once.
      b = trimnl(EB[j])
      if (ADD[a] && verdict(j) == "adapted" && b != "") AB[a] = index(b, AB[a]) ? b : b "\n\n" AB[a]
      EF[j, "Verdict"] = AV[a]
      EF[j, "Places"] = (AV[a] == "adapted") ? OWN[a] : ""
      EF[j, "Session"] = ENVIRON["T_SID"]
      EF[j, "Name"] = ENVIRON["T_SNAME"]
      EF[j, "Decided"] = today
      EF[j, "Docs"] = i ? TSRC[i] : EF[j, "Docs"]
      EB[j] = AB[a] "\n"
      if (AV[a] == "adapted") nad++
      else nu++
    }
  }
  write_rubric(ENVIRON["T_OUT"])
  tally()
  print "summary=" NT " terms: " NAD + 0 " adapted, " NU + 0 " used, " NUN + 0 " unassessed, " NRG + 0 " regressed, " NDP + 0 " deprecated" \
    (ENVIRON["T_ASSESS"] == 1 ? "; this assessment: " nad + 0 " adapted, " nu + 0 " used, " nd + 0 " dropped" : "")
  if (ENVIRON["T_ASSESS"] == 1) {
    h = ""
    for (a = 1; a <= NA; a++)
      if (AV[a] == "used" && AI[a] && (x = heldplaces(AI[a])) != "") h = h (h == "" ? "" : "; ") safe(TN[AI[a]]) " (" x ")"
    if (h != "") print "hint=temportal: the places of these terms, recorded used, hold what they are: " h ". A term whose places hold files of the project\047s own is adapted: record it with ## <term>: adapted <path>..., listing them."
  }
  if (ENVIRON["T_HOOK"] != 1) exit
  if (ENVIRON["T_FIRST"] == 1) { print "note=" digest(); exit }
  t = ""
  n = 0
  for (i = 1; i <= NT; i++) {
    j = entry(i)
    r = regress(i, j)
    d = deprec(i)
    if (r != "" && r != OLDR[j]) { t = add(t, n, safe(TN[i]) ": regressed, " r); n++ }
    if (d != "" && d != OLDD[j] && recorded(j)) { t = add(t, n, safe(TN[i]) ": deprecated, " clip(d, 300)); n++ }
  }
  for (j = 1; j <= NE; j++)
    if (gone(j) && OLDD[j] != "the glossary no longer has this term.") { t = add(t, n, safe(EN[j]) ": the glossary no longer has this term"); n++ }
  if (n) print "note=temportal: the pull of Claude Code\047s glossary and the pages it links found what " RUBRIC_REL " has to answer: " t more(n) ". Each term\047s file in " BP_REL " holds what the docs now state is best to have for it. " howto()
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
    warn "$(not_ready), so it pulls nothing into $(native "$T")."
    return 1
  fi
  if odd_own; then
    [ "$pl_hook" = 1 ] && return 0
    warn "$ODD_NOTE"
    return 1
  fi
  if ! lock "$STATE/pull.lock"; then
    [ "$pl_hook" = 1 ] && return 0
    warn "$(lock_note "$STATE/pull.lock" pulling)"
    return 1
  fi
  LOCK_PULL="$STATE/pull.lock"
  if ! mk_tmp; then
    [ "$pl_hook" = 1 ] && return 0
    warn "temportal: nothing can be made in $(native "$STATE"), so temportal pulls nothing."
    return 1
  fi
  pl_due=1
  if [ "$pl_hook" = 1 ] && glossary_ok && small "$STATE/fetched"; then
    now
    read -r pl_at < "$STATE/fetched" || pl_at=
    # A time more than five minutes to come, past what a clock set back after the pull would show, one that starts
    # with 0 or one too long to be a time is no time a pull wrote, so the pages are fetched.
    case $pl_at in
      '' | *[!0-9]* | 0* | ???????????*) ;;
      *) [ "$pl_at" -le $((NOW + 300)) ] && [ $((NOW - pl_at)) -lt "$DOCS_TTL" ] && pl_due=0 ;;
    esac
  fi
  pl_built=0
  if [ "$pl_due" = 1 ]; then
    if ! fetch_docs; then
      [ "$pl_hook" = 1 ] && return 0
      warn "temportal: the glossary could not be fetched from $DOCS_BASE/glossary.md, and $(native "$DOCS") holds none from before."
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
    warn "$(lock_note "$STATE/rubric.lock" "writing the rubric")"
    return 1
  fi
  LOCK_RUBRIC="$STATE/rubric.lock"
  now
  merge T_HOOK="$pl_hook" T_FIRST="$pl_first" T_TODAY="$TODAY" < /dev/null || return 1
  if [ "$pl_hook" = 1 ]; then
    emit SessionStart "$NOTE"
    return 0
  fi
  if [ "$pl_due" = 1 ]; then
    pl_n=$(pages | wc -l | tr -d ' ')
    if [ "$GLOSSARY_GOT" = 1 ]; then pl_what="the glossary and $pl_n pages from $DOCS_BASE"; else pl_what="$pl_n pages from $DOCS_BASE, and kept the glossary from before"; fi
    say "temportal: fetched $pl_what; $MISSED could not be fetched${MISSED_LIST:+:$MISSED_LIST}."
  fi
  say "temportal: $RUBRIC_REL_SH: $SUMMARY."
  say "temportal: the best-practices file of each term is in $(native "$BP")."
  return 0
}
RUBRIC_REL_SH=.claude/temportal/rubric.md

# ------------------------------------------------------------------------------------------------- commands

# status and show print what the rubric and terms.tsv name as the hooks name it, so that neither a cloned rubric nor a
# cloned terms.tsv puts a control character, such as one that starts a terminal's escape, into what they print.
cmd_status() {
  project || return 1
  say "project=$(native "$P")"
  rubric_state
  case $? in
    0) say "rubric=$RUBRIC_REL_SH" ;;
    1) say "rubric=" ;;
    *) say "rubric=$RUBRIC_REL_SH is not a regular file of at most 4 MiB, and is not read" ;;
  esac
  cs_at=
  cs_day=
  small "$STATE/fetched" && { read -r cs_at; read -r cs_day; } < "$STATE/fetched"
  case $cs_day in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; '') cs_day=never ;; *) cs_day=unknown ;; esac
  say "pulled=$cs_day"
  say "best-practices=$(native "$BP")"
  if odd_own; then say "terms=0 ($ODD_NOTE)"; return 0; fi
  terms_ok || { say "terms=0"; return 0; }
  rubric_state
  cs_r=$?
  claude_files | run_eval '
    { addfile($0) }
    END {
      load()
      tally()
      # A rubric that is not read gives no verdict and no count of them.
      nr = ENVIRON["T_RSTATE"] == 2
      if (nr) print "terms=" NT " verdicts=unknown, since " RUBRIC_REL " is not read"
      else print "terms=" NT " adapted=" NAD + 0 " used=" NU + 0 " unassessed=" NUN + 0 " held=" NHU + 0 " regressed=" NRG + 0 " deprecated=" NDP + 0
      for (i = 1; i <= NT; i++) {
        j = entry(i)
        v = nr ? "unknown" : verdict(j)
        f = ""
        if (v == "adapted") f = "files: " ownlist(j, 1000)
        else if (v == "unassessed" && !nr && (h = heldplaces(i)) != "") f = "held: " h
        if ((r = regress(i, j)) != "") f = f (f != "" ? "; " : "") "regression: " r
        if ((d = deprec(i)) != "") f = f (f != "" ? "; " : "") "deprecation: " d
        print v "\t" safe(TN[i]) "\t" counts(i) "\t" f
      }
      for (j = 1; j <= NE; j++)
        if (gone(j)) print verdict(j) "\t" safe(EN[j]) "\t\t" (verdict(j) == "adapted" ? "files: " ownlist(j, 1000) "; " : "") "deprecation: the glossary no longer has this term"
    }' T_RSTATE="$cs_r"
}

cmd_show() {
  [ -n "${1:-}" ] || { warn "temportal: show takes a term, as status lists them"; return 2; }
  project || return 1
  if odd_own; then warn "$ODD_NOTE"; return 1; fi
  terms_ok || { warn "temportal: the glossary has not been pulled into $(native "$DOCS") yet; run pull."; return 1; }
  rubric_state
  sh_r=$?
  claude_files | run_eval '
    { addfile($0) }
    END {
      load()
      w = ENVIRON["T_WANT"]
      k = norm(w)
      i = (k in BYN) ? BYN[k] : ((w in BYS) ? BYS[w] : 0)
      j = i ? entry(i) : ENT[k] + 0
      # A rubric that is not read gives no verdict, rather than unassessed for every term.
      nr = ENVIRON["T_RSTATE"] == 2
      if (!i && !j && nr) { print "temportal: no term of the glossary is called " w ", and " RUBRIC_REL " is not a regular file of at most 4 MiB, so its entries are not read" > "/dev/stderr"; exit 1 }
      if (!i && !j) { print "temportal: no term of the glossary, and no entry of the rubric, is called " w "; status lists them" > "/dev/stderr"; exit 1 }
      if (i) {
        print "term: " safe(TN[i])
        print "verdict: " (nr ? "unknown, since " RUBRIC_REL " is not read" : verdict(j))
        print "places: " (TP[i] != "" ? counts(i) : "none")
        f = slugname(i)
        gsub(/\//, "-", f)
        print "best-practices: " BP_REL f ".md"
        n = split(TSRC[i], A, " ")
        for (k = 1; k <= n; k++) { sub(/=.*/, "", A[k]); B[k] = (k > 1 ? " " : "") docname(A[k]) }
        print "sources: " cat(B, n)
        if ((r = regress(i, j)) != "") print "regression: " r
        if ((d = deprec(i)) != "") print "deprecation: " d
      } else {
        print "term: " safe(EN[j])
        print "verdict: " verdict(j)
        print "deprecation: the glossary no longer has this term"
      }
      if (nr) { print "--- " RUBRIC_REL " is not a regular file of at most 4 MiB, so its entry is not read"; exit }
      if (!j) { print "--- no entry in " RUBRIC_REL; exit }
      print "--- the entry in " RUBRIC_REL
      print "- Verdict: " verdict(j)
      if (verdict(j) == "adapted") {
        n = split(EF[j, "Places"], A, " ")
        for (k = 1; k <= n; k++) B[k] = (k > 1 ? " " : "") safepath(A[k])
        print "- Places: " cat(B, n)
      }
      if (recorded(j)) {
        print "- Session: " visible(fld(j, "Session"))
        print "- Name: " visible(fld(j, "Name"))
        print "- Decided: " visible(fld(j, "Decided"))
        print ""
        n = split(trimnl(EB[j]), A, "\n")
        for (k = 1; k <= n; k++) print visible(A[k])
      }
    }' T_WANT="$1" T_RSTATE="$sh_r"
}

# session_name KEY: SNAME is the name of the session KEY: the one a hook recorded, or else the last one its transcript
# gives, as /rename and the desktop app write it, or none.
session_name() {
  SNAME=
  sn_tp=
  if [ -n "$1" ] && small "$STATE/$1"; then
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
  if odd_own; then warn "$ODD_NOTE"; return 1; fi
  terms_ok || { warn "temportal: the glossary has not been pulled into $(native "$DOCS") yet; run pull first."; return 1; }
  if ! ready; then
    warn "$(not_ready), so the rubric is not written."
    return 1
  fi
  if ! mk_tmp; then
    warn "temportal: nothing can be made in $(native "$STATE"), so the rubric is not written."
    return 1
  fi
  if ! cat > "$TMPD/in"; then
    warn "temportal: nothing can be written in $(native "$STATE"), so the rubric is not written."
    return 1
  fi
  as_sid=${CLAUDE_CODE_SESSION_ID:-}
  case $as_sid in '' | *[!A-Za-z0-9_-]*) as_sid=none ;; esac
  if [ "$as_sid" = none ]; then session_name ""; else session_name "$as_sid"; fi
  if ! lock "$STATE/rubric.lock" 30; then
    warn "$(lock_note "$STATE/rubric.lock" "writing the rubric")"
    return 1
  fi
  LOCK_RUBRIC="$STATE/rubric.lock"
  now
  merge T_ASSESS=1 T_SID="$as_sid" T_SNAME="$SNAME" T_TODAY="$TODAY" < "$TMPD/in" || return 1
  say "temportal: $RUBRIC_REL_SH written for session $as_sid ($SNAME): $SUMMARY."
  [ -z "$HINT" ] || say "$HINT"
  return 0
}

cmd_help() {
  cat <<'EOF'
temportal: a project's rubric of the terms of Claude Code's glossary, the places those terms define, and what the
documentation states is best to have in them.

usage: sh temportal.sh <command>
  status     the project, its rubric and when the glossary was pulled, as key=value lines, then a line for each
             term: its verdict, its name, its places with what the project holds at each, and the files an adapted
             term lists, whether its places hold what it is while it is unassessed, it regressed, or it was
             deprecated
  show TERM  a term: its verdict, places, best-practices file, sources, regression, deprecation and entry
  assess     reads verdicts on stdin and writes them to .claude/temportal/rubric.md, each with this session's key
             and name and the date
  pull       the best-practices updater: fetches the glossary and the pages it links, builds the best-practices file
             of each term, and marks each entry's regression and deprecation
  help       this text

A term is adapted once a session records the files the project keeps of its own for it in its places, used once a
session records that the project relies on it with no such file, and unassessed until then. assess reads entries
like these, a header line and, under an adapted or a used one, a brief of a few lines:

  ## Skill: adapted .claude/skills/release/ .claude/skills/review/
  The release and review procedures of this project, one skill each.

  ## Subagent: adapted + .claude/agents/reviewer.md
  The review role, which sessions hand to a subagent.

  ## Context window: used
  Long tasks go to subagents, to keep the session's context small.

  ## Dispatch: drop

A term is named as the glossary writes it, or by its slug. An adapted line lists every file the project keeps of
its own for the term, as a path from the project's root: a file or a directory inside one of the term's places, or
a place of the term itself, that the project holds. A line written adapted + adds its files to those the entry of
an adapted term lists and the project still holds, and its brief to the entry's brief; for any other entry it is an
adapted line. drop takes an adapted or used entry out, so the term is unassessed again. No line of a brief begins
with #, and a brief, or the two briefs an adapted + line joins, holds at most 4,000 characters. The session's key
comes from CLAUDE_CODE_SESSION_ID, and its name from the hooks or its transcript.
EOF
}

# ------------------------------------------------------------------------------------------------------ main

case ${1:-help} in
  session-start) mode_session_start; exit 0 ;;
  prompt) mode_prompt; exit 0 ;;
  tool) mode_tool; exit 0 ;;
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
