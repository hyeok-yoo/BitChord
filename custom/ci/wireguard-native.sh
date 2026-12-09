#!/usr/bin/env bash
# The embedded WireGuard native library: reuse a stored build, or make one.
#
#   pins      step outputs for the workflow (source repo/ref, Go, NDK, cache tag)
#   restore   download the stored build for the current pins; output hit=true/false
#   build     compile from the checked-out source in $1 (needs Go and the NDK)
#   save      store the build as a release asset on this fork (best effort)
#   install   copy the libraries and their licences into the app's source tree
#
# The library only changes when custom/wireguard.env changes, so compiling it on
# every run added three dependencies that can each be down on the day (a
# third-party repository, a Go download, an NDK download) for no new output.
# The first run with a given set of pins compiles and stores it; later runs
# download it from this repository's own releases.

set -euo pipefail
. "$(dirname "$0")/common.sh"
stage wireguard

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/custom/wireguard.env"

STAGING="$STATE_DIR/wireguard"
ARCHIVE="wireguard-native.tar.gz"
CACHE_TAG="wireguard-native-$(sha256sum "$ROOT/custom/wireguard.env" | cut -c1-12)"

# Every expected library is there and is an ELF file, not an error page.
staged_ok() {
  local abi
  for abi in $WG_ABIS; do
    [ -s "$STAGING/$abi/$WG_LIB" ] || return 1
    [ "$(head -c 4 "$STAGING/$abi/$WG_LIB" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ] || return 1
  done
}

case "${1:-}" in
  pins)
    out repo "$WG_REPO"
    out ref "$WG_REF"
    out go "$WG_GO_VERSION"
    out ndk "$WG_NDK_VERSION"
    out cache_tag "$CACHE_TAG"
    ;;

  restore)
    rm -rf "$STAGING"
    mkdir -p "$STAGING"
    if gh release download "$CACHE_TAG" --pattern "$ARCHIVE" --dir "$STATE_DIR" --clobber 2>/dev/null &&
      tar --force-local -xzf "$STATE_DIR/$ARCHIVE" -C "$STAGING" && staged_ok; then
      log "Reusing stored WireGuard libraries from release $CACHE_TAG."
      out hit true
    else
      log "No usable stored build for $CACHE_TAG; it will be compiled from source."
      rm -rf "$STAGING"
      out hit false
    fi
    ;;

  build)
    SRC="${2:?usage: wireguard-native.sh build SOURCE_DIR}"
    [ "$(git -C "$SRC" rev-parse HEAD)" = "$WG_REF" ] || die "WireGuard source is not at the pinned commit $WG_REF."
    export ANDROID_NDK_HOME="${ANDROID_HOME:?ANDROID_HOME is not set}/ndk/$WG_NDK_VERSION"
    [ -f "$ANDROID_NDK_HOME/source.properties" ] || die "NDK $WG_NDK_VERSION is not installed."
    # shellcheck disable=SC2086  # WG_ABIS is a space-separated list by design
    bash "$SRC/scripts/build-wireguard-android.sh" $WG_ABIS
    rm -rf "$STAGING"
    for abi in $WG_ABIS; do
      mkdir -p "$STAGING/$abi"
      cp "$SRC/native/wireguard/build/android/$abi/$WG_LIB" "$STAGING/$abi/"
    done
    mkdir -p "$STAGING/licenses"
    cp "$SRC/LICENSE" "$SRC/NOTICE" "$STAGING/licenses/"
    cp -a "$SRC/native/wireguard/licenses/." "$STAGING/licenses/"
    staged_ok || die "The WireGuard build did not produce a library for every ABI in: $WG_ABIS"
    ;;

  save)
    staged_ok || die "Nothing built to store."
    tar --force-local -czf "$STATE_DIR/$ARCHIVE" -C "$STAGING" .
    NOTES="Build cache, not an app release. Embedded WireGuard native libraries ($WG_ABIS) built from $WG_REPO@$WG_REF with Go $WG_GO_VERSION and NDK $WG_NDK_VERSION. Reused by the Custom Sync & Release workflow; delete it to force a rebuild from source."
    if gh release view "$CACHE_TAG" > /dev/null 2>&1; then
      gh release upload "$CACHE_TAG" "$STATE_DIR/$ARCHIVE" --clobber
    else
      gh release create "$CACHE_TAG" "$STATE_DIR/$ARCHIVE" \
        --target "${GITHUB_SHA:-custom}" --prerelease --latest=false \
        --title "Build cache: WireGuard native libraries" --notes "$NOTES"
    fi
    ;;

  install)
    staged_ok || die "No WireGuard libraries staged; run restore or build first."
    for abi in $WG_ABIS; do
      mkdir -p "$ROOT/app/src/main/jniLibs/$abi"
      cp "$STAGING/$abi/$WG_LIB" "$ROOT/app/src/main/jniLibs/$abi/"
    done
    mkdir -p "$ROOT/app/src/main/assets/wireguard/licenses"
    cp -a "$STAGING/licenses/." "$ROOT/app/src/main/assets/wireguard/licenses/"
    log "Installed $WG_LIB for: $WG_ABIS"
    ;;

  *)
    die "usage: wireguard-native.sh pins|restore|build SOURCE_DIR|save|install"
    ;;
esac
