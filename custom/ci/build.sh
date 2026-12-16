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

# MainActivity's BitChordApp compiles to one JVM method, and upstream keeps it
# within a few dozen bytes of the 64 KB limit (v1.11: 65471 of 65535). Past the
# limit nothing compiles. The size is reported on every build so that the
# margin running out is seen a release early, not as a failed build.
method_size() {
  local classes javap size
  classes="$(find app/build/tmp/kotlin-classes -type d -name 'prod*' 2>/dev/null | head -n 1)"
  javap="${JAVA_HOME:+$JAVA_HOME/bin/}javap"
  [ -n "$classes" ] || return 0
  size="$("$javap" -c -p -cp "$classes" com.music.bitchord.MainActivityKt 2>/dev/null | awk '
    /^  [a-z].*\(/ { m = ($0 ~ / BitChordApp[-(]/) }
    m && /^ *[0-9]+: / { split($1, a, ":"); last = a[1] }
    END { if (last) print last }')" || true
  [ -n "$size" ] || return 0
  log "BitChordApp method: $size of 65535 bytes."
  summary "- \`BitChordApp\` method size: $size of 65535 bytes"
  if [ "$size" -gt 64800 ]; then
    log "::warning::BitChordApp is $size of 65535 bytes. The next upstream release may not compile with the fork's additions; see custom/README.md."
  fi
}

if assemble; then
  method_size || true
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
method_size || true
