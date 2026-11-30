#!/usr/bin/env bash
# Exercise tools/resolve_ios_build_number.sh without calling Apple.
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
resolver="$root/tools/resolve_ios_build_number.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail() {
  echo "FAIL: $1" >&2
  exit 1
}

expect_number() {
  local name="$1"
  local expected_name="$2"
  local expected_number="$3"
  shift 3
  local out
  out=$("$@")
  local got_name got_number
  got_name=$(printf '%s\n' "$out" | sed -n 's/^BUILD_NAME=//p')
  got_number=$(printf '%s\n' "$out" | sed -n 's/^BUILD_NUMBER=//p')
  if [[ "$got_name" != "$expected_name" || "$got_number" != "$expected_number" ]]; then
    fail "${name}: expected ${expected_name}+${expected_number}, got ${got_name}+${got_number}"
  fi
  pass=$((pass + 1))
  echo "ok ${name}"
}

write_pubspec() {
  local build="$1"
  cat >"$tmp/pubspec.yaml" <<EOF
name: chorezilla
version: 1.0.6+${build}
EOF
}

# Fake app-store-connect. Behavior is selected with FAKE_MODE.
cat >"$tmp/app-store-connect" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FAKE_LOG}"
action=""
all_versions=0
prev=""
for arg in "$@"; do
  case "$arg" in
    get-latest-app-store-build-number|get-latest-testflight-build-number)
      action="$arg"
      ;;
    --all-versions)
      all_versions=1
      ;;
  esac
  prev="$arg"
done
if [[ "$action" != "get-latest-app-store-build-number" && "$action" != "get-latest-testflight-build-number" ]]; then
  echo "unexpected action: $*" >&2
  exit 9
fi
case "${FAKE_MODE}" in
  both-all)
    if [[ "$all_versions" -ne 1 ]]; then
      echo "expected --all-versions" >&2
      exit 2
    fi
    if [[ "$action" == "get-latest-app-store-build-number" ]]; then
      echo "noise" >&2
      echo 30
    else
      echo 40
    fi
    ;;
  testflight-only)
    if [[ "$action" == "get-latest-app-store-build-number" ]]; then
      echo "no app store build" >&2
      exit 1
    fi
    echo 40
    ;;
  both-fail)
    echo "unavailable" >&2
    exit 1
    ;;
  below-pubspec)
    echo 10
    ;;
  flag-unsupported)
    if [[ "$all_versions" -eq 1 ]]; then
      echo "unrecognized arguments: --all-versions" >&2
      exit 2
    fi
    if [[ "$action" == "get-latest-app-store-build-number" ]]; then
      echo 44
    else
      echo 40
    fi
    ;;
  leading-zero)
    printf '08\n'
    ;;
  duplicate-31)
    echo 31
    ;;
  not-a-number)
    echo "none"
    ;;
  *)
    echo "unknown FAKE_MODE=${FAKE_MODE}" >&2
    exit 9
    ;;
esac
EOF
chmod +x "$tmp/app-store-connect" "$resolver"

export PATH="$tmp:$PATH"
export APP_STORE_APPLE_ID="6760971448"
export APP_STORE_CONNECT_PRIVATE_KEY="secret-do-not-print"
export FAKE_LOG="$tmp/calls.log"

write_pubspec 31

expect_number "pubspec only" 1.0.6 31 \
  bash "$resolver" --pubspec-only --pubspec "$tmp/pubspec.yaml"

FAKE_MODE=both-all
: >"$FAKE_LOG"
expect_number "max of store and testflight plus one" 1.0.6 41 \
  env FAKE_MODE=both-all bash "$resolver" --pubspec "$tmp/pubspec.yaml"
grep -q "get-latest-app-store-build-number" "$FAKE_LOG" || fail "app store command was not run"
grep -q "get-latest-testflight-build-number" "$FAKE_LOG" || fail "testflight command was not run"
grep -q -- "--all-versions" "$FAKE_LOG" || fail "all-versions flag was not passed"
if grep -q "secret-do-not-print" "$FAKE_LOG"; then
  fail "private key was passed to app-store-connect"
fi

expect_number "one lookup failed" 1.0.6 41 \
  env FAKE_MODE=testflight-only bash "$resolver" --pubspec "$tmp/pubspec.yaml"

expect_number "both lookups failed" 1.0.6 31 \
  env FAKE_MODE=both-fail bash "$resolver" --pubspec "$tmp/pubspec.yaml"

expect_number "never below pubspec" 1.0.6 31 \
  env FAKE_MODE=below-pubspec bash "$resolver" --pubspec "$tmp/pubspec.yaml"

expect_number "retry without all-versions" 1.0.6 45 \
  env FAKE_MODE=flag-unsupported bash "$resolver" --pubspec "$tmp/pubspec.yaml"

expect_number "already uploaded pubspec build" 1.0.6 32 \
  env FAKE_MODE=duplicate-31 bash "$resolver" --pubspec "$tmp/pubspec.yaml"

write_pubspec 1
expect_number "decimal leading zero" 1.0.6 9 \
  env FAKE_MODE=leading-zero bash "$resolver" --pubspec "$tmp/pubspec.yaml"
write_pubspec 31

expect_number "non numeric lookup falls back" 1.0.6 31 \
  env FAKE_MODE=not-a-number bash "$resolver" --pubspec "$tmp/pubspec.yaml"

write_pubspec 50
expect_number "pubspec above store" 1.0.6 50 \
  env FAKE_MODE=below-pubspec bash "$resolver" --pubspec "$tmp/pubspec.yaml"

unset APP_STORE_APPLE_ID
expect_number "missing apple id falls back" 1.0.6 50 \
  env FAKE_MODE=both-all bash "$resolver" --pubspec "$tmp/pubspec.yaml"

# The real pubspec in the repo, with no CLI installed.
expect_number "repo pubspec without cli" 1.0.6 31 \
  env PATH="/usr/bin:/bin" APP_STORE_APPLE_ID="6760971448" \
  bash "$resolver" --pubspec "$root/pubspec.yaml"

if bash "$resolver" --pubspec "$tmp/missing.yaml" >/dev/null 2>&1; then
  fail "missing pubspec should fail"
fi
pass=$((pass + 1))
echo "ok missing pubspec fails"

python3 - "$root/codemagic.yaml" "$resolver" <<'PY'
import sys
from pathlib import Path

yaml_path, script_path = sys.argv[1:]
text = Path(yaml_path).read_text()
script = Path(script_path).read_text()

try:
    import yaml
except ImportError:
    yaml = None

if yaml is None:
    # Structural checks still run on the raw file below.
    data = None
else:
    data = yaml.safe_load(text)

required_commands = (
    "get-latest-app-store-build-number",
    "get-latest-testflight-build-number",
)
for command in required_commands:
    if command not in script:
        raise SystemExit(f"resolver is missing {command}")

if "--build-number" not in text or "--build-name" not in text:
    raise SystemExit("codemagic.yaml does not pass the pubspec version to flutter build ipa")
if "resolve_ios_build_number.sh --pubspec-only" not in text:
    raise SystemExit("pull-request build does not stay on the pubspec number")
if "publishing:" in text.split("ios-app-store:", 1)[0].split("ios-pull-request:", 1)[-1]:
    raise SystemExit("pull-request workflow has a publishing section")

if data is not None:
    workflows = data["workflows"]
    pr = workflows["ios-pull-request"]
    release = workflows["ios-app-store"]
    if "publishing" in pr:
        raise SystemExit("parsed pull-request workflow publishes")
    if pr["triggering"]["events"] != ["pull_request"]:
        raise SystemExit(f"unexpected PR events: {pr['triggering']['events']}")
    if release["triggering"]["events"] != ["push"]:
        raise SystemExit(f"release workflow must be push-only: {release['triggering']['events']}")
    if "tag" in release["triggering"]["events"] or "tag_patterns" in release["triggering"]:
        raise SystemExit("a tag must not start a second publish")
    if release["triggering"].get("cancel_previous_builds") is not True:
        raise SystemExit("a newer main push must cancel the previous release build")
    patterns = release["triggering"]["branch_patterns"]
    if patterns != [{"pattern": "main", "include": True, "source": True}]:
        raise SystemExit(f"release branches are not main-only: {patterns}")
    publish = release["publishing"]["app_store_connect"]
    if publish.get("auth") != "integration":
        raise SystemExit("release publish does not use the App Store Connect integration")
    if publish.get("submit_to_testflight") is not False or publish.get("submit_to_app_store") is not False:
        raise SystemExit("release workflow submits a build for review")
    if "APP_STORE_CONNECT_PRIVATE_KEY" in text and "api_key:" in text:
        raise SystemExit("yaml copies the API key into the publish step")

print("ok yaml structure")
PY
pass=$((pass + 1))

echo "${pass} checks passed"
