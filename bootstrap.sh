#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

RED=$'\e[1;31m'
GREEN=$'\e[1;32m'
YELLOW=$'\e[1;33m'
BLUE=$'\e[1;34m'
RESET=$'\e[0m'

info()    { echo -e "${BLUE}==>${RESET} $*"; }
success() { echo -e "${GREEN}  ✓${RESET} $*"; }
warn()    { echo -e "${YELLOW}  !${RESET} $*" >&2; }
die()     { echo -e "${RED}  ✗${RESET} $*" >&2; exit 1; }

# Steps that had to be skipped. Skipping lets the rest of the script do
# what it still can, but a skip is not success: the script ends non-zero
# with an itemized what-broke/how-to-fix list, so an incomplete bootstrap
# can't masquerade as a good one and never needs log archaeology.
INCOMPLETE=()
skip() { # $1 = what was skipped/failed, $2 = how to fix it
    warn "$1"
    INCOMPLETE+=("$1"$'\n'"      fix: $2")
}

# sudo is only attempted non-interactively: proceed with it if it's
# passwordless, otherwise skip the steps that need it rather than hang
# waiting for a password (e.g. under automation).
if sudo -n true 2>/dev/null; then
    SUDO_OK=1
else
    SUDO_OK=0
    warn "sudo needs a password or is unavailable; skipping apt-get steps"
fi

# Everything we need from apt: unzip/zstd for tool archives (awscli, tflint, ollama)
# and libatomic1 for node >= 26.
APT_PKGS=()
command -v unzip &>/dev/null || APT_PKGS+=(unzip)
command -v zstd  &>/dev/null || APT_PKGS+=(zstd)
# nodejs >= 26 dynamically links libatomic; without it every npm call fails
ldconfig -p 2>/dev/null | grep -q libatomic.so.1 || APT_PKGS+=(libatomic1)
if [ ${#APT_PKGS[@]} -eq 0 ]; then
    success "apt packages already installed (unzip, zstd, libatomic1)"
elif [ "$SUDO_OK" -eq 1 ]; then
    info "Installing ${APT_PKGS[*]}..."
    sudo apt-get update -qq
    sudo apt-get install -y "${APT_PKGS[@]}"
    success "${APT_PKGS[*]} installed"
else
    skip "cannot apt-get install ${APT_PKGS[*]} without sudo" \
         "run: sudo apt-get install -y ${APT_PKGS[*]}  then re-run bootstrap.sh"
fi

# Make ~/.local/bin and mise shims visible on re-runs and for tools installed below
MISE_SHIMS="${XDG_DATA_HOME:-$HOME/.local/share}/mise/shims"
export PATH="$HOME/.local/bin:$MISE_SHIMS:$PATH"

# Install mise binary
if command -v mise &>/dev/null; then
    success "mise already installed ($(mise --version))"
else
    info "Installing mise..."
    mkdir -p "$HOME/.local/bin"
    curl -fsSL https://mise.run | sh
    command -v mise &>/dev/null || die "mise install did not place binary on PATH
      fix: check network access to mise.run, then re-run bootstrap.sh"
    success "mise $(mise --version) installed"
fi

# Link global mise config before installing tools (and before dotfiles --sync,
# so a pre-existing real ~/.config/mise directory does not block symlinking).
mkdir -p "$HOME/.config"
if [ -e "$HOME/.config/mise" ] && [ ! -L "$HOME/.config/mise" ]; then
    mv "$HOME/.config/mise" "$HOME/.config/mise.bak"
    echo "  backed up .config/mise -> .config/mise.bak"
fi
ln -sfn "$SCRIPT_DIR/config/_mise" "$HOME/.config/mise"
# Not named .tool-versions: mise skips a .tool-versions symlinked to a differently named file.
ln -sfn "$SCRIPT_DIR/config/_mise/config.toml" "$HOME/.tools_versions"

# helm-git's asdf plugin install script invokes `helm`, so install and shim helm first.
info "Installing helm..."
if mise install --yes helm && mise reshim; then
    success "helm installed"
else
    skip "mise tool FAILED: helm" \
         "error is directly above this line; retry with: mise install --yes helm"
fi

info "Installing tools from ~/.config/mise/config.toml..."
if mise install --yes && mise reshim; then
    success "All mise tools installed"
else
    skip "one or more mise tools FAILED" \
         "error is directly above; retry with: mise install --yes"
fi

# helm plugin self-registration can fail or extract into a subdir (helm-diff -> diff/)
if command -v helm &>/dev/null; then
    for hp in helm-diff helm-git; do
        hp_dir=$(mise where "$hp" 2>/dev/null || true)
        [ -n "$hp_dir" ] || continue
        # plugin.yaml names vary: helm-diff registers as "diff", helm-git
        # as "helm-git" -- accept either form when checking.
        short="${hp#helm-}"
        if helm plugin list 2>/dev/null | grep -qE "^(${short}|${hp})[[:space:]]"; then
            success "${hp} already registered"
            continue
        fi
        info "Registering helm plugin ${hp}..."
        helm plugin install "$hp_dir" 2>/dev/null || \
        helm plugin install "${hp_dir}/${hp}" 2>/dev/null || \
        helm plugin install "${hp_dir}/${short}" 2>/dev/null || true
        # registration above is best-effort path guesses; trust only
        # what `helm plugin list` confirms
        if helm plugin list 2>/dev/null | grep -qE "^(${short}|${hp})[[:space:]]"; then
            success "${hp} registered"
        else
            skip "helm plugin ${hp} failed to register" \
                 "run without output suppression: helm plugin install \"\$(mise where ${hp})/${short}\""
        fi
    done
else
    skip "helm not found, skipping helm plugin registration" \
         "fix the helm mise install above, then re-run bootstrap.sh"
fi

# Install krew plugins
if command -v krew &>/dev/null; then
    info "Installing krew plugins..."
    krew update
    while IFS= read -r plugin || [ -n "$plugin" ]; do
        [ -z "$plugin" ] && continue
        if krew list 2>/dev/null | grep -qw "$plugin"; then
            success "krew plugin ${plugin} already installed"
        elif krew install "$plugin"; then
            success "krew plugin ${plugin} installed"
        else
            skip "krew plugin FAILED: ${plugin}" \
                 "error is directly above; retry with: krew install ${plugin}"
        fi
    done < "$SCRIPT_DIR/_krew-plugins"
else
    skip "krew not found, skipping krew plugins" \
         "fix the krew mise install above, then re-run bootstrap.sh"
fi

# gh_ext_source <extension dir>: print OWNER/REPO the extension was installed from, empty if unknown
gh_ext_source() {
    local dir=$1 url
    if [ -d "$dir/.git" ]; then
        url=$(git -C "$dir" remote get-url origin 2>/dev/null) || return 0
        url=${url%.git}
        echo "${url#*github.com[:/]}"
    elif [ -f "$dir/manifest.yml" ]; then
        awk '$1 == "owner:" { o = $2 } $1 == "name:" { n = $2 } END { if (o && n) print o "/" n }' "$dir/manifest.yml"
    fi
}

# Install gh extensions
if command -v gh &>/dev/null; then
    info "Installing gh extensions..."
    while IFS= read -r ext || [ -n "$ext" ]; do
        [ -z "$ext" ] && continue
        ext_name="${ext##*/}"
        # check the extensions dir, not `gh extension list` -- the latter
        # refuses to run before `gh auth login` (e.g. on a fresh machine)
        ext_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/${ext_name}"
        installed_from=""
        [ -d "$ext_dir" ] && installed_from=$(gh_ext_source "$ext_dir")
        if [ -d "$ext_dir" ] && { [ -z "$installed_from" ] || [ "${installed_from,,}" = "${ext,,}" ]; }; then
            success "gh extension ${ext_name} already installed"
        elif [ -d "$ext_dir" ] && ! gh extension remove "${ext_name#gh-}"; then
            skip "gh extension ${ext_name} comes from ${installed_from}, not ${ext}, and could not be removed" \
                 "run: gh extension remove ${ext_name#gh-} && gh extension install ${ext}"
        elif gh extension install "$ext"; then
            success "gh extension ${ext_name} installed from ${ext}"
        else
            skip "gh extension FAILED: ${ext}" \
                 "error is directly above; retry with: gh extension install ${ext}"
        fi
    done < "$SCRIPT_DIR/_gh-extensions"
else
    skip "gh not found, skipping gh extensions" \
         "fix the github-cli mise install above, then re-run bootstrap.sh"
fi

# Install uv tools (each line: package name, optionally followed by uv args)
if command -v uv &>/dev/null; then
    info "Installing uv tools..."
    while IFS= read -r line || [ -n "$line" ]; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        pkg="${line%% *}"
        if uv tool list 2>/dev/null | grep -q "^${pkg} "; then
            success "uv tool ${pkg} already installed"
        elif uv tool install --force $line; then
            success "uv tool ${pkg} installed"
        else
            skip "uv tool FAILED: ${pkg}" \
                 "error is directly above; retry with: uv tool install --force ${line}"
        fi
    done < "$SCRIPT_DIR/_uv-tools"
else
    skip "uv not found, skipping uv tools" \
         "fix the uv mise install above, then re-run bootstrap.sh"
fi

# Install npm global tools
if command -v npm &>/dev/null; then
    info "Installing npm global tools..."
    while IFS= read -r pkg || [ -n "$pkg" ]; do
        [ -z "$pkg" ] && continue
        if npm install -g "$pkg" --quiet; then
            success "npm: ${pkg} installed"
        else
            skip "npm tool FAILED: ${pkg}" \
                 "error is directly above; retry with: npm install -g ${pkg}"
        fi
    done < "$SCRIPT_DIR/_npm-global-tools"
else
    skip "npm not found, skipping npm global tools" \
         "fix the node mise install above, then re-run bootstrap.sh"
fi

# session-manager-plugin: `aws ssm start-session` shells out to it, and
# there is no mise plugin. Extracting the .deb needs no sudo, unlike dpkg -i.
# Tracks "latest" like vim-plug below; amd64 only.
if command -v session-manager-plugin &>/dev/null; then
    success "session-manager-plugin already installed"
else
    info "Installing session-manager-plugin..."
    SMP_TMP=$(mktemp -d)
    mkdir -p "$HOME/.local/bin"
    if curl -fsSL -o "$SMP_TMP/smp.deb" \
            https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb \
        && dpkg-deb -x "$SMP_TMP/smp.deb" "$SMP_TMP/x" \
        && install -m 0755 "$SMP_TMP/x/usr/local/sessionmanagerplugin/bin/session-manager-plugin" \
            "$HOME/.local/bin/session-manager-plugin"; then
        success "session-manager-plugin installed"
    else
        skip "session-manager-plugin install failed (aws ssm start-session needs it)" \
             "download session-manager-plugin.deb (ubuntu_64bit) from s3.amazonaws.com/session-manager-downloads/plugin/latest, dpkg-deb -x it, install the binary into ~/.local/bin"
    fi
    rm -rf "$SMP_TMP"
fi

# Sync dotfiles (skip in CI -- runner already has ~/.bashrc etc.)
if ! command -v dotfiles &>/dev/null; then
    skip "dotfiles command not available, skipping sync" \
         "needs the uv tools step above to succeed; re-run bootstrap.sh once uv is installed"
elif [ -z "${CI:-}" ]; then
    info "Backing up existing dotfiles..."
    for f in "$SCRIPT_DIR"/_*; do
        target="$HOME/.$(basename "$f" | sed 's/^_//')"
        if [ -e "$target" ] && [ ! -L "$target" ]; then
            mv "$target" "${target}.bak"
            echo "  backed up $(basename "$target") -> $(basename "$target").bak"
        fi
    done

    # Without ~/.dotfilesrc, dotfiles(1) falls back to defaults (no
    # prefix, no packages, repo hardcoded to ~/Dotfiles) and would sync
    # wrong targets on a fresh machine; pin both config and repo location.
    ln -sf "$SCRIPT_DIR/.dotfilesrc" "$HOME/.dotfilesrc"

    info "Syncing dotfiles..."
    if dotfiles -R "$SCRIPT_DIR" --sync; then
        success "Dotfiles synced"
    else
        skip "dotfiles sync failed" \
             "error is directly above; retry with: dotfiles -R ${SCRIPT_DIR} --sync"
    fi
fi

# After the sync: it moves a real ~/.vim to ~/.vim.bak, which would take plug.vim with it.
if [ -f "$HOME/.vim/autoload/plug.vim" ]; then
    success "vim-plug already installed"
else
    info "Installing vim-plug..."
    curl -fsSLo "$HOME/.vim/autoload/plug.vim" --create-dirs \
        https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim
    success "vim-plug installed"
fi

# Daily docker-clean; skipped in CI, where there is nothing to schedule
if [ -z "${CI:-}" ]; then
    if bash "$SCRIPT_DIR/systemd/install.sh"; then
        success "user timers checked"
    else
        skip "docker-clean timer could not be enabled" \
             "error is directly above; retry with: ${SCRIPT_DIR}/systemd/install.sh"
    fi
fi

# Configure Antigravity CLI (agy) settings: disable terminal sandbox and apply template
AGY_DIR="$HOME/.gemini/antigravity-cli"
AGY_SETTINGS="$AGY_DIR/settings.json"
mkdir -p "$AGY_DIR"

# Expose Claude Code skills to agy without colliding with ~/.gemini/config/skills/
mkdir -p "$HOME/.gemini/config"
AGY_SKILLS_CFG="$HOME/.gemini/config/skills.json"
if [ -L "$AGY_SKILLS_CFG" ] || [ ! -e "$AGY_SKILLS_CFG" ]; then
    ln -sf "$SCRIPT_DIR/gemini/skills.json" "$AGY_SKILLS_CFG"
    success "antigravity-cli skills.json linked"
else
    skip "$AGY_SKILLS_CFG exists as a real file (not replaced)" \
         "merge or remove it, then run: ln -sf $SCRIPT_DIR/gemini/skills.json $AGY_SKILLS_CFG"
fi
if command -v fsettings &>/dev/null && [ -f "$SCRIPT_DIR/gemini/settings.template.json" ]; then
    info "Applying Antigravity CLI template settings via fsettings..."
    if fsettings -q push "$SCRIPT_DIR/gemini/settings.template.json" "$AGY_SETTINGS"; then
        success "antigravity-cli settings applied"
    else
        skip "failed to apply antigravity-cli template settings" \
             "retry with: fsettings push $SCRIPT_DIR/gemini/settings.template.json $AGY_SETTINGS"
    fi
elif command -v jq &>/dev/null; then
    if [ ! -f "$AGY_SETTINGS" ]; then
        echo '{"enableTerminalSandbox": false}' > "$AGY_SETTINGS"
        success "antigravity-cli settings.json created with sandbox disabled"
    elif [ "$(jq -r '.enableTerminalSandbox // empty' "$AGY_SETTINGS")" != "false" ]; then
        info "Disabling terminal sandbox in $AGY_SETTINGS..."
        AGY_TMP=$(mktemp)
        if jq '.enableTerminalSandbox = false' "$AGY_SETTINGS" > "$AGY_TMP" && mv "$AGY_TMP" "$AGY_SETTINGS"; then
            success "antigravity-cli sandbox disabled"
        else
            rm -f "$AGY_TMP"
            skip "failed to update antigravity-cli settings.json" \
                 "run: jq '.enableTerminalSandbox = false' $AGY_SETTINGS > tmp && mv tmp $AGY_SETTINGS"
        fi
    else
        success "antigravity-cli sandbox already disabled"
    fi
fi

echo ""
if [ ${#INCOMPLETE[@]} -gt 0 ]; then
    echo -e "${RED}  ✗ Bootstrap INCOMPLETE -- ${#INCOMPLETE[@]} problem(s):${RESET}" >&2
    for item in "${INCOMPLETE[@]}"; do
        echo -e "${RED}    - ${item}${RESET}" >&2
    done
    exit 1
fi
success "Bootstrap complete!"
