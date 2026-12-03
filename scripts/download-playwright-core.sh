#!/usr/bin/env bash
set -Eeuo pipefail

readonly PLAYWRIGHT_VERSION="1.61.1"
readonly ARTIFACT_NAME="playwright-core-1.61.1.tgz"
readonly ARTIFACT_KEY="artifacts/${ARTIFACT_NAME}"

fail() {
  printf 'download-playwright-core: %s\n' "$*" >&2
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

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)

artifacts_dir="${PLAYWRIGHT_ASSETS_ARTIFACTS_DIR:-$repo_root/artifacts}"
sha256sums_path="${PLAYWRIGHT_ASSETS_SHA256SUMS:-$repo_root/SHA256SUMS}"

output_dir="${1:-${PLAYWRIGHT_DRIVER_PATH:-${PLAYWRIGHT_ASSETS_HOME:-$HOME/.cache/playwright-assets}/ms-playwright-go/$PLAYWRIGHT_VERSION}}"
npm_registry="${PLAYWRIGHT_GO_NPM_REGISTRY:-https://registry.npmjs.org}"
npm_registry=$(trim_trailing_slash "$npm_registry")
source_url="$npm_registry/playwright-core/-/$ARTIFACT_NAME"
local_artifact="$artifacts_dir/$ARTIFACT_NAME"

need_cmd curl
need_cmd tar
need_cmd awk
need_cmd cp
need_cmd mkdir
need_cmd mktemp
need_cmd rm
if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
  fail "required command not found: sha256sum or shasum"
fi

[[ -f "$sha256sums_path" ]] || fail "SHA256SUMS not found: $sha256sums_path"
[[ "$output_dir" != "/" ]] || fail "refusing to use / as output directory"
assert_https_url "$npm_registry" "PLAYWRIGHT_GO_NPM_REGISTRY"
assert_https_url "$source_url" "playwright-core source URL"

expected_sha256=$(awk -v key="$ARTIFACT_KEY" '$2 == key { print $1; exit }' "$sha256sums_path")
[[ "$expected_sha256" =~ ^[0-9a-fA-F]{64}$ ]] || fail "no real SHA256 checksum for $ARTIFACT_KEY in $sha256sums_path"

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  else
    shasum -a 256 "$1" | awk '{ print $1 }'
  fi
}

validate_archive_entry() {
  local entry="$1"

  [[ -n "$entry" ]] || return 0
  [[ "$entry" != /* ]] || fail "absolute path in archive: $entry"
  [[ "$entry" != *\\* ]] || fail "backslash path in archive: $entry"
  [[ "$entry" != *..* ]] || fail "path traversal in archive: $entry"
  [[ "$entry" != *$'\n'* && "$entry" != *$'\r'* ]] || fail "newline in archive entry"
}

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

archive="$tmp_dir/$ARTIFACT_NAME"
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
  fail "checksum mismatch for $ARTIFACT_NAME: expected $expected_sha256, got $actual_sha256"
fi

while IFS= read -r entry; do
  validate_archive_entry "$entry"
done < <(tar -tzf "$archive")

if tar -tvzf "$archive" | awk '$1 ~ /^[lh]/ { found=1 } END { exit(found ? 0 : 1) }'; then
  fail "symlinks/hardlinks are not allowed in playwright-core archive"
fi

extract_dir="$tmp_dir/extract"
mkdir -p "$extract_dir"
tar -xzf "$archive" -C "$extract_dir" --no-same-owner

[[ -f "$extract_dir/package/cli.js" ]] || fail "playwright-core archive did not contain package/cli.js"

mkdir -p "$output_dir"
tmp_package="$tmp_dir/package-out"
mkdir -p "$tmp_package/package"
cp -R "$extract_dir/package/." "$tmp_package/package/"
chmod 755 "$tmp_package/package/cli.js" 2>/dev/null || true

# Replace only the package directory inside the Playwright driver cache.
rm -rf "$output_dir/package"
mv "$tmp_package/package" "$output_dir/package"

printf '%s\n' "$output_dir/package/cli.js"
