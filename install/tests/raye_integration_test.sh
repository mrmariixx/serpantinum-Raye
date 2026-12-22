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
assert_ok() {
    local label="$1"
    shift
    if ! "$@"; then
        echo "FAIL: $label" >&2
        failures=$((failures + 1))
    fi
}
assert_fail() {
    local label="$1"
    shift
    if "$@"; then
        echo "FAIL: $label unexpectedly succeeded" >&2
        failures=$((failures + 1))
    fi
}

source "$REPO_ROOT/install/modules/os_release.sh"
source "$REPO_ROOT/install/modules/raye.sh"

cat > "$TMP_ROOT/os-release" <<'EOF'
ID=raye
ID_LIKE="ubuntu debian"
EOF
export OS_RELEASE_FILE="$TMP_ROOT/os-release"

mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/config/raye-hyprland"
cat > "$TMP_ROOT/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$TMP_ROOT/bin/raye-hyprland-config" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${TEST_RAYE_SHELL:-raye}"
EOF
chmod +x "$TMP_ROOT/bin/hyprctl" "$TMP_ROOT/bin/raye-hyprland-config"
export PATH="$TMP_ROOT/bin:$PATH"
export HYPRLAND_INSTANCE_SIGNATURE=test-instance
export XDG_CONFIG_HOME="$TMP_ROOT/config"
export HOME="$TMP_ROOT/home"
mkdir -p "$HOME"

assert_ok "accepts active Raye shell" raye_require_hyprland_session
TEST_RAYE_SHELL=dms
export TEST_RAYE_SHELL
assert_fail "rejects a different Raye shell" raye_require_hyprland_session
TEST_RAYE_SHELL=raye
export TEST_RAYE_SHELL
unset HYPRLAND_INSTANCE_SIGNATURE
assert_fail "rejects invocation outside Hyprland" raye_require_hyprland_session
export HYPRLAND_INSTANCE_SIGNATURE=test-instance

user_conf="$XDG_CONFIG_HOME/raye-hyprland/user.conf"
printf 'general { border_size = 3 }\n' > "$user_conf"
PROJECT_ROOT="$REPO_ROOT"
assert_ok "installs the per-user Raye integration" raye_install_user_integration
assert_eq "keeps user settings" "general { border_size = 3 }" "$(head -n 1 "$user_conf")"
assert_eq "adds one managed block" "1" "$(grep -c '^# BEGIN Serpantinum Raye integration$' "$user_conf")"
assert_eq "sources the Serpantinum bind file" "source = $XDG_CONFIG_HOME/raye-hyprland/serpantinum.conf" "$(grep '^source = ' "$user_conf")"
assert_eq "starts the Raye session wrapper" "exec-once = $HOME/.local/bin/serpantinum-raye-session" "$(grep '^exec-once = ' "$user_conf")"
assert_ok "installs the session wrapper" test -x "$HOME/.local/bin/serpantinum-raye-session"
assert_ok "does not create a separate Hyprland config" test ! -e "$XDG_CONFIG_HOME/hypr"
assert_ok "installs the managed block idempotently" raye_manage_user_conf install
assert_eq "does not duplicate the managed block" "1" "$(grep -c '^# BEGIN Serpantinum Raye integration$' "$user_conf")"
raye_manage_user_conf remove
assert_eq "removes only the managed block" "general { border_size = 3 }" "$(cat "$user_conf")"

printf 'before\n# BEGIN Serpantinum Raye integration\nuser data after\n' > "$user_conf"
assert_fail "rejects an incomplete managed block" raye_manage_user_conf remove
assert_eq "preserves the incomplete user.conf" $'before\n# BEGIN Serpantinum Raye integration\nuser data after' "$(cat "$user_conf")"

cat > "$TMP_ROOT/bin/serpantinumd" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SESSION_LOG"
[ "${1:-}" = status ]
EOF
cat > "$TMP_ROOT/bin/pkill" <<'EOF'
#!/usr/bin/env bash
printf 'pkill %s\n' "$*" >> "$SESSION_LOG"
EOF
cat > "$TMP_ROOT/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
printf 'hyprctl %s\n' "$*" >> "$SESSION_LOG"
EOF
cat > "$TMP_ROOT/bin/raye-hypr-shell" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP_ROOT/bin/serpantinumd" "$TMP_ROOT/bin/pkill" "$TMP_ROOT/bin/hyprctl" "$TMP_ROOT/bin/raye-hypr-shell"
export SESSION_LOG="$TMP_ROOT/session.log"
: > "$SESSION_LOG"
assert_ok "keeps an existing Serpantinum session without restoring Raye" bash "$REPO_ROOT/install/raye-session.sh"
assert_eq "does not start a second Serpantinum daemon" "0" "$(grep -c '^start$' "$SESSION_LOG" || true)"
assert_eq "does not dispatch Raye's shell while Serpantinum is running" "0" "$(grep -c '^hyprctl dispatch exec raye-hypr-shell$' "$SESSION_LOG" || true)"

if [ "$failures" -gt 0 ]; then
    echo "$failures Raye integration assertion(s) failed" >&2
    exit 1
fi
echo "Raye integration tests passed"
