#!/bin/sh
# The claude-directory skill's one script, for sh and git alone.
#
# A project is the root of a git repository. Its project-scope Claude Code files live in a .claude/ directory that
# is a git repository of its own, apart from the project's. This script names the state a directory is in (status),
# lists every change that would bring it to that state (plan), makes those changes and no others (apply), and
# answers the plugin's hooks (hook-session, hook-subagent, hook-pretooluse).
#
# status, plan and the hook modes change nothing and exit 0. apply exits 0 when every action ran, 1 when one
# failed, and 2 when it refused to start.

set -u

PLUGIN="p4-temportal"
SKILL="/$PLUGIN:claude-directory"
# Where a project keeps what ~/.claude would otherwise hold for it: Claude Code's own auto memory and its plan
# files, each sent there by a setting.
MEMORY_REL=".claude/memory"
PLANS_REL=".claude/plans"
RULE_REL=".claude/rules/claude-directory.md"
BASE_DIRS="skills agents workflows output-styles commands agent-memory"
# Paths under .claude/ that hold running state or a built environment, which no repository versions. The first nine
# were read from one project's .git/info/exclude, under a line that says claude-code-runtime. No documentation lists
# them, so the list may be short of some.
RUNTIME_PATHS="worktrees/ scheduled_tasks.lock scheduled_tasks.json routines/.state/ checkpoints/ mailbox/ agent-registry.json first-run assistant-daemon-state.json .venv/ __pycache__/"
MSG_FIRST="The project's .claude directory is its own repository"
MSG_MORE="The quickstart brings .claude up to date"
TAB=$(printf '\t')
NL='
'

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd) || SELF_DIR=.
ASSETS="$SELF_DIR/../assets"

# ------------------------------------------------------------------------------------------------ small tools

say() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$*" >&2; }

# Git for Windows brings cygpath with its sh, and no other system this script meets has it.
if command -v cygpath >/dev/null 2>&1; then ON_WINDOWS=1; else ON_WINDOWS=0; fi

# canon DIR: the physical path of a directory that exists, in this shell's own form. Nothing when it does not.
canon() { (CDPATH= cd -- "$1" 2>/dev/null && pwd -P); }

# native PATH: the form the system's own programs read, which is E:/x on Windows and the path itself elsewhere.
native() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -m "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

# posix PATH: this shell's form of a path that may be in the native one.
posix() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -u "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

# fold PATH: a path made comparable, in lower case where the file system ignores case.
fold() {
  if [ "$ON_WINDOWS" = 1 ]; then printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; else printf '%s' "$1"; fi
}

# inside A B: A is B or lies under it. Both are paths in one form.
inside() {
  in_a=$(fold "$1")
  in_b=$(fold "$2")
  in_b=${in_b%/}
  case "$in_a/" in "$in_b"/*) return 0 ;; esac
  return 1
}

is_abs() {
  case "$1" in /* | [A-Za-z]:[\\/]*) return 0 ;; esac
  return 1
}

# git_abs DIR FLAG...: what git rev-parse prints for DIR, as an absolute path.
git_abs() {
  ga_dir=$1
  shift
  ga_out=$(git -C "$ga_dir" rev-parse "$@" 2>/dev/null) || return 1
  [ -n "$ga_out" ] || return 1
  if is_abs "$ga_out"; then printf '%s\n' "$ga_out"; else printf '%s\n' "$ga_dir/$ga_out"; fi
}

ends_with_newline() { [ ! -s "$1" ] || [ -z "$(tail -c 1 "$1")" ]; }

# add_line FILE LINE: LINE becomes FILE's last line unless FILE holds it already.
add_line() {
  if [ -f "$1" ] && grep -Fxq -- "$2" "$1"; then return 0; fi
  mkdir -p "$(dirname -- "$1")" || return 1
  if [ -f "$1" ] && ! ends_with_newline "$1"; then printf '\n' >> "$1" || return 1; fi
  printf '%s\n' "$2" >> "$1"
}

global_dir() { printf '%s\n' "${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}"; }

# json_string: stdin as one JSON string, quotes included.
json_string() {
  printf '"'
  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e "s/$TAB/\\\\t/g" | tr -d '\r' |
    awk 'BEGIN { ORS = "" } NR > 1 { print "\\n" } { print }'
  printf '"'
}

# json_get KEY: the string value of the first "KEY": "..." in $HOOK_INPUT, unescaped. Inside a JSON string every
# quote is written \", so the first match is a real key and never text inside another value.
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

# ------------------------------------------------------------------------------------------- what a directory is

# resolve START: which project START belongs to. It sets P_STATE to project, or to the reason there is none, and
# for a project P_MAIN (its root: the main checkout), P_ROOT (the checkout START is in) and P_WORKTREE.
resolve() {
  P_STATE=not-a-repository
  P_REASON=
  P_ROOT=
  P_MAIN=
  P_WORKTREE=no
  if ! command -v git >/dev/null 2>&1; then
    P_REASON="git is not installed"
    return 0
  fi
  if [ ! -d "$1" ]; then
    P_REASON="$1 is not a directory"
    return 0
  fi
  r_top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || r_top=
  if [ -z "$r_top" ]; then
    P_REASON="no git repository holds $(native "$1")"
    return 0
  fi
  # A start inside .claude/ is inside that directory's own repository. The project is the repository around it.
  r_turn=0
  while [ "${r_top##*/}" = ".claude" ] && [ -n "${r_top%/*}" ] && [ "$r_turn" -lt 4 ]; do
    r_up=$(git -C "${r_top%/*}" rev-parse --show-toplevel 2>/dev/null) || r_up=
    [ -n "$r_up" ] || break
    r_top=$r_up
    r_turn=$((r_turn + 1))
  done
  P_ROOT=$r_top
  P_MAIN=$r_top
  # A linked worktree keeps its repository data in the main checkout, and the project is that checkout. In a main
  # checkout git names the same directory twice, and no more needs asking.
  r_dirs=$(git -C "$r_top" rev-parse --git-common-dir --git-dir 2>/dev/null) || r_dirs=
  r_common=${r_dirs%%"$NL"*}
  r_gitdir=${r_dirs#*"$NL"}
  if [ -n "$r_dirs" ] && [ "$r_common" != "$r_gitdir" ]; then
    is_abs "$r_common" || r_common="$r_top/$r_common"
    is_abs "$r_gitdir" || r_gitdir="$r_top/$r_gitdir"
    r_common=${r_common%/}
    r_main=
    if [ "$(canon "$r_common")" != "$(canon "$r_gitdir")" ]; then
      case "$r_common" in
        */.git) r_main=$(git -C "${r_common%/.git}" rev-parse --show-toplevel 2>/dev/null) || r_main= ;;
      esac
    fi
    if [ -n "$r_main" ]; then
      P_MAIN=$r_main
      P_WORKTREE=yes
    fi
  fi
  # The home directory and Claude Code's own directory are not projects, whatever repository they hold. The three
  # paths are folded in one step, each behind a mark so that an empty one keeps its line.
  r_cmain=$(canon "$P_MAIN")
  r_home=$(canon "${HOME:-/nonexistent}")
  r_glob=$(canon "${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}")
  r_shown=$r_glob
  if [ "$ON_WINDOWS" = 1 ]; then
    r_all=$(printf 'x%s\nx%s\nx%s' "$r_cmain" "$r_home" "$r_glob" | tr '[:upper:]' '[:lower:]')
    r_cmain=${r_all%%"$NL"*}
    r_rest=${r_all#*"$NL"}
    r_home=${r_rest%%"$NL"*}
    r_glob=${r_rest#*"$NL"}
    r_cmain=${r_cmain#x}
    r_home=${r_home#x}
    r_glob=${r_glob#x}
  fi
  if [ -n "$r_home" ] && [ "$r_cmain" = "$r_home" ]; then
    P_STATE=home-directory
    P_REASON="the repository's root is the home directory"
    return 0
  fi
  if [ -n "$r_glob" ]; then
    case "$r_cmain/" in
      "${r_glob%/}"/*)
        P_STATE=global-config-dir
        P_REASON="the repository lies in Claude Code's own directory, $(native "$r_shown")"
        return 0
        ;;
    esac
  fi
  if [ "${P_MAIN##*/}" = ".claude" ]; then
    P_REASON="this .claude repository has no repository around it"
    return 0
  fi
  P_STATE=project
}

# inspect: what the project's .claude is, for the project resolve found.
inspect() {
  C_DIR="$P_MAIN/.claude"
  C_KIND=missing
  C_COMMITS=0
  C_TRACKED=0
  C_GITLINK=no
  C_HISTORY=0
  i_ls=$(git -C "$P_MAIN" ls-files -s -- .claude 2>/dev/null) || i_ls=
  if [ -n "$i_ls" ]; then
    case "$i_ls" in 160000*) C_GITLINK=yes ;; esac
    C_TRACKED=$(printf '%s\n' "$i_ls" | grep -vc '^160000 ')
    if [ "$C_TRACKED" -gt 0 ]; then
      C_HISTORY=$(git -C "$P_MAIN" rev-list --count HEAD -- .claude 2>/dev/null) || C_HISTORY=0
    fi
  fi
  if [ -L "$C_DIR" ]; then
    C_KIND=symlink
  elif [ ! -e "$C_DIR" ]; then
    C_KIND=missing
  elif [ ! -d "$C_DIR" ]; then
    C_KIND=file
  else
    C_KIND=plain
    if [ -e "$C_DIR/.git" ]; then
      i_top=$(git -C "$C_DIR" rev-parse --show-toplevel 2>/dev/null) || i_top=
      if [ -n "$i_top" ] &&
        { [ "$i_top" = "$C_DIR" ] || [ "$(fold "$(canon "$i_top")")" = "$(fold "$(canon "$C_DIR")")" ]; }; then
        C_KIND=repository
        C_COMMITS=$(git -C "$C_DIR" rev-list --count HEAD 2>/dev/null) || C_COMMITS=0
      fi
    fi
  fi
  if [ "$C_GITLINK" = yes ] && [ -f "$P_MAIN/.gitmodules" ] &&
    git config -f "$P_MAIN/.gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null |
    grep -q '[[:space:]]\.claude$'; then
    C_KIND=submodule
  fi
}

# survey START: the state of START's project, as STATE and REASON.
survey() {
  resolve "$1"
  STATE=$P_STATE
  REASON=$P_REASON
  [ "$P_STATE" = project ] || return 0
  inspect
  case "$C_KIND" in
    symlink) STATE=unsupported REASON=".claude is a symbolic link" ;;
    submodule) STATE=unsupported REASON=".claude is a registered submodule of the project" ;;
    file) STATE=unsupported REASON=".claude is a file, not a directory" ;;
    missing) STATE=init-required REASON="the project has no .claude/ directory" ;;
    plain) STATE=init-required REASON=".claude/ is a plain folder, not a repository of its own" ;;
    repository)
      if [ "$C_COMMITS" -gt 0 ]; then
        STATE=set-up REASON=".claude/ is a repository of its own"
      else
        STATE=init-required REASON=".claude/ is a repository with no commit yet"
      fi
      ;;
  esac
}

project_exclude_file() {
  pe_dir=$(git_abs "$P_MAIN" --git-common-dir) || return 1
  printf '%s/info/exclude\n' "${pe_dir%/}"
}

project_excludes_claude() {
  pc_file=$(project_exclude_file) || return 1
  [ -f "$pc_file" ] && grep -Eq '^/?\.claude/?[[:space:]]*$' "$pc_file"
}

claude_exclude_file() { git_abs "$C_DIR" --git-path info/exclude; }

# nested_repos: the repositories kept inside .claude/, one path a line, apart from Claude Code's worktrees.
nested_repos() {
  [ -d "$C_DIR" ] || return 0
  (cd "$C_DIR" 2>/dev/null &&
    find . -maxdepth 6 \( -path ./worktrees -o -path ./.git \) -prune -o -name .git -print -prune 2>/dev/null) |
    sed -e 's|^\./||' -e 's|/\.git$|/|' | sort
}

# runtime_wanted: every line .claude's own exclude file holds once the quickstart has run.
runtime_wanted() {
  for rw_p in $RUNTIME_PATHS; do say "$rw_p"; done
  nested_repos
}

# runtime_missing: the lines of runtime_wanted that file lacks. With no repository yet, all of them.
runtime_missing() {
  rm_file=
  if [ "$C_KIND" = repository ]; then rm_file=$(claude_exclude_file) || rm_file=; fi
  runtime_wanted | while IFS= read -r rm_p; do
    if [ -n "$rm_file" ] && [ -f "$rm_file" ] && grep -Fxq -- "$rm_p" "$rm_file"; then continue; fi
    say "$rm_p"
  done
}

# base_missing: the base files the project lacks, as paths from its root.
base_missing() {
  [ -f "$P_MAIN/$RULE_REL" ] || say "$RULE_REL"
  [ -f "$C_DIR/settings.json" ] || say ".claude/settings.json"
  if [ ! -e "$C_DIR/CLAUDE.md" ] && [ ! -e "$P_MAIN/CLAUDE.md" ]; then say ".claude/CLAUDE.md"; fi
  for bm_d in $BASE_DIRS; do
    [ -d "$C_DIR/$bm_d" ] || say ".claude/$bm_d/.gitkeep"
  done
}

# below PATH BASE: PATH as seen from BASE, which holds it. The two may differ in letter case where that is ignored.
below() {
  be_rel=${1#"$2"/}
  [ "$be_rel" != "$1" ] || be_rel=$(printf '%s' "$1" | cut -c "$((${#2} + 2))-")
  printf '%s\n' "$be_rel"
}

# memory_target: the directory the project's auto memory lives in, in this shell's form.
memory_target() { posix "$P_MAIN/$MEMORY_REL"; }

# memory_setting: where .claude/settings.local.json sends auto memory. M_STATE is nofile, unset, set when the value
# is the project's own memory folder, or elsewhere. For elsewhere, M_DIR is the directory the value names.
memory_setting() {
  M_FILE="$C_DIR/settings.local.json"
  M_WANT="$(native "$P_MAIN")/$MEMORY_REL"
  M_VALUE=
  M_DIR=
  M_STATE=nofile
  [ -f "$M_FILE" ] || return 0
  M_STATE=unset
  M_VALUE=$(sed -n '/"autoMemoryDirectory"/{
    s/.*"autoMemoryDirectory"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/
    t found
    d
    :found
    s|\\\\|/|g
    p
  }' "$M_FILE")
  M_VALUE=${M_VALUE%%"$NL"*}
  [ -n "$M_VALUE" ] || return 0
  case "$M_VALUE" in
    "~/"*) M_DIR="${HOME:-}/${M_VALUE#\~/}" ;;
    *) M_DIR=$(posix "$M_VALUE") ;;
  esac
  M_DIR=${M_DIR%/}
  M_STATE=elsewhere
  me_to=$(memory_target)
  if [ "$(fold "$M_DIR")" = "$(fold "$me_to")" ]; then
    M_STATE=set
  elif [ -d "$M_DIR" ] && [ -d "$me_to" ] && [ "$(canon "$M_DIR")" = "$(canon "$me_to")" ]; then
    M_STATE=set
  fi
}

has_files() { [ -d "$1" ] && [ -n "$(find "$1" -type f 2>/dev/null | head -n 1)" ]; }

# memory_old: the directory the setting named until now, when it holds memory the project's own folder can take in.
# What exists is material to migrate: MO_KIND is inside for a directory under .claude/, whose files are moved, and
# outside for one anywhere else, whose files are copied. It is repository for a directory that is a git repository
# of its own, which stays where it is. A directory around the project's folder or within it is not taken in.
memory_old() {
  MO_DIR=
  MO_KIND=
  [ "$M_STATE" = elsewhere ] && [ -d "$M_DIR" ] || return 0
  mo_to=$(memory_target)
  if inside "$M_DIR" "$mo_to" || inside "$mo_to" "$M_DIR"; then return 0; fi
  has_files "$M_DIR" || return 0
  if [ -e "$M_DIR/.git" ]; then
    MO_KIND=repository
  elif inside "$M_DIR" "$(posix "$C_DIR")"; then
    MO_KIND=inside
  else
    [ -n "$(uncovered "$M_DIR" "$mo_to")" ] || return 0
    MO_KIND=outside
  fi
  MO_DIR=$M_DIR
}

# uncovered FROM TO: the files of FROM that TO does not hold yet, one a line. A file is held when TO has the same
# one, has set a differing one beside its own, or, for an index, has every one of its lines.
uncovered() {
  (cd "$1" 2>/dev/null && find . -type f) | sed 's|^\./||' | while IFS= read -r uc_f; do
    uc_d="$2/$uc_f"
    if [ ! -e "$uc_d" ]; then
      say "$uc_f"
    elif cmp -s "$1/$uc_f" "$uc_d" || [ -e "$uc_d.from-elsewhere" ]; then
      :
    elif [ "$(basename -- "$uc_f")" = MEMORY.md ] && [ -z "$(grep -Fxv -f "$uc_d" "$1/$uc_f")" ]; then
      :
    else
      say "$uc_f"
    fi
  done
}

# memory_default: Claude Code's own directory for this project's auto memory under ~/.claude, when it holds memory
# the project's folder has not taken in. memory_old runs first, so a directory it takes in is not named twice.
memory_default() {
  md_key=$(native "$P_MAIN" | sed 's/[^A-Za-z0-9]/-/g')
  md_dir="$(global_dir)/projects/$md_key/memory"
  md_to=$(memory_target)
  [ -d "$md_dir" ] || return 0
  [ "$(canon "$md_dir")" != "$(canon "$md_to")" ] || return 0
  [ -z "${MO_DIR:-}" ] || [ "$(canon "$md_dir")" != "$(canon "$MO_DIR")" ] || return 0
  [ -n "$(uncovered "$md_dir" "$md_to")" ] || return 0
  say "$md_dir"
}

# agents_user_memory: "name<TAB>file" for each of the project's subagents whose frontmatter says memory: user.
agents_user_memory() {
  [ -d "$C_DIR/agents" ] || return 0
  find "$C_DIR/agents" -type f -name '*.md' 2>/dev/null | sort | while IFS= read -r au_f; do
    awk -v f="$au_f" '
      NR == 1 { if ($0 !~ /^---[ \t\r]*$/) exit; next }
      /^---[ \t\r]*$/ { exit }
      /^name:[ \t]*/ { n = $0; sub(/^name:[ \t]*["\047]?/, "", n); sub(/["\047]?[ \t\r]*$/, "", n) }
      /^memory:[ \t]*["\047]?user["\047]?[ \t\r]*$/ { m = 1 }
      END { if (m && n != "") printf "%s\t%s\n", n, f }' "$au_f"
  done
}

# GITIGNORE_AWK: the lines of a .gitignore that speak of .claude. A block whose every pattern does goes whole, its
# comments and the blank line after it too. mode=list prints "N<TAB>line"; mode=write prints what is left.
GITIGNORE_AWK='
function claude(l) { return l ~ /^!?(\/|\*\*\/)?\.claude(\/.*)?[ \t\r]*$/ }
function blank(l) { return l ~ /^[ \t\r]*$/ }
function note(l) { return l ~ /^[ \t\r]*#/ }
{ line[NR] = $0 }
END {
  n = NR
  first = 1
  for (i = 1; i <= n + 1; i++) {
    if (i <= n && !blank(line[i])) continue
    pats = 0; hits = 0
    for (j = first; j < i; j++) {
      if (note(line[j])) continue
      pats++
      if (claude(line[j])) hits++
    }
    if (hits > 0) {
      for (j = first; j < i; j++) if (claude(line[j]) || (hits == pats && note(line[j]))) drop[j] = 1
      if (hits == pats) {
        if (i <= n) drop[i] = 1
        else if (first > 1 && blank(line[first - 1])) drop[first - 1] = 1
      }
    }
    first = i + 1
  }
  for (i = 1; i <= n; i++) {
    if (mode == "list") { if (i in drop) printf "%d\t%s\n", i, line[i] }
    else if (!(i in drop)) print line[i]
  }
}'

gitignore_hits() {
  [ -f "$P_MAIN/.gitignore" ] || return 0
  awk -v mode=list "$GITIGNORE_AWK" "$P_MAIN/.gitignore"
}

# IMPORT_AWK: the @imports of a CLAUDE.md, outside code. mode=list prints each relative path once it is stripped of
# closing punctuation; mode=rewrite prints the file with ../ put before every path that okfile lists.
IMPORT_AWK='
function handle(tok,    core, p) {
  core = substr(tok, 2)
  p = core
  while (p ~ /[].,;:!?)}"]$/) p = substr(p, 1, length(p) - 1)
  if (mode == "list") {
    if (p != "" && p !~ /^(\/|~|[A-Za-z]:)/ && p !~ /:\/\//) print p
    return tok
  }
  if (p in ok) return "@../" core
  return tok
}
BEGIN { if (mode == "rewrite") while ((getline l < okfile) > 0) ok[l] = 1 }
{
  line = $0
  if (line ~ /^ ? ? ?(```|~~~)/) { fence = !fence; if (mode == "rewrite") print line; next }
  if (fence) { if (mode == "rewrite") print line; next }
  out = ""; code = 0; n = length(line); i = 1
  while (i <= n) {
    c = substr(line, i, 1)
    if (c == "`") { code = !code; out = out c; i++; continue }
    if (!code && c == "@" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t]/)) {
      j = i + 1
      while (j <= n && substr(line, j, 1) !~ /[ \t`]/) j++
      out = out handle(substr(line, i, j - i))
      i = j
      continue
    }
    out = out c
    i++
  }
  if (mode == "rewrite") print out
}'

# import_paths KIND: the relative @import paths of the root CLAUDE.md that name a file (KIND found) or none (lost).
import_paths() {
  awk -v mode=list "$IMPORT_AWK" "$P_MAIN/CLAUDE.md" 2>/dev/null | sort -u | while IFS= read -r ip_p; do
    if [ -e "$P_MAIN/$ip_p" ]; then ip_kind=found; else ip_kind=lost; fi
    [ "$ip_kind" = "$1" ] && say "$ip_p"
  done
  return 0
}

# global_candidates: files under ~/.claude's shared folders that name this project's path.
global_candidates() {
  gc_root=$(global_dir)
  gc_a=$(native "$P_MAIN")
  gc_b=$(printf '%s' "$gc_a" | tr '/' '\\')
  gc_c=$(posix "$P_MAIN")
  for gc_d in skills agents rules commands output-styles workflows; do
    [ -d "$gc_root/$gc_d" ] || continue
    grep -rlF -e "$gc_a" -e "$gc_b" -e "$gc_c" "$gc_root/$gc_d" 2>/dev/null
  done | grep -v '/skills/synced/' | sort | head -n 20
  return 0
}

have_subtree() { [ -f "$(git --exec-path 2>/dev/null)/git-subtree" ]; }

# hooks_path_set: git is told to read hooks from one shared directory, so a hook kept in .claude/.git/hooks would
# not run. Before .claude is a repository, only the user's and the system's settings can say so.
hooks_path_set() {
  if [ "$C_KIND" = repository ]; then
    [ -n "$(git -C "$C_DIR" config --get core.hooksPath 2>/dev/null)" ]
  else
    [ -n "$(git config --global --get core.hooksPath 2>/dev/null)$(git config --system --get core.hooksPath 2>/dev/null)" ]
  fi
}

# touched PATH: a path under .claude/ that an action wrote, which the commit then takes.
touched() { printf '%s\n' "$1" >> "$TMPD/touched"; }

join_lines() { tr '\n' ' ' | sed 's/ *$//'; }
count_lines() { grep -c . || :; }

# ------------------------------------------------------------------------------------------------------ the plan

emit() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$PLAN_FILE"; }

# build_plan: PLAN_FILE holds one line for each action apply would take (A), each matter left to a reader's
# judgment (D) and each thing that stays where it is (S). PLAN_ID names the actions, so apply can tell a plan
# that was read from one that has since changed.
build_plan() {
  : > "$PLAN_FILE"
  b_writes=no
  memory_setting

  if [ "$C_KIND" = missing ] || [ "$C_KIND" = plain ]; then
    if [ "$C_TRACKED" -gt 0 ] && [ "$C_HISTORY" -gt 0 ] && have_subtree; then
      emit A opt history "carry the $C_HISTORY commit(s) that touched .claude/ into the new repository, with git subtree split"
    fi
    if [ "$C_KIND" = missing ]; then
      emit A req init "create .claude/ and run git init in it"
    else
      b_n=$(find "$C_DIR" -type f 2>/dev/null | count_lines)
      emit A req init "run git init in the existing .claude/, whose $b_n file(s) become the repository's content"
    fi
    b_writes=yes
  fi
  if [ "$C_TRACKED" -gt 0 ]; then
    emit A req untrack "stop tracking the $C_TRACKED file(s) under .claude/ in the project's repository: staged, not committed. Another clone that pulls that commit loses its copies of them"
  fi
  if [ "$C_GITLINK" = yes ]; then
    emit A req gitlink "take the .claude entry that has no .gitmodules mapping out of the project's index: staged, not committed"
  fi
  if ! project_excludes_claude; then
    emit A req exclude "add the line .claude/ to the project's .git/info/exclude, so the project's repository leaves .claude/ alone"
  fi
  b_rt=$(runtime_missing | join_lines)
  if [ -n "$b_rt" ]; then
    emit A req runtime-exclude "add to .claude/.git/info/exclude what no repository versions: $b_rt"
  fi

  if [ -f "$P_MAIN/CLAUDE.md" ] && [ ! -L "$P_MAIN/CLAUDE.md" ]; then
    if [ -e "$C_DIR/CLAUDE.md" ]; then
      emit D - claude-md "both CLAUDE.md and .claude/CLAUDE.md exist, and Claude Code loads both. Merging them is a reader's call"
    else
      b_found=$(import_paths found | count_lines)
      b_note=
      git -C "$P_MAIN" ls-files --error-unmatch -- CLAUDE.md >/dev/null 2>&1 &&
        b_note=". The project's repository tracks it, so its removal there is staged, not committed"
      emit A opt claude-md "move CLAUDE.md to .claude/CLAUDE.md, with ../ put before its $b_found relative @import(s)$b_note"
      b_lost=$(import_paths lost | sed -n '1,8p' | join_lines)
      [ -z "$b_lost" ] ||
        emit D - imports "these @ references in CLAUDE.md name no file from the project's root and stay as written: $b_lost"
      b_writes=yes
    fi
  elif [ -L "$P_MAIN/CLAUDE.md" ]; then
    emit S - claude-md "CLAUDE.md is a symbolic link and stays at the root"
  fi

  b_base=$(base_missing | join_lines)
  if [ -n "$b_base" ]; then
    emit A opt base "create the base files the project lacks: $b_base"
    b_writes=yes
  fi
  if [ -f "$C_DIR/settings.json" ] && ! grep -q '"plansDirectory"' "$C_DIR/settings.json"; then
    emit D - settings "the existing .claude/settings.json sets no plansDirectory, so plan files go to ~/.claude/plans. The project-scoped value is \"plansDirectory\": \"$PLANS_REL\""
  fi

  memory_old
  case "$M_STATE" in
    nofile | unset)
      emit A opt local-settings "set autoMemoryDirectory in .claude/settings.local.json to $M_WANT"
      b_writes=yes
      ;;
    elsewhere)
      if [ "$MO_KIND" = repository ]; then
        # Memory versioned apart cannot be moved file by file, and a setting pointed away from it would leave it
        # out of sight. So both stay.
        emit D - memory "auto memory is kept in $M_VALUE, which is a git repository of its own. apply leaves it, and the setting that names it, as they are. Bringing it into $MEMORY_REL/ is a reader's call"
      else
        b_text="point autoMemoryDirectory in .claude/settings.local.json at $M_WANT instead of $M_VALUE"
        case "$MO_KIND" in
          inside)
            b_n=$(find "$MO_DIR" -type f 2>/dev/null | count_lines)
            b_text="$b_text, and move the $b_n memory file(s) there into $MEMORY_REL/"
            ;;
          outside)
            b_n=$(uncovered "$MO_DIR" "$(memory_target)" | count_lines)
            b_text="$b_text, and copy the $b_n memory file(s) there into $MEMORY_REL/. The originals stay"
            ;;
        esac
        emit A opt local-settings "$b_text"
        b_writes=yes
      fi
      ;;
  esac
  b_src=$(memory_default)
  if [ -n "$b_src" ]; then
    b_n=$(uncovered "$b_src" "$(memory_target)" | count_lines)
    emit A opt global-memory "copy this project's $b_n memory file(s) from $(native "$b_src") into $MEMORY_REL/. The originals stay"
    b_writes=yes
  fi
  b_agents=$(agents_user_memory | cut -f 1 | join_lines)
  if [ -n "$b_agents" ]; then
    emit A opt agent-memory "switch the project's subagent(s) $b_agents from memory: user to memory: project, and copy what ~/.claude/agent-memory holds for them into .claude/agent-memory/. The originals stay"
    b_writes=yes
  fi

  b_hits=$(gitignore_hits)
  if [ -n "$b_hits" ]; then
    b_n=$(printf '%s\n' "$b_hits" | count_lines)
    b_lines=$(printf '%s\n' "$b_hits" | cut -f 1 | join_lines)
    emit A opt gitignore "remove the $b_n line(s) of .gitignore about .claude, which no longer do anything (lines $b_lines): left uncommitted"
  fi

  if ! hooks_path_set; then
    b_hook=
    if [ "$C_KIND" = repository ]; then b_hook=$(git_abs "$C_DIR" --git-dir) && b_hook="${b_hook%/}/hooks/pre-push"; fi
    if [ -z "$b_hook" ] || [ ! -e "$b_hook" ]; then
      emit A opt pre-push "install a pre-push check in .claude/.git/hooks that refuses a push holding credential-like values"
    fi
  fi

  if [ "$b_writes" = yes ] || [ "$C_COMMITS" -eq 0 ]; then
    emit A req commit "commit the result in .claude's own repository"
  fi

  b_cand=$(global_candidates)
  [ -z "$b_cand" ] ||
    emit D - global-files "these files under ~/.claude name this project's path and may belong in .claude/ instead: $(printf '%s\n' "$b_cand" | while IFS= read -r b_d; do native "$b_d"; done | join_lines)"
  b_nested=$(git -C "$P_MAIN" ls-files 2>/dev/null | grep -E '(^|/)[^/]+/\.claude/' | sed 's|/\.claude/.*|/.claude/|' | sort -u | head -n 8 | join_lines)
  [ -z "$b_nested" ] ||
    emit D - nested "the project also tracks .claude/ folders below its root, which Claude Code loads for work in those folders: $b_nested"
  b_repos=$(nested_repos | join_lines)
  [ -z "$b_repos" ] ||
    emit S - repositories ".claude/ holds repositories of their own, which its repository leaves alone: $b_repos"
  for b_f in .mcp.json .worktreeinclude CLAUDE.local.md AGENTS.md; do
    [ ! -e "$P_MAIN/$b_f" ] || emit S - "$b_f" "$b_f stays at the project's root, where it is read"
  done

  PLAN_ID=$({
    printf '%s\n' "$P_MAIN"
    grep "^A$TAB" "$PLAN_FILE"
  } | git hash-object --stdin | cut -c 1-12)
  PLAN_ACTIONS=$(grep -c "^A$TAB" "$PLAN_FILE")
}

show_plan() {
  say "project: $(native "$P_MAIN")"
  say "state: $STATE ($REASON)"
  [ "$P_WORKTREE" = no ] || say "this checkout: $(native "$P_ROOT"), a worktree of the project"
  say ""
  if [ "$PLAN_ACTIONS" -eq 0 ]; then
    say "apply would do nothing: the project is set up."
  else
    say "apply would do this, in order:"
    awk -F "$TAB" '$1 == "A" { printf "  %-16s %s%s\n", $3, $4, ($2 == "opt" ? " [optional]" : "") }' "$PLAN_FILE"
  fi
  if grep -q "^D$TAB" "$PLAN_FILE"; then
    say ""
    say "left to judgment, which apply does not touch:"
    awk -F "$TAB" '$1 == "D" { printf "  - %s\n", $4 }' "$PLAN_FILE"
  fi
  if grep -q "^S$TAB" "$PLAN_FILE"; then
    say ""
    say "stays where it is:"
    awk -F "$TAB" '$1 == "S" { printf "  - %s\n", $4 }' "$PLAN_FILE"
  fi
  if [ "$PLAN_ACTIONS" -gt 0 ]; then
    say ""
    say "plan: $PLAN_ID"
    say "apply runs with --plan $PLAN_ID, and --skip id,id leaves optional actions out."
  fi
}

# ---------------------------------------------------------------------------------------------------- the actions

fail() {
  FAIL=$1
  return 1
}

do_history() {
  H_BRANCH="p4-temportal-claude-split-$$"
  git -C "$P_MAIN" subtree split --prefix=.claude -b "$H_BRANCH" >/dev/null 2>&1 || {
    H_BRANCH=
    fail "git subtree split did not finish. With --skip history the repository starts without that history"
  }
}

do_init() {
  mkdir -p "$C_DIR" || { fail "could not create $C_DIR"; return 1; }
  git -C "$C_DIR" init -q >/dev/null 2>&1 || { fail "git init failed in $C_DIR"; return 1; }
  if [ -n "${H_BRANCH:-}" ]; then
    git -C "$C_DIR" fetch -q "$(native "$P_MAIN")" "$H_BRANCH" >/dev/null 2>&1 &&
      git -C "$C_DIR" reset -q FETCH_HEAD >/dev/null 2>&1 ||
      { fail "the history could not be brought into the new repository"; return 1; }
    git -C "$P_MAIN" branch -q -D "$H_BRANCH" >/dev/null 2>&1
    H_BRANCH=
  fi
  C_KIND=repository
}

do_untrack() {
  git -C "$P_MAIN" rm -r -q --cached -- .claude >/dev/null 2>&1 || { fail "git rm --cached failed"; return 1; }
  PROJECT_CHANGES="$PROJECT_CHANGES${PROJECT_CHANGES:+; }the removal of .claude/ files is staged"
}

do_gitlink() {
  git -C "$P_MAIN" rm -q --cached -- .claude >/dev/null 2>&1 || { fail "git rm --cached failed"; return 1; }
  PROJECT_CHANGES="$PROJECT_CHANGES${PROJECT_CHANGES:+; }the removal of the .claude entry is staged"
}

do_exclude() {
  de_file=$(project_exclude_file) || { fail "the project's exclude file could not be found"; return 1; }
  add_line "$de_file" "# $PLUGIN: .claude/ is a git repository of its own" &&
    add_line "$de_file" ".claude/" || { fail "could not write $de_file"; return 1; }
}

do_runtime_exclude() {
  dr_file=$(claude_exclude_file) || { fail ".claude's exclude file could not be found"; return 1; }
  add_line "$dr_file" "# $PLUGIN: what Claude Code writes while it runs, and repositories of their own" ||
    { fail "could not write $dr_file"; return 1; }
  runtime_wanted | while IFS= read -r dr_p; do add_line "$dr_file" "$dr_p" || exit 1; done ||
    { fail "could not write $dr_file"; return 1; }
}

do_claude_md() {
  import_paths found > "$TMPD/imports" || { fail "the imports could not be read"; return 1; }
  awk -v mode=rewrite -v okfile="$TMPD/imports" "$IMPORT_AWK" "$P_MAIN/CLAUDE.md" > "$C_DIR/CLAUDE.md.tmp" &&
    mv -f "$C_DIR/CLAUDE.md.tmp" "$C_DIR/CLAUDE.md" || { fail "could not write .claude/CLAUDE.md"; return 1; }
  if git -C "$P_MAIN" ls-files --error-unmatch -- CLAUDE.md >/dev/null 2>&1; then
    git -C "$P_MAIN" rm -q --cached -- CLAUDE.md >/dev/null 2>&1 || { fail "git rm --cached CLAUDE.md failed"; return 1; }
    PROJECT_CHANGES="$PROJECT_CHANGES${PROJECT_CHANGES:+; }the removal of CLAUDE.md is staged"
  fi
  rm -f "$P_MAIN/CLAUDE.md" || { fail "could not remove the root CLAUDE.md"; return 1; }
  touched CLAUDE.md
}

do_base() {
  base_missing | while IFS= read -r db_rel; do
    db_file="$P_MAIN/$db_rel"
    touched "${db_rel#.claude/}"
    mkdir -p "$(dirname -- "$db_file")" || exit 1
    case "$db_rel" in
      "$RULE_REL") cp "$ASSETS/rule.md.tmpl" "$db_file" || exit 1 ;;
      .claude/settings.json) cp "$ASSETS/settings.json.tmpl" "$db_file" || exit 1 ;;
      .claude/CLAUDE.md)
        db_name=$(basename -- "$P_MAIN" | sed 's/[&|\\]/\\&/g')
        {
          [ ! -f "$P_MAIN/AGENTS.md" ] || printf '@../AGENTS.md\n\n'
          sed "s|{{NAME}}|$db_name|g" "$ASSETS/CLAUDE.md.tmpl"
        } > "$db_file" || exit 1
        ;;
      */.gitkeep) : > "$db_file" || exit 1 ;;
    esac
  done || { fail "a base file could not be written"; return 1; }
}

do_local_settings() {
  if [ "$M_STATE" = nofile ] || [ -z "$(tr -d ' \t\r\n{}' < "$M_FILE")" ]; then
    printf '{\n  "autoMemoryDirectory": "%s"\n}\n' "$M_WANT" > "$M_FILE" || { fail "could not write $M_FILE"; return 1; }
  elif [ "$M_STATE" = unset ]; then
    # The file is a JSON object that holds other keys, so the new key goes in as its first.
    awk -v v="$M_WANT" '
      !done && /[{]/ { sub(/[{]/, "{\n  \"autoMemoryDirectory\": \"" v "\","); done = 1 }
      { print }' "$M_FILE" > "$M_FILE.tmp" && mv -f "$M_FILE.tmp" "$M_FILE" ||
      { fail "could not write $M_FILE"; return 1; }
  else
    dl_v=$(printf '%s' "$M_WANT" | sed 's/[&|\\]/\\&/g')
    sed "s|\\(\"autoMemoryDirectory\"[[:space:]]*:[[:space:]]*\"\\)[^\"]*\\(\"\\)|\\1$dl_v\\2|" "$M_FILE" > "$M_FILE.tmp" &&
      mv -f "$M_FILE.tmp" "$M_FILE" || { fail "could not write $M_FILE"; return 1; }
  fi
  dl_to=$(memory_target)
  mkdir -p "$dl_to" || { fail "could not create the memory directory"; return 1; }
  touched settings.local.json
  touched "${MEMORY_REL#.claude/}"
  # The memory the setting named until now comes along: moved from under .claude/, copied from anywhere else.
  case "$MO_KIND" in
    inside)
      touched "$(below "$MO_DIR" "$(posix "$C_DIR")")"
      move_tree "$MO_DIR" "$dl_to" || { fail "the memory under $(native "$MO_DIR") could not be moved"; return 1; }
      ;;
    outside)
      copy_tree "$MO_DIR" "$dl_to" || { fail "the memory under $(native "$MO_DIR") could not be copied"; return 1; }
      ;;
  esac
}

# move_tree FROM TO: what copy_tree does, with each file of FROM taken away once TO holds it. The folders that
# empties are removed, FROM itself and those above it, up to .claude/ and not including it.
move_tree() {
  (cd "$1" 2>/dev/null && find . -type f) | sed 's|^\./||' | while IFS= read -r mt_f; do
    mt_d="$2/$mt_f"
    mkdir -p "$(dirname -- "$mt_d")" || exit 1
    if [ ! -e "$mt_d" ]; then
      mv -f "$1/$mt_f" "$mt_d" || exit 1
    elif cmp -s "$1/$mt_f" "$mt_d"; then
      rm -f "$1/$mt_f" || exit 1
    elif [ "$(basename -- "$mt_f")" = MEMORY.md ]; then
      ends_with_newline "$mt_d" || printf '\n' >> "$mt_d" || exit 1
      grep -Fxv -f "$mt_d" "$1/$mt_f" >> "$mt_d" || :
      rm -f "$1/$mt_f" || exit 1
    else
      mv -f "$1/$mt_f" "$mt_d.from-elsewhere" || exit 1
    fi
  done || return 1
  find "$1" -depth -type d -exec rmdir {} \; 2>/dev/null
  mt_top=$(posix "$C_DIR")
  mt_up=$(dirname -- "$1")
  while inside "$mt_up" "$mt_top" && [ "$(fold "$mt_up")" != "$(fold "$mt_top")" ]; do
    rmdir "$mt_up" 2>/dev/null || break
    mt_up=$(dirname -- "$mt_up")
  done
  return 0
}

# copy_tree FROM TO: TO gains what it lacks of FROM. An index gains the lines it lacks, and any other file that
# differs lands beside the one that is there.
copy_tree() {
  (cd "$1" 2>/dev/null && find . -type f) | sed 's|^\./||' | while IFS= read -r ct_f; do
    ct_d="$2/$ct_f"
    mkdir -p "$(dirname -- "$ct_d")" || exit 1
    if [ ! -e "$ct_d" ]; then
      cp -p "$1/$ct_f" "$ct_d" || exit 1
    elif cmp -s "$1/$ct_f" "$ct_d"; then
      :
    elif [ "$(basename -- "$ct_f")" = MEMORY.md ]; then
      ends_with_newline "$ct_d" || printf '\n' >> "$ct_d" || exit 1
      grep -Fxv -f "$ct_d" "$1/$ct_f" >> "$ct_d" || :
    else
      cp -p "$1/$ct_f" "$ct_d.from-elsewhere" || exit 1
    fi
  done
}

do_global_memory() {
  dg_from=$(memory_default)
  [ -n "$dg_from" ] || return 0
  dg_to=$(memory_target)
  mkdir -p "$dg_to" && copy_tree "$dg_from" "$dg_to" || { fail "a memory file could not be copied"; return 1; }
  touched "${MEMORY_REL#.claude/}"
}

do_agent_memory() {
  agents_user_memory > "$TMPD/agents" || { fail "the subagents could not be read"; return 1; }
  while IFS="$TAB" read -r da_name da_file <&4; do
    da_from="$(global_dir)/agent-memory/$da_name"
    if has_files "$da_from"; then
      copy_tree "$da_from" "$C_DIR/agent-memory/$da_name" || { fail "$da_name's memory could not be copied"; return 1; }
    fi
    awk '
      NR == 1 && /^---[ \t\r]*$/ { front = 1; print; next }
      front && /^---[ \t\r]*$/ { front = 0 }
      front && /^memory:[ \t]*["\047]?user["\047]?[ \t\r]*$/ { sub(/user/, "project") }
      { print }' "$da_file" > "$da_file.tmp" && mv -f "$da_file.tmp" "$da_file" ||
      { fail "could not rewrite $da_file"; return 1; }
  done 4< "$TMPD/agents"
  touched agents
  touched agent-memory
}

do_gitignore() {
  awk -v mode=write "$GITIGNORE_AWK" "$P_MAIN/.gitignore" > "$TMPD/gitignore" &&
    cat "$TMPD/gitignore" > "$P_MAIN/.gitignore" || { fail "could not rewrite .gitignore"; return 1; }
  PROJECT_CHANGES="$PROJECT_CHANGES${PROJECT_CHANGES:+; }.gitignore is changed"
}

do_pre_push() {
  ! hooks_path_set || return 0
  dp_dir=$(git_abs "$C_DIR" --git-dir) || { fail ".claude's repository data could not be found"; return 1; }
  dp_file="${dp_dir%/}/hooks/pre-push"
  [ ! -e "$dp_file" ] || return 0
  mkdir -p "${dp_dir%/}/hooks" && cp "$ASSETS/pre-push.tmpl" "$dp_file" && chmod +x "$dp_file" ||
    { fail "could not write $dp_file"; return 1; }
}

# do_commit: a repository that began in this run, or has no commit yet, takes everything .claude/ holds, since what
# was there is what the quickstart migrates. One that was set up already takes only what this run's actions wrote.
do_commit() {
  if [ "$FRESH" = yes ]; then
    git -C "$C_DIR" add -A >/dev/null 2>&1 || { fail "git add failed in .claude"; return 1; }
  elif [ -s "$TMPD/touched" ]; then
    # A path an action emptied is no longer there, and is taken all the same when the repository tracks it.
    while IFS= read -r dc_p <&4; do
      if [ -e "$C_DIR/$dc_p" ] || git -C "$C_DIR" ls-files --error-unmatch -- "$dc_p" >/dev/null 2>&1; then
        git -C "$C_DIR" add -A -- "$dc_p" >/dev/null 2>&1 || { fail "git add $dc_p failed in .claude"; return 1; }
      fi
    done 4< "$TMPD/touched"
  fi
  if git -C "$C_DIR" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    dc_msg=$MSG_MORE
    ! git -C "$C_DIR" diff --cached --quiet || return 0
  else
    dc_msg=$MSG_FIRST
  fi
  dc_err=$(git -C "$C_DIR" commit -q --allow-empty -m "$dc_msg" 2>&1) ||
    { fail "git commit failed in .claude: $(printf '%s' "$dc_err" | head -n 3 | join_lines)"; return 1; }
}

run_action() {
  case "$1" in
    history) do_history ;;
    init) do_init ;;
    untrack) do_untrack ;;
    gitlink) do_gitlink ;;
    exclude) do_exclude ;;
    runtime-exclude) do_runtime_exclude ;;
    claude-md) do_claude_md ;;
    base) do_base ;;
    local-settings) do_local_settings ;;
    global-memory) do_global_memory ;;
    agent-memory) do_agent_memory ;;
    gitignore) do_gitignore ;;
    pre-push) do_pre_push ;;
    commit) do_commit ;;
    *) fail "no such action" ;;
  esac
}

# --------------------------------------------------------------------------------------------------- the commands

make_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/p4-temportal.XXXXXX" 2>/dev/null) || return 1
  PLAN_FILE="$TMPD/plan"
  : > "$TMPD/touched"
  trap 'rm -rf "$TMPD"; [ -z "${H_BRANCH:-}" ] || git -C "$P_MAIN" branch -q -D "$H_BRANCH" >/dev/null 2>&1' EXIT
  trap 'exit 1' HUP INT TERM
}

no_tmp() {
  warn "quickstart: no temporary directory could be made under ${TMPDIR:-/tmp}. Nothing was changed."
  exit 2
}

cmd_status() {
  survey "$START"
  say "state=$STATE"
  say "reason=$REASON"
  case "$STATE" in init-required | set-up | unsupported) ;; *) return 0 ;; esac
  say "project=$(native "$P_MAIN")"
  [ "$P_WORKTREE" = no ] || say "worktree=$(native "$P_ROOT")"
  say "claude_dir=$C_KIND"
  say "claude_commits=$C_COMMITS"
  [ "$STATE" != unsupported ] || return 0
  make_tmp || return 0
  build_plan
  say "plan_actions=$PLAN_ACTIONS"
  say "plan_ids=$(awk -F "$TAB" '$1 == "A" { print $3 }' "$PLAN_FILE" | join_lines)"
  say "memory=${M_VALUE:-unset}"
}

cmd_plan() {
  survey "$START"
  case "$STATE" in
    init-required | set-up) ;;
    *)
      say "state: $STATE ($REASON)"
      say "There is no plan: this is not a project the quickstart sets up."
      return 0
      ;;
  esac
  make_tmp || no_tmp
  build_plan
  show_plan
}

cmd_apply() {
  survey "$START"
  case "$STATE" in
    init-required | set-up) ;;
    *)
      warn "apply: $STATE ($REASON). Nothing was changed."
      exit 2
      ;;
  esac
  make_tmp || no_tmp
  FRESH=yes
  if [ "$C_KIND" = repository ] && [ "$C_COMMITS" -gt 0 ]; then FRESH=no; fi
  build_plan
  if [ "$PLAN_ACTIONS" -eq 0 ]; then
    say "Nothing to do: the project at $(native "$P_MAIN") is set up."
    return 0
  fi
  if [ -z "$WANT_PLAN" ]; then
    warn "apply: it needs --plan <id>, the id that plan printed. Nothing was changed."
    exit 2
  fi
  if [ "$WANT_PLAN" != "$PLAN_ID" ]; then
    warn "apply: the plan is now $PLAN_ID, not $WANT_PLAN, so something changed since it was listed. Run plan again. Nothing was changed."
    exit 2
  fi
  for ca_id in $(printf '%s' "$SKIP" | tr ',' ' '); do
    ca_need=$(awk -F "$TAB" -v id="$ca_id" '$1 == "A" && $3 == id { print $2 }' "$PLAN_FILE")
    case "$ca_need" in
      opt) ;;
      req)
        warn "apply: $ca_id is not optional, so it cannot be skipped. Nothing was changed."
        exit 2
        ;;
      *)
        warn "apply: the plan holds no action named $ca_id. Nothing was changed."
        exit 2
        ;;
    esac
  done
  PROJECT_CHANGES=
  H_BRANCH=
  FAIL=
  while IFS="$TAB" read -r ca_kind ca_need ca_id ca_text <&3; do
    [ "$ca_kind" = A ] || continue
    case ",$SKIP," in
      *",$ca_id,"*)
        say "skipped  $ca_id"
        continue
        ;;
    esac
    if run_action "$ca_id" < /dev/null; then
      say "done     $ca_id"
    else
      say "FAILED   $ca_id: $FAIL"
      say "The actions after it did not run. plan lists what is left."
      exit 1
    fi
  done 3< "$PLAN_FILE"
  say ""
  say "project: $(native "$P_MAIN")"
  say ".claude: its own repository, $(git -C "$C_DIR" rev-list --count HEAD 2>/dev/null || echo 0) commit(s)"
  if [ -n "$PROJECT_CHANGES" ]; then
    say "In the project's repository, left uncommitted for a reader to commit: $PROJECT_CHANGES."
  else
    say "The project's repository is as it was: nothing in it was staged or changed."
  fi
}

# ------------------------------------------------------------------------------------------------------ the hooks

routing_text() {
  cat <<EOF
Where this project's Claude Code files belong: instructions in .claude/CLAUDE.md or a topic file in .claude/rules/; permissions, hooks and environment variables in .claude/settings.json; skills, subagents, workflows and output styles in the folder of that name under .claude/; personal overrides in .claude/settings.local.json; memory in $MEMORY_REL/ and plans in $PLANS_REL/. The .claude/ directory is a git repository of its own, so those changes are committed there and not in the project's repository. An MCP server the codebase needs is declared in .mcp.json at the project's root, which belongs to the project's repository. ~/.claude holds only what the user wants in every project.
EOF
}

# hook_start: the directory a hook's session is in, from the hook's input or else from where the session began.
hook_start() {
  hk_cwd=$(json_get cwd | tr '\\' '/')
  hk_dir=
  if [ -n "$hk_cwd" ]; then
    hk_dir=$(posix "$hk_cwd")
    [ -d "$hk_dir" ] || hk_dir=
  fi
  [ -n "$hk_dir" ] || hk_dir=${CLAUDE_PROJECT_DIR:-$PWD}
  printf '%s\n' "$hk_dir"
}

# project_facts: what a session in this project is told when it starts, as statements of fact.
project_facts() {
  pf_root=$(native "$P_MAIN")
  case "$STATE" in
    init-required)
      say "$PLUGIN: this session's project is $pf_root, a git repository. Its Claude Code files have no repository of their own yet: $REASON. The quickstart of the $SKILL skill sets that up and migrates what already exists."
      ;;
    unsupported)
      say "$PLUGIN: this session's project is $pf_root, a git repository. $REASON, which the quickstart of the $SKILL skill leaves as it is."
      ;;
    set-up)
      say "$PLUGIN: this session's project is $pf_root, a git repository, and its .claude/ directory is a git repository of its own that holds the project's Claude Code files."
      memory_setting
      case "$M_STATE" in
        set) ;;
        elsewhere)
          say "Auto memory is kept in $M_VALUE, not in the project's $MEMORY_REL/. The quickstart of the $SKILL skill lists that in its plan."
          ;;
        *)
          say "Auto memory is not kept in the project: autoMemoryDirectory in .claude/settings.local.json is not set, so it goes under ~/.claude. The quickstart of the $SKILL skill lists that in its plan."
          ;;
      esac
      ;;
  esac
  if [ "$P_WORKTREE" = yes ]; then
    say "This checkout, $(native "$P_ROOT"), is a worktree of that project. It has no .claude/ of its own, so the project's rules and settings files are not in it."
  fi
  pf_prefix=
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    pf_prefix=$(git -C "$CLAUDE_PROJECT_DIR" rev-parse --show-prefix 2>/dev/null) || pf_prefix=
  fi
  case "$pf_prefix" in
    "" | .claude/*) ;;
    *) say "The session started in ${pf_prefix%/}/, below the project's root. Claude Code reads .claude/settings.json and its hooks only from the directory a session starts in, so the project's are not loaded in this session." ;;
  esac
}

hook_session() {
  HOOK_INPUT=$(cat 2>/dev/null) || HOOK_INPUT=
  hs_dir=$(hook_start)
  survey "$hs_dir"
  case "$STATE" in
    not-a-repository)
      say "$PLUGIN: $(native "$hs_dir") is not inside a git repository, so it is not a project: there is no project scope here for Claude Code files to belong to."
      return 0
      ;;
    home-directory | global-config-dir)
      say "$PLUGIN: $(native "$hs_dir") is not a project, because $REASON."
      return 0
      ;;
  esac
  project_facts
  if [ ! -f "$P_ROOT/$RULE_REL" ]; then routing_text; fi
}

# A subagent is told which project it works in and where that project's files belong, and no more: many of them
# start in one session, so this mode asks git as little as it can.
hook_subagent() {
  HOOK_INPUT=$(cat 2>/dev/null) || HOOK_INPUT=
  resolve "$(hook_start)"
  [ "$P_STATE" = project ] || return 0
  hb_text=$({
    say "$PLUGIN: this session's project is $(native "$P_MAIN"), a git repository."
    [ "$P_WORKTREE" = no ] || say "This checkout, $(native "$P_ROOT"), is a worktree of that project."
    routing_text
  } | json_string)
  printf '{"hookSpecificOutput":{"hookEventName":"SubagentStart","additionalContext":%s}}\n' "$hb_text"
}

# scope_is COMMAND SCOPES: COMMAND names one of SCOPES with --scope or -s.
scope_is() {
  printf '%s' "$1" | grep -Eq -- "(--scope[= ]+|(^|[[:space:]])-s[[:space:]]+)$2([[:space:]]|\$)"
}

# decide REASON: the PreToolUse answer that stops a call, or asks the user about it when the user has chosen that.
decide() {
  dd_kind=deny
  [ "${P4_TEMPORTAL_GLOBAL_WRITES:-deny}" != ask ] || dd_kind=ask
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":%s}}\n' \
    "$dd_kind" "$(printf '%s' "$1" | json_string)"
}

hook_pretooluse() {
  # The first part of the input holds the tool's name and the path or command. The rest, a file's content, is let go.
  HOOK_INPUT=$(
    head -c 65536 2>/dev/null
    cat > /dev/null 2>&1
  ) || HOOK_INPUT=
  hp_tool=$(json_get tool_name)
  # Whether there is a project is all this mode needs to know of it.
  resolve "$(hook_start)"
  [ "$P_STATE" = project ] || return 0
  hp_root=$(native "$P_MAIN")
  hp_tail="This session's project is $hp_root. Set P4_TEMPORTAL_GLOBAL_WRITES=ask to be asked about such a call instead of having it refused."
  case "$hp_tool" in
    Edit | Write | NotebookEdit)
      hp_path=$(json_get file_path)
      [ -n "$hp_path" ] || hp_path=$(json_get notebook_path)
      [ -n "$hp_path" ] || return 0
      hp_path=$(posix "$(printf '%s' "$hp_path" | tr '\\' '/')")
      hp_rel=
      for hp_g in "$(global_dir)" "$(canon "$(global_dir)")"; do
        [ -n "$hp_g" ] || continue
        hp_g=${hp_g%/}
        if inside "$hp_path" "$hp_g" && [ "$(fold "$hp_path")" != "$(fold "$hp_g")" ]; then
          hp_rel=$(below "$hp_path" "$hp_g")
          break
        fi
      done
      [ -n "$hp_rel" ] || return 0
      case "$hp_rel" in
        skills/synced/*)
          decide "$PLUGIN: ~/.claude/$hp_rel is a copy of a skill synced from the user's claude.ai account. A change to it belongs in that account, and a skill for this project belongs in .claude/skills/. $hp_tail"
          ;;
        plugins/cache/* | plugins/marketplaces/* | plugins/synced/*)
          decide "$PLUGIN: ~/.claude/$hp_rel is an installed copy of a plugin, replaced when the plugin updates. A change to it belongs in the plugin's own source repository. $hp_tail"
          ;;
        CLAUDE.md)
          decide "$PLUGIN: ~/.claude/CLAUDE.md is global scope and reaches every project on this machine. This project's instructions belong in .claude/CLAUDE.md or a topic file in .claude/rules/, in the project's .claude repository. A preference the user wants in every project is theirs to add. $hp_tail"
          ;;
        settings.json)
          decide "$PLUGIN: ~/.claude/settings.json is global scope and reaches every project on this machine. This project's settings belong in .claude/settings.json, and personal ones for this project in .claude/settings.local.json. A setting the user wants in every project is theirs to add. $hp_tail"
          ;;
        # agent-memory/ is not here: a subagent the user keeps for every project writes what it learns there.
        skills/* | agents/* | rules/* | commands/* | output-styles/* | workflows/*)
          decide "$PLUGIN: ~/.claude/$hp_rel is global scope and reaches every project on this machine. The project-scoped place for it is .claude/$hp_rel, in the project's .claude repository. A file the user wants in every project is theirs to add. $hp_tail"
          ;;
      esac
      ;;
    Bash | PowerShell)
      hp_cmd=$(json_get command)
      case "$hp_cmd" in *claude*) ;; *) return 0 ;; esac
      if printf '%s' "$hp_cmd" | grep -Eq '(^|[^[:alnum:]_.-])claude(\.exe)?[[:space:]]+mcp[[:space:]]+add'; then
        scope_is "$hp_cmd" 'project' ||
          decide "$PLUGIN: claude mcp add stores the server in ~/.claude.json unless it is given --scope project, which writes .mcp.json at the project's root. A server whose credentials must stay private is a case for the default scope, and adding that one is the user's to do. $hp_tail"
      elif printf '%s' "$hp_cmd" | grep -Eq '(^|[^[:alnum:]_.-])claude(\.exe)?[[:space:]]+plugin[[:space:]]+(install|i|marketplace[[:space:]]+add)[[:space:]]'; then
        scope_is "$hp_cmd" '(project|local)' ||
          decide "$PLUGIN: this command writes to ~/.claude/settings.json unless it is given --scope project, which writes .claude/settings.json, or --scope local, which writes .claude/settings.local.json. A plugin the user wants in every project is theirs to install. $hp_tail"
      fi
      ;;
  esac
  return 0
}

# ----------------------------------------------------------------------------------------------------------- main

usage() {
  cat <<EOF
usage: sh quickstart.sh <status|plan|apply> [--project DIR] [--plan ID] [--skip id,id]

  status   the state of DIR's project, as key=value lines
  plan     every change apply would make, and the id that names them
  apply    those changes and no others: it needs --plan ID, and --skip leaves optional actions out

DIR is the working directory when it is not given. The hook modes hook-session, hook-subagent and
hook-pretooluse read a hook's JSON on standard input.
EOF
}

MODE=${1:-}
[ $# -eq 0 ] || shift
START=
WANT_PLAN=
SKIP=
while [ $# -gt 0 ]; do
  case "$1" in
    --project)
      START=${2:-}
      shift
      ;;
    --plan)
      WANT_PLAN=${2:-}
      shift
      ;;
    --skip)
      SKIP=${2:-}
      shift
      ;;
    *)
      warn "quickstart: $1 is not an option it knows."
      usage >&2
      exit 2
      ;;
  esac
  [ $# -eq 0 ] || shift
done
[ -n "$START" ] || START=${CLAUDE_PROJECT_DIR:-$PWD}

case "$MODE" in
  status) cmd_status ;;
  plan) cmd_plan ;;
  apply) cmd_apply ;;
  hook-session) hook_session 2>/dev/null || : ;;
  hook-subagent) hook_subagent 2>/dev/null || : ;;
  hook-pretooluse) hook_pretooluse 2>/dev/null || : ;;
  help | -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
exit 0
