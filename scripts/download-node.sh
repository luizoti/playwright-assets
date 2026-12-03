#!/usr/bin/env bash
set -Eeuo pipefail

readonly NODE_VERSION="24.18.0"
readonly PLAYWRIGHT_VERSION="1.61.1"

fail() {
  printf 'download-node: %s\n' "$*" >&2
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

os_arg="${1:-}"
arch_arg="${2:-}"
output_dir="${3:-${PLAYWRIGHT_DRIVER_PATH:-${PLAYWRIGHT_ASSETS_HOME:-$HOME/.cache/playwright-assets}/ms-playwright-go/$PLAYWRIGHT_VERSION}}"

if [[ -z "$os_arg" ]]; then
  case "$(uname -s)" in
    Linux) os_arg="linux" ;;
    Darwin) os_arg="mac" ;;
    MINGW*|MSYS*|CYGWIN*) os_arg="windows" ;;
    *) fail "unsupported OS; use provision.ps1 on Windows or pass linux/windows" ;;
  esac
fi

if [[ -z "$arch_arg" ]]; then
  case "$(uname -m)" in
    x86_64|amd64) arch_arg="amd64" ;;
    arm64|aarch64) arch_arg="arm64" ;;
    *) fail "unsupported architecture: $(uname -m); pass amd64 or arm64" ;;
  esac
fi

case "$os_arg" in
  linux|linux64) node_os="linux" ;;
  windows|win|win32|win64|win32_x64) node_os="win" ;;
  mac|darwin) node_os="darwin" ;;
  *) fail "unsupported Node OS: $os_arg" ;;
esac

case "$arch_arg" in
  amd64|x64|x86_64) node_arch="x64" ;;
  arm64|aarch64) node_arch="arm64" ;;
  *) fail "unsupported Node architecture: $arch_arg" ;;
esac

case "$node_os" in
  linux)
    if [[ "$node_arch" == "x64" ]]; then
      artifact="node-v$NODE_VERSION-linux-x64.tar.gz"
      artifact_key="artifacts/node/node-v$NODE_VERSION-linux-x64.tar.gz"
    else
      artifact="node-v$NODE_VERSION-linux-arm64.tar.gz"
      artifact_key="artifacts/node/node-v$NODE_VERSION-linux-arm64.tar.gz"
    fi
    archive_dir="node-v$NODE_VERSION-linux-$node_arch"
    entry="$archive_dir/bin/node"
    ext="tar.gz"
    bin_name="node"
    ;;
  win)
    if [[ "$node_arch" != "x64" ]]; then
      fail "this repo pins Windows Node as win-x64 only"
    fi
    artifact="node-v$NODE_VERSION-win-x64.zip"
    artifact_key="artifacts/node/node-v$NODE_VERSION-win-x64.zip"
    archive_dir="node-v$NODE_VERSION-win-x64"
    entry="$archive_dir/node.exe"
    ext="zip"
    bin_name="node.exe"
    ;;
  darwin)
    # Node itself is pinned; full browser provisioning remains Linux + Windows.
    if [[ "$node_arch" == "x64" ]]; then
      artifact="node-v$NODE_VERSION-darwin-x64.tar.gz"
    else
      artifact="node-v$NODE_VERSION-darwin-arm64.tar.gz"
    fi
    artifact_key="artifacts/node/$artifact"
    archive_dir="${artifact%.tar.gz}"
    entry="$archive_dir/bin/node"
    ext="tar.gz"
    bin_name="node"
    ;;
  *) fail "unsupported Node OS: $node_os" ;;
esac

node_mirror="${NODE_MIRROR:-https://nodejs.org/dist}"
node_mirror=$(trim_trailing_slash "$node_mirror")
source_url="$node_mirror/v$NODE_VERSION/$artifact"
local_artifact="$artifacts_dir/node/$artifact"

need_cmd curl
need_cmd awk
need_cmd grep
need_cmd mkdir
need_cmd mktemp
need_cmd mv
need_cmd rm
need_cmd chmod
if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
  fail "required command not found: sha256sum or shasum"
fi
if [[ "$ext" == "tar.gz" ]]; then
  need_cmd tar
else
  need_cmd unzip
  need_cmd tar
fi

[[ -f "$sha256sums_path" ]] || fail "SHA256SUMS not found: $sha256sums_path"
[[ "$output_dir" != "/" ]] || fail "refusing to use / as output directory"
assert_https_url "$node_mirror" "NODE_MIRROR"
assert_https_url "$source_url" "Node source URL"

expected_sha256=$(awk -v key="$artifact_key" '$2 == key { print $1; exit }' "$sha256sums_path")
[[ "$expected_sha256" =~ ^[0-9a-fA-F]{64}$ ]] || fail "no real SHA256 checksum for $artifact_key in $sha256sums_path"

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

archive="$tmp_dir/$artifact"
if [[ -f "$local_artifact" ]]; then
  need_cmd cp
  cp -- "$local_artifact" "$archive"
else
  curl --fail --silent --show-error --location \
    --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --retry 3 --retry-all-errors \
    --output "$archive" "$source_url"
fi

actual_sha256=$(sha256_file "$archive")
if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  fail "checksum mismatch for $artifact: expected $expected_sha256, got $actual_sha256"
fi

if [[ "$ext" == "tar.gz" ]]; then
  while IFS= read -r archive_entry; do
    validate_archive_entry "$archive_entry"
  done < <(tar -tzf "$archive")
  # Only extract one known file to stdout; Node ships npm/npx/corepack symlinks elsewhere.
  tar -tf "$archive" | grep -Fx "$entry" >/dev/null || fail "Node archive did not contain $entry"
else
  while IFS= read -r archive_entry; do
    validate_archive_entry "$archive_entry"
  done < <(unzip -Z1 "$archive")
  if unzip -Z -v "$archive" | grep -qiE 'symlink|symbolic link'; then
    fail "symlinks are not allowed in Node archive"
  fi
  unzip -Z1 "$archive" | grep -Fx "$entry" >/dev/null || fail "Node archive did not contain $entry"
fi

mkdir -p "$output_dir"
tmp_node="$tmp_dir/$bin_name"
if [[ "$ext" == "tar.gz" ]]; then
  tar -xOf "$archive" "$entry" > "$tmp_node"
else
  unzip -p "$archive" "$entry" > "$tmp_node"
fi

if [[ "$bin_name" == "node" ]]; then
  chmod 755 "$tmp_node"
fi

mv -f "$tmp_node" "$output_dir/$bin_name"
printf '%s\n' "$output_dir/$bin_name"
