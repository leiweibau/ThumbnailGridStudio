# Thumbnail Grid Studio CLI for macOS

The [macOS app](../apps/macos/README.md) includes the native command-line tool `thumbnail-grid-studio-cli`.

The CLI uses `LC_ALL`, `LC_MESSAGES` or `LANG` in that order, then the
macOS language preferences. Unsupported languages fall back to English.
For example, `LC_ALL=zh_CN.UTF-8 thumbnail-grid-studio-cli --help` displays
help in Simplified Chinese.

## Quick Start

```bash
./thumbnail-grid-studio-cli --h
```

```bash
./thumbnail-grid-studio-cli \
  --input /path/video1.mp4 \
  --input /path/video2.mkv \
  --output-dir /path/output
```

## Parameters

The CLI checks all output names before rendering. If a target already exists or
two inputs resolve to the same output name, the command fails without overwriting
files. Use a fresh output directory or rename the inputs. A grid may contain up
to 100 images. The final sheet, including headers and spacing, must fit within
32 million pixels and 16,384 pixels per side.

- `--h`, `-h`, `--help`  
  Show help output.

- `--input <file>`  
  Input video file. Can be used multiple times.

- `--output-dir <directory>`  
  Output directory for rendered images. Required.

- `--columns <int>`  
  Grid columns. Falls back to GUI setting.

- `--rows <int>`  
  Grid rows. Falls back to GUI setting.

- `--format <jpg|png>`  
  Export format. Falls back to GUI setting.

- `--width <px>`  
  Thumbnail width. Falls back to GUI setting / auto-size logic.

- `--height <px>`  
  Thumbnail height. Falls back to GUI setting / auto-size logic.

- `--spacing <px>`  
  Spacing between thumbnails. Falls back to GUI setting.

- `--background <RRGGBB>`  
  Contact-sheet background color. Falls back to GUI setting.

- `--metadata-color <RRGGBB>`  
  Metadata text color in header. Falls back to GUI setting.

- `--show-title <bool>`  
  Show or hide the filename header. Falls back to GUI setting.

- `--show-duration <bool>`  
  Show or hide the duration line in the header. Falls back to GUI setting.

- `--show-file-size <bool>`  
  Show or hide the file size line in the header. Falls back to GUI setting.

- `--show-resolution <bool>`  
  Show or hide the resolution line in the header. Falls back to GUI setting.

- `--show-bitrate <bool>`  
  Show or hide the bitrate line in the header. Falls back to GUI setting.

- `--show-video-codec <bool>`  
  Show or hide the video codec line in the header. Falls back to GUI setting.

- `--show-audio-codec <bool>`  
  Show or hide the audio codec lines in the header. Falls back to GUI setting.

- `--show-timestamp <bool>`  
  Show or hide timestamp badges on thumbnails. Falls back to GUI setting.

- `--file-name-font-size <n>`  
  Header file name font size. Falls back to GUI setting.

- `--duration-font-size <n>`  
  Duration font size. Falls back to GUI setting.

- `--file-size-font-size <n>`  
  File size font size. Falls back to GUI setting.

- `--resolution-font-size <n>`  
  Resolution font size. Falls back to GUI setting.

- `--bitrate-font-size <n>`  
  Bitrate font size. Falls back to GUI setting.

- `--video-codec-font-size <n>`  
  Video codec font size. Falls back to GUI setting.

- `--audio-codec-font-size <n>`  
  Audio codec font size. Falls back to GUI setting.

- `--timestamp-font-size <n>`  
  Timestamp badge font size. Falls back to GUI setting.

## Fallback Behavior

If a style/layout parameter is not provided via CLI, the tool loads the value from the GUI app settings (`UserDefaults`) first.

This includes:

- colors
- metadata visibility
- font sizes
- export format
- grid size
- thumbnail size
- spacing

If no GUI value exists, built-in defaults are used.

## Examples

### 1) Use GUI settings except `rows`

```bash
./thumbnail-grid-studio-cli \
  --input /Users/you/Movies/demo.mov \
  --output-dir /Users/you/Exports \
  --rows 5
```

### 2) Force PNG with custom colors

```bash
./thumbnail-grid-studio-cli \
  --input /Users/you/Movies/demo.mov \
  --output-dir /Users/you/Exports \
  --format png \
  --background 2D3340 \
  --metadata-color FFFFFF
```

### 3) Fully custom typography

```bash
./thumbnail-grid-studio-cli \
  --input /Users/you/Movies/demo.mov \
  --output-dir /Users/you/Exports \
  --file-name-font-size 36 \
  --duration-font-size 22 \
  --file-size-font-size 22 \
  --resolution-font-size 22 \
  --bitrate-font-size 22 \
  --video-codec-font-size 18 \
  --audio-codec-font-size 18 \
  --timestamp-font-size 16
```

### 4) Hide selected metadata

```bash
./thumbnail-grid-studio-cli \
  --input /Users/you/Movies/demo.mov \
  --output-dir /Users/you/Exports \
  --show-file-size false \
  --show-resolution false \
  --show-bitrate false \
  --show-video-codec false \
  --show-audio-codec false \
  --show-timestamp false
```
