#!/bin/sh
# Installs herdr plus its agent skill, integrations, plugins, shortcuts and graphify on macOS and Linux.
#   curl -fsSL https://raw.githubusercontent.com/sunghwanism/herdr-setup/main/install.sh | sh
#
# HERDR_SETUP_NO_RUST=1   do not install Rust (herdr-board is skipped without cargo)
# HERDR_SETUP_BASE_URL    where to fetch config/ from when not run from a clone
set -eu

BASE_URL="${HERDR_SETUP_BASE_URL:-https://raw.githubusercontent.com/sunghwanism/herdr-setup/main}"
BIN_DIR="${HERDR_INSTALL_DIR:-$HOME/.local/bin}"
CONFIG="${HERDR_CONFIG_PATH:-$HOME/.config/herdr/config.toml}"
FAILED=""

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
log()  { printf '  %s\n' "$1"; }
warn() { printf '  \033[33m! %s\033[0m\n' "$1" >&2; }
die()  { printf '\033[31merror: %s\033[0m\n' "$1" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }

# Children read /dev/null: under `curl | sh`, stdin is this script itself.

detect_os() {
    case "$(uname -s)" in
        Darwin) OS=macos ;;
        Linux)  OS=linux ;;
        MINGW*|MSYS*|CYGWIN*)
            log "Windows detected, switching to PowerShell"
            exec powershell.exe -NoProfile -ExecutionPolicy Bypass \
                -Command "irm $BASE_URL/install.ps1 | iex" </dev/null ;;
        *) die "unsupported OS: $(uname -s)" ;;
    esac
}

check_requirements() {
    for cmd in curl bash; do
        has "$cmd" || die "'$cmd' is required"
    done
    # `git --version`, not `command -v`: macOS ships a stub without the CLT.
    git --version >/dev/null 2>&1 || die "'git' is required (macOS: xcode-select --install, Linux: use your package manager)"
}

load_config_files() {
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    src=""
    case "$0" in
        *install.sh) [ -f "$0" ] && src="$(cd "$(dirname "$0")" && pwd)/config" ;;
    esac
    for f in plugins.txt keys.unix.toml claude-multi-agent.md; do
        if [ -n "$src" ] && [ -f "$src/$f" ]; then
            cp "$src/$f" "$TMP/$f"
        else
            curl -fsSL --retry 3 "$BASE_URL/config/$f" -o "$TMP/$f" || die "cannot download $BASE_URL/config/$f"
        fi
    done
}

persist_path() {
    case ":$PATH:" in *":$BIN_DIR:"*) return 0 ;; esac
    PATH="$BIN_DIR:$PATH"; export PATH
    case "${SHELL:-}" in
        */zsh)  rc="${ZDOTDIR:-$HOME}/.zshrc" ;;
        */bash) rc="$HOME/.bashrc" ;;
        *) warn "add $BIN_DIR to your PATH"; return 0 ;;
    esac
    line="export PATH=\"$BIN_DIR:\$PATH\""
    grep -qxF "$line" "$rc" 2>/dev/null && return 0
    printf '\n# herdr\n%s\n' "$line" >> "$rc"
    log "added $BIN_DIR to PATH in $rc (open a new terminal to pick it up)"
}

install_herdr() {
    step "herdr"
    has herdr || persist_path
    if has herdr; then
        log "already installed: $(herdr --version) (update with: herdr update)"
        return
    fi
    curl -fsSL https://herdr.dev/install.sh -o "$TMP/herdr-install.sh" || die "cannot download the herdr installer"
    sh "$TMP/herdr-install.sh" </dev/null || die "herdr installation failed"
    has herdr || die "herdr was installed but is not on PATH"
}

install_skill() {
    step "Agent skill"
    herdr --skill > "$TMP/SKILL.md" </dev/null && [ -s "$TMP/SKILL.md" ] || {
        warn "this herdr cannot print its skill; run: herdr update"
        FAILED="$FAILED skill"; return
    }
    shared="$HOME/.agents/skills/herdr"
    claude="$HOME/.claude/skills/herdr"
    mkdir -p "$shared" "$HOME/.claude/skills"
    cp "$TMP/SKILL.md" "$shared/SKILL.md"
    if [ -d "$claude" ]; then
        # Either a link to $shared (same content) or a real directory.
        cat "$TMP/SKILL.md" > "$claude/SKILL.md"
    else
        ln -sfn "$shared" "$claude"
    fi
    log "$shared"
    log "$claude"
}

# Appends the multi-agent rule to Claude Code's user memory, once.
install_claude_rule() {
    step "Claude Code multi-agent rule"
    if ! has claude; then
        log "'claude' not found, skipped"
        return
    fi
    dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    memory="$dir/CLAUDE.md"
    heading="$(head -n 1 "$TMP/claude-multi-agent.md")"
    if grep -qF "$heading" "$memory" 2>/dev/null; then
        log "already in $memory, left as is"
        return
    fi
    mkdir -p "$dir"
    if [ -s "$memory" ]; then
        backup="$memory.bak.$(date +%Y%m%d%H%M%S)"
        cp "$memory" "$backup"
        log "backup: $backup"
        echo >> "$memory"
    fi
    cat "$TMP/claude-multi-agent.md" >> "$memory"
    log "added to $memory"
}

# herdr needs the agent's config directory, which exists after its first run.
install_integrations() {
    step "Agent integrations"
    for pair in claude:claude codex:codex antigravity-cli:agy; do
        target="${pair%%:*}"; cmd="${pair#*:}"
        if ! has "$cmd"; then
            log "$target: '$cmd' not found, skipped"
        elif herdr integration install "$target" </dev/null >"$TMP/integration.log" 2>&1; then
            log "$target: installed"
        else
            warn "$target: $(cat "$TMP/integration.log")"
            log "  run '$cmd' once, sign in, then: herdr integration install $target"
        fi
    done
}

ensure_uv() {
    has uv && return
    log "installing uv (needed to install graphify)"
    curl --proto '=https' --tlsv1.2 -fsSL https://astral.sh/uv/install.sh -o "$TMP/uv-install.sh" || return 1
    sh "$TMP/uv-install.sh" </dev/null || return 1
    PATH="$HOME/.local/bin:$PATH"; export PATH
    has uv
}

# Installs the graphify CLI, then its skill for each agent found (user-wide, not in this directory).
install_graphify() {
    step "graphify"
    if has graphify; then
        log "already installed: $(graphify --version </dev/null) (update with: uv tool upgrade graphifyy)"
    else
        # The PyPI package is graphifyy (double y); the command is graphify.
        ensure_uv && uv tool install graphifyy </dev/null || {
            warn "graphify: installation failed"
            FAILED="$FAILED graphify"; return
        }
        bin="$(uv tool dir --bin </dev/null)"
        case ":$PATH:" in
            *":$bin:"*) ;;
            *)
                uv tool update-shell </dev/null || warn "add $bin to your PATH"
                PATH="$bin:$PATH"; export PATH ;;
        esac
    fi
    for pair in claude:claude codex:codex antigravity:agy; do
        target="${pair%%:*}"; cmd="${pair#*:}"
        has "$cmd" || { log "$target: '$cmd' not found, skipped"; continue; }
        # For Claude Code, graphify also adds a section to CLAUDE.md.
        memory="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md"
        if [ "$target" = claude ] && [ -s "$memory" ] && ! grep -qx '# graphify' "$memory"; then
            backup="$memory.bak.$(date +%Y%m%d%H%M%S).graphify"
            cp "$memory" "$backup"
            log "backup: $backup"
        fi
        if graphify install --platform "$target" </dev/null >"$TMP/graphify.log" 2>&1; then
            log "$target: skill installed"
        else
            warn "$target: $(cat "$TMP/graphify.log")"
            FAILED="$FAILED graphify-$target"
        fi
    done
}

ensure_cargo() {
    has cargo && return
    [ -d "$HOME/.cargo/bin" ] && PATH="$PATH:$HOME/.cargo/bin" && export PATH
    has cargo && return
    [ -z "${HERDR_SETUP_NO_RUST:-}" ] || return 1
    log "installing Rust (needed to build herdr-board) into ~/.cargo"
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs -o "$TMP/rustup.sh" || return 1
    sh "$TMP/rustup.sh" -y --profile minimal --no-modify-path </dev/null || return 1
    PATH="$PATH:$HOME/.cargo/bin"; export PATH
    has cargo
}

install_plugins() {
    step "Plugins"
    installed="$(herdr plugin list --json </dev/null | tr -d ' \n')" || die "cannot list herdr plugins"
    while IFS='|' read -r id source ref platforms; do
        case "$id" in ''|'#'*) continue ;; esac
        case ",$platforms," in
            *",$OS,"*) ;;
            *) log "$id: not available on $OS, skipped"; continue ;;
        esac
        case "$installed" in
            *"\"plugin_id\":\"$id\""*) log "$id: already installed"; continue ;;
        esac
        if [ "$id" = herdr-board ] && ! ensure_cargo; then
            warn "$id: skipped, needs Rust (https://rustup.rs)"
            FAILED="$FAILED $id"; continue
        fi
        log "$id: installing"
        set -- "$source" --yes
        [ "$ref" = - ] || set -- "$@" --ref "$ref"
        herdr plugin install "$@" </dev/null || {
            warn "$id: installation failed"
            FAILED="$FAILED $id"
        }
    done < "$TMP/plugins.txt"
}

# Appends only the shortcuts whose key is not used yet; existing lines stay as they are.
install_keys() {
    step "Shortcuts"
    if [ -f "$CONFIG" ]; then
        cp "$CONFIG" "$TMP/config.toml"
    else
        printf 'onboarding = false\n\n[experimental]\npane_history = false\n' > "$TMP/config.toml"
    fi
    grep -v '^[[:space:]]*#' "$TMP/config.toml" | tr "'" '"' > "$TMP/used" || true
    awk -v used="$TMP/used" -v skipped="$TMP/skipped" '
        function flush() {
            if (block == "") return
            if (index(existing, "\"" key "\"")) print key > skipped
            else printf "\n%s", block
            block = ""
        }
        BEGIN { while ((getline line < used) > 0) existing = existing line "\n" }
        /^\[\[keys\.command\]\]/ { flush(); block = $0 "\n"; next }
        block == "" || /^[[:space:]]*$/ { next }
        /^key = / { split($0, part, "\""); key = part[2] }
        { block = block $0 "\n" }
        END { flush() }
    ' "$TMP/keys.unix.toml" > "$TMP/new-keys"

    if [ -f "$TMP/skipped" ]; then
        while read -r key; do log "$key: already in your config, left as is"; done < "$TMP/skipped"
    fi
    if [ ! -s "$TMP/new-keys" ]; then
        log "nothing to add"
        return
    fi
    { echo; cat "$TMP/new-keys"; } >> "$TMP/config.toml"
    if ! HERDR_CONFIG_PATH="$TMP/config.toml" herdr config check </dev/null; then
        warn "the merged config is not valid, $CONFIG was not changed"
        FAILED="$FAILED shortcuts"; return
    fi
    mkdir -p "$(dirname "$CONFIG")"
    if [ -f "$CONFIG" ]; then
        backup="$CONFIG.bak.$(date +%Y%m%d%H%M%S)"
        cp "$CONFIG" "$backup"
        log "backup: $backup"
    fi
    cat "$TMP/config.toml" > "$CONFIG"   # keeps a symlinked config a symlink
    log "added $(grep -c '^key = ' "$TMP/new-keys") shortcuts to $CONFIG"
    herdr server reload-config </dev/null >/dev/null 2>&1 || true   # no server running is fine
}

main() {
    detect_os
    check_requirements
    load_config_files
    install_herdr
    install_skill
    install_claude_rule
    install_integrations
    install_plugins
    install_keys
    install_graphify
    if [ -n "$FAILED" ]; then
        step "Finished with problems:$FAILED"
        log "fix the messages above and run this again; finished parts are skipped"
        exit 1
    fi
    step "Done. Start with: herdr"
}

main "$@"
