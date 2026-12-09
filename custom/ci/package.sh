#!/usr/bin/env bash
# Checks the built APKs and collects the ones to publish into distribution/.
#
# Outputs: version_name, version_code, cert_sha256.

set -euo pipefail
. "$(dirname "$0")/common.sh"
stage package

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/custom/wireguard.env"

OUT_DIR="${1:-distribution}"
APK_ROOT="$ROOT/app/build/outputs/apk"
EXPECTED_PACKAGE="${CUSTOM_PACKAGE:-com.music.bitchord}"

# The newest build-tools on the machine; aapt2 and apksigner both live there.
BUILD_TOOLS="$(ls -d "${ANDROID_HOME:?ANDROID_HOME is not set}"/build-tools/*/ 2>/dev/null | sort -V | tail -n1)"
BUILD_TOOLS="${BUILD_TOOLS%/}"
[ -n "$BUILD_TOOLS" ] || die "No Android build-tools found under $ANDROID_HOME."
tool() {
  local name="$1"
  shift
  if [ -x "$BUILD_TOOLS/$name" ]; then
    "$BUILD_TOOLS/$name" "$@"
  else
    "$BUILD_TOOLS/$name.bat" "$@"
  fi
}

# Found by search rather than at a fixed path, so a renamed flavor or a new
# output layout upstream does not turn into "no APKs found".
mapfile -t APKS < <(find "$APK_ROOT" -type f -name '*.apk' -path '*release*' | sort)
[ "${#APKS[@]}" -gt 0 ] || die "No release APKs under $APK_ROOT."

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

VERSION_NAME=""
VERSION_CODE=""
CERT=""
COUNT=0
for apk in "${APKS[@]}"; do
  base="$(basename "$apk")"
  case "$base" in *unsigned*) die "Unsigned APK produced: $base" ;; esac

  # An APK that carries none of the ABIs WireGuard is built for is not
  # published: it would install and then have no working proxy.
  LIBS="$(unzip -Z1 "$apk" | grep '^lib/' || true)"
  WANTED=0
  for abi in $WG_ABIS; do
    if grep -q "^lib/$abi/" <<< "$LIBS"; then
      WANTED=1
      grep -qx "lib/$abi/$WG_LIB" <<< "$LIBS" || die "$base has lib/$abi but not $WG_LIB."
    fi
  done
  if [ "$WANTED" -eq 0 ]; then
    log "Skipping $base: no ABI with WireGuard ($WG_ABIS)."
    continue
  fi

  # The library finds its Java half by name. If R8 renamed or dropped the
  # class, the APK builds and installs fine and the tunnel fails at runtime.
  KEPT="$(unzip -p "$apk" 'classes*.dex' | grep -ac "L$WG_JNI_CLASS;" || true)"
  [ "${KEPT:-0}" -gt 0 ] || die "$base does not contain $WG_JNI_CLASS under its own name; check app/proguard-custom.pro."

  # sed, not head: head closing the pipe early kills aapt2 and fails the step.
  BADGING="$(tool aapt2 dump badging "$apk" | sed -n '1p')"
  PACKAGE="$(sed -n "s/.*package: name='\([^']*\)'.*/\1/p" <<< "$BADGING")"
  [ "$PACKAGE" = "$EXPECTED_PACKAGE" ] || die "$base is package '$PACKAGE', expected '$EXPECTED_PACKAGE'."
  VERSION_NAME="$(sed -n "s/.*versionName='\([^']*\)'.*/\1/p" <<< "$BADGING")"
  VERSION_CODE="$(sed -n "s/.*versionCode='\([^']*\)'.*/\1/p" <<< "$BADGING")"
  [ -n "$VERSION_NAME" ] || die "Could not read versionName from $base."

  # apksigner's exit status is the verdict on the signature. The certificate
  # digest is read from its report, whose wording differs between build-tools
  # releases ("Signer #1 ...", "Signer (minSdkVersion=...) ..."), so a report
  # this cannot read is shown and tolerated rather than treated as unsigned.
  if ! SIGNED="$(tool apksigner verify --print-certs "$apk" 2>&1)"; then
    log "$SIGNED"
    die "$base is not signed, or its signature does not verify."
  fi
  THIS_CERT="$(sed -n 's/^.*certificate SHA-256 digest: *//p' <<< "$SIGNED" | sed -n '1p' | tr -d '[:space:]')"
  if [ -z "$THIS_CERT" ]; then
    log "::warning::$base verifies, but its certificate digest could not be read from:"
    log "$SIGNED"
    THIS_CERT=unknown
  fi
  [ -z "$CERT" ] || [ "$CERT" = "$THIS_CERT" ] || die "APKs are signed with different certificates."
  CERT="$THIS_CERT"

  # app-prod-arm64-v8a-release.apk -> BitChord-1.10.1-custom-arm64-v8a-release.apk
  cp "$apk" "$OUT_DIR/BitChord-${VERSION_NAME}-custom-${base#app-prod-}"
  COUNT=$((COUNT + 1))
done
[ "$COUNT" -gt 0 ] || die "No APK was fit to publish."

# A changed signing key is silent until the phone refuses the update, so when
# the expected certificate is recorded (repository variable), it is enforced.
if [ -n "${CUSTOM_CERT_SHA256:-}" ] && [ "${CUSTOM_CERT_SHA256,,}" != "${CERT,,}" ]; then
  die "Signing certificate $CERT does not match the expected $CUSTOM_CERT_SHA256."
fi

(cd "$OUT_DIR" && sha256sum -- *.apk > SHA256SUMS.txt)
ls -lh "$OUT_DIR" >&2

out version_name "$VERSION_NAME"
out version_code "$VERSION_CODE"
out cert_sha256 "$CERT"
