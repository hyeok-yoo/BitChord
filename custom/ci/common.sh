#!/usr/bin/env bash
# Shared helpers for the fork's CI scripts. Sourced, never executed.
#
# Two rules every script here follows, because breaking them is what made
# earlier runs fail:
#   * Upstream is always addressed by URL, never as a git remote named
#     "upstream". `gh` picks a remote called upstream as its default repository,
#     and then tries to create this fork's releases and issues over there.
#   * Nothing here pushes a branch. GITHUB_TOKEN may not push commits that touch
#     .github/workflows, and upstream touches those regularly. What has already
#     been built is tracked by release tags instead of by branch ancestry.

set -euo pipefail

UPSTREAM_REPO="${UPSTREAM_REPO:-kushagrasinghx/BitChord}"
UPSTREAM_URL="https://github.com/${UPSTREAM_REPO}.git"

# Scratch space shared by the steps of one job: the stage that is running, the
# conflict list, the Gradle log. report.sh reads it when a step fails.
STATE_DIR="${CUSTOM_CI_STATE:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/custom-ci}"
mkdir -p "$STATE_DIR"

# Marks issues opened by report.sh, and is how plan.sh finds them again.
ISSUE_PREFIX="[custom-build]"

log() { printf '%s\n' "$*" >&2; }

die() {
  log "::error::$*"
  exit 1
}

# out NAME VALUE: a step output, echoed to the log as well.
out() {
  printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT:-/dev/null}"
  log "  $1=$2"
}

summary() { printf '%s\n' "$*" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

# stage NAME: recorded so a failure can be reported as the step it came from.
stage() { printf '%s' "$1" > "$STATE_DIR/stage"; }

# retry CMD...: three attempts with a growing pause, for network calls only.
retry() {
  local attempt=1 max=3 pause=10
  until "$@"; do
    if [ "$attempt" -ge "$max" ]; then
      return 1
    fi
    log "Attempt $attempt/$max failed: $*; retrying in ${pause}s"
    sleep "$pause"
    attempt=$((attempt + 1))
    pause=$((pause * 2))
  done
}

# build_key UPSTREAM_SHA CUSTOM_SHA: names one combination of inputs. It is the
# tail of the release tag, so "has this already been built" is one tag lookup.
build_key() { printf 'u%s-c%s' "${1:0:8}" "${2:0:8}"; }

# Patterns that mean the sources themselves were rejected, so the same inputs
# fail the same way: a Kotlin or Java error at a file position, or a compile or
# shrink task failing. A bare "^e: " is not enough. Lint's analysis prints
# dozens of "e: ...kotlin_module ... incompatible version of Kotlin" lines in
# every release build, including the ones that succeed.
SOURCE_ERROR='^e: .*\.kts?:[0-9]+:[0-9]+|\.java:[0-9]+: error:|^> Task :[^ ]*:(compile|ksp|kapt|minify)[^ ]* FAILED'

# source_failure LOG: true if the Gradle log shows such an error.
source_failure() { grep -Eq "$SOURCE_ERROR" "$1" 2>/dev/null; }

# Listed, not searched: GitHub's search index lags by a minute or more, and an
# issue filed moments ago would be missed and filed again.

# open_build_issues: numbers of every open issue report.sh has filed.
open_build_issues() {
  gh issue list --state open --limit 100 --json number,title \
    --jq ".[] | select(.title | startswith(\"$ISSUE_PREFIX\")) | .number"
}

# open_issue_for KEY: number of the open build issue for this key, if any.
open_issue_for() {
  gh issue list --state open --limit 100 --json number,title,body \
    --jq "map(select((.title | startswith(\"$ISSUE_PREFIX\")) and (.body | contains(\"build-key: $1 \")))) | .[0].number // empty"
}
