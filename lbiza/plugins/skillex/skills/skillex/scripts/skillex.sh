#!/bin/sh
# The skillex skill's one script, for sh, git and tar alone.
#
# A project keeps a rubric of the skills in an upstream repository: one row for each skill, scored against the
# project, at the commit the upstream branch pointed to when the rubric was written. A skill the rubric says to
# adopt is copied into the project's .claude/skills/. This script supplies the facts and does the copying, and an
# agent does the judging: status and signals say where the project stands, catalog lists upstream's skills, score
# writes the rubric from the scores it is given, plan lists the copies and updates, and apply makes them.
#
# status, signals, catalog, plan and hook-session change nothing and exit 0. score and apply exit 0 when all went
# well, 1 when a step failed, and 2 when they refused to start.

set -u

PLUGIN="skillex"
SKILL="/$PLUGIN:skillex"
SOURCE=${SKILLEX_SOURCE:-https://github.com/anthropics/skills}
BRANCH=${SKILLEX_BRANCH:-main}
# The folder of the upstream repository whose subfolders are skills.
UP_DIR="skills"
RUBRIC_REL=".claude/skillex/rubric.md"
LOCK_REL=".claude/skillex/lock"
TAB=$(printf '\t')

# ------------------------------------------------------------------------------------------------ small tools

say() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$*" >&2; }

# Git for Windows brings cygpath with its sh, and no other system this script meets has it.
if command -v cygpath >/dev/null 2>&1; then ON_WINDOWS=1; else ON_WINDOWS=0; fi

# A call to the network is given ten seconds where the system has a timeout that takes a command.
if timeout 5 true >/dev/null 2>&1; then LIMIT="timeout 10"; else LIMIT=; fi

canon() { (CDPATH= cd -- "$1" 2>/dev/null && pwd -P); }

native() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -m "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

posix() {
  if [ "$ON_WINDOWS" = 1 ]; then cygpath -u "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi
}

fold() {
  if [ "$ON_WINDOWS" = 1 ]; then printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; else printf '%s' "$1"; fi
}

short() { printf '%s\n' "$1" | cut -c1-7; }
join_lines() { tr '\n' ' ' | sed 's/ *$//'; }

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

make_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/skillex.XXXXXX" 2>/dev/null) || return 1
  # git reads these paths from its options and its environment, so they are in the system's own form.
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

# resolve START: which project START belongs to. It sets P_STATE to project, or to the reason there is none, and
# for a project P_MAIN, its root: the main checkout, also when START is in a worktree.
resolve() {
  P_STATE=not-a-repository
  P_REASON=
  P_MAIN=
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
  # A start inside .claude/ may be inside that directory's own repository. The project is the repository around it.
  r_turn=0
  while [ "${r_top##*/}" = ".claude" ] && [ -n "${r_top%/*}" ] && [ "$r_turn" -lt 4 ]; do
    r_up=$(git -C "${r_top%/*}" rev-parse --show-toplevel 2>/dev/null) || r_up=
    [ -n "$r_up" ] || break
    r_top=$r_up
    r_turn=$((r_turn + 1))
  done
  P_MAIN=$r_top
  # A linked worktree keeps its repository data in the main checkout, and the project is that checkout.
  r_common=$(git -C "$r_top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || r_common=
  case "$r_common" in
    */.git)
      r_main=$(git -C "${r_common%/.git}" rev-parse --show-toplevel 2>/dev/null) || r_main=
      [ -z "$r_main" ] || P_MAIN=$r_main
      ;;
  esac
  r_cmain=$(fold "$(canon "$P_MAIN")")
  r_home=$(fold "$(canon "${HOME:-/nonexistent}")")
  r_glob=$(fold "$(canon "${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}")")
  if [ -n "$r_home" ] && [ "$r_cmain" = "$r_home" ]; then
    P_STATE=home-directory
    P_REASON="the repository's root is the home directory"
    return 0
  fi
  if [ -n "$r_glob" ]; then
    case "$r_cmain/" in
      "${r_glob%/}"/*)
        P_STATE=global-config-dir
        P_REASON="the repository lies in Claude Code's own directory"
        return 0
        ;;
    esac
  fi
  if [ "${P_MAIN##*/}" = ".claude" ]; then
    P_REASON="this .claude repository has no repository around it"
    return 0
  fi
  P_STATE=project
  C_DIR="$P_MAIN/.claude"
  if [ -L "$C_DIR" ]; then
    C_KIND=symlink
  elif [ ! -e "$C_DIR" ]; then
    C_KIND=missing
  elif [ ! -d "$C_DIR" ]; then
    C_KIND=file
  else
    C_KIND=plain
    if [ -e "$C_DIR/.git" ]; then
      r_ctop=$(git -C "$C_DIR" rev-parse --show-toplevel 2>/dev/null) || r_ctop=
      if [ -n "$r_ctop" ] && [ "$(fold "$(canon "$r_ctop")")" = "$(fold "$(canon "$C_DIR")")" ]; then
        C_KIND=repository
      fi
    fi
  fi
}

# writable: .claude is a directory this script may write under, or may make.
writable() {
  case "$C_KIND" in symlink | file) return 1 ;; esac
  return 0
}

# ---------------------------------------------------------------------------------------------------- upstream

# upstream_head: the commit the upstream branch points to, or nothing when upstream cannot be reached.
upstream_head() {
  uh_out=$(GIT_TERMINAL_PROMPT=0 $LIMIT git ls-remote "$SOURCE" "refs/heads/$BRANCH" 2>/dev/null) || uh_out=
  printf '%s\n' "$uh_out" | awk 'NR == 1 && $1 ~ /^[0-9a-f]+$/ { print $1 }'
}

ugit() { git --git-dir="$U_GIT" -c core.quotePath=false -c core.autocrlf=false "$@"; }

# fetch_upstream: a copy of the upstream branch's newest commit. It sets U_GIT and U_COMMIT, and writes one line
# for each skill to $TMPD/up: name, tree, files, files that hold code, and whether it can be copied (ok or
# unsupported). The copy is made anew each time, in the temporary directory, unless
# SKILLEX_CACHE names a directory to keep it in.
fetch_upstream() {
  if [ -n "${SKILLEX_CACHE:-}" ]; then
    U_GIT=$(native "$SKILLEX_CACHE")
  else
    U_GIT="$TMPD/upstream.git"
  fi
  if [ -d "$U_GIT/objects" ]; then
    GIT_TERMINAL_PROMPT=0 git --git-dir="$U_GIT" fetch -q --depth 1 "$SOURCE" \
      "+refs/heads/$BRANCH:refs/heads/$BRANCH" >/dev/null 2>&1 || return 1
  else
    mkdir -p "$(dirname -- "$U_GIT")" 2>/dev/null
    GIT_TERMINAL_PROMPT=0 git clone -q --bare --depth 1 --single-branch --branch "$BRANCH" "$SOURCE" "$U_GIT" \
      >/dev/null 2>&1 || return 1
  fi
  U_COMMIT=$(ugit rev-parse --verify -q "refs/heads/$BRANCH^{commit}" 2>/dev/null) || return 1
  ugit ls-tree "$U_COMMIT:$UP_DIR" 2>/dev/null |
    awk -F "$TAB" '{ split($1, m, " "); if (m[2] == "tree") print $2 "\t" m[3] }' > "$TMPD/trees"
  ugit ls-tree -r "$U_COMMIT:$UP_DIR" 2>/dev/null > "$TMPD/files"
  awk -F "$TAB" '
    FILENAME == ARGV[1] { tree[$1] = $2; next }
    {
      split($1, m, " ")
      n = split($2, p, "/")
      if (n < 2) next
      s = p[1]
      files[s]++
      if (n == 2 && p[2] == "SKILL.md") has[s] = 1
      if ($2 ~ /\.(py|sh|bash|js|mjs|cjs|ts|rb|pl|php|ps1|bat|cmd)$/) code[s]++
      if (m[1] == "120000" || m[1] == "160000") bad[s] = 1
    }
    END {
      for (s in has) {
        if (s !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ || !(s in tree)) continue
        printf "%s\t%s\t%d\t%d\t%s\n", s, tree[s], files[s], code[s], (s in bad) ? "unsupported" : "ok"
      }
    }' "$TMPD/trees" "$TMPD/files" | sort > "$TMPD/up"
  [ -s "$TMPD/up" ]
}

no_upstream() {
  warn "skillex: $SOURCE could not be read at branch $BRANCH, or it holds no skill under $UP_DIR/. Nothing was changed."
  exit 1
}

# up_field NAME N: field N of NAME's line in $TMPD/up. Nothing when upstream has no such skill.
up_field() { awk -F "$TAB" -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$TMPD/up"; }

# description NAME: the description in the frontmatter of NAME's SKILL.md, on one line.
description() {
  ugit show "$U_COMMIT:$UP_DIR/$1/SKILL.md" 2>/dev/null | awk '
    { sub(/\r$/, "") }
    NR == 1 && $0 !~ /^---[ \t]*$/ { exit }
    NR == 1 { next }
    /^---[ \t]*$/ { exit }
    on && /^[ \t]/ { t = $0; sub(/^[ \t]+/, "", t); out = out (out == "" ? "" : " ") t; next }
    on { on = 0 }
    /^description:/ {
      t = $0
      sub(/^description:[ \t]*/, "", t)
      if (t ~ /^[>|][+-]?[ \t]*$/) t = ""
      out = t
      on = 1
    }
    END {
      if (out ~ /^".*"$/ || out ~ /^\047.*\047$/) out = substr(out, 2, length(out) - 2)
      if (length(out) > 700) out = substr(out, 1, 700) " ..."
      print out
    }'
}

# ------------------------------------------------------------------------------------- the rubric and the lock

# rubric_load: the project's rubric. It sets R_COMMIT, the commit the rubric was written at, and writes one line
# for each row to $TMPD/rubric: name, score, verdict, tree, reason.
rubric_load() {
  R_FILE="$P_MAIN/$RUBRIC_REL"
  R_COMMIT=
  : > "$TMPD/rubric"
  [ -f "$R_FILE" ] || return 0
  R_COMMIT=$(tr -d '\r' < "$R_FILE" | sed -n 's/^- Commit: *\([0-9a-f]\{7,64\}\).*/\1/p' | head -n 1)
  tr -d '\r' < "$R_FILE" | awk -F '|' '
    NF >= 7 {
      for (i = 2; i <= 5; i++) gsub(/^ +| +$/, "", $i)
      if ($2 == "Skill" || $2 ~ /^-+$/) next
      r = $6
      for (i = 7; i < NF; i++) r = r "|" $i
      gsub(/^ +| +$/, "", r)
      printf "%s\t%s\t%s\t%s\t%s\n", $2, $3, $4, $5, r
    }' > "$TMPD/rubric"
}

# rubric_write FILE: the rubric, from lines of name, score, verdict, tree, reason.
rubric_write() {
  mkdir -p "$P_MAIN/${RUBRIC_REL%/*}" || return 1
  {
    say "# Skill rubric"
    say ""
    say "Each skill of the upstream repository, scored against this project. The $PLUGIN plugin's \`score\` command"
    say "writes this file, so a row is changed through it and not by hand. A verdict of \`adopt\` is what \`plan\`"
    say "lists for copying into \`.claude/skills/\`; \`unscored\` marks a skill that is new or that changed upstream."
    say ""
    say "- Source: $SOURCE"
    say "- Branch: $BRANCH"
    say "- Commit: $U_COMMIT"
    say "- Written: $(date -u +%Y-%m-%d)"
    say ""
    say "| Skill | Score | Verdict | Tree | Reason |"
    say "|---|---|---|---|---|"
    awk -F "$TAB" '{ printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5 }' "$1"
  } > "$P_MAIN/$RUBRIC_REL"
}

# lock_load: the skills this project adopted, one line each in $TMPD/lock: name, commit, tree, digest.
lock_load() {
  : > "$TMPD/lock"
  [ -f "$P_MAIN/$LOCK_REL" ] || return 0
  tr -d '\r' < "$P_MAIN/$LOCK_REL" | grep -v '^#' | grep . > "$TMPD/lock" || :
}

lock_field() { awk -F "$TAB" -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$TMPD/lock"; }

lock_write() {
  mkdir -p "$P_MAIN/${LOCK_REL%/*}" || return 1
  {
    say "# The skills this project adopted from $SOURCE, written by the $PLUGIN plugin's apply command."
    say "# name, the upstream commit and tree it was copied at, and a digest of the copy as it was made."
    sort "$TMPD/lock"
  } > "$P_MAIN/$LOCK_REL"
}

# lock_set NAME COMMIT TREE DIGEST, and lock_drop NAME.
lock_drop() {
  awk -F "$TAB" -v n="$1" '$1 != n' "$TMPD/lock" > "$TMPD/lock.new" && mv "$TMPD/lock.new" "$TMPD/lock"
}
lock_set() {
  lock_drop "$1" || return 1
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$TMPD/lock"
}

# digest DIR: one hash of every file's path and content under DIR. Line endings are read as line feeds and file
# modes are left out, so the same skill gives the same digest on every system.
digest() {
  dg_git="$TMPD/hash/.git"
  if [ ! -d "$dg_git" ]; then
    git init -q "$TMPD/hash" >/dev/null 2>&1 || return 1
    : > "$TMPD/noexclude"
  fi
  rm -f "$TMPD/hash.index"
  (
    cd "$1" 2>/dev/null || exit 1
    GIT_DIR="$dg_git" GIT_WORK_TREE=. GIT_INDEX_FILE="$TMPD/hash.index" \
      git -c core.autocrlf=input -c core.safecrlf=false -c core.fileMode=false \
      -c core.excludesFile="$TMPD/noexclude" add -A -f . >/dev/null 2>&1 || exit 1
    GIT_DIR="$dg_git" GIT_WORK_TREE=. GIT_INDEX_FILE="$TMPD/hash.index" \
      git -c core.quotePath=false ls-files -s
  ) < /dev/null | sed -e 's/^[0-9]* //' -e "s/ [0-9]$TAB/$TAB/" | git hash-object --stdin
}

# adoption NAME: what became of an adopted skill: yes, removed, edited, behind, or edited,behind. It reads
# $TMPD/up, so upstream has been fetched.
adoption() {
  ad_tree=$(lock_field "$1" 3)
  if [ -z "$ad_tree" ]; then
    say no
    return 0
  fi
  if [ ! -d "$C_DIR/skills/$1" ]; then
    say removed
    return 0
  fi
  ad_out=
  [ "$(digest "$C_DIR/skills/$1")" = "$(lock_field "$1" 4)" ] || ad_out=edited
  ad_up=$(up_field "$1" 2)
  if [ -n "$ad_up" ] && [ "$ad_up" != "$ad_tree" ]; then ad_out="${ad_out:+$ad_out,}behind"; fi
  say "${ad_out:-yes}"
}

# commit_claude MESSAGE PATH...: those paths, committed in .claude's repository and nothing else with them.
commit_claude() {
  cc_msg=$1
  shift
  set -- $(for cc_p in "$@"; do
    if [ -e "$C_DIR/$cc_p" ] || git -C "$C_DIR" ls-files --error-unmatch -- "$cc_p" >/dev/null 2>&1; then
      printf '%s\n' "$cc_p"
    fi
  done)
  [ $# -gt 0 ] || return 0
  git -C "$C_DIR" add -A -f -- "$@" >/dev/null 2>&1 || return 1
  if git -C "$C_DIR" diff --cached --quiet -- "$@" 2>/dev/null; then return 0; fi
  git -C "$C_DIR" commit -q -m "$cc_msg" -- "$@" >/dev/null 2>&1
}

# --------------------------------------------------------------------------------------------------- the commands

# need_project: the commands after status stop here when there is no project.
need_project() {
  resolve "$START"
  if [ "$P_STATE" != project ]; then
    say "state: $P_STATE ($P_REASON)"
    say "This is not a project, so there is no rubric to keep here."
    exit 0
  fi
}

cmd_status() {
  resolve "$START"
  say "state=$P_STATE"
  say "reason=$P_REASON"
  [ "$P_STATE" = project ] || return 0
  make_tmp || no_tmp
  say "project=$(native "$P_MAIN")"
  say "claude_dir=$C_KIND"
  say "source=$SOURCE"
  say "branch=$BRANCH"
  cs_head=$(upstream_head)
  say "upstream=${cs_head:-unreachable}"
  rubric_load
  say "rubric_commit=${R_COMMIT:-none}"
  if [ -z "$R_COMMIT" ]; then
    say "rubric=none"
  elif [ -z "$cs_head" ]; then
    say "rubric=unknown"
  elif [ "$cs_head" = "$R_COMMIT" ]; then
    say "rubric=current"
  else
    say "rubric=behind"
  fi
  say "unscored=$(awk -F "$TAB" '$3 == "unscored" { print $1 }' "$TMPD/rubric" | join_lines)"
  lock_load
  say "adopted=$(cut -f1 "$TMPD/lock" | join_lines)"
  cs_edited=
  cs_removed=
  while IFS="$TAB" read -r cs_n cs_c cs_t cs_d <&3; do
    if [ ! -d "$C_DIR/skills/$cs_n" ]; then
      cs_removed="$cs_removed $cs_n"
    elif [ "$(digest "$C_DIR/skills/$cs_n")" != "$cs_d" ]; then
      cs_edited="$cs_edited $cs_n"
    fi
  done 3< "$TMPD/lock"
  say "edited=${cs_edited# }"
  say "removed=${cs_removed# }"
}

# What an agent scores a skill against: what the project's repository tracks, and the skills it has already.
cmd_signals() {
  need_project
  say "project=$(native "$P_MAIN")"
  say "tracked_files=$(git -C "$P_MAIN" ls-files 2>/dev/null | grep -c . || :)"
  say "extensions=$(git -C "$P_MAIN" -c core.quotePath=false ls-files 2>/dev/null | awk '
    {
      n = split($0, p, "/")
      b = p[n]
      e = "(none)"
      if (match(b, /\.[A-Za-z0-9_+-]+$/) && RSTART > 1) e = tolower(substr(b, RSTART + 1))
      c[e]++
    }
    END { for (e in c) printf "%d %s\n", c[e], e }' | sort -k1,1nr -k2,2 | head -n 30 |
    awk '{ printf "%s%s:%s", (NR > 1 ? " " : ""), $2, $1 }')"
  say "manifests=$(git -C "$P_MAIN" -c core.quotePath=false ls-files 2>/dev/null | awk '
    {
      n = split($0, p, "/")
      b = p[n]
      if (b ~ /^(package\.json|pyproject\.toml|requirements.*\.txt|setup\.py|Pipfile|Cargo\.toml|go\.mod|pom\.xml|build\.gradle(\.kts)?|Gemfile|composer\.json|Dockerfile|docker-compose\.ya?ml|Makefile|CMakeLists\.txt|\.mcp\.json|tsconfig\.json|deno\.json)$/ || b ~ /\.(csproj|fsproj|sln|tf)$/) print
    }' | head -n 40 | join_lines)"
  cg_skills=
  if [ -d "$C_DIR/skills" ]; then
    for cg_f in "$C_DIR"/skills/*/SKILL.md; do
      [ -f "$cg_f" ] || continue
      cg_d=${cg_f%/SKILL.md}
      cg_skills="$cg_skills ${cg_d##*/}"
    done
  fi
  say "project_skills=${cg_skills# }"
}

cmd_catalog() {
  need_project
  make_tmp || no_tmp
  fetch_upstream || no_upstream
  rubric_load
  lock_load
  say "source=$SOURCE"
  say "branch=$BRANCH"
  say "commit=$U_COMMIT"
  say "rubric_commit=${R_COMMIT:-none}"
  say "skills=$(grep -c . "$TMPD/up")"
  while IFS="$TAB" read -r cc_n cc_tree cc_files cc_code cc_kind <&3; do
    cc_row=$(awk -F "$TAB" -v n="$cc_n" '$1 == n { print $2 "\t" $3 "\t" $4; exit }' "$TMPD/rubric")
    if [ -z "$cc_row" ]; then
      cc_state=new
    else
      cc_score=${cc_row%%"$TAB"*}
      cc_rest=${cc_row#*"$TAB"}
      cc_verdict=${cc_rest%%"$TAB"*}
      cc_rtree=${cc_rest#*"$TAB"}
      if [ "$cc_verdict" = unscored ]; then
        cc_state=unscored
      elif [ "$cc_rtree" = "$cc_tree" ]; then
        cc_state="current ($cc_verdict $cc_score)"
      else
        cc_state="stale (was $cc_verdict $cc_score)"
      fi
    fi
    say ""
    say "skill=$cc_n"
    say "  tree=$cc_tree"
    say "  files=$cc_files code_files=$cc_code"
    [ "$cc_kind" = ok ] || say "  copyable=no (it holds a symbolic link or a submodule)"
    say "  rubric=$cc_state"
    say "  adopted=$(adoption "$cc_n")"
    say "  description=$(description "$cc_n" < /dev/null)"
  done 3< "$TMPD/up"
  cc_gone=$(awk -F "$TAB" 'FILENAME == ARGV[1] { up[$1] = 1; next } !($1 in up) { print $1 }' "$TMPD/up" "$TMPD/rubric" | join_lines)
  [ -z "$cc_gone" ] || {
    say ""
    say "gone_upstream=$cc_gone"
  }
}

# score reads lines of "name score verdict reason" and writes the rubric at upstream's newest commit. A skill it is
# given no line for keeps its row when its tree is the one that row was scored at, and is marked unscored when not.
cmd_score() {
  need_project
  if ! writable; then
    warn "score: .claude is a $C_KIND, which skillex leaves as it is. Nothing was changed."
    exit 2
  fi
  make_tmp || no_tmp
  cat > "$TMPD/stdin" 2>/dev/null || :
  fetch_upstream || no_upstream
  if [ -n "$WANT_COMMIT" ] && [ "$WANT_COMMIT" != "$U_COMMIT" ]; then
    warn "score: upstream is now at $U_COMMIT, not $WANT_COMMIT, so it moved since the catalog was read. Run catalog again. Nothing was changed."
    exit 2
  fi
  : > "$TMPD/in"
  sc_line=0
  while read -r sc_n sc_s sc_v sc_r || [ -n "$sc_n" ]; do
    sc_line=$((sc_line + 1))
    case "$sc_n" in '' | '#'*) continue ;; esac
    sc_bad=
    [ -n "$(up_field "$sc_n" 1)" ] || sc_bad="upstream has no skill named $sc_n"
    case "$sc_s" in [0-9] | 10) ;; *) sc_bad="${sc_bad:-the score is a whole number from 0 to 10, not '$sc_s'}" ;; esac
    case "$sc_v" in adopt | skip) ;; *) sc_bad="${sc_bad:-the verdict is adopt or skip, not '$sc_v'}" ;; esac
    [ -n "$sc_r" ] || sc_bad="${sc_bad:-a row needs a reason}"
    if [ -n "$sc_bad" ]; then
      warn "score: line $sc_line: $sc_bad. Nothing was changed."
      exit 2
    fi
    printf '%s\t%s\t%s\t%s\n' "$sc_n" "$sc_s" "$sc_v" "$(printf '%s' "$sc_r" | tr '|\t\r' '/  ')" >> "$TMPD/in"
  done < "$TMPD/stdin"
  rubric_load
  awk -F "$TAB" '
    BEGIN { OFS = "\t" }
    FILENAME == ARGV[1] { ns[$1] = $2; nv[$1] = $3; nr[$1] = $4; next }
    FILENAME == ARGV[2] { os[$1] = $2; ov[$1] = $3; ot[$1] = $4; orr[$1] = $5; next }
    {
      n = $1
      t = $2
      if (n in ns) print n, ns[n], nv[n], t, nr[n]
      else if ((n in ot) && ot[n] == t) print n, os[n], ov[n], t, orr[n]
      else if (n in ot) print n, "-", "unscored", t, "it changed upstream since it was scored" (ov[n] == "unscored" ? "" : " (it was " ov[n] " " os[n] ")")
      else print n, "-", "unscored", t, "it is new upstream and not scored yet"
    }' "$TMPD/in" "$TMPD/rubric" "$TMPD/up" > "$TMPD/new"
  if ! rubric_write "$TMPD/new"; then
    warn "score: $RUBRIC_REL could not be written."
    exit 1
  fi
  say "rubric: $(native "$P_MAIN/$RUBRIC_REL")"
  say "commit=$U_COMMIT"
  say "scored=$(grep -c . "$TMPD/in" || :)"
  say "adopt=$(awk -F "$TAB" '$3 == "adopt" { print $1 }' "$TMPD/new" | join_lines)"
  say "unscored=$(awk -F "$TAB" '$3 == "unscored" { print $1 }' "$TMPD/new" | join_lines)"
  if [ "$C_KIND" = repository ]; then
    if commit_claude "skillex: the rubric at $(short "$U_COMMIT")" "skillex/rubric.md"; then
      say "committed in .claude's repository"
    else
      say "not committed: git refused the commit in .claude's repository, so the file is left for a reader to commit"
    fi
  else
    say "not committed: .claude is not a repository of its own, so the file is left for a reader to commit"
  fi
}

# emit KIND ID TEXT: one line of the plan. KIND is A for an action and J for a matter left to judgment.
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$PLAN_FILE"; }

# build_plan: the plan, for a project whose rubric is at upstream's commit. It sets PLAN_ACTIONS and PLAN_ID.
build_plan() {
  : > "$PLAN_FILE"
  bp_at=$(short "$U_COMMIT")
  while IFS="$TAB" read -r bp_n bp_score bp_verdict bp_tree bp_reason <&3; do
    bp_dir="$C_DIR/skills/$bp_n"
    bp_was=$(lock_field "$bp_n" 3)
    if [ -z "$bp_was" ]; then
      [ "$bp_verdict" = adopt ] || continue
            if [ -e "$bp_dir" ]; then
        emit J "$bp_n" ".claude/skills/$bp_n/ exists and skillex did not put it there. It stays as it is: rename or remove it to adopt upstream's $bp_n."
      elif [ "$(up_field "$bp_n" 5)" != ok ]; then
        emit J "$bp_n" "$bp_n holds a symbolic link or a submodule, which skillex does not copy."
      else
        emit A "adopt:$bp_n" "copy $UP_DIR/$bp_n at $bp_at ($(up_field "$bp_n" 3) files, $(up_field "$bp_n" 4) of them code) to .claude/skills/$bp_n/"
      fi
      continue
    fi
    if [ ! -d "$bp_dir" ]; then
      emit A "forget:$bp_n" "drop $bp_n from the lock: .claude/skills/$bp_n/ is gone"
      continue
    fi
    bp_edited=no
    [ "$(digest "$bp_dir")" = "$(lock_field "$bp_n" 4)" ] || bp_edited=yes
    bp_from=$(short "$(lock_field "$bp_n" 2)")
    if [ "$bp_tree" = "$bp_was" ]; then
      [ "$bp_edited" = no ] ||
        emit J "$bp_n" "$bp_n was edited here since it was adopted at $bp_from. It stays as it is, and an update will not replace it."
      [ "$bp_verdict" != skip ] ||
        emit J "$bp_n" "The rubric now says skip for $bp_n, which is adopted. Removing .claude/skills/$bp_n/ is the user's to decide."
    elif [ "$bp_verdict" = unscored ]; then
      emit J "$bp_n" "$bp_n changed upstream since it was adopted at $bp_from, and the new version is not scored. Score it, then plan again."
    elif [ "$bp_verdict" = skip ]; then
      emit J "$bp_n" "$bp_n changed upstream and the rubric now says skip. The copy stays at $bp_from; removing it is the user's to decide."
    elif [ "$bp_edited" = yes ]; then
      emit J "$bp_n" "$bp_n changed upstream and was edited here since it was adopted at $bp_from. skillex does not replace an edited skill: the user merges the two, or removes the folder so that it can be adopted anew."
    else
      emit A "update:$bp_n" "replace .claude/skills/$bp_n/ (from $bp_from) with $UP_DIR/$bp_n at $bp_at"
    fi
  done 3< "$TMPD/rubric"
  while IFS="$TAB" read -r bp_n bp_c bp_t bp_d <&3; do
    [ -n "$(up_field "$bp_n" 1)" ] ||
      emit J "$bp_n" "$bp_n is adopted and is no longer upstream. The copy stays at $(short "$bp_c")."
  done 3< "$TMPD/lock"
  PLAN_ACTIONS=$(grep -c "^A$TAB" "$PLAN_FILE" || :)
  if [ "$PLAN_ACTIONS" -gt 0 ] && [ "$C_KIND" = repository ]; then
    emit A commit "commit what was copied and .claude/skillex/ in .claude's repository"
  fi
  PLAN_ID=$({
    say "$U_COMMIT"
    cat "$PLAN_FILE"
  } | git hash-object --stdin | cut -c1-12)
}

# ready: the project, upstream, the rubric and the lock, for plan and apply. It says why and returns 1 when the
# rubric is not at upstream's commit, since a plan is made from a rubric that is.
ready() {
  fetch_upstream || no_upstream
  rubric_load
  lock_load
  if [ -z "$R_COMMIT" ]; then
    NOT_READY="This project has no rubric yet. Run catalog and signals, score each skill, then plan again."
    return 1
  fi
  if [ "$R_COMMIT" != "$U_COMMIT" ]; then
    NOT_READY="The rubric is at $(short "$R_COMMIT") and upstream is at $(short "$U_COMMIT"). Run catalog, score what it lists as stale or new, then plan again."
    return 1
  fi
}

cmd_plan() {
  need_project
  make_tmp || no_tmp
  say "project: $(native "$P_MAIN")"
  if ! ready; then
    say "upstream: $SOURCE, $BRANCH at $U_COMMIT"
    say "There is no plan: $NOT_READY"
    return 0
  fi
  say "upstream: $SOURCE, $BRANCH at $U_COMMIT"
  build_plan
  cp_un=$(awk -F "$TAB" '$3 == "unscored" { print $1 }' "$TMPD/rubric" | join_lines)
  [ -z "$cp_un" ] || say "not scored yet, so not planned: $cp_un"
  say ""
  if [ "$PLAN_ACTIONS" -eq 0 ]; then
    say "apply would do nothing: no skill is waiting to be copied or updated."
  else
    say "apply would, in this order:"
    awk -F "$TAB" '$1 == "A" { printf "  %d. [%s] %s\n", ++i, $2, $3 }' "$PLAN_FILE"
    case "$C_KIND" in
      repository) ;;
      *) say "  .claude is not a repository of its own, so what is copied is left uncommitted for a reader to commit." ;;
    esac
  fi
  if grep -q "^J$TAB" "$PLAN_FILE"; then
    say "left to judgment, which apply never touches:"
    awk -F "$TAB" '$1 == "J" { printf "  - %s\n", $3 }' "$PLAN_FILE"
  fi
  say ""
  say "plan: $PLAN_ID"
}

# copy_skill NAME: upstream's NAME, in place of whatever .claude/skills/NAME holds, and its line in the lock.
copy_skill() {
  ck_dest="$C_DIR/skills/$1"
  ck_new="$C_DIR/skills/.skillex-new-$1"
  rm -rf "$ck_new"
  mkdir -p "$ck_new" || {
    FAIL="$ck_new could not be made"
    return 1
  }
  ugit archive --format=tar "$U_COMMIT:$UP_DIR/$1" 2>/dev/null | tar -x -f - -C "$ck_new" 2>/dev/null
  if [ ! -f "$ck_new/SKILL.md" ]; then
    rm -rf "$ck_new"
    FAIL="$UP_DIR/$1 could not be unpacked"
    return 1
  fi
  rm -rf "$ck_dest" && mv "$ck_new" "$ck_dest" || {
    FAIL=".claude/skills/$1 could not be replaced"
    return 1
  }
  ck_digest=$(digest "$ck_dest") || ck_digest=
  if [ -z "$ck_digest" ]; then
    FAIL="the copy of $1 could not be hashed"
    return 1
  fi
  lock_set "$1" "$U_COMMIT" "$(up_field "$1" 2)" "$ck_digest" && lock_write || {
    FAIL="$LOCK_REL could not be written"
    return 1
  }
  DONE_PATHS="$DONE_PATHS skills/$1"
}

run_action() {
  FAIL=
  case "$1" in
    adopt:*)
      copy_skill "${1#adopt:}" || return 1
      DONE_WHAT="${DONE_WHAT:+$DONE_WHAT, }adopt ${1#adopt:}"
      ;;
    update:*)
      copy_skill "${1#update:}" || return 1
      DONE_WHAT="${DONE_WHAT:+$DONE_WHAT, }update ${1#update:}"
      ;;
    forget:*)
      lock_drop "${1#forget:}" && lock_write || {
        FAIL="$LOCK_REL could not be written"
        return 1
      }
      DONE_PATHS="$DONE_PATHS skills/${1#forget:}"
      DONE_WHAT="${DONE_WHAT:+$DONE_WHAT, }forget ${1#forget:}"
      ;;
    commit)
      [ -n "$DONE_WHAT" ] || return 0
      # shellcheck disable=SC2086
      commit_claude "skillex: $DONE_WHAT at $(short "$U_COMMIT")" skillex $DONE_PATHS || {
        FAIL="git refused the commit in .claude's repository, so what was copied is left uncommitted"
        return 1
      }
      ;;
    *)
      FAIL="the plan holds no such action"
      return 1
      ;;
  esac
}

cmd_apply() {
  resolve "$START"
  if [ "$P_STATE" != project ]; then
    warn "apply: $P_STATE ($P_REASON). Nothing was changed."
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
    say "Nothing to do: no skill is waiting to be copied or updated."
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
  DONE_PATHS=
  DONE_WHAT=
  while IFS="$TAB" read -r ca_kind ca_id ca_text <&3; do
    [ "$ca_kind" = A ] || continue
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
  if [ -z "$DONE_WHAT" ]; then
    say "Nothing was copied."
  elif [ "$C_KIND" = repository ]; then
    say "Committed in .claude's repository: $DONE_WHAT."
  else
    say "Left uncommitted, since .claude is not a repository of its own: $DONE_WHAT."
  fi
}

# ------------------------------------------------------------------------------------------------------- the hook

# A session is told when upstream has moved past the project's rubric, or when the project has no rubric yet. It is
# told nothing when the rubric is current, when upstream cannot be reached, and outside a project.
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
  [ "$P_STATE" = project ] || return 0
  hs_commit=
  if [ -f "$P_MAIN/$RUBRIC_REL" ]; then
    hs_commit=$(tr -d '\r' < "$P_MAIN/$RUBRIC_REL" | sed -n 's/^- Commit: *\([0-9a-f]\{7,64\}\).*/\1/p' | head -n 1)
  fi
  if [ -z "$hs_commit" ]; then
    say "$PLUGIN: this project, $(native "$P_MAIN"), has no rubric of the skills in $SOURCE yet. The $SKILL skill scores each of them against the project and copies the ones worth having into .claude/skills/."
    return 0
  fi
  hs_head=$(upstream_head)
  [ -n "$hs_head" ] || return 0
  [ "$hs_head" != "$hs_commit" ] || return 0
  hs_adopted=
  if [ -f "$P_MAIN/$LOCK_REL" ]; then
    hs_adopted=$(tr -d '\r' < "$P_MAIN/$LOCK_REL" | grep -v '^#' | cut -f1 | join_lines)
  fi
  say "$PLUGIN: $SOURCE moved to $(short "$hs_head") on $BRANCH, and this project's rubric in $RUBRIC_REL was written at $(short "$hs_commit"). The $SKILL skill scores what changed and lists the updates.${hs_adopted:+ Adopted here: $hs_adopted.}"
}

# ----------------------------------------------------------------------------------------------------------- main

usage() {
  cat <<EOF
usage: sh skillex.sh <status|signals|catalog|score|plan|apply> [--project DIR] [--commit HASH] [--plan ID]

  status    where the project's rubric stands against upstream, as key=value lines
  signals   what the project's repository tracks, for scoring a skill against it
  catalog   every upstream skill at the newest commit, and what the rubric says of each
  score     write the rubric from lines of "name score verdict reason" on standard input.
            --commit HASH refuses when upstream is no longer at the commit the catalog named
  plan      the copies and updates apply would make, and the id that names them
  apply     those and no others: it needs --plan ID

DIR is the working directory when it is not given. The mode hook-session reads a hook's JSON on standard input.
SKILLEX_SOURCE and SKILLEX_BRANCH name another upstream, and SKILLEX_CACHE a directory to keep its copy in.
EOF
}

MODE=${1:-}
[ $# -eq 0 ] || shift
START=
WANT_PLAN=
WANT_COMMIT=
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
    --commit)
      WANT_COMMIT=${2:-}
      shift
      ;;
    *)
      warn "skillex: $1 is not an option it knows."
      usage >&2
      exit 2
      ;;
  esac
  [ $# -eq 0 ] || shift
done
[ -n "$START" ] || START=${CLAUDE_PROJECT_DIR:-$PWD}

case "$MODE" in
  status) cmd_status ;;
  signals) cmd_signals ;;
  catalog) cmd_catalog ;;
  score) cmd_score ;;
  plan) cmd_plan ;;
  apply) cmd_apply ;;
  hook-session) hook_session 2>/dev/null || : ;;
  help | -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
exit 0
