#!/usr/bin/env bash
# dotfiles/install.sh — idempotent bootstrap for a fresh Linux Mint / Ubuntu dev machine.
# Re-running is safe: each section checks before installing.
#
# Usage:
#   ./install.sh              # run everything
#   ./install.sh apt          # run only the apt section
#   ./install.sh sdkman node  # run multiple sections
#
# Sections: apt desktop sdkman clojure babashka pnpm node mise playwright mermaid python rust datascience piper tailscale sova starship fonts symlinks git claude claude-skills claude-personal-skills codex codex-skills docker postgres repos pwsh dolphin
#
# ---------------------------------------------------------------------------
# Future improvements (TODO list — discussed but not yet implemented):
#
#   - Per-package apt fallback helper:
#       apt_install_or_warn pkg1 pkg2 ... — tries each individually so a single
#       missing package warns instead of cascade-failing the whole batch (the
#       way productivity/copyq+ulauncher silently lost copyq before we split
#       them). Useful as a defensive guard in install_apt's big curated list.
#
#   - Verify also checks systemd service ACTIVE state for services we enable:
#       Currently we do this for tlp.service; extend the same pattern to
#       syncthing.service (when sync is enabled), docker.service, and any
#       other unit the script enables. Distinguish "enabled but not running"
#       (warn) from "running" (ok).
#
#   - A `dotfiles doctor` mode (./install.sh doctor):
#       Dry-runs each section's prerequisite checks (`have X`, `dpkg -s Y`,
#       URL HEAD checks) and reports what WOULD be installed, without
#       writing anything. Slower than `verify`, more thorough. Useful for
#       pre-flighting on a new machine.
#
#   - End-of-run summary deduplication:
#       Currently the post-run banner shows FAILED_SECTIONS (non-zero exits)
#       and the verify output (missing artifacts) as two separate lists.
#       Merge into one "what still needs fixing" panel that consolidates
#       both signals and gives one re-run command.
#
#   - Generic robust install helper:
#       try-apt → try-deb-from-github → try-flatpak fallback chain, driven
#       by a per-tool config block (apt-name, gh-repo + asset pattern,
#       flatpak-id). Consolidates the ad-hoc fallback code in cli-tools,
#       clojure-tools, code-quality, productivity, claude-desktop, ide,
#       and others.
#
#   - Track installed binary VERSIONS in verify output:
#       Currently verify says ✓/✗. Could also say "✓ btm 0.12.3" for tools
#       where we know the source, which would help with the "is my GitHub-
#       release tool stale?" question without round-tripping to the API.
# ---------------------------------------------------------------------------
#
# ---------------------------------------------------------------------------
# Version-selection policy: "most up-to-date, while still very stable".
#
# Each tool sits on one of four tracks, chosen for its update cadence and
# blast radius. When adding a new tool, pick the track that fits — don't
# invent a fifth.
#
#   1. releases/latest (GitHub API)
#        For single-binary tools where the maintainer marks each release as
#        latest only after smoke-testing. GitHub's `/releases/latest` skips
#        pre-releases automatically, so this IS the "latest stable" track.
#        Examples: btm, dust, broot, yt-dlp, typos, gitleaks, zprint,
#        ulauncher, espanso, claude-desktop, nerd-fonts.
#        Refresh: REFRESH_<TOOL>=1 ./install.sh <section> (see check-versions).
#
#   2. Upstream apt repo (signed-by keyring)
#        For vendor-maintained tools where the vendor ships a stable apt
#        channel — routine `apt-get upgrade` keeps them current with no
#        bespoke logic needed. Preferred over `releases/latest` when
#        available because it integrates with system update.
#        Examples: Chrome, Docker, VS Code, Charm tools (glow/gum).
#
#   3. Distro apt (Ubuntu/Mint)
#        Default for tools where the distro version is good enough and
#        cadence doesn't matter (git, vim, tree, jq, etc.). The risk is
#        the distro lagging upstream so far that features break (the
#        original yt-dlp problem). When that happens, MIGRATE the tool
#        to track 1 or 2 — don't try to make apt do something it can't.
#
#   4. LTS / pinned major (with floating patch where possible)
#        For big toolchains where the major version is a deliberate
#        choice but patch upgrades are safe.
#          - Java: query SDKMAN for latest 21.x-tem at install time
#            (LTS = 21; bump major only when a new LTS lands and stabilises)
#          - Node: `pnpm runtime set node lts -g` (the current LTS line; pnpm picks)
#
# Operational checkpoint:
#   ./install.sh check-versions   # report-only audit of track-1 tools
# Recommended cadence: weekly or before any "I'm about to do real work" moment.
# ---------------------------------------------------------------------------

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_PREFIX="[dotfiles]"

log()  { printf "\n%s %s\n" "$LOG_PREFIX" "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

# Ensure flatpak is installed and the Flathub remote is registered.
# Used by sections that install Flathub apps.
ensure_flatpak() {
  if ! have flatpak; then
    log "flatpak: installing prerequisite"
    sudo apt-get install -y flatpak
  fi
  if ! flatpak remote-list 2>/dev/null | grep -q '^flathub'; then
    log "flatpak: adding Flathub remote"
    sudo flatpak remote-add --if-not-exists flathub \
      https://flathub.org/repo/flathub.flatpakrepo
  fi
}

# Install a Flathub app idempotently. Usage: install_flatpak_app <app-id> [<label>]
install_flatpak_app() {
  local app="$1"
  local label="${2:-$app}"
  if flatpak list --app --columns=application 2>/dev/null | grep -qx "$app"; then
    log "flatpak: $label already installed ($app)"
  else
    log "flatpak: installing $label ($app)"
    sudo flatpak install -y flathub "$app"
  fi
}

# --------------------------------------------------------------------------- #
# gh_release_install: resolve the latest GitHub release asset matching a regex,
# then install it. Consolidates the "curl releases/latest | jq | download |
# install" dance repeated across cli-tools / code-quality / clojure-tools.
#
#   gh_release_install <bin> <repo> <asset-regex> <kind> [archive-member]
#     <bin>    resulting command name. Doubles as the ~/.local/bin filename
#              (binary/archive kinds) and the REFRESH_<BIN> override stem.
#     <repo>   owner/repo on GitHub.
#     <regex>  jq `test()` pattern selecting exactly one release asset.
#     <kind>   deb     → download the .deb and `apt-get install` it
#              binary  → asset IS the executable; drop it in ~/.local/bin/<bin>
#              archive → .tar.gz/.zip; extract, install <bin> to ~/.local/bin
#     [member] archive-only: explicit path inside the archive to extract;
#              defaults to an executable file named <bin> (found recursively).
#
# Idempotent: skips when <bin> is already on PATH unless REFRESH_<BIN>=1.
# Returns non-zero (and logs) on any failure so callers decide if it's fatal.
# --------------------------------------------------------------------------- #
gh_release_install() {
  local bin="$1" repo="$2" regex="$3" kind="$4" member="${5:-}"
  local rv="REFRESH_${bin^^}"; rv="${rv//-/_}"   # e.g. REFRESH_GITLEAKS

  if ! have jq; then
    log "gh-release: jq missing — run './install.sh apt' first (skipping $bin)"
    return 1
  fi

  if have "$bin" && [[ "${!rv:-0}" != "1" ]]; then
    log "gh-release: $bin already installed — set $rv=1 to upgrade"
    return 0
  fi

  log "gh-release: resolving latest $bin asset from $repo"
  local url
  url="$(curl -fsSL "https://api.github.com/repos/$repo/releases/latest" \
         | jq -r --arg re "$regex" \
             '.assets[] | select(.name | test($re)) | .browser_download_url' \
         | head -1)"
  if [[ -z "$url" || "$url" == "null" ]]; then
    log "gh-release: could not resolve $bin URL (asset regex: $regex)"
    log "  install manually from https://github.com/$repo/releases"
    return 1
  fi

  local tmp; tmp="$(mktemp -d)"
  log "gh-release: downloading $bin from $url"
  if ! curl -fL -o "$tmp/asset" "$url"; then
    log "gh-release: download failed for $bin"; rm -rf "$tmp"; return 1
  fi

  mkdir -p "$HOME/.local/bin"
  local rc=0
  case "$kind" in
    deb)
      mv "$tmp/asset" "$tmp/pkg.deb"
      sudo apt-get install -y "$tmp/pkg.deb" \
        || { log "gh-release: apt install failed for $bin"; rc=1; }
      ;;
    binary)
      mv "$tmp/asset" "$HOME/.local/bin/$bin"
      chmod +x "$HOME/.local/bin/$bin"
      ;;
    archive)
      local ext="tar.gz"; [[ "$url" == *.zip ]] && ext="zip"
      mv "$tmp/asset" "$tmp/asset.$ext"
      mkdir -p "$tmp/x"
      if [[ "$ext" == "zip" ]]; then
        unzip -q "$tmp/asset.zip" -d "$tmp/x" ${member:+"$member"}
      else
        tar -xzf "$tmp/asset.tar.gz" -C "$tmp/x"
      fi
      local src
      if [[ -n "$member" ]]; then
        src="$tmp/x/$member"
      else
        src="$(find "$tmp/x" -type f -name "$bin" -executable | head -1)"
      fi
      if [[ -z "$src" || ! -f "$src" ]]; then
        log "gh-release: $bin not found in archive (member: ${member:-<auto>})"
        rc=1
      else
        mv "$src" "$HOME/.local/bin/$bin"
        chmod +x "$HOME/.local/bin/$bin"
      fi
      ;;
    *)
      log "gh-release: unknown kind '$kind' for $bin"; rc=1
      ;;
  esac
  rm -rf "$tmp"
  [[ $rc -eq 0 ]] && log "gh-release: $bin installed"
  return $rc
}

# --------------------------------------------------------------------------- #
# add_apt_repo: register a third-party apt repo via a signed-by keyring, the
# modern (apt-key-free) way. Consolidates the keyring + sources.list.d dance
# repeated across browsers / docker / vscode / cli-tools(charm).
#
#   add_apt_repo <name> <keyring-path> <key-url> <repo-line>
#     <name>      basename for /etc/apt/sources.list.d/<name>.list
#     <keyring>   absolute path to write the dearmored keyring to
#     <key-url>   signing key URL. A `.gpg` URL is already dearmored (installed
#                 verbatim); anything else is piped through `gpg --dearmor`.
#     <repo-line> full `deb [signed-by=<keyring> ...] URL suite components`
#                 line (caller composes it so arch/suite/components stay local).
#
# Idempotent: no-op when both the keyring and the .list already exist. Always
# runs `apt-get update` after a fresh add so the new repo is usable.
#
# NOTE: install_gh deliberately does NOT use this — its key ships pre-dearmored,
# it has a REFRESH_GH path, and it doubles as gh's upgrade step. Kept bespoke.
# --------------------------------------------------------------------------- #
add_apt_repo() {
  local name="$1" keyring="$2" key_url="$3" repo_line="$4"
  local sources="/etc/apt/sources.list.d/$name.list"

  if [[ -f "$keyring" && -f "$sources" ]]; then
    log "$name: apt repo already configured ($sources)"
    return 0
  fi

  log "$name: configuring apt repo (signed-by keyring)"
  sudo install -d -m 0755 "$(dirname "$keyring")"
  if [[ ! -f "$keyring" ]]; then
    if [[ "$key_url" == *.gpg ]]; then
      curl -fsSL "$key_url" | sudo tee "$keyring" >/dev/null \
        || { log "$name: failed to fetch keyring"; return 1; }
    else
      curl -fsSL "$key_url" | sudo gpg --dearmor -o "$keyring" \
        || { log "$name: failed to fetch/dearmor signing key"; return 1; }
    fi
    sudo chmod a+r "$keyring"
  fi
  echo "$repo_line" | sudo tee "$sources" >/dev/null
  sudo apt-get update -qq
}

# --------------------------------------------------------------------------- #
# system-update: refresh apt index + apply all available upgrades. Runs first
# in DEFAULT_ORDER so later sections build on a current base. Idempotent and
# cheap once the system is already current.
# --------------------------------------------------------------------------- #
install_system_update() {
  log "system-update: refreshing apt index and applying available upgrades"
  sudo apt-get update -qq
  sudo apt-get full-upgrade -y
}

# --------------------------------------------------------------------------- #
# apt
# --------------------------------------------------------------------------- #
install_apt() {
  log "apt: updating index and installing core packages"

  local pkgs=(
    git vim neovim tmux
    bat ripgrep fd-find fzf jq
    glab tldr htop tree direnv eza  # gh installed from upstream (see install_gh)
    build-essential make unzip zip
    curl wget ca-certificates
    fontconfig            # for nerd font registration
    sqlite3               # CLI for .db files; JDBC driver is project-scoped
    pandoc                # universal document converter (md/docx/pdf/html/...)
    shellcheck shfmt      # bash linter + formatter
    ffmpeg                # media swiss army knife (video/audio convert/trim)
    imagemagick           # batch image processing (`convert`, `magick`)
    tig                   # TUI git history browser
    autorandr             # display profile switcher (laptop + external mons)
    brightnessctl         # screen brightness from CLI (`brightnessctl set 50%`)
    xclip                 # X11 clipboard CLI (used by the `clip` shell fn)
    zip unzip

    # For Working with Tydyn
    # Tydyn's laptop is Arch; these two cover the two directions of file access
    # between the machines (see also the tailscale section — the tailnet is the
    # network path both of these ride on).
    openssh-server        # lets Tydyn's machine SSH *into* this laptop.
                          # NOTE: apt enables and starts ssh.service on install,
                          # so this box begins listening on :22 as soon as the
                          # apt section runs. Restrict with ufw / sshd_config,
                          # or prefer `tailscale up --ssh` (tailnet-ACL gated,
                          # no open port) if LAN exposure isn't wanted.
    sshfs                 # mounts a remote dir over SSH so remote files appear
                          # as local paths — the way to hand Claude Code files
                          # that live on Tydyn's machine, since its tools only
                          # ever read the filesystem it runs on.
                          #   sshfs -o ro tydyn@<host>:~/proj ~/mnt/tydyn-proj
                          #   fusermount -u ~/mnt/tydyn-proj

    # For Sova voice support (Sova builds its voice engine locally, with Vulkan)
    cmake                 # build system
    libvulkan-dev         # Vulkan headers + loader dev files
    glslc                 # GLSL -> SPIR-V shader compiler

    # Note: du-dust, broot, bottom (`btm`) are not in noble's apt repos,
    # so cli-tools installs them from upstream GitHub .deb / zip releases.
    # Note: yt-dlp used to be installed here, but the apt build lags upstream
    # by months and YouTube routinely breaks the old one. cli-tools now
    # installs the upstream zipapp to ~/.local/bin instead; the apt version
    # is auto-removed there to prevent PATH-shadow confusion.
  )

  sudo apt-get update -qq
  sudo apt-get install -y "${pkgs[@]}"

  # Ubuntu/Mint package `bat` ships as `batcat`; symlink to `bat` for ergonomics.
  if have batcat && ! have bat; then
    mkdir -p "$HOME/.local/bin"
    ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
  fi
  # Same story with fd-find -> fdfind.
  if have fdfind && ! have fd; then
    mkdir -p "$HOME/.local/bin"
    ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
  fi
}

# --------------------------------------------------------------------------- #
# desktop GUI apps (dropbox, keepassxc)
# Both ship via apt; post-install requires manual login (Dropbox) and is
# documented in the README.
# --------------------------------------------------------------------------- #
install_desktop() {
  log "desktop: installing GUI apps (dropbox, keepassxc) via apt"

  # python3-gpg lets Dropbox verify the GPG signature on the proprietary
  # daemon binary it downloads on first run. Without it the install proceeds
  # but signature verification is skipped.
  local pkgs=( dropbox keepassxc python3-gpg )

  sudo apt-get install -y "${pkgs[@]}"

  log "desktop: done. Next steps (manual, per-machine):"
  log "  1. Launch Dropbox (menu or 'dropbox start -i') to download the daemon and sign in."
  log "  2. In Dropbox preferences > Sync > Selective Sync, deselect all subfolders so only root files sync."
  log "  3. Open the synced .kdbx file in KeePassXC."
}

# --------------------------------------------------------------------------- #
# SDKMAN + Java + Leiningen
# (Clojure CLI is no longer a SDKMAN candidate; see install_clojure)
# --------------------------------------------------------------------------- #
install_sdkman() {
  if [[ ! -d "$HOME/.sdkman" ]]; then
    log "sdkman: bootstrapping"
    curl -s "https://get.sdkman.io?rcupdate=false" | bash
  else
    log "sdkman: already installed, skipping bootstrap"
  fi

  # shellcheck disable=SC1091
  set +u
  source "$HOME/.sdkman/bin/sdkman-init.sh"
  set -u

  # Java 21 (Temurin LTS). Query SDKMAN for the latest available 21.x-tem
  # patch so fresh installs pick up security bumps automatically. SDKMAN
  # doesn't accept a generic "21-tem" — it needs a concrete version string,
  # so we resolve it dynamically and install that.
  #
  # On re-runs: the section skips if ANY 21.x is already current, so patch
  # bumps don't happen automatically. Set REFRESH_JAVA=1 to resolve the
  # latest 21.x-tem and install + set-default to it.
  # sdkman-init defines `sdk` as a shell function that references unset
  # vars internally, so every `sdk ...` call must be wrapped in set +u/-u.
  local java_current=""
  set +u; java_current="$(sdk current java 2>/dev/null)"; set -u
  if echo "$java_current" | grep -q "21" && [[ "${REFRESH_JAVA:-0}" != "1" ]]; then
    log "sdkman: java 21 already present — set REFRESH_JAVA=1 to bump to latest 21.x patch"
  else
    local java_version=""
    set +u
    java_version="$(sdk list java 2>/dev/null \
      | grep -oE '21\.[0-9]+\.[0-9]+(\.[0-9]+)?-tem' \
      | sort -V | tail -1)"
    set -u
    if [[ -z "$java_version" ]]; then
      log "sdkman: couldn't resolve latest Temurin 21 patch — falling back to 21.0.5-tem"
      java_version="21.0.5-tem"
    fi
    log "sdkman: installing Java $java_version (latest Temurin 21 LTS patch)"
    set +u; sdk install java "$java_version" </dev/null; set -u
    # When refreshing, also flip the SDKMAN default so new shells pick it up.
    if [[ "${REFRESH_JAVA:-0}" == "1" ]]; then
      log "sdkman: setting $java_version as the SDKMAN default"
      set +u; sdk default java "$java_version" </dev/null; set -u
    fi
  fi

  # Leiningen.
  if ! have lein; then
    log "sdkman: installing Leiningen"
    set +u; sdk install leiningen </dev/null; set -u
  else
    log "sdkman: leiningen already present"
  fi
}

# --------------------------------------------------------------------------- #
# Clojure CLI (official installer, prefix install — no sudo)
# --------------------------------------------------------------------------- #
install_clojure() {
  if have clojure; then
    log "clojure: already installed ($(clojure -Sdescribe 2>/dev/null | head -2 | tail -1 || echo present))"
    return
  fi
  log "clojure: installing CLI to ~/.local via official prefix installer"
  local tmp
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/linux-install.sh" \
    https://github.com/clojure/brew-install/releases/latest/download/linux-install.sh
  chmod +x "$tmp/linux-install.sh"
  mkdir -p "$HOME/.local/bin" "$HOME/.local/lib"
  "$tmp/linux-install.sh" --prefix "$HOME/.local"
  rm -rf "$tmp"
}

# --------------------------------------------------------------------------- #
# babashka
#
# Pinned to one version, with the sha256 of its static Linux tarball, so every
# machine gets the same bb and a changed download fails the install. An
# installed bb of any other version is replaced; the old binary is kept as
# ~/.local/bin/bb.old. The installer script is fetched from the same tag.
#
# To bump: take the newest tag from https://github.com/babashka/babashka/releases,
# set BB_VERSION, and set both sha256 values from that release's
# babashka-<version>-linux-{amd64,aarch64}-static.tar.gz.sha256 assets, e.g.
#   gh api repos/babashka/babashka/releases/tags/v<version> \
#     --jq '.assets[] | select(.name|test("linux-(amd64|aarch64)-static.tar.gz$")) | "\(.name) \(.digest)"'
# then re-run `./install.sh babashka`.
# --------------------------------------------------------------------------- #
install_babashka() {
  local BB_VERSION="1.13.232"
  local BB_SHA256_AMD64="37fac9e46e36c6675a91154f047c19d5924085c9f9b99c93f602db6c3671e571"
  local BB_SHA256_AARCH64="c6437cadbb15e0648be829e620f878be839e7beebf3f90dafb48a01d48a50dfc"

  if have bb && [[ "$(bb --version)" == "babashka v${BB_VERSION}" ]]; then
    log "babashka: already at v${BB_VERSION}"
    return
  fi

  local checksum
  case "$(uname -m)" in
    x86_64)        checksum="$BB_SHA256_AMD64" ;;
    aarch64|arm64) checksum="$BB_SHA256_AARCH64" ;;
    *) log "babashka: no pinned checksum for $(uname -m); skipping"; return ;;
  esac

  if have bb; then
    log "babashka: upgrading $(bb --version) to v${BB_VERSION} in ~/.local/bin"
  else
    log "babashka: installing v${BB_VERSION} to ~/.local/bin"
  fi
  mkdir -p "$HOME/.local/bin"
  local tmp
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/install" "https://raw.githubusercontent.com/babashka/babashka/v${BB_VERSION}/install"
  chmod +x "$tmp/install"
  "$tmp/install" --dir "$HOME/.local/bin" --static \
    --version "$BB_VERSION" --checksum "$checksum"
  rm -rf "$tmp"
}

# --------------------------------------------------------------------------- #
# clojure-tools: clj-kondo (linter), zprint (formatter), antq (outdated-deps).
# Depends on the `clojure` section running first (antq is a clojure CLI tool).
#   - clj-kondo: official install script downloads the GraalVM-native binary
#                to ~/.local/bin (no JVM startup, sub-second runs).
#   - zprint:    GraalVM-native binary from GitHub releases.
#   - antq:      registered as a clojure CLI tool so you can run
#                `clojure -Tantq outdated` in any project.
# --------------------------------------------------------------------------- #
install_clojure_tools() {
  mkdir -p "$HOME/.local/bin"

  # clj-kondo
  if have clj-kondo; then
    log "clojure-tools: clj-kondo already installed"
  else
    log "clojure-tools: installing clj-kondo via official install script"
    local tmp
    tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/install" \
      https://raw.githubusercontent.com/clj-kondo/clj-kondo/master/script/install-clj-kondo
    chmod +x "$tmp/install"
    "$tmp/install" --dir "$HOME/.local/bin"
    rm -rf "$tmp"
  fi

  # zprint — single GraalVM-native binary asset (zprintl-<version>)
  gh_release_install zprint kkinnear/zprint '^zprintl-[0-9.]+$' binary

  # antq — clojure CLI tool, registered in ~/.clojure/tools/antq.edn
  if [[ -f "$HOME/.clojure/tools/antq.edn" ]]; then
    log "clojure-tools: antq already registered as a clojure tool"
  elif ! have clojure; then
    log "clojure-tools: clojure not on PATH; run './install.sh clojure' first"
  else
    log "clojure-tools: registering antq as a clojure CLI tool"
    clojure -Ttools install-latest :lib com.github.liquidz/antq :as antq
  fi

  log "clojure-tools: usage cheat sheet:"
  log "  clj-kondo --lint src test          # lint a project (or run via editor)"
  log "  zprint '{:foo 1}'                  # format Clojure on stdin"
  log "  clojure -Tantq outdated            # check deps.edn for outdated libs"
}

# --------------------------------------------------------------------------- #
# pnpm: the package manager for every global JS tool this script installs
# (playwright, mermaid) and for one-off runs (`pnpm dlx`, in place of `npx`).
# pnpm also provides Node itself: see the `node` section, which follows this one.
#
# Installed with pnpm's standalone script (get.pnpm.io), which drops a
# self-contained binary into $PNPM_HOME — no Node or npm needed to install it.
# The script is downloaded to a temp file and then run, never piped into sh.
# PNPM_NO_MODIFY_PATH=1 stops `pnpm setup` from appending to ~/.bashrc;
# bash/.bashrc.local exports PNPM_HOME and puts $PNPM_HOME/bin on PATH instead,
# so the PATH wiring stays in this repo.
#
# pnpm keeps global packages in $PNPM_HOME/global, and their bin shims run
# whichever `node` is on PATH, so globals survive Node upgrades.
#
# Build scripts: pnpm does not run dependencies' install scripts unless told
# to. A global package that needs one must pass --allow-build=<pkg> (see the
# mermaid section, where puppeteer's postinstall downloads Chrome).
#
# Re-running with REFRESH_PNPM=1 re-runs the installer, which upgrades pnpm.
# --------------------------------------------------------------------------- #
PNPM_HOME="${PNPM_HOME:-$HOME/.local/share/pnpm}"

# Put pnpm, and the node it installs, on this script's PATH (install.sh
# doesn't source ~/.bashrc). Shared by every section that calls pnpm or node.
_pnpm_env() {
  export PNPM_HOME
  case ":$PATH:" in
    *":$PNPM_HOME/bin:"*) ;;
    *) export PATH="$PNPM_HOME/bin:$PATH" ;;
  esac
}

install_pnpm() {
  _pnpm_env
  if have pnpm && [[ -z "${REFRESH_PNPM:-}" ]]; then
    log "pnpm: already installed ($(pnpm --version)) — REFRESH_PNPM=1 to upgrade"
    return 0
  fi

  local tmp
  tmp="$(mktemp -d)"
  log "pnpm: downloading standalone installer"
  if ! curl -fsSL https://get.pnpm.io/install.sh -o "$tmp/install.sh"; then
    rm -rf "$tmp"
    log "pnpm: installer download failed"
    return 1
  fi
  # Run from $HOME: pnpm 11+ lets a `setup` script in the current project
  # override the built-in command.
  ( cd "$HOME" && PNPM_HOME="$PNPM_HOME" PNPM_NO_MODIFY_PATH=1 sh "$tmp/install.sh" ) \
    || { rm -rf "$tmp"; log "pnpm: installer failed — see output above"; return 1; }
  rm -rf "$tmp"

  have pnpm || { log "pnpm: installed but not found in $PNPM_HOME/bin"; return 1; }
  log "pnpm: ready — $(pnpm --version) in $PNPM_HOME"
}

# --------------------------------------------------------------------------- #
# node: Node.js LTS, installed by pnpm (`pnpm runtime set node lts -g`) into
# $PNPM_HOME/bin. pnpm takes only the `node` binary from the official
# nodejs.org archive, so no npm, npx or corepack is installed with it.
# Projects pin their own Node with `devEngines.runtime` in package.json.
# Replaces nvm, whose Node builds bundle npm. Also links npm, npx and corepack
# in ~/.local/bin to bin/blocked-node-tool (see _block_npm).
#
# Depends on the `pnpm` section (pnpm 12+, which runs without Node).
# Re-running with REFRESH_NODE=1 moves to the newest LTS.
# --------------------------------------------------------------------------- #
# npm, npx and corepack on PATH as links to bin/blocked-node-tool, which exits
# with an error naming pnpm. Something that looks for npm then fails loudly
# instead of finding one. Runs even when node is already installed.
_block_npm() {
  mkdir -p "$HOME/.local/bin"
  local t
  for t in npm npx corepack; do
    ln -sfn "$DOTFILES_DIR/bin/blocked-node-tool" "$HOME/.local/bin/$t"
  done
  log "node: npm, npx and corepack in ~/.local/bin point at bin/blocked-node-tool"
}

install_node() {
  _pnpm_env
  _block_npm
  if ! have pnpm; then
    log "node: pnpm missing — run './install.sh pnpm' first"
    return 1
  fi
  if have node && [[ -z "${REFRESH_NODE:-}" ]]; then
    log "node: already installed ($(node --version) at $(command -v node)) — REFRESH_NODE=1 for the newest LTS"
    return 0
  fi
  log "node: pnpm runtime set node lts -g"
  (cd "$HOME" && pnpm runtime set node lts -g) \
    || { log "node: pnpm runtime failed — see output above"; return 1; }
  hash -r
  log "node: ready — $(node --version) at $(command -v node)"
}

# --------------------------------------------------------------------------- #
# mise: per-project tool versions. A project's mise.toml pins its node, pnpm,
# clj-kondo and so on; with `mise activate bash` (wired in bash/.bashrc.local)
# the shell puts those versions first on PATH inside that project.
#
# Added for projects that pin tools in mise.toml (ceonline-study's lint stops
# on any clj-kondo other than the pinned one). SDKMAN and pnpm stay as
# they are; mise only takes over inside a directory that has a mise.toml.
#
# Track 1 (GitHub releases/latest): the single glibc binary, to ~/.local/bin.
# A project's mise.toml is ignored until you run `mise trust` in it, then
# `mise install` fetches its pinned tools.
# Re-running with REFRESH_MISE=1 fetches the latest release.
# --------------------------------------------------------------------------- #
install_mise() {
  gh_release_install mise jdx/mise '^mise-v[0-9.]+-linux-x64$' binary || return 1
  log "mise: ready — $(mise --version)"
}

# --------------------------------------------------------------------------- #
# playwright: Microsoft's browser-automation / end-to-end test runner. Two
# separate things get installed, and the distinction matters:
#
#   1. the npm-registry package `@playwright/test` — the CLI + test runner.
#      Installed GLOBALLY (`pnpm add -g`) so `playwright` works from any directory,
#      per explicit preference.
#   2. the BROWSER BINARIES (Chromium, Firefox, WebKit, ~400MB) — fetched by
#      `playwright install` into ~/.cache/ms-playwright. These live OUTSIDE
#      the Node tree, so they survive Node upgrades and are shared by
#      every project that pins its own local playwright too.
#   3. the browsers' shared-library deps (`playwright install-deps`) — the
#      only sudo step; without them headless Chromium fails to launch on a
#      minimal Mint with cryptic "error while loading shared libraries".
#
# Global pnpm packages live in $PNPM_HOME/global, apart from Node itself, so
# they survive a move to a newer Node (see the pnpm section). The browser download is
# skipped when ~/.cache/ms-playwright is already populated.
#
# OPT-IN (not in DEFAULT_ORDER): ~400MB of browsers on first run, and not
# every machine does browser automation — same reasoning as datascience/piper.
# Depends on the `node` and `pnpm` sections. Run explicitly:
#   ./install.sh playwright
#   playwright --version ; playwright codegen https://example.com
# REFRESH_PLAYWRIGHT=1 forces a re-download/verify of the browser binaries.
# --------------------------------------------------------------------------- #

install_playwright() {
  _pnpm_env
  if ! have pnpm || ! have node; then
    log "playwright: pnpm or node missing — run './install.sh node pnpm' first"
    return 1
  fi

  log "playwright: pnpm add -g @playwright/test (Node $(node --version 2>/dev/null))"
  pnpm add -g @playwright/test \
    || { log "playwright: pnpm add failed — see output above"; return 1; }

  if ! have playwright; then
    log "playwright: installed but 'playwright' not on PATH — open a new shell and re-run"
    return 1
  fi

  # Browser binaries live in ~/.cache/ms-playwright, outside the Node tree, so
  # skip the ~400MB download when they're already there.
  local browsers="$HOME/.cache/ms-playwright"
  if [[ -d "$browsers" && -n "$(ls -A "$browsers" 2>/dev/null)" && -z "${REFRESH_PLAYWRIGHT:-}" ]]; then
    log "playwright: browsers already present in $browsers (REFRESH_PLAYWRIGHT=1 to re-fetch)"
  else
    log "playwright: downloading browser binaries into $browsers (~400MB, slow)"
    playwright install \
      || { log "playwright: browser download failed — see output above"; return 1; }
  fi

  # Shared libs the headless browsers link against. Needs sudo; non-fatal
  # because a machine that already has them (or a Chromium install) is fine.
  log "playwright: installing browser system dependencies (sudo)"
  sudo "$(command -v playwright)" install-deps \
    || log "playwright: install-deps failed — headless launch may fail; see output above"

  log "playwright: ready — $(playwright --version 2>/dev/null || echo '(version unknown)')"
  log "  record a test:   playwright codegen https://example.com"
  log "  run tests:       playwright test   (in a project: pnpm exec playwright test)"
  log "  lives in \$PNPM_HOME, so it survives a Node upgrade; browsers in"
  log "  ~/.cache/ms-playwright persist too."
}

# --------------------------------------------------------------------------- #
# mermaid: `mmdc`, the Mermaid CLI (@mermaid-js/mermaid-cli, installed with pnpm).
# Renders a .mmd file — or the ```mermaid fences inside a .md — to SVG/PNG/PDF:
#
#   mmdc -i diagram.mmd -o diagram.svg
#   mmdc -i README.md   -o README.out.md   # each fence becomes an image link
#
# Also the most trustworthy way to VALIDATE a diagram: mmdc runs the real
# mermaid engine, so a parse error exits nonzero with a message, and "mmdc
# renders it" means GitHub/GitLab will render it too. Lighter parse-only
# checkers exist, but they cover fewer diagram types and can drift from what
# the forges actually accept. Scope note: this validates MERMAID only — it does
# not lint markdown itself (the .md mode just swaps fences for image links).
# Use markdownlint/remark for markdown.
#
# THE HIDDEN COST: mermaid-cli renders by driving headless Chrome through
# Puppeteer, and puppeteer's postinstall fetches its own Chrome-for-Testing
# (~200MB) into ~/.cache/puppeteer. That download is why this section is
# OPT-IN (not in DEFAULT_ORDER) — same reasoning as playwright/datascience.
# The two browser caches are separate on purpose: playwright keeps its own in
# ~/.cache/ms-playwright and the two tools pin different Chrome builds. If you
# ever want to reclaim that duplicate ~200MB, mmdc will accept an external
# browser via PUPPETEER_EXECUTABLE_PATH — untested here, so left alone.
#
# BUILD SCRIPTS: pnpm skips dependencies' install scripts by default, and the
# Chrome download above IS puppeteer's postinstall — so the install passes
# --allow-build=puppeteer. Without it mmdc installs fine but every render fails.
#
# Depends on the `node` and `pnpm` sections. Run explicitly:
#   ./install.sh mermaid
#   mmdc --version ; mmdc -i diagram.mmd -o diagram.svg
# Re-running the section upgrades to the latest published mermaid-cli.
#
# If rendering fails with a Chrome sandbox error (common in containers and on
# hardened kernels), point mmdc at a puppeteer config that passes --no-sandbox:
#   echo '{"args":["--no-sandbox"]}' > ~/.config/puppeteer-no-sandbox.json
#   mmdc -p ~/.config/puppeteer-no-sandbox.json -i d.mmd -o d.svg
# --------------------------------------------------------------------------- #
install_mermaid() {
  _pnpm_env
  if ! have pnpm || ! have node; then
    log "mermaid: pnpm or node missing — run './install.sh node pnpm' first"
    return 1
  fi

  log "mermaid: pnpm add -g @mermaid-js/mermaid-cli (Node $(node --version 2>/dev/null))"
  log "  a first install also pulls Chrome-for-Testing (~200MB) into ~/.cache/puppeteer"
  pnpm add -g --allow-build=puppeteer @mermaid-js/mermaid-cli \
    || { log "mermaid: pnpm add failed — see output above"; return 1; }

  if ! have mmdc; then
    log "mermaid: installed but 'mmdc' not on PATH — open a new shell and re-run"
    return 1
  fi

  # Puppeteer's Chrome lives outside the Node tree, so it survives Node
  # upgrades — but a missing cache means every render will fail, which is
  # worth surfacing here rather than at first use.
  local chrome_cache="$HOME/.cache/puppeteer"
  if [[ -d "$chrome_cache" && -n "$(ls -A "$chrome_cache" 2>/dev/null)" ]]; then
    log "mermaid: puppeteer browser present in $chrome_cache"
  else
    log "mermaid: no browser in $chrome_cache — rendering will fail until one is fetched"
    log "  fix: ./install.sh mermaid   (re-runs puppeteer's postinstall)"
  fi

  log "mermaid: ready — mmdc $(mmdc --version 2>/dev/null || echo '(version unknown)')"
  log "  render:    mmdc -i diagram.mmd -o diagram.svg"
  log "  validate:  mmdc -i diagram.mmd -o /tmp/mmdc-check.svg   # nonzero exit = bad syntax"
  log "  lives in \$PNPM_HOME, so it survives a Node upgrade; the browser in"
  log "  ~/.cache/puppeteer persists too."
}

# --------------------------------------------------------------------------- #
# starship prompt
# --------------------------------------------------------------------------- #
install_starship() {
  if have starship; then
    log "starship: already installed"
    return
  fi
  log "starship: installing to ~/.local/bin"
  mkdir -p "$HOME/.local/bin"
  curl -sS https://starship.rs/install.sh | sh -s -- --yes --bin-dir "$HOME/.local/bin"
}

# --------------------------------------------------------------------------- #
# Nerd Fonts (FiraCode, JetBrainsMono)
# --------------------------------------------------------------------------- #
install_fonts() {
  local font_dir="$HOME/.local/share/fonts"
  mkdir -p "$font_dir"

  # Format: <display name>|<nerd-fonts release zip basename>|<installed-marker glob>
  local fonts=(
    "FiraCode Nerd Font|FiraCode|FiraCodeNerdFont*.ttf"
    "JetBrainsMono Nerd Font|JetBrainsMono|JetBrainsMonoNerdFont*.ttf"
  )

  local any_installed=0
  for entry in "${fonts[@]}"; do
    local name="${entry%%|*}"
    local rest="${entry#*|}"
    local zip="${rest%%|*}"
    local marker="${rest#*|}"

    if ls "$font_dir"/$marker >/dev/null 2>&1; then
      log "fonts: $name already installed"
      continue
    fi
    log "fonts: installing $name"
    local tmp
    tmp="$(mktemp -d)"
    curl -fL -o "$tmp/$zip.zip" \
      "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$zip.zip"
    unzip -oq "$tmp/$zip.zip" -d "$tmp/$zip"
    cp "$tmp/$zip"/*.ttf "$font_dir/"
    rm -rf "$tmp"
    any_installed=1
  done

  if [[ $any_installed -eq 1 ]]; then
    fc-cache -f "$font_dir" >/dev/null
    log "fonts: done — set your terminal font to a Nerd Font ('FiraCode Nerd Font' or 'JetBrainsMono Nerd Font')"
  fi
}

# --------------------------------------------------------------------------- #
# symlinks + bashrc wiring
# --------------------------------------------------------------------------- #
install_symlinks() {
  log "symlinks: linking dotfiles into \$HOME"

  # .bashrc.local
  ln -sf "$DOTFILES_DIR/bash/.bashrc.local" "$HOME/.bashrc.local"

  # .inputrc — readline config (case-insensitive Tab completion, etc.)
  ln -sf "$DOTFILES_DIR/bash/inputrc" "$HOME/.inputrc"

  # starship config
  mkdir -p "$HOME/.config"
  ln -sf "$DOTFILES_DIR/config/starship.toml" "$HOME/.config/starship.toml"

  # tmux config — passes pane titles (e.g. Claude Code /rename) to the terminal tab
  ln -sf "$DOTFILES_DIR/tmux/.tmux.conf" "$HOME/.tmux.conf"

  # npm2pnpm — per-repo npm/yarn → pnpm converter (see bin/npm2pnpm --help)
  mkdir -p "$HOME/.local/bin"
  ln -sf "$DOTFILES_DIR/bin/npm2pnpm" "$HOME/.local/bin/npm2pnpm"

  # Append source line to ~/.bashrc if not already present.
  local marker="# >>> dotfiles bashrc.local >>>"
  if ! grep -qF "$marker" "$HOME/.bashrc"; then
    log "bashrc: appending source block for .bashrc.local"
    cat >> "$HOME/.bashrc" <<'EOF'

# >>> dotfiles bashrc.local >>>
# Managed by ~/dotfiles. Do not edit this block; edit ~/dotfiles/bash/.bashrc.local instead.
[ -f "$HOME/.bashrc.local" ] && . "$HOME/.bashrc.local"
# <<< dotfiles bashrc.local <<<
EOF
  else
    log "bashrc: source block already present"
  fi
}

# --------------------------------------------------------------------------- #
# gh: GitHub CLI from the official cli.github.com apt repo. Ubuntu's apt
# `gh` lags upstream by ~a year (e.g. 2.45 vs 2.62+), and gh ships features
# routinely — Copilot CLI, new subcommands, auth changes — so the apt
# version misses a lot. This section uses the same pattern Chrome/Docker/
# VS Code use: a signed-by keyring + a sources.list.d entry. Routine
# `apt-get upgrade` then picks up new gh releases automatically.
#
# Migration-safe: apt picks the highest version, so a plain `apt install gh`
# upgrades cleanly from distro gh to upstream once the repo is added.
#
# Idempotent: skips repo setup if both the keyring and the .list exist;
# always re-runs `apt-get install -y gh` so the section doubles as the
# upgrade path (or REFRESH_GH=1 to force a re-add of the repo).
#
# Runs BEFORE 'git' in DEFAULT_ORDER because install_git wires gh as the
# credential helper.
# --------------------------------------------------------------------------- #
install_gh() {
  local keyring="/etc/apt/keyrings/githubcli-archive-keyring.gpg"
  local sources="/etc/apt/sources.list.d/github-cli.list"

  if [[ -f "$keyring" && -f "$sources" && "${REFRESH_GH:-0}" != "1" ]]; then
    log "gh: cli.github.com apt repo already configured ($sources)"
  else
    log "gh: configuring cli.github.com apt repo (signed-by keyring)"
    sudo install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      | sudo tee "$keyring" > /dev/null \
      || { log "gh: failed to fetch keyring — skipping"; return 0; }
    sudo chmod 0644 "$keyring"
    echo "deb [arch=$(dpkg --print-architecture) signed-by=$keyring] https://cli.github.com/packages stable main" \
      | sudo tee "$sources" > /dev/null
    sudo apt-get update -qq
  fi

  log "gh: installing/upgrading gh from upstream"
  sudo apt-get install -y gh \
    || { log "gh: apt install failed"; return 0; }
  log "gh: now at $(gh --version 2>/dev/null | head -1)"
}

# --------------------------------------------------------------------------- #
# git: write a thin ~/.gitconfig that [include]s the tracked dotfiles config.
# Identity + defaults live in dotfiles/git/gitconfig (tracked).
# Machine-specific credential helpers are added by `gh auth setup-git` and
# stay in ~/.gitconfig (untracked).
# --------------------------------------------------------------------------- #
install_git() {
  local target="$HOME/.gitconfig"
  local src="$DOTFILES_DIR/git/gitconfig"
  local marker="path = ~/dotfiles/git/gitconfig"

  if [[ ! -f "$src" ]]; then
    log "git: no dotfile at $src, skipping"
    return
  fi

  if [[ ! -f "$target" ]]; then
    log "git: creating fresh ~/.gitconfig with include"
    cat > "$target" <<'EOF'
[include]
	path = ~/dotfiles/git/gitconfig
EOF
  elif ! grep -qF "$marker" "$target"; then
    log "git: prepending [include] block to existing ~/.gitconfig (backup at .bak)"
    cp "$target" "$target.bak"
    {
      printf '[include]\n\tpath = ~/dotfiles/git/gitconfig\n\n'
      cat "$target.bak"
    } > "$target"
  else
    log "git: ~/.gitconfig already includes dotfiles config"
  fi

  if have gh && gh auth status >/dev/null 2>&1; then
    log "git: wiring gh as credential helper"
    gh auth setup-git
  else
    log "git: NOTE — run 'gh auth login && gh auth setup-git' to enable HTTPS pushes"
  fi

  # Pre-commit guard that keeps private content out of this repo (README:
  # "Private add-ons").
  if [[ -d "$DOTFILES_DIR/.git" ]]; then
    git -C "$DOTFILES_DIR" config core.hooksPath githooks
    log "git: pre-commit guard on (core.hooksPath=githooks)"
  fi
}

# --------------------------------------------------------------------------- #
# repos: bulk-clone repos listed in repos.txt after `gh auth login`.
# Interactive: prompts all/some/none. Idempotent: skips existing .git dirs.
# Manifest format (whitespace-separated):
#   <owner/repo> <path relative to $HOME>
# Lines starting with # and blank lines are ignored.
# --------------------------------------------------------------------------- #
install_repos() {
  local manifest="$DOTFILES_DIR/repos.txt"

  if [[ ! -f "$manifest" ]]; then
    log "repos: no manifest at $manifest, skipping"
    return
  fi

  if ! have gh || ! gh auth status >/dev/null 2>&1; then
    log "repos: gh not authenticated — run 'gh auth login' first, then re-run this section"
    return
  fi

  local total
  total=$(grep -cEv '^\s*(#|$)' "$manifest" || true)
  log "repos: manifest has $total entries"
  printf "Clone strategy? [a]ll / [s]ome (per-repo prompt) / [n]one (default): "
  local choice; read -r choice
  case "${choice,,}" in
    a|all)     choice=all ;;
    s|some)    choice=some ;;
    n|none|"") log "repos: none — skipping"; return ;;
    *)         log "repos: unknown choice '$choice', skipping"; return ;;
  esac

  local cloned=0 existing=0 declined=0 failed=0
  while read -r repo dest _ || [[ -n "${repo:-}" ]]; do
    [[ -z "${repo:-}" || "$repo" =~ ^# ]] && continue
    local full="$HOME/$dest"

    if [[ -d "$full/.git" ]]; then
      existing=$((existing+1))
      printf "  [exists]   %s -> %s\n" "$repo" "$dest"
      continue
    fi

    if [[ "$choice" == "some" ]]; then
      printf "Clone %s -> %s? [y/N]: " "$repo" "$dest"
      local yn; read -r yn
      case "${yn,,}" in y|yes) ;; *) declined=$((declined+1)); continue ;; esac
    fi

    mkdir -p "$(dirname "$full")"
    if gh repo clone "$repo" "$full" >/dev/null 2>&1; then
      cloned=$((cloned+1))
      printf "  [cloned]   %s -> %s\n" "$repo" "$dest"
    else
      failed=$((failed+1))
      printf "  [failed]   %s -> %s\n" "$repo" "$dest"
    fi
  done < "$manifest"

  log "repos: cloned=$cloned, already-present=$existing, declined=$declined, failed=$failed"
}

# --------------------------------------------------------------------------- #
# claude-skills: clone avidrucker/claude-config (personal + shared skills) to
# ~/Documents/claude-config, symlink each skill into ~/.claude/skills/ via
# the repo's own install.sh; clone avidrucker/yegor-pm-skills (its own
# independently-versioned upstream) and symlink its skills/* in too; then
# install a named set of Matt Pocock's skills via pnpm dlx.
#
# ~/.claude/skills/ is an assembly point of symlinks from THREE source roots —
# claude-config, yegor-pm-skills, and Pocock's ~/.agents/skills. Each skill
# has exactly one on-disk copy (in its own repo), so there is no vendored
# duplicate to drift out of sync.
#
# Idempotent:
#   - Existing clones get a guarded 'git pull --ff-only' (skipped if working
#     tree is dirty).
#   - claude-config's installer skips items that are already symlinks to it.
#   - yegor-pm-skills symlinks are re-pointed with 'ln -snf' (no-op if current).
#   - Pocock's step fetches only the skills in its named list that have no
#     SKILL.md under ~/.claude/skills/; when all are present it does nothing.
#
# Requires: gh authenticated (private repo) + node and pnpm available (for pnpm dlx).
# Both are surfaced as warnings if missing; the section continues with
# whatever it can do.
#
# Usage / re-running Pocock's skills:
#
#   # Normal pass — installs any missing skills from the named list.
#   ./install.sh claude-skills
#
#   # Also update the installed ones to upstream's latest:
#   REFRESH_POCOCK_SKILLS=1 ./install.sh claude-skills
#
# To add or drop one of Pocock's skills, edit the pocock_skills list in Step 3.
# Dropping a name stops future installs but doesn't unlink it; add it to the
# exclude list (below) for that.
#
# Why an env-var override instead of auto-update? Updating is a network fetch
# of the skills CLI and the repo. Keeping it opt-in means routine
# `./install.sh` runs don't hit the network.
#
# Exclusions: after linking, any skill named in the exclude file (default
# ~/dotfiles-personal/claude/skills-exclude.txt, override with
# CLAUDE_SKILLS_EXCLUDE=<path>) has its symlink removed, so it stops loading
# in Claude. One name per line; '#' comments and blank lines are ignored. Only
# symlinks are removed; the skill's files stay in their source repo. No file
# means no exclusions.
# --------------------------------------------------------------------------- #
_prune_excluded_skills() {  # _prune_excluded_skills <skills dir> <log label>
  local dir="$1" label="$2"
  local list="${CLAUDE_SKILLS_EXCLUDE:-$HOME/dotfiles-personal/claude/skills-exclude.txt}"
  [[ -f "$list" && -d "$dir" ]] || return 0
  local name removed=0 skipped=0
  while IFS= read -r name || [[ -n "$name" ]]; do
    name="${name%%#*}"; name="${name//[[:space:]]/}"
    [[ -n "$name" ]] || continue
    if [[ -L "$dir/$name" ]]; then
      rm "$dir/$name"; removed=$((removed+1))
    elif [[ -e "$dir/$name" ]]; then
      log "$label: $dir/$name is excluded but not a symlink — leaving it alone"
      skipped=$((skipped+1))
    fi
  done < "$list"
  log "$label: excluded skills unlinked=$removed not-a-symlink=$skipped (list: $list)"
}

install_claude_skills() {
  local repo_path="$HOME/Documents/claude-config"

  # Step 1: clone or refresh the claude-config repo (private — needs gh auth)
  if [[ -d "$repo_path/.git" ]]; then
    log "claude-skills: refreshing existing clone at $repo_path"
    if ! git -C "$repo_path" diff --quiet 2>/dev/null \
        || ! git -C "$repo_path" diff --cached --quiet 2>/dev/null; then
      log "claude-skills: $repo_path has uncommitted changes — skipping 'git pull'"
    else
      git -C "$repo_path" pull --ff-only --quiet \
        || log "claude-skills: 'git pull' failed (continuing with current checkout)"
    fi
  else
    if ! have gh || ! gh auth status >/dev/null 2>&1; then
      log "claude-skills: gh not authenticated — run 'gh auth login' first, then re-run this section"
      return 0
    fi
    log "claude-skills: cloning avidrucker/claude-config to $repo_path"
    mkdir -p "$(dirname "$repo_path")"
    gh repo clone avidrucker/claude-config "$repo_path" >/dev/null 2>&1 \
      || { log "claude-skills: clone failed"; return 0; }
  fi

  # Step 2: run the repo's own installer — creates per-item symlinks under
  # ~/.claude/{skills,commands,agents}/. Already idempotent.
  if [[ -f "$repo_path/install.sh" ]]; then
    log "claude-skills: running $repo_path/install.sh"
    bash "$repo_path/install.sh" || log "claude-skills: repo installer reported non-zero exit"
  else
    log "claude-skills: $repo_path/install.sh missing — skipping symlink step"
  fi

  # Step 2b: yegor-pm-skills — its own upstream repo (MIT, independently
  # versioned per skill). It is a source root of its own (like Pocock's
  # skills), NOT vendored into claude-config, so each skill has exactly one
  # on-disk copy and cannot drift. Clone/refresh, then symlink skills/* into
  # ~/.claude/skills/. This path is the single canonical checkout — keep dev
  # edits and the symlink target the same dir to avoid re-introducing drift.
  local yegor_repo="$HOME/Documents/Study/AI/yegor-pm-skills"
  if [[ -d "$yegor_repo/.git" ]]; then
    if git -C "$yegor_repo" diff --quiet 2>/dev/null \
        && git -C "$yegor_repo" diff --cached --quiet 2>/dev/null; then
      git -C "$yegor_repo" pull --ff-only --quiet \
        || log "claude-skills: yegor-pm-skills 'git pull' failed (continuing)"
    else
      log "claude-skills: $yegor_repo has uncommitted changes — skipping 'git pull'"
    fi
  elif have gh && gh auth status >/dev/null 2>&1; then
    log "claude-skills: cloning avidrucker/yegor-pm-skills to $yegor_repo"
    mkdir -p "$(dirname "$yegor_repo")"
    gh repo clone avidrucker/yegor-pm-skills "$yegor_repo" >/dev/null 2>&1 \
      || log "claude-skills: yegor-pm-skills clone failed (continuing)"
  else
    log "claude-skills: yegor-pm-skills absent and gh not authenticated — skipping"
  fi
  if [[ -d "$yegor_repo/skills" ]]; then
    mkdir -p "$HOME/.claude/skills"
    for skill_dir in "$yegor_repo/skills"/*/; do
      skill_dir="${skill_dir%/}"
      ln -snf "$skill_dir" "$HOME/.claude/skills/$(basename "$skill_dir")"
    done
    log "claude-skills: symlinked yegor-pm-skills/* into ~/.claude/skills/"
  fi

  # Step 3: Matt Pocock's skills — the named set below, installed via pnpm dlx
  # into ~/.agents/skills/ with symlinks from ~/.claude/skills/. Only skills
  # missing a SKILL.md are fetched, so re-runs stay offline once all are in.
  # Avi (Avital) chose this set on 2026-12-19: the 21 current skills kept from
  # the earlier install, plus 8 added (the 7 in Pocock's official Claude
  # plugin, and perfect-docs). REFRESH_POCOCK_SKILLS=1 also updates the
  # installed ones to upstream's latest.
  local pocock_skills=(
    ask-matt claude-handoff code-review codebase-design diagnosing-bugs
    domain-modeling grill-me grill-with-docs grilling handoff implement
    improve-codebase-architecture prototype research setup-matt-pocock-skills
    tdd teach to-spec to-tickets triage wayfinder
    implement-spec pr retro wizard to-questionnaire wait-what
    writing-for-agents perfect-docs
  )
  local s missing=()
  for s in "${pocock_skills[@]}"; do
    [[ -f "$HOME/.claude/skills/$s/SKILL.md" ]] || missing+=("$s")
  done

  if [[ ${#missing[@]} -eq 0 && "${REFRESH_POCOCK_SKILLS:-0}" != "1" ]]; then
    log "claude-skills: all ${#pocock_skills[@]} of Matt Pocock's skills present — skipping (set REFRESH_POCOCK_SKILLS=1 to update them)"
  else
    _pnpm_env
    if have pnpm && have node; then
      if [[ ${#missing[@]} -gt 0 ]]; then
        log "claude-skills: installing ${#missing[@]} of Matt Pocock's skills: ${missing[*]}"
        pnpm dlx skills@latest add mattpocock/skills -g -y -a claude-code \
            --symlink --no-telemetry -s "${missing[@]}" \
          || log "claude-skills: Pocock installer reported non-zero exit (re-run 'claude-skills' to retry)"
      fi
      if [[ "${REFRESH_POCOCK_SKILLS:-0}" == "1" ]]; then
        log "claude-skills: updating Matt Pocock's installed skills to upstream's latest"
        pnpm dlx skills@latest update -g -y --source mattpocock/skills --no-telemetry \
          || log "claude-skills: Pocock update reported non-zero exit"
      fi
    else
      log "claude-skills: pnpm or node not on PATH — Pocock's skills skipped (run './install.sh node pnpm', then re-run 'claude-skills')"
    fi
  fi
  _prune_excluded_skills "$HOME/.claude/skills" claude-skills
}

# --------------------------------------------------------------------------- #
# claude-personal-skills: mirror every entry from ~/.claude/skills/ into
# ~/.claude-personal/skills/ so the `personal-claude` profile sees the same
# skill set as the default profile.
#
# Why this exists:
#   bash/.bashrc.local defines `personal-claude=CLAUDE_CONFIG_DIR=~/.claude-personal claude`,
#   which runs Claude Code with a separate config directory. Skills live at
#   <CLAUDE_CONFIG_DIR>/skills/, so a fresh ~/.claude-personal/ starts with
#   zero skills available — even though ~/.claude/skills/ is fully populated.
#
# Strategy:
#   Per-entry symlinks (not a single dir-level symlink) so the personal
#   profile can grow its own additions later without polluting the default
#   profile. Each mirror points at the underlying target via `readlink -m`,
#   avoiding symlink-to-symlink chains.
#
# Idempotent:
#   - Existing symlinks under ~/.claude-personal/skills/ are left alone.
#   - Real files/dirs (non-symlinks) at the destination are reported and
#     skipped — never clobbered.
#
# Order dependency:
#   Run AFTER `claude-skills` so the source dir is populated. DEFAULT_ORDER
#   already does this.
#
# Usage:
#   ./install.sh claude-personal-skills
# --------------------------------------------------------------------------- #
install_claude_personal_skills() {
  local src_dir="$HOME/.claude/skills"
  local dst_dir="$HOME/.claude-personal/skills"

  if [[ ! -d "$src_dir" ]]; then
    log "claude-personal-skills: $src_dir does not exist — run 'claude-skills' first"
    return 0
  fi

  mkdir -p "$dst_dir"

  local created=0 already=0 collision=0
  local entry name target dst
  for entry in "$src_dir"/*; do
    [[ -e "$entry" || -L "$entry" ]] || continue   # glob no-match guard
    name=$(basename "$entry")
    dst="$dst_dir/$name"

    if [[ -L "$dst" ]]; then
      already=$((already+1))
      continue
    fi
    if [[ -e "$dst" ]]; then
      log "claude-personal-skills: $dst exists and is not a symlink — leaving it alone"
      collision=$((collision+1))
      continue
    fi

    target=$(readlink -m "$entry")
    ln -s "$target" "$dst"
    created=$((created+1))
  done

  log "claude-personal-skills: created=$created already-linked=$already collisions=$collision (src: $src_dir → dst: $dst_dir)"
  _prune_excluded_skills "$dst_dir" claude-personal-skills
}

# --------------------------------------------------------------------------- #
# pdd: Yegor Bugayenko's Puzzle-Driven Development CLI (Ruby gem).
# Installs Ruby + libmagic via apt, then the pdd gem to the per-user gem
# dir (Gem.user_dir, typically ~/.local/share/gem/ruby/X.Y) so no sudo is
# needed for the gem install/upgrade. bash/.bashrc.local appends that bin
# dir to PATH on each interactive shell.
#
# Apt deps (all three required — pdd silently fails without any of them):
#   - ruby-full     # Ruby runtime + gem CLI
#   - ruby-dev      # headers for native gem extensions
#   - libmagic-dev  # headers for ruby-filemagic (transitive dep of pdd)
#
# The yegor-pdd Claude skill (installed via claude-skills) explains the
# methodology and works without the CLI; this section adds the actual `pdd`
# binary so commands like `pdd -v` and `pdd -f puzzles.xml` work.
#
# Idempotent:
#   - apt install only runs for whichever of {ruby-full, ruby-dev,
#     libmagic-dev} is actually missing.
#   - gem install is skipped if `pdd` is already on PATH.
#
# Usage / re-running:
#
#   # Normal pass — apt + gem both skipped on subsequent runs.
#   ./install.sh pdd
#
#   # Force `gem install pdd` to upgrade to the latest published version:
#   REFRESH_PDD=1 ./install.sh pdd
# --------------------------------------------------------------------------- #
install_pdd() {
  # Step 1: ensure Ruby toolchain + libmagic headers are present.
  # The pdd gem pulls in ruby-filemagic, a native extension that needs
  # libmagic (file-type detection) headers at build time — without
  # libmagic-dev, `gem install pdd` fails with "magic.h not found".
  # Collect every missing apt dep into one install call so we don't
  # update the index and apt-get multiple times.
  local apt_missing=()
  have ruby                            || apt_missing+=(ruby-full)
  dpkg -s ruby-dev      >/dev/null 2>&1 || apt_missing+=(ruby-dev)
  dpkg -s libmagic-dev  >/dev/null 2>&1 || apt_missing+=(libmagic-dev)
  if (( ${#apt_missing[@]} > 0 )); then
    log "pdd: apt-installing ${apt_missing[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y "${apt_missing[@]}" \
      || { log "pdd: apt install failed — skipping pdd"; return 0; }
  else
    log "pdd: ruby + ruby-dev + libmagic-dev all present"
  fi

  if ! have gem; then
    log "pdd: 'gem' not on PATH after Ruby install — aborting"
    return 0
  fi

  # Put Gem.user_dir/bin on this script's PATH so we can detect/use the
  # binary in the same run. (.bashrc.local handles future shells.)
  local user_gem_bin
  user_gem_bin="$(ruby -e 'print Gem.user_dir')/bin"
  case ":$PATH:" in
    *":$user_gem_bin:"*) ;;
    *) export PATH="$user_gem_bin:$PATH" ;;
  esac

  # Step 2: install the gem (user scope, no sudo). --no-document skips RDoc
  # generation, which is a sizeable chunk of install time we don't need.
  if have pdd && [[ "${REFRESH_PDD:-0}" != "1" ]]; then
    log "pdd: already installed at $(command -v pdd) — skipping (set REFRESH_PDD=1 to upgrade)"
    return 0
  fi

  log "pdd: installing pdd gem to $user_gem_bin (user scope)"
  gem install --user-install --no-document pdd \
    || { log "pdd: gem install failed"; return 0; }

  if have pdd; then
    log "pdd: installed → $(command -v pdd) ($(pdd --version 2>/dev/null | head -1 || echo 'version check skipped'))"
  else
    log "pdd: gem install succeeded but 'pdd' not on PATH yet — open a new shell or 'source ~/.bashrc'"
  fi
}

# --------------------------------------------------------------------------- #
# python: the standard-library tooling that Ubuntu/Mint deliberately splits
# OUT of the base python3 package, plus pipx for installing Python CLI apps.
#
# Why this exists: a fresh Ubuntu/Mint ships `python3` but NOT `python3 -m
# venv`, `pip`, or `ensurepip` — those live in separate apt packages
# (`python3-venv`, `python3-pip`). Without them `python3 -m venv .venv`
# fails with "ensurepip is not available", and there's no `pip`/`pytest` at
# all. This section installs the missing pieces so per-project virtualenvs
# work out of the box.
#
#   - python3-venv : the venv module + bundled ensurepip wheels. We install
#                    the unversioned meta-package, which depends on whatever
#                    `pythonX.Y-venv` matches the distro's default python3
#                    (e.g. python3.12-venv on noble) — so this keeps working
#                    across distro upgrades without hard-coding a version.
#   - python3-pip  : system pip (used to bootstrap pipx; project work should
#                    still use a venv's own pip, not this global one).
#   - pipx         : installs Python CLI apps into isolated venvs and exposes
#                    their entry points on PATH. check-versions already
#                    references `pipx upgrade-all`, so this makes that real.
#   - python3-numpy: numpy for the SYSTEM python3, so `python3 -c 'import
#                    numpy'` works in any shell or one-off script without
#                    activating a venv. Via apt (not pip) because Mint/Ubuntu
#                    mark the system python3 as externally-managed (PEP 668)
#                    and refuse a global `pip install`. The heavier analysis
#                    stack (pandas/scipy/jupyter, numpy included) still lives
#                    in the `datascience` workbench venv — this is just the
#                    always-there ndarray for quick scratch math.
#
# Deliberately NOT installed here: pytest, black, ruff, etc. Those are
# per-project dev deps — install them inside a project venv (`python3 -m
# venv .venv && . .venv/bin/activate && pip install pytest`) or as isolated
# tools via pipx (`pipx install ruff`). Keeping them out of the global
# environment avoids version skew across projects.
#
# Idempotent: apt install only runs for whichever of {python3-venv,
# python3-pip, pipx, python3-numpy} is actually missing; `pipx ensurepath` is
# a no-op once ~/.local/bin is already wired into PATH.
# --------------------------------------------------------------------------- #
install_python() {
  local apt_missing=()
  dpkg -s python3-venv  >/dev/null 2>&1 || apt_missing+=(python3-venv)
  dpkg -s python3-pip   >/dev/null 2>&1 || apt_missing+=(python3-pip)
  dpkg -s pipx          >/dev/null 2>&1 || apt_missing+=(pipx)
  dpkg -s python3-numpy >/dev/null 2>&1 || apt_missing+=(python3-numpy)

  if (( ${#apt_missing[@]} > 0 )); then
    log "python: apt-installing ${apt_missing[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y "${apt_missing[@]}" \
      || { log "python: apt install failed — skipping"; return 0; }
  else
    log "python: python3-venv + python3-pip + pipx + python3-numpy all present"
  fi

  # Ensure pipx's app bin dir (~/.local/bin) is on PATH for future shells.
  # Idempotent; .bashrc.local already exports ~/.local/bin, so this is belt
  # and suspenders for environments that source pipx's own line instead.
  if have pipx; then
    pipx ensurepath >/dev/null 2>&1 || true
  fi

  log "python: ready — create a project venv with:"
  log "  python3 -m venv .venv && . .venv/bin/activate && pip install pytest"
  log "  or install a CLI app globally-but-isolated with:  pipx install <app>"
  log "  numpy is on the system python3:  python3 -c 'import numpy; print(numpy.__version__)'"
  log "  full analysis stack (pandas/scipy/jupyter):  ./install.sh datascience"
}

# --------------------------------------------------------------------------- #
# datascience: a SHARED data-science workbench venv at ~/.venvs/datasci,
# fed from one tracked requirements file (python/datascience-requirements.txt).
#
# Why a shared venv instead of the per-project venvs the `python` section
# preaches: jupyter + pandas + numpy + scipy + matplotlib is a heavy
# (~300MB), slow-moving toolset used for ad-hoc analysis across many
# throwaway scratch dirs (e.g. lccjs/stats/). Spinning a fresh per-notebook
# venv re-downloads all of it every time. One shared "workbench" venv is the
# pragmatic SSOT; project code with a real dependency contract still gets its
# own project-local venv.
#
# The requirements file is the single source of truth — edit it and re-run
# this section to reconcile the venv. We DON'T hand-install into the venv.
#
# We symlink the notebook entry points (jupyter*, ipython) into ~/.local/bin
# so `jupyter lab` works from any shell without activating the venv. The venv
# stays on the distro's default python3 (no version hard-coding), matching
# the python3-venv meta-package logic above.
#
# Opt-in (not in DEFAULT_ORDER): heavy, and not every machine does analysis.
# Depends on the `python` section (needs python3-venv). Run explicitly:
#   ./install.sh datascience
# Then, in any project:  jupyter lab   (or)  ~/.venvs/datasci/bin/python ...
# --------------------------------------------------------------------------- #
install_datascience() {
  local venv="$HOME/.venvs/datasci"
  local reqs="$DOTFILES_DIR/python/datascience-requirements.txt"

  if [[ ! -f "$reqs" ]]; then
    log "datascience: missing $reqs — skipping"
    return 0
  fi

  if ! python3 -m venv --help >/dev/null 2>&1; then
    log "datascience: python3 venv module unavailable — run './install.sh python' first"
    return 1
  fi

  if [[ ! -d "$venv" ]]; then
    log "datascience: creating shared workbench venv at $venv"
    mkdir -p "$HOME/.venvs"
    python3 -m venv "$venv" || { log "datascience: venv creation failed — skipping"; return 1; }
  else
    log "datascience: venv exists at $venv — reconciling to requirements"
  fi

  log "datascience: pip install -U -r $reqs (this can take a minute)"
  "$venv/bin/pip" install --quiet --upgrade pip \
    || { log "datascience: pip self-upgrade failed — continuing"; }
  "$venv/bin/pip" install --upgrade -r "$reqs" \
    || { log "datascience: package install failed — see output above"; return 1; }

  # Expose the notebook/REPL entry points on PATH without activating the venv.
  mkdir -p "$HOME/.local/bin"
  local b
  for b in jupyter jupyter-lab jupyter-notebook ipython; do
    if [[ -x "$venv/bin/$b" ]]; then
      ln -sf "$venv/bin/$b" "$HOME/.local/bin/$b"
    fi
  done

  log "datascience: ready — 'jupyter lab' (PATH) or '$venv/bin/python' for scripts"
  log "datascience: edit $reqs + re-run this section to add/remove tooling"
}

# --------------------------------------------------------------------------- #
# piper: fast, fully-offline NEURAL text-to-speech (a natural-voice upgrade
# over espeak-ng/spd-say, which ship with Mint). Gives us a `readaloud` command
# that speaks a text/Markdown file aloud in a near-natural voice.
#
# WHY a venv, not apt: the apt package literally named `piper` is an UNRELATED
# gaming-mouse config GUI (libratbag; "GTK application to configure gaming
# devices"). The TTS engine is the PyPI package `piper-tts` (upstream
# https://github.com/OHF-Voice/piper1-gpl). We install it into a dedicated
# venv (mirroring the datascience workbench pattern) and expose two commands on
# PATH: `piper` (the console script) and our tracked `bin/readaloud` wrapper.
#
# A voice is two files — a `.onnx` model (~61MB) + a `.json` config — fetched
# with `python -m piper.download_voices` into ~/.local/share/piper/voices.
# Data, not config, so it lives outside the repo; VOICE is overridable below.
#
# OPT-IN (not in DEFAULT_ORDER): the model download + onnxruntime dep are heavy
# and not every machine wants TTS, like datascience. Depends on the
# `python` section (python3-venv). Run explicitly:
#   ./install.sh piper
#   readaloud somefile.md              # speak it; PIPER_RATE=1.2 to slow down
# Re-run to reconcile; REFRESH_PIPER=1 upgrades piper-tts to the latest.
# --------------------------------------------------------------------------- #
install_piper() {
  local venv="$HOME/.venvs/piper"
  local voices_dir="$HOME/.local/share/piper/voices"
  local voice="${PIPER_VOICE_NAME:-en_US-lessac-medium}"
  local wrapper="$DOTFILES_DIR/bin/readaloud"

  if ! python3 -m venv --help >/dev/null 2>&1; then
    log "piper: python3 venv module unavailable — run './install.sh python' first"
    return 1
  fi

  if [[ ! -d "$venv" ]]; then
    log "piper: creating TTS venv at $venv"
    mkdir -p "$HOME/.venvs"
    python3 -m venv "$venv" || { log "piper: venv creation failed — skipping"; return 1; }
  else
    log "piper: venv exists at $venv"
  fi

  log "piper: pip install piper-tts (pulls onnxruntime; can take a minute)"
  "$venv/bin/pip" install --quiet --upgrade pip \
    || log "piper: pip self-upgrade failed — continuing"
  local pip_flags="--quiet"
  [[ "${REFRESH_PIPER:-0}" == "1" ]] && pip_flags="--quiet --upgrade"
  # shellcheck disable=SC2086
  "$venv/bin/pip" install $pip_flags piper-tts \
    || { log "piper: piper-tts install failed — see output above"; return 1; }

  # Voice model: fetch the .onnx + .json once (idempotent — skip if present).
  mkdir -p "$voices_dir"
  if [[ -f "$voices_dir/$voice.onnx" ]]; then
    log "piper: voice '$voice' already present in $voices_dir"
  else
    log "piper: downloading voice '$voice' (~61MB) into $voices_dir"
    "$venv/bin/python" -m piper.download_voices "$voice" --data-dir "$voices_dir" \
      || { log "piper: voice download failed — see output above"; return 1; }
  fi

  # Expose `piper` (console script) + our `readaloud` wrapper on PATH without
  # activating the venv, exactly like the datascience section links jupyter.
  mkdir -p "$HOME/.local/bin"
  [[ -x "$venv/bin/piper" ]] && ln -sf "$venv/bin/piper" "$HOME/.local/bin/piper"
  if [[ -f "$wrapper" ]]; then
    chmod +x "$wrapper"
    ln -sf "$wrapper" "$HOME/.local/bin/readaloud"
  else
    log "piper: tracked wrapper $wrapper missing — 'readaloud' not linked (run 'symlinks'?)"
  fi

  log "piper: ready — 'readaloud FILE.md' to speak a file (PIPER_RATE=1.2 slows it)"
}

# --------------------------------------------------------------------------- #
# tailscale: the Tailscale VPN mesh client, from Tailscale's official apt repo
# (pkgs.tailscale.com). The vendor ships a stable, distro-versioned apt channel
# behind a signed-by keyring — the house "upstream apt repo" track (track 2,
# like gh / Chrome / Docker) — so routine `apt-get upgrade` keeps it current
# with no bespoke upgrade logic. We replicate exactly what
# tailscale.com/install.sh does for Ubuntu/Mint (keyring + sources.list.d) via
# the add_apt_repo helper, rather than piping `curl | sh`, so it plugs into the
# idempotency + verify story here.
#
# The repo path is distro-codename-specific (e.g. .../ubuntu/noble). We resolve
# the Ubuntu codename from /etc/os-release at install time — Linux Mint sets
# UBUNTU_CODENAME to its Ubuntu base (noble on Mint 22.x) — so this keeps
# working across a distro upgrade without hard-coding the release.
#
# OPT-IN: not in DEFAULT_ORDER — joining a tailnet is a deliberate per-machine
# networking choice, so a plain `./install.sh` shouldn't add a VPN repo +
# daemon. Run explicitly on machines you want on the tailnet:
#   ./install.sh tailscale
#   sudo tailscale up           # authenticate this machine (deferred manual step)
#
# Idempotent: add_apt_repo no-ops when the keyring + .list already exist;
# `apt-get install -y tailscale` re-runs cheaply and doubles as the upgrade
# path. The apt package enables the tailscaled systemd service.
#
# Prereq: curl (from the 'apt' section).
# --------------------------------------------------------------------------- #
install_tailscale() {
  if ! have curl; then
    log "tailscale: curl missing — run './install.sh apt' first (skipping)"
    return 0
  fi

  # Resolve the Ubuntu codename (Mint sets UBUNTU_CODENAME to its Ubuntu base).
  local codename=""
  if [[ -r /etc/os-release ]]; then
    codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")"
  fi
  if [[ -z "$codename" ]]; then
    log "tailscale: couldn't resolve Ubuntu codename from /etc/os-release"
    log "  install manually: curl -fsSL https://tailscale.com/install.sh | sh"
    return 0
  fi

  local keyring=/usr/share/keyrings/tailscale-archive-keyring.gpg
  # The .noarmor.gpg key is already dearmored, so add_apt_repo (which installs
  # *.gpg key URLs verbatim) writes it straight to the keyring.
  add_apt_repo tailscale "$keyring" \
    "https://pkgs.tailscale.com/stable/ubuntu/$codename.noarmor.gpg" \
    "deb [signed-by=$keyring] https://pkgs.tailscale.com/stable/ubuntu $codename main" \
    || { log "tailscale: apt repo setup failed — skipping"; return 0; }

  log "tailscale: installing/upgrading tailscale from upstream apt repo"
  sudo apt-get install -y tailscale \
    || { log "tailscale: apt install failed"; return 0; }
  log "tailscale: now at $(tailscale version 2>/dev/null | head -1)"
  log "tailscale: next — run 'sudo tailscale up' to authenticate this machine"
}

# --------------------------------------------------------------------------- #
# sova: Sova (github.com/Naomarik/sova), via its own installer
#
# The installer builds the latest `stable` release in ~/.local/share/sova and
# writes the ~/.local/bin/sova launcher and an app-menu entry. At a terminal it
# lists what it will add and asks before it starts. Runs after 'browsers' in
# DEFAULT_ORDER, since Sova opens in a Chrome window of its own.
#
# --no-claude: Claude Code is left to this script's 'claude' section.
#
# Skipped when the launcher already exists. REFRESH_SOVA=1 re-runs the
# installer, which upgrades to the latest stable release.
#
# Voice support needs cmake, libvulkan-dev and glslc from the 'apt' section.
# --------------------------------------------------------------------------- #
install_sova() {
  if [[ -x "$HOME/.local/bin/sova" && "${REFRESH_SOVA:-0}" != 1 ]]; then
    log "sova: already installed (REFRESH_SOVA=1 to upgrade)"
    return 0
  fi

  local tmp rc=0
  tmp="$(mktemp)" || return 1
  if curl -fsSL -o "$tmp" \
      https://raw.githubusercontent.com/Naomarik/sova/stable/scripts/install.sh; then
    bash "$tmp" --no-claude || { rc=$?; log "sova: installer exited $rc"; }
  else
    rc=1
    log "sova: could not download the installer"
  fi
  rm -f "$tmp"
  return "$rc"
}

# --------------------------------------------------------------------------- #
# browsers: Google Chrome via official apt repo
# --------------------------------------------------------------------------- #
install_browsers() {
  if have google-chrome || have google-chrome-stable; then
    log "browsers: google-chrome already installed"
    return
  fi
  log "browsers: adding Google Chrome apt repo and installing google-chrome-stable"

  local keyring=/usr/share/keyrings/google-chrome.gpg
  add_apt_repo google-chrome "$keyring" \
    https://dl-ssl.google.com/linux/linux_signing_key.pub \
    "deb [arch=amd64 signed-by=$keyring] http://dl.google.com/linux/chrome/deb/ stable main"
  sudo apt-get install -y google-chrome-stable
}

# --------------------------------------------------------------------------- #
# chat: Discord (.deb from official CDN) + Slack (flatpak via Flathub)
# Linux Mint ships flatpak + Flathub by default; we still verify both.
# --------------------------------------------------------------------------- #
install_chat() {
  log "chat: installing Discord (.deb) and Slack (flatpak)"

  if have discord; then
    log "chat: discord already installed"
  else
    log "chat: downloading latest Discord .deb"
    local tmp
    tmp="$(mktemp -d)"
    curl -fL -o "$tmp/discord.deb" \
      "https://discord.com/api/download?platform=linux&format=deb"
    sudo apt-get install -y "$tmp/discord.deb"
    rm -rf "$tmp"
  fi

  if ! have flatpak; then
    log "chat: installing flatpak (prereq for Slack)"
    sudo apt-get install -y flatpak
  fi
  if ! flatpak remote-list | grep -q '^flathub'; then
    log "chat: adding Flathub remote"
    sudo flatpak remote-add --if-not-exists flathub \
      https://flathub.org/repo/flathub.flatpakrepo
  fi
  if flatpak list --app --columns=application 2>/dev/null | grep -q '^com.slack.Slack$'; then
    log "chat: slack flatpak already installed"
  else
    log "chat: installing Slack via flathub"
    sudo flatpak install -y flathub com.slack.Slack
  fi
}

# --------------------------------------------------------------------------- #
# docker: Docker Engine + compose plugin via Docker's official apt repo.
# Adds $USER to the docker group (log out / back in to take effect).
# --------------------------------------------------------------------------- #
install_docker() {
  if have docker; then
    log "docker: already installed ($(docker --version 2>/dev/null))"
  else
    log "docker: installing Docker Engine via official repo"

    local keyring=/etc/apt/keyrings/docker.gpg

    # Linux Mint reports its own codename (e.g. 'wilma'); Docker's repo is keyed
    # by the upstream Ubuntu codename, exposed in /etc/os-release as UBUNTU_CODENAME.
    local codename
    codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"

    add_apt_repo docker "$keyring" \
      https://download.docker.com/linux/ubuntu/gpg \
      "deb [arch=amd64 signed-by=$keyring] https://download.docker.com/linux/ubuntu $codename stable"

    sudo apt-get install -y docker-ce docker-ce-cli containerd.io \
      docker-buildx-plugin docker-compose-plugin
  fi

  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    log "docker: adding $USER to docker group — log out and back in for this to take effect"
    sudo usermod -aG docker "$USER"
  else
    log "docker: $USER already in docker group"
  fi
}

# --------------------------------------------------------------------------- #
# docker-desktop: Docker Inc.'s GUI app. Opt-in (not in DEFAULT_ORDER) —
# Docker Engine alone is enough for most CLI workflows. Docker Desktop adds
# a hidden VM + ~2GB resident memory, in exchange for a GUI for managing
# containers/images/volumes and built-in Kubernetes.
# Requires the `docker` section to have run first (depends on docker-ce).
# --------------------------------------------------------------------------- #
install_docker_desktop() {
  if dpkg -s docker-desktop 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "docker-desktop: already installed"
    return
  fi

  if ! have docker; then
    log "docker-desktop: requires Docker Engine — run './install.sh docker' first"
    return 1
  fi

  log "docker-desktop: installing prerequisites (qemu, pass, uidmap)"
  sudo apt-get install -y qemu-system-x86 pass uidmap

  log "docker-desktop: downloading latest .deb from desktop.docker.com"
  local tmp
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/docker-desktop.deb" \
    "https://desktop.docker.com/linux/main/amd64/docker-desktop-amd64.deb"
  sudo apt-get install -y "$tmp/docker-desktop.deb"
  rm -rf "$tmp"

  log "docker-desktop: installed. Launch 'Docker Desktop' from the menu."
  log "docker-desktop: NOTE — Desktop runs a VM in user space and binds to a"
  log "  user-scoped docker socket. The system 'docker' CLI may switch contexts;"
  log "  use 'docker context ls' to see which engine you're talking to."
}

# --------------------------------------------------------------------------- #
# vscode: Microsoft's official apt repo
# --------------------------------------------------------------------------- #
install_vscode() {
  if have code; then
    log "vscode: already installed"
    return
  fi
  log "vscode: installing VS Code via Microsoft apt repo"

  # Shares the Microsoft signing keyring with install_pwsh; whichever runs
  # first creates it. add_apt_repo is a no-op if the keyring already exists.
  local keyring=/usr/share/keyrings/packages.microsoft.gpg
  add_apt_repo vscode "$keyring" \
    https://packages.microsoft.com/keys/microsoft.asc \
    "deb [arch=amd64 signed-by=$keyring] https://packages.microsoft.com/repos/code stable main"
  sudo apt-get install -y code
}

# --------------------------------------------------------------------------- #
# pwsh: PowerShell Core on Linux Mint (via Microsoft's prod apt repo).
#
# Why it's here: some upstream projects (e.g. Fulcro / Clojure
# deploy scripts) are PowerShell-only.
# Installing pwsh on Mint lets those scripts run without a separate
# Windows machine.
#
# Why apt (not snap): consistent with the rest of this script. Snap
# would also work (`sudo snap install powershell --classic`) but the
# apt path is closer to the install_vscode pattern above and avoids
# pulling in snapd if it isn't already configured.
#
# Why the prod repo deb (not a direct apt source line): VSCode's
# narrow `repos/code` URL doesn't contain PowerShell — that lives in
# the broader `microsoft-{distro}-{version}-prod` repo. Microsoft's
# `packages-microsoft-prod.deb` is the simplest way to register that
# repo correctly; it writes /etc/apt/sources.list.d/microsoft-prod.list
# which is our idempotency marker.
#
# Linux Mint is Ubuntu-based; we map UBUNTU_CODENAME → Ubuntu version
# to fetch the right .deb. Three LTSes covered; older/newer versions
# print a warning and bail with snap as the fallback advice.
# --------------------------------------------------------------------------- #
install_pwsh() {
  if have pwsh; then
    log "pwsh: already installed"
    return
  fi
  log "pwsh: installing PowerShell via Microsoft prod apt repo"

  local keyring=/usr/share/keyrings/packages.microsoft.gpg
  local list=/etc/apt/sources.list.d/microsoft-prod.list

  # The keyring may already exist if install_vscode ran first — both
  # sections reuse the same Microsoft signing key.
  if [[ ! -f "$keyring" ]]; then
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
      | sudo gpg --dearmor -o "$keyring"
  fi

  if [[ ! -f "$list" ]]; then
    local ubuntu_codename ubuntu_version
    ubuntu_codename=$(awk -F= '/^UBUNTU_CODENAME=/{gsub(/"/, "", $2); print $2}' /etc/os-release)
    case "$ubuntu_codename" in
      jammy)  ubuntu_version=22.04 ;;
      noble)  ubuntu_version=24.04 ;;
      focal)  ubuntu_version=20.04 ;;
      *)
        log "pwsh: unknown Ubuntu codename '$ubuntu_codename' — install pwsh manually or try 'sudo snap install powershell --classic'"
        return 1
        ;;
    esac
    log "pwsh: detected Ubuntu base = $ubuntu_version ($ubuntu_codename)"
    local tmp_deb=/tmp/packages-microsoft-prod.deb
    curl -fsSL \
      "https://packages.microsoft.com/config/ubuntu/$ubuntu_version/packages-microsoft-prod.deb" \
      -o "$tmp_deb"
    sudo dpkg -i "$tmp_deb"
    rm -f "$tmp_deb"
  fi

  sudo apt-get update -qq
  sudo apt-get install -y powershell
}

# --------------------------------------------------------------------------- #
# ide: IntelliJ IDEA Community Edition (direct tarball install).
# Downloads a pinned Community build from JetBrains' CDN, extracts to
# ~/.local/share/JetBrains/idea-community/, and drops a .desktop entry.
# After install, open IntelliJ -> Settings > Plugins > Marketplace >
# install "Cursive" for Clojure.
#
# Why a pinned version (not the release API):
# The JetBrains release API
#   https://data.services.jetbrains.com/products/releases?code=IIC&latest=true&type=release
# currently advertises Community 2025.3 but
#   (a) its .downloads.linux.link points to `idea-2025.3.tar.gz` — the
#       Ultimate filename pattern (Community uses `ideaIC-…`), and
#   (b) `ideaIC-2025.3.tar.gz` is not actually on the CDN (404).
# Following the API URL pulls down the 1.5 GB Ultimate tarball by mistake.
# Until JetBrains ships a real Community 2025.3 (or 2026.x), pin manually.
#
# To bump: pick the newest version from the Community section of
# https://www.jetbrains.com/idea/download/other.html (the one with a
# "Sources Archive" download — that's the Community marker), update
# IDEA_CE_VERSION below, and re-run `./install.sh ide`.
# Toolbox is deliberately not used: it gates Ultimate trials and doesn't
# surface Community in its install catalog reliably.
# --------------------------------------------------------------------------- #
install_ide() {
  local IDEA_CE_VERSION="2025.2.6.2"   # bump per instructions above
  local install_dir="$HOME/.local/share/JetBrains/idea-community"
  local bin="$install_dir/bin/idea.sh"
  local url="https://download.jetbrains.com/idea/ideaIC-${IDEA_CE_VERSION}.tar.gz"

  if [[ -x "$bin" ]]; then
    log "ide: IntelliJ IDEA Community already installed at $bin"
    return
  fi

  # Fail fast if the pinned version is no longer on the CDN.
  if ! curl -fsLI "$url" -o /dev/null; then
    log "ide: pinned version $IDEA_CE_VERSION not reachable at $url"
    log "ide: bump IDEA_CE_VERSION in install.sh — see https://www.jetbrains.com/idea/download/other.html"
    return 1
  fi

  log "ide: downloading $url"
  local tmp
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/idea.tar.gz" "$url"
  tar -xzf "$tmp/idea.tar.gz" -C "$tmp"

  local extracted
  extracted="$(find "$tmp" -maxdepth 1 -type d -name 'idea-IC-*' | head -1)"
  if [[ -z "$extracted" || ! -x "$extracted/bin/idea.sh" ]]; then
    log "ide: tarball layout unexpected (no idea-IC-*/bin/idea.sh in $tmp); aborting"
    rm -rf "$tmp"
    return 1
  fi

  mkdir -p "$(dirname "$install_dir")"
  rm -rf "$install_dir"
  mv "$extracted" "$install_dir"
  rm -rf "$tmp"

  local desktop="$HOME/.local/share/applications/idea-community.desktop"
  mkdir -p "$(dirname "$desktop")"
  cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=IntelliJ IDEA Community Edition
Icon=$install_dir/bin/idea.svg
Exec=$bin %f
Comment=Capable and Ergonomic IDE for JVM
Categories=Development;IDE;
Terminal=false
StartupWMClass=jetbrains-idea-ce
EOF

  # Force the menu/cache to pick up the new .desktop entry without log-out.
  if have update-desktop-database; then
    update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
  fi

  log "ide: IntelliJ IDEA Community $IDEA_CE_VERSION installed."
  log "  1. Launch from menu ('IntelliJ IDEA Community Edition') or run $bin"
  log "  2. Settings > Plugins > Marketplace > search 'Cursive' > Install (for Clojure)."
}

# --------------------------------------------------------------------------- #
# gaming: Steam (multilib pulled in transitively). Terraria etc. install
# through the Steam client UI after you sign in.
# --------------------------------------------------------------------------- #
install_gaming() {
  if have steam || dpkg -l steam-installer 2>/dev/null | grep -q '^ii'; then
    log "gaming: steam already installed"
    return
  fi
  log "gaming: installing steam-installer (Steam self-bootstraps on first launch)"
  sudo apt-get install -y steam-installer
  log "gaming: launch Steam from the menu, sign in, then install Terraria from your library."
}

# --------------------------------------------------------------------------- #
# notes: markdown editor + second-brain knowledge base
#   Apostrophe (apt) — distraction-free single-doc editor
#   LogSeq     (flatpak) — outliner-based local-first knowledge base
# --------------------------------------------------------------------------- #
install_notes() {
  if dpkg -l apostrophe 2>/dev/null | grep -q '^ii'; then
    log "notes: apostrophe already installed"
  else
    log "notes: installing Apostrophe via apt"
    sudo apt-get install -y apostrophe
  fi

  ensure_flatpak
  install_flatpak_app com.logseq.Logseq LogSeq

  # MarkText — a clean WYSIWYG Markdown editor (https://github.com/marktext/marktext).
  # Installed from the upstream .deb release: it's not in Mint's apt repos, and the
  # GitHub releases (v0.19.1+, amd64) run ahead of Flathub's build. gh_release_install
  # pulls the latest linux .deb; the package's postinst symlinks /usr/bin/marktext, so
  # the helper's `have marktext` idempotency check is valid. REFRESH_MARKTEXT=1 upgrades.
  gh_release_install marktext marktext/marktext '^marktext-linux-.*\.deb$' deb
}

# --------------------------------------------------------------------------- #
# utils: VLC, OBS Studio, Flameshot, Peek, SimpleScreenRecorder
#
# Peek is the region screen-recorder (WebM / MP4 / GIF). It captures X11
# directly via GStreamer's ximagesrc, so — unlike Kooha, see media-extra — it
# does NOT depend on the ScreenCast xdg-desktop-portal that Cinnamon lacks.
# Upstream archived Peek in Sept 2025; the packaged 1.5.1 snapshot still works
# fine on X11, but it is frozen and will not gain Wayland support.
#
# SimpleScreenRecorder complements Peek: its "fixed rectangle" input takes an
# exact numeric pixel size, so it can capture regions narrower than Peek's
# ~878px floor (Peek's window can't shrink below its own control toolbar).
# --------------------------------------------------------------------------- #
install_utils() {
  log "utils: installing VLC, OBS Studio, Flameshot, Peek, SimpleScreenRecorder via apt"
  sudo apt-get install -y vlc obs-studio flameshot peek simplescreenrecorder
}

# --------------------------------------------------------------------------- #
# thinkpad: TLP (battery/power) + thinkfan (thermal). TLP is enabled + started
# immediately. thinkfan is installed but NOT enabled — its config file at
# /etc/thinkfan.conf needs per-model tuning before the service is safe to run.
#
# The enable + start checks are SEPARATE because apt's systemd preset usually
# enables TLP at install time but doesn't actually start it — leaving the
# service "enabled but inactive" until the next reboot. The earlier `enable
# --now` check was gated on is-enabled, which made it a no-op in that state.
# --------------------------------------------------------------------------- #
install_thinkpad() {
  log "thinkpad: installing TLP + tlp-rdw + thinkfan"
  sudo apt-get install -y tlp tlp-rdw thinkfan

  if systemctl is-enabled tlp.service >/dev/null 2>&1; then
    log "thinkpad: TLP service already enabled (apt preset)"
  else
    log "thinkpad: enabling TLP service"
    sudo systemctl enable tlp.service
  fi
  if systemctl is-active tlp.service >/dev/null 2>&1; then
    log "thinkpad: TLP service already running"
  else
    log "thinkpad: starting TLP service"
    sudo systemctl start tlp.service
  fi

  log "thinkpad: thinkfan installed but NOT enabled — edit /etc/thinkfan.conf"
  log "  for your model (T490 sample configs at https://github.com/vmatare/thinkfan/wiki),"
  log "  then 'sudo systemctl enable --now thinkfan' when ready."
}

# --------------------------------------------------------------------------- #
# cli-tools: zoxide (smart cd, apt), git-delta (diff viewer, apt),
# bottom (htop+, .deb from GitHub), dust (better `du`, .deb from GitHub),
# broot (tree navigator, multi-arch zip from GitHub), glow + gum (markdown +
# TUI primitives, Charm apt repo), yt-dlp (YouTube + 1000 other sites,
# zipapp from GitHub releases), asciinema (terminal session recorder,
# binary from GitHub releases).
# Shell init for zoxide lives in bash/.bashrc.local.
# delta is NOT auto-wired into ~/.gitconfig — see guide.md for the config block.
#
# Why some via GitHub: du-dust, broot, and bottom aren't in noble's apt
# repos (they ship Rust binaries which Ubuntu hasn't picked up yet for 24.04).
# yt-dlp IS in apt, but the apt build (e.g. 2024.04.09 on noble) lags upstream
# by months and YouTube routinely breaks old builds — so we install the
# upstream zipapp instead, and auto-remove the apt one to prevent PATH-shadow
# confusion. Refresh later with `yt-dlp -U` (the binary self-updates in place
# because it's user-writable in ~/.local/bin).
# Upstream publishes proper Linux release artifacts for all of these, so we
# use those.
# --------------------------------------------------------------------------- #
install_cli_tools() {
  log "cli-tools: installing zoxide + git-delta via apt"
  sudo apt-get install -y zoxide git-delta

  # glow + gum both come from Charm's apt repo. Set it up once, install both.
  if have glow && have gum; then
    log "cli-tools: glow + gum already installed"
  else
    add_apt_repo charm /etc/apt/keyrings/charm.gpg \
      https://repo.charm.sh/apt/gpg.key \
      "deb [signed-by=/etc/apt/keyrings/charm.gpg] https://repo.charm.sh/apt/ * *"
    sudo apt-get install -y glow gum
  fi

  if ! have jq; then
    log "cli-tools: jq missing — run './install.sh apt' first to fetch bottom/dust/broot"
    return 1
  fi

  # bottom (binary: btm) — official .deb from ClementTsang/bottom releases
  gh_release_install btm ClementTsang/bottom '^bottom_[0-9].*amd64\.deb$' deb

  # dust — official .deb from bootandy/dust releases
  gh_release_install dust bootandy/dust '^du-dust.*amd64\.deb$' deb

  # broot — multi-arch zip; pull just the x86_64 linux binary out of it
  if gh_release_install broot Canop/broot '^broot_.*\.zip$' archive \
       x86_64-unknown-linux-gnu/broot; then
    log "cli-tools: run 'broot --install' once to set up the 'br' shell shim."
  fi

  # asciinema — records terminal sessions (including tmux panes) to .cast
  # files. Upstream 3.x is a single Rust binary; noble's apt has the older
  # Python 2.4. Avi (Avital) asked for it 2026-12-19 so Claude Code sessions
  # can record their work.
  gh_release_install asciinema asciinema/asciinema \
    '^asciinema-x86_64-unknown-linux-gnu$' binary

  # yt-dlp — upstream zipapp from github.com/yt-dlp/yt-dlp releases.
  # The apt build is too stale for current YouTube; auto-remove it so it
  # doesn't shadow the upstream binary on PATH.
  if dpkg -s yt-dlp >/dev/null 2>&1; then
    log "cli-tools: removing stale apt yt-dlp ($(/usr/bin/yt-dlp --version 2>/dev/null || echo unknown)) — upstream zipapp will take over"
    sudo apt-get remove -y yt-dlp
  fi
  if [[ -x "$HOME/.local/bin/yt-dlp" && "${REFRESH_YTDLP:-0}" != "1" ]]; then
    log "cli-tools: yt-dlp already installed at ~/.local/bin/yt-dlp ($("$HOME/.local/bin/yt-dlp" --version 2>/dev/null || echo unknown))"
    log "  refresh in place with: yt-dlp -U  (or REFRESH_YTDLP=1 ./install.sh cli-tools to re-fetch the zipapp)"
  else
    log "cli-tools: installing yt-dlp upstream zipapp to ~/.local/bin"
    mkdir -p "$HOME/.local/bin"
    if curl -fL -o "$HOME/.local/bin/yt-dlp" \
        https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp; then
      chmod +x "$HOME/.local/bin/yt-dlp"
      log "cli-tools: yt-dlp installed ($("$HOME/.local/bin/yt-dlp" --version 2>/dev/null || echo unknown))"
    else
      log "cli-tools: failed to download yt-dlp; manual install at"
      log "  https://github.com/yt-dlp/yt-dlp/releases"
    fi
  fi

  log "cli-tools: shell integration is in bash/.bashrc.local"
  log "  - zoxide:  z/zi commands active after 'source ~/.bashrc'"
  log "  - delta:   NOT auto-wired into gitconfig; see guide.md for the snippet"
  log "  - gum:     embed in bash scripts for prompts/spinners; see guide.md"
  log "  - broot:   run 'broot --install' once to add the 'br' shell function"
  log "  - yt-dlp:  refresh with 'yt-dlp -U' when YouTube breaks the current build"
}

# --------------------------------------------------------------------------- #
# code-quality: typos (typo detector) + gitleaks (secret scanner). Both are
# single-binary GitHub releases — resolved at install time so we get the
# latest. Dropped into ~/.local/bin (no sudo).
# --------------------------------------------------------------------------- #
install_code_quality() {
  if ! have jq; then
    log "code-quality: jq missing — run './install.sh apt' first"
    return 1
  fi

  mkdir -p "$HOME/.local/bin"

  # typos — single binary inside a musl tarball (crate-ci/typos)
  gh_release_install typos crate-ci/typos 'x86_64-unknown-linux-musl\.tar\.gz$' archive

  # gitleaks — single binary inside a linux_x64 tarball (gitleaks/gitleaks)
  gh_release_install gitleaks gitleaks/gitleaks 'linux_x64\.tar\.gz$' archive

  log "code-quality: usage:"
  log "  typos                              # scan current directory for typos"
  log "  gitleaks detect --source .         # scan git history for secrets"
  log "  gitleaks protect --staged          # block secrets pre-commit"
}

# --------------------------------------------------------------------------- #
# codex: OpenAI's Codex CLI — an AI coding agent in the terminal (the GPT-side
# counterpart to Claude Code). It ships as a self-contained, statically-linked
# Rust binary on GitHub releases, so we pull the x86_64 musl build straight
# into ~/.local/bin via gh_release_install (no sudo, no Node).
#
# Why GitHub release rather than the other documented install paths:
#   - `npm install -g @openai/codex` needs npm, which this machine no longer
#     has, and ties codex to one Node install. The native binary is
#     decoupled from Node.
#   - `curl https://chatgpt.com/codex/install.sh | sh` pipes a remote script
#     straight into a shell — the one pattern this script deliberately avoids
#     (see tailscale). gh_release_install downloads to a tmp dir first.
#   - `brew install --cask codex` is macOS-only; casks don't exist on Linux.
#
# The musl binary is static-pie, so it runs on Linux Mint regardless of libc.
# Release tags are 'rust-vX.Y.Z' (not plain vX.Y.Z) — check-versions strips
# that prefix so the freshness compare lines up. Upgrade with
# REFRESH_CODEX=1 ./install.sh codex.
# --------------------------------------------------------------------------- #
install_codex() {
  if ! have jq; then
    log "codex: jq missing — run './install.sh apt' first"
    return 1
  fi

  mkdir -p "$HOME/.local/bin"

  # The tarball holds a single binary named with the full target triple, so we
  # extract that explicit member into ~/.local/bin/codex.
  if gh_release_install codex openai/codex \
       '^codex-x86_64-unknown-linux-musl\.tar\.gz$' archive \
       codex-x86_64-unknown-linux-musl; then
    log "codex: installed $(codex --version 2>/dev/null || echo '(version unknown)')"
    log "  authenticate once:   codex login              # ChatGPT sign-in (default)"
    log "  or use an API key:   export OPENAI_API_KEY=…  # add to ~/.bashrc.local"
    log "  start a session:     codex"
  fi
}

# --------------------------------------------------------------------------- #
# rust: the Rust toolchain (cargo + rustc), installed user-local via rustup —
# the official, no-sudo path. Provisioned so a fresh machine can build/run
# rukai/brawllib_rs to datamine Project M 3.6 move/hitbox data (see pycats#614;
# the run recipe lives in that repo's docs/tooling-brawllib-rs-datamine-recipe.md).
#
# Why rustup (not distro `rustc`):
#   - rustup is the standard multi-toolchain manager. Crucially it HONORS a
#     project's rust-toolchain.toml automatically — brawllib_rs pins channel
#     1.92 there, so `cargo build` inside that clone transparently downloads and
#     uses 1.92 with no manual pin needed here. A default `stable` is installed
#     for everything else.
#   - It installs entirely under ~/.rustup + ~/.cargo (no sudo, no apt).
#   - Distro `rustc` is a single fixed version with no toolchain-file support.
#
# Install method: the official `curl https://sh.rustup.rs | sh` path, but
# downloaded over pinned TLS and run with `--no-modify-path` so rustup does NOT
# edit ~/.bashrc/~/.profile itself — bash/.bashrc.local already sources
# ~/.cargo/env (the one canonical PATH wire). Default profile → rustc, cargo,
# clippy, rustfmt on the stable channel.
#
# The wasm32-unknown-unknown target is deliberately NOT installed: the native
# datamining examples (high_level_frame_data, dump_fighter) don't need it. Add
# it only for the brawllib_rs wasm/visualiser examples:
#     rustup target add wasm32-unknown-unknown
#
# Build prerequisites: many crates compile native deps, so build-essential +
# pkg-config must be present. In DEFAULT_ORDER the `apt` section lands these
# first; for a standalone `./install.sh rust` this section apt-installs
# whichever is missing.
#
# Idempotent + self-updating: on re-run, an existing rustup is UPDATED in place
# (`rustup update` refreshes rustup itself + all installed toolchains). It's a
# cheap no-op once everything is current, so routine `./install.sh` passes keep
# the toolchain fresh without any REFRESH flag.
# --------------------------------------------------------------------------- #
install_rust() {
  # Step 1: ensure a C toolchain + pkg-config for crates with native deps.
  local apt_missing=()
  dpkg -s build-essential >/dev/null 2>&1 || apt_missing+=(build-essential)
  dpkg -s pkg-config      >/dev/null 2>&1 || apt_missing+=(pkg-config)
  if (( ${#apt_missing[@]} > 0 )); then
    log "rust: apt-installing build prerequisites: ${apt_missing[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y "${apt_missing[@]}" \
      || log "rust: apt install of ${apt_missing[*]} failed — some crates may not build"
  fi

  local cargo_env="$HOME/.cargo/env"

  # Step 2: install rustup, or update it if already present.
  if have rustup || [[ -x "$HOME/.cargo/bin/rustup" ]]; then
    log "rust: rustup already installed — updating (rustup self + toolchains)"
    # Put cargo/rustup on THIS script's PATH even if the invoking shell predates
    # the ~/.cargo/env wiring (fresh-machine first run in the same session).
    # shellcheck disable=SC1090
    [[ -f "$cargo_env" ]] && . "$cargo_env"
    rustup update || log "rust: 'rustup update' reported a problem (continuing)"
  else
    log "rust: installing rustup (user-local, no sudo) via https://sh.rustup.rs"
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs \
      | sh -s -- -y --no-modify-path --default-toolchain stable \
      || { log "rust: rustup install failed"; return 1; }
    # shellcheck disable=SC1090
    [[ -f "$cargo_env" ]] && . "$cargo_env"
  fi

  # Step 3: report + establish the PM datamine data-dir convention.
  local cargo_bin="$HOME/.cargo/bin"
  if have cargo || [[ -x "$cargo_bin/cargo" ]]; then
    log "rust: ready — $("$cargo_bin/rustc" --version 2>/dev/null), $("$cargo_bin/cargo" --version 2>/dev/null)"
    log "  rust-toolchain.toml channel pins are auto-honored (e.g. brawllib_rs → 1.92)."
    log "  wasm NOT installed (native examples don't need it). For the wasm/visualiser"
    log "  examples: rustup target add wasm32-unknown-unknown"
  else
    log "rust: cargo not detected after install — open a new shell or 'source ~/.cargo/env'"
  fi

  # PM 3.6 .pac data is COPYRIGHTED game-build data — this repo must NEVER
  # download or vendor it. We only provision the *convention*: a known data dir
  # the brawllib_rs run recipe points at, which the user fills with their own
  # vanilla-Brawl dump + PM 3.6 SD-card overlay. The PM_BRAWL_DUMP / PM_MOD_DIR
  # env vars are exported from bash/.bashrc.local so the recipe isn't hardcoding
  # paths. See pycats#614.
  local pm_data="$HOME/Documents/Study/Rust/pm-data"
  # Create the two convention subdirs the PM_BRAWL_DUMP / PM_MOD_DIR env vars
  # (bash/.bashrc.local) point at, so the brawllib_rs run recipe has stable -d/-m
  # targets. Both stay EMPTY here — the .pac data is copyrighted and user-supplied.
  mkdir -p "$pm_data/brawl-dump" "$pm_data/pm36-sd"
  log "rust: PM datamine data dirs ready under $pm_data (user supplies the .pac data;"
  log "  never auto-downloaded — copyrighted):"
  log "    brawl-dump/  <- extract your legal Brawl ISO here (Dolphin: Properties -> Filesystem"
  log "                    -> Extract Entire Disc). This is brawllib's -d  (\$PM_BRAWL_DUMP)."
  log "    pm36-sd/     <- the PM 3.6 SD-card overlay here (or symlink an existing extract, e.g."
  log "                    pycats repros/pm36-codeset/extracted/projectm). brawllib's -m (\$PM_MOD_DIR)."
  log "  Recipe: pycats docs/tooling-brawllib-rs-datamine-recipe.md (#614)."
}

install_postgres() {
  # On-demand, DOCKERIZED Postgres — deliberately NOT a system service. We
  # provision a named 'pgdev' container (left STOPPED after setup) plus the host
  # psql client. Nothing runs on boot; bring it up with `pgdev up` (bash/aliases.sh).
  # Serves both statecharts-py#19's PG-gated tests and ad-hoc local projects.
  # Opt-in (not in DEFAULT_ORDER); depends on the 'docker' section. See #3 ruling.
  local container=pgdev
  local volume=pgdev-data
  local pg_major=18
  local image="postgres:$pg_major"
  local devdb=statecharts_dev

  # Step 1: host client (psql/pg_dump/createdb) — installs NO server, NO daemon.
  # Ubuntu noble ships only client 16; pull client $pg_major from the PGDG apt repo
  # so the client major matches the server image, via the shared add_apt_repo helper.
  local have_major=""
  have psql && have_major="$(psql --version 2>/dev/null | awk '{print $3}' | cut -d. -f1)"
  if [[ "$have_major" == "$pg_major" ]]; then
    log "postgres: psql client $pg_major already present ($(psql --version 2>/dev/null))"
  else
    log "postgres: installing postgresql-client-$pg_major from the PGDG apt repo"
    local pgdg_keyring=/etc/apt/keyrings/pgdg.gpg codename
    codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")"
    if [[ -n "$codename" ]]; then
      add_apt_repo pgdg "$pgdg_keyring" \
        https://www.postgresql.org/media/keys/ACCC4CF8.asc \
        "deb [signed-by=$pgdg_keyring] https://apt.postgresql.org/pub/repos/apt ${codename}-pgdg main"
      sudo apt-get install -y "postgresql-client-$pg_major" \
        || log "postgres: apt install of postgresql-client-$pg_major failed (continuing)"
    else
      log "postgres: couldn't resolve codename — falling back to the distro postgresql-client"
      sudo apt-get install -y postgresql-client \
        || log "postgres: apt install of postgresql-client failed (continuing)"
    fi
  fi

  # Step 2: the container needs Docker. Bail cleanly if it's missing or the
  # daemon is unreachable (a fresh 'docker' install needs a re-login before the
  # group membership — and thus socket access — takes effect).
  if ! have docker; then
    log "postgres: Docker not installed — run './install.sh docker' first, then re-run './install.sh postgres'"
    return 1
  fi
  if ! docker ps >/dev/null 2>&1; then
    log "postgres: can't reach the Docker daemon (is $USER in the 'docker' group yet? log out/in). Client installed; skipping container."
    return 1
  fi

  # Step 3: create the container idempotently. If it already exists this is a
  # clean no-op — we neither recreate it nor re-touch the DB.
  if docker ps -a --format '{{.Names}}' | grep -qx "$container"; then
    log "postgres: container '$container' already exists — leaving as-is (start it with 'pgdev up')"
    return 0
  fi

  # postgres:18+ mounts the data volume at /var/lib/postgresql (data lives in a
  # per-major subdir, e.g. /var/lib/postgresql/18/docker). A volume from the
  # pre-18 layout kept the data dir at the volume root, and 18 REFUSES to boot on
  # it — detect that and prompt a recreate instead of starting a container that
  # immediately exits (see #4).
  if docker volume inspect "$volume" >/dev/null 2>&1 \
     && docker run --rm -v "$volume":/vol "$image" bash -c 'test -f /vol/PG_VERSION' 2>/dev/null; then
    log "postgres: volume '$volume' uses the pre-18 data layout, which postgres:$pg_major won't boot."
    log "  Dev data is disposable — recreate it:"
    log "    pgdev down 2>/dev/null; docker rm $container 2>/dev/null; docker volume rm $volume && ./install.sh postgres"
    return 1
  fi

  log "postgres: creating on-demand container '$container' ($image, volume '$volume', port 5432)"
  docker run -d --name "$container" \
    --restart no \
    -e POSTGRES_PASSWORD=postgres \
    -v "$volume":/var/lib/postgresql \
    -p 5432:5432 \
    "$image" \
    || { log "postgres: 'docker run' failed"; return 1; }

  # Step 4: wait for readiness, then create the per-project dev DB idempotently
  # (Postgres has no CREATE DATABASE IF NOT EXISTS — guard on pg_database).
  log "postgres: waiting for the server to accept connections…"
  local tries=0
  until docker exec "$container" pg_isready -U postgres -q 2>/dev/null; do
    (( tries++ >= 30 )) && { log "postgres: server didn't become ready in ~30s (continuing)"; break; }
    sleep 1
  done

  if docker exec "$container" psql -U postgres -tAc \
       "SELECT 1 FROM pg_database WHERE datname='$devdb'" 2>/dev/null | grep -qx 1; then
    log "postgres: database '$devdb' already present"
  else
    log "postgres: creating database '$devdb'"
    docker exec "$container" createdb -U postgres "$devdb" \
      || log "postgres: createdb '$devdb' failed (create it later via 'pgdev psql')"
  fi

  # Step 5: leave it STOPPED — install must not leave anything running.
  docker stop "$container" >/dev/null 2>&1 \
    && log "postgres: setup complete — container stopped. Start it with 'pgdev up'."
  log "postgres: DATABASE_URL=postgres://postgres:postgres@localhost:5432/$devdb"
}

# --------------------------------------------------------------------------- #
# check-versions: report-only section. For every tool we install from a
# GitHub release (the category where 'stale silently breaks things'),
# compare the installed version against the upstream tag and print a table.
# Does NOT install or upgrade anything — when staleness is detected, the
# STATUS column prints the REFRESH_X=1 command to fix it.
#
# Why this category specifically: apt/gem/pnpm/sdkman all have native
# 'what's outdated' commands (printed at the end as a reminder). The
# upstream-binary tools have no such mechanism — that's the category that
# bit us with apt's stale yt-dlp shadowing the upstream zipapp.
#
# Usage:
#   ./install.sh check-versions
#
# Rate limits: anonymous GitHub API is 60 requests/hour per IP. This
# section makes ~7 calls per run, so it's fine for occasional manual use.
# Authenticated `gh` would raise the cap to 5000/hr but isn't required.
# --------------------------------------------------------------------------- #

# Helper: compare installed version of $1 against latest GitHub release of
# $2 (owner/repo). $3 is the shell command to print the installed version
# (will be eval'd). $4 is the refresh hint shown when STALE.
# $5 (optional) is the sed program used to normalise the upstream tag before
# comparison; defaults to stripping a leading 'v'. Override it for projects
# whose tags aren't plain vX.Y.Z (e.g. codex tags as 'rust-vX.Y.Z').
_check_gh_release() {
  local tool="$1" repo="$2" version_cmd="$3" refresh_hint="$4" tag_sed="${5:-s/^v//}"
  local installed latest status

  if ! command -v "$tool" >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/$tool" ]]; then
    installed="(missing)"
  else
    installed="$(eval "$version_cmd" 2>/dev/null | head -1 | sed 's/^v//')"
    [[ -z "$installed" ]] && installed="(unknown)"
  fi

  latest="$(curl -fsSL "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null \
            | jq -r '.tag_name // empty' \
            | sed "$tag_sed")"
  [[ -z "$latest" ]] && latest="(api err)"

  # Lead the STATUS column with an emoji so the table is scannable at a glance.
  # The emoji lives at the start of the last (left-aligned %s) field, so it
  # never disturbs the fixed-width columns despite rendering double-width.
  if [[ "$installed" == "(missing)" ]]; then
    status="⬜ not installed"
  elif [[ "$latest" == "(api err)" ]]; then
    status="❓ api error (rate limit? try again)"
  elif [[ "$installed" == "(unknown)" ]]; then
    status="❓ installed version unreadable"
  elif [[ "$installed" == "$latest" ]]; then
    status="✅ up to date"
  else
    status="❌ STALE  →  $refresh_hint"
    _CV_FIX+=("$refresh_hint")   # collect for the copy/paste block printed up top
  fi

  # Buffer the row instead of printing it now: install_check_versions prints
  # the stale-command block FIRST, then replays these rows as the table.
  _CV_ROWS+=("$(printf "  %-12s  %-18s  %-18s  %s" "$tool" "$installed" "$latest" "$status")")
}

install_check_versions() {
  if ! have jq || ! have curl; then
    log "check-versions: jq + curl required — run './install.sh apt' first"
    return 1
  fi

  # Buffers filled by _check_gh_release: _CV_ROWS holds preformatted table
  # rows; _CV_FIX holds one refresh command per stale tool. Reset each run.
  _CV_ROWS=()
  _CV_FIX=()

  # cli-tools cluster
  _check_gh_release "btm"      "ClementTsang/bottom" \
    "btm --version | awk '{print \$2}'" \
    "REFRESH_BTM=1 ./install.sh cli-tools"
  _check_gh_release "dust"     "bootandy/dust" \
    "dust --version | awk 'NR==1{print \$2}'" \
    "REFRESH_DUST=1 ./install.sh cli-tools"
  _check_gh_release "broot"    "Canop/broot" \
    "broot --version | awk 'NR==1{print \$2}'" \
    "REFRESH_BROOT=1 ./install.sh cli-tools"
  _check_gh_release "yt-dlp"   "yt-dlp/yt-dlp" \
    "$HOME/.local/bin/yt-dlp --version" \
    "yt-dlp -U  (or REFRESH_YTDLP=1 ./install.sh cli-tools)"

  # code-quality cluster
  _check_gh_release "typos"    "crate-ci/typos" \
    "typos --version | awk 'NR==1{print \$2}'" \
    "REFRESH_TYPOS=1 ./install.sh code-quality"
  _check_gh_release "gitleaks" "gitleaks/gitleaks" \
    "gitleaks version" \
    "REFRESH_GITLEAKS=1 ./install.sh code-quality"

  # clojure-tools cluster (zprint prints --version to stderr, hence 2>&1)
  _check_gh_release "zprint"   "kkinnear/zprint" \
    "zprint --version 2>&1 | sed 's/zprint-//'" \
    "REFRESH_ZPRINT=1 ./install.sh clojure-tools"

  # mise (--version prints 'YYYY.M.P linux-x64 (date)')
  _check_gh_release "mise"     "jdx/mise" \
    "mise --version | awk '{print \$1}'" \
    "REFRESH_MISE=1 ./install.sh mise"

  # codex (tags as 'rust-vX.Y.Z'; --version prints 'codex-cli X.Y.Z')
  _check_gh_release "codex"    "openai/codex" \
    "codex --version | awk '{print \$2}'" \
    "REFRESH_CODEX=1 ./install.sh codex" \
    "s/^rust-v//"

  # playwright — installed via pnpm add -g, not a GitHub release, but upstream tags
  # each npm version as vX.Y.Z on microsoft/playwright, so the same freshness
  # compare works. --version prints 'Version 1.2.3'. The refresh hint re-runs
  # our section (which also reconciles the browser binaries) rather than a bare
  # `pnpm update -g`, since a new Playwright usually wants new browsers too.
  _check_gh_release "playwright" "microsoft/playwright" \
    "playwright --version | awk '{print \$2}'" \
    "REFRESH_PLAYWRIGHT=1 ./install.sh playwright"

  # mmdc — also pnpm -g rather than a GitHub release, but mermaid-cli tags each
  # npm version as a bare X.Y.Z release, so the default 's/^v//' normalisation
  # is a no-op and the compare works. Re-running the section upgrades in place,
  # so the refresh hint needs no REFRESH_ variable.
  _check_gh_release "mmdc" "mermaid-js/mermaid-cli" \
    "mmdc --version" \
    "./install.sh mermaid"

  # Copy/paste block FIRST — the whole point of the report is "what do I run?".
  printf "\n"
  if [[ ${#_CV_FIX[@]} -gt 0 ]]; then
    log "check-versions: ${#_CV_FIX[@]} tool(s) stale — run these to update:"
    printf "\n"
    printf "%s\n" "${_CV_FIX[@]}"
    printf "\n"
  else
    log "check-versions: all GitHub-release tools up to date ✅"
    printf "\n"
  fi

  # Then the full table (installed vs upstream, with per-tool status).
  log "GitHub-release tools (installed vs upstream latest)"
  printf "\n"
  printf "  %-12s  %-18s  %-18s  %s\n" "TOOL" "INSTALLED" "LATEST" "STATUS"
  printf "  %-12s  %-18s  %-18s  %s\n" "----" "---------" "------" "------"
  printf "%s\n" "${_CV_ROWS[@]}"

  printf "\n"
  log "Native 'what's outdated' commands for everything else:"
  log "  apt list --upgradable 2>/dev/null      # system packages"
  log "  sdk upgrade                            # SDKMAN (Java, Clojure, Leiningen)"
  log "  REFRESH_NODE=1 ./install.sh node      # Node: move to the newest LTS"
  log "  pnpm outdated -g                       # globally-installed pnpm packages"
  log "  gem outdated --user-install            # Ruby gems (incl. pdd)"
  log "  pipx upgrade-all                       # pipx-installed Python apps"
  log "  flatpak update                         # flatpak apps (-y to skip prompts)"
}

# --------------------------------------------------------------------------- #
# manifest: print a compact "what version of what" inventory of everything
# the dotfiles touches. Auto-runs at end of a full `./install.sh` pass (no
# args). Also runnable on its own: `./install.sh manifest`.
#
# Pure local — no network, no API calls — so it's fast and safe to invoke
# anywhere. Designed to be a single pasteable block to share for staleness
# audits ("does anything here look out of date?"). For real upstream
# comparison, run `./install.sh check-versions` separately.
#
# Output groups roughly mirror the SECTIONS map. Tools that aren't
# installed are shown as "(not installed)" rather than omitted, so the
# absence of an expected line is visible at a glance.
# --------------------------------------------------------------------------- #
install_manifest() {
  # _m: tool that exposes a binary on PATH. Args: label, binary, version-flag...
  # Captures both stdout AND stderr because some tools (looking at you,
  # zprint) print --version to stderr. Risk: a noisy warning could land
  # ahead of the version line, but --version invocations are rarely chatty.
  _m() {
    local label="$1" bin="$2"; shift 2
    if command -v "$bin" >/dev/null 2>&1; then
      local out
      out="$("$bin" "$@" 2>&1 </dev/null | head -1 | tr -s ' \t' ' ')"
      printf "  %-16s %s\n" "$label:" "${out:-(version unknown)}"
    else
      printf "  %-16s %s\n" "$label:" "(not installed)"
    fi
  }
  # _mp: tool tracked by dpkg. Args: label, apt-pkg-name.
  _mp() {
    local label="$1" pkg="$2" ver
    ver="$(dpkg-query -W -f '${Version}' "$pkg" 2>/dev/null)"
    if [[ -n "$ver" ]]; then
      printf "  %-16s %s\n" "$label:" "$ver"
    else
      printf "  %-16s %s\n" "$label:" "(not installed)"
    fi
  }
  # _mf: flatpak app. Args: label, app-id.
  _mf() {
    local label="$1" app="$2" ver
    if command -v flatpak >/dev/null 2>&1; then
      ver="$(flatpak info "$app" 2>/dev/null | awk -F': +' '/^[[:space:]]*Version:/ {print $2; exit}')"
    fi
    if [[ -n "${ver:-}" ]]; then
      printf "  %-16s %s\n" "$label:" "$ver"
    else
      printf "  %-16s %s\n" "$label:" "(not installed)"
    fi
  }

  echo
  echo "============================================================"
  echo "  MANIFEST — versions of everything in the dotfiles"
  echo "  Generated: $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo "  Host:      $(hostname) ($(lsb_release -ds 2>/dev/null || uname -sr))"
  echo "  Kernel:    $(uname -r)"
  echo "============================================================"

  echo
  echo "[ Toolchains ]"
  # Java via SDKMAN — `sdk current java` is awkward to invoke from a non-
  # interactive subshell (the sdk function is finicky under set -u, etc.),
  # so we just read the version directly from the symlink SDKMAN maintains.
  if [[ -L "$HOME/.sdkman/candidates/java/current" ]]; then
    local java_ver
    java_ver="$(basename "$(readlink "$HOME/.sdkman/candidates/java/current")")"
    printf "  %-16s %s\n" "java:" "${java_ver:-(unknown)}"
  else
    printf "  %-16s %s\n" "java:" "(not installed)"
  fi
  _m  "clojure"     clojure   --version
  _m  "leiningen"   lein      --version
  _m  "node"        node      --version
  _pnpm_env   # pnpm's bin dir isn't on install.sh's PATH by default
  _m  "pnpm"        pnpm      --version
  _m  "mise"        mise      --version
  # playwright is a pnpm -g package in $PNPM_HOME. The browser binaries are
  # tracked separately because they live in ~/.cache/ms-playwright.
  _m  "playwright"  playwright --version
  if [[ -d "$HOME/.cache/ms-playwright" ]]; then
    local pw_browsers
    pw_browsers="$(find "$HOME/.cache/ms-playwright" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | wc -l)"
    printf "  %-16s %s\n" "pw-browsers:" "$pw_browsers in ~/.cache/ms-playwright"
  else
    printf "  %-16s %s\n" "pw-browsers:" "(not downloaded)"
  fi
  # mmdc (mermaid CLI) is pnpm -g too. Its
  # headless Chrome is a separate download from playwright's, in
  # ~/.cache/puppeteer — track it so a broken render is diagnosable from here.
  _m  "mmdc"        mmdc      --version
  if [[ -d "$HOME/.cache/puppeteer" ]]; then
    local pptr_browsers
    pptr_browsers="$(find "$HOME/.cache/puppeteer" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | wc -l)"
    printf "  %-16s %s\n" "pptr-browsers:" "$pptr_browsers in ~/.cache/puppeteer"
  else
    printf "  %-16s %s\n" "pptr-browsers:" "(not downloaded)"
  fi
  _m  "babashka"    bb        --version
  _m  "ruby"        ruby      --version
  _m  "pdd"         pdd       --version
  _m  "python3"     python3   --version
  _m  "pip"         pip3      --version
  _m  "pipx"        pipx      --version
  # numpy on the SYSTEM python3 (apt, from the 'python' section) — distinct
  # from the (unpinned, pip-installed) numpy inside the ~/.venvs/datasci
  # workbench venv, which this manifest doesn't inventory.
  _mp "python3-numpy"     python3-numpy

  echo
  echo "[ CLI tools (GitHub releases / upstream binaries) ]"
  _m  "starship"    starship  --version
  _m  "btm"         btm       --version
  _m  "dust"        dust      --version
  _m  "broot"       broot     --version
  _m  "yt-dlp"      yt-dlp    --version
  _m  "typos"       typos     --version
  _m  "gitleaks"    gitleaks  version
  _m  "zprint"      zprint    --version
  _m  "zoxide"      zoxide    --version
  _m  "delta"       delta     --version
  _m  "glow"        glow      --version
  _m  "gum"         gum       --version
  _m  "codex"       codex     --version

  echo
  echo "[ Clojure tools ]"
  _m  "clj-kondo"   clj-kondo --version
  if [[ -f "$HOME/.clojure/tools/antq.edn" ]]; then
    printf "  %-16s %s\n" "antq:" "configured (~/.clojure/tools/antq.edn)"
  else
    printf "  %-16s %s\n" "antq:" "(not configured)"
  fi

  echo
  echo "[ Shell / editor (apt) ]"
  _mp "fzf"               fzf
  _mp "tmux"              tmux
  _mp "direnv"            direnv
  _mp "bat"               bat
  _mp "ripgrep"           ripgrep
  _mp "fd-find"           fd-find
  _mp "eza"               eza
  _mp "jq"                jq
  _mp "tldr"              tldr
  _mp "tree"              tree
  _mp "htop"              htop
  _mp "tig"               tig
  _mp "vim"               vim
  _mp "neovim"            neovim
  _mp "gh"                gh
  _mp "glab"              glab
  _mp "git-delta"         git-delta
  _mp "git"               git

  echo
  echo "[ Build / format / lint (apt) ]"
  _mp "build-essential"   build-essential
  _mp "shellcheck"        shellcheck
  _mp "shfmt"             shfmt
  _mp "pandoc"            pandoc
  _mp "sqlite3"           sqlite3
  _mp "ruby-full"         ruby-full
  _mp "ruby-dev"          ruby-dev
  _mp "libmagic-dev"      libmagic-dev

  echo
  echo "[ Media / utility (apt) ]"
  _mp "ffmpeg"            ffmpeg
  _mp "imagemagick"       imagemagick
  _mp "autorandr"         autorandr
  _mp "brightnessctl"     brightnessctl
  _mp "vlc"               vlc
  _mp "obs-studio"        obs-studio
  _mp "flameshot"         flameshot

  echo
  echo "[ GUI / desktop apps ]"
  _mp "chrome"            google-chrome-stable
  _mp "discord"           discord
  _mp "docker-ce"         docker-ce
  _mp "docker-ce-cli"     docker-ce-cli
  _mp "vscode (code)"     code
  _mp "zoom"              zoom
  _mp "keepassxc"         keepassxc
  _mp "dropbox"           dropbox
  _mp "copyq"             copyq
  _mp "ulauncher"         ulauncher
  _mp "espanso"           espanso
  _mp "steam-installer"   steam-installer
  _mp "apostrophe"        apostrophe
  # IntelliJ IDEA is installed as a tarball, not via apt. Check directory.
  if [[ -f "$HOME/.local/share/JetBrains/idea-community/bin/idea.sh" ]]; then
    local idea_ver
    idea_ver="$(cat "$HOME/.local/share/JetBrains/idea-community/build.txt" 2>/dev/null)"
    printf "  %-16s %s\n" "idea-community:" "${idea_ver:-installed (build.txt missing)}"
  else
    printf "  %-16s %s\n" "idea-community:" "(not installed)"
  fi

  echo
  echo "[ Flatpaks ]"
  _mf "spotify"           com.spotify.Client
  _mf "kooha"             io.github.seadve.Kooha
  _mf "anki"              net.ankiweb.Anki
  _mf "logseq"            com.logseq.Logseq
  _mf "slack"             com.slack.Slack
  _mf "dolphin"           org.DolphinEmu.dolphin-emu

  echo
  echo "[ ThinkPad / power ]"
  _mp "tlp"               tlp
  _mp "tlp-rdw"           tlp-rdw
  _mp "thinkfan"          thinkfan

  echo
  echo "[ Japanese IME ]"
  _mp "fcitx5"            fcitx5
  _mp "fcitx5-mozc"       fcitx5-mozc
  _mp "fonts-noto-cjk"    fonts-noto-cjk

  echo
  echo "[ Claude tooling ]"
  _m  "claude"            claude --version
  if [[ -d "$HOME/Documents/claude-config/.git" ]]; then
    local cc_commit
    cc_commit="$(git -C "$HOME/Documents/claude-config" log -1 --format='%h %cr' 2>/dev/null)"
    printf "  %-16s %s\n" "claude-config:" "${cc_commit:-clone present}"
  else
    printf "  %-16s %s\n" "claude-config:" "(not cloned)"
  fi
  if [[ -d "$HOME/.agents/skills/tdd" ]]; then
    printf "  %-16s %s\n" "pocock-skills:" "installed ($(find "$HOME/.agents/skills" -maxdepth 1 -mindepth 1 -type d | wc -l) skills)"
  else
    printf "  %-16s %s\n" "pocock-skills:" "(not installed)"
  fi

  echo
  echo "[ Dotfiles state ]"
  if [[ -d "$DOTFILES_DIR/.git" ]]; then
    local branch commit dirty
    branch="$(git -C "$DOTFILES_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    commit="$(git -C "$DOTFILES_DIR" log -1 --format='%h — %s (%cr)' 2>/dev/null)"
    dirty="$(git -C "$DOTFILES_DIR" status --porcelain 2>/dev/null | wc -l)"
    printf "  %-16s %s\n" "branch:" "$branch"
    printf "  %-16s %s\n" "commit:" "$commit"
    printf "  %-16s %s\n" "uncommitted:" "$dirty file(s)"
  fi

  echo
  echo "[ Notes ]"
  echo "  - Paste this whole block to Claude to audit staleness vs upstream."
  echo "  - For an actual upstream comparison: ./install.sh check-versions"
  echo "  - Refresh a stale tool: REFRESH_<TOOL>=1 ./install.sh <section>"
  echo
}

# --------------------------------------------------------------------------- #
# zoom: official .deb from zoom.us
# --------------------------------------------------------------------------- #
install_zoom() {
  if dpkg -s zoom 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "zoom: already installed"
    return
  fi
  log "zoom: downloading latest .deb from zoom.us"
  local tmp
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/zoom.deb" "https://zoom.us/client/latest/zoom_amd64.deb"
  sudo apt-get install -y "$tmp/zoom.deb"
  rm -rf "$tmp"
}

# --------------------------------------------------------------------------- #
# productivity: CopyQ (clipboard history), Ulauncher (Spotlight-style launcher),
# Espanso (text expander).
#   - CopyQ:    apt
#   - Ulauncher: NOT in noble's apt repos — installed from the upstream
#               `_all.deb` published on the Ulauncher GitHub releases.
#   - Espanso:  apt has an older 0.x; current is 2.x with a different runtime
#               model, so we pull the upstream .deb.
#
# CopyQ and Ulauncher are installed in SEPARATE apt-get calls. If we batched
# them, a missing package would abort the whole batch — leaving CopyQ also
# uninstalled (which is what happened the first time this was deployed).
# --------------------------------------------------------------------------- #
install_productivity() {
  if dpkg -s copyq 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "productivity: copyq already installed"
  else
    log "productivity: installing CopyQ via apt"
    sudo apt-get install -y copyq
  fi

  if dpkg -s ulauncher 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "productivity: ulauncher already installed"
  elif ! have jq; then
    log "productivity: jq missing — run './install.sh apt' first to install Ulauncher"
  else
    log "productivity: resolving latest Ulauncher .deb from GitHub releases"
    local uurl
    uurl="$(curl -fsSL https://api.github.com/repos/Ulauncher/Ulauncher/releases/latest \
           | jq -r '.assets[] | select(.name | endswith("_all.deb")) | .browser_download_url' | head -1)"
    if [[ -z "$uurl" || "$uurl" == "null" ]]; then
      log "productivity: could not resolve Ulauncher .deb URL; manual install at"
      log "  https://github.com/Ulauncher/Ulauncher/releases"
    else
      log "productivity: downloading Ulauncher from $uurl"
      local tmp; tmp="$(mktemp -d)"
      curl -fL -o "$tmp/ulauncher.deb" "$uurl"
      sudo apt-get install -y "$tmp/ulauncher.deb"
      rm -rf "$tmp"
    fi
  fi

  if dpkg -s espanso 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "productivity: espanso already installed"
  else
    log "productivity: installing espanso 2.x (.deb from github releases)"
    local tmp
    tmp="$(mktemp -d)"
    curl -fL -o "$tmp/espanso.deb" \
      "https://github.com/espanso/espanso/releases/latest/download/espanso-debian-x11-amd64.deb"
    sudo apt-get install -y "$tmp/espanso.deb"
    rm -rf "$tmp"
  fi

  log "productivity: post-install steps (per-machine, manual):"
  log "  1. CopyQ — open Settings > Shortcuts; bind 'Show/hide main window' (e.g. Ctrl+Shift+V)."
  log "  2. Ulauncher — open Preferences; set hotkey (default suggestion: Ctrl+Space)."
  log "  3. Espanso — run 'espanso service register' (one-time autostart) then 'espanso start'."
}

# --------------------------------------------------------------------------- #
# media-extra: Spotify (music streaming).
#
# Kooha (screen recorder) is DISABLED — it cannot record on Linux Mint.
# Kooha records exclusively through the `org.freedesktop.portal.ScreenCast`
# xdg-desktop-portal interface, which does not exist in a Cinnamon session:
#   - x-cinnamon-portals.conf selects only the `xapp` and `gtk` backends;
#   - neither backend implements org.freedesktop.impl.portal.ScreenCast
#     (xapp provides Screenshot — stills only — but not ScreenCast);
#   - the backends that do implement it (-gnome, -kde, -wlr) delegate to
#     Mutter / KWin / wlroots, and muffin exposes no ScreenCast D-Bus API.
# Result: launching a recording fails with
#   "No such interface org.freedesktop.portal.ScreenCast".
# This is architectural, not a missing package — re-enable only if Cinnamon
# ships a ScreenCast portal backend (or on a GNOME/KDE machine).
# Use Peek instead (see install_utils); it captures X11 directly.
# --------------------------------------------------------------------------- #
install_media_extra() {
  ensure_flatpak
  install_flatpak_app com.spotify.Client      Spotify
  # install_flatpak_app io.github.seadve.Kooha  Kooha  # see note above
}

# --------------------------------------------------------------------------- #
# anki: spaced-repetition flashcards. Installed via Flathub for the current
# Qt6 build (apt's anki is older and Qt5).
# --------------------------------------------------------------------------- #
install_anki() {
  ensure_flatpak
  install_flatpak_app net.ankiweb.Anki Anki
}

# --------------------------------------------------------------------------- #
# dolphin: Dolphin (GameCube/Wii emulator) via Flathub. OPT-IN — NOT in
# DEFAULT_ORDER; installed only on an explicit './install.sh dolphin'.
#
# Why it exists: reading Project M's engine-hardcoded globals (e.g. the smash
# charge-frame cap) means running a real PM build and inspecting its RAM —
# see pycats #638/#639. Dolphin >= 5.0-15407 has Riivolution BUILT IN, so
# there is no separate "riivolution" package and no ISO patching: point
# Riivolution at the PM 3.6 file set + a clean, self-dumped NTSC-U Brawl ISO
# and it patches at load. Dolphin's Memory viewer (View menu) / RAM Watch then
# reads the globals. Flathub ships a current build, well past the 5.0-15407
# Riivolution threshold.
#
# Version-checked/updated: REFRESH_DOLPHIN=1 ./install.sh dolphin runs
# 'flatpak update' for it; a plain re-run is idempotent and reports the
# installed version. 'verify' lists it under [ Flatpaks ].
#
# NOTE (flatpak sandbox): the sandboxed build may need filesystem access to
# your ISO / SD-card dir — grant via Flatseal, or:
#   flatpak override --user --filesystem=host org.DolphinEmu.dolphin-emu
# --------------------------------------------------------------------------- #
install_dolphin() {
  ensure_flatpak
  local app="org.DolphinEmu.dolphin-emu"

  if flatpak list --app --columns=application 2>/dev/null | grep -qx "$app"; then
    if [[ "${REFRESH_DOLPHIN:-0}" == "1" ]]; then
      log "dolphin: updating $app"
      flatpak update --user -y "$app" 2>/dev/null \
        || sudo flatpak update -y "$app" 2>/dev/null \
        || log "dolphin: update reported non-zero"
    else
      log "dolphin: already installed — set REFRESH_DOLPHIN=1 to update"
    fi
  else
    # Repo convention is a system flatpak (install_flatpak_app), but that needs
    # root; on a machine without passwordless sudo, fall back to a per-user
    # install so the section still completes unattended. Dolphin is a personal
    # app, so --user is fine.
    log "dolphin: installing $app (system scope; falls back to --user without sudo)"
    if ! sudo -n flatpak install -y flathub "$app" 2>/dev/null; then
      log "dolphin: no passwordless sudo — installing per-user (--user)"
      flatpak remote-add --user --if-not-exists flathub \
        https://flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
      flatpak install --user -y flathub "$app" \
        || log "dolphin: per-user install failed — re-run where you can sudo, or check flatpak --user network access"
    fi
  fi

  # Report on actual presence, not on the install command's exit — a failed
  # sudo must not print "installed".
  if flatpak list --app --columns=application 2>/dev/null | grep -qx "$app"; then
    local ver
    ver="$(flatpak info "$app" 2>/dev/null | awk -F': *' '/^ *Version:/{print $2; exit}')"
    log "dolphin: present${ver:+ (version $ver)}"
    log "dolphin: Riivolution is built in (Game list → right-click → 'Start with Riivolution Patches…') — no separate install."
    log "dolphin: for PM globals — load PM 3.6 over a clean NTSC-U Brawl ISO, then read via View → Memory / RAM Watch. See pycats #638/#639."
  else
    log "dolphin: NOT installed yet — see the message above."
  fi
}

# --------------------------------------------------------------------------- #
# claude-desktop: Anthropic publishes Claude Desktop officially for macOS and
# Windows only. The Linux .deb is community-packaged at
# https://github.com/aaddrick/claude-desktop-debian — that project tracks
# upstream releases and ships ready-to-install .debs. We pull the latest
# amd64 .deb from there via the GitHub API.
#
# OPT-IN: not in DEFAULT_ORDER. Run explicitly: ./install.sh claude-desktop
# --------------------------------------------------------------------------- #
install_claude_desktop() {
  if dpkg -s claude-desktop 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "claude-desktop: already installed"
    return
  fi

  if ! have jq; then
    log "claude-desktop: jq missing — run ./install.sh apt first"
    return 1
  fi

  log "claude-desktop: resolving latest .deb URL from aaddrick/claude-desktop-debian"
  local url
  url="$(curl -fsSL https://api.github.com/repos/aaddrick/claude-desktop-debian/releases/latest \
        | jq -r '.assets[] | select(.name | endswith("_amd64.deb")) | .browser_download_url')"

  if [[ -z "$url" || "$url" == "null" ]]; then
    log "claude-desktop: no amd64 .deb in latest release; install manually from"
    log "  https://github.com/aaddrick/claude-desktop-debian/releases"
    return 1
  fi

  log "claude-desktop: downloading $url (~125MB)"
  local tmp
  tmp="$(mktemp -d)"
  curl -fL -o "$tmp/claude-desktop.deb" "$url"
  sudo apt-get install -y "$tmp/claude-desktop.deb"
  rm -rf "$tmp"

  log "claude-desktop: installed. Launch 'Claude' from the application menu."
  log "  Sign in with your Anthropic account; subscription state lives in the app."
}

# --------------------------------------------------------------------------- #
# japanese: full Japanese language support — fonts, ja_JP.UTF-8 locale, and
# the fcitx5 + mozc IME stack (the modern default for typing Japanese on
# Linux). Mozc is the open-source variant of Google Japanese Input.
#
#   fonts:    fonts-noto-cjk + fonts-noto-cjk-extra (Noto CJK Sans + Serif,
#             plus CJK extension B for rarer kanji).
#   locale:   uncomments ja_JP.UTF-8 in /etc/locale.gen and runs locale-gen.
#             Your shell language stays English unless you `export LANG=
#             ja_JP.UTF-8` — the locale just needs to exist so Japanese-aware
#             apps can use it.
#   IME:     fcitx5 + fcitx5-mozc + GTK3/GTK4/Qt5/Qt6 frontends + fcitx5-
#             config-qt (the configtool GUI). `im-config -n fcitx5` writes
#             ~/.xinputrc to register fcitx5 as the user's default IM, picked
#             up by the X session on next login.
#
# POST-INSTALL — mostly automated; the script prints a STATE-AWARE CHECKLIST
# at the end of the run showing exactly what's done and the exact command/
# click sequence for anything still pending. Re-run './install.sh japanese'
# any time to re-print the checklist with refreshed status.
#
# Items the script handles for you:
#   - Noto CJK fonts, ja_JP.UTF-8 locale, fcitx5 + mozc + frontends, im-config
#   - Pre-seeds ~/.config/fcitx5/profile so Mozc is enabled on first login
#     (only if no profile exists yet — never clobbers your customizations).
#
# Items that REQUIRE you (printed in the checklist if not yet done):
#   - Log out and back in (or reboot) so fcitx5 starts and IM env vars
#     export into your session. The checklist detects this automatically.
#   - If a fcitx5 profile already existed before this script ran (e.g. you
#     opened configtool first), add Mozc by hand: fcitx5-configtool → uncheck
#     "Only Show Current Language" → add Mozc → Apply.
#   - Rebind the trigger key away from Ctrl+Space (Ulauncher conflict): in
#     fcitx5-configtool → Global Options → "Trigger Input Method".
# --------------------------------------------------------------------------- #

# Helpers used by _japanese_status_report. Top-level so they don't rely on
# bash's nested-function quirks. Colors mirror verify_install's palette.
_jp_step_ok()   { printf "  ${JP_C_OK}[✓]${JP_C_RST} %s\n" "$1"; }
_jp_step_todo() {
  printf "  ${JP_C_TODO}[ ]${JP_C_RST} %s\n      ${JP_C_DIM}↳${JP_C_RST} %s\n" "$1" "$2"
  JP_TODO_COUNT=$((JP_TODO_COUNT+1))
}

# Print a state-aware checklist of every Japanese-input setup step. Each
# line is either [✓] (done) or [ ] (todo, with the exact next action). Safe
# to call any time — pure inspection, no side effects.
_japanese_status_report() {
  JP_C_OK=""; JP_C_TODO=""; JP_C_HDR=""; JP_C_DIM=""; JP_C_RST=""
  if [[ -t 1 ]]; then
    JP_C_OK=$'\033[0;32m'; JP_C_TODO=$'\033[1;33m'
    JP_C_HDR=$'\033[1;36m'; JP_C_DIM=$'\033[2m'; JP_C_RST=$'\033[0m'
  fi
  JP_TODO_COUNT=0

  printf "\n${JP_C_HDR}=== Japanese input — setup checklist ===${JP_C_RST}\n"

  # 1. Packages
  local missing_pkgs=() p
  for p in fonts-noto-cjk fonts-noto-cjk-extra \
           fcitx5 fcitx5-mozc fcitx5-config-qt \
           fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
           fcitx5-frontend-qt5 fcitx5-frontend-qt6 im-config; do
    dpkg -s "$p" 2>/dev/null | grep -q '^Status: install ok installed' \
      || missing_pkgs+=("$p")
  done
  if [[ ${#missing_pkgs[@]} -eq 0 ]]; then
    _jp_step_ok "All apt packages installed (Noto CJK fonts, fcitx5, mozc, frontends, im-config)"
  else
    _jp_step_todo "Missing apt packages: ${missing_pkgs[*]}" \
      "Run:  sudo apt-get install -y ${missing_pkgs[*]}"
  fi

  # 2. ja_JP.UTF-8 locale
  if locale -a 2>/dev/null | grep -qi 'ja_jp.utf'; then
    _jp_step_ok "ja_JP.UTF-8 locale generated"
  else
    _jp_step_todo "ja_JP.UTF-8 locale NOT generated" \
      "Run:  sudo sed -i -E 's/^[[:space:]]*#[[:space:]]*(ja_JP\\.UTF-8 UTF-8)/\\1/' /etc/locale.gen && sudo locale-gen"
  fi

  # 3. fcitx5 registered as user's default IM
  if [[ -f "$HOME/.xinputrc" ]] && grep -q 'run_im fcitx5' "$HOME/.xinputrc"; then
    _jp_step_ok "fcitx5 registered as default IM (~/.xinputrc)"
  else
    _jp_step_todo "fcitx5 NOT registered as default IM" \
      "Run:  im-config -n fcitx5    (then log out and back in)"
  fi

  # 4. Mozc enabled in fcitx5 profile
  local profile="$HOME/.config/fcitx5/profile"
  if [[ -f "$profile" ]] && grep -q '^Name=mozc' "$profile"; then
    _jp_step_ok "Mozc is enabled in fcitx5 profile"
  else
    _jp_step_todo "Mozc is NOT yet enabled in fcitx5" \
      "Run:  fcitx5-configtool  →  uncheck 'Only Show Current Language' (bottom-left)  →  pick 'Mozc' in the right panel  →  click '<' to add  →  Apply"
  fi

  # 5. Re-login detection — two signals: env var + running daemon
  local logged_in=1
  [[ "${GTK_IM_MODULE:-}" == "fcitx" ]] || logged_in=0
  pgrep -x fcitx5 >/dev/null 2>&1        || logged_in=0
  if [[ $logged_in -eq 1 ]]; then
    _jp_step_ok "fcitx5 daemon is running and IM env vars are exported in this session"
  else
    _jp_step_todo "Session has NOT picked up fcitx5 yet (daemon not running and/or \$GTK_IM_MODULE unset)" \
      "LOG OUT and log back in (or reboot). Verify with:  echo \$GTK_IM_MODULE   (should print 'fcitx')"
  fi

  # 6. Trigger-key conflict warning (only when Ulauncher is present)
  if dpkg -s ulauncher 2>/dev/null | grep -q '^Status: install ok installed'; then
    _jp_step_todo "Trigger key — Ulauncher is installed and its default Ctrl+Space CONFLICTS with fcitx5's default" \
      "In fcitx5-configtool → 'Global Options' → 'Trigger Input Method'. Set to Super+Space or Zenkaku_Hankaku (or change Ulauncher's hotkey instead)."
  fi

  echo
  if [[ $JP_TODO_COUNT -eq 0 ]]; then
    printf "  ${JP_C_OK}Japanese input is fully set up.${JP_C_RST}  Open any text field, press your trigger key, type 'nihongo' → 「にほんご」.\n"
  else
    printf "  ${JP_C_TODO}Japanese setup has $JP_TODO_COUNT pending step(s) above.${JP_C_RST}  Complete the [ ] item(s), then re-run:  ./install.sh japanese\n"
  fi
  printf "\n  ${JP_C_HDR}Mozc cheat sheet:${JP_C_RST}  Space = convert/next candidate  •  Enter = commit  •  F6 hiragana  •  F7 katakana  •  Esc = cancel\n\n"
}

install_japanese() {
  log "japanese: installing Noto CJK fonts"
  sudo apt-get install -y fonts-noto-cjk fonts-noto-cjk-extra

  # Locale — uncomment ja_JP.UTF-8 in /etc/locale.gen, then run locale-gen
  if locale -a 2>/dev/null | grep -qi 'ja_jp.utf'; then
    log "japanese: ja_JP.UTF-8 locale already generated"
  else
    log "japanese: enabling ja_JP.UTF-8 in /etc/locale.gen and regenerating"
    sudo sed -i -E 's/^[[:space:]]*#[[:space:]]*(ja_JP\.UTF-8 UTF-8)/\1/' /etc/locale.gen
    sudo locale-gen
  fi

  # IME stack
  log "japanese: installing fcitx5 + mozc + GTK/Qt frontends"
  sudo apt-get install -y \
    fcitx5 fcitx5-mozc fcitx5-config-qt \
    fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
    fcitx5-frontend-qt5 fcitx5-frontend-qt6 \
    im-config

  # Register fcitx5 as the user's default input method (writes ~/.xinputrc)
  if [[ -f "$HOME/.xinputrc" ]] && grep -q 'run_im fcitx5' "$HOME/.xinputrc"; then
    log "japanese: fcitx5 already registered as default IM"
  else
    log "japanese: setting fcitx5 as default IM (im-config -n fcitx5)"
    im-config -n fcitx5
  fi

  # Pre-seed the fcitx5 profile so Mozc is active the first time fcitx5
  # starts — saves a click in fcitx5-configtool on a clean machine. We only
  # write this if NO profile exists, so an existing user-curated profile is
  # never overwritten (the checklist will instead instruct you to add Mozc
  # via configtool in that case).
  local fcitx_profile="$HOME/.config/fcitx5/profile"
  if [[ -e "$fcitx_profile" ]]; then
    log "japanese: fcitx5 profile already exists — not overwriting (use configtool to add Mozc if missing)"
  elif ! dpkg -s fcitx5-mozc 2>/dev/null | grep -q '^Status: install ok installed'; then
    log "japanese: skipping profile pre-seed (fcitx5-mozc not installed)"
  else
    log "japanese: pre-seeding fcitx5 profile with Keyboard-US + Mozc"
    mkdir -p "$(dirname "$fcitx_profile")"
    cat > "$fcitx_profile" <<'PROFILE'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=keyboard-us

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=mozc
Layout=

[GroupOrder]
0=Default
PROFILE
  fi

  # State-aware checklist — single source of truth for what's done and what
  # still needs you. Re-running this section re-prints with refreshed marks.
  _japanese_status_report
}

# --------------------------------------------------------------------------- #
# like-to-try-later: shortlisted tools you may want one day. Kept commented
# out so re-runs don't drag them in. To enable an item:
#   1. Uncomment the body of install_try_later() (whole block, or just the
#      pieces you want).
#   2. Add [try-later]=install_try_later to the SECTIONS map below.
#   3. Optionally add 'try-later' to DEFAULT_ORDER, or run on-demand:
#      ./install.sh try-later
# See guide.md for what each tool does and why you might want it.
# --------------------------------------------------------------------------- #
#
# install_try_later() {
#   # --- TUIs from jesseduffield (single-binary .deb releases on GitHub) ---
#   # lazygit:    https://github.com/jesseduffield/lazygit
#   # lazydocker: https://github.com/jesseduffield/lazydocker
#   #   Both publish versioned tarballs; install_ide is a template for how to
#   #   fetch a "latest" GitHub release URL + extract a single binary.
#
#   # --- apt one-liners ---
#   # Dev tools, media editors, backup/sync, PDF reader, office suite, plus
#   # a wide bench of CLI utilities. Group as you uncomment — most users only
#   # want a subset.
#   sudo apt-get install -y just httpie gimp inkscape audacity handbrake \
#                            rclone okular syncthing libreoffice \
#                            duf yazi powertop scrcpy podman \
#                            tesseract-ocr tesseract-ocr-eng \
#                            dog bandwhich fastfetch \
#                            xclip xsel moreutils
#
#   # syncthing user systemd service (uncomment if you enabled syncthing above):
#   #   systemctl --user enable --now syncthing.service
#
#   # --- vhs (Charm apt repo, same one cli-tools sets up for glow/gum) ---
#   # Terminal-demo recorder (writes .tape scripts that render as MP4/GIF).
#   #   sudo apt-get install -y vhs
#
#   # --- ActivityWatch (.deb from upstream GitHub releases) ---
#   # Local auto-tracker — logs which window is focused. No cloud.
#   #   url="$(curl -fsSL https://api.github.com/repos/ActivityWatch/activitywatch/releases/latest \
#   #         | jq -r '.assets[] | select(.name | endswith("-linux-x86_64.deb")) | .browser_download_url')"
#   #   tmp="$(mktemp -d)"
#   #   curl -fL -o "$tmp/aw.deb" "$url"
#   #   sudo apt-get install -y "$tmp/aw.deb"
#   #   rm -rf "$tmp"
#
#   # --- backup GUIs (flatpak) ---
#   # Vorta is a Borg frontend; Pika is the GNOME-native Borg frontend.
#   # Pick one — both wrap the same engine.
#   #   ensure_flatpak
#   #   install_flatpak_app org.borgbackup.vorta  Vorta
#   #   install_flatpak_app org.gnome.World.PikaBackup  "Pika Backup"
#
#   # --- ProtonVPN (official deb) ---
#   # Anchor the apt source, then install protonvpn-app. The bootstrap deb
#   # is published on Proton's CDN — bump the version below as needed.
#   #   tmp="$(mktemp -d)"
#   #   curl -fL -o "$tmp/protonvpn.deb" \
#   #     https://repo.protonvpn.com/debian/dists/stable/main/binary-all/protonvpn-stable-release_1.0.8_all.deb
#   #   sudo apt-get install -y "$tmp/protonvpn.deb"
#   #   sudo apt-get update -qq
#   #   sudo apt-get install -y proton-vpn-gnome-desktop
#   #   rm -rf "$tmp"
#
#   # --- draw.io desktop (.deb from github.com/jgraph/drawio-desktop) ---
#   #   url="$(curl -fsSL https://api.github.com/repos/jgraph/drawio-desktop/releases/latest \
#   #         | jq -r '.assets[] | select(.name | endswith("amd64.deb")) | .browser_download_url')"
#   #   tmp="$(mktemp -d)"
#   #   curl -fL -o "$tmp/drawio.deb" "$url"
#   #   sudo apt-get install -y "$tmp/drawio.deb"
#   #   rm -rf "$tmp"
#
#   # --- Ollama (local LLM runtime) ---
#   # Adds a systemd service + the `ollama` CLI. Pull a model after install,
#   # e.g. `ollama pull llama3.2:3b`.
#   #   curl -fsSL https://ollama.com/install.sh | sh
#
#   log "try-later: done. See guide.md for per-tool usage tips."
# }

# --------------------------------------------------------------------------- #
# verify: report install state across all sections. Runs automatically at the
# end of every install.sh invocation, and also as an explicit section:
#   ./install.sh verify
#
# Output: per-item ✓ (present), ✗ (missing), ⚠ (warning / action needed).
# On any ✗, prints the exact `./install.sh <section…>` line to re-run.
# Always returns 0 so it doesn't mask a successful install.
# --------------------------------------------------------------------------- #

# Helpers used by verify_install. Defined at file scope for clarity.
_v_ok()   { printf "  ${V_OK}✓${V_RST} %-9s %s\n" "$1" "$2"; }
_v_bad()  { printf "  ${V_BAD}✗${V_RST} %-9s %s\n" "$1" "$2"; V_MISSING+=("$1"); }
_v_warn() { printf "  ${V_WRN}⚠${V_RST} %-9s %s\n" "$1" "$2"; V_WARN_COUNT=$((V_WARN_COUNT+1)); }

_v_pkg()  {
  local section="$1" pkg="$2"
  if dpkg -s "$pkg" 2>/dev/null | grep -q '^Status: install ok installed'; then
    _v_ok "$section" "$pkg (apt)"
  else
    _v_bad "$section" "$pkg (apt) missing"
  fi
}
_v_bin()  {
  local section="$1" bin="$2"
  if have "$bin"; then
    _v_ok "$section" "$bin (PATH)"
  else
    _v_bad "$section" "$bin not on PATH"
  fi
}
_v_file() {
  local section="$1" path="$2"
  if [[ -e "$path" ]]; then
    _v_ok "$section" "$path"
  else
    _v_bad "$section" "$path missing"
  fi
}
_v_flat() {
  local section="$1" app="$2"
  if have flatpak && flatpak list --app --columns=application 2>/dev/null | grep -qx "$app"; then
    _v_ok "$section" "$app (flatpak)"
  else
    _v_bad "$section" "$app (flatpak) missing"
  fi
}

verify_install() {
  log "verify: checking install state across all sections"

  # Colors if stdout is a tty; empty otherwise (clean logs when piped).
  V_OK=""; V_BAD=""; V_WRN=""; V_RST=""
  if [[ -t 1 ]]; then
    V_OK=$'\033[0;32m'; V_BAD=$'\033[0;31m'; V_WRN=$'\033[0;33m'; V_RST=$'\033[0m'
  fi

  V_MISSING=()
  V_WARN_COUNT=0

  # apt core packages (gh now installed from upstream cli.github.com — see
  # the 'gh' section's verify block below)
  local p
  for p in git vim neovim tmux ripgrep fzf jq tldr htop tree direnv eza sqlite3 \
           pandoc shellcheck shfmt ffmpeg imagemagick tig \
           autorandr brightnessctl; do
    _v_pkg apt "$p"
  done

  # gh (upstream apt repo from cli.github.com — see install_gh)
  if [[ -f /etc/apt/sources.list.d/github-cli.list ]]; then
    _v_ok gh "cli.github.com apt repo configured"
  else
    _v_bad gh "cli.github.com apt repo NOT configured — run './install.sh gh'"
  fi
  _v_pkg gh gh

  # desktop
  _v_pkg desktop dropbox
  _v_pkg desktop keepassxc

  # SDKMAN + Java + Leiningen
  _v_file sdkman "$HOME/.sdkman/bin/sdkman-init.sh"
  _v_file sdkman "$HOME/.sdkman/candidates/java/current/bin/java"
  _v_file sdkman "$HOME/.sdkman/candidates/leiningen/current/bin/lein"

  # Clojure CLI + babashka
  _v_bin clojure clojure
  _v_bin babashka bb

  # pnpm, and the Node it installs
  _v_file pnpm "$PNPM_HOME/bin/pnpm"
  _v_file node "$PNPM_HOME/bin/node"
  local _t
  for _t in npm npx corepack; do
    if [[ "$(readlink "$HOME/.local/bin/$_t" 2>/dev/null)" == "$DOTFILES_DIR/bin/blocked-node-tool" ]]; then
      _v_ok node "$_t is blocked (~/.local/bin/$_t)"
    else
      _v_bad node "$_t is not blocked — run './install.sh node'"
    fi
  done
  _v_bin mise mise

  # Sova
  _v_file sova "$HOME/.local/bin/sova"

  # starship
  _v_bin starship starship

  # fonts
  if ls "$HOME/.local/share/fonts"/*NerdFont*.ttf >/dev/null 2>&1; then
    _v_ok fonts "Nerd Font(s) in ~/.local/share/fonts/"
  else
    _v_bad fonts "no Nerd Fonts in ~/.local/share/fonts/"
  fi

  # symlinks
  _v_file symlinks "$HOME/.bashrc.local"
  _v_file symlinks "$HOME/.inputrc"
  _v_file symlinks "$HOME/.config/starship.toml"

  # git
  if [[ -f "$HOME/.gitconfig" ]] && grep -qF 'path = ~/dotfiles/git/gitconfig' "$HOME/.gitconfig"; then
    _v_ok git "~/.gitconfig includes dotfiles config"
  else
    _v_bad git "~/.gitconfig missing dotfiles include"
  fi
  if have gh && gh auth status >/dev/null 2>&1; then
    _v_ok git "gh authenticated"
  else
    _v_warn git "gh NOT authenticated (run 'gh auth login')"
  fi

  # claude-skills
  _v_file claude-skills "$HOME/Documents/claude-config/.git/config"
  if [[ -L "$HOME/.claude/skills/clojure" ]]; then
    _v_ok claude-skills "~/.claude/skills/clojure symlinked (personal+shared)"
  else
    _v_bad claude-skills "~/.claude/skills/clojure not symlinked — run 'claude-skills'"
  fi
  # [[ -d ]] follows symlinks, so this accepts both layouts: a real dir under
  # ~/.claude/skills/tdd (older Pocock installer) or a symlink into
  # ~/.agents/skills/tdd (newer installer). SKILL.md presence confirms the
  # target is a real skill payload, not a dangling link.
  if [[ -d "$HOME/.claude/skills/tdd" && -f "$HOME/.claude/skills/tdd/SKILL.md" ]]; then
    _v_ok claude-skills "~/.claude/skills/tdd present (Matt Pocock)"
  else
    _v_warn claude-skills "Pocock's 'tdd' skill not detected — run 'claude-skills' (needs pnpm)"
  fi

  # pdd (Yegor's Puzzle-Driven Development CLI — Ruby gem)
  if have ruby; then
    _v_ok pdd "ruby present ($(ruby --version 2>/dev/null | head -1))"
  else
    _v_bad pdd "ruby not installed — run 'pdd'"
  fi
  if have pdd; then
    _v_ok pdd "pdd CLI on PATH ($(command -v pdd))"
  else
    _v_warn pdd "pdd not on PATH — run 'pdd' (or open a new shell after install)"
  fi

  # python (venv/pip/pipx — the apt-split stdlib tooling)
  # NB: we check the apt package, NOT `python3 -c 'import venv, ensurepip'`.
  # Both modules are pure-Python stdlib shipped with the base python3 package,
  # so they import fine even when python3-venv is missing — the real payload
  # python3-venv adds is the pip wheels (its python3-pip-whl dependency) that
  # `python3 -m venv` needs. So dpkg is the accurate signal here.
  _v_pkg python python3-venv
  _v_pkg python python3-pip
  _v_pkg python pipx

  # datascience (opt-in): shared workbench venv + jupyter on PATH.
  # Only report if the venv exists — absence isn't a failure for machines
  # that never opted in.
  if [[ -d "$HOME/.venvs/datasci" ]]; then
    if "$HOME/.venvs/datasci/bin/python" -c 'import pandas, numpy, matplotlib' 2>/dev/null; then
      _v_ok datascience "~/.venvs/datasci (pandas/numpy/matplotlib)"
    else
      _v_bad datascience "~/.venvs/datasci venv broken — re-run ./install.sh datascience"
    fi
    _v_bin datascience jupyter
  fi

  # piper (opt-in): offline neural TTS venv + voice + readaloud. Only report if
  # the venv exists — absence isn't a failure for machines that never opted in.
  if [[ -d "$HOME/.venvs/piper" ]]; then
    if "$HOME/.venvs/piper/bin/python" -c 'import piper' 2>/dev/null; then
      _v_ok piper "~/.venvs/piper (piper-tts)"
    else
      _v_bad piper "~/.venvs/piper venv broken — re-run ./install.sh piper"
    fi
    if [[ -f "$HOME/.local/share/piper/voices/en_US-lessac-medium.onnx" ]]; then
      _v_ok piper "voice en_US-lessac-medium present"
    else
      _v_warn piper "no voice model — re-run ./install.sh piper"
    fi
    _v_bin piper readaloud
  fi

  # tailscale (opt-in): upstream apt repo + tailscaled service. Only report if
  # the repo was ever configured — absence isn't a failure on machines that
  # never opted into the tailnet.
  if [[ -f /etc/apt/sources.list.d/tailscale.list ]]; then
    _v_pkg tailscale tailscale
    if systemctl is-active --quiet tailscaled 2>/dev/null; then
      _v_ok tailscale "tailscaled service active"
    else
      _v_warn tailscale "tailscaled not active — run 'sudo tailscale up' to authenticate"
    fi
  fi

  # For Working with Tydyn — the two apt packages added to install_apt's list.
  # sshfs is a hard ✗ when missing (nothing else provides it). openssh-server
  # is checked in two parts: the package, then ssh.service. An inactive service
  # is a ⚠, not a ✗ — this laptop deliberately runs without a listening sshd
  # much of the time, and `tailscale up --ssh` is the alternative that needs no
  # open port at all.
  # The section label stays 'apt' on purpose: _v_bad feeds V_MISSING, which the
  # end-of-run banner turns into a literal './install.sh <section>' command, and
  # 'tydyn' is not a dispatchable section — these two ship in install_apt.
  _v_pkg apt sshfs
  _v_pkg apt openssh-server
  if systemctl is-active --quiet ssh 2>/dev/null; then
    _v_ok apt "ssh.service active (listening for inbound SSH)"
  elif dpkg -s openssh-server 2>/dev/null | grep -q '^Status: install ok installed'; then
    _v_warn apt "openssh-server installed but ssh.service inactive — 'sudo systemctl enable --now ssh', or use 'tailscale up --ssh'"
  fi

  # browsers / chat / docker / vscode / ide / gaming / notes / utils
  _v_bin browsers google-chrome-stable

  _v_bin chat discord
  _v_flat chat com.slack.Slack

  _v_bin docker docker
  if id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
    _v_ok docker "$USER in docker group"
  else
    _v_warn docker "$USER NOT in docker group (log out/in to apply)"
  fi

  # postgres (opt-in, dockerized on-demand — the 'pgdev' container is normally
  # STOPPED, so we check that it EXISTS, not that it's running).
  if have psql && docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx pgdev; then
    _v_ok postgres "psql client + 'pgdev' container present (up with 'pgdev up')"
  elif have psql; then
    _v_warn postgres "psql installed but no 'pgdev' container — run './install.sh postgres'"
  else
    _v_bad postgres "psql/'pgdev' absent — run './install.sh postgres' (needs docker)"
  fi

  _v_bin vscode code

  _v_file ide "$HOME/.local/share/JetBrains/idea-community/bin/idea.sh"
  _v_file ide "$HOME/.local/share/applications/idea-community.desktop"

  _v_pkg gaming steam-installer
  _v_pkg notes apostrophe
  _v_pkg notes marktext
  for p in vlc obs-studio flameshot; do
    _v_pkg utils "$p"
  done

  # thinkpad
  _v_pkg thinkpad tlp
  _v_pkg thinkpad tlp-rdw
  _v_pkg thinkpad thinkfan
  if systemctl is-active tlp.service >/dev/null 2>&1; then
    _v_ok thinkpad "tlp.service active"
  else
    _v_warn thinkpad "tlp.service NOT active (run 'sudo systemctl enable --now tlp.service')"
  fi
  # thinkfan service is intentionally NOT auto-enabled — surface as info only
  if systemctl is-enabled thinkfan.service >/dev/null 2>&1; then
    _v_ok thinkpad "thinkfan.service enabled (custom config in /etc/thinkfan.conf)"
  else
    _v_warn thinkpad "thinkfan.service NOT enabled (expected until you edit /etc/thinkfan.conf)"
  fi

  # cli-tools
  _v_bin cli-tools zoxide
  _v_pkg cli-tools git-delta
  _v_bin cli-tools btm
  _v_bin cli-tools dust
  _v_bin cli-tools broot
  _v_bin cli-tools glow
  _v_bin cli-tools gum
  # yt-dlp: must resolve from ~/.local/bin (upstream zipapp), not /usr/bin (stale apt).
  if [[ -x "$HOME/.local/bin/yt-dlp" ]]; then
    _v_ok cli-tools "yt-dlp (~/.local/bin) $("$HOME/.local/bin/yt-dlp" --version 2>/dev/null)"
  else
    _v_bad cli-tools "yt-dlp missing from ~/.local/bin (apt version is too stale to rely on)"
  fi

  # clojure-tools
  _v_bin clojure-tools clj-kondo
  _v_bin clojure-tools zprint
  _v_file clojure-tools "$HOME/.clojure/tools/antq.edn"

  # code-quality
  _v_bin code-quality typos
  _v_bin code-quality gitleaks

  # codex
  _v_bin codex codex

  # rust (rustup lives under ~/.cargo/bin, which may not be on this script's
  # PATH — check the install tree directly).
  if [[ -x "$HOME/.cargo/bin/cargo" && -x "$HOME/.cargo/bin/rustc" ]]; then
    _v_ok rust "cargo + rustc installed ($("$HOME/.cargo/bin/rustc" --version 2>/dev/null | awk '{print $2}'))"
  else
    _v_bad rust "cargo/rustc not under ~/.cargo/bin — run './install.sh rust'"
  fi

  # zoom
  _v_pkg zoom zoom

  # productivity
  _v_pkg productivity copyq
  _v_pkg productivity ulauncher
  _v_pkg productivity espanso

  # media-extra (flatpaks)
  _v_flat media-extra com.spotify.Client
  _v_flat media-extra io.github.seadve.Kooha

  # anki (flatpak)
  _v_flat anki net.ankiweb.Anki

  # notes — also includes LogSeq now
  _v_flat notes com.logseq.Logseq

  # japanese
  _v_pkg japanese fonts-noto-cjk
  _v_pkg japanese fcitx5
  _v_pkg japanese fcitx5-mozc
  if locale -a 2>/dev/null | grep -qi 'ja_jp.utf'; then
    _v_ok japanese "ja_JP.UTF-8 locale generated"
  else
    _v_bad japanese "ja_JP.UTF-8 locale not generated"
  fi
  if [[ -f "$HOME/.xinputrc" ]] && grep -q 'run_im fcitx5' "$HOME/.xinputrc"; then
    _v_ok japanese "fcitx5 registered as user IM (~/.xinputrc)"
  else
    _v_warn japanese "fcitx5 NOT yet registered as IM — re-run 'im-config -n fcitx5' then log out/in"
  fi

  # Summary
  echo
  if [[ ${#V_MISSING[@]} -eq 0 ]]; then
    if [[ $V_WARN_COUNT -eq 0 ]]; then
      log "verify: all clear ✓"
    else
      log "verify: all installs present; $V_WARN_COUNT warning(s) above — review"
    fi
    log "verify: tip — run './install.sh check-versions' to compare GitHub-release tools against upstream"
    return 0
  fi

  # Dedupe sections (using a string membership check; bash 4 assoc arrays
  # would also work but this keeps the helper count down).
  local seen=" " rerun=() s
  for s in "${V_MISSING[@]}"; do
    if [[ "$seen" != *" $s "* ]]; then
      seen+="$s "
      rerun+=("$s")
    fi
  done

  log "verify: ${#V_MISSING[@]} missing item(s). Re-run:"
  printf "  ./install.sh %s\n\n" "${rerun[*]}"
  return 0
}

install_codex_skills() {
  local repo_path="$HOME/Documents/codex-config"

  # Step 1: clone or refresh codex-config (private — needs gh auth). This is
  # the per-runtime sibling of claude-config: source-of-truth for the OpenAI
  # Codex CLI's skills.
  if [[ -d "$repo_path/.git" ]]; then
    log "codex-skills: refreshing existing clone at $repo_path"
    if ! git -C "$repo_path" diff --quiet 2>/dev/null \
        || ! git -C "$repo_path" diff --cached --quiet 2>/dev/null; then
      log "codex-skills: $repo_path has uncommitted changes — skipping 'git pull'"
    else
      git -C "$repo_path" pull --ff-only --quiet \
        || log "codex-skills: 'git pull' failed (continuing with current checkout)"
    fi
  else
    if ! have gh || ! gh auth status >/dev/null 2>&1; then
      log "codex-skills: gh not authenticated — run 'gh auth login' first, then re-run this section"
      return 0
    fi
    log "codex-skills: cloning avidrucker/codex-config to $repo_path"
    mkdir -p "$(dirname "$repo_path")"
    gh repo clone avidrucker/codex-config "$repo_path" >/dev/null 2>&1 \
      || { log "codex-skills: clone failed"; return 0; }
  fi

  # Step 2: run the repo's own installer — per-item symlinks under
  # ~/.codex/skills/ (the Codex skill root; Codex auto-discovers it). Idempotent.
  if [[ -f "$repo_path/install.sh" ]]; then
    log "codex-skills: running $repo_path/install.sh"
    bash "$repo_path/install.sh" || log "codex-skills: repo installer reported non-zero exit"
  else
    log "codex-skills: $repo_path/install.sh missing — skipping symlink step"
  fi
}

# --------------------------------------------------------------------------- #
# main
# --------------------------------------------------------------------------- #
declare -A SECTIONS=(
  [system-update]=install_system_update
  [apt]=install_apt
  [desktop]=install_desktop
  [sdkman]=install_sdkman
  [clojure]=install_clojure
  [babashka]=install_babashka
  [node]=install_node
  [pnpm]=install_pnpm
  [mise]=install_mise
  [playwright]=install_playwright
  [mermaid]=install_mermaid
  [starship]=install_starship
  [fonts]=install_fonts
  [symlinks]=install_symlinks
  [gh]=install_gh
  [git]=install_git
  [claude-skills]=install_claude_skills
  [claude-personal-skills]=install_claude_personal_skills
  [pdd]=install_pdd
  [python]=install_python
  [datascience]=install_datascience
  [piper]=install_piper
  [tailscale]=install_tailscale
  [sova]=install_sova
  [repos]=install_repos
  [browsers]=install_browsers
  [chat]=install_chat
  [docker]=install_docker
  [docker-desktop]=install_docker_desktop
  [postgres]=install_postgres
  [vscode]=install_vscode
  [pwsh]=install_pwsh
  [ide]=install_ide
  [gaming]=install_gaming
  [notes]=install_notes
  [utils]=install_utils
  [thinkpad]=install_thinkpad
  [cli-tools]=install_cli_tools
  [clojure-tools]=install_clojure_tools
  [code-quality]=install_code_quality
  [codex]=install_codex
  [codex-skills]=install_codex_skills
  [rust]=install_rust
  [check-versions]=install_check_versions
  [manifest]=install_manifest
  [zoom]=install_zoom
  [productivity]=install_productivity
  [media-extra]=install_media_extra
  [anki]=install_anki
  [dolphin]=install_dolphin
  [claude-desktop]=install_claude_desktop
  [japanese]=install_japanese
  [verify]=verify_install
)

# Default order if no args.
# Note: 'repos', 'docker-desktop', 'claude-desktop', and
# 'check-versions' are NOT in the default order — they're opt-in.
#   - 'repos'          is interactive and needs gh auth first.
#   - 'docker-desktop' is heavy (VM, ~2GB resident); engine + CLI is enough
#                      for most workflows. Run explicitly when you want it.
#   - 'claude-desktop' is community-packaged (Anthropic ships mac/win only);
#                      run explicitly when you want the desktop app.
#   - 'check-versions' is a report-only freshness check for GitHub-release
#                      tools (yt-dlp, btm, dust, etc.); run when you suspect
#                      something is stale or as a periodic audit.
#   - 'manifest'       prints a compact "what version of what" inventory.
#                      Auto-runs at end of every full `./install.sh` pass —
#                      explicit invocation only needed if you want it on
#                      its own without re-running anything.
#   - 'datascience'    shared jupyter/pandas/numpy/scipy workbench venv
#                      (~300MB). Heavy and not every machine does analysis,
#                      so it's opt-in. Depends on 'python'.
#   - 'playwright'     browser automation / e2e test runner: global
#                      @playwright/test + ~400MB of browser binaries. Heavy
#                      and not every machine does browser work, so it's
#                      opt-in. Depends on 'node' and 'pnpm'.
#   - 'mermaid'        the Mermaid CLI ('mmdc') for rendering and validating
#                      mermaid diagrams: global @mermaid-js/mermaid-cli plus a
#                      ~200MB puppeteer Chrome. Heavy and niche, so it's
#                      opt-in. Depends on 'node' and 'pnpm'.
#   - 'piper'          offline neural TTS (piper-tts) in a dedicated venv +
#                      a ~61MB voice + the 'readaloud' command. Heavy download
#                      and not every machine wants TTS, so it's opt-in.
#                      Depends on 'python'. Run './install.sh piper'.
#   - 'tailscale'      Tailscale VPN mesh client (upstream apt repo). Joining a
#                      tailnet is a deliberate per-machine choice, so it's
#                      opt-in. Run './install.sh tailscale' then 'sudo
#                      tailscale up'.
#   - 'dolphin'        Dolphin (Wii/GC emulator, Flathub) for reading Project M
#                      engine globals via Riivolution + RAM watch (pycats
#                      #638/#639). Niche + a game emulator, so it's opt-in.
#                      Run './install.sh dolphin' (REFRESH_DOLPHIN=1 to update).
# Run explicitly: ./install.sh claude / repos / docker-desktop / claude-desktop / check-versions / manifest / dolphin
#
# 'system-update' runs first so later installs build on a current base.
# GUI / app sections run last so they don't slow down a re-run that's only
# refreshing dev tooling. Re-run a single section with e.g. ./install.sh chat.
DEFAULT_ORDER=(system-update apt desktop sdkman clojure clojure-tools babashka pnpm node mise python rust starship fonts symlinks gh git \
               claude-skills claude-personal-skills pdd \
               browsers sova chat docker vscode ide gaming notes utils \
               thinkpad cli-tools code-quality codex codex-skills zoom productivity \
               media-extra anki japanese)

# Section run outcomes — globals so the EXIT trap can see them too.
FAILED_SECTIONS=()
VERIFY_DONE=0
MANIFEST_DONE=0

# Always print verify + manifest on exit, even when a hard failure (e.g.
# set -e abort, Ctrl-C, unset var under -u) skips past the normal end-of-
# main path. Without this, an early abort hides the install state and the
# user has to re-run `./install.sh verify` manually to see what happened.
_on_exit() {
  local code=$?
  if [[ $VERIFY_DONE -eq 0 ]]; then
    echo
    log "(early exit — code $code — printing verify so you can see the current state)"
    set +e
    verify_install
  fi
  if [[ $MANIFEST_DONE -eq 0 ]]; then
    set +e
    install_manifest
  fi
}
trap _on_exit EXIT

# Print a loud banner so verify + final summary are impossible to miss.
_banner() {
  printf '\n%s\n%s\n%s\n' \
    '=========================================================================' \
    "  $*" \
    '========================================================================='
}

main() {
  local to_run=("$@")
  if [[ ${#to_run[@]} -eq 0 ]]; then
    to_run=("${DEFAULT_ORDER[@]}")
  fi

  # Was 'verify' or 'manifest' requested explicitly? If so, skip the
  # auto-pass for that one (we don't want to print it twice).
  local explicit_verify=0 explicit_manifest=0 section
  for section in "${to_run[@]}"; do
    [[ "$section" == "verify"   ]] && explicit_verify=1
    [[ "$section" == "manifest" ]] && explicit_manifest=1
  done

  for section in "${to_run[@]}"; do
    if [[ -z "${SECTIONS[$section]:-}" ]]; then
      log "unknown section: $section"
      log "available: ${!SECTIONS[*]}"
      exit 1
    fi
    # Run the section, but DON'T abort the whole run on failure — verify at
    # the end is much more useful when it can see the full picture. Failures
    # are tracked in FAILED_SECTIONS and surfaced in the end-of-run summary.
    set +e
    "${SECTIONS[$section]}"
    local rc=$?
    set -e
    if [[ $rc -ne 0 ]]; then
      log "section '$section' returned exit $rc — continuing (see verify + summary)"
      FAILED_SECTIONS+=("$section")
    fi
  done

  if [[ $explicit_verify -eq 0 ]]; then
    _banner "VERIFICATION — what's installed vs. what's missing"
    verify_install
  fi
  VERIFY_DONE=1

  if [[ ${#FAILED_SECTIONS[@]} -gt 0 ]]; then
    _banner "${#FAILED_SECTIONS[@]} section(s) reported errors during this run"
    log "Sections with non-zero exit: ${FAILED_SECTIONS[*]}"
    log "Scroll up to find the original error messages."
    log "Re-run with: ./install.sh ${FAILED_SECTIONS[*]}"
  fi

  # Auto-print manifest so the user has a pasteable version snapshot at the
  # end of every full pass. Skipped if explicitly requested as a section
  # (avoids duplicate output).
  if [[ $explicit_manifest -eq 0 ]]; then
    _banner "MANIFEST — paste this to Claude for a staleness audit"
    install_manifest
  fi
  MANIFEST_DONE=1

  log "done. Open a new shell or run: source ~/.bashrc"
}

main "$@"
