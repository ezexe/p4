# ezexe/p4

The p4 marketplace: one Claude Code plugin, p4-temportal, and the pages that say what it does.

- The catalog is `.claude-plugin/marketplace.json`. Each plugin is a folder of `lbiza/plugins`, with its
  `.claude-plugin/plugin.json`, its `hooks`, its `scripts` and its `skills`.
- The tests are in `lbiza/tests`, a folder for each plugin. Run them from `lbiza` with
  `python -m pytest tests/<plugin>/<file> -q -p no:cacheprovider`; `lbiza/pyproject.toml` says what to install.
- `register.ts` of each plugin is its hooks module, type-checked by `claude plugin validate <path> --strict` and run by
  `claude plugin test <path>`.
- p4-temportal's `p4conf.py` holds the layout, the settings keeper and the watch.
- The pages are in `docs`, and `README.md` links them.

See more: https://code.claude.com/docs/en/memory.md
