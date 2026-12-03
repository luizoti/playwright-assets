#!/usr/bin/env bash
set -Eeuo pipefail

readonly CHROMIUM_REVISION="1228"
readonly CHROMIUM_VERSION="149.0.7827.55"
readonly FFMPEG_REVISION="1011"

fail() {
  printf 'download-browser: %s\n' "$*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "required command not found: $1"
}

trim_trailing_slash() {
  local value="$1"
  while [[ "$value" == */ ]]; do
    value="${value%/}"
  done
  printf '%s' "$value"
}

assert_https_url() {
  local url="$1"
  local label="${2:-url}"

  [[ -n "$url" ]] || fail "$label is empty"
  [[ "$url" == https://* ]] || fail "$label must use HTTPS: ${url%%\?*}"
  [[ "$url" != https://*@* ]] || fail "$label must not contain userinfo/token: ${url%%\?*}"
  [[ "$url" != *$'\n'* && "$url" != *$'\r'* ]] || fail "$label contains a newline"
}

validate_archive_entry() {
  local entry="$1"

  [[ -n "$entry" ]] || return 0
  [[ "$entry" != /* ]] || fail "absolute path in archive: $entry"
  [[ "$entry" != *\\* ]] || fail "backslash path in archive: $entry"
  [[ "$entry" != *..* ]] || fail "path traversal in archive: $entry"
  [[ "$entry" != *$'\n'* && "$entry" != *$'\r'* ]] || fail "newline in archive entry"
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  else
    shasum -a 256 "$1" | awk '{ print $1 }'
  fi
}

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)

artifacts_dir="${PLAYWRIGHT_ASSETS_ARTIFACTS_DIR:-$repo_root/artifacts}"
sha256sums_path="${PLAYWRIGHT_ASSETS_SHA256SUMS:-$repo_root/SHA256SUMS}"

browser_arg="${1:-}"
platform_arg="${2:-}"
output_root="${3:-${PLAYWRIGHT_BROWSERS_PATH:-${PLAYWRIGHT_ASSETS_HOME:-$HOME/.cache/playwright-assets}/ms-playwright}}"

if [[ -z "$browser_arg" ]]; then
  fail "usage: download-browser.sh <chromium|chromium-headless-shell|ffmpeg> <linux64|win64> [output-root]"
fi

case "$browser_arg" in
  chromium|chromium-1228)
    browser_name="chromium"
    browser_dir="chromium-1228"
    ;;
  chromium-headless-shell|chromium_headless_shell|chromium-headless-shell-1228|chromium_headless_shell-1228)
    browser_name="chromium-headless-shell"
    browser_dir="chromium_headless_shell-1228"
    ;;
  ffmpeg|ffmpeg-1011)
    browser_name="ffmpeg"
    browser_dir="ffmpeg-1011"
    ;;
  *) fail "unsupported browser: $browser_arg" ;;
esac

if [[ -z "$platform_arg" ]]; then
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64|Linux-amd64) platform_arg="linux64" ;;
    MINGW*-x86_64|MSYS*-x86_64|CYGWIN*-x86_64) platform_arg="win64" ;;
    *) fail "pass platform linux64 or win64" ;;
  esac
fi

case "$platform_arg" in
  linux64|linux) platform="linux64" ;;
  win64|win32_x64|win-x64|windows|win) platform="win64" ;;
  *) fail "unsupported platform: $platform_arg; this pinned repo ships linux64/win64 browser artifacts" ;;
esac

case "$browser_name" in
  chromium)
    if [[ "$platform" == "linux64" ]]; then
      artifact_name="chrome-linux64.zip"
      executable_rel="chrome-linux64/chrome"
    else
      artifact_name="chrome-win64.zip"
      executable_rel="chrome-win64/chrome.exe"
    fi
    ;;
  chromium-headless-shell)
    if [[ "$platform" == "linux64" ]]; then
      artifact_name="chrome-headless-shell-linux64.zip"
      executable_rel="chrome-headless-shell-linux64/chrome-headless-shell"
    else
      artifact_name="chrome-headless-shell-win64.zip"
      executable_rel="chrome-headless-shell-win64/chrome-headless-shell.exe"
    fi
    ;;
  ffmpeg)
    if [[ "$platform" == "linux64" ]]; then
      artifact_name="ffmpeg-linux.zip"
      executable_rel="ffmpeg-linux"
    else
      artifact_name="ffmpeg-win64.zip"
      executable_rel="ffmpeg-win64.exe"
    fi
    ;;
  *) fail "unsupported browser: $browser_name" ;;
esac

if [[ "$browser_name" == "ffmpeg" ]]; then
  source_rel="$browser_dir/$artifact_name"
else
  source_rel="$browser_dir/$platform/$artifact_name"
fi

artifact_key="artifacts/browsers/$source_rel"
local_artifact="$artifacts_dir/browsers/$source_rel"

download_host="${PLAYWRIGHT_DOWNLOAD_HOST:-}"
download_host=$(trim_trailing_slash "$download_host")

if [[ -n "$download_host" ]]; then
  assert_https_url "$download_host" "PLAYWRIGHT_DOWNLOAD_HOST"
  source_url="$download_host/$source_rel"
else
  if [[ "$browser_name" == "ffmpeg" ]]; then
    if [[ "$platform" == "linux64" ]]; then
      source_url="https://cdn.playwright.dev/dbazure/download/playwright/builds/ffmpeg/$FFMPEG_REVISION/ffmpeg-linux.zip"
    else
      source_url="https://cdn.playwright.dev/dbazure/download/playwright/builds/ffmpeg/$FFMPEG_REVISION/ffmpeg-win64.zip"
    fi
  else
    if [[ "$platform" == "linux64" ]]; then
      official_platform="linux64"
    else
      official_platform="win64"
    fi
    case "$browser_name" in
      chromium)
        if [[ "$platform" == "linux64" ]]; then
          official_artifact="chrome-linux64.zip"
        else
          official_artifact="chrome-win64.zip"
        fi
        ;;
      chromium-headless-shell)
        if [[ "$platform" == "linux64" ]]; then
          official_artifact="chrome-headless-shell-linux64.zip"
        else
          official_artifact="chrome-headless-shell-win64.zip"
        fi
        ;;
    esac
    source_url="https://cdn.playwright.dev/builds/cft/$CHROMIUM_VERSION/$official_platform/$official_artifact"
  fi
fi

assert_https_url "$source_url" "browser source URL"

need_cmd curl
need_cmd unzip
need_cmd awk
need_cmd grep
need_cmd mkdir
need_cmd mktemp
need_cmd cp
need_cmd rm
need_cmd chmod
if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
  fail "required command not found: sha256sum or shasum"
fi

[[ -f "$sha256sums_path" ]] || fail "SHA256SUMS not found: $sha256sums_path"
[[ "$output_root" != "/" ]] || fail "refusing to use / as output root"

expected_sha256=$(awk -v key="$artifact_key" '$2 == key { print $1; exit }' "$sha256sums_path")
[[ "$expected_sha256" =~ ^[0-9a-fA-F]{64}$ ]] || fail "no real SHA256 checksum for $artifact_key in $sha256sums_path"

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

archive="$tmp_dir/$artifact_name"
if [[ -f "$local_artifact" ]]; then
  cp -- "$local_artifact" "$archive"
else
  curl --fail --silent --show-error --location \
    --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --retry 3 --retry-all-errors \
    --output "$archive" "$source_url"
fi

actual_sha256=$(sha256_file "$archive")
if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  fail "checksum mismatch for $artifact_name: expected $expected_sha256, got $actual_sha256"
fi

while IFS= read -r entry; do
  validate_archive_entry "$entry"
done < <(unzip -Z1 "$archive")
if unzip -Z -v "$archive" | grep -qiE 'symlink|symbolic link'; then
  fail "symlinks are not allowed in browser archive"
fi

extract_dir="$tmp_dir/extract"
mkdir -p "$extract_dir"
unzip -q "$archive" -d "$extract_dir"

output_dir="$output_root/$browser_dir"
tmp_output="$tmp_dir/output"
mkdir -p "$tmp_output"
cp -R "$extract_dir"/. "$tmp_output"/

# Keep Playwright layout; executable bit is explicit on Unix-like hosts.
if [[ -f "$tmp_output/$executable_rel" ]]; then
  chmod 755 "$tmp_output/$executable_rel" 2>/dev/null || true
fi

rm -rf "$output_dir"
mkdir -p "$(dirname -- "$output_dir")"
mv "$tmp_output" "$output_dir"

printf '%s\n' "$output_dir"
