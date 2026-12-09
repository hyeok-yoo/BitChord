#!/usr/bin/env bash
# Decides what this run builds, if anything.
#
# The target is an upstream *release*, not upstream's main branch: main carries
# unreleased work under the previous version number, and building it produced
# APKs labelled as a version they were not. A manual run can name any other ref.
#
# Outputs: upstream_ref, upstream_sha, custom_sha, key, build (true/false).

set -euo pipefail
. "$(dirname "$0")/common.sh"

EVENT="${GITHUB_EVENT_NAME:-workflow_dispatch}"
REF="${INPUT_UPSTREAM_REF:-}"
FORCE="${INPUT_FORCE:-false}"

latest_release() {
  gh api "repos/$UPSTREAM_REPO/releases/latest" --jq .tag_name
}

# Used only if upstream ever stops publishing GitHub releases: the highest
# version tag stands in for "latest".
highest_tag() {
  git ls-remote --tags --refs --sort=-v:refname "$UPSTREAM_URL" 'v[0-9]*' |
    sed -n '1s#.*refs/tags/##p'
}

# A tag first, then a branch, then whatever was typed (a SHA).
fetch_target() {
  local spec
  for spec in "refs/tags/$1" "refs/heads/$1" "$1"; do
    if git fetch --quiet --no-tags "$UPSTREAM_URL" "+$spec:refs/upstream/target" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

if [ -z "$REF" ]; then
  REF="$(retry latest_release || true)"
  if [ -z "$REF" ]; then
    log "No latest release reported by the API; falling back to the highest version tag."
    REF="$(retry highest_tag || true)"
  fi
  [ -n "$REF" ] || die "Could not determine the latest upstream release of $UPSTREAM_REPO."
fi

retry fetch_target "$REF" || die "Could not fetch '$REF' from $UPSTREAM_REPO."
UPSTREAM_SHA="$(git rev-parse 'refs/upstream/target^{commit}')"
CUSTOM_SHA="$(git rev-parse HEAD)"
KEY="$(build_key "$UPSTREAM_SHA" "$CUSTOM_SHA")"

RELEASED="$(retry git ls-remote --tags --refs origin "refs/tags/*-custom-*-$KEY" | sed -n '1s#.*refs/tags/##p')"
BLOCKED="$(open_issue_for "$KEY" || true)"
if [ -n "$BLOCKED" ]; then
  # Only a failure that will repeat on identical inputs holds the schedule back.
  BODY="$(gh issue view "$BLOCKED" --json body --jq .body || true)"
  grep -q "build-key: $KEY retry=no" <<< "$BODY" || BLOCKED=""
fi

BUILD=false
REASON=""
case "$EVENT" in
  push)
    BUILD=true
    REASON="push to custom"
    ;;
  workflow_dispatch)
    if [ "$FORCE" = "true" ] || [ -z "$RELEASED" ]; then
      BUILD=true
      REASON="manual run"
    else
      REASON="already released as $RELEASED (run again with force to rebuild)"
    fi
    ;;
  *)
    if [ -n "$RELEASED" ]; then
      REASON="already released as $RELEASED"
    elif [ -n "$BLOCKED" ]; then
      REASON="waiting on issue #$BLOCKED: this combination failed and will fail again until custom changes"
    else
      BUILD=true
      REASON="no release yet for this combination"
    fi
    ;;
esac

out upstream_ref "$REF"
out upstream_sha "$UPSTREAM_SHA"
out custom_sha "$CUSTOM_SHA"
out key "$KEY"
out build "$BUILD"

summary "### Plan"
summary "- Upstream: \`$UPSTREAM_REPO@$REF\` (\`${UPSTREAM_SHA:0:8}\`)"
summary "- Custom: \`${CUSTOM_SHA:0:8}\`"
summary "- Build: **$BUILD** ($REASON)"
log "Build: $BUILD ($REASON)"
