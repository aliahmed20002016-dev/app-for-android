#!/usr/bin/env bash
#
# Manual APK build -- no Gradle, just the Android build tools.
#
#   aapt2 compile  ->  aapt2 link  ->  javac  ->  d8  ->  zip  ->  zipalign  ->  apksigner
#
set -euo pipefail

cd "$(dirname "$0")"

APP="app"
BUILD="build"
DIST="dist"
SDK="android-sdk"
PLATFORM="$SDK/platforms/android-34/android.jar"
BT="$SDK/build-tools/34.0.0"

PKG="com.ninja.mirror"
VERSION_CODE="2"
VERSION_NAME="2.0"
MIN_SDK="24"
TARGET_SDK="34"

APK_NAME="Sync-v${VERSION_NAME}.apk"

# ---------------------------------------------------------------- preflight
for f in "$PLATFORM" "$BT/aapt2" "$BT/d8" "$BT/zipalign" "$BT/apksigner"; do
  if [ ! -e "$f" ]; then
    echo "!! missing $f"; exit 1
  fi
done

echo "==> 1/7  clean"
rm -rf "$BUILD"
mkdir -p "$BUILD/gen" "$BUILD/classes" "$BUILD/dex" "$DIST"

echo "==> 2/7  compile resources"
"$BT/aapt2" compile --dir "$APP/res" -o "$BUILD/res.zip"

echo "==> 3/7  link resources + generate R.java"
"$BT/aapt2" link \
  -o "$BUILD/base.apk" \
  -I "$PLATFORM" \
  --manifest "$APP/AndroidManifest.xml" \
  --java "$BUILD/gen" \
  --min-sdk-version "$MIN_SDK" \
  --target-sdk-version "$TARGET_SDK" \
  --version-code "$VERSION_CODE" \
  --version-name "$VERSION_NAME" \
  --auto-add-overlay \
  "$BUILD/res.zip"

echo "==> 4/7  javac"
find "$APP/java" "$BUILD/gen" -name '*.java' > "$BUILD/sources.txt"
wc -l < "$BUILD/sources.txt" | xargs echo "    java files:"

set +e
javac -nowarn -source 8 -target 8 -encoding UTF-8 \
  -classpath "$PLATFORM:$APP/libs/Java-WebSocket-1.5.4.jar" \
  -d "$BUILD/classes" \
  @"$BUILD/sources.txt" 2>&1 \
  | grep -v "^warning:" | grep -v "bootstrap class path" | grep -v "^Note:"
JAVAC_RC=${PIPESTATUS[0]}
set -e

PKG_PATH="${PKG//.//}"
if [ "$JAVAC_RC" != "0" ] || [ ! -f "$BUILD/classes/$PKG_PATH/MainActivity.class" ]; then
  echo "!! javac failed (exit $JAVAC_RC)"
  exit 1
fi

echo "==> 5/7  dex"
find "$BUILD/classes" -name '*.class' > "$BUILD/classlist.txt"
"$BT/d8" \
  --lib "$PLATFORM" \
  --min-api "$MIN_SDK" \
  --output "$BUILD/dex" \
  --release \
  @"$BUILD/classlist.txt" \
  "$APP/libs/Java-WebSocket-1.5.4.jar"

cp "$BUILD/base.apk" "$BUILD/unsigned.apk"
ROOT="$(pwd)"
( cd "$BUILD/dex" && zip -q -X "$ROOT/$BUILD/unsigned.apk" classes.dex )

echo "==> 6/7  align"
"$BT/zipalign" -f -p 4 "$BUILD/unsigned.apk" "$BUILD/aligned.apk"

echo "==> 7/7  sign"
KS="keystore/sync.keystore"
PASS="syncapp2024"
mkdir -p keystore
if [ ! -f "$KS" ]; then
  keytool -genkeypair \
    -keystore "$KS" \
    -alias sync \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass "$PASS" -keypass "$PASS" \
    -dname "CN=Sync, OU=App, O=Sync, L=Cairo, C=EG" > /dev/null 2>&1
fi

"$BT/apksigner" sign \
  --ks "$KS" \
  --ks-key-alias sync \
  --ks-pass pass:"$PASS" \
  --key-pass pass:"$PASS" \
  --min-sdk-version "$MIN_SDK" \
  --out "$DIST/$APK_NAME" \
  "$BUILD/aligned.apk"

"$BT/apksigner" verify "$DIST/$APK_NAME" > /dev/null && echo "    signature OK"

SIZE=$(du -h "$DIST/$APK_NAME" | cut -f1)
echo ""
echo "BUILD OK  ->  $DIST/$APK_NAME  ($SIZE)"
