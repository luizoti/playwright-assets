#!/usr/bin/env bash
set -Eeuo pipefail

readonly PLAYWRIGHT_VERSION="1.61.1"
readonly NODE_VERSION="24.18.0"

fail() {
  printf 'provision: %s\n' "$*" >&2
  exit 1
}

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

case "$(uname -s)" in
  Linux) host_os="linux" ;;
  Darwin) host_os="mac" ;;
  MINGW*|MSYS*|CYGWIN*) host_os="windows" ;;
  *) fail "unsupported OS: $(uname -s); use provision.ps1 on Windows" ;;
esac

case "$(uname -m)" in
  x86_64|amd64) host_arch="amd64" ;;
  arm64|aarch64) host_arch="arm64" ;;
  *) fail "unsupported architecture: $(uname -m)" ;;
esac

if [[ "$host_os" == "windows" ]]; then
  fail "use scripts/provision.ps1 on Windows"
fi

playwright_assets_home="${PLAYWRIGHT_ASSETS_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/playwright-assets}"
driver_dir="${PLAYWRIGHT_DRIVER_PATH:-$playwright_assets_home/ms-playwright-go/$PLAYWRIGHT_VERSION}"
browser_root="${PLAYWRIGHT_BROWSERS_PATH:-$playwright_assets_home/ms-playwright}"

provision_mode="${PLAYWRIGHT_ASSETS_PROVISION:-}"
mkdir -p "$playwright_assets_home"

if [[ "$provision_mode" == "off" ]]; then
  [[ -f "$driver_dir/package/cli.js" ]] || fail "offline cache incomplete: missing $driver_dir/package/cli.js"
  if [[ "$host_os" == "mac" ]]; then
    [[ -x "$driver_dir/node" || -f "$driver_dir/node" ]] || fail "offline cache incomplete: missing $driver_dir/node"
  else
    [[ -x "$driver_dir/node" || -f "$driver_dir/node" ]] || fail "offline cache incomplete: missing $driver_dir/node"
  fi
  if [[ "$host_os" == "linux" ]]; then
    [[ -f "$browser_root/chromium-1228/chrome-linux64/chrome" || -f "$browser_root/chromium-1228/chrome" ]] || fail "offline cache incomplete: missing chromium-1228"
    [[ -f "$browser_root/chromium_headless_shell-1228/chrome-headless-shell-linux64/chrome-headless-shell" || -f "$browser_root/chromium_headless_shell-1228/chrome-headless-shell" ]] || fail "offline cache incomplete: missing chromium_headless_shell-1228"
    [[ -f "$browser_root/ffmpeg-1011/ffmpeg-linux" ]] || fail "offline cache incomplete: missing ffmpeg-1011/ffmpeg-linux"
    mkdir -p "$browser_root/.links"
  fi
  printf 'offline cache complete; no downloads\n'
  exit 0
fi

# Full browser provisioning is Linux x64 + Windows x64. macOS gets driver + Node only.
if [[ "$host_os" == "linux" && "$host_arch" != "amd64" ]]; then
  fail "full browser provisioning requires Linux x64; Node-only arm64 is available via download-node.sh"
fi

"$script_dir/download-playwright-core.sh" "$driver_dir"
"$script_dir/download-node.sh" "$host_os" "$host_arch" "$driver_dir"

if [[ "$host_os" == "linux" ]]; then
  "$script_dir/download-browser.sh" chromium linux64 "$browser_root"
  "$script_dir/download-browser.sh" chromium-headless-shell linux64 "$browser_root"
  "$script_dir/download-browser.sh" ffmpeg linux64 "$browser_root"
  mkdir -p "$browser_root/.links"
  printf 'Chromium cache provisioned in %s\n' "$browser_root"
else
  printf 'macOS: driver + Node provisioned; full Chromium cache not provisioned by this repo\n'
fi

printf 'Playwright %s provisioned in %s\n' "$PLAYWRIGHT_VERSION" "$driver_dir"
printf 'Node %s provisioned as %s\n' "$NODE_VERSION" "$driver_dir/node"
