#!/usr/bin/env bash
# Runs after the merge: checks that the fork's one-line hooks in upstream's
# files are still there and still where they have to be.
#
# A merge without conflicts is not proof of that. Git can keep a hook and still
# leave it in the wrong place: upstream v1.11 added its own proxy setup to the
# client builder in Http.kt *below* the fork's hook, the merge was clean, and
# the result would have replaced the WireGuard credential and shipped a build
# whose tunnel answered 407 to everything. Nothing later in the pipeline can
# see that, so it is checked here, in seconds, before the build.
#
# Each hook must appear exactly once. Add a line here when adding a hook.

set -euo pipefail
. "$(dirname "$0")/common.sh"
stage patches

FAILED=0
bad() {
  log "::error::$1"
  printf '%s\n' "$1" >> "$STATE_DIR/patches.txt"
  FAILED=1
}
: > "$STATE_DIR/patches.txt"

# hook FILE TEXT: TEXT appears on exactly one line of FILE.
hook() {
  local file="$1" text="$2" count
  [ -f "$file" ] || { bad "$file is gone (moved or deleted upstream); its hook \`$text\` has nowhere to live."; return; }
  count="$(grep -cF -- "$text" "$file" || true)"
  [ "$count" = 1 ] || bad "$file: expected one \`$text\`, found $count."
}

APP=app/src/main/java/com/music/bitchord
HTTP=shared/src/jvmSharedMain/kotlin/com/music/bitchord/data/Http.kt

hook "$HTTP" '.let(AppProxyStartup::applyTo)'
hook "$APP/BitChordApplication.kt" 'custom.CustomStartup.onProcessStart(this)'
hook "$APP/ui/screens/SettingsSheet.kt" 'custom.CustomSettingsRows.network.forEach'
hook "$APP/ui/screens/SettingsSheet.kt" 'custom.CustomSettingsRows.privacy.forEach'
hook "$APP/ui/screens/SettingsSheet.kt" 'custom.CustomSettingsRows.player.forEach'
hook app/build.gradle.kts 'proguardFile("proguard-custom.pro")'

# The proxy route goes on the shared client last: OkHttp keeps the last proxy
# authenticator set on a builder, so anything after the hook can replace the
# WireGuard credential. The next line of code after it must be .build().
if [ -f "$HTTP" ]; then
  NEXT="$(awk '
    found && NF && $1 !~ /^(\/\/|\/\*|\*)/ { print $1; exit }
    /AppProxyStartup::applyTo/ { found = 1 }
  ' "$HTTP" | tr -d '\r')"
  [ "$NEXT" = ".build()" ] || bad "$HTTP: the AppProxyStartup hook must be the last call before .build(), but \`${NEXT:-nothing}\` follows it."

  # Every client has to come from that builder. A second OkHttpClient.Builder()
  # anywhere in the app would be a client that goes around the tunnel.
  STRAY="$(grep -rnE 'OkHttpClient\.Builder\(\)|OkHttpClient\(\)' --include='*.kt' app/src/main shared/src tv/src 2>/dev/null \
    | grep -vE '/(jvmTest|test|androidTest)/' | grep -vF "$HTTP:" || true)"
  [ -z "$STRAY" ] || bad "HTTP client built outside Http.kt, so it skips the proxy route: $(tr '\n' ' ' <<< "$STRAY")"
fi

if [ "$FAILED" = 1 ]; then
  summary "- Patch check: **failed**"
  exit 1
fi
log "Patch hooks are in place."
summary "- Patch check: hooks in place"
