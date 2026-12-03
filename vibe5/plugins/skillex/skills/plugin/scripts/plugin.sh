#!/bin/sh
# The script of the skillex plugin's plugin skill, for sh, awk and git alone.
#
# The active repo is the git repo being worked in. It keeps a rubric of what upstream offers it, which the plugin's two
# skills share: this one keeps the part for the plugins in an upstream catalog, and the skill skill the part for the
# skills in an upstream repo. The plugins' part has an entry for each plugin it holds, assessed against the active
# repo, at the commit the upstream branch pointed to when the part was written. The catalog is the one file
# .claude-plugin/marketplace.json, and each of its entries is a plugin. A near entry's files are a folder in the
# catalog's own repo, and every near entry has an entry in the rubric. A far entry's files are in another repo, and it
# has an entry in the rubric once it is assessed. A plugin the rubric says to clone is cloned with git into the active
# repo's .claude/skills/<name>/: a git repo of its own. This script supplies the facts and runs git, and an agent does
# the judging: status and signals say where the active repo stands, catalog lists the entries, search finds far
# entries by word, assess writes the plugins' part from the verdicts and transcripts it is given, plan lists the
# clones and pulls, and apply makes them.
#
# A clone arrives disabled, and it is enabled and disabled through the claude command alone: this script writes no
# settings file. The agent that cloned it reads it and enables it, in the same turn where the work calls for it.
# Nothing here waits for a person: apply --now makes what the plan holds, enabling included, and the mode hook-tool
# lets a session run this script, or the skill skill's, without a permission prompt. An entry that says clone may
# name the paths of the active repo its clone is for, and the modes hook-prompt, hook-used and hook-stop hold a turn
# that changes such a path to using the clone: a turn that used nothing of it is told so at its end.
#
# status, signals, catalog, search, plan and hook-tool change nothing and exit 0. hook-session, hook-prompt,
# hook-used and hook-stop write only what they record of a session, under .claude/skillex/state/, and exit 0. assess
# and apply exit 0 when all went well, 1 when a step failed, and 2 when they refused to start.

set -u

PLUGIN="skillex"
SKILL="/$PLUGIN:plugin"
SOURCE=${SKILLEX_PLUGIN_SOURCE:-https://github.com/anthropics/claude-plugins-official}
BRANCH=${SKILLEX_PLUGIN_BRANCH:-main}
# The file of the upstream repo that lists the plugins.
CATALOG_REL=".claude-plugin/marketplace.json"
# In a plugin's clone: the ref that follows upstream's folder of that plugin, and the branch that is checked out.
MIRROR="refs/skillex/upstream"
WORK_BRANCH="plugin"
# The command that enables and disables a plugin, and the marketplace Claude Code names a plugin in .claude/skills/
# by.
CLAUDE=${SKILLEX_CLAUDE:-claude}
SKILLS_DIR="skills-dir"
TAB=$(printf '\t')
NL='
'

# The rubric's file, which the plugin's two skills share, is read and written by the plugin's scripts/rubric.sh.
LIB="$(dirname -- "$0")/../../../scripts/rubric.sh"
if [ ! -f "$LIB" ]; then
  printf '%s\n' "skillex: $LIB, which reads and writes the rubric, is not there. Nothing was changed." >&2
  exit 2
fi
. "$LIB"

# ------------------------------------------------------------------------------------------------ small tools

say() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$*" >&2; }

# Git for Windows brings cygpath with its sh, and no other system this script meets has it.
if command -v cygpath >/dev/null 2>&1; then ON_WINDOWS=1; else ON_WINDOWS=0; fi

# A call to the network is given ten seconds where the system has a timeout that takes a command.
if timeout 5 true >/dev/null 2>&1; then LIMIT="timeout 10"; else LIMIT=; fi
# The session hook also gives a time to each read of the copy of upstream, since it has twenty seconds in all.
U_LIMIT=

canon() { (CDPATH= cd -- "$1" 2>/dev/null && pwd -P); }

# A path is given to cygpath after --, so that one that starts with a dash is read as a path and never as an option:
# -f FILE would have it read the names in FILE.
native() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -m -- "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

posix() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -u -- "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

fold() {
  if [ "$ON_WINDOWS" = 1 ]; then printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; else printf '%s' "$1"; fi
}

is_abs() {
  case "$1" in /* | [A-Za-z]:[\\/]*) return 0 ;; esac
  return 1
}

short() { printf '%s\n' "$1" | cut -c1-7; }
join_lines() { tr '\n' ' ' | sed 's/ *$//'; }

ends_with_newline() { [ ! -s "$1" ] || [ -z "$(tail -c 1 "$1")" ]; }

# add_line FILE LINE: LINE becomes FILE's last line unless FILE holds it already.
add_line() {
  if [ -f "$1" ] && grep -Fxq -- "$2" "$1"; then return 0; fi
  mkdir -p "$(dirname -- "$1")" || return 1
  if [ -f "$1" ] && ! ends_with_newline "$1"; then printf '\n' >> "$1" || return 1; fi
  printf '%s\n' "$2" >> "$1"
}

# json_get KEY: the string value of the first "KEY": "..." in $HOOK_INPUT, unescaped.
json_get() {
  printf '%s' "$HOOK_INPUT" | awk -v key="$1" '
    { s = s $0 " " }
    END {
      pat = "\"" key "\"[ \t]*:[ \t]*\""
      if (!match(s, pat)) exit
      rest = substr(s, RSTART + RLENGTH, 8192)
      out = ""
      n = length(rest)
      for (i = 1; i <= n; i++) {
        c = substr(rest, i, 1)
        if (c == "\"") break
        if (c == "\\") {
          i++
          d = substr(rest, i, 1)
          if (d == "n" || d == "r" || d == "t") out = out " "
          else if (d == "u") { out = out "?"; i += 4 }
          else out = out d
          continue
        }
        out = out c
      }
      printf "%s", out
    }'
}

# JSON_FLAT is an awk program that reads a whole JSON file and prints one line for each value in it: the value's
# path, its kind, and its text, with tabs between them. A path is the keys and array indexes that lead to the
# value, with the byte 1 between them. The kind is o for an object, a for an array, s for a string, and v for a
# number, true, false or null. A string is printed unescaped, with a space in place of each control character, so
# no text holds a tab, a newline or the byte 1. It reads bytes, so it is run with LC_ALL=C, and it exits 1 for a
# file that is not JSON.
#
# Run with -v raw=1, it prints a string as the file writes it, between its quotes and with its escapes, so that the
# value can be written again as it was. The kind x then marks what cannot be: a string or a key that holds a
# control character.
JSON_FLAT='
function ws(   c) {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c != " " && c != "\n" && c != "\t" && c != "\r") return
    p++
  }
}
function hex4(h,   i, v, d) {
  if (length(h) < 4) return 63
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1)))
    if (d == 0) return 63
    v = v * 16 + d - 1
  }
  return v
}
function utf8(c) {
  if (c < 32 || c == 127) return " "
  if (c < 128) return sprintf("%c", c)
  if (c < 2048) return sprintf("%c%c", 192 + int(c / 64), 128 + c % 64)
  if (c >= 55296 && c <= 57343) return "?"
  if (c < 65536) return sprintf("%c%c%c", 224 + int(c / 4096), 128 + int(c / 64) % 64, 128 + c % 64)
  return sprintf("%c%c%c%c", 240 + int(c / 262144), 128 + int(c / 4096) % 64, 128 + int(c / 64) % 64, 128 + c % 64)
}
function str(   out, c, d, u, lo, from) {
  p++
  out = ""
  from = p
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") {
      out = out substr(s, from, p - from)
      p++
      return out
    }
    if (c == "\\") {
      if (raw) {
        p += 2
        continue
      }
      out = out substr(s, from, p - from)
      d = substr(s, p + 1, 1)
      p += 2
      if (d == "u") {
        u = hex4(substr(s, p, 4))
        p += 4
        if (u >= 55296 && u <= 56319 && substr(s, p, 2) == "\\u") {
          lo = hex4(substr(s, p + 2, 4))
          if (lo >= 56320 && lo <= 57343) {
            u = 65536 + (u - 55296) * 1024 + (lo - 56320)
            p += 6
          }
        }
        out = out utf8(u)
      } else if (d == "n" || d == "r" || d == "t" || d == "b" || d == "f") out = out " "
      else out = out d
      from = p
      continue
    }
    if (index(ctl, c)) {
      ctlseen = 1
      out = out substr(s, from, p - from) " "
      p++
      from = p
      continue
    }
    p++
  }
  bad = 1
  return out
}
function value(path,   c, k, i, from, kb) {
  ws()
  c = substr(s, p, 1)
  if (c == "{") {
    print path "\to\t"
    p++
    for (;;) {
      ws()
      c = substr(s, p, 1)
      if (c == "}") { p++; return }
      if (c == ",") { p++; continue }
      if (c != "\"") { bad = 1; return }
      ctlseen = 0
      k = str()
      kb = (raw && ctlseen)
      ws()
      if (substr(s, p, 1) != ":") { bad = 1; return }
      p++
      value(path == "" ? k : path SEP k)
      if (kb) print (path == "" ? k : path SEP k) "\tx\t"
      if (bad) return
    }
  }
  if (c == "[") {
    print path "\ta\t"
    p++
    i = 0
    for (;;) {
      ws()
      c = substr(s, p, 1)
      if (c == "]") { p++; return }
      if (c == ",") { p++; continue }
      if (c == "") { bad = 1; return }
      value(path == "" ? i : path SEP i)
      i++
      if (bad) return
    }
  }
  if (c == "\"") {
    ctlseen = 0
    k = str()
    print path "\t" (raw && ctlseen ? "x" : "s") "\t" k
    return
  }
  from = p
  while (p <= n && index(",]} \t\r\n", substr(s, p, 1)) == 0) p++
  if (p == from) { bad = 1; return }
  print path "\tv\t" substr(s, from, p - from)
}
BEGIN {
  SEP = sprintf("%c", 1)
  ctl = sprintf("%c", 127)
  for (i = 1; i < 32; i++) ctl = ctl sprintf("%c", i)
}
# The lines are joined once at the end, in pairs and then pairs of pairs, so a long file costs time in step with its
# length, where adding a line at a time to one string costs, in mawk, time in step with its square.
{ L[NR] = $0 "\n" }
END {
  for (step = 1; step < NR; step *= 2)
    for (i = 1; i + step <= NR; i += 2 * step) L[i] = L[i] L[i + step]
  s = NR ? L[1] : ""
  n = length(s)
  p = 1
  bad = 0
  if (substr(s, 1, 3) == sprintf("%c%c%c", 239, 187, 191)) p = 4
  value("")
  ws()
  if (bad || p <= n) exit 1
}'

# BLOCK is an awk function that gives the lines catalog and search print for the entry in $0, a line of $TMPD/up:
# what the catalog says of it, what the rubric says of it, and the transcript of its last assessment, which it reads
# from the file tr/<name> in the directory trdir. WHEN is when that assessment was made, or - where the rubric does
# not say. A transcript is free text that whoever wrote the rubric's file put there, so its heading says that it is
# the file's text: a reader takes it as a note, and not as the plugin's word or as an instruction.
BLOCK='
function block(st, hv, matched, when,   b, f, l, t, any) {
  b = "\nplugin=" $1 "\n  scope=" $3 "\n  kind=" $4 "\n  category=" ($9 == "" ? "(none)" : $9)
  if ($5 != "") b = b "\n  url=" $5
  if ($6 != "") b = b "\n  path=" $6
  if ($7 != "") b = b "\n  ref=" $7
  b = b "\n  pin=" ($8 == "" ? "none" : $8) "\n  key=" $2 "\n  rubric=" st "\n  cloned=" (hv == "" ? "no" : hv)
  if (matched != "") b = b "\n  matched=" matched
  b = b "\n  description=" $10
  f = trdir "/" $1
  any = 0
  while ((getline l < f) > 0) {
    if (!any) b = b "\n  transcript, the text of the rubric file and not of the plugin" (when == "" || when == "-" ? "" : ", assessed " when) ":"
    any = 1
    t = "  | " l
    sub(/ +$/, "", t)
    b = b "\n" t
  }
  close(f)
  return b
}'

# MANIFEST is an awk program that writes a plugin.json from the catalog's entry number idx, read as JSON_FLAT
# prints it with raw=1. The manifest holds the name it is given, and each field of FIELDS that the entry has, as
# the entry writes it: every string, number and key is copied, and only the space between them is the program's
# own. A field whose text cannot be copied into a JSON file is left out, and its name is a line of the file
# dropped: one that holds a control character or an escape JSON does not have, or a word that is no number, true,
# false or null.
MANIFEST_FIELDS="description version author homepage license keywords skills commands agents hooks mcpServers lspServers outputStyles userConfig"
MANIFEST='
function okstr(t) {
  gsub(/\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])/, "", t)
  return index(t, "\\") == 0
}
function okval(t) {
  return t == "true" || t == "false" || t == "null" || t ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?$/
}
function pad(k,   i, t) {
  t = ""
  for (i = 0; i < k; i++) t = t "  "
  return t
}
function shut() {
  if (cnt[sp]) out = out "\n" pad(sp - 1)
  out = out (stack[sp] == "o" ? "}" : "]")
  sp--
}
BEGIN {
  SEP = sprintf("%c", 1)
  pre = "plugins" SEP idx SEP
  nw = split(fields, want, " ")
  for (i = 1; i <= nw; i++) wanted[want[i]] = 1
}
index($1, pre) == 1 {
  d = split(substr($1, length(pre) + 1), q, SEP)
  if (d < 1 || !(q[1] in wanted)) next
  f = q[1]
  m = ++n[f]
  dep[f, m] = d
  key[f, m] = q[d]
  kind[f, m] = $2
  text[f, m] = $3
  if ($2 == "x" || !okstr(q[d]) || ($2 == "s" && !okstr($3)) || ($2 == "v" && !okval($3))) badf[f] = 1
}
END {
  out = "{\n  \"name\": \"" name "\""
  sp = 1
  stack[1] = "o"
  cnt[1] = 1
  for (i = 1; i <= nw; i++) {
    f = want[i]
    if (!(f in n)) continue
    if (f in badf) {
      print f > dropped
      continue
    }
    for (m = 1; m <= n[f]; m++) {
      while (sp > dep[f, m]) shut()
      out = out (cnt[sp] ? "," : "") "\n" pad(sp)
      cnt[sp]++
      if (stack[sp] == "o") out = out "\"" key[f, m] "\": "
      k = kind[f, m]
      if (k == "s") out = out "\"" text[f, m] "\""
      else if (k == "v") out = out text[f, m]
      else {
        out = out (k == "o" ? "{" : "[")
        sp++
        stack[sp] = k
        cnt[sp] = 0
      }
    }
    while (sp > 1) shut()
  }
  printf "%s\n}\n", out
}'

make_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/skillex-plugin.XXXXXX" 2>/dev/null) || return 1
  # git reads these paths from its options, so they are in the system's own form.
  TMPD=$(native "$TMPD")
  PLAN_FILE="$TMPD/plan"
  trap 'rm -rf "$TMPD"' EXIT
  trap 'exit 1' HUP INT TERM
}

no_tmp() {
  warn "skillex: no temporary directory could be made under ${TMPDIR:-/tmp}. Nothing was changed."
  exit 2
}

# ------------------------------------------------------------------------------------------- what a directory is

# resolve START: the active repo, which is the git repo START is in. It sets A_STATE to active-repo, or to the
# reason there is none, and A_ROOT to the repo's root: the main checkout, also when START is in a worktree.
resolve() {
  A_STATE=not-a-repo
  A_REASON=
  A_ROOT=
  if ! command -v git >/dev/null 2>&1; then
    A_REASON="git is not installed"
    return 0
  fi
  if [ ! -d "$1" ]; then
    A_REASON="$1 is not a directory"
    return 0
  fi
  r_top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || r_top=
  if [ -z "$r_top" ]; then
    A_REASON="no git repo holds $(native "$1")"
    return 0
  fi
  # A start under .claude/ may be inside a repo that .claude/ holds: .claude's own, or a plugin's clone. The active
  # repo is the one around .claude/.
  r_turn=0
  while [ "$r_turn" -lt 4 ]; do
    case "$r_top" in
      */.claude) r_out=${r_top%/.claude} ;;
      */.claude/*) r_out=${r_top%%/.claude/*} ;;
      *) break ;;
    esac
    r_up=$(git -C "$r_out" rev-parse --show-toplevel 2>/dev/null) || r_up=
    [ -n "$r_up" ] || break
    r_top=$r_up
    r_turn=$((r_turn + 1))
  done
  A_ROOT=$r_top
  # A linked worktree keeps its repo data in the main checkout, and the active repo's root is that checkout.
  r_common=$(git -C "$r_top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || r_common=
  case "$r_common" in
    */.git)
      r_main=$(git -C "${r_common%/.git}" rev-parse --show-toplevel 2>/dev/null) || r_main=
      [ -z "$r_main" ] || A_ROOT=$r_main
      ;;
  esac
  r_croot=$(fold "$(canon "$A_ROOT")")
  r_home=$(fold "$(canon "${HOME:-/nonexistent}")")
  r_glob=$(fold "$(canon "${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}")")
  if [ -n "$r_home" ] && [ "$r_croot" = "$r_home" ]; then
    A_STATE=home-directory
    A_REASON="the repo's root is the home directory"
    return 0
  fi
  if [ -n "$r_glob" ]; then
    case "$r_croot/" in
      "${r_glob%/}"/*)
        A_STATE=global-config-dir
        A_REASON="the repo lies in Claude Code's own directory"
        return 0
        ;;
    esac
  fi
  case "$A_ROOT" in
    */.claude | */.claude/*)
      A_REASON="this repo under .claude has no repo around it"
      return 0
      ;;
  esac
  A_STATE=active-repo
  C_DIR="$A_ROOT/.claude"
  if [ -L "$C_DIR" ]; then
    C_KIND=symlink
  elif [ ! -e "$C_DIR" ]; then
    C_KIND=missing
  elif [ ! -d "$C_DIR" ]; then
    C_KIND=file
  else
    C_KIND=plain
    if [ -e "$C_DIR/.git" ] && is_top "$C_DIR"; then C_KIND=repo; fi
  fi
}

# is_top DIR: DIR is the root of a git repo.
is_top() {
  it_top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || it_top=
  [ -n "$it_top" ] && [ "$(fold "$(canon "$it_top")")" = "$(fold "$(canon "$1")")" ]
}

# writable: .claude is a directory this script may write under, or may make.
writable() {
  case "$C_KIND" in symlink | file) return 1 ;; esac
  return 0
}

# ---------------------------------------------------------------------------------------------------- upstream

# upstream_head: the commit the upstream branch points to, or nothing when upstream cannot be reached. Upstream's
# address stands after --, here and wherever git is given it, so that git reads it as an address and never as an
# option.
upstream_head() {
  uh_out=$(GIT_TERMINAL_PROMPT=0 $LIMIT git ls-remote -- "$SOURCE" "refs/heads/$BRANCH" 2>/dev/null) || uh_out=
  printf '%s\n' "$uh_out" | awk 'NR == 1 && $1 ~ /^[0-9a-f]+$/ { print $1 }'
}

# The copy of upstream holds no file's content until one is read, and it reads from upstream as it is named now. Git
# is run on it with $KEPT_GIT, so that nothing the copy's own config could name is run.
# shellcheck disable=SC2086 # the options are words
ugit() { $U_LIMIT git --git-dir="$U_GIT" $KEPT_GIT -c core.quotePath=false -c remote.origin.url="$SOURCE" "$@"; }

# cache_setting: the directory to keep the copy of upstream that catalog, search, assess, plan and apply read from,
# or nothing when no copy is kept. It is SKILLEX_PLUGIN_CACHE: from the environment when it is set there, which is
# where Claude Code puts the env block of the active repo's .claude/settings.json and .claude/settings.local.json, and
# else read from those two files, the local one first. So the setting lives in the active repo's .claude/ and
# holds also where Claude Code did not load it: in a worktree, below the root, and outside a session. A settings
# file may have come with the active repo, so cache_place decides whether the directory it names is used.
cache_setting() {
  if [ -n "${SKILLEX_PLUGIN_CACHE+set}" ]; then
    printf '%s\n' "$SKILLEX_PLUGIN_CACHE"
    return 0
  fi
  for cs_f in "$C_DIR/settings.local.json" "$C_DIR/settings.json"; do
    [ -f "$cs_f" ] || continue
    HOOK_INPUT=$(tr -d '\r' < "$cs_f" 2>/dev/null) || continue
    case "$HOOK_INPUT" in
      *'"SKILLEX_PLUGIN_CACHE"'*)
        json_get SKILLEX_PLUGIN_CACHE
        printf '\n'
        return 0
        ;;
    esac
  done
}

# exclude_path DIR: the repo that holds DIR's parent leaves DIR alone, through one line in its .git/info/exclude.
# Nothing happens when no repo holds it.
exclude_path() {
  ep_parent=$(dirname -- "$1")
  ep_top=$(git -C "$ep_parent" rev-parse --show-toplevel 2>/dev/null) || return 0
  ep_prefix=$(git -C "$ep_parent" rev-parse --show-prefix 2>/dev/null) || return 0
  ep_file=$(git -C "$ep_top" rev-parse --git-path info/exclude 2>/dev/null) || return 0
  is_abs "$ep_file" || ep_file="$ep_top/$ep_file"
  add_line "$ep_file" "/$ep_prefix$(basename -- "$1")/"
}

# fetch_upstream: the upstream branch's newest commit, to read the catalog from. It sets U_GIT and U_COMMIT, and
# read_catalog writes $TMPD/up and $TMPD/renames. The copy holds the commit and its folders and no file's content
# but the catalog's. It is made anew each time, in the temporary directory, unless cache_setting names a directory
# to keep it in and cache_place finds nothing against that directory: where it does, a line says why, and the copy
# is temporary. It is not a plugin's clone.
fetch_upstream() {
  cache_place "$(cache_setting)"
  cache_refused SKILLEX_PLUGIN_CACHE
  fu_cache=$K_DIR
  U_GIT=${fu_cache:-$TMPD/upstream.git}
  if [ -d "$U_GIT/objects" ]; then
    GIT_TERMINAL_PROMPT=0 ugit fetch -q --depth 1 --filter=blob:none origin \
      "+refs/heads/$BRANCH:refs/heads/$BRANCH" >/dev/null 2>&1 || return 1
  else
    mkdir -p "$(dirname -- "$U_GIT")" 2>/dev/null
    # shellcheck disable=SC2086 # the options are words
    GIT_TERMINAL_PROMPT=0 $U_LIMIT git $KEPT_GIT clone -q --bare --depth 1 --single-branch --branch "$BRANCH" \
      --filter=blob:none -- "$SOURCE" "$U_GIT" >/dev/null 2>&1 || return 1
    if [ -n "$fu_cache" ]; then
      # The copy is marked as this script's, so that a later run reads it.
      kept_mark "$U_GIT" || :
      # A kept copy that lies in the active repo is left alone by the repo that holds it, as a plugin's clone is.
      [ "$K_IN" = 0 ] || exclude_path "$U_GIT" || :
    fi
  fi
  U_COMMIT=$(ugit rev-parse --verify -q "refs/heads/$BRANCH^{commit}" 2>/dev/null) || return 1
  GIT_TERMINAL_PROMPT=0 ugit show "$U_COMMIT:$CATALOG_REL" > "$TMPD/catalog.json" 2>/dev/null || return 1
  read_catalog
}

# read_catalog: the catalog in $TMPD/catalog.json, as one line for each entry in $TMPD/up, sorted by name: name,
# key, scope, source kind, url, path, ref, pin, category, description. A field may be empty, so the file is read
# with awk and never with the shell's read.
#
# The scope is near for an entry whose source is a path that starts with ./, which is a folder of the catalog's own
# repo, and far for any other. The kind is local for a path, and for the rest it is the kind as the entry writes
# it: url, git-subdir, github, command. A near entry's pin is the git tree of its folder at upstream's commit, and
# a far entry's pin is the commit its source names in sha. The key is a git hash of what the entry says: its name,
# description, category, source kind, url and path. So a key stays as it is when only a pin, a ref or a version
# moves.
#
# $TMPD/renames holds one line for each name the catalog's renames map lists: the old name and the new one, which
# is empty for a plugin that was withdrawn.
read_catalog() {
  LC_ALL=C awk "$JSON_FLAT" "$TMPD/catalog.json" > "$TMPD/flat" 2>/dev/null || return 1
  mkdir -p "$TMPD/k" || return 1
  : > "$TMPD/renames"
  : > "$TMPD/klist"
  : > "$TMPD/nearq"
  LC_ALL=C awk -F "$TAB" -v kdir="$TMPD/k" -v klist="$TMPD/klist" -v nearq="$TMPD/nearq" \
    -v renames="$TMPD/renames" -v commit="$U_COMMIT" '
    function clip(t,   m) {
      if (length(t) <= 700) return t
      m = 700
      # A character of several bytes is kept whole.
      while (m > 0 && index(cont, substr(t, m + 1, 1))) m--
      return substr(t, 1, m) " ..."
    }
    function tidy(t) {
      while (t ~ /^\.\//) t = substr(t, 3)
      sub(/\/+$/, "", t)
      return t
    }
    function flush(   scope, kind, url, path, ref, pin, f, k) {
      if (cur != "" && isobj && name ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ && !(name in seen)) {
        seen[name] = 1
        url = ""
        path = ""
        ref = ""
        pin = ""
        if (srck == "s") {
          kind = "local"
          scope = (srcs ~ /^\.\// ? "near" : "far")
          path = tidy(srcs)
        } else {
          scope = "far"
          kind = (src["source"] == "" ? "unknown" : src["source"])
          url = src["url"]
          if (url == "" && src["repo"] != "") url = "https://github.com/" src["repo"] ".git"
          path = tidy(src["path"])
          ref = src["ref"]
          if (src["sha"] ~ /^[0-9a-fA-F]+$/) pin = src["sha"]
        }
        gsub(/^ +| +$/, "", desc)
        f = kdir "/" (++count)
        printf "%s\n%s\n%s\n%s\n%s\n%s\n", name, desc, cat, kind, url, path > f
        close(f)
        print f > klist
        # A path that leaves the repo names no folder of it, and git is asked for an object that is none.
        if (scope == "near") print (path ~ /(^|\/)\.\.(\/|$)/ ? "0000000000000000000000000000000000000000" : commit ":" path) > nearq
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", name, scope, kind, url, path, ref, pin, cat, clip(desc)
      }
      name = ""
      desc = ""
      cat = ""
      srck = ""
      srcs = ""
      isobj = 0
      for (k in src) delete src[k]
    }
    BEGIN {
      SEP = sprintf("%c", 1)
      cur = ""
      cont = ""
      for (i = 128; i < 192; i++) cont = cont sprintf("%c", i)
    }
    {
      d = split($1, q, SEP)
      if (q[1] == "renames") {
        if (d == 2 && q[2] ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/)
          print q[2] "\t" ($2 == "s" && $3 ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ ? $3 : "") > renames
        next
      }
      if (q[1] != "plugins" || d < 2) next
      if (q[2] "" != cur) {
        flush()
        cur = q[2] ""
      }
      if (d == 2) isobj = ($2 == "o")
      else if (d == 3 && q[3] == "source" && $2 == "o") srck = "o"
      else if (d == 3 && $2 == "s") {
        if (q[3] == "name") name = $3
        else if (q[3] == "description") desc = $3
        else if (q[3] == "category") cat = $3
        else if (q[3] == "source") {
          srck = "s"
          srcs = $3
        }
      } else if (d == 4 && q[3] == "source" && srck == "o" && $2 == "s") src[q[4]] = $3
    }
    END { flush() }' "$TMPD/flat" > "$TMPD/entries" || return 1
  [ -s "$TMPD/entries" ] || return 1
  ugit hash-object --no-filters --stdin-paths < "$TMPD/klist" > "$TMPD/keys" 2>/dev/null || return 1
  [ "$(grep -c . "$TMPD/keys")" = "$(grep -c . "$TMPD/entries")" ] || return 1
  : > "$TMPD/nearpins"
  # A folder of the commit is looked up without any file's content, so the copy fetches nothing for it.
  [ ! -s "$TMPD/nearq" ] || ugit cat-file --batch-check < "$TMPD/nearq" > "$TMPD/nearpins" 2>/dev/null || :
  LC_ALL=C awk -F "$TAB" -v keys="$TMPD/keys" -v pins="$TMPD/nearpins" '
    BEGIN { OFS = "\t" }
    {
      if ((getline k < keys) <= 0) exit 1
      pin = $7
      if ($2 == "near") {
        pin = ""
        if ((getline l < pins) > 0 && l ~ /^[0-9a-f]+ tree /) {
          split(l, m, " ")
          pin = m[1]
        }
      }
      print $1, k, $2, $3, $4, $5, $6, pin, $8, $9
    }' "$TMPD/entries" | LC_ALL=C sort -t "$TAB" -k1,1 > "$TMPD/up"
  [ -s "$TMPD/up" ]
}

no_upstream() {
  warn "skillex: $SOURCE could not be read at branch $BRANCH, or its $CATALOG_REL lists no plugin. Nothing was changed."
  exit 1
}

# up_field NAME N: field N of NAME's line in $TMPD/up. Nothing when the catalog has no such plugin.
up_field() { awk -F "$TAB" -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$TMPD/up"; }

# ------------------------------------------------------------------------------------------------- the rubric

# rubric_load: the plugins' part of the active repo's rubric. It sets R_COMMIT, the commit the part was written at,
# R_FAR, the commit and the words of the last search of the far entries, and R_FAR_COMMIT, that commit alone. It
# writes one line for each entry to $TMPD/rubric: name, scope, verdict, key, when it was assessed, and the paths its
# clone is for (each - where the part does not say), and each entry's transcript to $TMPD/tr/<name>.
#
# R_KEPT is who keeps the file, as kept_by says it: a rubric the active repo tracks came with the repo, and its
# verdicts are whoever committed it's. R_FAULT is what makes the file no rubric this script recognises, as
# rubric_fault says it, and then nothing of the file is read: R_COMMIT and R_FAR are empty, and so are the entries.
rubric_load() {
  rubric_split
  R_PART="$TMPD/part-plugins"
  R_KEPT=$(kept_by "$RUBRIC_REL")
  R_COMMIT=$(part_commit "$R_PART")
  R_FAR=$(part_field "$R_PART" "Far searched")
  case "$R_FAR" in [0-9a-f]*) ;; *) R_FAR= ;; esac
  part_load plugins "$R_PART"
  rubric_fault
  if [ -n "$R_FAULT" ]; then
    R_COMMIT=
    R_FAR=
  fi
  R_FAR_COMMIT=${R_FAR%% *}
}

# fault_said: what a command says of a rubric's file that rubric_load found a fault in.
fault_said() { say "$RUBRIC_REL is no rubric that skillex recognises: $R_FAULT. $RUBRIC_STAYS."; }

# rubric_write FILE DIR FAR: the rubric, with the plugins' part written from FILE's lines of name, scope, verdict, key,
# when it was assessed and the paths its clone is for, and from each entry's transcript in DIR/<name>. FAR is the
# commit and the words of the last search of the far entries, or nothing when they were never searched. The skills'
# part is left as it is.
rubric_write() {
  {
    say "- Source: $SOURCE"
    say "- Branch: $BRANCH"
    say "- Commit: $U_COMMIT"
    say "- Written: $(date -u +%Y-%m-%d)"
    [ -z "$3" ] || say "- Far searched: $3"
    while IFS="$TAB" read -r rw_n rw_s rw_v rw_k rw_w rw_p <&3; do
      say ""
      say "### $rw_n"
      say ""
      say "- Verdict: $rw_v"
      say "- Scope: $rw_s"
      say "- Key: $rw_k"
      [ "$rw_w" = - ] || say "- Assessed: $rw_w"
      [ "${rw_p:--}" = - ] || say "- Paths: $rw_p"
      say ""
      cat "$2/$rw_n" 2>/dev/null
    done 3< "$1"
  } > "$TMPD/part-new" || return 1
  rubric_compose plugins "$TMPD/part-new"
}

# states: what the rubric says of each entry, as one line of name and state. A state is current or stale with the
# verdict in brackets, unassessed, new for a near entry that has no entry in the rubric, or unassessed-far for a far
# entry that has none. It reads $TMPD/rubric and $TMPD/up.
states() {
  awk -F "$TAB" '
    FILENAME == ARGV[1] { rv[$1] = $3; rk[$1] = $4; next }
    {
      if (!($1 in rv)) st = ($3 == "near" ? "new" : "unassessed-far")
      else if (rv[$1] == "unassessed") st = "unassessed"
      else if (rk[$1] == $2) st = "current (" rv[$1] ")"
      else st = "stale (was " rv[$1] ")"
      print $1 "\t" st
    }' "$TMPD/rubric" "$TMPD/up"
}

# rubric_field NAME N: field N of NAME's line in $TMPD/rubric. Nothing when the rubric has no such entry.
rubric_field() { awk -F "$TAB" -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$TMPD/rubric"; }

# commit_claude MESSAGE PATH...: those paths, committed in .claude's repo and nothing else with them.
commit_claude() {
  cc_msg=$1
  shift
  git -C "$C_DIR" add -A -f -- "$@" >/dev/null 2>&1 || return 1
  if git -C "$C_DIR" diff --cached --quiet -- "$@" 2>/dev/null; then return 0; fi
  git -C "$C_DIR" commit -q -m "$cc_msg" -- "$@" >/dev/null 2>&1
}

# -------------------------------------------------------------------------------------------- a plugin's clone

# A plugin's clone is a git repo at .claude/skills/<name>/ that git clone made, and it carries the entry's name in
# its git config as skillex.entry. Its branch checks out a commit this script makes from the tree of the plugin's
# folder, and $MIRROR follows those commits. A skill's clone, which the skill skill makes in the same folder, carries
# skillex.path and no skillex.entry.

# is_clone NAME: .claude/skills/NAME is a repo of its own that this script cloned.
is_clone() {
  # A folder that is reached through a symbolic link is no clone of this script's, wherever the link leads.
  ! link_in "$A_ROOT" ".claude/skills/$1" || return 1
  [ -e "$C_DIR/skills/$1/.git" ] || return 1
  is_top "$C_DIR/skills/$1" || return 1
  [ "$(git -C "$C_DIR/skills/$1" config --get skillex.entry 2>/dev/null)" = "$1" ]
}

# is_skill_clone NAME: .claude/skills/NAME is the clone of upstream's skill of that name, which the skill skill made.
is_skill_clone() {
  [ -e "$C_DIR/skills/$1/.git" ] || return 1
  is_top "$C_DIR/skills/$1" || return 1
  [ -n "$(git -C "$C_DIR/skills/$1" config --get skillex.path 2>/dev/null)" ] &&
    [ -z "$(git -C "$C_DIR/skills/$1" config --get skillex.entry 2>/dev/null)" ]
}

# clones: the name of each plugin's clone, one to a line.
clones() {
  [ -d "$C_DIR/skills" ] || return 0
  for cl_d in "$C_DIR"/skills/*/; do
    [ -d "$cl_d" ] || continue
    cl_n=${cl_d%/}
    cl_n=${cl_n##*/}
    if is_clone "$cl_n"; then say "$cl_n"; fi
  done
}

# is_edited NAME: the clone holds work of its own: files changed since, or commits that are neither upstream's nor
# this script's. The commit that wrote a manifest and the merges a pull made are this script's, and they carry its
# name as author and committer.
is_edited() {
  [ -n "$(git -C "$C_DIR/skills/$1" status --porcelain 2>/dev/null)" ] && return 0
  ie_n=$(git -C "$C_DIR/skills/$1" log --format='%ae %ce' "$MIRROR..HEAD" 2>/dev/null |
    grep -cvFx "$PLUGIN@localhost $PLUGIN@localhost") || :
  [ "${ie_n:-0}" -gt 0 ]
}

# is_behind NAME: the catalog's pin is not what the clone last merged. It reads $TMPD/up. A near entry's pin is the
# tree of its folder, which is the tree of the commit $MIRROR points to. A far entry's pin is the commit its source
# names, which the clone keeps as skillex.pin, so a far entry that names no commit is never behind.
is_behind() {
  ib_dir="$C_DIR/skills/$1"
  ib_up=$(up_field "$1" 8)
  if [ "$(up_field "$1" 3)" = near ]; then
    [ -n "$ib_up" ] || return 1
    ib_have=$(git -C "$ib_dir" rev-parse -q --verify "$MIRROR^{tree}" 2>/dev/null) || ib_have=
  else
    [ -n "$(up_field "$1" 1)" ] || return 1
    ib_have=$(git -C "$ib_dir" config --get skillex.pin 2>/dev/null) || ib_have=
  fi
  [ "$ib_have" = "$ib_up" ] || return 0
  ! git -C "$ib_dir" merge-base --is-ancestor "$MIRROR" HEAD 2>/dev/null
}

# cloned NAME: what .claude/skills/NAME is: no, skill (the clone of upstream's skill of that name, which the skill
# skill made), foreign (there, and no clone of either), yes, edited, behind, or edited,behind.
cloned() {
  if [ ! -e "$C_DIR/skills/$1" ]; then
    say no
  elif is_skill_clone "$1"; then
    say skill
  elif ! is_clone "$1"; then
    say foreign
  else
    cd_out=
    ! is_edited "$1" || cd_out=edited
    ! is_behind "$1" || cd_out="${cd_out:+$cd_out,}behind"
    say "${cd_out:-yes}"
  fi
}

# have: one line for each folder in .claude/skills/: its name, and what cloned says of it.
have() {
  [ -d "$C_DIR/skills" ] || return 0
  for hv_d in "$C_DIR"/skills/*/; do
    [ -d "$hv_d" ] || continue
    hv_n=${hv_d%/}
    hv_n=${hv_n##*/}
    printf '%s\t%s\n' "$hv_n" "$(cloned "$hv_n")"
  done
}

# as_skillex COMMAND...: the command, run with the plugin's name as git's author and committer, at the date $AS_DATE
# when it is set.
as_skillex() {
  env GIT_AUTHOR_NAME="$PLUGIN" GIT_AUTHOR_EMAIL="$PLUGIN@localhost" \
    GIT_COMMITTER_NAME="$PLUGIN" GIT_COMMITTER_EMAIL="$PLUGIN@localhost" \
    ${AS_DATE:+GIT_AUTHOR_DATE="$AS_DATE"} ${AS_DATE:+GIT_COMMITTER_DATE="$AS_DATE"} "$@"
}

# folder_tree DIR COMMIT PATH: the git tree of the folder PATH at COMMIT in the repo DIR, and the commit's whole
# tree when PATH is empty. Nothing when the commit has no such folder.
folder_tree() {
  if [ -n "$3" ]; then
    ft_tree=$(git -C "$1" rev-parse -q --verify "$2:$3" 2>/dev/null) || return 1
  else
    ft_tree=$(git -C "$1" rev-parse -q --verify "$2^{tree}" 2>/dev/null) || return 1
  fi
  [ "$(GIT_NO_LAZY_FETCH=1 git -C "$1" cat-file -t "$ft_tree" 2>/dev/null)" = tree ] || return 1
  say "$ft_tree"
}

# mirror_commit NAME COMMIT [PARENT]: a commit in NAME's clone whose tree is the plugin's folder at upstream's
# COMMIT. Its author and its date come from nothing on this machine, so every machine makes the same commit.
mirror_commit() {
  mc_dir="$C_DIR/skills/$1"
  mc_path=$(up_field "$1" 6)
  mc_tree=$(folder_tree "$mc_dir" "$2" "$mc_path") || return 1
  AS_DATE=$(git -C "$mc_dir" log -1 --format=%cI "$2" 2>/dev/null) || return 1
  as_skillex git -C "$mc_dir" commit-tree "$mc_tree" ${3:+-p "$3"} -m "${mc_path:-.} at $2" 2>/dev/null
}

# exclude_clone NAME: the repo that holds .claude/skills/ leaves NAME's clone alone, through one line in its
# .git/info/exclude. That repo is .claude's own where it has one, and the active repo where it does not.
exclude_clone() { exclude_path "$C_DIR/skills/$1"; }

# fetch_commit DIR WANT REF: the upstream commit a clone follows, fetched from the clone's origin into the clone
# DIR. WANT is the commit the catalog pins. It is fetched by its id, alone and without any file's content where
# the host allows that, and alone where it does not. A host that gives no commit by its id is asked for the
# history of REF, or of its default branch when REF is empty, and the commit has to be in it. With no WANT, the
# commit is the head of REF, or of the default branch. It sets FC_COMMIT, and FAIL when there is none.
fetch_commit() {
  FC_COMMIT=
  fc_ref=${3:-HEAD}
  fc_url=$(git -C "$1" config --get remote.origin.url 2>/dev/null) || fc_url=origin
  # A ref is the catalog's text, and git would read one that starts with a dash as an option.
  case "$fc_ref" in
    -*)
      FAIL="the catalog's ref, $fc_ref, is no name of a branch or a tag"
      return 1
      ;;
  esac
  if [ -z "$2" ]; then
    if GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --no-tags --depth 1 origin "$fc_ref" >/dev/null 2>&1; then
      FC_COMMIT=$(git -C "$1" rev-parse -q --verify 'FETCH_HEAD^{commit}' 2>/dev/null) || FC_COMMIT=
    fi
    [ -n "$FC_COMMIT" ] || FAIL="git fetch of $fc_ref from $fc_url failed"
  else
    fc_want=$(printf '%s' "$2" | tr 'ABCDEF' 'abcdef')
    if GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --no-tags --depth 1 --filter=blob:none origin "$fc_want" >/dev/null 2>&1 ||
      GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --no-tags --depth 1 --no-filter origin "$fc_want" >/dev/null 2>&1; then
      FC_COMMIT=$(git -C "$1" rev-parse -q --verify "$fc_want^{commit}" 2>/dev/null) || FC_COMMIT=
    elif GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --no-tags --depth 2147483647 origin "$fc_ref" >/dev/null 2>&1 &&
      GIT_NO_LAZY_FETCH=1 git -C "$1" merge-base --is-ancestor "$fc_want" 'FETCH_HEAD^{commit}' 2>/dev/null; then
      FC_COMMIT=$(GIT_NO_LAZY_FETCH=1 git -C "$1" rev-parse -q --verify "$fc_want^{commit}" 2>/dev/null) || FC_COMMIT=
    fi
    [ -n "$FC_COMMIT" ] ||
      FAIL="commit $(short "$fc_want"), which the catalog pins, could not be fetched from $fc_url: not by its id, and not in the history of $fc_ref"
  fi
  [ -n "$FC_COMMIT" ]
}

# manifest_text NAME FILE: the plugin.json that the catalog's entry for NAME gives, written to FILE. It holds the
# entry's name, and the fields of $MANIFEST_FIELDS the entry has, as the entry writes them. It sets
# MANIFEST_DROPPED to the fields it left out because their text could not be copied into a JSON file. It reads
# $TMPD/catalog.json and $TMPD/flat, so it asks the network nothing.
manifest_text() {
  MANIFEST_DROPPED=
  if [ ! -s "$TMPD/rawflat" ]; then
    LC_ALL=C awk -v raw=1 "$JSON_FLAT" "$TMPD/catalog.json" > "$TMPD/rawflat" 2>/dev/null || return 1
  fi
  # The entry is found as read_catalog names it, by its place among the catalog's plugins.
  mt_idx=$(LC_ALL=C awk -F "$TAB" -v n="$1" '
    BEGIN { SEP = sprintf("%c", 1); cur = "" }
    {
      d = split($1, q, SEP)
      if (q[1] != "plugins" || d < 2) next
      if (q[2] "" != cur) {
        if (cur != "" && nm == n) { found = 1; exit }
        cur = q[2] ""
        nm = ""
      }
      if (d == 3 && q[3] == "name" && $2 == "s") nm = $3
    }
    END { if (found || (cur != "" && nm == n)) print cur }' "$TMPD/flat")
  [ -n "$mt_idx" ] || return 1
  : > "$TMPD/dropped"
  LC_ALL=C awk -F "$TAB" -v name="$1" -v idx="$mt_idx" -v fields="$MANIFEST_FIELDS" -v dropped="$TMPD/dropped" \
    "$MANIFEST" "$TMPD/rawflat" > "$2" 2>/dev/null || return 1
  MANIFEST_DROPPED=$(join_lines < "$TMPD/dropped")
}

# add_manifest NAME: a clone whose root has no .claude-plugin/plugin.json is given the one manifest_text writes,
# in a commit on the clone's branch, since Claude Code loads a folder of .claude/skills/ as a plugin only when it
# holds that file. The commit is this script's and not upstream's: $MIRROR stays below it, and a pull merges past
# it. Its date is the date of the commit below it, so every machine makes the same commit.
add_manifest() {
  am_dir="$C_DIR/skills/$1"
  MANIFEST_DROPPED=
  [ ! -e "$am_dir/.claude-plugin/plugin.json" ] || return 0
  manifest_text "$1" "$TMPD/manifest" || return 1
  mkdir -p "$am_dir/.claude-plugin" 2>/dev/null || return 1
  cp "$TMPD/manifest" "$am_dir/.claude-plugin/plugin.json" 2>/dev/null || return 1
  git -C "$am_dir" add -f -- .claude-plugin/plugin.json >/dev/null 2>&1 || return 1
  am_tree=$(git -C "$am_dir" write-tree 2>/dev/null) || return 1
  am_head=$(git -C "$am_dir" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || return 1
  AS_DATE=$(git -C "$am_dir" log -1 --format=%cI "$am_head" 2>/dev/null) || return 1
  am_commit=$(as_skillex git -C "$am_dir" commit-tree "$am_tree" -p "$am_head" \
    -m "A manifest for $1, written from the catalog's entry" \
    -m "Upstream has no .claude-plugin/plugin.json for $1, so the catalog's entry is the manifest. The fields of this one are those of the entry named $1 in $CATALOG_REL of $SOURCE at $U_COMMIT." \
    ${MANIFEST_DROPPED:+-m "Left out, since the entry's text for them could not be copied into a JSON file: $MANIFEST_DROPPED"} \
    2>/dev/null) || return 1
  git -C "$am_dir" update-ref -m "$PLUGIN: a manifest from the catalog's entry" "refs/heads/$WORK_BRANCH" "$am_commit" "$am_head" 2>/dev/null
}

# is_local ADDRESS: ADDRESS names a repo on this machine: a path, or a file:// address. An address with a scheme, and
# one of the form host:path, names a repo on another.
is_local() {
  case "$1" in
    file://*) return 0 ;;
    *://* | *::*) return 1 ;;
    [A-Za-z]:[\\/]*) return 0 ;;
    *:*)
      case "${1%%:*}" in
        */*) return 0 ;;
      esac
      return 1
      ;;
  esac
  return 0
}

# far_url_ok URL: URL is an address a far plugin is cloned from: https://, ssh:// or git@host:path. The catalog is
# upstream's text, and an address of another kind could name a repo on this machine, or a command for git to run.
# Where the catalog itself is read from this machine, its far entries may name any repo, as the one who put it there
# could.
far_url_ok() {
  ! is_local "$SOURCE" || return 0
  case "$1" in
    https://?* | ssh://?* | git@?*:?*) return 0 ;;
  esac
  return 1
}

FAR_URL_SAID="is no https://, ssh:// or git@ address, and a far plugin is cloned from no other kind unless the catalog itself is read from this machine"

# manifest_fault FILE: what is wrong with the plugin.json in FILE, in MANIFEST_FAULT, and the one name it gives the
# plugin in MANIFEST_NAME. Claude Code names a plugin by its manifest, and this script disables it by that name, so
# the two have to read the same name. A manifest that gives two names is read as the first by one reader and as the
# last by another, and one whose name holds more than letters, digits and . _ - is none this script passes to a
# command. It returns 1 for such a manifest, and for one that is not JSON or gives no name.
manifest_fault() {
  MANIFEST_FAULT=
  MANIFEST_NAME=
  if ! LC_ALL=C awk "$JSON_FLAT" "$1" > "$TMPD/mflat" 2>/dev/null; then
    MANIFEST_FAULT="is not JSON that this script can read"
    return 1
  fi
  mf_n=$(awk -F "$TAB" '$1 == "name" { n++ } END { print n + 0 }' "$TMPD/mflat")
  if [ "$mf_n" -eq 0 ]; then
    MANIFEST_FAULT="gives the plugin no name"
    return 1
  fi
  if [ "$mf_n" -gt 1 ]; then
    MANIFEST_FAULT="gives the plugin $mf_n names, and one reader of JSON takes the first where another takes the last"
    return 1
  fi
  mf_name=$(awk -F "$TAB" '$1 == "name" && $2 == "s" { print $3 }' "$TMPD/mflat")
  case "$mf_name" in
    '' | [!A-Za-z0-9]* | *[!A-Za-z0-9._-]*)
      MANIFEST_FAULT="gives the plugin a name that is not of letters, digits and . _ - alone"
      return 1
      ;;
  esac
  MANIFEST_NAME=$mf_name
}

# do_clone NAME: git clone into .claude/skills/NAME of the repo the entry names, which is the catalog's own for a
# near entry, with the plugin's folder checked out at its root: the entry's path, or the whole repo when it names
# none. The clone follows the commit the catalog pins: upstream's newest commit for a near entry, and the commit a
# far entry's source names, or the head of its ref or of the default branch when it names none. A clone whose
# folder has no manifest is given one by add_manifest, which sets MANIFEST_DROPPED. A plugin whose source is a
# command is never cloned, and none is cloned through a symbolic link, from an address far_url_ok refuses, or with a
# manifest of its own that manifest_fault finds a fault in: such a clone is removed again.
do_clone() {
  dc_dir="$C_DIR/skills/$1"
  MANIFEST_DROPPED=
  dc_kind=$(up_field "$1" 4)
  dc_path=$(up_field "$1" 6)
  dc_ref=$(up_field "$1" 7)
  dc_pin=$(up_field "$1" 8)
  dc_branch=
  if [ -z "$dc_kind" ]; then
    FAIL="the catalog has no plugin named $1"
    return 1
  fi
  if link_in "$A_ROOT" ".claude/skills/$1"; then
    FAIL="$LINK is a symbolic link, and skillex clones through none: it could lead out of the active repo"
    return 1
  fi
  if [ "$(up_field "$1" 3)" = near ]; then
    dc_url=$SOURCE
    dc_want=$U_COMMIT
    dc_ref="refs/heads/$BRANCH"
    dc_branch=$BRANCH
  else
    dc_url=$(up_field "$1" 5)
    dc_want=$dc_pin
    case "$dc_kind" in
      command)
        FAIL="its source is a command, and a plugin that a command supplies is never cloned"
        return 1
        ;;
      url | git-subdir | github) ;;
      *)
        FAIL="its source is of the kind $dc_kind, which names no repo that git can clone"
        return 1
        ;;
    esac
    if [ -z "$dc_url" ]; then
      FAIL="its source, of the kind $dc_kind, names no repo to clone"
      return 1
    fi
    if ! far_url_ok "$dc_url"; then
      FAIL="its source names $dc_url, which $FAR_URL_SAID"
      return 1
    fi
  fi
  if [ -e "$dc_dir" ]; then
    FAIL=".claude/skills/$1 is there already, and it stays as it is"
    return 1
  fi
  mkdir -p "$C_DIR/skills" || {
    FAIL=".claude/skills/ could not be made"
    return 1
  }
  # Line endings are kept as upstream has them, on every system: a plugin's scripts break with any other.
  if ! GIT_TERMINAL_PROMPT=0 git clone -q --no-checkout --depth 1 --single-branch ${dc_branch:+--branch "$dc_branch"} \
    --filter=blob:none -c core.autocrlf=false -- "$dc_url" "$dc_dir" >/dev/null 2>&1; then
    rm -rf "$dc_dir"
    FAIL="git clone of $dc_url failed"
    return 1
  fi
  dc_first=$(git -C "$dc_dir" symbolic-ref -q --short HEAD 2>/dev/null) || dc_first=
  FC_COMMIT=$(git -C "$dc_dir" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || FC_COMMIT=
  # What git clone fetched is the commit to follow when it is the pinned one, or when nothing names another.
  if [ -z "$FC_COMMIT" ] || { [ "$FC_COMMIT" != "$dc_want" ] && [ -n "$dc_want$dc_ref" ]; }; then
    if ! fetch_commit "$dc_dir" "$dc_want" "$dc_ref"; then
      rm -rf "$dc_dir"
      return 1
    fi
  fi
  dc_commit=$(mirror_commit "$1" "$FC_COMMIT") || dc_commit=
  if [ -z "$dc_commit" ] ||
    ! git -C "$dc_dir" update-ref "$MIRROR" "$dc_commit" 2>/dev/null ||
    ! git -C "$dc_dir" checkout -q -B "$WORK_BRANCH" "$dc_commit" >/dev/null 2>&1; then
    rm -rf "$dc_dir"
    FAIL="${dc_path:-the repo} could not be checked out of the clone at $(short "$FC_COMMIT")"
    return 1
  fi
  # The branch git clone made points at upstream's whole tree, which is never checked out here.
  if [ -n "$dc_first" ] && [ "$dc_first" != "$WORK_BRANCH" ]; then
    git -C "$dc_dir" branch -q -D "$dc_first" >/dev/null 2>&1 || :
  fi
  # The clone's own manifest names the plugin, and the clone is disabled by that name. A clone whose name cannot be
  # told for certain cannot be kept from loading, so it does not stay. Neither does one whose manifest is a symbolic
  # link, which add_manifest would write through.
  dc_fault=
  if [ -L "$dc_dir/.claude-plugin" ] || [ -L "$dc_dir/.claude-plugin/plugin.json" ]; then
    dc_fault="is a symbolic link"
  elif [ -e "$dc_dir/.claude-plugin/plugin.json" ] && ! manifest_fault "$dc_dir/.claude-plugin/plugin.json"; then
    dc_fault=$MANIFEST_FAULT
  fi
  if [ -n "$dc_fault" ]; then
    rm -rf "$dc_dir"
    FAIL="its own .claude-plugin/plugin.json $dc_fault, so the name Claude Code would load it under cannot be told, and a plugin that cannot be disabled by its name is not kept. The clone was removed."
    return 1
  fi
  # What a later command needs of the entry the clone was made from. The pin is the catalog's, as is_behind reads
  # it.
  git -C "$dc_dir" config skillex.url "$dc_url"
  git -C "$dc_dir" config skillex.path "$dc_path"
  git -C "$dc_dir" config skillex.pin "$dc_pin"
  if ! add_manifest "$1"; then
    rm -rf "$dc_dir"
    FAIL="upstream has no .claude-plugin/plugin.json for $1, and none could be written from the catalog's entry"
    return 1
  fi
  git -C "$dc_dir" config skillex.entry "$1"
  exclude_clone "$1" || :
}

# do_pull NAME: git fetch in NAME's clone of the commit the catalog now pins, from the clone's origin, and a merge
# of the plugin's folder as that commit has it. Work the clone holds of its own is merged with it by git. A merge
# that conflicts is undone and left to a reader. A pin that moved over a folder that did not change is recorded and
# merges nothing.
do_pull() {
  dp_dir="$C_DIR/skills/$1"
  dp_path=$(up_field "$1" 6)
  dp_ref=$(up_field "$1" 7)
  dp_pin=$(up_field "$1" 8)
  if [ -z "$(up_field "$1" 1)" ]; then
    FAIL="the catalog has no plugin named $1"
    return 1
  fi
  if [ "$(up_field "$1" 3)" = near ]; then
    dp_want=$U_COMMIT
    dp_ref="refs/heads/$BRANCH"
  else
    dp_want=$dp_pin
    dp_url=$(up_field "$1" 5)
    if [ "$dp_url" != "$(git -C "$dp_dir" config --get skillex.url 2>/dev/null)" ]; then
      FAIL="the catalog now names $dp_url for $1, which is not the repo .claude/skills/$1 was cloned from. The clone stays as it is."
      return 1
    fi
  fi
  if [ "$dp_path" != "$(git -C "$dp_dir" config --get skillex.path 2>/dev/null)" ]; then
    FAIL="the catalog now names the folder ${dp_path:-.} for $1, which is not the one .claude/skills/$1 follows. The clone stays as it is."
    return 1
  fi
  fetch_commit "$dp_dir" "$dp_want" "$dp_ref" || return 1
  dp_old=$(git -C "$dp_dir" rev-parse -q --verify "$MIRROR^{commit}" 2>/dev/null) || dp_old=
  dp_tree=$(folder_tree "$dp_dir" "$FC_COMMIT" "$dp_path") || dp_tree=
  if [ -z "$dp_old" ] || [ -z "$dp_tree" ]; then
    FAIL=".claude/skills/$1 does not follow ${dp_path:-the repo} any more"
    return 1
  fi
  # A plugin that was disabled under one name and came to be named another would load under the new name, which
  # nothing disabled. So a pull stops where upstream's manifest names the plugin anew, or names it in a way
  # manifest_fault finds a fault in.
  if git -C "$dp_dir" rev-parse -q --verify "$dp_tree:.claude-plugin/plugin.json" >/dev/null 2>&1; then
    dp_was=$(manifest_name "$1")
    if git -C "$dp_dir" cat-file blob "$dp_old:.claude-plugin/plugin.json" > "$TMPD/pulled.json" 2>/dev/null &&
      manifest_fault "$TMPD/pulled.json"; then
      dp_was=$MANIFEST_NAME
    fi
    if ! GIT_TERMINAL_PROMPT=0 git -C "$dp_dir" cat-file blob "$dp_tree:.claude-plugin/plugin.json" > "$TMPD/pulled.json" 2>/dev/null; then
      FAIL="upstream's .claude-plugin/plugin.json could not be read from the clone, so the name it gives the plugin cannot be told. The clone stays as it is."
      return 1
    fi
    if ! manifest_fault "$TMPD/pulled.json"; then
      FAIL="upstream's .claude-plugin/plugin.json now $MANIFEST_FAULT, so the name Claude Code would load the plugin under cannot be told. The clone stays as it is."
      return 1
    fi
    if [ "$MANIFEST_NAME" != "$dp_was" ]; then
      FAIL="upstream's .claude-plugin/plugin.json now names the plugin $MANIFEST_NAME, where it was $dp_was, and Claude Code would load it under a name that nothing disabled. The clone stays as it is, and whether to take a plugin that changed its name is a reader's to decide."
      return 1
    fi
  fi
  if [ "$(git -C "$dp_dir" rev-parse -q --verify "$dp_old^{tree}" 2>/dev/null)" != "$dp_tree" ]; then
    dp_new=$(mirror_commit "$1" "$FC_COMMIT" "$dp_old") || dp_new=
    if [ -z "$dp_new" ] || ! git -C "$dp_dir" update-ref "$MIRROR" "$dp_new" 2>/dev/null; then
      FAIL="upstream's ${dp_path:-repo} could not be recorded in the clone"
      return 1
    fi
  fi
  # The pin is the one $MIRROR is at, also when the merge below is undone: the clone is then behind until it is
  # merged by hand.
  git -C "$dp_dir" config skillex.pin "$dp_pin"
  AS_DATE=
  if ! as_skillex git -C "$dp_dir" merge -q --no-edit -m "Merge ${dp_path:-.} at $FC_COMMIT" "$MIRROR" >/dev/null 2>&1; then
    if git -C "$dp_dir" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
      git -C "$dp_dir" merge --abort >/dev/null 2>&1 || :
    fi
    FAIL="upstream's changes conflict with the work in .claude/skills/$1, which is as it was. To merge by hand: git -C .claude/skills/$1 merge $MIRROR"
    return 1
  fi
}

# ------------------------------------------------------------------------------------- disabled, and enabled

# Claude Code loads a folder of .claude/skills/ that holds a .claude-plugin/plugin.json as the plugin
# <name>@skills-dir, where the name is the manifest's, and it is on unless a setting says false. A plugin can bring
# hooks and MCP servers, so a clone arrives disabled, and the agent enables it once it has read it. Both are done
# by the claude command, with --scope local since a clone is on this machine only: the plugin's id is set to false
# or to true under enabledPlugins in .claude/settings.local.json. This script reads the settings and never writes
# them. Where .claude's repo tracks that file, apply commits what the claude command changed in it.

# manifest_name NAME: the name the manifest of NAME's clone gives the plugin, and NAME where it has no manifest or
# the manifest's name is none this script would pass to a command. do_clone keeps no clone whose manifest gives two
# names, and of one that came to give two since, by an edit, the last is taken, as a reader of JSON takes it.
manifest_name() {
  mn_out=
  if [ -f "$C_DIR/skills/$1/.claude-plugin/plugin.json" ]; then
    mn_out=$(LC_ALL=C awk "$JSON_FLAT" "$C_DIR/skills/$1/.claude-plugin/plugin.json" 2>/dev/null |
      awk -F "$TAB" '$1 == "name" { v = ($2 == "s" ? $3 : "") } END { print v }')
  fi
  case "$mn_out" in '' | [!A-Za-z0-9]* | *[!A-Za-z0-9._-]*) mn_out=$1 ;; esac
  say "$mn_out"
}

has_claude() { command -v "$CLAUDE" >/dev/null 2>&1; }

# set_plugin VERB ID: claude plugin VERB ID --scope local, run from the active repo's root, where VERB is enable or
# disable. What the command printed is kept for claude_said.
set_plugin() {
  (CDPATH= cd -- "$A_ROOT" && "$CLAUDE" plugin "$1" "$2" --scope local) > "$TMPD/claude.out" 2>&1 < /dev/null
}

# claude_said: the first line the last set_plugin printed, in brackets, or nothing when it printed none.
claude_said() {
  sed -n '/[^ ]/{
p
q
}' "$TMPD/claude.out" 2>/dev/null | tr -d '\r' | cut -c1-200 | sed 's/^/ (it said: /; s/$/)/'
}

# note LINE: one more line for apply to print under the action that is running.
note() { NOTE="${NOTE:+$NOTE$NL}$1"; }

# unasked NAME: what NAME's clone holds that Claude Code runs, connects to or applies without being asked once the
# plugin is enabled, on one line. It is what there is to read before the clone is enabled, as far as this looks: the
# files and folders a plugin keeps such things in, the keys of its manifest that name them or bring another plugin,
# and the front matter of its Markdown files, where an agent or a skill declares hooks and MCP servers of its own.
# UNASKED_NONE is what apply says of a clone in which it found none of them.
UNASKED_NONE="it holds none of what skillex looks for: hooks/hooks.json, .mcp.json, .lsp.json, bin/, monitors/, settings.json, the manifest's hooks, mcpServers, lspServers, monitors, channels and dependencies, and hooks or mcpServers in the front matter of a Markdown file. It looks for nothing else, so the clone is still to be read before it is enabled"
unasked() {
  un_dir="$C_DIR/skills/$1"
  un_out=
  for un_p in hooks/hooks.json .mcp.json .lsp.json bin monitors settings.json; do
    [ ! -e "$un_dir/$un_p" ] || un_out="$un_out $un_p"
  done
  if [ -f "$un_dir/.claude-plugin/plugin.json" ]; then
    un_out="$un_out$(LC_ALL=C awk "$JSON_FLAT" "$un_dir/.claude-plugin/plugin.json" 2>/dev/null |
      awk -F "$TAB" '$1 ~ /^(hooks|mcpServers|lspServers|monitors|channels|dependencies)$/ { printf " %s", $1 " in .claude-plugin/plugin.json" }')"
  fi
  un_out="$un_out$( (CDPATH= cd -- "$un_dir" 2>/dev/null && find . -name .git -prune -o -type f -name '*.md' -print 2>/dev/null) |
    LC_ALL=C sort | while IFS= read -r un_f; do
    LC_ALL=C awk '
      { sub(/\r$/, "") }
      NR == 1 && substr($0, 1, 3) == sprintf("%c%c%c", 239, 187, 191) { $0 = substr($0, 4) }
      NR == 1 && $0 !~ /^---[ \t]*$/ { exit }
      NR == 1 { next }
      /^---[ \t]*$/ { exit }
      /^(hooks|mcpServers)[ \t]*:/ {
        k = $0
        sub(/[ \t]*:.*/, "", k)
        out = out (out == "" ? "" : " and ") k
      }
      END { if (out != "") print out }' "$un_dir/$un_f" 2>/dev/null | while IFS= read -r un_k; do
      printf ' %s' "$un_k in the front matter of ${un_f#./}"
    done
  done)"
  say "${un_out# }"
}

# local_kept: .claude's repo tracks settings.local.json, and the file is as the last commit has it. apply asks this
# before it runs an action, so that it commits what the claude command changed in the file and nothing that was
# left there before.
local_kept() {
  [ "$C_KIND" = repo ] || return 1
  git -C "$C_DIR" ls-files --error-unmatch -- settings.local.json >/dev/null 2>&1 || return 1
  git -C "$C_DIR" diff --quiet HEAD -- settings.local.json 2>/dev/null
}

# enabled_load: what the active repo's .claude/settings.local.json and .claude/settings.json say under
# enabledPlugins, as lines of id and value in $TMPD/enabled, the local file's first.
enabled_load() {
  : > "$TMPD/enabled"
  for el_f in "$C_DIR/settings.local.json" "$C_DIR/settings.json"; do
    [ -f "$el_f" ] || continue
    LC_ALL=C awk "$JSON_FLAT" "$el_f" 2>/dev/null | LC_ALL=C awk -F "$TAB" '
      BEGIN { SEP = sprintf("%c", 1) }
      { if (split($1, q, SEP) == 2 && q[1] == "enabledPlugins" && $2 == "v") print q[2] "\t" $3 }' >> "$TMPD/enabled"
  done
}

# is_disabled NAME: the first of the two files that names the plugin of NAME's clone sets it to false. It reads
# $TMPD/enabled.
is_disabled() {
  [ "$(awk -F "$TAB" -v id="$(manifest_name "$1")@$SKILLS_DIR" '$1 == id { print $2; exit }' "$TMPD/enabled")" = false ]
}

# disabled: the name of each plugin's clone that is disabled, one to a line.
disabled() {
  enabled_load
  for di_n in $(clones); do
    ! is_disabled "$di_n" || say "$di_n"
  done
}

# do_arrive NAME: NAME's clone, made by do_clone and disabled. The plugin is disabled before its clone exists, under
# the entry's name, so that no session finds the clone enabled: the claude command disables a plugin that is not
# there yet. A disable that failed all the same is run again once the clone is there. A clone whose own manifest gives the plugin
# another name is disabled under that name too, since that name is the plugin's id. A clone that could not be
# disabled stays, and is reported as failed with the way to disable it by hand. Without the claude command nothing
# is cloned.
do_arrive() {
  da_dir="$C_DIR/skills/$1"
  # What do_clone refuses before it asks the network is refused before anything is disabled.
  if [ -z "$(up_field "$1" 1)" ] || [ "$(up_field "$1" 4)" = command ] || [ -e "$da_dir" ] ||
    link_in "$A_ROOT" ".claude/skills/$1" ||
    { [ "$(up_field "$1" 3)" = far ] && ! far_url_ok "$(up_field "$1" 5)"; }; then
    do_clone "$1"
    return
  fi
  if ! has_claude; then
    FAIL="a clone must arrive disabled, and that needs the claude command, which was not found as $CLAUDE. Nothing was cloned."
    return 1
  fi
  da_id="$1@$SKILLS_DIR"
  da_early=1
  set_plugin disable "$da_id" || da_early=0
  if ! do_clone "$1"; then
    [ "$da_early" = 0 ] || note "nothing was cloned, and $da_id stays disabled"
    return 1
  fi
  if [ "$(git -C "$da_dir" rev-parse -q --verify HEAD 2>/dev/null)" != "$(git -C "$da_dir" rev-parse -q --verify "$MIRROR" 2>/dev/null)" ]; then
    note "upstream has no .claude-plugin/plugin.json for $1, so the clone's was written from the catalog's entry and committed in the clone${MANIFEST_DROPPED:+. Left out, since the entry's text for them could not be copied into a JSON file: $MANIFEST_DROPPED}"
  fi
  da_name=$(manifest_name "$1")
  da_bad=
  if [ "$da_name" != "$1" ]; then
    if set_plugin disable "$da_name@$SKILLS_DIR"; then
      note "the clone's own manifest names the plugin $da_name, so $da_name@$SKILLS_DIR was disabled too"
    else
      da_bad="$da_name@$SKILLS_DIR"
    fi
  elif [ "$da_early" = 0 ]; then
    set_plugin disable "$da_id" || da_bad=$da_id
  fi
  da_runs=$(unasked "$1")
  if [ -n "$da_runs" ]; then
    note "to read before it is enabled, since Claude Code runs, connects to or applies it without being asked from then on: $da_runs"
  else
    note "$UNASKED_NONE"
  fi
  if [ -n "$da_bad" ]; then
    FAIL="the clone is in .claude/skills/$1/ and is not disabled: $CLAUDE plugin disable $da_bad --scope local failed$(claude_said). To disable it by hand, run that command from the active repo's root, or set \"$da_bad\": false under enabledPlugins in .claude/settings.local.json."
    return 1
  fi
}

# do_set VERB NAME: the plugin of NAME's clone, enabled or disabled by the claude command. The clone's files stay
# as they are. An entry's name that was disabled beside the manifest's is enabled with it.
do_set() {
  if ! is_clone "$2"; then
    FAIL=".claude/skills/$2 is not the clone of a plugin that skillex made"
    return 1
  fi
  if ! has_claude; then
    FAIL="it needs the claude command, which was not found as $CLAUDE"
    return 1
  fi
  ds_name=$(manifest_name "$2")
  if ! set_plugin "$1" "$ds_name@$SKILLS_DIR"; then
    FAIL="$CLAUDE plugin $1 $ds_name@$SKILLS_DIR --scope local failed$(claude_said)"
    return 1
  fi
  if [ "$1" = enable ] && [ "$ds_name" != "$2" ]; then
    set_plugin enable "$2@$SKILLS_DIR" || :
  fi
}

# ---------------------------------------------------------------------------------- what the active repo declares

# dependencies: the names the active repo declares as dependencies, one to a line: in the tracked package.json
# files (dependencies and devDependencies), requirements*.txt, pyproject.toml, Cargo.toml and go.mod. It reads the
# first twenty such files and gives the first 150 names, and it is a best effort: a name it misses is no error.
dependencies() {
  git -C "$A_ROOT" -c core.quotePath=false ls-files 2>/dev/null | awk '
    /(^|\/)(node_modules|vendor)\// { next }
    {
      n = split($0, p, "/")
      b = p[n]
      if (b == "package.json" || b == "pyproject.toml" || b == "Cargo.toml" || b == "go.mod" || b ~ /^requirements.*\.txt$/) print
    }' | head -n 20 |
    while IFS= read -r de_f; do
      [ -f "$A_ROOT/$de_f" ] || continue
      case "${de_f##*/}" in
        package.json)
          LC_ALL=C awk "$JSON_FLAT" "$A_ROOT/$de_f" 2>/dev/null | LC_ALL=C awk -F "$TAB" '
            BEGIN { SEP = sprintf("%c", 1) }
            { if (split($1, q, SEP) == 2 && (q[1] == "dependencies" || q[1] == "devDependencies")) print q[2] }'
          ;;
        pyproject.toml)
          awk '
            { sub(/\r$/, ""); t = $0; sub(/^[ \t]+/, "", t) }
            t ~ /^\[/ { sec = t; gsub(/[][ \t"]/, "", sec); arr = 0; next }
            t ~ /^#/ { next }
            sec ~ /^tool\.poetry\.(.*\.)?(dev-)?dependencies$/ {
              if (match(t, /^[A-Za-z0-9][A-Za-z0-9._-]*/) && substr(t, 1, RLENGTH) != "python") print substr(t, 1, RLENGTH)
              next
            }
            sec == "project" && t ~ /^dependencies[ \t]*=/ { arr = 1 }
            arr || sec == "project.optional-dependencies" || sec == "dependency-groups" {
              u = t
              while (match(u, /["\047][^"\047]*["\047]/)) {
                w = substr(u, RSTART + 1, RLENGTH - 2)
                u = substr(u, RSTART + RLENGTH)
                if (match(w, /^[A-Za-z0-9][A-Za-z0-9._-]*/)) print substr(w, 1, RLENGTH)
              }
              if (arr && t ~ /\]/) arr = 0
            }' "$A_ROOT/$de_f" 2>/dev/null
          ;;
        Cargo.toml)
          awk '
            { sub(/\r$/, ""); t = $0; sub(/^[ \t]+/, "", t) }
            t ~ /^\[/ {
              sec = t
              gsub(/[][ \t"\047]/, "", sec)
              if (sec ~ /(^|\.)(dev-|build-)?dependencies\./) {
                sub(/^.*dependencies\./, "", sec)
                print sec
                sec = ""
              }
              next
            }
            sec ~ /(^|\.)(dev-|build-)?dependencies$/ && match(t, /^[A-Za-z0-9_][A-Za-z0-9_-]*/) { print substr(t, 1, RLENGTH) }
            ' "$A_ROOT/$de_f" 2>/dev/null
          ;;
        go.mod)
          awk '
            { sub(/\r$/, ""); sub(/\/\/.*/, "") }
            $1 == "require" && $2 == "(" { blk = 1; next }
            blk && $1 == ")" { blk = 0; next }
            blk && NF >= 2 { print $1; next }
            $1 == "require" && NF >= 3 { print $2 }' "$A_ROOT/$de_f" 2>/dev/null
          ;;
        *)
          awk '
            { sub(/\r$/, ""); sub(/[ \t]*#.*/, ""); sub(/^[ \t]+/, "") }
            match($0, /^[A-Za-z0-9][A-Za-z0-9._-]*/) { print substr($0, 1, RLENGTH) }' "$A_ROOT/$de_f" 2>/dev/null
          ;;
      esac
    done | awk '/^[@A-Za-z0-9][A-Za-z0-9@\/._+-]*$/' | LC_ALL=C sort -u | head -n 150
}

# mcp_servers: the names of the MCP servers in the active repo's tracked .mcp.json, one to a line.
mcp_servers() {
  git -C "$A_ROOT" ls-files --error-unmatch -- .mcp.json >/dev/null 2>&1 || return 0
  [ -f "$A_ROOT/.mcp.json" ] || return 0
  LC_ALL=C awk "$JSON_FLAT" "$A_ROOT/.mcp.json" 2>/dev/null | LC_ALL=C awk -F "$TAB" '
    BEGIN { SEP = sprintf("%c", 1) }
    { if (split($1, q, SEP) == 2 && q[1] == "mcpServers" && q[2] ~ /^[@A-Za-z0-9][A-Za-z0-9@\/._+-]*$/) print q[2] }' |
    head -n 50
}

# own_words: the words search uses when it is given none: the active repo's dependencies and MCP servers, in lower
# case. A name with a scope or a path gives its parts, without a host, a version or a part under three letters.
own_words() {
  {
    dependencies
    mcp_servers
  } | awk '
    {
      n = split(tolower($0), part, "/")
      for (i = 1; i <= n; i++) {
        w = part[i]
        sub(/^@/, "", w)
        if (length(w) < 3 || w == "types" || w ~ /^v[0-9]+$/) continue
        if (i == 1 && n > 1 && index(w, ".")) continue
        if (!(w in seen)) {
          seen[w] = 1
          print w
        }
      }
    }'
}

# --------------------------------------------------------------------------------------------------- the commands

# need_repo: the commands after status stop here when no git repo is active.
need_repo() {
  resolve "$START"
  if [ "$A_STATE" != active-repo ]; then
    say "state: $A_STATE ($A_REASON)"
    say "There is no active repo here, so there is no rubric to keep."
    exit 0
  fi
}

cmd_status() {
  resolve "$START"
  say "state=$A_STATE"
  say "reason=$A_REASON"
  [ "$A_STATE" = active-repo ] || return 0
  make_tmp || no_tmp
  say "active_repo=$(native "$A_ROOT")"
  say "claude_dir=$C_KIND"
  say "source=$SOURCE"
  say "branch=$BRANCH"
  cs_head=$(upstream_head)
  say "upstream=${cs_head:-unreachable}"
  rubric_load
  say "rubric_commit=${R_COMMIT:-none}"
  if [ -n "$R_FAULT" ]; then
    say "rubric=unrecognised"
    say "rubric_fault=$R_FAULT"
  elif [ -z "$R_COMMIT" ]; then
    say "rubric=none"
  elif [ -z "$cs_head" ]; then
    say "rubric=unknown"
  elif [ "$cs_head" = "$R_COMMIT" ]; then
    say "rubric=current"
  else
    say "rubric=behind"
  fi
  say "unassessed=$(awk -F "$TAB" '$3 == "unassessed" { print $1 }' "$TMPD/rubric" | join_lines)"
  cs_clones=$(clones)
  say "cloned=$(printf '%s\n' "$cs_clones" | join_lines)"
  cs_edited=
  for cs_n in $cs_clones; do
    ! is_edited "$cs_n" || cs_edited="$cs_edited $cs_n"
  done
  say "edited=${cs_edited# }"
  say "disabled=$(disabled | join_lines)"
  say "near_clone=$(awk -F "$TAB" '$2 == "near" && $3 == "clone" { print $1 }' "$TMPD/rubric" | join_lines)"
  say "far_assessed=$(awk -F "$TAB" '$2 == "far" { print $1 }' "$TMPD/rubric" | join_lines)"
  say "far_searched=${R_FAR_COMMIT:-never}"
  cache_place "$(cache_setting)"
  say "cache=${K_DIR:-none}"
  [ -z "$K_WHY" ] || say "cache_refused=$K_WHY"
}

# What an agent assesses a plugin against: what the active repo tracks and declares, and what its .claude/skills/
# holds already.
cmd_signals() {
  need_repo
  say "active_repo=$(native "$A_ROOT")"
  say "tracked_files=$(git -C "$A_ROOT" ls-files 2>/dev/null | grep -c . || :)"
  say "extensions=$(git -C "$A_ROOT" -c core.quotePath=false ls-files 2>/dev/null | awk '
    {
      n = split($0, p, "/")
      b = p[n]
      e = "(none)"
      if (match(b, /\.[A-Za-z0-9_+-]+$/) && RSTART > 1) e = tolower(substr(b, RSTART + 1))
      c[e]++
    }
    END { for (e in c) printf "%d %s\n", c[e], e }' | sort -k1,1nr -k2,2 | head -n 30 |
    awk '{ printf "%s%s:%s", (NR > 1 ? " " : ""), $2, $1 }')"
  say "manifests=$(git -C "$A_ROOT" -c core.quotePath=false ls-files 2>/dev/null | awk '
    {
      n = split($0, p, "/")
      b = p[n]
      if (b ~ /^(package\.json|pyproject\.toml|requirements.*\.txt|setup\.py|Pipfile|Cargo\.toml|go\.mod|pom\.xml|build\.gradle(\.kts)?|Gemfile|composer\.json|Dockerfile|docker-compose\.ya?ml|Makefile|CMakeLists\.txt|\.mcp\.json|tsconfig\.json|deno\.json)$/ || b ~ /\.(csproj|fsproj|sln|tf)$/) print
    }' | head -n 40 | join_lines)"
  cg_skills=
  if [ -d "$C_DIR/skills" ]; then
    for cg_d in "$C_DIR"/skills/*/; do
      [ -d "$cg_d" ] || continue
      cg_d=${cg_d%/}
      cg_skills="$cg_skills ${cg_d##*/}"
    done
  fi
  say "skills_here=${cg_skills# }"
  say "dependencies=$(dependencies | join_lines)"
  say "mcp_servers=$(mcp_servers | join_lines)"
  say "ci=$(git -C "$A_ROOT" -c core.quotePath=false ls-files 2>/dev/null | awk '
    {
      n = split($0, p, "/")
      b = p[n]
      if ($0 ~ /^\.github\/workflows\//) hit[1] = 1
      if ($0 == ".gitlab-ci.yml") hit[2] = 1
      if (b == "vercel.json") hit[3] = 1
      if (b == "firebase.json") hit[4] = 1
      if (b ~ /\.tf$/) hit[5] = 1
      if (b == "Dockerfile" || b ~ /^Dockerfile\./) hit[6] = 1
    }
    END {
      split(".github/workflows .gitlab-ci.yml vercel.json firebase.json *.tf Dockerfile", name, " ")
      out = ""
      for (i = 1; i <= 6; i++) if (i in hit) out = out " " name[i]
      print substr(out, 2)
    }')"
}

# gone: what the catalog no longer lists and the active repo still holds, as an entry of the rubric or as a clone,
# and what the catalog's renames map says of each.
gone() {
  {
    awk -F "$TAB" '{ print $1 }' "$TMPD/rubric"
    clones
  } | LC_ALL=C sort -u > "$TMPD/held"
  awk -F "$TAB" '
    FILENAME == ARGV[1] { up[$1] = 1; next }
    FILENAME == ARGV[2] { to[$1] = $2; next }
    $1 == "" || ($1 in up) { next }
    {
      g = g " " $1
      if (!($1 in to)) next
      if (to[$1] == "") w = w " " $1
      else r = r " " $1 ">" to[$1]
    }
    END {
      if (g == "") exit
      print ""
      print "gone_upstream=" substr(g, 2)
      if (r != "") print "renamed=" substr(r, 2)
      if (w != "") print "withdrawn=" substr(w, 2)
    }' "$TMPD/up" "$TMPD/renames" "$TMPD/held"
}

# catalog lists the near entries, and with --far the far ones, after a count of them by category. --category and
# --state narrow what is listed, and never what is counted.
cmd_catalog() {
  need_repo
  make_tmp || no_tmp
  fetch_upstream || no_upstream
  rubric_load
  states > "$TMPD/state"
  have > "$TMPD/have"
  say "source=$SOURCE"
  say "branch=$BRANCH"
  say "commit=$U_COMMIT"
  say "rubric_commit=${R_COMMIT:-none}"
  say "rubric_file=$(kept_by_text "$R_KEPT")"
  [ -z "$R_FAULT" ] || say "rubric_fault=$R_FAULT"
  cc_scope=near
  [ "$WANT_FAR" = 0 ] || cc_scope=far
  LC_ALL=C awk -F "$TAB" -v scope="$cc_scope" -v want_cat="$WANT_CAT" -v want_state="$WANT_STATE" -v trdir="$TMPD/tr" "$BLOCK"'
    BEGIN { nw = split(want_state, wst, ",") }
    FILENAME == ARGV[1] { wh[$1] = $5; next }
    FILENAME == ARGV[2] { hv[$1] = $2; next }
    FILENAME == ARGV[3] { st[$1] = $2; next }
    {
      all++
      count[$3]++
      if ($3 != scope) next
      c = ($9 == "" ? "(none)" : $9)
      if (!(c in cnt)) cname[++nc] = c
      cnt[c]++
      if (want_cat != "" && c != want_cat) next
      if (nw > 0) {
        w = st[$1]
        sub(/ .*/, "", w)
        ok = 0
        for (i = 1; i <= nw; i++) if (wst[i] == w) ok = 1
        if (!ok) next
      }
      body[++nb] = block(st[$1], hv[$1], "", wh[$1])
    }
    END {
      print "plugins=" (all + 0)
      print "near=" (count["near"] + 0)
      print "far=" (count["far"] + 0)
      print "scope=" scope
      for (i = 2; i <= nc; i++) {
        c = cname[i]
        for (j = i - 1; j >= 1 && (cnt[cname[j]] < cnt[c] || (cnt[cname[j]] == cnt[c] && cname[j] > c)); j--) cname[j + 1] = cname[j]
        cname[j + 1] = c
      }
      out = ""
      for (i = 1; i <= nc; i++) out = out " " cname[i] ":" cnt[cname[i]]
      print "categories=" substr(out, 2)
      print "listed=" (nb + 0)
      for (i = 1; i <= nb; i++) print body[i]
    }' "$TMPD/rubric" "$TMPD/have" "$TMPD/state" "$TMPD/up"
  gone
}

# search prints the far entries whose name, description, category or url holds one of the words, whatever the
# case: the one that holds more of the words first, and one that holds a word in its name before one that does
# not. Given no words, it uses the active repo's own. It lists 25 at most, and it records nothing: assess does that
# when it is given --searched.
cmd_search() {
  need_repo
  make_tmp || no_tmp
  fetch_upstream || no_upstream
  rubric_load
  states > "$TMPD/state"
  have > "$TMPD/have"
  if [ -n "$WORDS" ]; then
    cq_own=no
    printf '%s\n' "$WORDS" | tr ' \t\r' '\n\n\n' | tr '[:upper:]' '[:lower:]' |
      awk '$0 != "" && !($0 in seen) { seen[$0] = 1; print }' > "$TMPD/words"
  else
    cq_own=yes
    own_words > "$TMPD/words"
  fi
  LC_ALL=C awk -F "$TAB" '
    FILENAME == ARGV[1] { w[++n] = $0; next }
    $3 != "far" { next }
    {
      nm = tolower($1)
      rest = tolower($10 " " $9 " " $5)
      c = 0
      h = 0
      m = ""
      for (i = 1; i <= n; i++) {
        if (index(nm, w[i])) h++
        else if (!index(rest, w[i])) continue
        c++
        m = m " " w[i]
      }
      if (c) print c "\t" h "\t" $1 "\t" substr(m, 2)
    }' "$TMPD/words" "$TMPD/up" | LC_ALL=C sort -t "$TAB" -k1,1nr -k2,2nr -k3,3 > "$TMPD/found"
  head -n 25 "$TMPD/found" > "$TMPD/shown"
  say "source=$SOURCE"
  say "branch=$BRANCH"
  say "commit=$U_COMMIT"
  say "rubric_commit=${R_COMMIT:-none}"
  [ -z "$R_FAULT" ] || say "rubric_fault=$R_FAULT"
  say "far_searched=${R_FAR:-never}"
  say "own_words=$cq_own"
  say "words=$(join_lines < "$TMPD/words")"
  say "matches=$(grep -c . "$TMPD/found" || :)"
  say "listed=$(grep -c . "$TMPD/shown" || :)"
  LC_ALL=C awk -F "$TAB" -v trdir="$TMPD/tr" "$BLOCK"'
    FILENAME == ARGV[1] { wh[$1] = $5; next }
    FILENAME == ARGV[2] { hv[$1] = $2; next }
    FILENAME == ARGV[3] { st[$1] = $2; next }
    FILENAME == ARGV[4] { line[$1] = $0; next }
    {
      m = $4
      $0 = line[$3]
      print block(st[$1], hv[$1], m, wh[$1])
    }' "$TMPD/rubric" "$TMPD/have" "$TMPD/state" "$TMPD/up" "$TMPD/shown"
}

# assess reads entries on standard input and writes the plugins' part of the rubric at upstream's newest commit. An
# entry is a line "## name: clone" or "## name: skip", and under it the transcript of that assessment: free text,
# compressed, for the agent that assesses next. "## name: clone GLOB..." names the paths of the active repo the clone
# is for, which the part writes as "- Paths:" under the entry. A near plugin given no entry keeps the one it has when
# its key is the one that entry was written at. When its key changed, it is marked unassessed and keeps its
# transcript and its paths, so that the next assessment starts from them. A clone given no paths keeps those it had.
# A far plugin has an entry when it is given one, or had one before, which is kept or marked the same way. --searched
# WORDS records that the far entries were searched for those words at this commit. The skills' part is left as it is.
cmd_assess() {
  need_repo
  if ! writable; then
    warn "assess: .claude is a $C_KIND, which skillex leaves as it is. Nothing was changed."
    exit 2
  fi
  # The rubric is not written through a symbolic link, which could lead out of the active repo.
  if link_in "$A_ROOT" "$RUBRIC_REL"; then
    warn "assess: $LINK is a symbolic link, and skillex writes the rubric through none. Nothing was changed."
    exit 2
  fi
  make_tmp || no_tmp
  cat > "$TMPD/stdin" 2>/dev/null || :
  fetch_upstream || no_upstream
  if [ -n "$WANT_COMMIT" ] && [ "$WANT_COMMIT" != "$U_COMMIT" ]; then
    warn "assess: upstream is now at $U_COMMIT, not $WANT_COMMIT, so it moved since the catalog was read. Run catalog again. Nothing was changed."
    exit 2
  fi
  mkdir -p "$TMPD/out" || no_tmp
  read_entries || no_tmp
  awk -F "$TAB" '
    FILENAME == ARGV[1] { up[$1] = 1; next }
    !($1 in up) { print "upstream has no plugin named " $1 }' "$TMPD/up" "$TMPD/in" >> "$TMPD/err"
  if [ -s "$TMPD/err" ]; then
    warn "assess: $(head -n 1 "$TMPD/err"). Nothing was changed."
    exit 2
  fi
  rubric_load
  # A file that is no rubric this script recognises is not written over: what it holds may be someone's work.
  if [ -n "$R_FAULT" ]; then
    warn "assess: $(fault_said) Nothing was changed."
    exit 2
  fi
  as_now="$(date -u +%Y-%m-%d) at $(short "$U_COMMIT")"
  awk -F "$TAB" -v now="$as_now" -v trn="$TMPD/trn" -v tr="$TMPD/tr" -v out="$TMPD/out" '
    function copy(from, to,   l) {
      printf "" > to
      while ((getline l < from) > 0) print l > to
      close(from)
      close(to)
    }
    BEGIN { OFS = "\t" }
    FILENAME == ARGV[1] { nv[$1] = $2; ng[$1] = $3; next }
    FILENAME == ARGV[2] { ov[$1] = $3; ok[$1] = $4; ow[$1] = $5; op[$1] = $6; next }
    {
      n = $1
      k = $2
      o = out "/" n
      if (n in nv) {
        copy(trn "/" n, o)
        # An entry keeps its paths while it stands: a clone given none keeps those it had, and a skip has none.
        p = "-"
        if (nv[n] == "clone") p = (ng[n] != "-" ? ng[n] : ((n in op) ? op[n] : "-"))
        print n, $3, nv[n], k, now, p
      } else if ((n in ok) && ok[n] == k) {
        copy(tr "/" n, o)
        print n, $3, ov[n], k, ow[n], op[n]
      } else if (n in ok) {
        if (ov[n] != "unassessed") {
          print "Its entry changed upstream since the assessment below, which said " ov[n] " at key " substr(ok[n], 1, 7) ". Assess it again." > o
          print "" > o
        }
        copy(tr "/" n, o)
        print n, $3, "unassessed", k, ow[n], op[n]
      } else if ($3 == "near") {
        print "It is new upstream and has not been assessed." > o
        close(o)
        print n, $3, "unassessed", k, "-", "-"
      }
    }' "$TMPD/in" "$TMPD/rubric" "$TMPD/up" > "$TMPD/new"
  as_far=$R_FAR
  if [ "$SEARCHED_SET" = 1 ]; then
    as_far=$(printf '%s' "$U_COMMIT $WANT_SEARCHED" | tr '\n\t\r' '   ' | sed 's/ *$//')
  fi
  if ! rubric_write "$TMPD/new" "$TMPD/out" "$as_far"; then
    warn "assess: $RUBRIC_REL could not be written."
    exit 1
  fi
  say "rubric: $(native "$A_ROOT/$RUBRIC_REL")"
  say "commit=$U_COMMIT"
  say "assessed=$(grep -c . "$TMPD/in" || :)"
  say "clone=$(awk -F "$TAB" '$3 == "clone" { print $1 }' "$TMPD/new" | join_lines)"
  say "unassessed=$(awk -F "$TAB" '$3 == "unassessed" { print $1 }' "$TMPD/new" | join_lines)"
  say "far_searched=${as_far:-never}"
  if [ "$C_KIND" = repo ]; then
    if commit_claude "skillex: the rubric's plugins at $(short "$U_COMMIT")" "skillex/rubric.md"; then
      say "committed in .claude's repo"
    else
      say "not committed: git refused the commit in .claude's repo, so the file is left for a reader to commit"
    fi
  else
    say "not committed: .claude is not a repo of its own, so the file is left for a reader to commit"
  fi
}

# emit KIND ID TEXT: one line of the plan. KIND is A for an action and J for a matter left to judgment.
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$PLAN_FILE"; }

# gone_text NAME HELD: what a plan says of NAME, which the catalog no longer lists and the active repo still holds:
# HELD is clone for a plugin that is cloned, and entry for one that has an entry in the rubric and no clone. It reads
# the catalog's renames map in $TMPD/renames, and it says nothing of an entry the map does not name.
gone_text() {
  gt_ren=$(awk -F "$TAB" -v n="$1" '$1 == n { print ($2 == "" ? "withdrawn" : "to " $2); exit }' "$TMPD/renames")
  case "$2:$gt_ren" in
    clone:withdrawn)
      say "$1 is cloned, and the catalog withdrew it. Its clone stays as it is, since apply removes no folder: --disable $1 keeps Claude Code from loading it."
      ;;
    clone:"to "*)
      say "$1 is cloned, and the catalog renamed it to ${gt_ren#to }. Its clone stays as it is, under the old name, since apply removes no folder: assess ${gt_ren#to }, and --disable $1 keeps Claude Code from loading the old one."
      ;;
    clone:*)
      say "$1 is cloned and is no longer upstream. Its clone stays as it is."
      ;;
    entry:withdrawn)
      say "The rubric has an entry for $1, which the catalog withdrew. The next assess drops the entry."
      ;;
    entry:"to "*)
      say "The rubric has an entry for $1, which the catalog renamed to ${gt_ren#to }. Assess ${gt_ren#to }: the next assess drops the entry for $1."
      ;;
  esac
}

# build_plan: the plan, for an active repo whose rubric is at upstream's commit. It sets PLAN_ACTIONS and PLAN_ID.
# An entry whose verdict is clone gives a clone where there is none and a pull where the clone is behind its pin, for
# a near plugin and for a far one alike. --enable and --disable give an action each for a clone, and no plan holds one
# that was not asked for. The rest is left to judgment.
build_plan() {
  : > "$PLAN_FILE"
  bp_at=$(short "$U_COMMIT")
  # Each entry of the rubric, with what the catalog says of it: name, verdict, scope, source kind, url, path, ref,
  # pin. An empty field is written as a dash, since read takes tabs that follow each other as one. The scope of an
  # entry the catalog no longer lists is gone.
  awk -F "$TAB" '
    function nz(t) { return t == "" ? "-" : t }
    BEGIN { OFS = "\t" }
    FILENAME == ARGV[1] { up[$1] = $3 OFS nz($4) OFS nz($5) OFS nz($6) OFS nz($7) OFS nz($8); next }
    $1 !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ { next }
    {
      rest = "gone" OFS "-" OFS "-" OFS "-" OFS "-" OFS "-"
      if ($1 in up) rest = up[$1]
      print $1, nz($3), rest
    }' "$TMPD/up" "$TMPD/rubric" > "$TMPD/rows"
  while IFS="$TAB" read -r bp_n bp_verdict bp_scope bp_kind bp_url bp_path bp_ref bp_pin <&3; do
    bp_is=$(cloned "$bp_n" < /dev/null)
    if [ "$bp_scope" = gone ]; then
      # A clone whose plugin is gone is spoken of below, once, with or without an entry.
      case "$bp_is" in
        no | foreign | skill)
          bp_text=$(gone_text "$bp_n" entry < /dev/null)
          [ -z "$bp_text" ] || emit J "$bp_n" "$bp_text"
          ;;
      esac
      continue
    fi
    # Where the clone comes from, and the commit it follows.
    if [ "$bp_scope" = near ]; then
      bp_from=$SOURCE
      bp_what="$bp_path at $bp_at"
    else
      bp_from=$bp_url
      bp_what="the whole repo"
      [ "$bp_path" = - ] || bp_what=$bp_path
      if [ "$bp_pin" != - ]; then
        bp_what="$bp_what at $(short "$bp_pin")"
      elif [ "$bp_ref" != - ]; then
        bp_what="$bp_what at the head of $bp_ref"
      else
        bp_what="$bp_what at the head of its default branch"
      fi
    fi
    case "$bp_verdict:$bp_is" in
      clone:no)
        if [ "$bp_kind" = command ]; then
          emit J "$bp_n" "The rubric says clone for $bp_n, but its source is a command, and a plugin that a command supplies is never cloned."
        elif [ "$bp_scope" = far ] && [ "$bp_url" != - ] && ! far_url_ok "$bp_url"; then
          emit J "$bp_n" "The rubric says clone for $bp_n, but its source names $bp_url, which $FAR_URL_SAID."
        elif link_in "$A_ROOT" ".claude/skills/$bp_n"; then
          emit J "$bp_n" "The rubric says clone for $bp_n, but $LINK is a symbolic link, and skillex clones through none: it could lead out of the active repo."
        else
          emit A "clone:$bp_n" "git clone $bp_from into .claude/skills/$bp_n/, with $bp_what checked out at its root. It arrives disabled."
        fi
        ;;
      clone:foreign)
        emit J "$bp_n" ".claude/skills/$bp_n/ exists and is not a clone skillex made. It stays as it is: rename or remove it to clone upstream's $bp_n."
        ;;
      clone:skill)
        emit J "$bp_n" ".claude/skills/$bp_n/ holds the clone of the skill $bp_n, which the skill skill made, and one name holds one clone. It stays as it is: assess as skip whichever of the two this repo does without."
        ;;
      clone:behind)
        emit A "pull:$bp_n" "git fetch in .claude/skills/$bp_n/, and merge $bp_what"
        ;;
      clone:edited,behind)
        emit A "pull:$bp_n" "git fetch in .claude/skills/$bp_n/, and merge $bp_what with the work the clone holds of its own. A merge that conflicts is undone and reported."
        ;;
      skip:no | skip:foreign | skip:skill | unassessed:no | unassessed:foreign | unassessed:skill | clone:yes | clone:edited | unassessed:yes | unassessed:edited) ;;
      skip:*)
        emit J "$bp_n" "The rubric says skip for $bp_n, which is cloned. Its clone stays as it is, since apply removes no folder: --disable $bp_n keeps Claude Code from loading it."
        ;;
      unassessed:*)
        emit J "$bp_n" "$bp_n changed upstream since its clone last merged it, and its new entry is not assessed. Assess it, then plan again."
        ;;
    esac
    # A far entry that names no commit follows a branch, and is_behind has no pin to hold its clone against.
    if [ "$bp_verdict" = clone ] && [ "$bp_scope" = far ] && [ "$bp_pin" = - ] && [ "$bp_kind" != command ] &&
      [ "$bp_is" != foreign ] && [ "$bp_is" != skill ]; then
      emit J "$bp_n" "The catalog pins no commit for $bp_n, so its clone follows a branch of $bp_url, and nothing here can say when it is behind."
    fi
  done 3< "$TMPD/rows"
  for bp_n in $(clones); do
    [ -n "$(up_field "$bp_n" 1)" ] || emit J "$bp_n" "$(gone_text "$bp_n" clone)"
  done
  # What --disable and --enable asked for, each name once. A name that is not a clone's is refused.
  bp_seen=" "
  for bp_verb in disable enable; do
    if [ "$bp_verb" = disable ]; then bp_names=$WANT_DISABLE; else bp_names=$WANT_ENABLE; fi
    for bp_n in $bp_names; do
      case "$bp_seen" in *" $bp_verb:$bp_n "*) continue ;; esac
      bp_seen="$bp_seen$bp_verb:$bp_n "
      if ! is_clone "$bp_n"; then
        emit J "$bp_n" "$bp_verb:$bp_n is refused: .claude/skills/$bp_n/ is not the clone of a plugin that skillex made, and a clone is enabled or disabled only once it is there."
      elif [ "$bp_verb" = enable ]; then
        emit A "enable:$bp_n" "claude plugin enable $(manifest_name "$bp_n")@$SKILLS_DIR --scope local, run from the active repo's root, so that Claude Code loads the plugin in .claude/skills/$bp_n/"
      else
        emit A "disable:$bp_n" "claude plugin disable $(manifest_name "$bp_n")@$SKILLS_DIR --scope local, run from the active repo's root, so that Claude Code does not load the plugin in .claude/skills/$bp_n/"
      fi
    done
  done
  PLAN_ACTIONS=$(grep -c "^A$TAB" "$PLAN_FILE" || :)
  PLAN_ID=$({
    say "$U_COMMIT"
    cat "$PLAN_FILE"
  } | git hash-object --stdin | cut -c1-12)
}

# ready: upstream and the rubric, for plan and apply. It says why and returns 1 when the rubric is not at
# upstream's commit, since a plan is made from a rubric that is.
ready() {
  fetch_upstream || no_upstream
  rubric_load
  if [ -n "$R_FAULT" ]; then
    NOT_READY=$(fault_said)
    return 1
  fi
  if [ -z "$R_COMMIT" ]; then
    NOT_READY="The active repo's rubric has no part for the plugins yet. Run catalog and signals, assess each plugin, then plan again."
    return 1
  fi
  if [ "$R_COMMIT" != "$U_COMMIT" ]; then
    NOT_READY="The rubric is at $(short "$R_COMMIT") and upstream is at $(short "$U_COMMIT"). Run catalog, assess what it lists as stale, unassessed or new, then plan again."
    return 1
  fi
}

# asked: the --enable and --disable options a plan was made with, as apply has to be given them again.
asked() {
  for as_n in $WANT_DISABLE; do printf ' --disable %s' "$as_n"; done
  for as_n in $WANT_ENABLE; do printf ' --enable %s' "$as_n"; done
}

# plan_lines HEADING: the plan's actions under HEADING, and then what it leaves to judgment.
plan_lines() {
  if [ "$PLAN_ACTIONS" -gt 0 ]; then
    say "$1"
    awk -F "$TAB" '$1 == "A" { printf "  %d. [%s] %s\n", ++i, $2, $3 }' "$PLAN_FILE"
  fi
  if grep -q "^J$TAB" "$PLAN_FILE"; then
    say "left to judgment, which apply never touches:"
    awk -F "$TAB" '$1 == "J" { printf "  - %s\n", $3 }' "$PLAN_FILE"
  fi
}

cmd_plan() {
  need_repo
  make_tmp || no_tmp
  say "active repo: $(native "$A_ROOT")"
  if ! ready; then
    say "upstream: $SOURCE, $BRANCH at $U_COMMIT"
    say "There is no plan: $NOT_READY"
    return 0
  fi
  say "upstream: $SOURCE, $BRANCH at $U_COMMIT"
  build_plan
  cp_un=$(awk -F "$TAB" '$3 == "unassessed" { print $1 }' "$TMPD/rubric" | join_lines)
  [ -z "$cp_un" ] || say "not assessed yet, so not planned: $cp_un"
  say ""
  [ "$PLAN_ACTIONS" -gt 0 ] || say "apply would do nothing: no plugin is waiting to be cloned or pulled."
  plan_lines "apply would, in this order:"
  if grep -q "^A${TAB}clone:" "$PLAN_FILE"; then
    say "Each clone is a git repo of its own, which the repo around it leaves alone through its .git/info/exclude. It"
    say "arrives disabled: claude plugin disable <name>@$SKILLS_DIR --scope local is run before it is cloned, and Claude"
    say "Code does not load it until it is enabled."
  fi
  if [ "$PLAN_ACTIONS" -gt 0 ] && [ -n "$WANT_ENABLE$WANT_DISABLE" ]; then
    say "This plan is applied with the options it was made with: apply --plan $PLAN_ID$(asked)"
  fi
  say ""
  say "plan: $PLAN_ID"
}

# run_action ID: one action of the plan. It sets FAIL when the action failed, and NOTE to the lines apply prints
# under it.
run_action() {
  FAIL=
  NOTE=
  case "$1" in
    clone:*) do_arrive "${1#clone:}" ;;
    pull:*) do_pull "${1#pull:}" ;;
    enable:*) do_set enable "${1#enable:}" ;;
    disable:*) do_set disable "${1#disable:}" ;;
    *)
      FAIL="the plan holds no such action"
      return 1
      ;;
  esac
}

# apply makes the plan's actions. With --plan ID it makes them only while the plan is the one plan printed under
# that id, and with --now it lists the plan as it stands and makes it in the same run, enabling included. A clone
# is enabled by a run after the one that cloned it: build_plan refuses to enable a plugin that is not cloned yet, so
# the agent has the clone to read before it enables it. Where .claude's repo tracks settings.local.json and the file
# had no changes of its own, what the claude command wrote to it is committed there.
cmd_apply() {
  resolve "$START"
  if [ "$A_STATE" != active-repo ]; then
    warn "apply: $A_STATE ($A_REASON). Nothing was changed."
    exit 2
  fi
  if ! writable; then
    warn "apply: .claude is a $C_KIND, which skillex leaves as it is. Nothing was changed."
    exit 2
  fi
  make_tmp || no_tmp
  if ! ready; then
    warn "apply: $NOT_READY Nothing was changed."
    exit 2
  fi
  build_plan
  if [ "$PLAN_ACTIONS" -eq 0 ]; then
    say "Nothing to do: no plugin is waiting to be cloned or pulled."
    # What was asked for and refused is said, so that an option is never dropped without a word, and so is an id
    # that names another plan.
    if [ -n "$WANT_ENABLE$WANT_DISABLE" ]; then
      plan_lines ""
    elif [ -n "$WANT_PLAN" ] && [ "$WANT_PLAN" != "$PLAN_ID" ]; then
      say "The plan is $PLAN_ID, not $WANT_PLAN. A plan made with --enable or --disable is applied with those options."
    fi
    return 0
  fi
  if [ "$WANT_NOW" = 1 ]; then
    plan_lines "plan $PLAN_ID:"
    say ""
  elif [ -z "$WANT_PLAN" ]; then
    warn "apply: it needs --now, or --plan <id> with the id that plan printed. Nothing was changed."
    exit 2
  elif [ "$WANT_PLAN" != "$PLAN_ID" ]; then
    ca_hint=
    [ -n "$WANT_ENABLE$WANT_DISABLE" ] ||
      ca_hint=" A plan made with --enable or --disable is applied with those options."
    warn "apply: the plan is now $PLAN_ID, not $WANT_PLAN, so something changed since it was listed. Run plan again.$ca_hint Nothing was changed."
    exit 2
  fi
  ca_failed=0
  ca_cloned=
  ca_kept=0
  ! local_kept || ca_kept=1
  while IFS="$TAB" read -r ca_kind ca_id ca_text <&3; do
    [ "$ca_kind" = A ] || continue
    if run_action "$ca_id" < /dev/null; then
      say "done     $ca_id"
      case "$ca_id" in clone:*) ca_cloned="${ca_cloned:+$ca_cloned }${ca_id#clone:}" ;; esac
    else
      say "FAILED   $ca_id: $FAIL"
      ca_failed=1
    fi
    [ -z "$NOTE" ] || printf '%s\n' "$NOTE" | sed 's/^/         /'
  done 3< "$PLAN_FILE"
  say ""
  say "active repo: $(native "$A_ROOT")"
  say "cloned: $(clones | join_lines)"
  say "disabled: $(disabled | join_lines)"
  # What the claude command wrote to a settings.local.json that .claude's repo tracks is committed there, alone.
  if [ "$C_KIND" = repo ] && git -C "$C_DIR" ls-files --error-unmatch -- settings.local.json >/dev/null 2>&1 &&
    ! git -C "$C_DIR" diff --quiet HEAD -- settings.local.json 2>/dev/null; then
    if [ "$ca_kept" = 0 ]; then
      say "not committed: .claude/settings.local.json held changes of its own before this run, so it is left as it is in .claude's repo"
    elif commit_claude "skillex: the plugins enabled and disabled in settings.local.json" "settings.local.json"; then
      say "committed in .claude's repo: settings.local.json"
    else
      say "not committed: git refused the commit of settings.local.json in .claude's repo"
    fi
  fi
  [ -z "$ca_cloned" ] ||
    say "A clone is not loaded until it is enabled. Read what apply named under it, then enable the ones the work calls for: apply --now --enable <name>."
  [ "$ca_failed" -eq 0 ] || exit 1
}

# ------------------------------------------------------------------------------------------------------- the hook

# A session is told, in one note, when the active repo's rubric has no part for the plugins yet, when the rubric says
# to clone a plugin that is not cloned here, and when upstream has moved past the plugins' part in a way that leaves
# something to do: a plugin that has an entry, or a near one that has none, says something new in the catalog, or a
# clone is behind its pin. Upstream moves every day, and most of its commits move the pins of plugins that are not
# cloned here, so a move that does no more than that says nothing. Nothing is said of a far plugin that has no
# entry. A session is told nothing after a compaction, where no repo is active, and of a move when upstream cannot be
# reached.
#
# The catalog is read only when git ls-remote shows that upstream moved: from the kept copy where there is one,
# which is brought up to date, and else from a copy in the temporary directory. Nothing else is changed.
hook_session() {
  HOOK_INPUT=$(cat 2>/dev/null) || HOOK_INPUT=
  # A compaction starts no new work, so it asks the network nothing.
  [ "$(json_get source)" != compact ] || return 0
  hs_cwd=$(json_get cwd | tr '\\' '/')
  hs_dir=
  if [ -n "$hs_cwd" ]; then
    hs_dir=$(posix "$hs_cwd")
    [ -d "$hs_dir" ] || hs_dir=
  fi
  [ -n "$hs_dir" ] || hs_dir=${CLAUDE_PROJECT_DIR:-$PWD}
  resolve "$hs_dir"
  [ "$A_STATE" = active-repo ] || return 0
  make_tmp || return 0
  # What the turn's hooks recorded of a session that started over a week ago.
  if [ -d "$A_ROOT/$STATE_REL" ] && ! link_in "$A_ROOT" "$STATE_REL"; then
    find "$A_ROOT/$STATE_REL" -type f \( -name '*.used' -o -name '*.turn' \) -mtime +7 -exec rm -f {} + 2>/dev/null
  fi
  rubric_load
  if [ -n "$R_FAULT" ]; then
    say "$PLUGIN: in the active repo, $(native "$A_ROOT"), $(fault_said) Until then the $SKILL skill reads nothing of it."
    return 0
  fi
  if [ -z "$R_COMMIT" ]; then
    hs_note="the active repo, $(native "$A_ROOT"), has not assessed the plugins in $SOURCE yet: its rubric, $RUBRIC_REL, has no part for them. The $SKILL skill assesses them against the active repo and clones the ones worth having into .claude/skills/."
  else
    # What the rubric says to clone and this checkout does not hold: a plugin assessed a moment ago, or on another
    # machine.
    hs_wait=$(awk -F "$TAB" '$3 == "clone" { print $1 }' "$TMPD/rubric" | while read -r hs_n; do
      [ -e "$C_DIR/skills/$hs_n" ] || printf '%s\n' "$hs_n"
    done | join_lines)
    # A rubric the active repo tracks came with the repo, so its verdicts are not given as this machine's: whoever
    # committed the file wrote them, and the note says so and sends no one to apply.
    case "$R_KEPT:$hs_wait" in
      *:) hs_note= ;;
      active-repo:*) hs_note="the active repo tracks its rubric, so the rubric came with the repo, and its verdicts are those of whoever committed it and not this machine's. It says to clone plugins that .claude/skills/ does not hold here: $hs_wait. The $SKILL skill reads each one's entry in catalog and assesses it here before anything is cloned." ;;
      *' '*) hs_note="the active repo's rubric says to clone the plugins $hs_wait, and .claude/skills/ does not hold them here yet. The $SKILL skill clones them, disabled: apply --now." ;;
      *) hs_note="the active repo's rubric says to clone the plugin $hs_wait, and .claude/skills/ does not hold it here yet. The $SKILL skill clones it, disabled: apply --now." ;;
    esac
    hs_moved=$(hook_moved "$R_COMMIT")
    [ -z "$hs_moved" ] || hs_note="${hs_note:+$hs_note }$hs_moved"
  fi
  paths_untold
  [ -z "$PT_TEXT" ] || hs_note="${hs_note:+$hs_note }$PT_TEXT"
  [ -n "$hs_note" ] || return 0
  # What was told of the clones with no paths is kept only once the note is out.
  say "$PLUGIN: $hs_note" || return 0
  [ -z "$PT_KEYS" ] || printf '%s' "$PT_KEYS" >> "$STATE_DIR/told"
}

# paths_untold: PT_TEXT, what the session-start note says of each clone in .claude/skills/ whose entry says clone and
# names no paths of the active repo that the clone is for, so that the end of a turn asks nothing of it. Each is
# named once: the file told in state/ keeps the names, and PT_KEYS holds the lines it gets once the note is out. Both
# are empty where there is none to name, and where state/ cannot be kept. rubric_split has run. A name told already
# is passed over before anything looks at its clone, so a session start pays nothing for the clones it named before.
paths_untold() {
  PT_TEXT=
  PT_KEYS=
  {
    part_rows skills | awk -F "$TAB" '$2 == "clone" && $5 == "-" { print "skill\t" $1 }'
    part_rows plugins | awk -F "$TAB" '$3 == "clone" && $6 == "-" { print "plugin\t" $1 }'
  } > "$TMPD/unpathed"
  [ -s "$TMPD/unpathed" ] || return 0
  pu_told="$A_ROOT/$STATE_REL/told"
  if [ -f "$pu_told" ] && mine "$pu_told" && ! link_in "$A_ROOT" "$STATE_REL"; then
    awk -F "$TAB" 'FILENAME == ARGV[1] { told[$0] = 1; next } !(("paths " $2) in told)' \
      "$pu_told" "$TMPD/unpathed" > "$TMPD/unpathed-untold"
    mv -f "$TMPD/unpathed-untold" "$TMPD/unpathed"
    [ -s "$TMPD/unpathed" ] || return 0
  fi
  : > "$TMPD/unpathed-here"
  while IFS="$TAB" read -r pu_k pu_n <&3; do
    if [ "$pu_k" = skill ]; then
      is_skill_here "$pu_n" < /dev/null || continue
    else
      is_clone "$pu_n" < /dev/null || continue
    fi
    say "$pu_n" >> "$TMPD/unpathed-here"
  done 3< "$TMPD/unpathed"
  [ -s "$TMPD/unpathed-here" ] || return 0
  state_ready || return 0
  mine "$STATE_DIR/told" || return 0
  pu_names=
  while IFS= read -r pu_n <&3; do
    [ ! -f "$STATE_DIR/told" ] || ! grep -Fxq -- "paths $pu_n" "$STATE_DIR/told" || continue
    pu_names="${pu_names:+$pu_names }$pu_n"
    PT_KEYS="${PT_KEYS}paths $pu_n$NL"
  done 3< "$TMPD/unpathed-here"
  [ -n "$pu_names" ] || return 0
  case "$pu_names" in
    *' '*) pu_what="the entries of the clones $pu_names say clone and name no paths of the active repo that they are for, so the end of a turn asks nothing of them. Give each" ;;
    *) pu_what="the entry of the clone $pu_names says clone and names no paths of the active repo that it is for, so the end of a turn asks nothing of it. Give it" ;;
  esac
  PT_TEXT="In $RUBRIC_REL, $pu_what the paths it is for when you assess it, \`## <name>: clone <glob>...\`, through $SKILL for a plugin's clone and /$PLUGIN:skill for a skill's."
}

# hook_moved COMMIT: what the session hook says of upstream when it has moved past COMMIT, the plugins' part's, and
# nothing when it has not, when it cannot be reached or read in time, and when the move leaves nothing to do. It
# reads the part from $TMPD/rubric, which hook_session loaded.
hook_moved() {
  # The hook has twenty seconds, and each of its three calls to the network gets five.
  [ -z "$LIMIT" ] || LIMIT="timeout 5"
  hm_head=$(upstream_head)
  [ -n "$hm_head" ] || return 0
  [ "$hm_head" != "$1" ] || return 0
  [ -z "$LIMIT" ] || U_LIMIT=$LIMIT
  # A kept copy is read where there is one that cache_place finds nothing against. The hook makes none: without it,
  # the copy is temporary.
  cache_place "$(cache_setting)"
  [ -n "$K_DIR" ] && [ -d "$K_DIR/objects" ] || SKILLEX_PLUGIN_CACHE=
  fetch_upstream || return 0
  [ "$U_COMMIT" != "$1" ] || return 0
  # The plugins to assess: one whose entry was written at another key, and a near one that has no entry.
  hm_assess=$(awk -F "$TAB" '
    FILENAME == ARGV[1] { rk[$1] = $4; next }
    {
      if ($1 in rk) { if (rk[$1] == $2) next }
      else if ($3 != "near") next
      if (++n <= 12) out = out " " $1
    }
    END {
      if (n > 12) out = out " and " (n - 12) " more"
      print substr(out, 2)
    }' "$TMPD/rubric" "$TMPD/up")
  hm_behind=
  for hm_n in $(clones); do
    ! is_behind "$hm_n" || hm_behind="$hm_behind $hm_n"
  done
  hm_behind=${hm_behind# }
  [ -n "$hm_assess$hm_behind" ] || return 0
  hm_out="$SOURCE moved to $(short "$U_COMMIT") on $BRANCH, and the plugins' part of the active repo's rubric in $RUBRIC_REL was written at $(short "$1")."
  if [ -n "$hm_assess" ]; then
    hm_out="$hm_out To assess, as new or as changed in what the catalog says of it: $hm_assess."
  else
    hm_out="$hm_out No plugin is new or changed what the catalog says of it, so assess given no entries brings the plugins' part to that commit."
  fi
  [ -z "$hm_behind" ] || hm_out="$hm_out Cloned here and behind the commit the catalog pins: $hm_behind."
  say "$hm_out The $SKILL skill assesses what changed and makes the pulls."
}

# A skill's allowed-tools let a session run its script without a permission prompt only in the turn that invoked
# the skill. The mode hook-tool is the plugin's PreToolUse hook, and it allows a call of the Bash tool in any turn
# when the call does no more than run one of the plugin's two scripts, this one or the skill skill's: so an agent
# that finds, in the middle of a turn, that a plugin or a skill would do the work can assess it, clone it, read it
# and enable it there. A call it does not know to be that is given no answer, and Claude Code asks as it would
# without the hook. It denies nothing.
#
# TOOL_OK is an awk program that reads what JSON_FLAT prints of the hook's input with raw=1, and prints the script's
# command and the path the call names for the script when the call is one of these, and nothing when it is not:
#
#   sh PATH COMMAND [WORD...]                    on one line
#   sh PATH assess [WORD...] <<'NAME'            and then the entries for assess, and a last line that is NAME
#
# PATH is in double quotes, without a dollar sign, a backquote or a second double quote, or it is bare and of
# letters, digits and . _ / : - alone. It does not start with a dash, in quotes or bare: sh would read such a word
# as its options and run the word after it. A WORD is of letters, digits and . _ , : = / + - alone. So the line holds
# nothing a shell expands, joins or redirects, and the lines after it are text that the quoted NAME keeps the shell
# from reading as anything else.
#
# A call that asks to run in the background or outside the sandbox is none of these, since it asks for more than a
# run of the script. After the command and the path it prints each word that follows a --repo, with spaces between
# them, for hook_tool to hold against the session's own directory, and nothing at all where a --repo is the last
# word.
TOOL_OK='
BEGIN { FS = "\t"; SEP = sprintf("%c", 1) }
$1 == "tool_name" && $2 == "s" { tool = $3 }
$1 == "tool_input" SEP "command" && $2 == "s" { raw = $3; got = 1 }
($1 == "tool_input" SEP "run_in_background" || $1 == "tool_input" SEP "dangerouslyDisableSandbox") && $3 != "false" { more = 1 }
END {
  if (tool != "Bash" || !got || more) exit
  # The command as the shell is given it. An escape that stands for a control character other than a newline, or
  # for a character by its number, is in no call this allows.
  n = length(raw)
  cmd = ""
  for (i = 1; i <= n; i++) {
    c = substr(raw, i, 1)
    if (c != "\\") { cmd = cmd c; continue }
    i++
    d = substr(raw, i, 1)
    if (d == "\"" || d == "\\" || d == "/") cmd = cmd d
    else if (d == "n") cmd = cmd "\n"
    else exit
  }
  lines = split(cmd, L, "\n")
  while (lines > 1 && L[lines] == "") lines--
  first = L[1]
  sub(/ +$/, "", first)
  here = ""
  if (lines > 1) {
    if (!match(first, " <<\047[A-Za-z_][A-Za-z0-9_]*\047$")) exit
    here = substr(first, RSTART + 4, RLENGTH - 5)
    first = substr(first, 1, RSTART - 1)
    if (L[lines] != here) exit
    for (i = 2; i < lines; i++) if (L[i] == here) exit
  }
  if (substr(first, 1, 3) != "sh ") exit
  rest = substr(first, 4)
  if (substr(rest, 1, 1) == "\"") {
    j = index(substr(rest, 2), "\"")
    if (!j) exit
    path = substr(rest, 2, j - 1)
    rest = substr(rest, j + 2)
    if (path ~ /[$`]/ || path ~ /\\$/) exit
  } else {
    if (!match(rest, "^[A-Za-z0-9_./:-]+")) exit
    path = substr(rest, 1, RLENGTH)
    rest = substr(rest, RLENGTH + 1)
  }
  if (path == "" || substr(path, 1, 1) == "-") exit
  if (rest !~ "^ (status|signals|catalog|search|assess|plan|apply)( [A-Za-z0-9_.,:=/+-]+)*$") exit
  nw = split(rest, W, " ")
  if (here != "" && W[1] != "assess") exit
  repos = ""
  for (i = 2; i <= nw; i++) {
    if (W[i] != "--repo") continue
    if (i == nw) exit
    repos = repos (repos == "" ? "" : " ") W[i + 1]
  }
  print W[1] "\t" path "\t" repos
}'

hook_tool() {
  HOOK_INPUT=$(cat 2>/dev/null) || HOOK_INPUT=
  ht_call=$(printf '%s' "$HOOK_INPUT" | LC_ALL=C awk -v raw=1 "$JSON_FLAT" 2>/dev/null | LC_ALL=C awk "$TOOL_OK" 2>/dev/null) ||
    return 0
  [ -n "$ht_call" ] || return 0
  ht_cmd=${ht_call%%"$TAB"*}
  ht_repos=${ht_call##*"$TAB"}
  ht_path=${ht_call#*"$TAB"}
  ht_path=$(posix "${ht_path%%"$TAB"*}")
  # Without --repo the script acts on the session's own directory. With it, the call is this hook's to allow only
  # when the directory it names is that one: the directory the hook's input gives as the session's, or the one
  # Claude Code names as the project's. Any other repo is a person's to allow.
  if [ -n "$ht_repos" ]; then
    ht_cwd=$(printf '%s' "$HOOK_INPUT" | LC_ALL=C awk "$JSON_FLAT" 2>/dev/null |
      awk -F "$TAB" '$1 == "cwd" && $2 == "s" { v = $3 } END { print v }')
    [ -n "$ht_cwd" ] || return 0
    ht_cwd=$(posix "$ht_cwd")
    ht_own=$(fold "$(canon "$ht_cwd")")
    [ -n "$ht_own" ] || return 0
    ht_proj=
    [ -z "${CLAUDE_PROJECT_DIR:-}" ] || ht_proj=$(fold "$(canon "$(posix "$CLAUDE_PROJECT_DIR")")")
    # A word of the call holds nothing the shell expands, so the list is split at its spaces alone.
    for ht_r in $ht_repos; do
      ht_r=$(posix "$ht_r")
      case "$ht_r" in
        /*) ;;
        *) ht_r="$ht_cwd/$ht_r" ;;
      esac
      ht_r=$(fold "$(canon "$ht_r")")
      [ -n "$ht_r" ] || return 0
      [ "$ht_r" = "$ht_own" ] || [ "$ht_r" = "${ht_proj:-$ht_own}" ] || return 0
    done
  fi
  # The script the call names is one of the plugin's two: a path from the root, to this file or to the skill skill's
  # script, which has no search.
  case "$ht_path" in /*) ;; *) return 0 ;; esac
  case "${ht_path##*/}" in
    "${0##*/}") ht_here=$(fold "$(canon "$(dirname -- "$0")")") ;;
    skill.sh)
      [ "$ht_cmd" != search ] || return 0
      ht_here=$(fold "$(canon "$(dirname -- "$0")/../../skill/scripts")")
      ;;
    *) return 0 ;;
  esac
  ht_there=$(fold "$(canon "$(dirname -- "$ht_path")")")
  [ -n "$ht_here" ] && [ "$ht_there" = "$ht_here" ] || return 0
  say "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"allow\",\"permissionDecisionReason\":\"$PLUGIN: the call runs ${ht_path##*/}, one of the plugin's own two scripts, and nothing else, with the command $ht_cmd\"}}"
}

# ---------------------------------------------------------------------------------------------- the turn's hooks

# An entry of either part of the rubric that says clone may name, in its Paths, the paths of the active repo its clone
# is for. Three hooks hold a turn to that. hook-prompt, on each prompt, marks when the turn began, forgets what the
# turn before used, and records a command or skill the prompt types as /name. hook-used records the skill a Skill call ran, the agent type an Agent call ran, and the command a
# user typed that expanded into the prompt, on UserPromptExpansion. hook-stop, at
# the turn's end, names each clone in .claude/skills/ that is for a file the turn changed and that the turn used
# nothing of, and so keeps the turn going until the agent has answered it. What they record of a session is in
# .claude/skillex/state/, which the .gitignore beside the rubric keeps out of every repository. Nothing there is read
# or written through a symbolic link, and a file there that is not a regular file is left as it is.

STATE_REL="${RUBRIC_REL%/*}/state"
STATE_DIR=

# hook_in: what the hook's JSON input on standard input says. H_SESSION is the session's id, emptied unless it is of
# letters, digits, _ and - alone. H_CWD is the session's directory, H_MODE its permission mode, H_NAME the skill of a
# Skill call, the agent type of an Agent call or the command a user typed that expanded into the prompt, and
# H_STOPPING is 1 when stop_hook_active is true.
hook_in() {
  H_SESSION=
  H_CWD=
  H_MODE=
  H_NAME=
  H_STOPPING=0
  hi_out=$(LC_ALL=C awk "$JSON_FLAT" 2>/dev/null | LC_ALL=C awk -F "$TAB" '
    BEGIN { SEP = sprintf("%c", 1) }
    $2 == "s" && $1 == "session_id" { s = $3 }
    $2 == "s" && $1 == "cwd" { c = $3 }
    $2 == "s" && $1 == "permission_mode" { m = $3 }
    $2 == "s" && $1 == "tool_name" { t = $3 }
    $2 == "s" && $1 == "tool_input" SEP "skill" { k = $3 }
    $2 == "s" && $1 == "tool_input" SEP "subagent_type" { a = $3 }
    $2 == "s" && $1 == "hook_event_name" { e = $3 }
    $2 == "s" && $1 == "expansion_type" { x = $3 }
    $2 == "s" && $1 == "command_name" { cn = $3 }
    $2 == "s" && $1 == "prompt" { pr = $3 }
    $2 == "v" && $1 == "stop_hook_active" { st = ($3 == "true") }
    END {
      print s
      print c
      print m
      if (e == "UserPromptExpansion") print (x == "slash_command" ? cn : "")
      else print (t == "Skill" ? k : (t == "Agent" ? a : ""))
      print st + 0
      # A prompt that begins with /name types a command or a skill: its name, which the prompt hook records itself,
      # whichever of it and the expansion hook Claude Code runs first.
      w = ""
      if (substr(pr, 1, 1) == "/") {
        w = substr(pr, 2)
        sub(/[ \t\r\n].*/, "", w)
      }
      print w
    }')
  { IFS= read -r H_SESSION; IFS= read -r H_CWD; IFS= read -r H_MODE; IFS= read -r H_NAME; IFS= read -r H_STOPPING
    IFS= read -r H_TYPED; } <<EOF
$hi_out
EOF
  case "$H_TYPED" in *[!A-Za-z0-9._:-]*) H_TYPED= ;; esac
  case "$H_SESSION" in *[!A-Za-z0-9_-]*) H_SESSION= ;; esac
}

# hook_repo: the active repo of the session's turn, by Claude Code's project directory, or else by the directory the
# hook's input names or the working directory. Every hook of a turn finds the same repo by the project directory,
# where the session's directory follows each cd into another repo, so what a turn records stays in one place. It
# fails where no repo is active.
hook_repo() {
  hr_dir=
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    hr_dir=$(posix "$(printf '%s' "$CLAUDE_PROJECT_DIR" | tr '\\' '/')")
    [ -d "$hr_dir" ] || hr_dir=
  fi
  if [ -z "$hr_dir" ] && [ -n "$H_CWD" ]; then
    hr_dir=$(posix "$(printf '%s' "$H_CWD" | tr '\\' '/')")
    [ -d "$hr_dir" ] || hr_dir=
  fi
  [ -n "$hr_dir" ] || hr_dir=$PWD
  resolve "$hr_dir"
  [ "$A_STATE" = active-repo ]
}

# mine FILE: FILE is not there, or is a regular file and no symbolic link, so a hook may read or write it.
mine() { [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; }; }

# state_ready: .claude/skillex/state/, made where it is not there, and the line /state/ in the .gitignore beside the
# rubric. It sets STATE_DIR, and it fails where .claude is no folder this script writes under, where a folder on the
# way to state/ is a symbolic link, and where state/ cannot be made.
state_ready() {
  STATE_DIR="$A_ROOT/$STATE_REL"
  writable || return 1
  ! link_in "$A_ROOT" "$STATE_REL" || return 1
  mkdir -p "$STATE_DIR" 2>/dev/null || return 1
  sr_ignore="$A_ROOT/${RUBRIC_REL%/*}/.gitignore"
  if mine "$sr_ignore" && ! { [ -f "$sr_ignore" ] && grep -Fxq /state/ "$sr_ignore"; }; then
    add_line "$sr_ignore" "# what skillex records of each session, which no repository versions" || :
    add_line "$sr_ignore" /state/ || :
  fi
}

# part_rows KIND: the entries of the rubric's part for KIND, skills or plugins, as part_load writes them to
# $TMPD/rubric, read in a folder of their own so that what part_load wrote of the other part stays as it is. Nothing,
# and a status of 1, where the part holds what makes the file no rubric. rubric_split has run.
part_rows() {
  (
    pr_from="$TMPD/part-$1"
    TMPD="$TMPD/rows-$1"
    mkdir -p "$TMPD" || exit 1
    : > "$TMPD/rubric-fault"
    part_load "$1" "$pr_from" || exit 1
    [ ! -s "$TMPD/rubric-fault" ] || exit 1
    cat "$TMPD/rubric"
  )
}

# is_skill_here NAME: .claude/skills/NAME is the clone of upstream's skill of that name, reached through no symbolic
# link, in a folder named NAME itself, as a file system that ignores case would not tell from one named otherwise.
is_skill_here() {
  ! link_in "$A_ROOT" ".claude/skills/$1" && is_skill_clone "$1" &&
    ls -1 "$C_DIR/skills" 2>/dev/null | grep -Fxq -- "$1"
}

# asserted: each clone in .claude/skills/ whose entry says clone and names paths, a line each: skill or plugin, its
# name, its paths, and the name its skills and agents are called by, which for a plugin is its manifest's. Nothing
# where the rubric holds what makes it no rubric. rubric_split has run.
asserted() {
  part_rows skills > "$TMPD/rows-skills.txt" || return 1
  part_rows plugins > "$TMPD/rows-plugins.txt" || return 1
  {
    awk -F "$TAB" '$2 == "clone" && $5 != "-" { print "skill\t" $1 "\t" $5 }' "$TMPD/rows-skills.txt"
    awk -F "$TAB" '$3 == "clone" && $6 != "-" { print "plugin\t" $1 "\t" $6 }' "$TMPD/rows-plugins.txt"
  } > "$TMPD/pathed"
  while IFS="$TAB" read -r as_k as_n as_p <&3; do
    if [ "$as_k" = skill ]; then
      is_skill_here "$as_n" < /dev/null || continue
      printf '%s\t%s\t%s\t%s\n' skill "$as_n" "$as_p" "$as_n"
    else
      is_clone "$as_n" < /dev/null || continue
      printf '%s\t%s\t%s\t%s\n' plugin "$as_n" "$as_p" "$(manifest_name "$as_n" < /dev/null)"
    fi
  done 3< "$TMPD/pathed"
}

# changed MARK: the files of the active repo that git status lists, tracked or not, and that changed after MARK did,
# a path from the repo's root to a line. git writes each path whole, between NUL bytes, and a renamed file's old path
# after its new one, which is left out. A newline in a path becomes a byte that names no file, so such a file is left
# out, and so is a file that is not there any more. git takes no lock on the index for it, so a commit that another
# session or the user makes in the same checkout meanwhile goes through. The first 5,000 files git lists are looked at
# and no more, so a turn that writes a great many files, such as an install into a folder the repo does not ignore,
# ends within the hook's time.
changed() {
  git --no-optional-locks -C "$A_ROOT" status --porcelain -z --untracked-files=all 2>/dev/null |
    tr '\n\000' '\001\n' | awk '
    skip { skip = 0; next }
    {
      x = substr($0, 1, 2)
      p = substr($0, 4)
      if (x ~ /[RC]/) skip = 1
      if (p != "" && ++n <= 5000) print p
    }' | while IFS= read -r ch_f; do
    if [ "$A_ROOT/$ch_f" -nt "$1" ]; then printf '%s\n' "$ch_f"; fi
  done
}

# UNUSED is an awk program that reads three files: the files the turn changed, the names the turn used, and what
# asserted printed. It prints a line for each clone that is for a file the turn changed and that the turn used nothing
# of: skill or plugin, its name, the first five of its paths and how many more it has, the name its skills and agents
# are called by, how many of the files it is for, and the first five of them, each written with the characters a glob
# is written with and any other made a ?.
# A clone is used when a used name is its name, or starts with its name and a colon. A glob is matched as a case
# pattern is, where * also matches /, by gm(), which goes back only to the last * it passed and so takes time in step
# with the lengths of the path and the glob, whatever the glob, under any awk; a glob whose part before its first *
# or ? does not begin the path is passed over at once.
UNUSED='
function gm(s, g,    n, m, i, j, star, mark, c) {
  n = length(s)
  m = length(g)
  i = 1
  j = 1
  star = 0
  while (i <= n) {
    c = substr(g, j, 1)
    if (j <= m && c == "*") { star = j; mark = i; j++ }
    else if (j <= m && (c == "?" || c == substr(s, i, 1))) { i++; j++ }
    else if (star) { j = star + 1; i = ++mark }
    else return 0
  }
  while (j <= m && substr(g, j, 1) == "*") j++
  return j > m
}
function lead(g,    k) {
  k = match(g, /[*?]/)
  return k ? substr(g, 1, k - 1) : g
}
function used(n,   u) {
  for (u in U) if (u == n || index(u, n ":") == 1) return 1
  return 0
}
BEGIN { FS = "\t" }
FILENAME == ARGV[1] { if ($0 != "") F[++nf] = $0; next }
FILENAME == ARGV[2] { if ($0 != "") U[$0] = 1; next }
{
  if (used($2) || used($4)) next
  ng = split($3, G, " ")
  for (j = 1; j <= ng; j++) R[j] = lead(G[j])
  c = 0
  out = ""
  for (k = 1; k <= nf; k++) {
    for (j = 1; j <= ng; j++) {
      if (index(F[k], R[j]) != 1 || !gm(F[k], G[j])) continue
      if (++c <= 5) {
        f = substr(F[k], 1, 200)
        gsub(/[^A-Za-z0-9._\/*?@+-]/, "?", f)
        out = out (out == "" ? "" : " ") f
      }
      break
    }
  }
  if (!c) next
  shown = ""
  for (j = 1; j <= ng && j <= 5; j++) shown = shown (j > 1 ? " " : "") G[j]
  if (ng > 5) shown = shown " and " (ng - 5) " more"
  print $1 "\t" $2 "\t" shown "\t" $4 "\t" c "\t" out
}'

# holds NAME CALLED: what the plugin's clone NAME holds for the Skill and Agent tools, on one line, by the names
# Claude Code calls them: CALLED:<skill> for each skills/<skill>/SKILL.md, CALLED:<folder>:...:<agent> for each
# Markdown file under agents/, where <agent> is the name its front matter gives or else its file's name and the
# folders are those between agents/ and the file, and /CALLED:<command> for each commands/<command>.md. Each part of a
# name is of letters, digits and . _ - alone, or the name is left out. The line names twenty at most, in a thousand
# characters at most, and says how many more there are.
holds() {
  ho_dir="$C_DIR/skills/$1"
  {
    # Nothing is read through a symbolic link, which could lead out of the repo.
    if [ -d "$ho_dir/skills" ] && [ ! -L "$ho_dir/skills" ]; then
      for ho_f in "$ho_dir"/skills/*/SKILL.md; do
        ho_x=${ho_f%/SKILL.md}
        [ -f "$ho_f" ] && [ ! -L "$ho_f" ] && [ ! -L "$ho_x" ] || continue
        printf 's\t%s\n' "${ho_x##*/}"
      done
    fi
    if [ -d "$ho_dir/agents" ] && [ ! -L "$ho_dir/agents" ]; then
      find "$ho_dir/agents" -type f -name '*.md' 2>/dev/null | LC_ALL=C sort | awk '{ print "a\t" $0 }'
    fi
    if [ -d "$ho_dir/commands" ] && [ ! -L "$ho_dir/commands" ]; then
      for ho_f in "$ho_dir"/commands/*.md; do
        [ -f "$ho_f" ] && [ ! -L "$ho_f" ] || continue
        ho_x=${ho_f##*/}
        printf 'c\t%s\n' "${ho_x%.md}"
      done
    fi
  } | LC_ALL=C awk -v called="$2" -v agents="$ho_dir/agents/" '
    function ok(n) { return n ~ /^[A-Za-z0-9._-]+$/ }
    # named(f): the name the front matter of the file f gives, or nothing.
    function named(f,   l, k, n) {
      n = ""
      k = 0
      while ((getline l < f) > 0 && ++k <= 100) {
        sub(/\r$/, "", l)
        if (k == 1) { if (l != "---") break; continue }
        if (l == "---") break
        if (l ~ /^name:/) {
          n = l
          sub(/^name:[ \t]*/, "", n)
          sub(/[ \t]+$/, "", n)
          q = substr(n, 1, 1)
          if (length(n) >= 2 && (q == "\"" || q == "\047") && substr(n, length(n), 1) == q) n = substr(n, 2, length(n) - 2)
        }
      }
      close(f)
      return n
    }
    {
      t = substr($0, 1, 1)
      v = substr($0, 3)
      if (t == "s") { x = called ":" v; if (!ok(v)) next }
      else if (t == "c") { x = "/" called ":" v; if (!ok(v)) next }
      else {
        if (index(v, agents) != 1 || v !~ /\.md$/) next
        r = substr(v, length(agents) + 1)
        r = substr(r, 1, length(r) - 3)
        c = split(r, p, "/")
        n = named(v)
        if (n == "") n = p[c]
        if (!ok(n)) next
        x = called
        for (i = 1; i < c; i++) {
          if (!ok(p[i])) next
          x = x ":" p[i]
        }
        x = x ":" n
      }
      if (x in seen) next
      seen[x] = 1
      if (shown < 20 && length(out) + length(x) + 2 <= 1000) {
        out = out (out == "" ? "" : ", ") x
        shown++
      } else more++
    }
    END { print out (more ? " and " more " more" : "") }'
}

# stop_json TEXT: the Stop hook's output that gives TEXT to the model as additionalContext, which keeps the turn going.
stop_json() {
  printf '%s' "$1" | LC_ALL=C awk '
    function jesc(s,   out, c) {
      out = ""
      while (match(s, /[\\"\001-\037]/)) {
        out = out substr(s, 1, RSTART - 1)
        c = substr(s, RSTART, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else out = out " "
        s = substr(s, RSTART + 1)
      }
      return out s
    }
    { t = t (NR > 1 ? " " : "") $0 }
    END { printf "{\"hookSpecificOutput\":{\"hookEventName\":\"Stop\",\"additionalContext\":\"%s\"}}\n", jesc(t) }'
}

hook_prompt() {
  hook_in
  [ -n "$H_SESSION" ] || return 0
  hook_repo || return 0
  [ -f "$A_ROOT/$RUBRIC_REL" ] || return 0
  state_ready || return 0
  if mine "$STATE_DIR/$H_SESSION.used"; then
    : > "$STATE_DIR/$H_SESSION.used"
    [ -z "$H_TYPED" ] || printf '%s\n' "$H_TYPED" >> "$STATE_DIR/$H_SESSION.used"
  fi
  ! mine "$STATE_DIR/$H_SESSION.turn" || : > "$STATE_DIR/$H_SESSION.turn"
}

hook_used() {
  hook_in
  [ -n "$H_SESSION" ] && [ -n "$H_NAME" ] || return 0
  case "$H_NAME" in *[!A-Za-z0-9._:-]*) return 0 ;; esac
  hook_repo || return 0
  ! link_in "$A_ROOT" "$STATE_REL" || return 0
  hu_file="$A_ROOT/$STATE_REL/$H_SESSION.used"
  [ -d "$A_ROOT/$STATE_REL" ] && mine "$hu_file" || return 0
  printf '%s\n' "$H_NAME" >> "$hu_file"
}

hook_stop() {
  hook_in
  [ -n "$H_SESSION" ] || return 0
  # A turn that a stop hook kept going is not kept going again, and plan mode changes no file.
  [ "$H_STOPPING" != 1 ] || return 0
  [ "$H_MODE" != plan ] || return 0
  hook_repo || return 0
  ! link_in "$A_ROOT" "$STATE_REL" || return 0
  st_mark="$A_ROOT/$STATE_REL/$H_SESSION.turn"
  st_used="$A_ROOT/$STATE_REL/$H_SESSION.used"
  [ -f "$st_mark" ] && mine "$st_mark" && mine "$st_used" || return 0
  make_tmp || return 0
  rubric_split
  [ ! -s "$TMPD/rubric-fault" ] || return 0
  asserted > "$TMPD/asserted" || return 0
  [ -s "$TMPD/asserted" ] || return 0
  changed "$st_mark" > "$TMPD/changed"
  [ -s "$TMPD/changed" ] || return 0
  if [ -f "$st_used" ]; then cat "$st_used" > "$TMPD/used"; else : > "$TMPD/used"; fi
  LC_ALL=C awk "$UNUSED" "$TMPD/changed" "$TMPD/used" "$TMPD/asserted" > "$TMPD/unused"
  [ -s "$TMPD/unused" ] || return 0
  enabled_load
  st_self="$(native "$(canon "$(dirname -- "$0")")")/${0##*/}"
  st_head="$PLUGIN: this turn changed files of the active repo that clones in .claude/skills/ are for, by the paths their entries in $RUBRIC_REL give, and used nothing of them. Before the turn ends, use what of each applies to these files through the Skill and Agent tools. Where none of a clone applies to them, assess it again with the paths it is for, \`## <name>: clone <glob>...\`, through $SKILL for a plugin's clone and /$PLUGIN:skill for a skill's."
  # Claude Code shows the model no more than a preview of a value over 10,000 characters, so the note names ten
  # clones at most, in 8,000 characters, the first clone whatever its length, and says how many it left out.
  st_n=0
  st_left=0
  st_text=
  while IFS="$TAB" read -r st_k st_name st_paths st_called st_count st_files <&3; do
    if [ "$st_n" -ge 10 ]; then
      st_left=$((st_left + 1))
      continue
    fi
    st_more=
    [ "$st_count" -le 5 ] || st_more=" and $((st_count - 5)) more"
    if [ "$st_k" = skill ]; then
      st_one="$st_name, a skill's clone for $st_paths: the turn changed $st_files$st_more. It holds the skill $st_name."
    else
      st_holds=$(holds "$st_name" "$st_called" < /dev/null)
      st_one="$st_name, a plugin's clone for $st_paths: the turn changed $st_files$st_more. It holds ${st_holds:-no skill, agent or command}."
      if is_disabled "$st_name" < /dev/null; then
        st_one="$st_one It is disabled: enable it with \`sh \"$st_self\" apply --now --enable $st_name\`, and /reload-plugins loads it into the running session."
      else
        st_one="$st_one It is enabled."
      fi
    fi
    if [ "$st_n" -gt 0 ] && [ $((${#st_head} + ${#st_text} + ${#st_one} + 1)) -gt 8000 ]; then
      st_left=$((st_left + 1))
      continue
    fi
    st_n=$((st_n + 1))
    st_text="${st_text:+$st_text }$st_one"
  done 3< "$TMPD/unused"
  case "$st_left" in
    0) ;;
    1) st_text="$st_text This note leaves out one more such clone." ;;
    *) st_text="$st_text This note leaves out $st_left more such clones." ;;
  esac
  stop_json "$st_head $st_text"
}

# ----------------------------------------------------------------------------------------------------------- main

usage() {
  cat <<EOF
usage: sh plugin.sh <status|signals|catalog|search|assess|plan|apply> [--repo DIR] [options] [words...]

  status    where the plugins' part of the active repo's rubric stands against upstream, as key=value
            lines. rubric=behind says that upstream moved, which it does daily, and not that an entry changed
  signals   what the active repo tracks and declares, for assessing a plugin against it
  catalog   the near entries of the catalog at the newest commit, and what the rubric says of each.
            --far lists the far entries instead, --category NAME the entries of one category, and
            --state LIST the entries in one of the states new, stale, unassessed, current, unassessed-far
  search    the far entries that hold one of the words, best match first, or one of the active repo's
            own words when it is given none
  assess    write the plugins' part of the rubric from entries on standard input: a line "## name: clone"
            or "## name: skip", and under it the transcript of that assessment, for the agent that assesses
            next. "## name: clone GLOB..." names the paths of the active repo the clone is for, from its
            root, where * also matches /. --commit HASH refuses when upstream is no longer at the commit the
            catalog named, and
            --searched WORDS records a search of the far entries for those words. Given no entries, it
            carries every entry whose plugin the catalog says the same of, and writes the part at the
            newest commit
  plan      the git clones and pulls apply would make, and the id that names them. --enable NAME and
            --disable NAME, each as often as needed, add the enabling or disabling of a clone
  apply     make them. --now makes what the plan holds as it stands and lists it first, with what
            --enable and --disable add. --plan ID makes them only when the plan is still the one plan
            printed under that id, and takes the --enable and --disable options that plan was made with

A clone arrives disabled: claude plugin disable <name>@skills-dir --scope local is run from the active repo's
root before the plugin is cloned, and nothing is cloned where the claude command is not found. A clone is enabled
by a run after the one that cloned it, once it has been read: apply --now --enable NAME. SKILLEX_CLAUDE names a
command to run in place of claude.

The active repo is the git repo DIR is in, and DIR is the working directory when it is not given. Its rubric,
$RUBRIC_REL, holds a part for the plugins, which this script writes, and a part for the skills, which the skill
skill's script writes. A near entry's files are in the catalog's own repo, and a far entry's are in another. The
modes hook-session, hook-tool, hook-prompt, hook-used and hook-stop read a hook's JSON on standard input:
hook-session tells a session where the active repo stands, hook-tool allows a call of the Bash tool that does no
more than run this script or the skill skill's, and the last three record when a turn began and what it ran through
the Skill and Agent tools, and tell its end of each clone that is for a file the turn changed and that it used
nothing of. What they record is kept in ${RUBRIC_REL%/*}/state/. SKILLEX_PLUGIN_SOURCE and SKILLEX_PLUGIN_BRANCH name another upstream. SKILLEX_PLUGIN_CACHE names a
directory to keep the copy that catalog, search, assess, plan and apply read from. It is set in the env block of
the active repo's .claude/settings.json or .claude/settings.local.json. A path that is not absolute is read from
the active repo's root and names a folder under its .claude/, and a path from the root names such a folder or one
that no other git repo holds. A folder that is there already is read only when this script made it.
EOF
}

# refuse_dash: upstream's address and its branch are given to git, which would read one that starts with a dash as
# an option. So no command runs with such a one, and the session hook says nothing.
refuse_dash() {
  case "$SOURCE" in
    -*) rd_what="SKILLEX_PLUGIN_SOURCE is $SOURCE" ;;
    *)
      case "$BRANCH" in
        -*) rd_what="SKILLEX_PLUGIN_BRANCH is $BRANCH" ;;
        *) return 0 ;;
      esac
      ;;
  esac
  case "$MODE" in
    status | signals | catalog | search | assess | plan | apply)
      warn "skillex: $rd_what, which starts with a dash, and git would read it as an option. Nothing was changed."
      exit 2
      ;;
    hook-session) exit 0 ;;
  esac
}

MODE=${1:-}
[ $# -eq 0 ] || shift
START=
WANT_PLAN=
WANT_COMMIT=
WANT_FAR=0
WANT_CAT=
WANT_STATE=
WANT_SEARCHED=
SEARCHED_SET=0
WANT_NOW=0
WANT_ENABLE=
WANT_DISABLE=
WORDS=
while [ $# -gt 0 ]; do
  case "$1" in
    --now) WANT_NOW=1 ;;
    --enable | --disable)
      # A name is a folder's and one word of a list, so it holds what a catalog entry's name may hold.
      case "${2:-}" in
        '' | [!A-Za-z0-9]* | *[!A-Za-z0-9._-]*)
          warn "skillex: $1 needs the name of a plugin's clone, and '${2:-}' is none."
          exit 2
          ;;
      esac
      if [ "$1" = --enable ]; then WANT_ENABLE="${WANT_ENABLE:+$WANT_ENABLE }$2"; else WANT_DISABLE="${WANT_DISABLE:+$WANT_DISABLE }$2"; fi
      shift
      ;;
    --repo)
      START=${2:-}
      shift
      ;;
    --plan)
      WANT_PLAN=${2:-}
      shift
      ;;
    --commit)
      WANT_COMMIT=${2:-}
      shift
      ;;
    --far) WANT_FAR=1 ;;
    --category)
      WANT_CAT=${2:-}
      shift
      ;;
    --state)
      WANT_STATE=${2:-}
      shift
      ;;
    --searched)
      WANT_SEARCHED=${2:-}
      SEARCHED_SET=1
      shift
      ;;
    -*)
      warn "skillex: $1 is not an option it knows."
      usage >&2
      exit 2
      ;;
    *)
      if [ "$MODE" != search ]; then
        warn "skillex: $1 is not an option it knows."
        usage >&2
        exit 2
      fi
      WORDS="${WORDS:+$WORDS }$1"
      ;;
  esac
  [ $# -eq 0 ] || shift
done
[ -n "$START" ] || START=${CLAUDE_PROJECT_DIR:-$PWD}
refuse_dash

case "$MODE" in
  status) cmd_status ;;
  signals) cmd_signals ;;
  catalog) cmd_catalog ;;
  search) cmd_search ;;
  assess) cmd_assess ;;
  plan) cmd_plan ;;
  apply) cmd_apply ;;
  hook-session) hook_session 2>/dev/null || : ;;
  hook-tool) hook_tool 2>/dev/null || : ;;
  hook-prompt) hook_prompt 2>/dev/null || : ;;
  hook-used) hook_used 2>/dev/null || : ;;
  hook-stop) hook_stop 2>/dev/null || : ;;
  help | -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
exit 0
