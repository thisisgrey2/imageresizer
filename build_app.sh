#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXECUTABLE_NAME="ImageResizer"
CLI_EXECUTABLE_NAME="imageresizer"
APP_NAME="ImageResizer"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
CLI_GUIDE_PATH="$ROOT_DIR/dist/$APP_NAME CLI.md"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
CLI_DIR="$RESOURCES_DIR/cli"
ICON_SOURCE="$ROOT_DIR/Assets/AppIcon.png"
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
    ICON_SOURCE_ENV="$ICON_SOURCE" ICON_OUTPUT_ENV="$ICON_OUTPUT" python3 - <<'PY'
from os import environ
from PIL import Image

icon_source = environ["ICON_SOURCE_ENV"]
icon_output = environ["ICON_OUTPUT_ENV"]
sizes = [(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)]

image = Image.open(icon_source)
image.save(icon_output, format="ICNS", sizes=sizes)
PY
}

write_cli_guide() {
    cat > "$CLI_GUIDE_PATH" <<'EOF'
# ImageResizer CLI

`ImageResizer.app` includes a bundled terminal command called `imageresizer`.

## Automatic command setup

Each time you launch `ImageResizer.app`, it refreshes a small wrapper command at `/usr/local/bin/imageresizer`.

The wrapper forwards all arguments to the bundled CLI inside the current app location. If the app is moved and launched again, the wrapper is refreshed automatically. If the app has been deleted, the wrapper removes itself and prints a friendly message.

If `/usr/local/bin` is not already on your shell `PATH`, add this line to your shell profile:

```bash
export PATH="/usr/local/bin:$PATH"
```

## Usage

```bash
imageresizer INPUT [INPUT ...] [--max-dimension N] [--quiet]
```

- `INPUT`: one or more image files or folders
- `--max-dimension N`: resize images whose longest side exceeds `N` pixels
- `--quiet`: suppress progress lines and only print the final summary
- `--help`: show the built-in CLI help

## Examples

```bash
imageresizer ~/Desktop/photo.jpg
imageresizer ~/Desktop/folder --max-dimension 3000
imageresizer file1.png file2.jpg Assets --max-dimension 2400 --quiet
```

## Notes

- Folders are scanned recursively.
- Images are resized in place.
- Files already within the limit are skipped.
- Readable but unwritable formats are skipped.
EOF
}

require_file "$ICON_SOURCE" "app icon source PNG"
require_file "$ROOT_DIR/Resources/Info.plist" "Info.plist"
require_tool swift
require_tool python3

cd "$ROOT_DIR"
swift build -c release

require_file "$BUILD_DIR/$EXECUTABLE_NAME" "built app executable"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$CLI_DIR"

generate_app_icon

cp "$BUILD_DIR/$EXECUTABLE_NAME" "$MACOS_DIR/$EXECUTABLE_NAME"
cp "$BUILD_DIR/$EXECUTABLE_NAME" "$CLI_DIR/$CLI_EXECUTABLE_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"
chmod +x "$CLI_DIR/$CLI_EXECUTABLE_NAME"

write_cli_guide


# Apply the transparent Finder icon after signing and final metadata cleanup.
/usr/bin/swift - "$APP_DIR" <<'FINDER_ICON' || exit 1
import AppKit
let app = URL(fileURLWithPath: CommandLine.arguments[1])
let icon = app.appendingPathComponent("Contents/Resources/AppIcon.icns")
guard let image = NSImage(contentsOf: icon),
      NSWorkspace.shared.setIcon(image, forFile: app.path, options: []) else {
    fputs("Failed to apply Finder icon from \(icon.path)\n", stderr)
    exit(1)
}
FINDER_ICON

echo "Built app bundle at $APP_DIR"
