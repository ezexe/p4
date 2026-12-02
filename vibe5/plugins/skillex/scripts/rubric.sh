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
#   - Verdict: clone, skip or unassessed, - Tree: HASH, - Assessed: DATE at HASH
#   the transcript of its assessment
#   ## Plugins
#   - Source:, - Branch:, - Commit:, - Written:, and - Far searched: HASH WORDS once the far entries were searched
#   ### name                     an entry for each near plugin, and for each far one that was assessed
#   - Verdict:, - Scope: near or far, - Key: HASH, - Assessed:
#   the transcript of its assessment
#
# The script that sources this file defines say, A_ROOT and TMPD before it calls a function here. It is sh and awk
# alone.

RUBRIC_REL=".claude/skillex/rubric.md"

# rubric_split: the rubric's two parts, each as the lines under its heading, in $TMPD/part-skills and
# $TMPD/part-plugins. A part the file does not hold is empty. A file with neither heading is a rubric from before the
# parts, which skillex 0.4.0 and earlier wrote and which held the skills alone. It is read as the skills' part: its
# entries' headings, "## name", are read as "### name", and of what stands before its first entry the lines
# "- Key: value" and the rows of a table are kept. The rest said what the file was, which the title says now.
rubric_split() {
  : > "$TMPD/part-skills"
  : > "$TMPD/part-plugins"
  [ -f "$A_ROOT/$RUBRIC_REL" ] || return 0
  tr -d '\r' < "$A_ROOT/$RUBRIC_REL" | awk -v skills="$TMPD/part-skills" -v plugins="$TMPD/part-plugins" '
    { line[NR] = $0 }
    /^## (Skills|Plugins)[ \t]*$/ { parts = 1 }
    END {
      if (parts) {
        out = ""
        for (i = 1; i <= NR; i++) {
          l = line[i]
          if (l ~ /^## /) {
            out = ""
            if (l ~ /^## Skills[ \t]*$/) out = skills
            else if (l ~ /^## Plugins[ \t]*$/) out = plugins
            continue
          }
          if (out != "") print l > out
        }
      } else {
        for (i = 1; i <= NR; i++) {
          l = line[i]
          if (l ~ /^## /) {
            body = 1
            print "#" l > skills
          } else if (body || l ~ /^- [A-Za-z][A-Za-z ]*: / || l ~ /^\|/) print l > skills
        }
      }
    }'
}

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

# part_load KIND FILE: the entries of the part in FILE, as one line each in $TMPD/rubric, and each entry's transcript
# in $TMPD/tr/<name>. KIND is skills or plugins. A line for a skill is its name, verdict, tree and when it was
# assessed. A line for a plugin is its name, scope, verdict, key and when it was assessed. A field the entry does not
# give is -, and a verdict it does not give is unassessed. An entry's lines "- Key: value" stand under its heading,
# and its transcript stands below them, after a blank line.
#
# A row of a table of scores is read too, as skillex wrote it before 0.4.0, and plugio 0.1.0 after it: its reason is
# its transcript, its score is let go, and its verdicts adopt and unscored are read as clone and unassessed.
part_load() {
  : > "$TMPD/rubric"
  rm -rf "$TMPD/tr"
  mkdir -p "$TMPD/tr" || return 1
  [ -f "$2" ] || return 0
  awk -v kind="$1" -v dir="$TMPD/tr" '
    function good(n) { return n ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ }
    function dash(t) { return t == "" ? "-" : t }
    function verdict(v) {
      if (v == "adopt") return "clone"
      if (v == "unscored" || v == "") return "unassessed"
      return v
    }
    function out(n, v, scope, key, when) {
      if (kind == "skills") printf "%s\t%s\t%s\t%s\n", n, verdict(v), dash(key), dash(when)
      else printf "%s\t%s\t%s\t%s\t%s\n", n, dash(scope), verdict(v), dash(key), dash(when)
    }
    function flush() {
      if (name == "") return
      out(name, f["Verdict"], f["Scope"], (kind == "skills" ? f["Tree"] : f["Key"]), f["Assessed"])
      close(dir "/" name)
      name = ""
    }
    /^### / {
      flush()
      entries = 1
      n = $0
      sub(/^### +/, "", n)
      sub(/[ \t]+$/, "", n)
      if (!good(n) || (n in seen)) next
      seen[n] = 1
      name = n
      split("", f)
      # 0: under the heading. 1: among the lines "- Key: value". 2: past them. 3: in the transcript.
      at = 0
      blanks = 0
      printf "" > (dir "/" name)
      next
    }
    name == "" && !entries && /^\|/ {
      c = split($0, t, "|")
      for (i = 2; i < c; i++) gsub(/^[ \t]+|[ \t]+$/, "", t[i])
      if (kind == "skills") {
        # | Skill | Score | Verdict | Tree | Reason |
        if (c < 7 || t[2] == "Skill" || !good(t[2]) || (t[2] in seen)) next
        r = t[6]
        for (i = 7; i < c; i++) r = r "|" t[i]
        out(t[2], t[4], "", t[5], "")
      } else {
        # | Plugin | Scope | Score | Verdict | Key | Reason |
        if (c < 8 || t[2] == "Plugin" || !good(t[2]) || (t[2] in seen)) next
        r = t[7]
        for (i = 8; i < c; i++) r = r "|" t[i]
        out(t[2], t[5], t[3], t[6], "")
      }
      seen[t[2]] = 1
      gsub(/^[ \t]+|[ \t]+$/, "", r)
      print r > (dir "/" t[2])
      close(dir "/" t[2])
      next
    }
    name == "" { next }
    /^[ \t]*$/ {
      if (at == 1) at = 2
      else if (at == 3) blanks++
      next
    }
    at < 2 && match($0, /^- (Verdict|Tree|Scope|Key|Assessed): /) {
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
# line each of name and verdict in $TMPD/in, and each one's transcript in $TMPD/trn/<name>. What is wrong with them
# is written to $TMPD/err, a line for each fault. An entry is a line "## name: clone" or "## name: skip" and the
# transcript of that assessment under it, free text for the agent that assesses next. A line of a transcript does not
# begin with ###, which the rubric keeps for the headings of its entries.
read_entries() {
  mkdir -p "$TMPD/trn" || return 1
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
# directory first, and copied into place when it is whole.
rubric_compose() {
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
