# The rubric

A row answers one question: would this plugin be used in the active repo, which is the git repo being worked in?
Each row is a score, a verdict and a reason.

## The score: fit, from 0 to 10

Score how much of the plugin's purpose meets work the active repo does, on evidence from the repo itself: the
files it tracks, its dependencies, the MCP servers in its `.mcp.json`, its documentation, its CI and deployment
files, and what its `CLAUDE.md` and rules say people do in it.

| Score | The evidence |
|---|---|
| 9-10 | The plugin's subject is central to the repo: its main language, its framework, or a service its documentation names as routine. |
| 6-8 | The repo does this work regularly, though it is not its centre: it declares a dependency on that vendor's package, or a workflow in it calls that service. |
| 3-5 | The work comes up now and then, or the fit is by analogy and not by evidence. |
| 0-2 | Nothing in the repo touches the plugin's subject. |

A description that sounds useful in general is not evidence. Most entries are one vendor's service each, and a
dependency on that vendor's package is the best evidence of use. A plugin for a payment service scores low in a
repo that takes no payment, however capable the plugin is.

Size plays no part, and neither does a license file. A plugin that would be used is worth cloning whatever it
holds, and one that would not be used is not.

## The verdict: clone or skip

`clone` needs a score of 7 or more and every check below to pass. Anything else is `skip`. The bar is higher
than a skill's, since a plugin can bring hooks and MCP servers and most of the catalog is third parties' code.

1. **The evidence is of use, and not of fit by description.** Something in the active repo uses what the plugin
   is for: a dependency, an MCP server, a file type, a CI or deployment step. When the plugin only sounds
   fitting, skip.
2. **The active repo's `.claude/` does not have it already.** What the repo has is what its `.claude/` holds:
   the folders in `.claude/skills/`, which `signals` lists, and the plugins that `.claude/settings.json` enables.
   When one of those covers the same purpose, a clone adds nothing: skip, and name what covers it. A plugin that
   this session happens to list from somewhere else, such as the user's own account or machine, is not something
   the repo has, and does not count.
3. **Its source is one the script can clone.** An entry whose source is a `command` has no repository for git to
   clone: skip and say so.
4. **Its name is free in `.claude/skills/`.** When a folder of that name is there and is not a clone plugio
   made, skip and say so.

## The reason

One line that names the evidence, so that a reader can check it: "package.json depends on @acme/sdk and
deploy.yml calls it", not "useful for deployment". For a far entry, the reason also names the repository the
plugin comes from, so that a reader sees whose code a clone would bring in: "from github.com/acme/claude-plugin".
For a skip caused by a check, name the check: "covered by the acme plugin that .claude/settings.json enables".
The reason holds no `|`, which the table uses.

## When to score again

- An entry whose name, description, category or source location changed upstream is marked `stale` by the
  catalog, and `unscored` in the rubric until it is scored. Read what changed in its description before carrying
  the old verdict over.
- An entry whose pin alone moved is not stale. Its row stays current, and a clone of it is one to pull.
- A near entry that is new upstream is `new`. A far entry has no row until it is scored, new or not.
- When the active repo changes what it does, say a first dependency on a vendor's package lands, score the
  affected entries again by giving `score` a line for each. Nothing detects this: it is noticed in the work.
