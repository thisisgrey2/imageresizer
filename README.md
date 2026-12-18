# Image Resizer

A lightweight macOS SwiftUI app that batch-resizes dropped images and folders of images.

## Behavior

- Drop image files or folders from Finder onto the window.
- Folders are scanned recursively.
- Only images whose longest side is larger than the chosen limit are resized.
- The default maximum dimension is `2400px`.
- Resized files overwrite the originals and keep the original file format.

## Parallel windows

Press **⌘N** to open an idle window. Each window starts with the last saved
size and keeps its own settings, queue, progress and results. Drop a different
set of files into each window. Further drops in the same window run in order.

Up to three windows can scan or resize at once, one operation per window.
Waiting windows take turns after each image or scan. A window reserves its
files and folders until its queue stops. If another window needs an overlapping
folder or file, wait for the first queue to stop and drop it again.

Cancel affects only the current window. Closing a busy window asks for
confirmation. An image already being written may finish, and completed edits
remain in place. The separate command-line process does not share these locks.

## Build

```bash
./build_app.sh
```

The finished app bundle is written to `dist/ImageResizer.app`.
