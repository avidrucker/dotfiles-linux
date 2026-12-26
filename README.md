# dotfiles

Bootstrap a fresh Linux Mint / Ubuntu dev machine in one command.

## Quick start (fresh machine)

```bash
sudo apt-get update && sudo apt-get install -y git curl gh
gh auth login                                            # interactive, one-time
git clone https://github.com/avidrucker/dotfiles-linux ~/dotfiles
cd ~/dotfiles && ./install.sh
./install.sh repos                                       # opt-in: bulk-clone repos.txt
```

Then open a new terminal (or `source ~/.bashrc`) and set your terminal
font to a Nerd Font — either **FiraCode Nerd Font** or **JetBrainsMono Nerd Font**
(both are installed by the `fonts` section).

`gh auth login` is needed for the `repos` section and for pushing; cloning
this public repo needs no login.

## What it installs

- **System upgrades (`system-update`):** `apt update && apt full-upgrade -y` — runs first so later installs build on a current base
- **System (apt):** git, vim, neovim, tmux, bat, ripgrep, fd, fzf, jq, gh, tldr, htop, tree, direnv, eza, build-essential, **sqlite3**, **pandoc** (universal doc converter), **shellcheck + shfmt** (bash lint + format), **ffmpeg + imagemagick** (media swiss army knives), **tig** (git history TUI), **autorandr + brightnessctl** (laptop displays)
- **Desktop apps (apt):** Dropbox, KeePassXC — both require manual login after install
- **JVM stack:** Java 21 (Temurin) and Leiningen via SDKMAN; Clojure CLI via its official prefix installer (no sudo)
- **Clojure scripting:** babashka (`bb`)
- **pnpm and Node:** pnpm 12 (standalone, needs no Node), and Node LTS installed by pnpm (`pnpm runtime set node lts -g`) with no npm, npx or corepack; `npm`, `npx` and `corepack` in `~/.local/bin` are blockers that exit with an error
- **Rust (`rust`):** the `cargo`/`rustc` toolchain via **rustup** (user-local, no sudo). Honors any project's `rust-toolchain.toml` channel pin automatically — provisioned to build/run [`rukai/brawllib_rs`](https://github.com/rukai/brawllib_rs) for Project M 3.6 datamining (channel 1.92). Re-running the section runs `rustup update` to keep the toolchain fresh. The `wasm32-unknown-unknown` target is left out (native examples don't need it; `rustup target add wasm32-unknown-unknown` if you want the visualiser). The PM `.pac` game data is **copyrighted and user-supplied** — never downloaded; the section only `mkdir`s `~/Documents/Study/Rust/pm-data/` and exports `PM_BRAWL_DUMP` / `PM_MOD_DIR`
- **Python (`python`):** `python3-venv` + `python3-pip` + `pipx` — the venv/pip tooling Ubuntu/Mint splits out of the base `python3` package (without it `python3 -m venv` fails with "ensurepip is not available"). Per-project dev deps like pytest belong in a project venv, not the global env
- **Shell:** starship prompt + Nerd Fonts (FiraCode + JetBrainsMono) + fzf keybindings + aliases
- **Browser (`browsers`):** Google Chrome via Google's official apt repo
- **Sova (`sova`):** [Sova](https://github.com/Naomarik/sova) via its own installer, which asks before it adds anything. Skipped when already installed; upgrade with `REFRESH_SOVA=1 ./install.sh sova`. The packages for its voice support (cmake, libvulkan-dev, glslc) come from the `apt` section
- **Chat (`chat`):** Discord (.deb from official CDN) + Slack (flatpak via Flathub)
- **Container runtime (`docker`):** Docker Engine + compose plugin via Docker's official apt repo; adds you to the `docker` group (log out / back in to take effect)
- **Container GUI (`docker-desktop`, opt-in):** Docker Inc.'s GUI app, .deb from desktop.docker.com. Heavy (runs a VM); engine + CLI is enough for most workflows — only run this when you specifically want the GUI
- **Editor (`vscode`):** VS Code via Microsoft's official apt repo
- **IDE (`ide`):** IntelliJ IDEA Community Edition installed directly from JetBrains' tarball into `~/.local/share/JetBrains/idea-community/` + a `.desktop` entry. Install Cursive from inside IntelliJ's Marketplace
- **Gaming (`gaming`):** `steam-installer` — Steam self-bootstraps on first launch; buy / install games (Terraria, etc.) through the Steam client UI
- **Notes (`notes`):** Apostrophe (GTK, distraction-free markdown editor)
- **Utilities (`utils`):** VLC, OBS Studio, Flameshot
- **ThinkPad (`thinkpad`):** TLP + tlp-rdw (battery), thinkfan (thermal — installed but not enabled until you write `/etc/thinkfan.conf`)
- **CLI add-ons (`cli-tools`):** zoxide (smart cd), git-delta (diff viewer), bottom/btm (htop alternative), **dust** (better du), **broot** (file-tree navigator), glow (markdown in terminal), **gum** (TUI primitives for bash scripts), **yt-dlp** (YouTube + ~1000 other sites). bottom/dust/broot/yt-dlp install from GitHub releases — bottom/dust/broot aren't in noble's apt repos at all, and the apt yt-dlp lags upstream by months which routinely breaks YouTube. The apt yt-dlp (if present) is auto-removed by this section. Refresh in place later with `yt-dlp -U`.
- **Clojure tools (`clojure-tools`):** clj-kondo (linter), zprint (formatter), antq (outdated deps checker) — runs after `clojure` since antq is a clojure CLI tool
- **Code quality (`code-quality`):** typos (typo scanner), gitleaks (secret scanner) — both single-binary GitHub releases dropped in `~/.local/bin`
- **Zoom (`zoom`):** Official .deb from zoom.us
- **Productivity (`productivity`):** CopyQ (clipboard history), Ulauncher (Spotlight-style launcher), Espanso (text expander, 2.x via upstream .deb)
- **Media extras (`media-extra`):** Spotify + Kooha (lightweight screen recorder) via Flathub
- **Learning (`anki`):** Anki spaced-repetition flashcards (flatpak)
- **Notes (`notes`):** also installs **LogSeq** (second-brain markdown knowledge base) alongside Apostrophe
- **Claude Desktop (`claude-desktop`, opt-in):** community-packaged .deb from `aaddrick/claude-desktop-debian` (Anthropic ships mac/win officially)
- **Japanese (`japanese`):** Noto CJK fonts, `ja_JP.UTF-8` locale, fcitx5 + Mozc IME stack (the modern default for typing Japanese on Linux). Manual one-time setup after install — see [`guide.md`](guide.md#japanese--fonts-locale-ime-) for the configtool walk-through, including how to handle the Ctrl+Space conflict with Ulauncher

Shortlisted but not installed (Okular, Syncthing, LibreOffice install
helper, ActivityWatch — plus Vorta/Pika, rclone, ProtonVPN, draw.io,
Ollama, lazygit/lazydocker, just, httpie, GIMP, Inkscape, Audacity,
HandBrake): see [`guide.md`](guide.md#like-to-try-later-commented-in-installsh)
for paragraphs and `install_try_later()` (commented) in `install.sh` for
the install commands.

See [`guide.md`](guide.md) for one-paragraph descriptions of every installed tool plus everything brainstormed-but-skipped and the "like to try later" shortlist. [`suggestions.md`](suggestions.md) is the older catalogue (DBeaver, Bruno, Obsidian, Logseq) with full rationale.

## Re-running

The script is idempotent — re-running skips anything already installed.

## Updating an existing install

When this repo gets new sections (or new items inside a section like an
extra font), pull and re-run on each machine:

```bash
cd ~/dotfiles
git pull
./install.sh              # safe: existing tools/fonts are skipped
```

To touch only the section that changed, name it explicitly — e.g. after a
new Nerd Font is added:

```bash
./install.sh fonts
```

## Running only one section

```bash
./install.sh apt
./install.sh sdkman babashka
```

Sections: `system-update apt desktop sdkman clojure clojure-tools babashka node python rust starship fonts symlinks git browsers chat docker docker-desktop vscode pwsh ide gaming notes utils thinkpad cli-tools code-quality zoom productivity media-extra anki japanese claude-desktop verify claude repos`

GUI / app sections (`browsers chat docker vscode ide gaming notes utils`) run at
the end of the default order so they don't slow down a re-run that's only
refreshing dev tooling. Re-run any one with e.g. `./install.sh chat`.

## Verifying the install

Every `./install.sh` run ends with an automatic `verify` pass that checks each
section's expected end-state (apt packages, files, binaries on PATH, flatpaks,
gh auth, docker group membership, etc.). Output legend:

- `✓` present and correct
- `✗` missing — re-run the listed section
- `⚠` action required (e.g. `gh auth login`, log out/in for docker group)

Run it standalone any time:

```bash
./install.sh verify        # or: dotfiles verify
```

`verify` is also wired in `SECTIONS`, so it's safe to mix with other sections
(e.g. `./install.sh fonts verify`). When invoked explicitly, the auto-verify
pass is skipped to avoid double output.

The `git` section writes a thin `~/.gitconfig` that `[include]`s the tracked
`git/gitconfig` (your identity, defaults, aliases). Machine-specific credential
helpers stay in `~/.gitconfig` and are added by `gh auth setup-git` — the
section runs it automatically if `gh` is already authenticated, otherwise prints
a reminder to run `gh auth login && gh auth setup-git` after install.

## Private add-ons

This repo can be used on its own. A separate private repo may add to it
through optional files, each skipped when missing:

- `~/.bashrc.private`, loaded at the end of `bash/.bashrc.local`
- `~/.gitconfig.private`, included from `git/gitconfig`
- `~/.tmux.private.conf`, loaded at the end of `tmux/.tmux.conf`
- `~/.config/dotfiles/private-patterns.txt`, extra patterns for the
  pre-commit guard below

The private repo links those files; this repo never links them and never
writes to anything the private repo owns.

**Pre-commit guard:** `githooks/pre-commit` blocks a commit whose added
lines match a pattern in `~/.config/dotfiles/private-patterns.txt`, or that
adds a `CLAUDE.md` or a Claude Code `settings.json`. The `git` section of
`install.sh` turns it on with `git config core.hooksPath githooks`.

**Pre-push guard:** `githooks/pre-push` checks exactly the commits being
pushed: a `gitleaks` secret scan plus the same two checks as the pre-commit
guard. It stops the push if any check finds something, or if `gitleaks` is
not installed (`./install.sh code-quality` installs it). It also catches
commits made with `git commit --no-verify`.

`repos` is opt-in too. It reads [`repos.txt`](repos.txt) — one line per repo,
`<owner/repo> <path relative to $HOME>` — and prompts you to clone **a**ll,
**s**ome (per-repo y/N), or **n**one. Idempotent: already-cloned repos are
skipped. Requires `gh auth login` first. Edit `repos.txt` freely; comments
(`#`) and blank lines are ignored. Destinations are relative to `$HOME`, so
the manifest can clone into any folder under `$HOME`.

## Layout

```
~/dotfiles/
├── install.sh              # bootstrap entrypoint
├── bash/
│   ├── .bashrc.local       # sourced from ~/.bashrc — env, PATH, tool init
│   └── aliases.sh          # bash aliases (sourced by .bashrc.local)
├── config/
│   └── starship.toml       # symlinked to ~/.config/starship.toml
├── git/
│   └── gitconfig           # included from ~/.gitconfig (identity + defaults)
├── githooks/
│   └── pre-commit          # blocks private content (see Private add-ons)
├── repos.txt               # bulk-clone manifest for `./install.sh repos`
├── README.md               # how to install + per-machine manual steps
├── guide.md                # what each tool does + alternatives + try-later list
└── suggestions.md          # earlier catalogue of considered-and-skipped tools
```

The script:
- symlinks `bash/.bashrc.local` → `~/.bashrc.local`
- symlinks `config/starship.toml` → `~/.config/starship.toml`
- appends one source-line block to `~/.bashrc` (idempotent, marked with `# >>> dotfiles bashrc.local >>>`)

## After install

Set your terminal font to a Nerd Font — either **FiraCode Nerd Font** or
**JetBrainsMono Nerd Font** — so the starship glyphs render correctly.

### Dropbox + KeePassXC (per-machine, manual)

The `desktop` section installs the apps but selective-sync state and account
login live in Dropbox's per-machine config, not in dotfiles.

1. Launch Dropbox from the menu (or run `dropbox start -i` to trigger the
   first-run download of its proprietary daemon).
2. Sign in. Dropbox creates `~/Dropbox/` and begins syncing.
3. **Before the full tree downloads:** open Dropbox preferences →
   *Sync* → *Selective Sync* and deselect every subfolder so only the root
   files (e.g. your `.kdbx`) sync down.
4. Open KeePassXC and load the `.kdbx` from `~/Dropbox/`.

### IntelliJ IDEA + Cursive (per-machine, manual)

The `ide` section downloads a **pinned** IntelliJ IDEA **Community
Edition** tarball directly from JetBrains' CDN (see `IDEA_CE_VERSION`
in `install.sh`), extracts it to
`~/.local/share/JetBrains/idea-community/`, and creates a `.desktop`
entry. Toolbox is deliberately not used — it pushes Ultimate trials and
doesn't reliably surface Community in its install catalog.

> The version is pinned because JetBrains' release API currently
> advertises a Community 2025.3 release whose tarball is not on the CDN
> (404), and whose API-reported URL points to the Ultimate file. The
> newest installable Community at the moment is **2025.2.6.2**.

1. Launch **IntelliJ IDEA Community Edition** from the application menu
   (or run `~/.local/share/JetBrains/idea-community/bin/idea.sh`).
2. Open IntelliJ → *File > Settings > Plugins > Marketplace* → search
   **Cursive** → *Install*. Restart IntelliJ when prompted.
3. Cursive is free for non-commercial use; accept the EULA on first launch.

To upgrade IntelliJ later: open the Community section of
[the JetBrains downloads page](https://www.jetbrains.com/idea/download/other.html)
(the entries with a *Sources Archive* link — that's the Community
marker), bump `IDEA_CE_VERSION` in `install.sh`, delete
`~/.local/share/JetBrains/idea-community/`, and re-run `./install.sh ide`.

### Hardware drivers (per-machine, manual)

Driver choices (proprietary NVIDIA vs. nouveau, broadcom-wl vs. b43, etc.)
are opinionated and best made interactively, so the dotfiles deliberately
don't touch them. After install, open Mint's **Driver Manager**:

- Menu → Administration → *Driver Manager* (or run `mintdrivers` from a
  terminal)

It auto-detects your hardware, surfaces proprietary vs. open-source
alternatives, and applies your choice. Reboot when prompted. Re-run any
time hardware changes (new GPU, new WiFi card, kernel upgrade that
needs newer drivers).

### Docker group membership (per-machine, manual)

The `docker` section adds your user to the `docker` group so you can run
`docker` without `sudo`. Group membership doesn't apply to the current
shell — **log out and back in** (or reboot) once after running the
section, then verify with `docker run --rm hello-world`.

### Steam + Terraria (per-machine, manual)

The `gaming` section installs `steam-installer` only. Games — including
Terraria — are installed through the Steam client itself.

1. Launch Steam from the menu. It self-bootstraps on first launch
   (downloads the actual client into `~/.local/share/Steam` or similar).
2. Sign in with your Steam account.
3. In your Steam library, install Terraria (or any other game you own).
   Steam handles the dependencies; no apt work needed.

### Slack (flatpak)

Installed as a Flathub flatpak rather than a system .deb because Slack no
longer ships an apt repo. Launch from the menu as usual. To update
manually: `flatpak update com.slack.Slack`. Flatpaks are sandboxed; if a
file-picker dialog can't see a folder, give Slack permission via
*Flatseal* or `flatpak override`.

### thinkfan (per-machine, manual)

The `thinkpad` section installs thinkfan but leaves the service **disabled**
because a bad fan config can damage hardware. Pick a T490 sample config from
<https://github.com/vmatare/thinkfan/wiki>, write it to `/etc/thinkfan.conf`,
then `sudo systemctl enable --now thinkfan`. Skip entirely if Mint's default
fan behaviour is fine for you.

### Productivity tools — first-run hotkeys (per-machine, manual)

After the `productivity` section runs, each app needs one-time setup:

1. **CopyQ** — Settings → Shortcuts → bind *Show/hide main window*
   (typical: Ctrl+Shift+V).
2. **Ulauncher** — Preferences → set hotkey (typical: Ctrl+Space).
3. **Espanso** — `espanso service register` (one-time autostart), then
   `espanso start`. Config under `~/.config/espanso/`.

### git-delta — pretty diff viewer (manual, optional)

The `cli-tools` section installs `git-delta` but does not auto-wire it
into your gitconfig. See [`guide.md`](guide.md#git-delta-) for the
exact `[core]` / `[delta]` block to paste into `~/.gitconfig` (or into
`dotfiles/git/gitconfig` to share across machines).

### Night Light (no install needed)

Linux Mint Cinnamon ships with **Night Light** built in: System Settings →
*General* (or *Color*) → *Night Light* — toggle on, set hours and colour
temperature. No need for redshift / f.lux / gammastep unless you want
external/scripted control. See [`guide.md`](guide.md#night-light-flux-style-colour-shifting)
for alternatives.
