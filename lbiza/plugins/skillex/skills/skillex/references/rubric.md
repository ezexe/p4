# The rubric

An entry answers one question: would this skill be used in the active repo, which is the git repo being worked
in? It holds a verdict and a transcript. There is no number in it.

## The verdict: clone or skip

`clone` when the active repo does the work the skill is for, on evidence from the repo itself: the files it
tracks, its dependencies, its documentation, its CI, what its `CLAUDE.md` and rules say people do in it, or the
task in front of you. Work the repo will meet again is a reason to clone. A single stray file is not, and
neither is a description that sounds useful in general: a skill for spreadsheets is a `skip` in a repo that holds
none, however capable the skill is. Size and a license file play no part.

Two things make it `skip` whatever the fit:

1. **The active repo's `.claude/` has it already.** What the repo has is what its `.claude/` holds: the skills in
   `.claude/skills/`, which `signals` lists, and the plugins that `.claude/settings.json` enables. When one of
   those covers the same purpose, a clone adds nothing. A skill that this session happens to list from somewhere
   else, such as the user's own account or machine, is not something the repo has, and does not count.
2. **Its name is taken in `.claude/skills/`** by a folder that is not a clone skillex made.

A skill in `.claude/skills/` takes the place of a skill of the same name that Claude Code brings itself, so a
clone of upstream's `claude-api`, for one, is used in place of the built-in one in this repo. That is something
to say in the transcript, and not a reason to skip.

## The transcript

The transcript is a compressed account of the assessment, written for the agent that assesses next. That agent
was not here. It reads the transcript to answer one thing: at the level this skill was assessed at, does it need
assessing again? So write what lets it tell, in a few sentences and in whatever shape fits:

- what the repo was doing, or was asked to do, that bore on the skill;
- what was read of the skill, and what was not: the description alone, or its body and scripts too;
- what was seen in the repo, named so that it can be looked at again: paths, counts, a setting;
- what was taken on trust and not checked;
- what would change the verdict: the first file of a kind, a dependency arriving, a plugin being switched off,
  a clone turning out not to run.

Leave out what the next agent can read for itself in a second, such as the skill's description, and anything
that only narrates the turn. A skip for a skill the repo has nothing to do with is one line. A clone, or a close
call, earns more.

Compressed does not mean cryptic: write whole sentences, and name things by their paths.

## When to assess again

- **Upstream changed the skill.** The catalog marks it `stale`, and the rubric marks it `unassessed` and keeps
  its transcript under a line that says so. Read the transcript, read what changed, and assess from there.
- **The skill is new upstream.** It is `new` in the catalog and `unassessed` in the rubric.
- **The transcript says so.** When what it names as changing the verdict has come about, or what it took on
  trust has turned out false, assess again though upstream did not move. Nothing detects this but a reader: it
  is noticed in the work, which is why the catalog prints each transcript beside its skill.
- **The level was low.** A transcript that says only the description was read is a thinner assessment than one
  that read the skill's body. When the work at hand turns on that skill, assess it again at the level the work
  needs.
