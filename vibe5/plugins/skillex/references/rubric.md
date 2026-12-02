# The rubric

An entry answers one question: would this skill, or this plugin, be used in the active repo, which is the git repo
being worked in? It holds a verdict and a transcript. There is no number in it.

The skills come from one upstream repo and the plugins from another's catalog, and both are cloned with git into
the active repo's `.claude/skills/<name>/`. So one file, `.claude/skillex/rubric.md`, holds both: a part for the
skills, which the skill skill's `assess` writes, and a part for the plugins, which the plugin skill's `assess`
writes. The criteria below are the same for both, and where a plugin asks more, it says so.

## The verdict: clone or skip

`clone` when the active repo does the work the skill or plugin is for, on evidence from the repo itself: the files
it tracks, its dependencies, the MCP servers in its `.mcp.json`, its documentation, its CI and deployment files,
what its `CLAUDE.md` and rules say people do in it, or the task in front of you. Work the repo will meet again is a
reason to clone. A single stray file is not, and neither is a description that sounds useful in general: a skill
for spreadsheets is a `skip` in a repo that holds none, and a plugin for a payment service is a `skip` in a repo
that takes no payment, however capable either is. Size and a license file play no part.

A plugin asks more than a skill, since it can bring hooks and MCP servers, and most of the catalog is third
parties' code. Its evidence is of use, and not of fit: a dependency on the vendor's package, an MCP server, a file
type, a CI or deployment step that the plugin serves. Most plugins are one vendor's service each, and a dependency
on that vendor's package is the best evidence there is. A plugin that only sounds fitting is a `skip`.

These make it `skip` whatever the fit:

1. **The active repo's `.claude/` has it already.** What the repo has is what its `.claude/` holds: the folders in
   `.claude/skills/`, which `signals` lists, and the plugins that `.claude/settings.json` enables. When one of
   those covers the same purpose, a clone adds nothing: name what covers it. A skill or plugin that this session
   happens to list from somewhere else, such as the user's own account or machine, is not something the repo has,
   and does not count.
2. **Its name is taken in `.claude/skills/`.** A folder of that name that is not a clone skillex made stays as it
   is. A skill and a plugin share the names in that folder too, so upstream's skill and the catalog's plugin of
   one name cannot both be cloned: when both fit, assess as `skip` the one the repo does without, and say in each
   transcript which one holds the name.
3. **A plugin's source is a `command`.** Such an entry has no repository for git to clone.

A skill in `.claude/skills/` takes the place of a skill of the same name that Claude Code brings itself, so a clone
of upstream's `claude-api`, for one, is used in place of the built-in one in this repo. That is something to say in
the transcript, and not a reason to skip.

## The transcript

The transcript is a compressed account of the assessment, written for the agent that assesses next. That agent was
not here. It reads the transcript to answer one thing: at the level this entry was assessed at, does it need
assessing again? So write what lets it tell, in a few sentences and in whatever shape fits:

- what the repo was doing, or was asked to do, that bore on the entry;
- what was read of the skill or plugin, and what was not: the description alone, or its body, scripts, hooks and
  MCP servers too;
- what was seen in the repo, named so that it can be looked at again: paths, counts, a setting, a dependency;
- for a far plugin, the repository it comes from, so that a reader sees whose code a clone would bring in;
- what was taken on trust and not checked;
- what would change the verdict: the first file of a kind, a dependency arriving, a plugin being switched off, a
  clone turning out not to run.

Leave out what the next agent can read for itself in a second, such as the description, and anything that only
narrates the turn. A skip for something the repo has nothing to do with is one line. A clone, or a close call, earns
more.

Compressed does not mean cryptic: write whole sentences, and name things by their paths. A line of a transcript
does not begin with `###`, which the rubric keeps for its entries.

## When to assess again

- **Upstream changed it.** A skill whose folder changed, or a plugin whose entry in the catalog says something new
  (its name, description, category or source), is `stale` in the catalog, and `unassessed` in the rubric under a
  line that says so, above the transcript it keeps. Read the transcript, read what changed, and assess from there.
- **A plugin's pin alone moved.** That is not a change to assess: its entry stays current, and a clone of it is one
  to pull.
- **It is new upstream.** A new skill, or a new near plugin, is `new` in the catalog and `unassessed` in the
  rubric. A far plugin has no entry until it is assessed, new or not: `search` finds the ones worth assessing.
- **The transcript says so.** When what it names as changing the verdict has come about, or what it took on trust
  has turned out false, assess again though upstream did not move. Nothing detects this but a reader: it is noticed
  in the work, which is why the catalog prints each transcript beside its entry.
- **The level was low.** A transcript that says only the description was read is a thinner assessment than one
  that read the body. When the work at hand turns on that skill or plugin, assess it again at the level the work
  needs.
