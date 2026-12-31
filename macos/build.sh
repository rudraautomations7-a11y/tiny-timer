#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/TinyTimer.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building TinyTimer.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$ROOT_DIR/macos/Info.plist" "$CONTENTS_DIR/Info.plist"
cp -R "$ROOT_DIR/web" "$RESOURCES_DIR/web"

MODULE_CACHE_DIR="/tmp/tinytimer-module-cache"
mkdir -p "$MODULE_CACHE_DIR"

swiftc \
    -O \
    -swift-version 5 \
    -module-cache-path "$MODULE_CACHE_DIR" \
    -target "$(uname -m)-apple-macosx13.0" \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework Network \
    -o "$MACOS_DIR/TinyTimer" \
    "$ROOT_DIR/macos/Sources/"*.swift

echo "Built $APP_BUNDLE"
echo "Run it with: open \"$APP_BUNDLE\""
