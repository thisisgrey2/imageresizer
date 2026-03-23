#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXECUTABLE_NAME="ImageResizer"
APP_NAME="ImageResizer"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_SOURCE="$ROOT_DIR/Assets/AppIcon.png"
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"
ICON_OUTPUT="$RESOURCES_DIR/AppIcon.icns"

require_file() {
    local path="$1"
    local description="$2"

    if [[ ! -f "$path" ]]; then
        echo "Missing $description at: $path" >&2
        exit 1
    fi
}

require_tool() {
    local tool_name="$1"

    if ! command -v "$tool_name" >/dev/null 2>&1; then
        echo "Required tool not found: $tool_name" >&2
        exit 1
    fi
}

generate_app_icon() {
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"

    local base_sizes=(16 32 128 256 512)
    for size in "${base_sizes[@]}"; do
        local doubled_size=$((size * 2))
        /usr/bin/sips -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
        /usr/bin/sips -z "$doubled_size" "$doubled_size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
    done

    /usr/bin/iconutil -c icns "$ICONSET_DIR" -o "$ICON_OUTPUT"
    rm -rf "$ICONSET_DIR"
}

require_file "$ICON_SOURCE" "app icon source PNG"
require_file "$ROOT_DIR/Resources/Info.plist" "Info.plist"
require_tool swift
require_tool /usr/bin/sips
require_tool /usr/bin/iconutil

cd "$ROOT_DIR"
swift build -c release

require_file "$BUILD_DIR/$EXECUTABLE_NAME" "built app executable"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

generate_app_icon

cp "$BUILD_DIR/$EXECUTABLE_NAME" "$MACOS_DIR/$EXECUTABLE_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"

echo "Built app bundle at $APP_DIR"
