#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        http*) url="$1"; shift ;;
        *) shift ;;
    esac
done
printf '%s\n' "$url" > "$MOCK_URL_LOG"
cat > "$out" <<'INSTALLER'
printf '%s\n' "$REPO_SLUG" > "$MOCK_REPO_LOG"
INSTALLER
EOF
chmod +x "$TMP_ROOT/bin/curl"

export MOCK_URL_LOG="$TMP_ROOT/url.log"
export MOCK_REPO_LOG="$TMP_ROOT/repo.log"
PATH="$TMP_ROOT/bin:$PATH" bash "$REPO_ROOT/install/get.sh"

expected_url="https://raw.githubusercontent.com/mrmariixx/serpantinum-Raye/master/install/install.sh"
actual_url="$(cat "$MOCK_URL_LOG")"
actual_repo="$(cat "$MOCK_REPO_LOG")"
if [ "$actual_url" != "$expected_url" ]; then
    printf 'FAIL: installer URL\nexpected: %s\nactual: %s\n' "$expected_url" "$actual_url" >&2
    exit 1
fi
if [ "$actual_repo" != "mrmariixx/serpantinum-Raye" ]; then
    printf 'FAIL: repository slug\nexpected: %s\nactual: %s\n' "mrmariixx/serpantinum-Raye" "$actual_repo" >&2
    exit 1
fi
echo "Installer bootstrap test passed"
