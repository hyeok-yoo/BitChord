#!/usr/bin/env bash
# Publishes distribution/ as a release of this fork, then closes the build
# issues a successful run has answered.
#
# Needs: VERSION_NAME, VERSION_CODE, CERT_SHA256, UPSTREAM_REF, UPSTREAM_SHA,
# CUSTOM_SHA, BUILD_KEY, and GH_REPO pointing at this fork.

set -euo pipefail
. "$(dirname "$0")/common.sh"
stage publish

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${1:-distribution}"
: "${GH_REPO:?GH_REPO must name this fork, or gh may publish to upstream}"

# The key is the tail of the tag: plan.sh finds a finished build by it.
TAG="v${VERSION_NAME}-custom-${GITHUB_RUN_NUMBER:-0}-${BUILD_KEY}"
TITLE="BitChord v${VERSION_NAME} Custom (#${GITHUB_RUN_NUMBER:-0})"

NOTES="$STATE_DIR/release-notes.md"
{
  printf '## BitChord Custom Release (`%s`)\n\n' "$TAG"
  printf -- '- **Package ID**: `com.music.bitchord`, version %s (%s)\n' "$VERSION_NAME" "$VERSION_CODE"
  printf -- '- **Upstream**: `%s@%s` (`%s`)\n' "$UPSTREAM_REPO" "$UPSTREAM_REF" "${UPSTREAM_SHA:0:8}"
  printf -- '- **Custom patches**: `%s`\n' "${CUSTOM_SHA:0:8}"
  printf -- '- **Signing certificate SHA-256**: `%s`\n\n' "$CERT_SHA256"
  cat "$ROOT/custom/PATCHES.md"
} > "$NOTES"

if gh release view "$TAG" > /dev/null 2>&1; then
  # A re-run of a job that got as far as creating the release.
  gh release upload "$TAG" "$OUT_DIR"/* --clobber
  gh release edit "$TAG" --title "$TITLE" --notes-file "$NOTES" --latest
else
  # The tag sits on the custom commit: the merge with upstream exists only in
  # this runner's working tree and is reproducible from the two SHAs above.
  gh release create "$TAG" "$OUT_DIR"/* --target "$CUSTOM_SHA" --latest \
    --title "$TITLE" --notes-file "$NOTES"
fi
summary "- Released: \`$TAG\`"

# Any build issue still open describes a failure this run has moved past.
open_build_issues |
  while read -r number; do
    gh issue close "$number" --comment "Fixed: released as \`$TAG\`." || true
  done
