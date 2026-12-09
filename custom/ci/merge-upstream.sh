#!/usr/bin/env bash
# Merges the upstream commit chosen by plan.sh into the checked-out custom
# branch, in the runner's working tree only. The result is built, never pushed.
#
# Usage: merge-upstream.sh UPSTREAM_SHA [UPSTREAM_REF]
#
# A conflict is the one failure this pipeline cannot remove: it means upstream
# rewrote lines a patch also rewrites, and only a person can say which wins.
# What it can do is name the files and stop, so report.sh can file them.

set -euo pipefail
. "$(dirname "$0")/common.sh"
stage merge

UPSTREAM_SHA="${1:?usage: merge-upstream.sh UPSTREAM_SHA [UPSTREAM_REF]}"
UPSTREAM_REF="${2:-$UPSTREAM_SHA}"

fetch_commit() {
  # By SHA so the tree built is the one plan.sh decided on, even if a branch
  # moved in between. GitHub serves any reachable commit this way.
  git fetch --quiet --no-tags "$UPSTREAM_URL" "$UPSTREAM_SHA" ||
    git fetch --quiet --no-tags "$UPSTREAM_URL" "$UPSTREAM_REF"
}

if ! git cat-file -e "$UPSTREAM_SHA^{commit}" 2>/dev/null; then
  retry fetch_commit || die "Could not fetch $UPSTREAM_SHA from $UPSTREAM_REPO."
fi
git cat-file -e "$UPSTREAM_SHA^{commit}" || die "$UPSTREAM_SHA is not available after fetching $UPSTREAM_REF."

if git merge-base --is-ancestor "$UPSTREAM_SHA" HEAD; then
  log "custom already contains $UPSTREAM_REF (${UPSTREAM_SHA:0:8}); nothing to merge."
  summary "- Merge: not needed, custom already contains \`$UPSTREAM_REF\`"
  exit 0
fi

# Identity for the merge commit, through the environment rather than git config
# so that running this in a local checkout leaves its configuration alone.
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-Hyeok Yoo}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-62242817+hyeok-yoo@users.noreply.github.com}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

if git merge --no-edit --no-stat -m "merge: upstream $UPSTREAM_REF (${UPSTREAM_SHA:0:8})" "$UPSTREAM_SHA"; then
  log "Clean merge of $UPSTREAM_REF (${UPSTREAM_SHA:0:8})."
  summary "- Merge: clean merge of \`$UPSTREAM_REF\` (\`${UPSTREAM_SHA:0:8}\`)"
  exit 0
fi

git diff --name-only --diff-filter=U > "$STATE_DIR/conflicts.txt" || true
git merge --abort || true
log "::error::Merge conflict against $UPSTREAM_REF (${UPSTREAM_SHA:0:8}):"
sed 's/^/  /' "$STATE_DIR/conflicts.txt" >&2
summary "- Merge: **conflict** against \`$UPSTREAM_REF\`"
exit 1
