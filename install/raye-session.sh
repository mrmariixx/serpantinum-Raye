#!/usr/bin/env bash
set -u
export PATH="$HOME/.local/bin:${PATH:-/usr/bin:/bin}"

wait_for_raye_shell() {
    local attempt=0
    while [ "$attempt" -lt 24 ]; do
        pgrep -x raye-hypr-shell >/dev/null 2>&1 && return 0
        sleep 0.25
        attempt=$((attempt + 1))
    done
    return 1
}

start_raye_fallback() {
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    command -v hyprctl >/dev/null 2>&1 || return 0
    command -v raye-hypr-shell >/dev/null 2>&1 || return 0
    pgrep -x raye-hypr-shell >/dev/null 2>&1 || hyprctl dispatch exec raye-hypr-shell >/dev/null 2>&1 || true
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

if [ "${1:-}" = "--disable" ]; then
    remove_user_integration || exit 1
    exit 0
fi

if command -v raye-hyprland-config >/dev/null 2>&1; then
    selected_shell="$(raye-hyprland-config shell 2>/dev/null || true)"
    [ "$selected_shell" = "raye" ] || exit 0
fi

if command -v serpantinumd >/dev/null 2>&1 && serpantinumd status >/dev/null 2>&1; then
    pkill -TERM -x raye-hypr-shell 2>/dev/null || true
    exit 0
fi

if wait_for_raye_shell; then
    pkill -TERM -x raye-hypr-shell 2>/dev/null || true
    local_attempt=0
    while pgrep -x raye-hypr-shell >/dev/null 2>&1 && [ "$local_attempt" -lt 20 ]; do
        sleep 0.1
        local_attempt=$((local_attempt + 1))
    done
fi

serpantinumd start
status=$?
if command -v serpantinumd >/dev/null 2>&1 && serpantinumd status >/dev/null 2>&1; then
    exit 0
fi
start_raye_fallback
exit "$status"
