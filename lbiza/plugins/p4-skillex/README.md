# p4-skillex

The skills of p4 that no plugin's directive owns, in one plugin that holds only skills: no hook, no script and no setting.
p4-phi keeps what is about linked sessions and p4-temportal keeps what is about the store and its lifetimes; what applies to any work lives here.

## The skills

| Skill | What it says |
| :- | :- |
| `lib-first` | Documentation is learned before code is written, a library is reused before code is built, and a generic piece is built before a special one. |
| `sub-agentic` | Whether to delegate, how many agents, and each one's model and effort by its role. |
| `native` | What the p4 plugins decided about each command, tool and event of Claude Code, and where a correction about p4 goes. |

## Install

```bash
claude plugin marketplace add ezexe/p4
claude plugin install p4-skillex@p4-marketplace
```

p4-phi lists p4-skillex in the `dependencies` of its `plugin.json`, so installing p4-phi installs p4-skillex: the agents `p4-phi:writer` and `p4-phi:integrator` preload `p4-skillex:lib-first` by their `skills` field.
p4-temportal needs no skill of p4-skillex for its hooks or its skill `temportal`, and lists no dependency.
A planner that p4-phi starts in a terminal has p4-phi off and p4-temportal and p4-skillex on, by the settings file the start writes, so p4-temportal's skill `plan-planner` and the skills `lib-first` and `sub-agentic` it cites are in its session.
Source: https://code.claude.com/docs/en/plugins-reference.md, `dependencies`, and https://code.claude.com/docs/en/sub-agents.md, "Preload skills into subagents".
