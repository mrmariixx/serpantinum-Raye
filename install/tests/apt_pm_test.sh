#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

failures=0
assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [ "$expected" != "$actual" ]; then
        printf 'FAIL: %s\nexpected: %s\nactual: %s\n' "$label" "$expected" "$actual" >&2
        failures=$((failures + 1))
    fi
}
assert_contains() {
    local label="$1" needle="$2" file="$3"
    if ! grep -Fq "$needle" "$file"; then
        echo "FAIL: $label (missing '$needle')" >&2
        failures=$((failures + 1))
    fi
}

mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/apt-sources"
cat > "$TMP_ROOT/os-release" <<'EOF'
ID=raye
ID_LIKE="ubuntu debian"
EOF
cat > "$TMP_ROOT/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF
cat > "$TMP_ROOT/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >> "$MOCK_APT_LOG"
EOF
cat > "$TMP_ROOT/bin/add-apt-repository" <<'EOF'
#!/usr/bin/env bash
printf 'add-apt-repository %s\n' "$*" >> "$MOCK_APT_LOG"
printf '%s\n' 'deb https://ppa.launchpad.net/avengemedia/danklinux/ubuntu resolute main' > "$MOCK_APT_PPA_FILE"
EOF
cat > "$TMP_ROOT/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
case "${3:-}" in
    quickshell) printf installed ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$TMP_ROOT/bin/"*

export PATH="$TMP_ROOT/bin:$PATH"
export OS_RELEASE_FILE="$TMP_ROOT/os-release"
export MOCK_APT_LOG="$TMP_ROOT/apt.log"
export MOCK_APT_PPA_FILE="$TMP_ROOT/apt-sources/danklinux.list"
export SERPANTINUM_APT_SOURCES_FILE="$TMP_ROOT/apt-sources/sources.list"
export SERPANTINUM_APT_SOURCES_DIR="$TMP_ROOT/apt-sources"
: > "$MOCK_APT_LOG"

source "$REPO_ROOT/install/modules/pm.sh"
assert_eq "detects apt on Raye" apt "$PM_NAME"
assert_eq "maps NetworkManager package" network-manager "$(pm_resolve_name networkmanager)"
assert_eq "maps Qt multimedia QML module" qml6-module-qtmultimedia "$(pm_resolve_name qt6-multimedia)"
assert_eq "reports only missing packages" networkmanager "$(pm_missing_pkgs quickshell networkmanager)"

pm_sync_repos quickshell matugen
pm_sync_repos quickshell matugen
assert_eq "adds DankLinux PPA once" "1" "$(grep -c '^add-apt-repository ' "$MOCK_APT_LOG")"
assert_contains "does not run a full system upgrade" "apt-get update" "$MOCK_APT_LOG"
pm_full_upgrade >/dev/null 2>&1
if grep -Eq 'dist-upgrade|full-upgrade' "$MOCK_APT_LOG"; then
    echo "FAIL: ran a full system upgrade" >&2
    failures=$((failures + 1))
fi

: > "$MOCK_APT_LOG"
pm_sync_repos networkmanager
assert_eq "does not add the PPA for Ubuntu packages" "0" "$(grep -c '^add-apt-repository ' "$MOCK_APT_LOG" || true)"

if [ "$failures" -gt 0 ]; then
    echo "$failures apt package manager assertion(s) failed" >&2
    exit 1
fi
echo "APT package manager tests passed"
