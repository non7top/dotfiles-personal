#!/usr/bin/env bash
# Enables the user timers. The units are linked from here, not synced by dotfiles: a synced
# ~/.config/systemd would have `systemctl enable` write its links into this repo.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"

if ! command -v docker &>/dev/null || ! systemctl --user show-environment &>/dev/null; then
    echo "no docker or no user systemd here; docker-clean timer not enabled"
    exit 0
fi

systemctl --user link "$DIR/docker-clean.service"
systemctl --user enable --now "$DIR/docker-clean.timer"
