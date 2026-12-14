# Working on myVesta

Start with [the knowledge index](docs/knowledge/README.md). Read only the relevant topic and search [the command catalog](docs/knowledge/commands.md) by name or noun. Verify behavior in the current implementation and its callers.

- This is a Debian hosting panel. Many `bin/v-*` commands modify real accounts and services. Use isolated fixtures for local checks and a disposable myVesta installation for integration tests. Read [test/README.md](test/README.md) first.
- Treat `example-of-linux-root-folder/` as a reference tree. Keep host details, credentials, account records, logs and chat transcripts out of documentation and examples.
- When changing behavior, update the affected English knowledge notes and tests in the same change. Record lasting facts, entry points and compatibility constraints. Avoid duplicating code or keeping a task diary.
- For added, removed, renamed or changed commands, review the header, actual arguments and any overrides in `docs/knowledge/catalog.mjs`. Regenerate with `node docs/knowledge/catalog.mjs` and verify with `node docs/knowledge/catalog.mjs --check`. Node is only needed for this documentation tool.
