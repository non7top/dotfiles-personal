#!/usr/bin/env bash
# Fresh-machine bootstrap test: run bootstrap.sh exactly as the README
# quick-start does, then verify every thing it promises to install -
# regardless of whether the script itself exited 0. Runs inside the
# disposable bootstrap container (make test-bootstrap).
set -uo pipefail

# /repo is mounted read-only, but a real clone is writable and bootstrap writes
# plug.vim through ~/.vim into it, so test against a writable copy.
cp -a "${REPO:-/repo}" "$HOME/Dotfiles"
REPO=$HOME/Dotfiles
pass=0 fail=0
ok()  { echo "  ok: $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL: $1"; fail=$((fail + 1)); }

echo "== running bootstrap.sh"
# Run from $HOME like a real user: some installers extract into the
# current working directory, and /repo is mounted read-only in the test container.
cd "$HOME"
if bash "$REPO/bootstrap.sh"; then
    ok "bootstrap.sh exited 0"
else
    bad "bootstrap.sh exited non-zero - every step after the failure was skipped"
fi

# What an interactive shell would have on PATH after bootstrap
export PATH="$HOME/.local/bin:${XDG_DATA_HOME:-$HOME/.local/share}/mise/shims:${KREW_ROOT:-$HOME/.krew}/bin:$PATH"

echo "== core commands"
for c in mise dotfiles pre-commit; do
    if command -v "$c" >/dev/null 2>&1; then
        ok "$c on PATH"
    else
        bad "$c missing"
    fi
done

echo "== mise tools from config/_mise/config.toml"
if command -v mise >/dev/null 2>&1; then
    in_tools=0
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%%#*}
        case "$line" in
            "[tools]") in_tools=1; continue ;;
            "["*)      in_tools=0; continue ;;
        esac
        [ "$in_tools" -eq 1 ] || continue
        [[ "$line" == *"="* ]] || continue
        tool=$(echo "${line%%=*}" | tr -d '[:space:]"')
        version=$(echo "${line#*=}" | tr -d '[:space:]"')
        [ -z "$tool" ] && continue
        if mise ls --installed "$tool" 2>/dev/null | grep -qE "(^|[[:space:]])${version}([[:space:]]|$)"; then
            ok "mise: $tool $version"
        else
            bad "mise: $tool $version not installed"
        fi
    done < "$REPO/config/_mise/config.toml"
else
    bad "mise missing entirely - skipping per-tool checks"
fi

echo "== helm plugins"
if command -v helm >/dev/null 2>&1; then
    for p in diff git; do
        # helm-diff registers as "diff", helm-git as "helm-git"
        if helm plugin list 2>/dev/null | grep -qE "^(helm-)?${p}[[:space:]]"; then
            ok "helm plugin: $p"
        else
            bad "helm plugin not registered: $p"
            helm plugin list 2>&1 | sed 's/^/    | /'
        fi
    done
else
    bad "helm not on PATH - plugin registration silently skipped"
fi

echo "== krew plugins"
if command -v kubectl-krew >/dev/null 2>&1 || command -v krew >/dev/null 2>&1; then
    while IFS= read -r plugin || [ -n "$plugin" ]; do
        [ -z "$plugin" ] && continue
        if krew list 2>/dev/null | grep -qw "$plugin"; then
            ok "krew plugin: $plugin"
        else
            bad "krew plugin missing: $plugin"
        fi
    done < "$REPO/_krew-plugins"
else
    bad "krew not on PATH - krew plugins silently skipped"
fi

echo "== gh extensions"
if command -v gh >/dev/null 2>&1; then
    while IFS= read -r ext || [ -n "$ext" ]; do
        [ -z "$ext" ] && continue
        # dir check, not `gh extension list`: the CLI refuses to list
        # extensions before `gh auth login`
        if [ -d "${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/${ext##*/}" ]; then
            ok "gh extension: $ext"
        else
            bad "gh extension missing: $ext"
            ls "${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/" 2>&1 | sed 's/^/    | /'
        fi
    done < "$REPO/_gh-extensions"
else
    bad "gh not on PATH - gh extensions silently skipped"
fi

echo "== uv tools"
while IFS= read -r line || [ -n "$line" ]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    pkg="${line%% *}"
    if command -v uv >/dev/null 2>&1 && uv tool list 2>/dev/null | grep -q "^${pkg} "; then
        ok "uv: $pkg"
    else
        bad "uv tool missing: $pkg"
    fi
done < "$REPO/_uv-tools"

echo "== npm global tools"
if command -v npm >/dev/null 2>&1; then
    while IFS= read -r pkg || [ -n "$pkg" ]; do
        [ -z "$pkg" ] && continue
        if npm ls -g --depth=0 2>/dev/null | grep -q "$pkg"; then
            ok "npm: $pkg"
        else
            bad "npm tool missing: $pkg"
        fi
    done < "$REPO/_npm-global-tools"
else
    bad "npm not on PATH (node mise install failed?) - npm step would have aborted the script"
fi

echo "== vim-plug"
if [ -f "$HOME/.vim/autoload/plug.vim" ]; then
    ok "vim-plug installed"
else
    bad "vim-plug missing"
fi

echo "== session-manager-plugin"
if command -v session-manager-plugin >/dev/null 2>&1; then
    ok "session-manager-plugin on PATH"
else
    bad "session-manager-plugin missing"
fi

echo "== dotfiles sync results (the 'claude and other stuff')"
for link in .bashrc .vimrc .config/mise .claude/CLAUDE.md .claude/skills .claude/statusline-command.sh .gemini/AGENTS.md .gemini/statusline-command.sh .gemini/title-command.sh; do
    if [ -L "$HOME/$link" ]; then
        ok "synced: ~/$link"
    else
        bad "not synced: ~/$link"
    fi
done

echo "== antigravity-cli settings"
if [ -f "$HOME/.gemini/antigravity-cli/settings.json" ] && jq -e '.enableTerminalSandbox == false' "$HOME/.gemini/antigravity-cli/settings.json" >/dev/null 2>&1; then
    ok "antigravity-cli sandbox disabled in settings.json"
else
    bad "antigravity-cli sandbox not disabled in settings.json"
fi
if [ -L "$HOME/.gemini/config/skills.json" ]; then
    ok "antigravity-cli skills.json linked"
else
    bad "antigravity-cli skills.json not linked"
fi

echo
echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
