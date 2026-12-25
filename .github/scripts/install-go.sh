#!/usr/bin/env bash
# Download, verify against a pinned official SHA-256, and install Go into $RUNNER_TEMP/go.
set -Eeuo pipefail

readonly GO_VERSION='1.26.12'
readonly GO_ARCHIVE="go${GO_VERSION}.linux-amd64.tar.gz"
readonly GO_SHA256='625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f'
readonly GO_URL="https://go.dev/dl/${GO_ARCHIVE}"

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
target_root=${RUNNER_TEMP:-}
[[ -n "$target_root" && -d "$target_root" ]] || {
  echo '::error::RUNNER_TEMP must point to an existing directory.' >&2
  exit 2
}
dest="$target_root/go"

if [[ -x "$dest/bin/go" ]] && [[ "$("$dest/bin/go" env GOVERSION 2>/dev/null || true)" == "go${GO_VERSION}" ]]; then
  if [[ -n "${GITHUB_PATH:-}" ]]; then
    printf '%s\n' "$dest/bin" >>"$GITHUB_PATH"
  fi
  "$dest/bin/go" version
  exit 0
fi

work=$(mktemp -d "${target_root}/install-go.XXXXXXXX")
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

archive="$work/$GO_ARCHIVE"
bash "$here/ci-fetch.sh" "$GO_URL" "$archive" >/dev/null

if ! printf '%s  %s\n' "$GO_SHA256" "$archive" | sha256sum -c -; then
  echo "::error::SHA-256 verification failed for ${GO_ARCHIVE}" >&2
  exit 1
fi

mkdir -p "$work/stage"
tar -xzf "$archive" -C "$work/stage"
[[ -x "$work/stage/go/bin/go" ]] || {
  echo '::error::Extracted Go archive is missing go/bin/go' >&2
  exit 1
}
installed_version=$("$work/stage/go/bin/go" env GOVERSION)
if [[ "$installed_version" != "go${GO_VERSION}" ]]; then
  echo "::error::Expected Go toolchain go${GO_VERSION}, got ${installed_version}" >&2
  exit 1
fi

rm -rf -- "$dest"
mv -- "$work/stage/go" "$dest"

if [[ -n "${GITHUB_PATH:-}" ]]; then
  printf '%s\n' "$dest/bin" >>"$GITHUB_PATH"
fi
"$dest/bin/go" version
