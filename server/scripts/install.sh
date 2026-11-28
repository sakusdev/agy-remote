#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Installs the latest agy-connector release of the sakusdev fork into ~/.local/bin. No sudo needed.
#
#   curl -fsSL https://sakus.org/agy | sh
#   curl -fsSL https://sakus.org/agy | sh -s -- --service   # also run it in the background at login
#
# Options:
#   --service        set up a per-user service (systemd --user on Linux, LaunchAgent on macOS)
#   --dir <path>     install somewhere other than ~/.local/bin
#   --version <tag>  install a specific release tag (e.g. connector-20261128-abcdef0) instead of the latest
# Environment: AGY_INSTALL_DIR, AGY_RELEASE_BASE (mirror of the release download folder),
#   AGY_SCRIPTS_BASE (where to fetch install_service.sh from).
#
# Fork note: this fork's releases are NOT signed (the upstream release key belongs to upstream),
# so unlike the upstream installer this script verifies only the release's checksums.txt, which
# catches a damaged or truncated download but proves nothing about who published the release.
set -eu

REPO="sakusdev/agy-remote"
RAW="${AGY_SCRIPTS_BASE:-https://raw.githubusercontent.com/$REPO/main/server/scripts}"
dir="${AGY_INSTALL_DIR:-$HOME/.local/bin}"
tag=""
service=0

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --service) service=1 ;;
    --dir) [ $# -ge 2 ] || die "--dir needs a path"; dir="$2"; shift ;;
    --version) [ $# -ge 2 ] || die "--version needs a tag"; tag="$2"; shift ;;
    -h|--help)
      say "usage: curl -fsSL https://sakus.org/agy | sh -s -- [--service] [--dir PATH] [--version TAG]"
      exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

if command -v curl >/dev/null 2>&1; then
  get() { curl -fsSL --retry 3 -o "$2" "$1"; }
  get_stdout() { curl -fsSL --retry 3 "$1"; }
elif command -v wget >/dev/null 2>&1; then
  get() { wget -q -O "$2" "$1"; }
  get_stdout() { wget -q -O - "$1"; }
else
  die "need curl or wget"
fi

# Releases in this repo mix Android APKs and connector builds; "latest" overall may be an
# Android release, so resolve the newest connector-* tag through the GitHub API.
if [ -n "${AGY_RELEASE_BASE:-}" ]; then
  base="$AGY_RELEASE_BASE"
elif [ -n "$tag" ]; then
  base="https://github.com/$REPO/releases/download/$tag"
else
  tag="$(get_stdout "https://api.github.com/repos/$REPO/releases?per_page=20" \
    | sed -n 's/.*"tag_name": *"\(connector-[^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$tag" ] || die "no connector release found in $REPO"
  base="https://github.com/$REPO/releases/download/$tag"
  say "Latest connector release: $tag"
fi

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=macos ;;
  *) die "unsupported OS $(uname -s); agy-connector runs on Linux and macOS (Windows: https://sakus.org/agy/ps)" ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch=x86_64 ;;
  aarch64|arm64) arch=aarch64 ;;
  *) die "unsupported CPU $(uname -m); releases exist for x86_64 and aarch64" ;;
esac
# A shell running under Rosetta reports x86_64; prefer the native build.
if [ "$os" = macos ] && [ "$arch" = x86_64 ] && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = 1 ]; then
  arch=aarch64
fi
asset="agy-connector-$os-$arch.tar.gz"

if command -v sha256sum >/dev/null 2>&1; then
  digest() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
  digest() { shasum -a 256 "$1" | cut -d' ' -f1; }
elif command -v openssl >/dev/null 2>&1; then
  digest() { openssl dgst -sha256 "$1" | sed 's/.*= *//'; }
else
  die "need sha256sum, shasum or openssl to check the download"
fi

work="$(mktemp -d 2>/dev/null || mktemp -d -t agy-install)"
trap 'rm -rf "$work"' EXIT INT TERM

say "Downloading $asset"
get "$base/$asset" "$work/$asset" || die "download failed: $base/$asset"
get "$base/checksums.txt" "$work/checksums.txt" || die "download failed: $base/checksums.txt"

want="$(awk -v f="$asset" '{ n = $2; sub(/^\*/, "", n); if (n == f) print $1 }' "$work/checksums.txt" | head -n 1)"
[ -n "$want" ] || die "checksums.txt has no entry for $asset"
have="$(digest "$work/$asset")"
[ "$have" = "$want" ] || die "checksum mismatch for $asset (expected $want, got $have)"
say "Checksum OK"

mkdir "$work/unpacked"
tar -xzf "$work/$asset" -C "$work/unpacked" || die "could not unpack $asset"
bin="$work/unpacked/agy-connector"
[ -f "$bin" ] && [ ! -L "$bin" ] || die "$asset does not contain agy-connector"

mkdir -p "$dir"
# Stage next to the target and rename, so a running connector keeps its old file intact.
cp "$bin" "$dir/.agy-connector.new"
chmod 755 "$dir/.agy-connector.new"
mv -f "$dir/.agy-connector.new" "$dir/agy-connector"
say "Installed $dir/agy-connector ($("$dir/agy-connector" --version 2>/dev/null || echo "version unknown"))"

case ":$PATH:" in
  *":$dir:"*) ;;
  *)
    say ""
    say "Warning: $dir is not on your PATH. Add this to your shell profile:"
    say "  export PATH=\"$dir:\$PATH\""
    ;;
esac

if [ "$service" = 1 ]; then
  get "$RAW/install_service.sh" "$work/install_service.sh" || die "could not fetch install_service.sh"
  AGY_CONNECTOR_BIN="$dir/agy-connector" sh "$work/install_service.sh"
else
  say ""
  say "Next: run 'agy-connector pair' and scan the QR code with the AGY Remote app."
  say "To keep it running in the background: curl -fsSL https://sakus.org/agy | sh -s -- --service"
fi
