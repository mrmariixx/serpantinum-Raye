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

cp "$TMP_ROOT/bin/hyprctl" "$TMP_ROOT/hyprctl.ok"
cat > "$TMP_ROOT/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = configerrors ] && echo "Config error in file $XDG_CONFIG_HOME/raye-hyprland/serpantinum.conf at line 3: Invalid dispatcher"
exit 0
EOF
assert_fail "rejects shortcuts that Hyprland does not accept" raye_install_user_integration 2>/dev/null
assert_eq "removes the managed block when Hyprland rejects it" "0" "$(grep -c 'Serpantinum Raye integration' "$user_conf" || true)"
cp "$TMP_ROOT/hyprctl.ok" "$TMP_ROOT/bin/hyprctl"

printf 'before\n# BEGIN Serpantinum Raye integration\nuser data after\n' > "$user_conf"
assert_fail "rejects an incomplete managed block" raye_manage_user_conf remove
assert_eq "preserves the incomplete user.conf" $'before\n# BEGIN Serpantinum Raye integration\nuser data after' "$(cat "$user_conf")"

keybinds="$REPO_ROOT/install/raye-hyprland.conf"
assert_eq "Win+Space opens the launcher" "1" "$(grep -Fxc 'bind = SUPER, SPACE, exec, serpantinum msg toggle launcher' "$keybinds")"
assert_eq "Win+W opens the wallpaper chooser" "1" "$(grep -Fxc 'bind = SUPER, W, exec, serpantinum msg toggle wallpaper' "$keybinds")"
expected_hide_bindings=$'bind = SUPER, D, togglespecialworkspace, serpantinum-minimized\nbind = SUPER, D, movetoworkspace, +0\nbind = SUPER, D, togglespecialworkspace, serpantinum-minimized\nbind = SUPER, D, movetoworkspace, special:serpantinum-minimized\nbind = SUPER, D, togglespecialworkspace, serpantinum-minimized'
actual_hide_bindings="$(grep -F 'bind = SUPER, D,' "$keybinds")"
assert_eq "Win+D uses the Hyprland minimize toggle sequence" "$expected_hide_bindings" "$actual_hide_bindings"
# These two call Raye's shell, which is not running in a Serpantinum session.
assert_eq "Win+F1 no longer calls Raye's shell" "1" "$(grep -Fxc 'unbind = SUPER, F1' "$keybinds")"
assert_eq "Win+Ctrl+F4 no longer calls Raye's shell" "1" "$(grep -Fxc 'unbind = SUPER CTRL, F4' "$keybinds")"
for workspace in {1..9}; do
    assert_eq "Win+Shift+$workspace moves the window to workspace $workspace" "1" "$(grep -Fxc "bind = SUPER SHIFT, $workspace, exec, serpantinum msg workspace $workspace move" "$keybinds")"
done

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

: > "$SESSION_LOG"
assert_ok "--help succeeds" bash "$REPO_ROOT/install/raye-session.sh" --help >/dev/null
assert_fail "an unknown option is refused" bash "$REPO_ROOT/install/raye-session.sh" --disabel 2>/dev/null
assert_eq "--help and unknown options do not touch the session" "" "$(cat "$SESSION_LOG")"

# Raye's shell and its short-lived commands share a process name.
shell_pattern="$(sed -n "s/^RAYE_SHELL_PATTERN='\(.*\)'$/\1/p" "$REPO_ROOT/install/raye-session.sh")"
matches_shell() {
    # pgrep -xf compares the whole command line, arguments joined by spaces.
    printf '%s\n' "$*" | grep -Exq "$shell_pattern"
}
assert_ok "recognises Raye's shell" matches_shell raye-hypr-shell
assert_ok "recognises Raye's shell by its full path" matches_shell /usr/bin/raye-hypr-shell
assert_fail "ignores Raye's short-lived commands" matches_shell raye-hypr-shell --toggle shortcuts

# A session in which Raye's shell shows up again after Serpantinum started.
export RAYE_UP="$TMP_ROOT/raye-up" SERPANTINUM_UP="$TMP_ROOT/serpantinum-up" LATE_RESULT="$TMP_ROOT/late-result"
cat > "$TMP_ROOT/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
[ -e "$RAYE_UP" ]
EOF
cat > "$TMP_ROOT/bin/pkill" <<'EOF'
#!/usr/bin/env bash
rm -f "$RAYE_UP"
EOF
cat > "$TMP_ROOT/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
[ "$*" = "dispatch exec raye-hypr-shell" ] && touch "$RAYE_UP"
exit 0
EOF
cat > "$TMP_ROOT/bin/serpantinumd" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = status ]; then
    [ -e "$SERPANTINUM_UP" ]
    exit
fi
touch "$SERPANTINUM_UP" "$RAYE_UP"
sleep 2.5
[ -e "$RAYE_UP" ] && echo "two shells" > "$LATE_RESULT" || echo "one shell" > "$LATE_RESULT"
rm -f "$SERPANTINUM_UP"
exit 1
EOF
chmod +x "$TMP_ROOT/bin/pgrep"
touch "$RAYE_UP"
bash "$REPO_ROOT/install/raye-session.sh" || true
assert_eq "closes a Raye shell that starts late" "one shell" "$(cat "$LATE_RESULT")"
sleep 1.2
assert_ok "Raye's shell comes back and stays when Serpantinum ends" test -e "$RAYE_UP"
rm -f "$TMP_ROOT/bin/pgrep"

RAYE_INSTALL_LOG="$TMP_ROOT/raye-install.log"
raye_require_hyprland_session() { :; }
install_dependencies() { :; }
quickshell_is_current() { return 0; }
install_ski() { :; }
install_audio_daemon() { :; }
install_gamma_daemon() { :; }
install_core_daemon() { :; }
deploy_package() { :; }
get_wallpaper_dir() { printf '%s\n' "$HOME/Pictures/Wallpapers"; }
init_serpantinum_config() { :; }
install_wallpapers() { printf 'install_wallpapers:%s\n' "$1" >> "$RAYE_INSTALL_LOG"; }
raye_install_user_integration() { :; }
get_system_rev() { printf '1\n'; }
write_version_state() { printf 'full_wallpapers:%s\n' "${8:-}" >> "$RAYE_INSTALL_LOG"; }
mkdir -p "$XDG_CONFIG_HOME/serpantinum"
printf '{}\n' > "$XDG_CONFIG_HOME/serpantinum/settings.json"
TARGET_VERSION=test
TARGET_COMMIT=deadbeef
TELEMETRY_ID=''
ENABLE_TELEMETRY=false
INSTALL_STATE=fresh
REQUIRED_PKGS=()
assert_ok "Raye install requests the full wallpaper pack" raye_install_serpantinum "$REPO_ROOT" "" "deadbeef" false
assert_eq "Raye install invokes the full wallpaper downloader" "install_wallpapers:true" "$(grep -F 'install_wallpapers:true' "$RAYE_INSTALL_LOG")"
assert_eq "Raye install records the full wallpaper option" "full_wallpapers:true" "$(grep -F 'full_wallpapers:true' "$RAYE_INSTALL_LOG")"

if [ "$failures" -gt 0 ]; then
    echo "$failures Raye integration assertion(s) failed" >&2
    exit 1
fi
echo "Raye integration tests passed"
