#!/usr/bin/env bash

PM_BOOTSTRAP_TOOLS=(python3 jq curl git lspci add-apt-repository)
PM_EXTRA_PKGS=(unzip fontconfig)
PM_SDDM_EXTRA_PKGS=()
PM_SDDM_WAYLAND_DEFAULT=false
PM_SDDM_CURSOR_FIX=false
PM_AUDIO_BUILD_PKGS=(build-essential pkg-config libpipewire-0.3-dev)

declare -A PM_PKG_MAP=(
    [lspci]="pciutils"
    [zbar]="zbar-tools"
    [tesseract]="tesseract-ocr"
    [tesseract-data-eng]="tesseract-ocr-eng"
    [qt6-multimedia]="qml6-module-qtmultimedia"
    [networkmanager]="network-manager"
    [pipewire-pulse]="pipewire-pulse"
    [libpulse]="libpulse0"
    [python]="python3"
    [qt6-wayland]="qt6-wayland"
    [adw-gtk-theme]="adw-gtk3"
    [add-apt-repository]="software-properties-common"
)

PM_APT_PPA="ppa:avengemedia/danklinux"

pm_resolve_name() {
    echo "${PM_PKG_MAP[$1]:-$1}"
}

pm_supports_os() {
    [ "$(os_release_get ID 2>/dev/null || true)" = "raye" ]
}

pm_prepare_repos() {
    sudo apt-get update
}

pm_bootstrap_install() {
    local pkgs=() tool resolved
    for tool in "$@"; do
        resolved="$(pm_resolve_name "$tool")"
        pkgs+=("$resolved")
    done
    [ ${#pkgs[@]} -gt 0 ] || return 0
    sudo apt-get install -y --no-install-recommends "${pkgs[@]}"
}

pm_danklinux_ppa_present() {
    local sources_file="${SERPANTINUM_APT_SOURCES_FILE:-/etc/apt/sources.list}"
    local sources_dir="${SERPANTINUM_APT_SOURCES_DIR:-/etc/apt/sources.list.d}"
    grep -Rqs 'ppa.launchpad.net/avengemedia/danklinux' \
        "$sources_file" "$sources_dir" 2>/dev/null
}

pm_sync_repos() {
    local needs_ppa=false pkg
    for pkg in "$@"; do
        case "$pkg" in
            quickshell|matugen) needs_ppa=true ;;
        esac
    done
    if [ "$needs_ppa" = true ] && ! pm_danklinux_ppa_present; then
        command -v add-apt-repository >/dev/null 2>&1 || return 1
        sudo add-apt-repository --yes "$PM_APT_PPA" || return 1
    fi
    sudo apt-get update
}

pm_missing_pkgs() {
    local pkg resolved status
    for pkg in "$@"; do
        resolved="$(pm_resolve_name "$pkg")"
        status="$(dpkg-query -W -f='${db:Status-Status}' "$resolved" 2>/dev/null || true)"
        [ "$status" = installed ] || printf '%s\n' "$pkg"
    done
}

pm_is_installed() {
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$(pm_resolve_name "$1")" 2>/dev/null || true)" = installed ]
}

pm_install_batch() {
    PM_BATCH_LEFT=("$@")
    [ $# -gt 0 ] || return 0

    local resolved=() pkg name
    local -A seen=()
    for pkg in "$@"; do
        name="$(pm_resolve_name "$pkg")"
        [ -n "${seen[$name]:-}" ] && continue
        seen["$name"]=1
        resolved+=("$name")
    done

    if sudo apt-get install -y --no-install-recommends "${resolved[@]}"; then
        PM_BATCH_LEFT=()
        return 0
    fi
    return 1
}

pm_install_pkg() {
    sudo apt-get install -y --no-install-recommends "$(pm_resolve_name "$1")"
}

pm_full_upgrade() {
    echo "Raye installs do not perform a full system upgrade." >&2
    return 0
}

pm_upgrade_quickshell() {
    sudo apt-get install -y --no-install-recommends quickshell
}

pm_remove_pkg() {
    sudo apt-get remove -y "$(pm_resolve_name "$1")" >/dev/null 2>&1 || true
}

pm_remove_conflicting_pkg() {
    # quickshell-git is not a conflicting package on Debian-family systems.
    return 0
}

pm_enable_display_manager() { return 0; }
pm_disable_display_manager() { return 0; }
