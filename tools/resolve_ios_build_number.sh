#!/usr/bin/env bash
# Resolve the iOS version name and build number for Codemagic.
#
# Stdout is exactly two lines:
#   BUILD_NAME=1.0.6
#   BUILD_NUMBER=32
#
# The version name is always the pubspec version (the part before +).
# --pubspec-only prints the pubspec build number and does not contact Apple.
# Pull-request builds use that mode.
#
# Release builds use codemagic-cli-tools:
#   app-store-connect get-latest-app-store-build-number
#   app-store-connect get-latest-testflight-build-number
# The build number is one higher than the larger of those two results, and
# it is never lower than the pubspec build number. If both lookups fail, the
# pubspec build number is used.
#
# --all-versions is requested first so the number is the highest build for
# the app. The CLI's default is only the latest build of the highest
# marketing version, which can be lower than a build already uploaded for
# the version in pubspec. If the installed CLI rejects --all-versions, the
# same command is retried without it.
#
# Auth comes from the environment Codemagic already injects for the App
# Store Connect integration (APP_STORE_CONNECT_KEY_IDENTIFIER,
# APP_STORE_CONNECT_ISSUER_ID, APP_STORE_CONNECT_PRIVATE_KEY). Those values
# are never printed.

set -euo pipefail

pubspec_only=0
pubspec_file="pubspec.yaml"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pubspec-only)
      pubspec_only=1
      shift
      ;;
    --pubspec)
      pubspec_file="${2:-}"
      if [[ -z "$pubspec_file" ]]; then
        echo "Missing path after --pubspec" >&2
        exit 2
      fi
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ ! -f "$pubspec_file" ]]; then
  echo "pubspec not found: ${pubspec_file}" >&2
  exit 1
fi

line=$(grep -E '^version:[[:space:]]*[0-9]' "$pubspec_file" || true)
line=${line%%$'\n'*}
line=${line%%#*}
line=$(printf '%s' "$line" | sed -E 's/^version:[[:space:]]*//' | tr -d '[:space:]')

if [[ "$line" != *"+"* ]]; then
  echo "pubspec version must look like 1.0.6+31, got: ${line:-<empty>}" >&2
  exit 1
fi

version_name=${line%%+*}
pubspec_build=${line#*+}

if [[ ! "$version_name" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
  echo "Refusing version name from pubspec: ${version_name}" >&2
  exit 1
fi
if [[ ! "$pubspec_build" =~ ^[0-9]+$ ]]; then
  echo "Refusing pubspec build number: ${pubspec_build}" >&2
  exit 1
fi
pubspec_build=$((10#$pubspec_build))

emit() {
  printf 'BUILD_NAME=%s\nBUILD_NUMBER=%s\n' "$version_name" "$1"
}

if [[ "$pubspec_only" -eq 1 ]]; then
  emit "$pubspec_build"
  exit 0
fi

# Print the integer from a successful command's stdout. Logs stay on stderr.
read_build_number() {
  local stdout_file status number
  stdout_file=$(mktemp)
  set +e
  "$@" >"$stdout_file"
  status=$?
  set -e
  if [[ "$status" -ne 0 ]]; then
    rm -f "$stdout_file"
    return 1
  fi
  number=$(tr -d '\r' <"$stdout_file" | awk '/^[0-9]+$/ {n=$0} END {print n}')
  rm -f "$stdout_file"
  if [[ ! "$number" =~ ^[0-9]+$ ]]; then
    return 1
  fi
  echo $((10#$number))
}

lookup() {
  local label="$1"
  local action="$2"
  local number

  if [[ -z "${APP_STORE_APPLE_ID:-}" ]]; then
    echo "${label}: APP_STORE_APPLE_ID is not set." >&2
    return 1
  fi
  if ! command -v app-store-connect >/dev/null 2>&1; then
    echo "${label}: app-store-connect is not on PATH." >&2
    return 1
  fi

  if number=$(read_build_number app-store-connect --no-color "$action" --platform IOS --all-versions "$APP_STORE_APPLE_ID"); then
    echo "${label}: ${number} (--all-versions)" >&2
    printf '%s\n' "$number"
    return 0
  fi

  echo "${label}: --all-versions lookup failed; retrying without that flag." >&2
  if number=$(read_build_number app-store-connect --no-color "$action" --platform IOS "$APP_STORE_APPLE_ID"); then
    echo "${label}: ${number}" >&2
    printf '%s\n' "$number"
    return 0
  fi

  echo "${label}: lookup failed." >&2
  return 1
}

best=""
consider() {
  local value="$1"
  if [[ -z "$best" || "$value" -gt "$best" ]]; then
    best="$value"
  fi
}

if store=$(lookup "App Store" get-latest-app-store-build-number); then
  consider "$store"
fi
if flight=$(lookup "TestFlight" get-latest-testflight-build-number); then
  consider "$flight"
fi

if [[ -z "$best" ]]; then
  echo "Both App Store Connect build-number lookups failed. Using pubspec build ${pubspec_build}. Apple rejects the upload if that build number was already used." >&2
  emit "$pubspec_build"
  exit 0
fi

next=$((best + 1))
if [[ "$next" -lt "$pubspec_build" ]]; then
  echo "Store build ${best} + 1 is below pubspec build ${pubspec_build}. Using ${pubspec_build}." >&2
  emit "$pubspec_build"
else
  echo "Next iOS build number is ${next} (store max ${best}, pubspec ${pubspec_build}, version ${version_name})." >&2
  emit "$next"
fi
