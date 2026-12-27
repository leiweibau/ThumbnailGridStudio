# Thumbnail Grid Studio

Thumbnail Grid Studio is a native macOS app built with SwiftUI that imports multiple videos and exports a video preview image for each one as `JPG` or `PNG`.

![Thumbnail Grid Studio on macOS in dark mode](../../docs/images/macos-main-window-dark.png)

[View the main window in light mode](../../docs/images/macos-main-window-light.png)

## Features

The most important capabilities in the current version are:

- Multi-file import via drag and drop or file picker
- Contact sheet style video preview export with timestamps on every thumbnail
- Configurable grid, thumbnail size, spacing, colors, metadata visibility, and font sizes
- Built-in `ffmpeg` and `ffprobe` for broader format support such as `mkv`, `avi`, and `webm`
- Universal macOS app bundle for Apple Silicon and Intel
- Persistent settings across app restarts
- Localized in 13 languages, including Simplified Chinese and Arabic
- One-click render and export for all loaded videos
- Light and dark placeholder preview artwork that follows the current macOS appearance
- Additional CLI tool for batch contact-sheet export

## Manual grids (macOS 2.0)

![Manual thumbnail editor on macOS showing a selected frame in a 4 × 4 grid](../../docs/images/macos-manual-thumbnail-editor.png)

Video stills: [Big Buck Bunny](https://peach.blender.org/), © 2008 Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

Select the pencil next to a video to open the editor. Set rows and columns for that video,
seek or step through the video frame by frame, and select **Capture**. The next empty
position is selected automatically. Select an existing tile to replace it, or use Delete
to clear it. **Autofill** fills only empty positions after the latest selected timestamp.

**Apply and Close** requires a complete grid. A green check mark identifies manual grids.
Reopen the editor to make changes, cancel to keep the previous configuration, or reset
to automatic selection. Selections last until you remove the video or quit the app.

Manual and automatic grids export together. The export reads the original video in grid
order, using the global thumbnail size, metadata and separate-image settings. If a video
cannot play natively, the editor prepares a temporary playback copy. Some codecs require
a lower-resolution preview without audio. This does not change the source or export.

## Export Safety and Limits

The app never replaces an existing contact sheet or separate-image folder. For
conflicting names in one batch, the first listed video gets the destination;
later conflicts are reported in the list. Use different names or output folders.
Stop cancels pending work and keeps completed exports.

Contact sheets are limited to 32 million pixels and 16,384 pixels per side,
including headers and spacing. Large grids reduce parallelism automatically.
Previews are capped at 1,600 pixels on the longer side, with up to 12 in memory.
An evicted preview is read back from its exported file when selected.

## Requirements

- macOS 13 or newer
- Xcode Command Line Tools or Xcode with Swift 6
- `nasm` available on `PATH` for `ffmpeg` builds

## Development

```bash
swift build
swift run
```

You can also open `Package.swift` directly in Xcode.

See the [macOS CLI reference](../../docs/macos-cli.md) for all options and examples.

## Project Structure

- `Sources/ThumbnailGridStudio`: SwiftUI app, view models, renderer, and services
- `Sources/ThumbnailGridStudio/Resources`: preview placeholder artwork
- `Sources/ThumbnailGridStudioLocalization/Resources`: shared GUI and CLI translations
- `Resources/Info.plist`: bundle metadata for the packaged app
- `Scripts/build-ffmpeg.sh`: builds bundled `ffmpeg` and `ffprobe` binaries from a pinned official FFmpeg revision
- `Scripts/package-app.sh`: builds the native `.app` bundle
- `Scripts/package-notarized-app.sh`: signs, notarizes, staples, and validates a distribution build
- `icon.png`: source image for the app icon

## Build the App Bundle

```bash
bash Scripts/build-ffmpeg.sh
bash Scripts/package-app.sh
```

After that, the native macOS app will be available at `dist/Thumbnail Grid Studio.app`.

The packaging step also creates `dist/ThumbnailGridStudio-<version>-macOS-universal.zip`.

## Signed and Notarized Distribution Build

The distribution script requires a valid `Developer ID Application` certificate
with its private key in the login keychain. Verify that macOS can use it:

```bash
security find-identity -v -p codesigning
```

Store notarization credentials once. Omitting `--password` keeps the
app-specific password out of shell history and opens a secure prompt:

```bash
xcrun notarytool store-credentials ThumbnailGridStudio \
  --apple-id "developer@example.com" \
  --team-id "TEAMID"
```

Then build, sign, notarize, staple, and validate the app:

```bash
NOTARY_PROFILE=ThumbnailGridStudio bash Scripts/package-notarized-app.sh
```

If the keychain contains more than one Developer ID identity, select one
explicitly:

```bash
SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" \
NOTARY_PROFILE=ThumbnailGridStudio \
bash Scripts/package-notarized-app.sh
```

The script signs the bundled FFmpeg tools and CLI before signing the outer app,
enables the hardened runtime, requests secure timestamps, submits the ZIP with
`notarytool`, staples the accepted ticket, and checks the result with
`codesign`, `stapler`, and Gatekeeper.

## Reproducible Build Notes

- `Scripts/ffmpeg-version.sh` pins FFmpeg 9.1 (`n9.1`) to commit `74e4393595cf2b5857f0da925c4e0dd74ea306e5`.
- After changing the pin, rerun `bash Scripts/build-ffmpeg.sh`. Packaging checks both `ffmpeg` and `ffprobe` for the expected version and architecture before building the app.
- The macOS shell scripts are tracked with LF line endings via Git attributes. Keep those files on LF to avoid `pipefail` shell errors.

## Running a Local Unsigned Build

If macOS blocks the app because it is not notarized, use one of these methods:

1. Move `Thumbnail Grid Studio.app` to `Applications`.
2. In Finder, right-click the app and choose `Open`.
3. Confirm the security dialog with `Open`.

Alternatively:

1. Open `System Settings > Privacy & Security`.
2. Scroll to the security section after a blocked launch attempt.
3. Allow the app to open anyway, then launch it again.

In some cases with unsigned apps, you may also need:

```bash
xattr -r -d com.apple.quarantine /Applications/Thumbnail\ Grid\ Studio.app
```

## Notes

- The app icon is generated from `icon.png` during packaging.
- `ffmpeg` and `ffprobe` are bundled inside the app, so no separate installation is required.
- Exported images use the same base filename as the video, with the selected image extension.
