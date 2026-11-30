#!/usr/bin/env bash
# Rewrite sources.json from Proton's Pass CLI release manifest (versions.json).
# Trust chain: HTTPS (proton.me) -> versions.json -> SHA-256 of the binary ->
# the binary itself (ELF architecture and the version string it embeds).
# Proton publishes no signatures for the CLI binaries, so TLS to proton.me is
# the only anchor. To limit the damage of a bad manifest, this also refuses
# version downgrades, a pinned version whose checksum changed, and URLs
# outside Proton's download directory.
# Only the stable channel (versions.json, not versions.<channel>.json) is read.
# Needs: curl, jq, sha256sum, od, grep, GNU sort.
set -euo pipefail
# Keep errexit inside $(...) too; entry runs in a substitution.
shopt -s inherit_errexit

# Work from the repo root whatever the caller's cwd.
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.."

manifest_url=https://proton.me/download/pass-cli/versions.json
download_prefix=https://proton.me/download/pass-cli/
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

die() {
  echo "update-sources: $*" >&2
  exit 1
}

# Query the current sources.json. A missing file means a fresh start; an
# unreadable one is an error, so it can't silently skip the downgrade check.
pinned() {
  [[ -e sources.json ]] || return 0
  jq "$@" sources.json || die "cannot read sources.json"
}

curl -fsSL --proto '=https' --tlsv1.2 "$manifest_url" -o "$work/versions.json" ||
  die "could not download $manifest_url"

[[ "$(jq '.formatVersion' "$work/versions.json")" == 1 ]] ||
  die "unsupported versions.json formatVersion: $(jq -c '.formatVersion' "$work/versions.json")"

# SC2016: the single-quoted $vars are jq variables.
# shellcheck disable=SC2016
entry() { # nix-system manifest-arch elf-machine
  local latest version url sha256 current newest pinned_sha256 bin machine

  # The manifest carries a single release: its version and, per OS/arch, the
  # binary URL and SHA-256.
  latest=$(jq -r --arg arch "$2" '
    .passCliVersions
    | select(.version | type == "string" and test("^[0-9]+(\\.[0-9]+)+$"))
    | .urls.linux[$arch] as $file
    | select($file != null)
    | "\(.version) \($file.url) \($file.hash)"
  ' "$work/versions.json") || die "unexpected versions.json layout"
  [[ -n "$latest" ]] || die "no linux/$2 release in versions.json"
  read -r version url sha256 <<<"$latest"

  [[ "$url" == "${download_prefix}${version}/pass-cli-linux-$2" ]] ||
    die "unexpected download URL for $version: $url"
  [[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || die "bad SHA-256 for $version: $sha256"

  current=$(pinned -r --arg sys "$1" '.[$sys].version // empty')
  if [[ -n "$current" ]]; then
    newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)
    [[ "$newest" == "$version" ]] || die "refusing downgrade on $1: $current -> $version"
  fi

  # A release is never rebuilt under the same version; if the checksum moved,
  # stop and let a human look rather than follow it.
  pinned_sha256=$(pinned -r --arg sys "$1" --arg v "$version" \
    'if .[$sys].version == $v then .[$sys].sha256 // empty else empty end')
  if [[ -n "$pinned_sha256" ]]; then
    [[ "$pinned_sha256" == "$sha256" ]] ||
      die "checksum of the pinned $version changed upstream: $pinned_sha256 -> $sha256"
  else
    # New release: download it once to check the binary matches the manifest.
    bin=$work/pass-cli
    curl -fsSL --proto '=https' --tlsv1.2 "$url" -o "$bin" || die "could not download $url"
    echo "$sha256  $bin" | sha256sum --check --quiet || die "$url does not match its SHA-256"
    # ELF magic, then e_machine (little-endian 16-bit at offset 18).
    [[ "$(od -An -tx1 -N4 "$bin" | tr -d ' ')" == 7f454c46 ]] || die "$url is not an ELF binary"
    machine=$(od -An -tx1 -j18 -N2 "$bin" | tr -d ' ')
    [[ "$machine" == "$3" ]] || die "$url has ELF machine $machine, expected $3"
    # The CLI reports its version as `<version> (<commit>)`.
    grep -qaE "(^|[^0-9.])${version//./\\.} \([0-9a-f]{7,40}\)" "$bin" ||
      die "$url does not embed version $version"
    rm -f "$bin"
  fi

  jq -n --arg sys "$1" --arg version "$version" --arg url "$url" --arg sha256 "$sha256" \
    '{($sys): {$version, $url, $sha256}}'
}

# Build into the work dir: entry() reads the current sources.json, and a
# failure must leave it untouched.
{
  entry x86_64-linux x86_64 3e00
  entry aarch64-linux aarch64 b700
} | jq -s --sort-keys 'add' >"$work/sources.json"

# Both architectures must be on the same release.
[[ "$(jq '[.[].version] | unique | length' "$work/sources.json")" == 1 ]] ||
  die "architectures disagree on the version: $(jq -c 'map_values(.version)' "$work/sources.json")"

mv "$work/sources.json" sources.json
