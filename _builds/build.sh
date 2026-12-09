#!/usr/bin/env bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
OUTPUT_DIR="$SCRIPT_DIR/output"
WORK_DIR="$SCRIPT_DIR/work"
PUBSPEC="$ROOT_DIR/pubspec.yaml"
APP_ID="dev.bonito.bonitochat"

for dir in "$HOME/flutter/bin" "$HOME/development/flutter/bin" "/opt/flutter/bin" "/usr/lib/flutter/bin" "$HOME/snap/flutter/common/flutter/bin"; do
    if [ -x "$dir/flutter" ]; then
        export PATH="$dir:$PATH"
    fi
done

if ! command -v flutter >/dev/null 2>&1; then
    LOGIN_FLUTTER=$(bash -lic 'command -v flutter' 2>/dev/null | tail -n 1)
    if [ -n "$LOGIN_FLUTTER" ]; then
        export PATH="$(dirname "$LOGIN_FLUTTER"):$PATH"
    fi
fi

if ! command -v flutter >/dev/null 2>&1; then
    echo "flutter not found. Add it to PATH or install it to ~/flutter."
    exit 1
fi

if [ -z "$ANDROID_HOME" ] && [ -d "$HOME/Android/Sdk" ]; then
    export ANDROID_HOME="$HOME/Android/Sdk"
fi

FULL_VERSION=$(sed -n 's|^version:[[:space:]]*\(.*\)$|\1|p' "$PUBSPEC" | head -n 1)
CURRENT_VERSION="${FULL_VERSION%%+*}"
CURRENT_BUILD="${FULL_VERSION##*+}"
if [ "$CURRENT_BUILD" = "$FULL_VERSION" ]; then
    CURRENT_BUILD=0
fi
echo "Current version: $CURRENT_VERSION (build $CURRENT_BUILD)"

if [ -n "$1" ]; then
    NEW_VERSION="$1"
else
    read -e -i "$CURRENT_VERSION" -p "Enter new version number: " NEW_VERSION
    if [ -z "$NEW_VERSION" ]; then
        NEW_VERSION="$CURRENT_VERSION"
    fi
fi

if [ "$NEW_VERSION" = "$CURRENT_VERSION" ]; then
    BUILD_NUMBER="$CURRENT_BUILD"
else
    BUILD_NUMBER=$((CURRENT_BUILD + 1))
fi

echo "Building version: $NEW_VERSION (build $BUILD_NUMBER)"

sed -i "s|^version:.*|version: $NEW_VERSION+$BUILD_NUMBER|" "$PUBSPEC"

mkdir -p "$OUTPUT_DIR"
find "$OUTPUT_DIR" -mindepth 1 -delete
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"

cd "$ROOT_DIR"

echo "=========================================="
echo "Building Linux release..."
echo "=========================================="

flutter build linux --release --build-name="$NEW_VERSION" --build-number="$BUILD_NUMBER"

BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"

echo "=========================================="
echo "Assembling package tree..."
echo "=========================================="

TREE="$WORK_DIR/tree"
mkdir -p "$TREE/opt/bonitochat" "$TREE/usr/bin" "$TREE/usr/share/applications" "$TREE/usr/share/icons/hicolor/256x256/apps"

cp -a "$BUNDLE_DIR/." "$TREE/opt/bonitochat/"
ln -s /opt/bonitochat/bonitochat "$TREE/usr/bin/bonitochat"
install -m644 "$SCRIPT_DIR/linux/$APP_ID.desktop" "$TREE/usr/share/applications/$APP_ID.desktop"
install -m644 "$ROOT_DIR/assets/tray/app_icon.png" "$TREE/usr/share/icons/hicolor/256x256/apps/$APP_ID.png"

find "$TREE" -type d -exec chmod 755 {} +
chmod 755 "$TREE/opt/bonitochat/bonitochat"

echo "=========================================="
echo "Building .deb package..."
echo "=========================================="

DEB_TREE="$WORK_DIR/deb"
cp -a "$TREE" "$DEB_TREE"
mkdir -p "$DEB_TREE/DEBIAN"
INSTALLED_SIZE=$(du -sk "$TREE" | cut -f1)

cat > "$DEB_TREE/DEBIAN/control" <<CONTROL
Package: bonitochat
Version: $NEW_VERSION
Section: net
Priority: optional
Architecture: amd64
Installed-Size: $INSTALLED_SIZE
Maintainer: BonitoCat
Depends: libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, libwebkit2gtk-4.1-0, libxapp1, libpulse0, libgstreamer1.0-0, libsqlite3-0, libmpv2 | libmpv1, libgl1, libegl1
Description: Matrix chat client
 Matrix chat client with a Discord-like interface, tray icon,
 read receipts and window screen sharing.
CONTROL

cat > "$DEB_TREE/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
POSTINST
chmod 755 "$DEB_TREE/DEBIAN/postinst"

dpkg-deb --root-owner-group --build "$DEB_TREE" "$OUTPUT_DIR/bonitochat-$NEW_VERSION-linux-amd64.deb"

echo "=========================================="
echo "Building Arch package..."
echo "=========================================="

ARCH_BUILD_DIR="$WORK_DIR/arch"
mkdir -p "$ARCH_BUILD_DIR"
cp "$SCRIPT_DIR/arch/PKGBUILD" "$ARCH_BUILD_DIR/PKGBUILD"

(
    cd "$ARCH_BUILD_DIR"
    BONITO_VERSION="$NEW_VERSION" \
    BONITO_PACKAGE_TREE="$TREE" \
    BONITO_LICENSE="$ROOT_DIR/LICENSE" \
    CARCH="x86_64" \
    PKGDEST="$OUTPUT_DIR" \
    PKGEXT=".pkg.tar.zst" \
    PACMAN=true \
        makepkg --nodeps --force --cleanbuild --clean
)

echo "=========================================="
echo "Building Android APK..."
echo "=========================================="

KEY_PROPERTIES="$ROOT_DIR/android/key.properties"
KEYSTORE="$SCRIPT_DIR/android/bonitochat-release.jks"
if [ ! -f "$KEY_PROPERTIES" ]; then
    echo ">> No signing key found, creating $KEYSTORE"
    echo ">> Back this file and android/key.properties up: without them you cannot ship updates to installed APKs."
    KEY_PASSWORD=$(openssl rand -hex 24)
    mkdir -p "$(dirname "$KEYSTORE")"
    keytool -genkeypair -noprompt \
        -keystore "$KEYSTORE" \
        -alias bonitochat \
        -keyalg RSA -keysize 4096 -validity 10000 \
        -storepass "$KEY_PASSWORD" -keypass "$KEY_PASSWORD" \
        -dname "CN=BonitoChat"
    cat > "$KEY_PROPERTIES" <<KEYS
storePassword=$KEY_PASSWORD
keyPassword=$KEY_PASSWORD
keyAlias=bonitochat
storeFile=$KEYSTORE
KEYS
    chmod 600 "$KEY_PROPERTIES" "$KEYSTORE"
fi

flutter build apk --release --build-name="$NEW_VERSION" --build-number="$BUILD_NUMBER"
cp "$ROOT_DIR/build/app/outputs/flutter-apk/app-release.apk" "$OUTPUT_DIR/bonitochat-$NEW_VERSION-android.apk"

echo "=========================================="
echo "Windows installer"
echo "=========================================="
echo "Flutter can only build Windows apps on Windows."
echo "Run _builds/build-windows.ps1 on a Windows PC to create bonitochat-$NEW_VERSION-windows-x64-setup.exe"

rm -rf "$WORK_DIR"

echo "=========================================="
echo "Build complete! Generated outputs in $OUTPUT_DIR:"
echo "=========================================="
ls -lh "$OUTPUT_DIR"
