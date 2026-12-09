#!/usr/bin/env bash
# Builds the signed prod release APKs.
#
# Signing comes from the CUSTOM_* secrets, passed in as environment variables.
# The key must never change: an APK signed with another key cannot be installed
# over the one already on the phone.

set -euo pipefail
. "$(dirname "$0")/common.sh"

stage signing
for name in CUSTOM_KEYSTORE_BASE64 CUSTOM_KEYSTORE_PASSWORD CUSTOM_KEY_ALIAS CUSTOM_KEY_PASSWORD; do
  [ -n "${!name:-}" ] || die "Repository secret $name is missing or empty."
done
printf '%s' "$CUSTOM_KEYSTORE_BASE64" | base64 -d > bitchord-custom.jks ||
  die "CUSTOM_KEYSTORE_BASE64 is not valid base64."
{
  printf 'storeFile=%s\n' bitchord-custom.jks
  printf 'storePassword=%s\n' "$CUSTOM_KEYSTORE_PASSWORD"
  printf 'keyAlias=%s\n' "$CUSTOM_KEY_ALIAS"
  printf 'keyPassword=%s\n' "$CUSTOM_KEY_PASSWORD"
} > keystore.properties

stage gradle
LOG="$STATE_DIR/gradle.log"
TASK="${CUSTOM_GRADLE_TASK:-:app:assembleProdRelease}"

assemble() {
  bash ./gradlew --no-daemon "$TASK" 2>&1 | tee "$LOG"
}

if assemble; then
  exit 0
fi
# The compiler said no: the same sources will say no again, so a second ten
# minutes would be wasted. Anything else (a download, a daemon dying) is worth
# one more attempt before the run is called failed.
if source_failure "$LOG"; then
  die "Gradle failed on the sources (compile or shrink); not retrying."
fi
log "::warning::Gradle failed without a compile error; trying once more."
assemble || die "Gradle failed twice."
