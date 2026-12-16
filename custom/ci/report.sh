#!/usr/bin/env bash
# Runs when the build job has failed: files one issue saying what broke and
# what to do about it. One issue per combination of inputs, never a second.
#
# The marker line in the body is read back by plan.sh. "retry=no" means the
# same inputs will fail the same way (a merge conflict, a compile error), so the
# schedule stops rebuilding them twice a day until custom or upstream changes.
#
# Needs: UPSTREAM_REF, UPSTREAM_SHA, CUSTOM_SHA, BUILD_KEY, GH_REPO.

set -uo pipefail
. "$(dirname "$0")/common.sh"
set +e

: "${GH_REPO:?GH_REPO must name this fork, or gh may file the issue upstream}"

STAGE="$(cat "$STATE_DIR/stage" 2>/dev/null || echo setup)"
RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-$GH_REPO}/actions/runs/${GITHUB_RUN_ID:-}"
UP8="${UPSTREAM_SHA:0:8}"
BODY="$STATE_DIR/issue.md"
RETRY=yes
FENCE='```'

case "$STAGE" in
  merge)
    RETRY=no
    WHAT="merge conflict with upstream $UPSTREAM_REF"
    {
      printf 'Merging `%s@%s` (`%s`) into `custom` (`%s`) stopped on conflicts.\n\n' \
        "$UPSTREAM_REPO" "$UPSTREAM_REF" "$UP8" "${CUSTOM_SHA:0:8}"
      printf '### Conflicting files\n%s\n' "$FENCE"
      cat "$STATE_DIR/conflicts.txt" 2>/dev/null
      printf '%s\n\n### Fix\n%sbash\n' "$FENCE" "$FENCE"
      printf 'git checkout custom && git pull\n'
      printf 'git fetch https://github.com/%s.git %s\n' "$UPSTREAM_REPO" "$UPSTREAM_SHA"
      printf 'git merge %s   # resolve the files above, then commit\n' "$UPSTREAM_SHA"
      printf 'git push origin custom\n%s\n' "$FENCE"
      printf 'The push starts a new build. `custom/README.md` lists what each patched file carries.\n'
    } > "$BODY"
    ;;
  patches)
    RETRY=no
    WHAT="a patch hook is missing or misplaced after merging upstream $UPSTREAM_REF"
    {
      printf 'Merging `%s@%s` (`%s`) into `custom` (`%s`) had no conflicts, but a line this fork adds to an upstream file is missing, duplicated or in the wrong place. Building it would ship an app with a patch silently switched off, so the build stopped.\n\n' \
        "$UPSTREAM_REPO" "$UPSTREAM_REF" "$UP8" "${CUSTOM_SHA:0:8}"
      printf '### Found\n%s\n' "$FENCE"
      cat "$STATE_DIR/patches.txt" 2>/dev/null
      printf '%s\n\n### Fix\n%sbash\n' "$FENCE" "$FENCE"
      printf 'git checkout custom && git pull\n'
      printf 'git fetch https://github.com/%s.git %s\n' "$UPSTREAM_REPO" "$UPSTREAM_SHA"
      printf 'git merge %s   # then put the hook back where custom/README.md says, and commit\n' "$UPSTREAM_SHA"
      printf 'bash custom/ci/check-patches.sh\n'
      printf 'git push origin custom\n%s\n' "$FENCE"
    } > "$BODY"
    ;;
  gradle)
    WHAT="build failed against upstream $UPSTREAM_REF"
    ERRORS="$(grep -E -m 40 "$SOURCE_ERROR|^> Task .* FAILED|What went wrong|Method too large" -A 2 "$STATE_DIR/gradle.log" 2>/dev/null | cut -c1-400)"
    if source_failure "$STATE_DIR/gradle.log"; then
      RETRY=no
    fi
    {
      printf 'The merge of `%s@%s` (`%s`) into `custom` (`%s`) was clean, but the build failed.\n\n' \
        "$UPSTREAM_REPO" "$UPSTREAM_REF" "$UP8" "${CUSTOM_SHA:0:8}"
      if [ "$RETRY" = no ]; then
        printf 'This is a compile error: upstream most likely renamed or removed something a patch uses. Reproduce it locally with the same merge, fix the patch on `custom`, and push.\n\n'
      else
        printf 'No compile error in the log, so this may be transient. The next scheduled run tries again.\n\n'
      fi
      printf '### Errors\n%s\n%s\n%s\n' "$FENCE" "${ERRORS:-see the run log}" "$FENCE"
    } > "$BODY"
    ;;
  *)
    WHAT="$STAGE step failed"
    printf 'The `%s` step failed while building `%s@%s` (`%s`) with `custom` (`%s`). This is usually infrastructure (a download, a missing secret); the next scheduled run tries again.\n' \
      "$STAGE" "$UPSTREAM_REPO" "$UPSTREAM_REF" "$UP8" "${CUSTOM_SHA:0:8}" > "$BODY"
    ;;
esac

{
  printf '\nRun: %s\n\n' "$RUN_URL"
  printf '<!-- build-key: %s retry=%s -->\n' "$BUILD_KEY" "$RETRY"
} >> "$BODY"

EXISTING="$(open_issue_for "$BUILD_KEY")"
if [ -n "$EXISTING" ]; then
  log "Issue #$EXISTING already covers $BUILD_KEY."
  # Keep the marker current: a transient failure may have become a real one.
  gh issue edit "$EXISTING" --title "$ISSUE_PREFIX $WHAT" --body-file "$BODY"
else
  gh issue create --title "$ISSUE_PREFIX $WHAT" --body-file "$BODY"
fi
summary "- Failed at **$STAGE** ($WHAT)"
exit 0
