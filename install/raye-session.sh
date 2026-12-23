#!/usr/bin/env bash
set -u
export PATH="$HOME/.local/bin:${PATH:-/usr/bin:/bin}"

usage() {
    echo "Usage: serpantinum-raye-session [--disable]"
    echo "  (no option)  replace Raye's shell with Serpantinum for this session"
    echo "  --disable    remove the integration and return to Raye's shell"
}

# Raye runs its shell without arguments. "raye-hypr-shell --toggle ..." and the
# like are short-lived commands with the same process name: Raye repeats one at
# sign-in, so only the exact command line tells the shell apart.
RAYE_SHELL_PATTERN='([^ ]*/)?raye-hypr-shell'

raye_shell_running() {
    pgrep -u "$(id -u)" -xf "$RAYE_SHELL_PATTERN" >/dev/null 2>&1
}

stop_raye_shell() {
    pkill -TERM -u "$(id -u)" -xf "$RAYE_SHELL_PATTERN" 2>/dev/null || true
}

wait_for_raye_shell() {
    local attempt=0
    while [ "$attempt" -lt 24 ]; do
        raye_shell_running && return 0
        sleep 0.25
        attempt=$((attempt + 1))
    done
    return 1
}

# On a slow sign-in Raye's shell can appear after the wait above, which would
# leave two bars on the screen. Only acts while Serpantinum is running.
watch_for_late_raye_shell() {
    local attempt=0
    while [ "$attempt" -lt "${SERPANTINUM_RAYE_WATCH_SECONDS:-60}" ]; do
        sleep 1
        if raye_shell_running && serpantinumd status >/dev/null 2>&1; then
            stop_raye_shell
        fi
        attempt=$((attempt + 1))
    done
}

start_raye_fallback() {
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0
    command -v raye-hypr-shell >/dev/null 2>&1 || return 0
    raye_shell_running || hyprctl dispatch exec raye-hypr-shell >/dev/null 2>&1 || true
}

remove_user_integration() {
    local config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
    local user_conf="$config_home/raye-hyprland/user.conf"
    local shell_conf="$config_home/raye-hyprland/serpantinum.conf"

    python3 - "$user_conf" <<'PY' || return 1
from pathlib import Path
import os
import sys

path = Path(sys.argv[1])
begin = "# BEGIN Serpantinum Raye integration"
end = "# END Serpantinum Raye integration"
if path.is_symlink():
    path = path.resolve()
if path.is_file():
    text = path.read_text(encoding="utf-8")
    start = text.find(begin)
    if start >= 0:
        stop = text.find(end, start)
        if stop < 0:
            raise SystemExit("The Serpantinum block in user.conf is incomplete; leaving the file unchanged.")
        else:
            stop += len(end)
            if text[stop:stop + 1] == "\n":
                stop += 1
            text = text[:start] + text[stop:]
        tmp = path.with_name(path.name + ".serpantinum-tmp")
        tmp.write_text(text, encoding="utf-8")
        os.chmod(tmp, path.stat().st_mode & 0o777)
        tmp.replace(path)
PY

    rm -f "$shell_conf" "$HOME/.local/bin/serpantinum-raye-session"
    command -v serpantinum >/dev/null 2>&1 && serpantinum kill >/dev/null 2>&1 || true
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
        hyprctl reload >/dev/null 2>&1 || true
        start_raye_fallback
    fi
}

case "${1:-}" in
    "") ;;
    --disable)
        remove_user_integration || exit 1
        echo "Serpantinum's Raye integration was removed. Raye's shell is back."
        exit 0
        ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

if command -v raye-hyprland-config >/dev/null 2>&1; then
    selected_shell="$(raye-hyprland-config shell 2>/dev/null || true)"
    [ "$selected_shell" = "raye" ] || exit 0
fi

if command -v serpantinumd >/dev/null 2>&1 && serpantinumd status >/dev/null 2>&1; then
    stop_raye_shell
    exit 0
fi

if wait_for_raye_shell; then
    stop_raye_shell
    attempt=0
    while raye_shell_running && [ "$attempt" -lt 20 ]; do
        sleep 0.1
        attempt=$((attempt + 1))
    done
fi

watch_for_late_raye_shell &
watcher=$!
# Runs until Serpantinum ends.
serpantinumd start
status=$?
# Stop the watcher first, so that it cannot close the shell started below.
kill "$watcher" 2>/dev/null
wait "$watcher" 2>/dev/null
if command -v serpantinumd >/dev/null 2>&1 && serpantinumd status >/dev/null 2>&1; then
    exit 0
fi
start_raye_fallback
exit "$status"
