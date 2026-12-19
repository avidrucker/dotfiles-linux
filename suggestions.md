# Suggestions (not installed yet)

Tools considered during dotfiles planning but skipped for now. Each entry
includes why it was suggested and how to add it later if the situation
changes — either by extending `install.sh` or installing ad-hoc.

## Dev tools

### DBeaver Community
Universal database GUI client. JDBC-based, written in Java — fits the JVM
stack natively.

- **Why consider it:** Schema spelunking while writing Pathom resolvers,
  ad-hoc SQL scratchpad before translating to HoneySQL / next.jdbc,
  auto-generated ER diagrams from live schema, editable result grids for
  one-off row fixes in staging, schema diffs across environments.
- **Why skipped:** Less useful if the project is 100% Datomic / XTDB
  (no first-class driver in DBeaver). A Postgres-backed project has since
  landed (statecharts-py#19), so the `postgres` section now provisions a
  dockerized server + `psql` client — DBeaver itself is still the open
  question (revisit if you want a GUI over the `pgdev` container).
- **How to add later:** `wget` the .deb from <https://dbeaver.io/download/>
  and `sudo apt install ./dbeaver-ce_*_amd64.deb`. Or wire it into a new
  `dbeaver` section in `install.sh` next to `vscode`.

### Bruno
File-based, git-friendly API client (Postman / Insomnia alternative).
Requests live as `.bru` text files in your repo.

- **Why consider it:** Saves a collection of EQL queries against Fulcro's
  `POST /api` endpoint so probing resolvers is one click instead of
  crafting curl. OAuth / JWT flows are trivial. Environment switching
  (dev/staging/prod) via a dropdown. Collections committed to the repo
  become living API documentation for teammates.
- **Why skipped:** For solo REPL-driven work, `clj-http` + `tap>` already
  cover most of this. Value scales with team size, API surface, and
  auth complexity.
- **How to add later:** .deb from <https://www.usebruno.com/downloads>,
  or add a `bruno` section to `install.sh`.

## Markdown editors

(Apostrophe was picked. These were the other two finalists.)

### Obsidian
Best-in-class UX on Linux right now. Vault-based, huge plugin ecosystem,
themes, dark mode out of the box. Free for personal use, not OSS.

- **Why skipped:** Picked Apostrophe for a lighter, single-pane,
  GNOME-native feel. Revisit if you start keeping a cross-linked
  knowledge base rather than editing individual files.
- **How to add later:** .deb from <https://obsidian.md/download>, or a
  `notes-obsidian` section. Both editors can coexist — they don't fight
  over file associations.

### Logseq
OSS, block/outliner-based, local-first. Roam-like workflow.

- **Why skipped:** Picked Apostrophe. Logseq is worth a look only if you
  want outliner-style note-taking (nested bullets as first-class
  citizens) rather than plain markdown documents.
- **How to add later:** .deb / AppImage from <https://logseq.com/downloads>.
