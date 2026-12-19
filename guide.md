# dotfiles tools guide

Companion to [`README.md`](README.md) (which covers how to install) and
[`suggestions.md`](suggestions.md) (a smaller catalogue of tools considered
during planning). This file describes **what each tool actually does for you**
and where to learn more.

Status legend:

- **✓ installed** by the dotfiles
- **◯ B-tier** — useful but pending your decision
- **➜ try-later** — shortlisted; commented-out block in `install.sh`
- **◌ skipped** — brainstormed but not on the install list (catalogued so you
  can reconsider without re-deriving the rationale)

Section names in parentheses match `install.sh` keys, e.g. `(cli-tools)`.
Re-run any section with `./install.sh <name>` or `dotfiles <name>`.

---

## Shell & core CLI (`apt`)

### starship ✓
Prompt that shows git branch + dirty state, language version (Java, Node,
Python, Clojure), exit code, and a few other bits of runtime context.
Configured at `~/.config/starship.toml`. Works in any shell.
https://starship.rs/

### fzf ✓
Fuzzy finder. Already bound in `.bashrc.local` to Ctrl-R (history search),
Ctrl-T (file picker), and Alt-C (cd into subdir). Pipe anything into `fzf`
for an interactive picker.
https://github.com/junegunn/fzf

### ripgrep ✓
Faster `grep` that respects `.gitignore` by default. `rg <pattern>` in any
project root. Standard tool for codebase search.
https://github.com/BurntSushi/ripgrep

### fd-find ✓
Friendlier `find`: respects `.gitignore`, colorised output, simpler syntax.
Aliased to `fd`. `fd <name>` instead of `find . -name '*name*'`.
https://github.com/sharkdp/fd

### bat ✓
`cat` with syntax highlighting and a built-in pager. Aliased to `cat`. When
piped, it auto-disables highlighting/paging so scripts aren't surprised.
https://github.com/sharkdp/bat

### eza ✓
`ls` replacement with tree view, git status column, icons (with Nerd Font).
Aliased to `ls`/`ll`/`la`/`lt` in `aliases.sh`.
https://github.com/eza-community/eza

### jq ✓
Filter/transform JSON in pipelines: `curl ... | jq '.items[] | .name'`.
Essential for working with REST APIs from a terminal.
https://jqlang.github.io/jq/

### gh ✓
GitHub CLI. `gh pr create`, `gh pr view --web`, `gh repo clone`, `gh issue
list`. Also acts as a credential helper for HTTPS git pushes (wired in by
the `git` section).
https://cli.github.com/

### glab ✓
GitLab CLI, same shape as `gh` for GitLab repos.
https://gitlab.com/gitlab-org/cli

### tldr ✓
Crowdsourced cheat sheets. `tldr tar` gives the 5 common invocations
instead of 80 pages of `man tar`.
https://tldr.sh/

### htop ✓
Process viewer with mouse support. The `top` you'd actually want to use.
https://htop.dev/

### tree ✓
Recursive directory listing. `tree -L 2` to limit depth.

### direnv ✓
Per-directory environment via `.envrc`. Write `export DATABASE_URL=...`
in a project's `.envrc`, `direnv allow`, and the vars are auto-loaded
whenever you cd into the project. Cleaner than committing `.env` files.
https://direnv.net/

### tmux ✓
Terminal multiplexer. Persistent shell sessions, multiple panes per
window, survives ssh disconnects. `tmux new -s work` to start a session;
detach with `Ctrl-b d`, reattach with `tmux a -t work`.
https://github.com/tmux/tmux/wiki

### neovim ✓
Modern fork of Vim. Better defaults, Lua config, built-in LSP support.
`vim` is also installed for compatibility/muscle memory.
https://neovim.io/

### shellcheck ✓ (`apt`)
Bash linter. Catches quoting bugs, undeclared vars, common shell
footguns that bite as scripts grow. `shellcheck install.sh` is what
you'll reach for on the dotfiles bootstrap. Editor integrations exist
for VS Code, neovim LSP, IntelliJ; also wires into pre-commit. Pair
with shfmt for formatting.
https://www.shellcheck.net/

### shfmt ✓ (`apt`)
Bash formatter. `shfmt -w install.sh` rewrites a script in canonical
style (default: 8-col tabs, posix-ish). `shfmt -i 2 -w` for 2-space
indent. Pairs naturally with shellcheck — one formats, the other lints.
https://github.com/mvdan/sh

### pandoc ✓ (`apt`)
Universal document converter. Markdown ↔ docx ↔ pdf ↔ html ↔ epub ↔
LaTeX ↔ ~40 other formats. `pandoc input.md -o output.pdf` (PDF output
needs `texlive-xetex`, install on demand). Useful any time you need to
turn your markdown notes into something for a non-Linux audience, or
batch-convert old .docx → .md.
https://pandoc.org/

### ffmpeg ✓ (`apt`)
Media swiss army knife. Convert formats (`ffmpeg -i in.mov out.mp4`),
trim (`-ss 00:30 -t 60`), extract audio (`-vn -acodec copy`),
concatenate, overlay subtitles. Steep learning curve but the
investment compounds — basically every other media tool on Linux wraps
ffmpeg internally.
https://ffmpeg.org/ · cheat sheet:
https://gist.github.com/protrolium/e0dbd4bb0f1a396fcb55

### imagemagick ✓ (`apt`)
Batch image processing. `magick *.png -resize 50% small-*.png`,
`magick mogrify -format jpg *.png` (overwrite-in-place), composites,
watermarks, format conversion. The CLI is verbose but the docs are
extensive and most StackOverflow answers translate verbatim.
https://imagemagick.org/

### yt-dlp ✓ (`cli-tools`)
Downloader for YouTube + ~1000 other sites. `yt-dlp <url>` pulls the
best available stream; `-x --audio-format mp3` for audio-only; `--write-auto-subs
--sub-langs en-orig --convert-subs srt --skip-download` grabs just the
auto-generated SRT captions. Active fork of youtube-dl. Installed as the
upstream single-file zipapp to `~/.local/bin/yt-dlp` rather than via apt,
because the apt build (still 2024.04.09 on noble as of 2026) is too stale
to reliably fetch from current YouTube — `cli-tools` auto-removes the apt
version to avoid PATH-shadow confusion. Refresh later in place with
`yt-dlp -U` (works because the binary is user-writable). If `yt-dlp -U`
ever can't reach GitHub, just re-run `./install.sh cli-tools`.
https://github.com/yt-dlp/yt-dlp

### tig ✓ (`apt`)
TUI git history browser. `tig` walks the log + diffs; `tig blame
<file>` for interactive blame; `tig status` for an index manager
(similar to magit-status if you've seen Emacs). Smaller scope than
lazygit, but lovely for the "explore commits" workflow.
https://github.com/jonas/tig · keybindings cheat sheet:
https://jonas.github.io/tig/doc/manual.html#_keys

### dust ✓ (`cli-tools`)
Better `du`. Renders disk usage as visual ASCII bars showing where the
bytes actually are. `dust ~/.cache` beats `du -sh ~/.cache/* | sort -h`
every time. **Not in noble's apt repos** — installed from the official
.deb in `bootandy/dust` GitHub releases.
https://github.com/bootandy/dust

### broot ✓ (`cli-tools`)
Interactive file-tree navigator. Run `broot` (or `br` after the
one-time shell-shim install — see post-install note below) for a
navigable view with fuzzy search; `Alt-Enter` to cd to the highlighted
directory. **Not in noble's apt repos** — installed from the official
multi-arch zip in `Canop/broot` GitHub releases (extracts the
x86_64-linux-gnu binary).

**Post-install (one-time, per machine):** run `broot --install` to add
the `br` shell function to your `.bashrc` — it lets `br` change your
current shell's directory when you `Alt-Enter` from inside broot.
Plain `broot` works without it.
https://dystroy.org/broot/

### autorandr ✓ (`apt`)
Display profile switcher. `autorandr --save home` when docked at
external monitors, `autorandr --save mobile` when on the laptop
display alone — afterwards autorandr detects which displays are
connected and auto-applies the matching profile. Pairs with udev /
hotkey rules to re-apply on dock.
https://github.com/phillipberndt/autorandr

### brightnessctl ✓ (`apt`)
Screen brightness from the CLI. `brightnessctl set 50%` or
`brightnessctl set 10%-` (decrease). Useful for binding to custom
hotkeys (System Settings → Keyboard → Shortcuts → Custom), scripting,
or working over SSH where the keyboard brightness keys don't reach.
https://github.com/Hummer12007/brightnessctl

### Nerd Fonts ✓ (`fonts`)
FiraCode + JetBrainsMono Nerd Fonts. Adds glyphs that starship/eza/lazygit
use for branch icons, language badges, etc. **You must set your terminal
font** to one of these in your terminal's preferences for the glyphs to
render.
https://www.nerdfonts.com/

---

## Modern CLI add-ons (`cli-tools`)

### zoxide ✓
`cd` with frecency. `z fulcro` jumps to the most-visited dir matching
"fulcro" anywhere on disk. The shell init line is in `bash/.bashrc.local`;
zoxide learns from your normal `cd` usage automatically. After a week you
won't type full paths.
https://github.com/ajeetdsouza/zoxide

### git-delta ✓
Syntax-highlighted, side-by-side git diff viewer. **Not auto-wired into
gitconfig** — to enable, add this to `~/.gitconfig` or to
`dotfiles/git/gitconfig`:

```ini
[core]
    pager = delta
[interactive]
    diffFilter = delta --color-only
[delta]
    navigate = true
    line-numbers = true
    side-by-side = true
[merge]
    conflictstyle = diff3
[diff]
    colorMoved = default
```
https://github.com/dandavison/delta

### bottom / btm ✓
htop alternative with charts (CPU, memory, disk I/O, network) and a
process tree. Binary is `btm`. Press `?` for keybindings; mouse works too.
https://github.com/ClementTsang/bottom

### glow ✓
Markdown rendering in a terminal with paging and syntax highlighting.
`glow README.md` or `glow .` (interactive directory browser).
https://github.com/charmbracelet/glow

### gum ✓
TUI primitives for bash scripts. `gum choose` (interactive select),
`gum input` (prompt with placeholder), `gum confirm` (y/n), `gum spin`
(spinner around a long command), `gum file` (file picker). Drop into a
bash script to upgrade ugly `read -r` prompts. Pairs naturally with
`install.sh`'s interactive bits (the `repos` clone prompt would look
great with `gum choose all some none`). From Charm's apt repo (already
set up by the `cli-tools` section).
https://github.com/charmbracelet/gum

---

## Clojure tools (`clojure-tools`)

### clj-kondo ✓ (`clojure-tools`)
Clojure linter. Sub-second runs (GraalVM-native, no JVM startup).
Catches unresolved vars, arity mismatches, unused bindings, style
issues. The default Clojure linter — most editor integrations
(Cursive, Calva, lsp-mode) hook into it directly.

**Usage:**
- `clj-kondo --lint src test` — lint a project from the CLI.
- Editor integration is usually automatic once clj-kondo is on PATH.
- Per-project config in `.clj-kondo/config.edn`; commit it so the team
  shares the same rules.
- Seed configs from your dependencies once with
  `clj-kondo --copy-configs --dependencies --lint "$(clojure -A:dev -Spath)"`.

https://github.com/clj-kondo/clj-kondo

### zprint ✓ (`clojure-tools`)
Clojure / EDN formatter. Native binary (sub-second). Reads code on
stdin and writes formatted code to stdout. Configurable globally in
`~/.zprintrc` or per-project in `.zprint.edn`.

**Usage:**
- `zprint < input.clj > output.clj` — format one file.
- `cat input.clj | zprint '{:style :community}'` — apply the community
  style profile inline.
- Bulk-format with `fd`:
  `fd -e clj -x bash -c 'zprint < {} > {}.tmp && mv {}.tmp {}'`.
- For an editor save-action, point your editor's "format on save" at
  the `zprint` binary.

https://github.com/kkinnear/zprint

### antq ✓ (`clojure-tools`)
"Are New Things Quenchable" — outdated-deps checker. Reads `deps.edn`,
`project.clj`, or `shadow-cljs.edn` and reports which libs have newer
versions available. Registered as a clojure CLI tool, so it works in
any project from anywhere.

**Usage:**
- `clojure -Tantq outdated` — list outdated deps in the current project.
- `clojure -Tantq outdated :upgrade true` — interactively upgrade.
- Exclude a lib from upgrades with `^:antq/exclude` metadata on its
  coordinate in `deps.edn`.

https://github.com/liquidz/antq

---

## Code quality (`code-quality`)

### typos ✓ (`code-quality`)
Fast typo checker (Rust). Scans variable names, function names,
comments, and docs for likely misspellings. Tuned conservatively to
avoid false positives on technical vocab — much faster and saner than
running a human-grade spellchecker on code.

**Usage:**
- `typos` — scan the current directory.
- `typos --write-changes` — apply auto-fixes inline (commit first).
- Whitelist project-specific terms in `_typos.toml`:
  ```toml
  [default.extend-words]
  fulcro = "fulcro"   # not "fulcrum"
  ```
- Excellent in a pre-commit hook on a clean repo.

https://github.com/crate-ci/typos

### gitleaks ✓ (`code-quality`)
Secret scanner. Detects committed (or about-to-be-committed) API keys,
AWS credentials, JWT tokens, Slack webhooks, etc. Run after the fact
to audit history, or pre-commit to prevent damage.

**Usage:**
- `gitleaks detect --source .` — scan git history of the current repo.
- `gitleaks protect --staged` — scan staged changes only; non-zero
  exit blocks the commit when used in a pre-commit hook.
- `gitleaks dir <path>` — scan plain files (no git).
- Allowlist false positives in `.gitleaks.toml` per-project.

https://github.com/gitleaks/gitleaks

---

## JVM stack

### SDKMAN ✓ (`sdkman`)
Per-user manager for Java, Leiningen, Maven, Gradle (no sudo). Installed
under `~/.sdkman`. `sdk list java`, `sdk install java 21.0.5-tem`,
`sdk use java <ver>`. Don't pollute system Java with apt — keep it all
under SDKMAN.
https://sdkman.io/

### Java 21 Temurin ✓ (`sdkman`)
Eclipse Temurin LTS build, the de facto reference JDK. Installed via
SDKMAN under `~/.sdkman/candidates/java/`.
https://adoptium.net/

### Leiningen ✓ (`sdkman`)
The older Clojure build tool. Reads `project.clj`. Still widely used; many
older Clojure projects haven't migrated to deps.edn yet.
https://leiningen.org/

### Clojure CLI ✓ (`clojure`)
Modern Clojure build tool. Reads `deps.edn`. Installed via the official
prefix installer into `~/.local/` (no sudo). Use `clojure` or `clj`.
https://clojure.org/guides/deps_and_cli

### babashka — `bb` ✓ (`babashka`)
Fast-starting Clojure scripting (compiled with GraalVM, ~20ms startup).
Replace bash scripts with Clojure. Per-project task runner via `bb.edn`
(`bb tasks`, `bb run deploy`).
https://babashka.org/

---

## Node

### Node LTS via pnpm ✓ (`node`)
`pnpm runtime set node lts -g` installs Node into `$PNPM_HOME/bin`, taking
only the `node` binary from the official archive: no npm, npx or corepack.
A project pins its own Node with `pnpm runtime set node <version>`, which
writes `devEngines.runtime` to `package.json` and the download's checksum to
the lockfile. Replaced nvm on 2026-12-19.
https://pnpm.io/cli/runtime

### mise ✓ (`mise`)
Per-project tool versions from a `mise.toml` (node, pnpm, clj-kondo, ...).
`mise activate bash` in `.bashrc.local` puts a project's pinned versions
first on PATH inside it; pnpm's Node and SDKMAN serve everywhere else.
In a new project run `mise trust`, then `mise install`.
https://mise.jdx.dev/

---

## ThinkPad-specific (`thinkpad`)

### TLP + tlp-rdw ✓
Battery and power management daemon tuned for ThinkPads. Set-and-forget;
typically extends battery life 30-100% over stock kernel defaults.
`tlp-rdw` is the radio device wizard (auto-disables wifi when ethernet
plugs in, etc.). Config in `/etc/tlp.conf` if you want to tweak; defaults
are sensible. Check status: `sudo tlp-stat -s`.
https://linrunner.de/tlp/

### thinkfan ✓ (installed, NOT enabled)
Fan curve control. The package is installed but the service is
deliberately **not enabled** because thinkfan can damage hardware with a
bad config. Pick a sample config for the T490 from
https://github.com/vmatare/thinkfan/wiki, put it in `/etc/thinkfan.conf`,
then `sudo systemctl enable --now thinkfan`. Skip entirely if Mint's
default fan policy is fine for you.
https://github.com/vmatare/thinkfan

---

## Containers

### Docker Engine + compose plugin ✓ (`docker`)
Daemon + CLI + the v2 compose plugin (`docker compose up`, not the legacy
`docker-compose`). No GUI. Your user is added to the `docker` group on
install — **log out and back in once** for `docker` without `sudo` to
work.
https://docs.docker.com/

### Docker Desktop ◯ opt-in (`docker-desktop`)
Docker Inc.'s GUI app. Runs Docker in a hidden VM with ~2GB resident
memory. Adds value if you want a GUI for managing containers/images/
volumes or built-in Kubernetes; otherwise Engine alone is enough.
https://docs.docker.com/desktop/setup/install/linux/

---

## Editors / IDEs

### IntelliJ IDEA Community + Cursive ✓ (`ide`)
The dotfiles download a **pinned** IntelliJ IDEA Community Edition
tarball directly from JetBrains' CDN and extract it to
`~/.local/share/JetBrains/idea-community/`. No Toolbox, no Ultimate
trial — Community is FOSS and never expires. The version is pinned
(see `IDEA_CE_VERSION` in `install.sh`) because JetBrains' release API
currently returns a broken URL for the most recent IIC entry. To bump:
pick the newest version from the Community section of
https://www.jetbrains.com/idea/download/other.html (the entry with a
"Sources Archive" download — that's the Community marker), update
`IDEA_CE_VERSION`, delete `~/.local/share/JetBrains/idea-community/`,
and re-run `./install.sh ide`.
**Cursive** is a paid (free-for-non-commercial) IntelliJ plugin that's
the de facto standard for Clojure outside Emacs — install from inside
IntelliJ via Settings → Plugins → Marketplace.
https://www.jetbrains.com/idea/ · https://cursive-ide.com/

### VS Code ✓ (`vscode`)
Microsoft's editor. Good as a secondary editor for quick edits, web
files, or non-Clojure work. For Clojure inside VS Code, install **Calva**
from the Marketplace (separate from Cursive, similar idea).
https://code.visualstudio.com/

### Apostrophe ✓ (`notes`)
GTK markdown editor focused on distraction-free writing. Single-pane,
focus mode, dark theme. Best for journaling and one-off docs; pair with
LogSeq below if you want a cross-linked knowledge base.
https://gitlab.gnome.org/World/apostrophe

### LogSeq ✓ (`notes`) — second brain
Local-first, outliner-based knowledge base. Every line is a nestable
bullet; everything's stored as plain markdown + a JSON state file under a
vault directory you choose on first launch. Daily-journal is first-class
(open the app and you land on today's page). Backlinks, graph view, and
queries are built in. OSS (AGPL).

**Next steps after install:**
1. Launch LogSeq, pick a graph directory (e.g. `~/Documents/logseq/`) —
   that's where all your notes live as markdown files.
2. Optionally put that directory under git in a separate repo for
   version history, or under `~/Sync/` (see Syncthing) for p2p sync
   across devices.
3. The "Build Your Second Brain" / PARA / Zettelkasten methods all work
   in LogSeq — pick one as a starting structure rather than improvising.
4. If the outliner model feels wrong after 2-3 weeks, your markdown
   files are portable — Obsidian opens the same files unchanged.

https://logseq.com/ · docs: https://docs.logseq.com/

---

## Productivity (`productivity`)

### CopyQ ✓
Clipboard history manager. After install, open Settings → Shortcuts and
bind "Show/hide main window" (typical: Ctrl+Shift+V) so you can pull up
your clipboard history from anywhere. Supports images, filtering,
paste-as-plaintext, and scriptable transformations.
https://hluk.github.io/CopyQ/

### Ulauncher ✓
Keyboard-driven application launcher (Spotlight-style). **Not in
noble's apt repos** — installed from the upstream `ulauncher_*_all.deb`
on Ulauncher GitHub releases. Default hotkey is Ctrl+Space
(configurable in Preferences). Type to filter installed
apps, files, or run shell commands. Extension API for calculator, web
search, etc.
https://ulauncher.io/

### Espanso ✓
Text expander. Type a short trigger and it expands inline. Useful for
code snippets (`:defresolver` → Pathom boilerplate), email signatures,
dates, etc. One-time setup: `espanso service register` (adds to
autostart) then `espanso start`. Config under `~/.config/espanso/`.
https://espanso.org/

---

## Browsers, chat, gaming, media

### Google Chrome ✓ (`browsers`)
Standard browser, auto-updates via Google's apt repo. For frontend work
install React DevTools + Redux DevTools from the Chrome Web Store.
https://www.google.com/chrome/

### Discord ✓ (`chat`)
Voice/text chat. .deb auto-updates from inside the app.
https://discord.com/

### Slack ✓ (`chat`) — flatpak
Installed as a Flathub flatpak because Slack no longer publishes an apt
repo. `flatpak update com.slack.Slack` to update. Sandboxed — if a file
dialog can't see a folder, override the sandbox with Flatseal or
`flatpak override`.
https://slack.com/

### Steam ✓ (`gaming`)
Game client. Buy and install games (e.g. Terraria) through the Steam UI
after signing in — the dotfiles can't control what's installed inside
Steam.
https://store.steampowered.com/

### Zoom ✓ (`zoom`)
Video conferencing. .deb from zoom.us; updates in-app.
https://zoom.us/

### VLC, OBS Studio, Flameshot ✓ (`utils`)
VLC plays anything you throw at it. OBS Studio for screen recording and
streaming — you'll configure scenes on first launch. Flameshot is a much
better screenshot tool than Mint's default; bind a hotkey to
`flameshot gui` (System Settings → Keyboard → Shortcuts → Custom).
https://www.videolan.org/ · https://obsproject.com/ · https://flameshot.org/

### Spotify ✓ (`media-extra`) — flatpak
Music streaming client. Same UX as macOS/Windows. Sign in with your
Spotify account on first launch. Sandboxed; for keyboard media-key
support in Cinnamon, the standard MPRIS hooks just work.
https://www.spotify.com/

### Kooha ✓ (`media-extra`) — flatpak
Lightweight screen recorder. Quick MP4 / WebM / GIF captures with a
2-click flow. Much simpler than OBS for one-off recordings (bug
repro videos, demo clips). Supports area selection, audio, and
fade-in/fade-out countdowns.

**Next steps:**
1. First launch: pick a default output folder under Preferences →
   Saving Location (`~/Videos/recordings/` is a sane choice).
2. Optionally enable **delay** under Preferences so you have time to
   click away after pressing Record.
3. GIF output is convenient for bug reports but huge — prefer WebM or
   MP4 unless the destination only accepts GIF.

https://github.com/SeaDve/Kooha

### Dropbox + KeePassXC ✓ (`desktop`)
Cloud sync + password DB. KeePassXC loads your `.kdbx` file from your
synced Dropbox folder. Set Dropbox to selective-sync only your password
DB (not the whole tree) — see [`README.md`](README.md#dropbox--keepassxc-per-machine-manual).
https://www.dropbox.com/ · https://keepassxc.org/

---

## Learning (`anki`)

### Anki ✓ (`anki`) — flatpak
Spaced-repetition flashcards. Built around the SuperMemo SM-2 algorithm
(modernised) — you grade each card's difficulty when reviewing, and Anki
schedules the next showing accordingly. Heavy lifting for any
memorisation task: vocabulary, terminology, syntax, historical dates,
people's names.

**Next steps:**
1. Read the first two sections of the official manual:
   https://docs.ankiweb.net/getting-started.html and
   https://docs.ankiweb.net/background.html — Anki's mental model
   rewards 10 minutes of orientation.
2. Sign up for a free AnkiWeb account if you want cross-device sync to
   a phone (AnkiMobile on iOS is paid; AnkiDroid on Android is free).
3. Don't import giant pre-made decks; make your own cards from what you
   actually need to remember. Pre-made decks are tempting but rarely
   match your gaps.
4. Keep cards atomic — one fact per card. Two-sided cards (cloze
   deletions are usually better than basic Q/A) work well for code
   syntax and definitions.

https://apps.ankiweb.net/

---

## AI (`claude-desktop`)

### Claude Desktop ✓ opt-in (`claude-desktop`) — community-packaged
Anthropic's Claude desktop app. Anthropic publishes mac/win officially;
the Linux .deb is community-maintained at
https://github.com/aaddrick/claude-desktop-debian — that project tracks
upstream releases and ships ready-to-install .deb files. The dotfiles'
`claude-desktop` section pulls the latest amd64 .deb from there.

**Next steps:**
1. Launch **Claude** from the application menu (or by typing "Claude"
   in Ulauncher).
2. Sign in with your Anthropic account. Plan / usage state lives on
   the Anthropic side; the desktop app is just a UI.
3. Major value-add over the web app: MCP server support (file system,
   shell, GitHub, etc. as Claude-accessible tools) and projects with
   pinned context.
4. If Anthropic ships an official Linux build later, switch to that —
   `sudo apt remove claude-desktop` first, then install the official.

https://www.anthropic.com/claude · packaging:
https://github.com/aaddrick/claude-desktop-debian

---

## Languages (`japanese`)

### Japanese — fonts, locale, IME ✓ (`japanese`)
Full stack for reading and typing Japanese on Linux. Three independent
pieces:

- **Fonts**: `fonts-noto-cjk` + `fonts-noto-cjk-extra` (Noto CJK Sans
  and Serif, full weights + CJK extension B for rare kanji). Web pages,
  PDFs, terminal output that contains Japanese will now render
  correctly.
- **Locale**: `ja_JP.UTF-8` generated via `locale-gen`. Your shell's
  language stays English unless you `export LANG=ja_JP.UTF-8` — the
  locale just needs to exist so Japanese-aware apps can use it for
  date formats, sort order, etc.
- **IME** (input method): `fcitx5` + `fcitx5-mozc` + GTK3/GTK4/Qt5/Qt6
  frontends. Mozc is the open-source variant of Google Japanese Input
  — the modern default for typing Japanese on Linux. `im-config -n
  fcitx5` registers fcitx5 as your default IM (writes `~/.xinputrc`).

**Post-install (manual, per machine):**
1. **Log out and back in** (or reboot) so fcitx5 starts as your IM. A
   keyboard icon should appear in the Cinnamon panel/tray.
2. Run `fcitx5-configtool` (or "Fcitx 5 Configuration" from the menu).
   Under the *Input Method* tab, click `+` and add **Mozc** (Japanese)
   to the right-hand "Current Input Method" list.
3. **Hotkey conflict warning:** fcitx5's default trigger is
   **Ctrl+Space**, which is also Ulauncher's recommended hotkey.
   Rebind one of them:
   - `fcitx5-configtool` → *Global Options* → *Trigger Input Method*
     → set to Ctrl+Shift+Space (or pick your own).
   - OR Ulauncher *Preferences* → set a different hotkey.
4. **Typing flow:** press your trigger key to switch INTO Mozc.
   While in Mozc, the *Hankaku/Zenkaku* (半角/全角) toggle — usually
   bound to that key on a JP keyboard, or Shift+Space by default —
   switches between Romaji-passthrough and Hiragana/Katakana input.
   Type romaji and Mozc converts to hiragana / katakana / kanji
   candidates as you go; press Space to cycle candidates, Enter to
   commit.

**Verification:**
```
locale -a | grep ja_JP        # should show 'ja_JP.utf8'
fc-list :lang=ja | head        # should list Noto CJK families
cat ~/.xinputrc                # should contain 'run_im fcitx5'
```

**Mozc usage tips:**
- Switch input modes inside Mozc: hiragana (default), katakana
  (F7 to convert selection, or Ctrl+I to set mode), full-width
  alphanumeric (F9 / Ctrl+P), half-width alphanumeric (F10 / Ctrl+T).
- Add custom words/abbreviations: right-click the panel icon →
  *User Dictionary*.
- Mozc keyword search: typing `じょん` then space won't usually find
  English names; the User Dictionary is how you teach it your local
  vocabulary.

https://mozc.zewaren.net/ · https://github.com/google/mozc ·
https://fcitx-im.org/wiki/Fcitx_5

---

## Considering — need more info to decide

### psensor + lm-sensors ◯
**lm-sensors** reads CPU/motherboard temperatures via libsensors. Run
`sudo sensors-detect` once after install to pick which kernel modules to
load; then `sensors` in a terminal prints temperatures. **psensor** is a
GUI/tray app that graphs the same data over time and can alert on
thresholds. Useful for validating that thinkfan keeps temps under 80°C,
or catching a runaway process. Skip if you don't actively care about
temps — the ThinkPad's embedded controller already throttles dangerously
hot CPUs without help.
https://wpitchoune.net/psensor/

### fwupd + gnome-firmware ◯
**fwupd** is the system daemon that downloads + applies firmware updates
from the Linux Vendor Firmware Service (LVFS). Lenovo publishes BIOS/EC
firmware for T490s here several times a year (security fixes, microcode,
battery firmware). fwupd is almost certainly already installed — check
with `fwupdmgr get-devices`. **gnome-firmware** is the GUI; the CLI
alternative is `sudo fwupdmgr update`. Recommended — low overhead,
surfaces firmware your laptop manufacturer wants you to apply.
https://fwupd.org/ · https://gitlab.gnome.org/World/gnome-firmware

### Portal ◯ (Clojure library, not a system install)
Clojure data inspector. Add it as a `:dev` alias in your project's
`deps.edn`, start a REPL, and `tap>` any value — Portal opens a browser
tab that renders it as an interactive tree (tables, nested maps,
transducers all rendered nicely). Hugely useful for inspecting Pathom
resolver responses or complex Fulcro app state. No dotfiles install
needed; it's project-scoped.
https://github.com/djblue/portal

### mitmproxy ◯
Interactive HTTP(S) proxy. Run it, point a browser/app at it, see every
request/response and edit them mid-flight. Excellent for debugging API
calls a Fulcro client makes — modify a Pathom request body in-flight to
test edge cases, replay requests, capture flows to disk for replay.
Requires installing a CA cert on the device under test. Skip if Chrome
DevTools' Network panel is sufficient.
https://mitmproxy.org/

---

## Like to try later (commented in install.sh)

These were shortlisted but not enabled. Each has a short paragraph + a
"next steps" hint so you can decide on the fly. To install any of them
on demand, uncomment the relevant line in `install.sh`'s
`install_try_later()` block (and add `[try-later]=install_try_later` to
`SECTIONS`), or just `apt install` / `flatpak install` directly.

### Okular ➜
Feature-rich PDF reader with annotation, highlighting, sticky notes,
form filling. KDE app but works fine in Cinnamon. Far better than
Mint's default xreader for any PDF work. **Next steps after install:**
Settings → Configure Okular → Annotations to set highlight colours;
right-click any .pdf → Open With → set Okular as default. For
handwriting annotation, pair with `xournalpp`.
https://okular.kde.org/

### Syncthing ➜
Peer-to-peer file sync between your own devices. No cloud, no
third-party account. Each device runs a daemon; you pair via device
IDs. Web UI on http://localhost:8384/. **Next steps after install:**
`systemctl --user enable --now syncthing.service`; set a GUI password
in the Web UI; note your device ID (Actions → Show ID); pick a sync
parent like `~/Sync/`. Syncthing syncs, it does *not* back up — pair
with Vorta/Pika below if you also want backup.
https://syncthing.net/ · https://docs.syncthing.net/

### LibreOffice ➜ (already on Mint)
Open-source office suite (Writer / Calc / Impress / Draw). Ships
pre-installed with Linux Mint, so `apt install libreoffice` is usually
a no-op — listed here so you're aware it's the tool of choice for
.docx/.xlsx interchange. For better MS Office round-trip fidelity, see
OnlyOffice in the skipped list below.
https://www.libreoffice.org/

### ActivityWatch ➜
Local-only, privacy-respecting auto-tracker. Logs which app/window is
focused (no keystrokes, no content) into a local SQLite DB. Browse at
http://localhost:5600/. **Next steps after install:** install browser
extensions (Chrome Web Store + addons.mozilla.org search "ActivityWatch")
so per-domain time inside the browser shows up too; add `aw-qt.desktop`
to `~/.config/autostart/` to run on login. Wait ~a week before the
categorisation rules become useful.
https://activitywatch.net/ · https://docs.activitywatch.net/

### lazygit ➜
Full-screen TUI for git. Stage hunks, browse log, cherry-pick, resolve
conflicts — keyboard-driven, much faster than repeated
`git status` / `git add -p` cycles. Worth turning on once you have
repetitive multi-commit workflows.
https://github.com/jesseduffield/lazygit

### lazydocker ➜
Same idea for Docker. Browse containers, view logs in real-time, exec
into shells, restart services, manage volumes — all from a keyboard-
driven TUI. Pairs perfectly with Docker Engine.
https://github.com/jesseduffield/lazydocker

### just ➜
Task runner. `justfile` holds named commands, `just deploy` runs them.
Cleaner than scripts in `bin/`, simpler than `bb.edn` when the project
isn't Clojure. Available in apt.
https://github.com/casey/just

### httpie ➜
Pretty HTTP client. `http :3000/api/health` instead of the equivalent
curl invocation. Supports JSON bodies, auth, sessions. Good complement
to a saved-collection tool like Bruno.
https://httpie.io/

### GIMP ➜
Image editor (Photoshop-equivalent). Once-a-quarter tool for screenshot
annotation, format conversion, batch resize.
https://www.gimp.org/

### Inkscape ➜
Vector graphics editor (Illustrator-equivalent). For SVG editing, logo
work, print layouts.
https://inkscape.org/

### Audacity ➜
Audio editor. Voiceover recording, trimming podcasts, denoise / normalize
levels.
https://www.audacityteam.org/

### HandBrake ➜
Video transcoder. Re-encode video files for size or compatibility.
https://handbrake.fr/

### Vorta / Pika Backup ➜
GUI frontends for Borg, the de facto Linux backup engine — incremental,
deduplicated, encrypted. **Vorta** is feature-rich and Qt-based; **Pika
Backup** is the GNOME-native simpler option. Pick one (they wrap the
same engine, so backups made with one are readable by the other).
Worth turning on once you have important user data — Timeshift only
snapshots system files, not your `~/Documents`, `~/.config`, etc.
https://vorta.borgbase.com/ · https://apps.gnome.org/PikaBackup/

### rclone ➜
CLI sync for cloud providers (S3, B2, Google Drive, Dropbox, OneDrive,
~70 backends total). Pairs well with Borg/Vorta as an off-site backup
layer: borg-backup to a local repo, then `rclone sync` that repo to
remote object storage. Apt one-liner.
https://rclone.org/

### ProtonVPN ➜
Privacy-focused VPN with a polished Linux client (`proton-vpn-gnome-
desktop`). Free tier exists; paid plans unlock more locations and
features. Use case: untrusted networks (cafés, conference wifi), or
geo-restriction bypass for the legitimate kind. Bootstrap via Proton's
own apt repo (steps commented in `install_try_later`).
https://protonvpn.com/

### draw.io desktop ➜
Electron wrapper around drawio.com (now diagrams.net) — architecture
diagrams, flowcharts, ER diagrams, network diagrams. Saves as
`.drawio` (XML, version-controllable) or exports PNG/SVG. Files live
locally; no cloud account needed.
https://github.com/jgraph/drawio-desktop

### Ollama ➜
Local LLM runtime. Single curl-pipe-bash install adds a daemon + the
`ollama` CLI. Pull a model (`ollama pull llama3.2:3b`) and chat:
`ollama run llama3.2:3b`. Useful for offline coding help, classification,
summarisation. Resource-heavy — 8GB+ RAM for usable mid-size models;
larger models want a GPU. Worth trying when you want a local fallback
to Claude or just want to experiment with smaller models locally.
https://ollama.com/

### duf ➜
Better `df`. Color-coded filesystem overview, groups by type
(local / network / special), hides snap loop-mounts that clutter the
default `df -h` output. Drop-in muscle-memory replacement.
https://github.com/muesli/duf

### yazi ➜
Modern TUI file manager (Rust). Image previews in the terminal (with
kitty / wezterm graphics protocol), vim-style keys, very fast. Like
`ranger` but actively maintained and ~5-10× faster. Bind
`yazi --chooser-file=/tmp/yazi-pick` to a hotkey if you want it as a
file picker for other apps.
https://github.com/sxyazi/yazi

### vhs ➜
Terminal demo recorder. Write a `.tape` file describing keystrokes;
vhs runs them in a headless terminal and produces MP4 / GIF / WebM
output. Excellent for README demos, bug repros, CLI documentation.
From Charm's apt repo (already set up by the `cli-tools` section, so
this is a one-liner: `sudo apt install vhs`).
https://github.com/charmbracelet/vhs

### powertop ➜
Power consumption analyzer. Complement to TLP. `sudo powertop` shows
per-process wakeups + which devices are keeping the CPU active.
`sudo powertop --auto-tune` applies most of its suggestions
automatically (USB autosuspend, PCIe ASPM, audio codec power-save).
Run after every major kernel upgrade to re-verify.
https://github.com/fenrus75/powertop

### scrcpy ➜
Mirror an Android phone to the laptop over USB or wifi, with full
mouse + keyboard control. Useful for development demos, taking
screenshots of mobile apps, screen-sharing your phone in a video call.
Phone needs USB debugging enabled (Settings → Developer options).
https://github.com/Genymobile/scrcpy

### podman ➜
Daemon-less, rootless Docker alternative. Runs containers as your user
(no `docker` group). CLI is drop-in compatible with `docker` — `alias
docker=podman` works for ~95% of cases. Good choice if you want to
reduce attack surface (no privileged daemon) or if you ship to a
Red Hat / OpenShift cluster.
https://podman.io/

### tesseract-ocr ➜
OCR (optical character recognition). `tesseract image.png -` extracts
text from an image. Useful for paywalled-content screenshots, diagrams
with text labels you want to copy, scanning a whiteboard photo. The
`tesseract-ocr-eng` package adds the English language data; apt
suggests it. For other languages, install the corresponding
`tesseract-ocr-<lang>` package.
https://github.com/tesseract-ocr/tesseract

### dog ➜
Modern `dig` replacement for DNS queries. Color output, JSON option,
sensible defaults. `dog example.com` is more readable than
`dig example.com +short`. Rust, single binary.
https://github.com/ogham/dog

### bandwhich ➜
Live per-process network bandwidth monitor. Answers "what's using my
wifi?" when something feels slow. Requires `sudo` because it reads
packet counters from the kernel.
https://github.com/imsnif/bandwhich

### fastfetch ➜
System info display, the maintained successor to neofetch (which is
unmaintained). Run for ricer aesthetics, but also genuinely useful for
documenting "what is this machine" when sharing logs or config
snapshots. Config in `~/.config/fastfetch/config.jsonc`.
https://github.com/fastfetch-cli/fastfetch

### xclip / xsel ➜
Clipboard manipulation from the CLI (X11; Cinnamon uses X11 by
default). `xclip -selection clipboard < file.txt` copies file contents
to your clipboard; `xclip -selection clipboard -o` pastes back to
stdout. `xsel` does the same with slightly different flags. Useful in
scripts that want to make output pasteable, or hotkey bindings that
generate text on demand.
https://github.com/astrand/xclip · https://github.com/kfish/xsel

### moreutils ➜
A grab-bag of small unix utilities you didn't know you needed:

- **`sponge`** — read all stdin before writing. Fixes the
  `cat foo | sort > foo` truncation footgun: `sort foo | sponge foo`.
- **`ts`** — timestamp each line of a stream (`tail -f log | ts`).
- **`vidir`** — edit a directory listing as a text file; renames /
  moves the files to match what you saved.
- **`vipe`** — insert your `$EDITOR` mid-pipeline
  (`echo foo | vipe | bar`).
- **`parallel`** — run commands in parallel (note: GNU parallel is a
  different package, often more powerful).
- **`pee`** — like `tee` but for commands, not files.

https://joeyh.name/code/moreutils/

---

## Brainstormed but skipped (reference)

### Emacs + CIDER ◌
Emacs is the other half of the Clojure world (Cursive being most of the
rest). CIDER is its REPL plugin. Worth having Emacs installed even if
you don't use it primarily — many Clojure tutorials and conference talks
demo CIDER, and following along is easier when you can. `apt install
emacs`; CIDER and personal config are managed inside Emacs itself.
https://www.gnu.org/software/emacs/ · https://docs.cider.mx/

### clojure-lsp ◌
Language server for Clojure. Powers Clojure features in VS Code (via
Calva), Emacs (lsp-mode/eglot), Neovim. Cursive has its own engine and
doesn't need this. Single-binary download.
https://clojure-lsp.io/

### Calva (VS Code extension) ◌
Clojure/ClojureScript support inside VS Code: REPL, evaluation, go-to-
definition, refactoring. Free and OSS. If you want a Clojure REPL in VS
Code (which you have installed), grab it from the VS Code Marketplace —
no system install.
https://calva.io/

### Firefox Developer Edition ◌
Firefox build pre-configured for developers with its own profile.
Notably better CSS Grid inspector, flexbox tools, and accessibility tree
than Chrome. Some folks keep both installed for cross-browser checks.
Distributed as a .tar.bz2 from Mozilla — no apt package.
https://www.mozilla.org/firefox/developer/

### React + Redux DevTools ◌
Browser extensions, not system tools. Install from the Chrome Web Store
or Firefox Add-ons. React DevTools shows the component tree + props
inspector; Redux DevTools shows state diffs and lets you time-travel
through actions.
https://react.dev/learn/react-developer-tools

### redis-tools ◌
`apt install redis-tools` gets you `redis-cli` (and `redis-benchmark`)
without a local Redis server. Useful for connecting to a remote Redis
(e.g. staging cache) for inspection.
https://redis.io/docs/latest/develop/connect/cli/

### postgresql ✓ (`postgres`)
The `postgres` section installs the host `psql`/`pg_dump`/`createdb` client
(**v18**, from the PGDG apt repo — noble only ships 16) **and** provisions an
on-demand *dockerized* server: a named `pgdev` container (`postgres:18`,
persistent volume) that is left **stopped** — nothing runs on boot. Bring it up
with `pgdev up`, down with `pgdev down` (see `bash/aliases.sh`). Opt-in (not in
the default run); depends on the `docker` section.
`DATABASE_URL=postgres://postgres:postgres@localhost:5432/statecharts_dev`
To move an existing PG-17 dev volume to 18 (dev data is disposable):
`pgdev down; docker rm pgdev; docker volume rm pgdev-data; ./install.sh postgres`.
https://www.postgresql.org/

### Signal Desktop ◌
End-to-end encrypted messaging. Apt repo from signal.org. Pairs to your
phone via QR code; messages sync.
https://signal.org/download/linux/

### Thunderbird ◌
Mozilla's email + calendar client. Heavy but capable. In apt.
https://www.thunderbird.net/

### DBeaver Community ◌
Universal DB GUI client, JDBC-based. See [`suggestions.md`](suggestions.md)
for full rationale; tl;dr — skipped because you might be 100%
Datomic / XTDB.
https://dbeaver.io/

### Bruno ◌
File-based API client (Postman alternative). See [`suggestions.md`](suggestions.md);
skipped because REPL-driven testing currently covers your needs.
https://www.usebruno.com/

### Obsidian ◌
Markdown knowledge-base app — closest competitor to LogSeq, which you
*did* install (see Notes section above). Obsidian is free-form prose
rather than outliner; massive plugin ecosystem; not OSS. If LogSeq's
outliner model frustrates you, install Obsidian instead — both can read
the same markdown vault, so migration is just pointing the new app at
the existing directory.
https://obsidian.md/

### Anytype, Trilium ◌
Two more knowledge-base alternatives if LogSeq + Obsidian both feel wrong:
**Anytype** is object-relational (you define types like Book / Person /
Project with typed fields) — more structured than markdown apps;
ecosystem is newer. **Trilium / TriliumNext** is a power-user web-app-
style notebook with templating + scripting, runs locally or self-hosted.
https://anytype.io/ · https://github.com/TriliumNext/Trilium

---

## Other tools and notes

### SQLite — `sqlite3` ✓ (`apt`)
Installed by the `apt` section. Use `sqlite3 path/to/db.sqlite` to open
a database interactively; `.schema`, `.tables`, `.dump`, then ordinary
SQL. For Clojure/Java projects, add the JDBC driver
`org.xerial/sqlite-jdbc` to your `deps.edn` — no system install needed
for the driver, the CLI is just for ad-hoc inspection.
https://www.sqlite.org/cli.html · https://github.com/xerial/sqlite-jdbc

### Night Light (flux-style colour shifting)
**Linux Mint Cinnamon has Night Light built in** as of Cinnamon 6.x
(shipped in Mint 22). Open *System Settings → General → Night Light*
(or *Color*, depending on Cinnamon version), toggle on, set sunrise/
sunset or custom hours, pick a colour temperature. No install required.

If you'd rather use an external tool (e.g. for more control, or for
running it from a script):

- **redshift** — classic, X11-only. `apt install redshift redshift-gtk`.
  Configure in `~/.config/redshift.conf` or via the GTK frontend.
  https://github.com/jonls/redshift
- **gammastep** — modern fork of redshift; supports both X11 and Wayland.
  `apt install gammastep`. Use this if you might ever switch to a Wayland
  session.
  https://gitlab.com/chinstrap/gammastep

### Linux Mint Update Manager + Driver Manager
Two important GUIs that ship with Mint:

- **Update Manager** (menu → Administration → Update Manager, or
  `mintupdate`) — apt + flatpak update queue with a friendly UI. The
  dotfiles' `system-update` section does the same job from the CLI.
- **Driver Manager** (menu → Administration → Driver Manager, or
  `mintdrivers`) — proprietary driver picker. Run once after first
  install; re-run on hardware changes or major kernel upgrades.

### Timeshift
System snapshot tool, ships pre-installed with Mint. Set up weekly
snapshots so a bad kernel/driver upgrade is rollback-able. Worth opening
once and enabling — the default config is sensible.
https://teejeetech.com/timeshift/
