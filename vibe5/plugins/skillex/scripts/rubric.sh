# The rubric that the skillex plugin's two skills share. Each skill's script sources this file: skills/skill/scripts/
# skill.sh, which keeps the part for the skills of an upstream repo, and skills/plugin/scripts/plugin.sh, which keeps
# the part for the plugins of an upstream catalog. Both clone with git into the active repo's .claude/skills/<name>/,
# so one file holds both parts, .claude/skillex/rubric.md, and each script writes its own part and leaves the other as
# it finds it:
#
#   # Rubric                     and a paragraph that says what the file is
#   ## Skills
#   - Source: URL, - Branch: NAME, - Commit: HASH, - Written: DATE
#   ### name                     an entry for each skill upstream holds
#   - Verdict: clone, skip or unassessed, - Tree: HASH, - Assessed: DATE at HASH, - Paths: GLOB...
#   the transcript of its assessment
#   ## Plugins
#   - Source:, - Branch:, - Commit:, - Written:, and - Far searched: HASH WORDS once the far entries were searched
#   ### name                     an entry for each near plugin, and for each far one that was assessed
#   - Verdict:, - Scope: near or far, - Key: HASH, - Assessed:, - Paths:
#   the transcript of its assessment
#
# The Paths of an entry whose verdict is clone are the paths of the active repo the clone is for, as globs. A turn
# that changes a file one of them matches and uses nothing of the clone is told so at its end, by plugin.sh hook-stop.
#
# This file also holds what both scripts check before they trust what the active repo holds: that no folder they write
# through is a symbolic link, who keeps the rubric's file, and that a kept copy of upstream is one they made.
#
# The script that sources this file defines say, canon, fold, posix, native and is_abs, and sets SOURCE, A_ROOT, C_DIR,
# C_KIND and TMPD before it calls a function here. It is sh, awk and git alone.

RUBRIC_REL=".claude/skillex/rubric.md"

# ------------------------------------------------------------------------------- what the active repo may have brought

# A repo that was cloned from somewhere brings whatever its tracked files hold, and the scripts read some of them: a
# settings file that names a kept copy, a rubric, and the folders under .claude/. So a path is not written through a
# symbolic link, a rubric the active repo tracks is said to have come with it, and a kept copy is read only when a
# script made it on this machine.

# link_in BASE REL: a folder on the way from BASE down to BASE/REL, or BASE/REL itself, is a symbolic link. It sets
# LINK to the first one, as a path from BASE.
link_in() {
  li_at=$1
  li_rest=$2
  LINK=
  while [ -n "$li_rest" ]; do
    li_at="$li_at/${li_rest%%/*}"
    case "$li_rest" in
      */*) li_rest=${li_rest#*/} ;;
      *) li_rest= ;;
    esac
    if [ -L "$li_at" ]; then
      LINK=${li_at#"$1"/}
      return 0
    fi
  done
  return 1
}

# kept_by REL: who keeps the file REL of the active repo, which is a rubric: active-repo when the active repo tracks
# it, so that it came with the repo, claude-repo when .claude's own repo tracks it, untracked when no repo does, and
# none when the file is not there.
kept_by() {
  if [ ! -f "$A_ROOT/$1" ]; then
    say none
  elif git -C "$A_ROOT" ls-files --error-unmatch -- "$1" >/dev/null 2>&1; then
    say active-repo
  elif [ "$C_KIND" = repo ] && git -C "$C_DIR" ls-files --error-unmatch -- "${1#.claude/}" >/dev/null 2>&1; then
    say claude-repo
  else
    say untracked
  fi
}

# kept_by_text WHO: what catalog prints for what kept_by said.
kept_by_text() {
  case "$1" in
    active-repo) say "tracked by the active repo, so it came with the repo" ;;
    claude-repo) say "tracked by .claude's repo" ;;
    *) say "$1" ;;
  esac
}

# The file a script writes into a copy of upstream that it keeps, and the file's first line. Its second line is the
# upstream the copy was made from, as the script names it, and its third is that upstream as git wrote it to the
# copy's config.
KEPT_MARK="skillex-kept"
KEPT_LINE="The skillex plugin made this copy of upstream, and it reads no kept copy that lacks this file."
# The names a kept copy's config may hold, which are the ones git clone writes to it. Any other name is one that
# could make git run a command or read another address, so a copy that holds one is not read.
KEPT_KEYS="core.repositoryformatversion core.filemode core.bare core.symlinks core.ignorecase core.precomposeunicode core.logallrefupdates remote.origin.url remote.origin.fetch remote.origin.promisor remote.origin.partialclonefilter extensions.partialclone extensions.objectformat extensions.refstorage"
# The options every git command on a copy of upstream is run with, kept or not: no command that a config could name
# is run.
KEPT_GIT="-c protocol.ext.allow=never -c core.fsmonitor=false -c core.hooksPath=/dev/null"

# real_path PATH: PATH from the root, with the links of its folders resolved, also when its last parts are not there
# yet. Nothing when no folder above it is there.
real_path() {
  rp_head=${1%/}
  rp_tail=
  while [ ! -d "$rp_head" ]; do
    case "$rp_head" in
      */*) ;;
      *) return 1 ;;
    esac
    rp_tail="/${rp_head##*/}$rp_tail"
    rp_head=${rp_head%/*}
    [ -n "$rp_head" ] || rp_head=/
  done
  rp_head=$(canon "$rp_head") || return 1
  printf '%s\n' "${rp_head%/}$rp_tail"
}

# above PATH: the nearest folder above PATH that is there.
above() {
  ab_dir=$(dirname -- "$1")
  while [ ! -d "$ab_dir" ] && [ "$ab_dir" != / ] && [ "$ab_dir" != . ]; do ab_dir=$(dirname -- "$ab_dir"); done
  printf '%s\n' "$ab_dir"
}

# kept_fault DIR REL: why the folder DIR, which is there, is no kept copy to read, or nothing when it is one. REL is
# its path from the active repo's root when it lies in the active repo, and empty when it does not. A kept copy is a
# folder that holds the file a script wrote when it made the copy, for the upstream that is read now, that no repo
# tracks a file of, and whose config holds only what git clone wrote.
kept_fault() {
  if [ -L "$1" ]; then
    say "it is a symbolic link"
    return 0
  fi
  if [ ! -d "$1" ]; then
    say "it is not a folder"
    return 0
  fi
  if [ ! -f "$1/$KEPT_MARK" ] || [ -L "$1/$KEPT_MARK" ] ||
    [ "$(sed -n 1p "$1/$KEPT_MARK" 2>/dev/null | tr -d '\r')" != "$KEPT_LINE" ]; then
    say "it lacks the file $KEPT_MARK that skillex writes into a copy it makes, so skillex did not make it. Remove the folder, and the next run makes the copy anew"
    return 0
  fi
  if [ -n "$2" ]; then
    if [ -n "$(git -C "$A_ROOT" ls-files -- "$2" 2>/dev/null | head -n 1)" ]; then
      say "the active repo tracks files in it, so it came with the repo and was not made on this machine"
      return 0
    fi
    if [ "$C_KIND" = repo ] && [ -n "$(git -C "$C_DIR" ls-files -- "${2#.claude/}" 2>/dev/null | head -n 1)" ]; then
      say ".claude's repo tracks files in it, so it came with that repo and was not made on this machine"
      return 0
    fi
  fi
  kf_from=$(sed -n 2p "$1/$KEPT_MARK" 2>/dev/null | tr -d '\r')
  if [ "$kf_from" != "$SOURCE" ]; then
    say "it is a copy of $(printf '%s\n' "$kf_from" | cut -c1-200), and upstream is $SOURCE. Remove the folder, and the next run makes the copy anew"
    return 0
  fi
  if [ -e "$1/commondir" ] || [ -L "$1/config" ] || [ ! -f "$1/config" ]; then
    say "it is not laid out as git clone lays out a bare repo"
    return 0
  fi
  kf_keys=$(git config --file "$1/config" --name-only --list 2>/dev/null) || {
    say "its config cannot be read"
    return 0
  }
  kf_bad=$(printf '%s\n' "$kf_keys" | awk -v keys="$KEPT_KEYS" '
    BEGIN {
      n = split(keys, k, " ")
      for (i = 1; i <= n; i++) ok[k[i]] = 1
    }
    $0 != "" && !($0 in ok) {
      print substr($0, 1, 80)
      exit
    }')
  if [ -n "$kf_bad" ]; then
    say "its config sets $kf_bad, which git clone does not write to a kept copy"
    return 0
  fi
  if [ "$(git config --file "$1/config" --get-all remote.origin.url 2>/dev/null)" != "$(sed -n 3p "$1/$KEPT_MARK" | tr -d '\r')" ]; then
    say "its config names another address than the one it was made from"
    return 0
  fi
}

# kept_mark DIR: the file that says a script made the kept copy in DIR, written once git clone has made it.
kept_mark() {
  {
    say "$KEPT_LINE"
    say "$SOURCE"
    git config --file "$1/config" --get-all remote.origin.url 2>/dev/null
  } > "$1/$KEPT_MARK"
}

# cache_place SETTING: where the copy of upstream is kept, from what cache_setting printed. It sets K_DIR to the
# folder, in the system's own form, or to nothing when no copy is kept or the folder the setting names is not used,
# and then K_WHY says why. K_IN is 1 for a folder in the active repo.
#
# The setting may have come with the active repo, in a settings file it tracks, so it decides little. A path that is
# not absolute is read from the active repo's root and names a folder under .claude/, through no symbolic link. A path
# from the root names such a folder too, or one outside the active repo that no other git repo holds. No path holds
# "..". A folder that is there already is read only when kept_fault finds nothing against it.
cache_place() {
  K_DIR=
  K_WHY=
  K_IN=0
  [ -n "$1" ] || return 0
  kp_set=$(printf '%s' "$1" | tr '\\' '/')
  case "/$kp_set/" in
    */../*)
      K_WHY="its path holds .., and a kept copy is named without it"
      return 0
      ;;
  esac
  if is_abs "$kp_set"; then
    kp_path=$(real_path "$(posix "$kp_set")") || kp_path=
  else
    while :; do
      case "$kp_set" in
        ./*) kp_set=${kp_set#./} ;;
        *) break ;;
      esac
    done
    case "$kp_set" in
      .claude/?*) ;;
      *)
        K_WHY="a path that is not absolute names a folder under the active repo's .claude/, and this one does not"
        return 0
        ;;
    esac
    if link_in "$A_ROOT" "$kp_set"; then
      K_WHY="$LINK is a symbolic link, and a kept copy is reached through none"
      return 0
    fi
    kp_path=$(real_path "$A_ROOT/$kp_set") || kp_path=
  fi
  if [ -z "$kp_path" ]; then
    K_WHY="no folder above it is there"
    return 0
  fi
  kp_root=$(canon "$A_ROOT")
  kp_rel=
  kp_up=$(above "$kp_path")
  case "$(fold "$kp_path")" in
    "$(fold "$kp_root")"/.claude/?*)
      K_IN=1
      # The path from the root, counted in bytes, since the two may differ in the case of a letter.
      kp_rel=$(KP_PATH=$kp_path KP_ROOT=$kp_root LC_ALL=C awk 'BEGIN { print substr(ENVIRON["KP_PATH"], length(ENVIRON["KP_ROOT"]) + 2) }')
      # The repo that holds it is the active repo or .claude's own, and not a clone under .claude/skills/.
      kp_top=$(git -C "$kp_up" rev-parse --show-toplevel 2>/dev/null) || kp_top=
      kp_top=$(fold "$(canon "${kp_top:-/nonexistent}")")
      if [ "$kp_top" != "$(fold "$kp_root")" ] && [ "$kp_top" != "$(fold "$kp_root")/.claude" ]; then
        K_WHY="it lies in a git repo that is neither the active repo nor .claude's own"
        return 0
      fi
      ;;
    "$(fold "$kp_root")" | "$(fold "$kp_root")"/*)
      K_WHY="it lies in the active repo and outside its .claude/"
      return 0
      ;;
    *)
      if git -C "$kp_up" rev-parse --git-dir >/dev/null 2>&1; then
        K_WHY="it lies in another git repo, and skillex keeps a copy in none but the active repo"
        return 0
      fi
      ;;
  esac
  if [ -e "$kp_path" ] || [ -L "$kp_path" ]; then
    K_WHY=$(kept_fault "$kp_path" "$kp_rel")
    [ -z "$K_WHY" ] || return 0
  fi
  K_DIR=$(native "$kp_path")
}

# cache_refused NAME: a line on standard error that says why the folder the setting NAME names is not used, where it
# is not.
cache_refused() {
  [ -z "$K_WHY" ] ||
    printf '%s\n' "skillex: the folder that $1 names for the kept copy of upstream is not used: $K_WHY. This run reads a copy of its own and removes it." >&2
}

# rubric_split: the rubric's two parts, each as the lines under its heading, in $TMPD/part-skills and
# $TMPD/part-plugins. A part the file does not hold is empty.
#
# A file that is not laid out as the head of this file says is no rubric this script recognises, and none of it is
# read: what was found is written to $TMPD/rubric-fault, a line for each fault, and rubric_fault gives the first. Such
# a file holds text and neither heading, or a heading "## ..." that is neither part's.
rubric_split() {
  : > "$TMPD/part-skills"
  : > "$TMPD/part-plugins"
  : > "$TMPD/rubric-fault"
  [ -f "$A_ROOT/$RUBRIC_REL" ] || return 0
  tr -d '\r' < "$A_ROOT/$RUBRIC_REL" | awk -v skills="$TMPD/part-skills" -v plugins="$TMPD/part-plugins" \
    -v fault="$TMPD/rubric-fault" '
    /^## / {
      out = ""
      if ($0 ~ /^## Skills[ \t]*$/) out = skills
      else if ($0 ~ /^## Plugins[ \t]*$/) out = plugins
      else print "line " NR " is the heading \"" substr($0, 1, 60) "\", and a rubric has no part but ## Skills and ## Plugins" > fault
      if (out != "") parts = 1
      next
    }
    /[^ \t]/ { text = 1 }
    out != "" { print > out }
    END { if (text && !parts) print "it has no ## Skills or ## Plugins part" > fault }'
}

# rubric_fault: what rubric_split and part_load found that makes the file no rubric this script recognises, in
# R_FAULT, or nothing there when they found none. With a fault, nothing of the file stays read: the parts, the
# entries and the transcripts are emptied, so that no command acts on half of a file it does not know.
rubric_fault() {
  R_FAULT=$(sed -n 1p "$TMPD/rubric-fault" 2>/dev/null)
  [ -n "$R_FAULT" ] || return 0
  : > "$TMPD/part-skills"
  : > "$TMPD/part-plugins"
  : > "$TMPD/rubric"
  rm -rf "$TMPD/tr"
  mkdir -p "$TMPD/tr"
}

# What a command says of a file that rubric_fault names a fault in, after the fault.
RUBRIC_STAYS="The file stays as it is: move it away or remove it, and assess writes a rubric"

# has_text FILE: FILE holds a line that is not blank.
has_text() { [ -f "$1" ] && grep -q '[^[:space:]]' "$1"; }

# part_field FILE NAME: the value of the line "- NAME: value" that stands before the first entry of the part in FILE.
part_field() {
  awk -v k="- $2: " '
    /^### / { exit }
    index($0, k) == 1 {
      v = substr($0, length(k) + 1)
      sub(/^[ \t]+/, "", v)
      sub(/[ \t]+$/, "", v)
      print v
      exit
    }' "$1" 2>/dev/null
}

# part_commit FILE: the upstream commit the part in FILE was written at, or nothing.
part_commit() {
  pc_c=$(part_field "$1" Commit)
  pc_c=${pc_c%% *}
  case "$pc_c" in '' | *[!0-9a-f]*) return 0 ;; esac
  [ "${#pc_c}" -ge 7 ] && [ "${#pc_c}" -le 64 ] && say "$pc_c"
}

# GLOB_AWK is an awk function, glob(g), that says whether g is a glob an entry's Paths may hold: a path from the active
# repo's root, of letters, digits and . _ / * ? @ + -, at most 200 characters long, with no leading / and no . or ..
# part, and not - alone, which a part writes for no paths. It is matched against a path as a case pattern is, where * also matches /. An entry holds GLOBS_MAX globs at
# most, so that the end of a turn matches the files it changed against a few globs a clone and no more.
GLOBS_MAX=20
GLOB_AWK='
function glob(g) {
  return g != "-" && g ~ /^[A-Za-z0-9._\/*?@+-]+$/ && length(g) <= 200 && substr(g, 1, 1) != "/" && ("/" g "/") !~ /\/\.\.?\//
}'

# part_load KIND FILE: the entries of the part in FILE, as one line each in $TMPD/rubric, and each entry's transcript
# in $TMPD/tr/<name>. KIND is skills or plugins. A line for a skill is its name, verdict, tree, when it was assessed
# and its paths. A line for a plugin is its name, scope, verdict, key, when it was assessed and its paths. A field the
# entry does not give is -, and a verdict it does not give is unassessed. The paths are the globs of its line
# "- Paths:" that glob() takes, the first GLOBS_MAX of them, with a space between them. An entry's lines "- Key: value"
# stand under its heading, and its transcript stands below them, after a blank line.
#
# What the part holds that is none of this is a fault, written as a line to $TMPD/rubric-fault for rubric_fault: a
# line before the first entry that is no "- Key: value", an entry's heading that is no name or that stands twice, and
# a verdict that is not clone, skip or unassessed.
part_load() {
  : > "$TMPD/rubric"
  rm -rf "$TMPD/tr"
  mkdir -p "$TMPD/tr" || return 1
  [ -f "$2" ] || return 0
  awk -v kind="$1" -v dir="$TMPD/tr" -v fault="$TMPD/rubric-fault" -v most="$GLOBS_MAX" "$GLOB_AWK"'
    function good(n) { return n ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ }
    function dash(t) { return t == "" ? "-" : t }
    function verdict(n, v) {
      if (v == "") return "unassessed"
      if (v != "clone" && v != "skip" && v != "unassessed")
        print "the entry for " n " in its part for the " kind " has the verdict \"" substr(v, 1, 40) "\", which is not clone, skip or unassessed" >> fault
      return v
    }
    function globs(t,   g, c, i, o, k) {
      c = split(t, g, /[ \t]+/)
      o = ""
      k = 0
      for (i = 1; i <= c && k < most + 0; i++) {
        if (g[i] == "" || !glob(g[i])) continue
        o = o (o == "" ? "" : " ") g[i]
        k++
      }
      return o
    }
    function out(n, v, scope, key, when, paths) {
      if (kind == "skills") printf "%s\t%s\t%s\t%s\t%s\n", n, verdict(n, v), dash(key), dash(when), dash(globs(paths))
      else printf "%s\t%s\t%s\t%s\t%s\t%s\n", n, dash(scope), verdict(n, v), dash(key), dash(when), dash(globs(paths))
    }
    function flush() {
      if (name == "") return
      out(name, f["Verdict"], f["Scope"], (kind == "skills" ? f["Tree"] : f["Key"]), f["Assessed"], f["Paths"])
      close(dir "/" name)
      name = ""
    }
    /^### / {
      flush()
      entries = 1
      n = $0
      sub(/^### +/, "", n)
      sub(/[ \t]+$/, "", n)
      if (!good(n) || (n in seen)) {
        print "its part for the " kind " has the heading \"" substr($0, 1, 60) "\", which " (good(n) ? "stands twice" : "names no entry") >> fault
        next
      }
      seen[n] = 1
      name = n
      split("", f)
      # 0: under the heading. 1: among the lines "- Key: value". 2: past them. 3: in the transcript.
      at = 0
      blanks = 0
      printf "" > (dir "/" name)
      next
    }
    name == "" {
      if (!entries && /[^ \t]/ && $0 !~ /^- [A-Za-z][A-Za-z ]*:( |$)/)
        print "its part for the " kind " has the line \"" substr($0, 1, 60) "\" before its first entry, where only lines \"- Key: value\" stand" >> fault
      next
    }
    /^[ \t]*$/ {
      if (at == 1) at = 2
      else if (at == 3) blanks++
      next
    }
    at < 2 && match($0, /^- (Verdict|Tree|Scope|Key|Assessed|Paths): /) {
      k = substr($0, 3, RLENGTH - 4)
      v = substr($0, RLENGTH + 1)
      sub(/[ \t]+$/, "", v)
      f[k] = v
      at = 1
      next
    }
    {
      while (blanks > 0) {
        print "" > (dir "/" name)
        blanks--
      }
      at = 3
      print > (dir "/" name)
    }
    END { flush() }' "$2" > "$TMPD/rubric"
}

# read_entries: the entries an agent gave assess on standard input, which the script kept in $TMPD/stdin, as one
# line each of name, verdict and paths in $TMPD/in, and each one's transcript in $TMPD/trn/<name>. What is wrong with
# them is written to $TMPD/err, a line for each fault. An entry is a line "## name: clone" or "## name: skip" and the
# transcript of that assessment under it, free text for the agent that assesses next. A line "## name: clone" may
# name after the verdict the paths of the active repo the clone is for, GLOBS_MAX at most, as globs that glob()
# takes, and its paths are those globs with a space between them, or - where it names none. A line of a transcript
# does not begin with ###, which the rubric keeps for the headings of its entries.
read_entries() {
  mkdir -p "$TMPD/trn" || return 1
  : > "$TMPD/err"
  tr -d '\r' < "$TMPD/stdin" | awk -v dir="$TMPD/trn" -v err="$TMPD/err" -v most="$GLOBS_MAX" "$GLOB_AWK"'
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
      nw = split(p[2], w, /[ \t]+/)
      if (w[1] != "clone" && w[1] != "skip") {
        print "line " NR ": the verdict is clone or skip, not " substr(w[1], 1, 40) > err
        next
      }
      if (w[1] == "skip" && nw > 1) {
        print "line " NR ": skip takes no path, and only a clone names the paths it is for" > err
        next
      }
      if (nw - 1 > most + 0) {
        print "line " NR ": a clone names " most " paths at most, and this one names " (nw - 1) > err
        next
      }
      paths = ""
      for (i = 2; i <= nw; i++) {
        if (!glob(w[i])) {
          print "line " NR ": " substr(w[i], 1, 80) " is no path a clone is for: a path from the repo\047s root, of letters, digits and . _ / * ? @ + -, at most 200 characters long, with no leading / and no . or .. part" > err
          paths = "!"
          break
        }
        paths = paths (paths == "" ? "" : " ") w[i]
      }
      if (paths == "!") next
      if (p[1] in seen) {
        print "line " NR ": " p[1] " has two entries" > err
        next
      }
      seen[p[1]] = 1
      name = p[1]
      body = 0
      blanks = 0
      printf "%s\t%s\t%s\n", name, w[1], (paths == "" ? "-" : paths)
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
    /^###/ {
      print "line " NR ": a line of a transcript does not begin with ###, which the rubric keeps for its entries" > err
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
}

# part_lines FILE: the lines of the part in FILE, without the blank lines it begins and ends with.
part_lines() {
  awk '
    NF {
      while (b > 0) {
        print ""
        b--
      }
      print
      on = 1
      next
    }
    on { b++ }' "$1"
}

# rubric_compose KIND PART: the rubric, written whole. KIND is skills or plugins, and PART is the file that holds the
# new lines of that part. The other part is written as rubric_split read it from the file, so each script writes its
# own part and leaves the other as it found it. A part with no lines is left out. The file is made in the temporary
# directory first, and copied into place when it is whole. It is not written through a symbolic link, which could
# lead out of the active repo: link_in then names the link in LINK.
rubric_compose() {
  ! link_in "$A_ROOT" "$RUBRIC_REL" || return 1
  mkdir -p "$A_ROOT/${RUBRIC_REL%/*}" || return 1
  if [ "$1" = skills ]; then
    rc_s=$2
    rc_p="$TMPD/part-plugins"
  else
    rc_s="$TMPD/part-skills"
    rc_p=$2
  fi
  {
    say "# Rubric"
    say ""
    say "The skills of one upstream repo and the plugins of another, each assessed against the active repo, which is the"
    say "git repo this file is in. A skill and a plugin are both cloned with git into \`.claude/skills/<name>/\`, so they"
    say "share this file, a part for each upstream, and they share the names in that folder. Under each skill or plugin"
    say "is its verdict and a compressed transcript of the assessment, written for the agent that assesses next: what was"
    say "weighed, what was taken on trust, and what would change the verdict. The skillex plugin writes this file, its"
    say "skill skill the skills' part and its plugin skill the plugins' part, each leaving the other's as it is. So an"
    say "entry is changed through their \`assess\` and not by hand. A verdict of \`clone\` is what \`apply\` clones;"
    say "\`unassessed\` marks one that is new upstream, or that changed there since its transcript was written."
    if has_text "$rc_s"; then
      say ""
      say "## Skills"
      say ""
      part_lines "$rc_s"
    fi
    if has_text "$rc_p"; then
      say ""
      say "## Plugins"
      say ""
      part_lines "$rc_p"
    fi
  } > "$TMPD/rubric.md" || return 1
  cp "$TMPD/rubric.md" "$A_ROOT/$RUBRIC_REL"
}
