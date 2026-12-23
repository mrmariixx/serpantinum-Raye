#!/usr/bin/env bash

raye_require_hyprland_session() {
    local id="$(os_release_get ID 2>/dev/null || true)"
    if [ "$id" != "raye" ]; then
        echo "This install mode is only for Raye Linux." >&2
        return 1
    fi
    if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        echo "Run this command from a terminal inside Raye's Hyprland session." >&2
        return 1
    fi
    if ! command -v hyprctl >/dev/null 2>&1 || ! command -v raye-hyprland-config >/dev/null 2>&1; then
        echo "Raye's Hyprland tools were not found; no files have been changed." >&2
        return 1
    fi

    local selected_shell
    selected_shell="$(raye-hyprland-config shell 2>/dev/null || true)"
    if [ "$selected_shell" != "raye" ]; then
        echo "Serpantinum currently supports Raye's own Hyprland shell. Run 'raye-hyprland-config shell raye' and retry." >&2
        return 1
    fi
}

raye_manage_user_conf() {
    local action="$1"
    local user_conf="${XDG_CONFIG_HOME:-$HOME/.config}/raye-hyprland/user.conf"
    local shell_conf="${XDG_CONFIG_HOME:-$HOME/.config}/raye-hyprland/serpantinum.conf"
    local session_script="$HOME/.local/bin/serpantinum-raye-session"

    mkdir -p "$(dirname "$user_conf")"
    touch "$user_conf"

    RAYE_SHELL_CONF="$shell_conf" RAYE_SESSION_SCRIPT="$session_script" \
        python3 - "$action" "$user_conf" <<'PY'
from pathlib import Path
import os
import sys

action, raw_path = sys.argv[1:]
path = Path(raw_path)
begin = "# BEGIN Serpantinum Raye integration"
end = "# END Serpantinum Raye integration"
if path.is_symlink():
    path = path.resolve()
text = path.read_text(encoding="utf-8") if path.is_file() else ""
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

if action == "install":
    shell_conf = os.environ["RAYE_SHELL_CONF"]
    session_script = os.environ["RAYE_SESSION_SCRIPT"]
    block = (
        begin + "\n"
        + "source = " + shell_conf.replace("\\", "\\\\").replace(" ", "\\ ") + "\n"
        + "exec-once = " + session_script.replace("\\", "\\\\").replace(" ", "\\ ") + "\n"
        + end + "\n"
    )
    if text and not text.endswith("\n"):
        text += "\n"
    if text and not text.endswith("\n\n"):
        text += "\n"
    text += block

mode = path.stat().st_mode & 0o777 if path.exists() else 0o600
tmp = path.with_name(path.name + ".serpantinum-tmp")
tmp.write_text(text, encoding="utf-8")
os.chmod(tmp, mode)
tmp.replace(path)
PY
}

raye_install_user_integration() {
    local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/raye-hyprland"
    local bin_dir="$HOME/.local/bin"
    mkdir -p "$config_dir" "$bin_dir"
    install -m 644 "$PROJECT_ROOT/install/raye-hyprland.conf" "$config_dir/serpantinum.conf" || return 1
    install -m 755 "$PROJECT_ROOT/install/raye-session.sh" "$bin_dir/serpantinum-raye-session" || return 1
    raye_manage_user_conf install || return 1
    hyprctl reload >/dev/null 2>&1 || return 1
    # A reload succeeds even when Hyprland rejects lines, so ask for its errors.
    local config_errors
    config_errors="$(hyprctl configerrors 2>/dev/null | grep -F "$config_dir/serpantinum.conf" || true)"
    if [ -n "$config_errors" ]; then
        echo "Hyprland rejected Serpantinum's shortcuts, so they were removed again:" >&2
        printf '%s\n' "$config_errors" >&2
        raye_manage_user_conf remove
        hyprctl reload >/dev/null 2>&1 || true
        return 1
    fi
    hyprctl dispatch exec "$bin_dir/serpantinum-raye-session" >/dev/null 2>&1 || return 1
}

raye_install_serpantinum() {
    local project_root="$1"
    local old_commit="$2"
    local target_commit="$3"
    local is_reinstall="$4"

    raye_require_hyprland_session || return 1
    SERPANTINUM_RAYE_MODE=true
    export SERPANTINUM_RAYE_MODE
    ENABLE_TELEMETRY=false
    OPT_SDDM=false
    SELECTED_COMPOSITORS=()
    FAILED_PKGS=()

    # These are optional upstream tools without an Ubuntu 26.04 package in the
    # repositories used here. The shell still supports screenshots and video
    # recording through grim and wf-recorder.
    local required=() pkg
    for pkg in "${REQUIRED_PKGS[@]}"; do
        case "$pkg" in
            satty|gpu-screen-recorder|adw-gtk-theme|qt6ct) continue ;;
        esac
        required+=("$pkg")
    done
    REQUIRED_PKGS=("${required[@]}")

    echo "Installing Serpantinum for this Raye Hyprland user."
    echo "This adds the QuickShell and Matugen packages and their DankLinux PPA."
    echo "Raye's default login session and system Hyprland files are not changed."

    install_dependencies "current" "$is_reinstall"
    if [ ${#FAILED_PKGS[@]} -gt 0 ]; then
        echo "Some required packages could not be installed: ${FAILED_PKGS[*]}" >&2
        return 1
    fi
    if ! quickshell_is_current; then
        echo "Quickshell $MIN_QUICKSHELL_VERSION or newer is required." >&2
        return 1
    fi

    install_ski
    install_audio_daemon
    install_gamma_daemon
    install_core_daemon
    if [ ${#FAILED_PKGS[@]} -gt 0 ]; then
        echo "One or more Serpantinum helper daemons could not be installed: ${FAILED_PKGS[*]}" >&2
        return 1
    fi

    EXTRA_CONFIGS=()
    deploy_package "$project_root" "$old_commit" "$target_commit" "$is_reinstall" "$INSTALL_STATE"
    WALLPAPER_DIR="$(get_wallpaper_dir)"
    local settings_file="${XDG_CONFIG_HOME:-$HOME/.config}/serpantinum/settings.json"
    local had_settings=false
    [ -s "$settings_file" ] && had_settings=true
    init_serpantinum_config "$project_root" "$WALLPAPER_DIR" "$INSTALL_STATE" "$is_reinstall"
    install_wallpapers true
    if [ "$had_settings" != true ]; then
        local updated_settings="$settings_file.serpantinum-tmp"
        jq '.general.autoUpdate = false' "$settings_file" > "$updated_settings" && mv "$updated_settings" "$settings_file"
    fi

    local cache_home="${XDG_CACHE_HOME:-$HOME/.cache}"
    local video_backend="$cache_home/serpantinum/screenshot/video_backend"
    if [ ! -s "$video_backend" ]; then
        mkdir -p "$(dirname "$video_backend")"
        printf 'wf-recorder\n' > "$video_backend"
    fi

    if [ ${#FAILED_PKGS[@]} -gt 0 ]; then
        echo "Deployment reported errors: ${FAILED_PKGS[*]}" >&2
        return 1
    fi
    raye_install_user_integration || {
        echo "Serpantinum was installed, but Raye's user.conf integration did not apply. Raye's shell stays in use; run the installer again after fixing the problem above." >&2
        return 1
    }

    local final_sys_rev="$(get_system_rev "$project_root")"
    write_version_state "$TARGET_VERSION" "$target_commit" "$TELEMETRY_ID" "$ENABLE_TELEMETRY" "" false false true "$final_sys_rev"
    echo "Serpantinum is installed for this Raye Hyprland user. To restore Raye's shell, run: $HOME/.local/bin/serpantinum-raye-session --disable"
}
