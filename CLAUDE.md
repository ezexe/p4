# ezexe/p4

The p4 marketplace: three Claude Code plugins, p4-phi, p4-temportal and p4-skillex, and the pages that say what they do.

- The catalog is `.claude-plugin/marketplace.json`. Each plugin is a folder of `lbiza/plugins`, with its
  `.claude-plugin/plugin.json`, its `hooks`, its `scripts` and its `skills`; p4-skillex holds only skills, the ones no
  other plugin's directive owns.
- The tests are in `lbiza/tests`, a folder for each plugin. Run them from `lbiza` with
  `python -m pytest tests/<plugin>/<file> -q -p no:cacheprovider`; `lbiza/pyproject.toml` says what to install.
- `register.ts` of each plugin is its hooks module, type-checked by `claude plugin validate <path> --strict` and run by
  `claude plugin test <path>`.
- Each plugin has a `p4conf.py` of its own: p4-phi's reads its section of `p4.json` and holds the cards set, and
  p4-temportal's holds the layout, the settings keeper and the watch.
- The pages are in `docs`, and `README.md` links them.
- Read the skill `native` of p4-skillex before a native feature of Claude Code is built on, and when ezexe corrects
  how a p4 plugin behaves.

See more: https://code.claude.com/docs/en/memory.md
