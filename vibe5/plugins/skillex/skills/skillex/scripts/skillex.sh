#!/bin/sh
# The skillex skill's one script, for sh and git alone.
#
# The active repo is the git repo being worked in. It keeps a rubric of the skills in an upstream repo: one row for
# each skill, assessed against the active repo, at the commit the upstream branch pointed to when the rubric was
# written. A skill the rubric says to clone is cloned with git into the active repo's .claude/skills/<name>/: a git
# repo of its own, whose origin is upstream and whose files are that skill's folder. This script supplies the facts
# and runs git, and an agent does the judging: status and signals say where the active repo stands, catalog lists
# upstream's skills, assess writes the rubric from the verdicts and transcripts it is given, plan lists the clones and
# pulls, and apply
# makes them.
#
# status, signals, catalog, plan and hook-session change nothing and exit 0. assess and apply exit 0 when all went
# well, 1 when a step failed, and 2 when they refused to start.

set -u

PLUGIN="skillex"
SKILL="/$PLUGIN:skillex"
SOURCE=${SKILLEX_SOURCE:-https://github.com/anthropics/skills}
BRANCH=${SKILLEX_BRANCH:-main}
# The folder of the upstream repo whose subfolders are skills.
UP_DIR="skills"
RUBRIC_REL=".claude/skillex/rubric.md"
# In a skill's clone: the ref that follows upstream's folder of that skill, and the branch that is checked out.
MIRROR="refs/skillex/upstream"
WORK_BRANCH="skill"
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

make_tmp() {
  TMPD=$(mktemp -d "${TMPDIR:-/tmp}/skillex.XXXXXX" 2>/dev/null) || return 1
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
  # A start under .claude/ may be inside a repo that .claude/ holds: .claude's own, or a skill's clone. The active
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

# upstream_head: the commit the upstream branch points to, or nothing when upstream cannot be reached.
upstream_head() {
  uh_out=$(GIT_TERMINAL_PROMPT=0 $LIMIT git ls-remote "$SOURCE" "refs/heads/$BRANCH" 2>/dev/null) || uh_out=
  printf '%s\n' "$uh_out" | awk 'NR == 1 && $1 ~ /^[0-9a-f]+$/ { print $1 }'
}

ugit() { git --git-dir="$U_GIT" -c core.quotePath=false "$@"; }

# cache_setting: the directory to keep the copy of upstream that catalog, assess, plan and apply read from, or
# nothing when no copy is kept. It is SKILLEX_CACHE: from the environment when it is set there, which is where
# Claude Code puts the env block of the active repo's .claude/settings.json and .claude/settings.local.json, and
# else read from those two files, the local one first. So the setting lives in the active repo's .claude/ and
# holds also where Claude Code did not load it: in a worktree, below the root, and outside a session.
cache_setting() {
  if [ -n "${SKILLEX_CACHE+set}" ]; then
    printf '%s\n' "$SKILLEX_CACHE"
    return 0
  fi
  for cs_f in "$C_DIR/settings.local.json" "$C_DIR/settings.json"; do
    [ -f "$cs_f" ] || continue
    HOOK_INPUT=$(tr -d '\r' < "$cs_f" 2>/dev/null) || continue
    case "$HOOK_INPUT" in
      *'"SKILLEX_CACHE"'*)
        json_get SKILLEX_CACHE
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

# fetch_upstream: the upstream branch's newest commit, to read from. It sets U_GIT and U_COMMIT, and writes one
# line for each skill to $TMPD/up: name, tree, files, and files that hold code. This copy is made anew each time,
# in the temporary directory, unless cache_setting names a directory to keep it in. It is not a skill's clone.
fetch_upstream() {
  fu_cache=$(cache_setting)
  if [ -n "$fu_cache" ]; then
    # A path that is not absolute is read from the active repo's root.
    is_abs "$fu_cache" || fu_cache="$A_ROOT/$fu_cache"
    U_GIT=$(native "$fu_cache")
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
    # A kept copy that lies inside a repo is left alone by that repo, as a skill's clone is.
    [ -z "$fu_cache" ] || exclude_path "$U_GIT" || :
  fi
  U_COMMIT=$(ugit rev-parse --verify -q "refs/heads/$BRANCH^{commit}" 2>/dev/null) || return 1
  ugit ls-tree "$U_COMMIT:$UP_DIR" 2>/dev/null |
    awk -F "$TAB" '{ split($1, m, " "); if (m[2] == "tree") print $2 "\t" m[3] }' > "$TMPD/trees"
  ugit ls-tree -r "$U_COMMIT:$UP_DIR" 2>/dev/null > "$TMPD/files"
  awk -F "$TAB" '
    FILENAME == ARGV[1] { tree[$1] = $2; next }
    {
      n = split($2, p, "/")
      if (n < 2) next
      s = p[1]
      files[s]++
      if (n == 2 && p[2] == "SKILL.md") has[s] = 1
      if ($2 ~ /\.(py|sh|bash|js|mjs|cjs|ts|rb|pl|php|ps1|bat|cmd)$/) code[s]++
    }
    END {
      for (s in has) {
        if (s !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ || !(s in tree)) continue
        printf "%s\t%s\t%d\t%d\n", s, tree[s], files[s], code[s]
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

# ------------------------------------------------------------------------------------------------- the rubric

# rubric_load: the active repo's rubric. It sets R_COMMIT, the commit the rubric was written at, writes one line for
# each skill to $TMPD/rubric: name, verdict, tree, and when it was assessed (or - where the rubric does not say), and
# writes each skill's transcript to $TMPD/tr/<name>. A rubric from before 0.4.0, a table of scores, is read too: a
# row's reason is its transcript, its score is let go, and its verdicts adopt and unscored are read as clone and
# unassessed.
rubric_load() {
  R_FILE="$A_ROOT/$RUBRIC_REL"
  R_COMMIT=
  : > "$TMPD/rubric"
  rm -rf "$TMPD/tr"
  mkdir -p "$TMPD/tr" || return 1
  [ -f "$R_FILE" ] || return 0
  R_COMMIT=$(tr -d '\r' < "$R_FILE" | sed -n 's/^- Commit: *\([0-9a-f]\{7,64\}\).*/\1/p' | head -n 1)
  tr -d '\r' < "$R_FILE" | awk -v dir="$TMPD/tr" '
    function good(n) { return n ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ }
    function flush() {
      if (name == "") return
      printf "%s\t%s\t%s\t%s\n", name, (verdict == "" ? "unassessed" : verdict), (tree == "" ? "-" : tree), (when == "" ? "-" : when)
      close(dir "/" name)
      name = ""
    }
    /^## / {
      flush()
      entries = 1
      n = $0
      sub(/^## +/, "", n)
      sub(/[ \t]+$/, "", n)
      if (!good(n)) next
      name = n
      verdict = ""
      tree = ""
      when = ""
      body = 0
      blanks = 0
      printf "" > (dir "/" name)
      next
    }
    name != "" && !body && /^- Verdict: / { verdict = $3; next }
    name != "" && !body && /^- Tree: / { tree = $3; next }
    name != "" && !body && /^- Assessed: / { when = $0; sub(/^- Assessed: +/, "", when); next }
    name != "" {
      if ($0 ~ /^[ \t]*$/) {
        if (body) blanks++
        next
      }
      while (blanks > 0) {
        print "" > (dir "/" name)
        blanks--
      }
      body = 1
      print > (dir "/" name)
      next
    }
    !entries {
      c = split($0, f, "|")
      if (c < 7) next
      for (i = 2; i <= 5; i++) gsub(/^ +| +$/, "", f[i])
      if (f[2] == "Skill" || f[2] ~ /^-+$/ || !good(f[2])) next
      v = f[4]
      if (v == "adopt") v = "clone"
      if (v == "unscored") v = "unassessed"
      r = f[6]
      for (i = 7; i < c; i++) r = r "|" f[i]
      gsub(/^ +| +$/, "", r)
      printf "%s\t%s\t%s\t-\n", f[2], v, (f[5] == "" ? "-" : f[5])
      print r > (dir "/" f[2])
      close(dir "/" f[2])
    }
    END { flush() }' > "$TMPD/rubric"
}

# rubric_field NAME N: field N of NAME's line in $TMPD/rubric. Nothing when the rubric has no such skill.
rubric_field() { awk -F "$TAB" -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$TMPD/rubric"; }

# rubric_write LIST DIR: the rubric, from LIST's lines of name, verdict, tree and when it was assessed, and from each
# skill's transcript in DIR/<name>.
rubric_write() {
  mkdir -p "$A_ROOT/${RUBRIC_REL%/*}" || return 1
  {
    say "# Skill rubric"
    say ""
    say "Each skill of the upstream repo, assessed against the active repo, which is the git repo this file is in."
    say "Under each skill is its verdict and a compressed transcript of the assessment, written for the agent that"
    say "assesses next: what was weighed, what was taken on trust, and what would change the verdict. That agent"
    say "reads it to tell whether the skill needs assessing again. The $PLUGIN plugin's \`assess\` command writes this"
    say "file, so an entry is changed through it and not by hand. A verdict of \`clone\` is what \`apply\` clones with"
    say "git into \`.claude/skills/\`; \`unassessed\` marks a skill that is new upstream, or that changed there since"
    say "its transcript was written."
    say ""
    say "- Source: $SOURCE"
    say "- Branch: $BRANCH"
    say "- Commit: $U_COMMIT"
    say "- Written: $(date -u +%Y-%m-%d)"
    while IFS="$TAB" read -r rw_n rw_v rw_t rw_w <&3; do
      say ""
      say "## $rw_n"
      say ""
      say "- Verdict: $rw_v"
      say "- Tree: $rw_t"
      [ "$rw_w" = - ] || say "- Assessed: $rw_w"
      say ""
      cat "$2/$rw_n" 2>/dev/null
    done 3< "$1"
  } > "$A_ROOT/$RUBRIC_REL"
}

# commit_claude MESSAGE PATH...: those paths, committed in .claude's repo and nothing else with them.
commit_claude() {
  cc_msg=$1
  shift
  git -C "$C_DIR" add -A -f -- "$@" >/dev/null 2>&1 || return 1
  if git -C "$C_DIR" diff --cached --quiet -- "$@" 2>/dev/null; then return 0; fi
  git -C "$C_DIR" commit -q -m "$cc_msg" -- "$@" >/dev/null 2>&1
}

# --------------------------------------------------------------------------------------------- a skill's clone

# A skill's clone is a git repo at .claude/skills/<name>/ that git clone made from upstream. Upstream keeps the
# skill in a folder, and Claude Code reads a skill from the root of .claude/skills/<name>/, so the clone's branch
# does not check out upstream's commit. It checks out a commit this script makes from that commit's tree of the
# skill's folder, and $MIRROR follows those commits: one for each upstream commit that changed the folder.

# is_clone NAME: .claude/skills/NAME is a repo of its own that this script cloned.
is_clone() {
  [ -e "$C_DIR/skills/$1/.git" ] || return 1
  is_top "$C_DIR/skills/$1" || return 1
  [ "$(git -C "$C_DIR/skills/$1" config --get skillex.path 2>/dev/null)" = "$UP_DIR/$1" ]
}

# clones: the name of each skill's clone, one to a line.
clones() {
  [ -d "$C_DIR/skills" ] || return 0
  for cl_d in "$C_DIR"/skills/*/; do
    [ -d "$cl_d" ] || continue
    cl_n=${cl_d%/}
    cl_n=${cl_n##*/}
    if is_clone "$cl_n"; then say "$cl_n"; fi
  done
}

# is_edited NAME: the clone holds work of its own: commits upstream does not have, or files changed since.
is_edited() {
  [ -n "$(git -C "$C_DIR/skills/$1" status --porcelain 2>/dev/null)" ] && return 0
  ie_n=$(git -C "$C_DIR/skills/$1" rev-list --count "$MIRROR..HEAD" 2>/dev/null) || ie_n=0
  [ "$ie_n" -gt 0 ]
}

# is_behind NAME: upstream's folder is not what the clone last merged. It reads $TMPD/up.
is_behind() {
  ib_up=$(up_field "$1" 2)
  [ -n "$ib_up" ] || return 1
  ib_have=$(git -C "$C_DIR/skills/$1" rev-parse -q --verify "$MIRROR^{tree}" 2>/dev/null) || ib_have=
  [ "$ib_have" = "$ib_up" ] || return 0
  ! git -C "$C_DIR/skills/$1" merge-base --is-ancestor "$MIRROR" HEAD 2>/dev/null
}

# cloned NAME: what .claude/skills/NAME is: no, foreign (there, and not this script's clone), yes, edited, behind,
# or edited,behind.
cloned() {
  if [ ! -e "$C_DIR/skills/$1" ]; then
    say no
  elif ! is_clone "$1"; then
    say foreign
  else
    cd_out=
    ! is_edited "$1" || cd_out=edited
    ! is_behind "$1" || cd_out="${cd_out:+$cd_out,}behind"
    say "${cd_out:-yes}"
  fi
}

# mirror_commit NAME COMMIT [PARENT]: a commit in NAME's clone whose tree is the skill's folder at upstream's
# COMMIT. Its author and its date come from nothing on this machine, so every machine makes the same commit.
mirror_commit() {
  mc_dir="$C_DIR/skills/$1"
  mc_tree=$(git -C "$mc_dir" rev-parse -q --verify "$2:$UP_DIR/$1" 2>/dev/null) || return 1
  mc_date=$(git -C "$mc_dir" log -1 --format=%cI "$2" 2>/dev/null) || return 1
  GIT_AUTHOR_NAME=$PLUGIN GIT_AUTHOR_EMAIL="$PLUGIN@localhost" GIT_AUTHOR_DATE=$mc_date \
    GIT_COMMITTER_NAME=$PLUGIN GIT_COMMITTER_EMAIL="$PLUGIN@localhost" GIT_COMMITTER_DATE=$mc_date \
    git -C "$mc_dir" commit-tree "$mc_tree" ${3:+-p "$3"} -m "$UP_DIR/$1 at $2" 2>/dev/null
}

# exclude_clone NAME: the repo that holds .claude/skills/ leaves NAME's clone alone, through one line in its
# .git/info/exclude. That repo is .claude's own where it has one, and the active repo where it does not.
exclude_clone() { exclude_path "$C_DIR/skills/$1"; }

# do_clone NAME: git clone of upstream into .claude/skills/NAME, with the skill's folder checked out at its root.
# The clone fetches upstream's newest commit alone, and no file's content but this skill's.
do_clone() {
  dc_dir="$C_DIR/skills/$1"
  mkdir -p "$C_DIR/skills" || {
    FAIL=".claude/skills/ could not be made"
    return 1
  }
  # Line endings are kept as upstream has them, on every system: a skill's scripts break with any other.
  if ! GIT_TERMINAL_PROMPT=0 git clone -q --no-checkout --depth 1 --single-branch --branch "$BRANCH" \
    --filter=blob:none -c core.autocrlf=false "$SOURCE" "$dc_dir" >/dev/null 2>&1; then
    rm -rf "$dc_dir"
    FAIL="git clone of $SOURCE failed"
    return 1
  fi
  dc_head=$(git -C "$dc_dir" rev-parse -q --verify "refs/remotes/origin/$BRANCH^{commit}" 2>/dev/null) || dc_head=
  if [ "$dc_head" != "$U_COMMIT" ]; then
    rm -rf "$dc_dir"
    FAIL="upstream moved to $(short "${dc_head:-unknown}") while the plan was applied: plan again"
    return 1
  fi
  dc_commit=$(mirror_commit "$1" "$dc_head") || dc_commit=
  if [ -z "$dc_commit" ] ||
    ! git -C "$dc_dir" update-ref "$MIRROR" "$dc_commit" 2>/dev/null ||
    ! git -C "$dc_dir" checkout -q -B "$WORK_BRANCH" "$dc_commit" >/dev/null 2>&1 ||
    [ ! -f "$dc_dir/SKILL.md" ]; then
    rm -rf "$dc_dir"
    FAIL="$UP_DIR/$1 could not be checked out of the clone"
    return 1
  fi
  # The branch git clone made points at upstream's whole tree, which is never checked out here.
  git -C "$dc_dir" branch -q -D "$BRANCH" >/dev/null 2>&1 || :
  git -C "$dc_dir" config skillex.path "$UP_DIR/$1"
  exclude_clone "$1" || :
}

# do_pull NAME: git fetch of upstream in NAME's clone, and a merge of the skill's folder as upstream now has it.
# Work the clone holds of its own is merged with it by git. A merge that conflicts is undone and left to a reader.
do_pull() {
  dp_dir="$C_DIR/skills/$1"
  if ! GIT_TERMINAL_PROMPT=0 git -C "$dp_dir" fetch -q --depth 1 origin \
    "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then
    FAIL="git fetch failed in .claude/skills/$1"
    return 1
  fi
  dp_head=$(git -C "$dp_dir" rev-parse -q --verify "refs/remotes/origin/$BRANCH^{commit}" 2>/dev/null) || dp_head=
  if [ "$dp_head" != "$U_COMMIT" ]; then
    FAIL="upstream moved to $(short "${dp_head:-unknown}") while the plan was applied: plan again"
    return 1
  fi
  dp_old=$(git -C "$dp_dir" rev-parse -q --verify "$MIRROR^{commit}" 2>/dev/null) || dp_old=
  dp_tree=$(git -C "$dp_dir" rev-parse -q --verify "$dp_head:$UP_DIR/$1" 2>/dev/null) || dp_tree=
  if [ -z "$dp_old" ] || [ -z "$dp_tree" ]; then
    FAIL=".claude/skills/$1 does not follow $UP_DIR/$1 any more"
    return 1
  fi
  if [ "$(git -C "$dp_dir" rev-parse -q --verify "$dp_old^{tree}" 2>/dev/null)" != "$dp_tree" ]; then
    dp_new=$(mirror_commit "$1" "$dp_head" "$dp_old") || dp_new=
    if [ -z "$dp_new" ] || ! git -C "$dp_dir" update-ref "$MIRROR" "$dp_new" 2>/dev/null; then
      FAIL="upstream's $UP_DIR/$1 could not be recorded in the clone"
      return 1
    fi
  fi
  if ! git -C "$dp_dir" -c user.name="$PLUGIN" -c user.email="$PLUGIN@localhost" \
    merge -q --no-edit -m "Merge $UP_DIR/$1 at $dp_head" "$MIRROR" >/dev/null 2>&1; then
    if git -C "$dp_dir" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
      git -C "$dp_dir" merge --abort >/dev/null 2>&1 || :
    fi
    FAIL="upstream's changes conflict with the work in .claude/skills/$1, which is as it was. To merge by hand: git -C .claude/skills/$1 merge $MIRROR"
    return 1
  fi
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
  if [ -z "$R_COMMIT" ]; then
    say "rubric=none"
  elif [ -z "$cs_head" ]; then
    say "rubric=unknown"
  elif [ "$cs_head" = "$R_COMMIT" ]; then
    say "rubric=current"
  else
    say "rubric=behind"
  fi
  say "unassessed=$(awk -F "$TAB" '$2 == "unassessed" { print $1 }' "$TMPD/rubric" | join_lines)"
  cs_clones=$(clones)
  say "cloned=$(printf '%s\n' "$cs_clones" | join_lines)"
  cs_edited=
  for cs_n in $cs_clones; do
    ! is_edited "$cs_n" || cs_edited="$cs_edited $cs_n"
  done
  say "edited=${cs_edited# }"
}

# What an agent assesses a skill against: what the active repo tracks, and the skills it has already.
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
    for cg_f in "$C_DIR"/skills/*/SKILL.md; do
      [ -f "$cg_f" ] || continue
      cg_d=${cg_f%/SKILL.md}
      cg_skills="$cg_skills ${cg_d##*/}"
    done
  fi
  say "skills_here=${cg_skills# }"
}

cmd_catalog() {
  need_repo
  make_tmp || no_tmp
  fetch_upstream || no_upstream
  rubric_load
  say "source=$SOURCE"
  say "branch=$BRANCH"
  say "commit=$U_COMMIT"
  say "rubric_commit=${R_COMMIT:-none}"
  say "skills=$(grep -c . "$TMPD/up")"
  while IFS="$TAB" read -r cc_n cc_tree cc_files cc_code <&3; do
    cc_verdict=$(rubric_field "$cc_n" 2)
    if [ -z "$cc_verdict" ]; then
      cc_state=new
    elif [ "$cc_verdict" = unassessed ]; then
      cc_state=unassessed
    elif [ "$(rubric_field "$cc_n" 3)" = "$cc_tree" ]; then
      cc_state="current ($cc_verdict)"
    else
      cc_state="stale (was $cc_verdict)"
    fi
    say ""
    say "skill=$cc_n"
    say "  tree=$cc_tree"
    say "  files=$cc_files code_files=$cc_code"
    say "  rubric=$cc_state"
    say "  cloned=$(cloned "$cc_n" < /dev/null)"
    say "  description=$(description "$cc_n" < /dev/null)"
    if [ -s "$TMPD/tr/$cc_n" ]; then
      cc_when=$(rubric_field "$cc_n" 4)
      if [ "${cc_when:--}" = - ]; then say "  transcript:"; else say "  transcript, assessed $cc_when:"; fi
      sed -e 's/^/  | /' -e 's/ *$//' "$TMPD/tr/$cc_n"
    fi
  done 3< "$TMPD/up"
  cc_gone=$(awk -F "$TAB" 'FILENAME == ARGV[1] { up[$1] = 1; next } !($1 in up) { print $1 }' "$TMPD/up" "$TMPD/rubric" | join_lines)
  [ -z "$cc_gone" ] || {
    say ""
    say "gone_upstream=$cc_gone"
  }
}

# assess reads entries on standard input and writes the rubric at upstream's newest commit. An entry is a line
# "## name: clone" or "## name: skip", and under it the transcript of that assessment: free text, compressed, for the
# agent that assesses next. A skill given no entry keeps the one it has when its tree is the one that entry was
# written at. When its tree changed, it is marked unassessed and keeps its transcript, so that the next assessment
# starts from it.
cmd_assess() {
  need_repo
  if ! writable; then
    warn "assess: .claude is a $C_KIND, which skillex leaves as it is. Nothing was changed."
    exit 2
  fi
  make_tmp || no_tmp
  cat > "$TMPD/stdin" 2>/dev/null || :
  fetch_upstream || no_upstream
  if [ -n "$WANT_COMMIT" ] && [ "$WANT_COMMIT" != "$U_COMMIT" ]; then
    warn "assess: upstream is now at $U_COMMIT, not $WANT_COMMIT, so it moved since the catalog was read. Run catalog again. Nothing was changed."
    exit 2
  fi
  mkdir -p "$TMPD/trn" "$TMPD/out" || no_tmp
  : > "$TMPD/err"
  tr -d '\r' < "$TMPD/stdin" | awk -v dir="$TMPD/trn" -v err="$TMPD/err" '
    function finish() {
      if (name == "") return
      if (!body) print "the entry for " name " has no transcript under it" > err
      close(dir "/" name)
      name = ""
    }
    /^## / {
      finish()
      started = 1
      h = $0
      sub(/^## +/, "", h)
      sub(/[ \t]+$/, "", h)
      c = split(h, p, /[ \t]*:[ \t]*/)
      if (c != 2 || p[1] !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) {
        print "line " NR ": an entry begins with a line \"## name: clone\" or \"## name: skip\"" > err
        next
      }
      if (p[2] != "clone" && p[2] != "skip") {
        print "line " NR ": the verdict is clone or skip, not " p[2] > err
        next
      }
      if (p[1] in seen) {
        print "line " NR ": " p[1] " has two entries" > err
        next
      }
      seen[p[1]] = 1
      name = p[1]
      body = 0
      blanks = 0
      printf "%s\t%s\n", name, p[2]
      printf "" > (dir "/" name)
      next
    }
    /^[ \t]*$/ {
      if (name != "" && body) blanks++
      next
    }
    name == "" {
      if (!started) print "line " NR ": text stands before the first line \"## name: verdict\"" > err
      next
    }
    {
      while (blanks > 0) {
        print "" > (dir "/" name)
        blanks--
      }
      body = 1
      print > (dir "/" name)
    }
    END { finish() }' > "$TMPD/in"
  while IFS="$TAB" read -r as_n as_v; do
    [ -n "$(up_field "$as_n" 1)" ] || say "upstream has no skill named $as_n" >> "$TMPD/err"
  done < "$TMPD/in"
  if [ -s "$TMPD/err" ]; then
    warn "assess: $(head -n 1 "$TMPD/err"). Nothing was changed."
    exit 2
  fi
  rubric_load
  : > "$TMPD/new"
  as_now="$(date -u +%Y-%m-%d) at $(short "$U_COMMIT")"
  while IFS="$TAB" read -r as_n as_tree as_files as_code <&3; do
    as_v=$(awk -F "$TAB" -v n="$as_n" '$1 == n { print $2; exit }' "$TMPD/in")
    as_old=$(rubric_field "$as_n" 2)
    as_was=$(rubric_field "$as_n" 3)
    as_when=$(rubric_field "$as_n" 4)
    if [ -n "$as_v" ]; then
      cp "$TMPD/trn/$as_n" "$TMPD/out/$as_n"
      as_when=$as_now
    elif [ -z "$as_old" ]; then
      say "It is new upstream and has not been assessed." > "$TMPD/out/$as_n"
      as_v=unassessed
      as_when=-
    elif [ "$as_was" = "$as_tree" ]; then
      cat "$TMPD/tr/$as_n" > "$TMPD/out/$as_n" 2>/dev/null
      as_v=$as_old
    else
      {
        if [ "$as_old" != unassessed ]; then
          say "It changed upstream since the assessment below, which said $as_old at tree $(short "$as_was"). Assess it again."
          say ""
        fi
        cat "$TMPD/tr/$as_n" 2>/dev/null
      } > "$TMPD/out/$as_n"
      as_v=unassessed
    fi
    printf '%s\t%s\t%s\t%s\n' "$as_n" "$as_v" "$as_tree" "${as_when:--}" >> "$TMPD/new"
  done 3< "$TMPD/up"
  if ! rubric_write "$TMPD/new" "$TMPD/out"; then
    warn "assess: $RUBRIC_REL could not be written."
    exit 1
  fi
  say "rubric: $(native "$A_ROOT/$RUBRIC_REL")"
  say "commit=$U_COMMIT"
  say "assessed=$(grep -c . "$TMPD/in" || :)"
  say "clone=$(awk -F "$TAB" '$2 == "clone" { print $1 }' "$TMPD/new" | join_lines)"
  say "unassessed=$(awk -F "$TAB" '$2 == "unassessed" { print $1 }' "$TMPD/new" | join_lines)"
  if [ "$C_KIND" = repo ]; then
    if commit_claude "skillex: the rubric at $(short "$U_COMMIT")" "skillex/rubric.md"; then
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

# build_plan: the plan, for an active repo whose rubric is at upstream's commit. It sets PLAN_ACTIONS and PLAN_ID.
build_plan() {
  : > "$PLAN_FILE"
  bp_at=$(short "$U_COMMIT")
  while IFS="$TAB" read -r bp_n bp_verdict bp_tree bp_when <&3; do
    bp_is=$(cloned "$bp_n" < /dev/null)
    case "$bp_verdict:$bp_is" in
      clone:no)
        emit A "clone:$bp_n" "git clone $SOURCE into .claude/skills/$bp_n/, with $UP_DIR/$bp_n at $bp_at ($(up_field "$bp_n" 3) files, $(up_field "$bp_n" 4) of them code) checked out at its root"
        ;;
      clone:foreign)
        emit J "$bp_n" ".claude/skills/$bp_n/ exists and is not a clone skillex made. It stays as it is: rename or remove it to clone upstream's $bp_n."
        ;;
      clone:behind)
        emit A "pull:$bp_n" "git fetch in .claude/skills/$bp_n/, and merge $UP_DIR/$bp_n at $bp_at"
        ;;
      clone:edited,behind)
        emit A "pull:$bp_n" "git fetch in .claude/skills/$bp_n/, and merge $UP_DIR/$bp_n at $bp_at with the work the clone holds of its own. A merge that conflicts is undone and reported."
        ;;
      skip:no | skip:foreign | unassessed:no | unassessed:foreign | clone:yes | clone:edited | unassessed:yes | unassessed:edited) ;;
      skip:*)
        emit J "$bp_n" "The rubric says skip for $bp_n, which is cloned. Removing .claude/skills/$bp_n/ is the user's to decide."
        ;;
      unassessed:*)
        emit J "$bp_n" "$bp_n changed upstream since its clone last merged it, and the new version is not assessed. Assess it, then plan again."
        ;;
    esac
  done 3< "$TMPD/rubric"
  for bp_n in $(clones); do
    [ -n "$(up_field "$bp_n" 1)" ] ||
      emit J "$bp_n" "$bp_n is cloned and is no longer upstream. Its clone stays as it is."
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
  if [ -z "$R_COMMIT" ]; then
    NOT_READY="The active repo has no rubric yet. Run catalog and signals, assess each skill, then plan again."
    return 1
  fi
  if [ "$R_COMMIT" != "$U_COMMIT" ]; then
    NOT_READY="The rubric is at $(short "$R_COMMIT") and upstream is at $(short "$U_COMMIT"). Run catalog, assess what it lists as stale, unassessed or new, then plan again."
    return 1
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
  cp_un=$(awk -F "$TAB" '$2 == "unassessed" { print $1 }' "$TMPD/rubric" | join_lines)
  [ -z "$cp_un" ] || say "not assessed yet, so not planned: $cp_un"
  say ""
  if [ "$PLAN_ACTIONS" -eq 0 ]; then
    say "apply would do nothing: no skill is waiting to be cloned or pulled."
  else
    say "apply would, in this order:"
    awk -F "$TAB" '$1 == "A" { printf "  %d. [%s] %s\n", ++i, $2, $3 }' "$PLAN_FILE"
    say "  Each clone is a git repo of its own, which the repo around it leaves alone through its .git/info/exclude."
  fi
  if grep -q "^J$TAB" "$PLAN_FILE"; then
    say "left to judgment, which apply never touches:"
    awk -F "$TAB" '$1 == "J" { printf "  - %s\n", $3 }' "$PLAN_FILE"
  fi
  say ""
  say "plan: $PLAN_ID"
}

run_action() {
  FAIL=
  case "$1" in
    clone:*) do_clone "${1#clone:}" ;;
    pull:*) do_pull "${1#pull:}" ;;
    *)
      FAIL="the plan holds no such action"
      return 1
      ;;
  esac
}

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
    say "Nothing to do: no skill is waiting to be cloned or pulled."
    return 0
  fi
  if [ "$WANT_NOW" = 1 ]; then
    say "plan $PLAN_ID:"
    awk -F "$TAB" '$1 == "A" { printf "  %d. [%s] %s\n", ++i, $2, $3 }' "$PLAN_FILE"
    if grep -q "^J$TAB" "$PLAN_FILE"; then
      say "left to judgment, which apply never touches:"
      awk -F "$TAB" '$1 == "J" { printf "  - %s\n", $3 }' "$PLAN_FILE"
    fi
    say ""
  elif [ -z "$WANT_PLAN" ]; then
    warn "apply: it needs --now, or --plan <id> with the id that plan printed. Nothing was changed."
    exit 2
  elif [ "$WANT_PLAN" != "$PLAN_ID" ]; then
    warn "apply: the plan is now $PLAN_ID, not $WANT_PLAN, so something changed since it was listed. Run plan again. Nothing was changed."
    exit 2
  fi
  ca_failed=0
  while IFS="$TAB" read -r ca_kind ca_id ca_text <&3; do
    [ "$ca_kind" = A ] || continue
    if run_action "$ca_id" < /dev/null; then
      say "done     $ca_id"
    else
      say "FAILED   $ca_id: $FAIL"
      ca_failed=1
    fi
  done 3< "$PLAN_FILE"
  say ""
  say "active repo: $(native "$A_ROOT")"
  say "cloned: $(clones | join_lines)"
  [ "$ca_failed" -eq 0 ] || exit 1
}

# ------------------------------------------------------------------------------------------------------- the hook

# A session is told when upstream has moved past the active repo's rubric, when the rubric says to clone a skill
# that is not cloned here, and when the active repo has no rubric yet. It is told nothing when the rubric is current
# and its clones are here, and where no repo is active. When upstream cannot be reached it is not told of a move.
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
  hs_commit=
  if [ -f "$A_ROOT/$RUBRIC_REL" ]; then
    hs_commit=$(tr -d '\r' < "$A_ROOT/$RUBRIC_REL" | sed -n 's/^- Commit: *\([0-9a-f]\{7,64\}\).*/\1/p' | head -n 1)
  fi
  if [ -z "$hs_commit" ]; then
    say "$PLUGIN: the active repo, $(native "$A_ROOT"), has no rubric of the skills in $SOURCE yet. The $SKILL skill assesses each of them against the active repo and clones the ones worth having into .claude/skills/."
    return 0
  fi
  # What the rubric says to clone and this checkout does not hold: a skill assessed a moment ago, or on another machine.
  hs_wait=$(tr -d '\r' < "$A_ROOT/$RUBRIC_REL" | awk '
    /^## / { entries = 1; n = $2; next }
    /^- Verdict: clone *$/ { if (n ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) print n; n = ""; next }
    !entries {
      c = split($0, f, "|")
      if (c < 7) next
      gsub(/ /, "", f[2])
      gsub(/ /, "", f[4])
      if ((f[4] == "clone" || f[4] == "adopt") && f[2] ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) print f[2]
    }' | while read -r hs_n; do
    [ -e "$C_DIR/skills/$hs_n" ] || printf '%s\n' "$hs_n"
  done | join_lines)
  [ -z "$hs_wait" ] ||
    say "$PLUGIN: the active repo's rubric says to clone $hs_wait, and .claude/skills/ does not hold that here yet. The $SKILL skill clones it: apply --now."
  hs_head=$(upstream_head)
  [ -n "$hs_head" ] || return 0
  [ "$hs_head" != "$hs_commit" ] || return 0
  hs_clones=$(clones | join_lines)
  say "$PLUGIN: $SOURCE moved to $(short "$hs_head") on $BRANCH, and the active repo's rubric in $RUBRIC_REL was written at $(short "$hs_commit"). The $SKILL skill assesses what changed and makes the pulls.${hs_clones:+ Cloned here: $hs_clones.}"
}

# ----------------------------------------------------------------------------------------------------------- main

usage() {
  cat <<EOF
usage: sh skillex.sh <status|signals|catalog|assess|plan|apply> [--repo DIR] [--commit HASH] [--now] [--plan ID]

  status    where the active repo's rubric stands against upstream, as key=value lines
  signals   what the active repo tracks, for assessing a skill against it
  catalog   every upstream skill at the newest commit, and what the rubric says of each
  assess    write the rubric from entries on standard input: a line "## name: clone" or "## name: skip",
            and under it the transcript of that assessment, for the agent that assesses next.
            --commit HASH refuses when upstream is no longer at the commit the catalog named
  plan      the git clones and pulls apply would make, and the id that names them
  apply     make them. --now makes what the plan holds as it stands and lists it first.
            --plan ID makes them only when the plan is still the one plan printed under that id

The active repo is the git repo DIR is in, and DIR is the working directory when it is not given. The mode
hook-session reads a hook's JSON on standard input. SKILLEX_SOURCE and SKILLEX_BRANCH name another upstream.
SKILLEX_CACHE names a directory to keep the copy that catalog, assess, plan and apply read from. It is set in the env
block of the active repo's .claude/settings.json or .claude/settings.local.json, and a path that is not absolute is
read from the active repo's root.
EOF
}

MODE=${1:-}
[ $# -eq 0 ] || shift
START=
WANT_PLAN=
WANT_COMMIT=
WANT_NOW=0
while [ $# -gt 0 ]; do
  case "$1" in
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
    --now) WANT_NOW=1 ;;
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
  assess) cmd_assess ;;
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
