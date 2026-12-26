# Thumbnail Grid Studio

Thumbnail Grid Studio is a native Windows app built with WinUI 3 and .NET 10 that imports multiple videos and exports a video preview image for each one as `JPG` or `PNG`.

![Thumbnail Grid Studio on Windows in dark mode](../../docs/images/windows-main-window-dark.png)

[View the main window in light mode](../../docs/images/windows-main-window-light.png)

## Features

The most important capabilities in the current version are:

- Multi-file import via drag and drop or file picker
- Contact sheet style video preview export with timestamps on every thumbnail
- Per-video manual grids with frame stepping, capture, and automatic gap filling
- Configurable grid, thumbnail size, spacing, colors, metadata visibility, and font sizes
- Bundled FFmpeg 9.1 and FFprobe 9.1 for video decoding and metadata
- Windows 11 style custom title bar and controls
- Persistent settings and separate window sizes, positions, and maximized states for the main window and manual editor
- UI localization in 13 languages based on the Windows display language
- One-click render and export for all loaded videos
- Light gray empty preview state with centered workspace title
- Additional CLI app that can reuse GUI settings and override them via command line

## Choosing frames for one video

Select the pencil next to a video and choose 1 to 10 columns and rows. Drag the timeline to a scene, step through frames with the arrow buttons, then select **Capture**. The next empty slot is selected automatically. Select a filled tile or its timestamp to revisit the frame. Capturing again replaces that slot. Use **Delete** to clear a slot without moving the others.

**Fill empty slots** adds frames after the latest saved timestamp. With an empty grid it samples from 5% to 95% of the video, or the midpoint for one slot. **Reset** clears all slots for this video and keeps the editor open with the same grid size.

Select **Apply and close** to see a green check next to the video. If you close the editor with **X** or **Escape** after making changes, choose **Keep editing** or **Discard**. Discarding restores your previous selection. To remove an applied grid, reopen the editor and select the **Reset to automatic** icon beside the row selector.

The editor and main window use small previews. When you select the green **Play** button in the main window and choose an output folder, the app reads the frames again from the original video at the configured export quality.

The app holds previews and manual selections in memory until you remove the video or close the app. A new session starts with an empty list. Files you explicitly export stay in the output folder. Export handles manual and automatic videos together, using the global settings for styling and output. The CLI continues to select frames automatically.

## Requirements

- Windows 10 (19041) or newer
- .NET SDK 10.0+
- Visual Studio Build Tools / Visual Studio with MSBuild support

## Development

```powershell
powershell -ExecutionPolicy Bypass -File .\apps\windows\build-winui.ps1 -Configuration Release -Platform x64
```

For publish output:

```powershell
powershell -ExecutionPolicy Bypass -File .\apps\windows\publish-winui.ps1 -Configuration Release -Runtime win-x64 -Platform x64
```

The published GUI and `cli/ThumbnailGridStudio-cli.exe` share the tools under `Tools/win-x64`.
Keep both executables and their DLLs together when copying the app. The x64 build uses
[Gyan's FFmpeg 9.1 shared release](https://github.com/GyanD/codexffmpeg/releases/tag/9.1)
from the [same FFmpeg revision as macOS](https://github.com/FFmpeg/FFmpeg/commit/74e4393595cf2b5857f0da925c4e0dd74ea306e5).
The tools are included in the repository. To restore them from the pinned archive with
SHA-256 verification, run the following command from the repository root.

```powershell
powershell -ExecutionPolicy Bypass -File .\apps\windows\ThumbnailGridStudio.WinUI\Scripts\download-ffmpeg.ps1 -Architecture win-x64
```

The GUI and CLI require .NET 10. The publish script includes
`dotnet-runtime-10.0.3-win-x64.exe` in the app folder for offline installation.

Build CLI:

```powershell
dotnet build .\apps\windows\ThumbnailGridStudio.Cli\ThumbnailGridStudio.Cli.csproj -c Release
```

Run CLI:

```powershell
dotnet run --project .\apps\windows\ThumbnailGridStudio.Cli\ThumbnailGridStudio.Cli.csproj -- `
  --input "D:\Videos" `
  --output-dir "D:\Exports" `
  --columns 5 `
  --rows 4 `
  --format png `
  --show-timestamp true
```

The CLI first loads GUI settings from `%LOCALAPPDATA%\ThumbnailGridStudio\settings.json`.
All passed CLI parameters override the loaded values.
See the [Windows CLI reference](../../docs/windows-cli.md) for all options and examples.

The [Windows localization guide](../../docs/windows-localization.md) covers language selection, reading direction and verification.

## Manual grid tests

Run both commands from the repository root on Windows x64 with the .NET 10 SDK. The runner generates short test clips with the bundled FFmpeg tools and removes its temporary files when finished. The second run checks Arabic reading order.

```powershell
dotnet run --project .\apps\windows\ThumbnailGridStudio.Tests -c Release
dotnet run --project .\apps\windows\ThumbnailGridStudio.Tests -c Release -- --rtl
```

Run the same command with `--benchmark` in place of `--rtl` to compare extraction times for 16 frames from a generated ten-second 1080p video. The benchmark reports the previous editor and main window methods alongside the shared preview method.

Use `--autofill "path\to\video.mp4"` to measure a 4 × 5 grid with your own video. The timer starts after reading the track duration and reports when the first batch and the full set of previews are ready. The benchmark keeps the images in memory and leaves the input file unchanged.

For a UI check, use a five-second clip and capture frames at 4.0 s and 0.5 s. Alternate between the first tile and the second list entry. Check that the player, timestamp and slider move together to 80% and 10%. Apply the grid, reopen it, clear a slot and discard the change. Verify the original selection remains and a second video still exports automatically.

## Project Structure

- `apps/windows/ThumbnailGridStudio.WinUI`: WinUI 3 app sources, view models, renderer, and services
- `apps/windows/ThumbnailGridStudio.Cli`: command line renderer
- `apps/windows/ThumbnailGridStudio.WinUI/Assets`: app icon assets
- `apps/windows/ThumbnailGridStudio.WinUI/Tools/win-x64`: bundled `ffmpeg` and `ffprobe`
- `apps/windows/build-winui.ps1`: local build script
- `apps/windows/publish-winui.ps1`: publish script and artifact copy step
- [Windows screenshots](../../docs/images) show the main window in light and dark mode.

## Build Output

To build the local Windows x64 test app, run this command from the repository root.

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\apps\windows\publish-winui.ps1 -TestVersion 2.0.0
```

Open `apps/windows/dist/Thumbnail Grid Studio 2.0.0 Test/Thumbnail Grid Studio 2.0.0 Test.exe` locally. Rebuilding the same test version updates this folder. The test build includes the CLI and FFmpeg and uses the installed .NET 10 runtime. It skips release packaging and leaves the release version unchanged.

The standard release build is generated to:

- `apps/windows/dist/Thumbnail Grid Studio`

Main executable:

- `apps/windows/dist/Thumbnail Grid Studio/ThumbnailGridStudio.exe`

## Notes

- `ffmpeg` and `ffprobe` are bundled, so no separate installation is required.
- Publish includes required WinUI XAML artifacts (`.xbf`, `.pri`) to avoid startup parse errors.
- Exported images use the same base filename as the video, with the selected image extension.
