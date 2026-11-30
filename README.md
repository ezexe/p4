# p4

The marketplace `p4-marketplace`: two Claude Code plugins, p4-temportal and p4-skillex.

## The plugins

| Plugin | What it does | Its page |
| :- | :- | :- |
| p4-temportal | Holds in the project's `.claude/p4` store what Claude Code would write outside the project: its auto memory and plans by a settings key, and its transcripts, tool results and file history by a link from Claude Code's own folder. It keeps a notebook and saved code there too, clears what is no longer relevant by lifetimes, and keeps a compaction from losing what a session needs. | [README](lbiza/plugins/p4-temportal/README.md) and [skill](lbiza/plugins/p4-temportal/skills/temportal/SKILL.md) |
| p4-skillex | Holds the skill of p4 that no plugin's directive owns: sub-agentic, ezexe's house rules for delegated work. | [README](lbiza/plugins/p4-skillex/README.md) |

## Install

```bash
claude plugin marketplace add ezexe/p4
claude plugin install p4-temportal@p4-marketplace
claude plugin install p4-skillex@p4-marketplace
```

## The repository

- Ask a question in the [discussions](https://github.com/ezexe/p4/discussions) of this repository, and report a problem in its [issues](https://github.com/ezexe/p4/issues).
- The [wiki](https://github.com/ezexe/p4/wiki) holds the readable documentation: [how it works](https://github.com/ezexe/p4/wiki/How-it-works), how to [install](https://github.com/ezexe/p4/wiki/Install), where each plugin keeps its [files and settings](https://github.com/ezexe/p4/wiki/Files-and-settings), p4-temportal's [retention and compaction](https://github.com/ezexe/p4/wiki/Retention-and-compaction), how to [contribute](https://github.com/ezexe/p4/wiki/Contributing) and how a [release](https://github.com/ezexe/p4/wiki/Releasing) is cut.
- The docs are published at [ezexe.github.io/p4](https://ezexe.github.io/p4/): [Claude Code settings](docs/claude-settings.html) and [developing a p4 plugin while it is installed](docs/plugin-development.html).
- [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
- [CITATION.cff](CITATION.cff), which GitHub shows as "Cite this repository".
- [LICENSE](LICENSE): MIT.
