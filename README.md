# Image Resizer

A lightweight macOS SwiftUI app that batch-resizes dropped images and folders of images.

## Behavior

- Drop image files or folders from Finder onto the window.
- Folders are scanned recursively.
- Only images whose longest side is larger than the chosen limit are resized.
- The default maximum dimension is `2400px`.
- Resized files overwrite the originals and keep the original file format.

## Build

```bash
./build_app.sh
```

The finished app bundle is written to `dist/ImageResizer.app`.
