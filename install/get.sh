#!/usr/bin/env bash
set -e

main() {
    local slug="${REPO_SLUG:-mrmariixx/serpantinum-Raye}"
    local branch="${SERPANTINUM_BRANCH:-master}"
    local dir
    dir="$(mktemp -d)"
    trap 'rm -rf "$dir"' EXIT
    REPO_SLUG="$slug"
    export REPO_SLUG
    curl -fsSL "https://raw.githubusercontent.com/${slug}/${branch}/install/install.sh" -o "$dir/install.sh"
    if [ -t 0 ]; then
        bash "$dir/install.sh" "$@"
    elif [ -r /dev/tty ] && (exec </dev/tty) 2>/dev/null; then
        bash "$dir/install.sh" "$@" < /dev/tty
    else
        bash "$dir/install.sh" "$@"
    fi
}

main "$@"
