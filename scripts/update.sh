#!/usr/bin/env bash
set -euo pipefail

sourcesFile="${1:-$PWD/sources.json}"
if [ ! -f "$sourcesFile" ]; then
  echo "Error: sources file not found at $sourcesFile" >&2
  exit 1
fi

mirrors=(
  "https://nexpath.vip"
  "https://nexpath.love"
  "https://nexpath.tv"
  "https://nexpath.mov"
  "https://nexpath.you"
  "https://nexpath.club"
)

releaseJson=""
usedMirror=""
for baseUrl in "${mirrors[@]}"; do
  candidateJson=""
  if candidateJson="$(curl -fsSL --max-time 15 "${baseUrl}/api/public/releases" 2>/dev/null)"; then
    if printf '%s' "$candidateJson" | jq -e '.code == 0 and (.data | type == "array")' >/dev/null 2>&1; then
      releaseJson="$candidateJson"
      usedMirror="$baseUrl"
      break
    fi
  fi
done

if [ -z "$releaseJson" ]; then
  echo "Error: failed to fetch release metadata from all NexPath mirrors." >&2
  exit 1
fi

linuxEntry="$(printf '%s' "$releaseJson" | jq -c 'first(.data[] | select(.platform == "linux-desktop"))')"
if [ -z "$linuxEntry" ] || [ "$linuxEntry" = "null" ]; then
  echo "Error: no linux-desktop entry found in ${usedMirror}/api/public/releases" >&2
  exit 1
fi

upstreamVersion="$(printf '%s' "$linuxEntry" | jq -r '.version // empty')"
build="$(printf '%s' "$linuxEntry" | jq -r '(.build_str // (.build // empty | tostring))')"
downloadUrl="$(printf '%s' "$linuxEntry" | jq -r '.download_url // empty')"
changelog="$(printf '%s' "$linuxEntry" | jq -r '.changelog // ""')"

if [ -z "$upstreamVersion" ] || [ -z "$build" ] || [ -z "$downloadUrl" ]; then
  echo "Error: incomplete linux-desktop metadata: $linuxEntry" >&2
  exit 1
fi

case "$downloadUrl" in
  *.deb) ;;
  *)
    echo "Error: expected a .deb download URL, got: $downloadUrl" >&2
    exit 1
    ;;
esac

newVersion="${upstreamVersion}-${build}"
oldVersion="$(jq -r '.version // empty' "$sourcesFile")"
oldUrl="$(jq -r '.url // empty' "$sourcesFile")"

writeGithubOutput() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    local updated="$1"
    {
      echo "updated=$updated"
      echo "old_version=$oldVersion"
      echo "new_version=$newVersion"
      echo "url=$downloadUrl"
      if [ "$updated" = "true" ]; then
        local eofMarker
        eofMarker="EOF_CHANGELOG_$$_${RANDOM}"
        echo "changelog<<${eofMarker}"
        printf '%s\n' "$changelog"
        echo "${eofMarker}"
      fi
    } >> "$GITHUB_OUTPUT"
  fi
}

if [ "$newVersion" = "$oldVersion" ] && [ "$downloadUrl" = "$oldUrl" ]; then
  echo "NexPath is already up to date (${oldVersion})"
  writeGithubOutput "false"
  exit 0
fi

echo "Prefetching ${downloadUrl}..."
newHash="$(nix store prefetch-file --json "$downloadUrl" | jq -r '.hash // empty')"
if [ -z "$newHash" ]; then
  echo "Error: failed to compute SRI hash for $downloadUrl" >&2
  exit 1
fi

tmpFile="$(mktemp "$(dirname "$sourcesFile")/.sources.json.XXXXXX")"
trap 'rm -f "$tmpFile"' EXIT

jq -n \
  --arg version "$newVersion" \
  --arg upstreamVersion "$upstreamVersion" \
  --arg build "$build" \
  --arg url "$downloadUrl" \
  --arg hash "$newHash" \
  '{
    version: $version,
    upstreamVersion: $upstreamVersion,
    build: $build,
    url: $url,
    hash: $hash
  }' > "$tmpFile"

mv -f "$tmpFile" "$sourcesFile"
echo "Updated NexPath: ${oldVersion} -> ${newVersion}"
writeGithubOutput "true"
