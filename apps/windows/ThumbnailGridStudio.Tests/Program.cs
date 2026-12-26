using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;

// Dependency-free regression runner for the WinUI-independent grid and export code.
int passed = 0;
void Check(bool condition, string name)
{
    if (!condition) throw new InvalidOperationException(name);
    Console.WriteLine($"PASS {name}");
    passed++;
}

static TimeSpan S(double seconds) => TimeSpan.FromSeconds(seconds);
var rtl = args.Contains("--rtl");
CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(rtl ? "ar-SA" : "en-US");
_ = Localizer.Get("Manual.Edit");
CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(rtl ? "en-US" : "ar-SA");
Check(Localizer.IsRightToLeft == rtl, "Layout keeps the selected language across culture changes");
Check(FrameTimestamp.Format(S(59.9998)) == "00:01:00.000", "Millisecond rounding carries into next minute");

var savedWindow = new WindowBounds(-1600, 100, 1200, 760, 96, false);
var secondary = new Windows.Graphics.RectInt32(-1920, 40, 1920, 1040);
var primary = new Windows.Graphics.RectInt32(0, 0, 1280, 680);
Check(savedWindow.IsValid && savedWindow.Fit(secondary, 96) is { X: -1600, Y: 100, Width: 1200, Height: 760 },
    "Preserve placement on a screen left of the primary display");
Check(savedWindow.Fit(primary, 96) is { X: 0, Y: 0, Width: 1200, Height: 680 },
    "Recover a window from a removed monitor within the smaller work area");
Check(savedWindow.Fit(secondary, 120) is { X: -1600, Y: 100, Width: 1500, Height: 950 },
    "Restore window size at the new DPI");
Check((savedWindow with { X = 1000, Y = 900, Height = 500 }).Fit(primary, 96) is { X: 80, Y: 180 },
    "Clamp the right and bottom edges to the work area");
Check(!(savedWindow with { Dpi = 0 }).IsValid && !(savedWindow with { Width = -1 }).IsValid,
    "Invalid window settings do not override the defaults");

var draft = new ManualGridDraft(4, 4);
Check(!draft.IsDirty && draft.Build() is null, "Empty draft cannot be applied");
draft.Select(15);
Check(!draft.IsDirty && draft.Capture(S(4)) && draft.SelectedIndex == 0, "Navigation is clean and capture wraps");
Check(!draft.TryResize(4, 3) && draft.Positions[15] == S(4), "Occupied tail prevents shrinking even with gaps");
draft.Clear(15);
Check(draft.TryResize(4, 3) && draft.TryResize(1, 5), "Empty tail can be removed");
Check(!draft.TryResize(0, 3) && !draft.TryResize(11, 1) && draft.TryResize(10, 10), "Size limits");
draft = new ManualGridDraft(5, 1);
draft.Select(1);
draft.Capture(S(12));
draft.Select(3);
draft.Capture(S(1));
Check(!draft.CanAutofill(S(12)) && !draft.CanAutofill(TimeSpan.Zero), "No fill outside track");
Check(draft.Autofill(S(20)) && draft.Positions.SequenceEqual([S(14), S(12), S(16), S(1), S(18)]),
    "Fill gaps after highest timestamp in slot order");
Check(!draft.CanAutofill(S(20)) && !draft.CanCapture && !draft.Capture(S(1)), "Full grid locked");
var applied = draft.Build()!;
draft = new ManualGridDraft(4, 4, applied);
draft.Select(3);
Check(!draft.IsDirty && draft.Capture(S(14)) && !draft.CanCapture, "Explicit replacement and duplicate timestamp");
draft.Clear(2);
Check(draft.Positions[2] is null && draft.Positions[3] == S(14) && applied.Positions[3] == S(1),
    "Deletion keeps positions and draft does not mutate applied state");
draft.Select(4);
draft.ClearAll();
Check(!draft.HasFrames && draft.SelectedIndex == 0 && draft.CanCapture && draft.CanAutofill(S(20))
    && draft.Columns == 5 && draft.Rows == 1 && draft.Build() is null, "Reset clears all slots without resizing");
Check(draft.IsDirty && new ManualGridDraft(4, 4, applied).Positions[4] == S(18),
    "Discarding reset preserves the previously applied video");
draft = new ManualGridDraft(1, 1);
Check(draft.Autofill(S(20)) && draft.Positions.Single() == S(10), "Single slot midpoint");
draft = new ManualGridDraft(3, 1);
Check(draft.Autofill(S(20)) && draft.Positions.SequenceEqual([S(1), S(10), S(19)]), "5 to 95 percent");
draft.ClearAll();
Check(!draft.IsDirty && draft.Capture(S(4)) && draft.Positions[0] == S(4), "Reset restores an empty draft and starts at slot one");

static Color Center(byte[] jpeg)
{
    using var stream = new MemoryStream(jpeg);
    using var bitmap = new Bitmap(stream);
    return bitmap.GetPixel(bitmap.Width / 2, bitmap.Height / 2);
}

var tools = FfmpegService.ResolveTools();
foreach (var path in new[] { tools.FfmpegPath, tools.FfprobePath })
{
    var name = Path.GetFileNameWithoutExtension(path);
    Check(Path.GetFullPath(path).StartsWith(Path.Join(AppContext.BaseDirectory, "Tools") + Path.DirectorySeparatorChar,
        StringComparison.OrdinalIgnoreCase), $"Using bundled {name}");
    using var process = Process.Start(new ProcessStartInfo(path, "-version")
    {
        UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true
    })!;
    var output = await process.StandardOutput.ReadToEndAsync();
    await process.WaitForExitAsync();
    Check(process.ExitCode == 0 && System.Text.RegularExpressions.Regex.IsMatch(output, $@"^{name} version n?9\.1[-\s]"),
        $"{name} 9.1 is available");
}
var processor = new VideoProcessingService(tools);
var directory = Directory.CreateTempSubdirectory("tgs-grid-tests-");
var token = CancellationToken.None;
try
{
    if (args.Contains("--autofill"))
    {
        foreach (var clip in args.SkipWhile(s => s != "--autofill").Skip(1))
        {
            var service = new VideoProcessingService(tools);
            var duration = await service.GetVideoDurationAsync(clip, token);
            var grid = new ManualGridDraft(4, 5);
            grid.Autofill(duration);
            var times = grid.Build()!.Positions;
            var timer = Stopwatch.StartNew();
            long first = -1;
            var images = await service.GenerateManualPreviewsAsync(clip, times, 320, 180, token,
                _ => Interlocked.CompareExchange(ref first, timer.ElapsedMilliseconds, -1));
            timer.Stop();
            Check(images.Count == times.Count, "All slots loaded");
            Console.WriteLine($"{Path.GetFileName(clip)} {images.Count} frames, first {first} ms, all {timer.ElapsedMilliseconds} ms");
        }
        return;
    }
    if (args.Contains("--benchmark"))
    {
        var clip = Path.Combine(directory.FullName, "benchmark.mp4");
        using var generate = Process.Start(new ProcessStartInfo(tools.FfmpegPath)
        {
            UseShellExecute = false, CreateNoWindow = true,
            ArgumentList = { "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=10",
                "-c:v", "libx264", "-preset", "ultrafast", "-g", "60", "-threads", "4", clip }
        })!;
        await generate.WaitForExitAsync();
        Check(generate.ExitCode == 0, "Generated 1080p benchmark clip");
        var grid = new ManualGridDraft(4, 4);
        grid.Autofill(S(10));
        var times = grid.Build()!.Positions;
        foreach (var mode in new[] { "previous-editor", "previous-main", "preview" })
        {
            var service = new VideoProcessingService(tools);
            if (mode == "previous-editor") await service.GetVideoDurationAsync(clip, token);
            var timer = Stopwatch.StartNew();
            if (mode == "preview")
            {
                var thumbnails = await service.GenerateManualPreviewsAsync(clip, times, 320, 180, token);
                timer.Stop();
                using var buffer = new MemoryStream(thumbnails[times[0]]);
                using var sample = new Bitmap(buffer);
                Console.WriteLine($"{mode} {thumbnails.Count} frames {sample.Size} {timer.ElapsedMilliseconds} ms");
                continue;
            }
            var images = mode == "previous-editor"
                ? await RollingTaskPool.MapAsync<TimeSpan, ThumbnailFrame>(times, 2,
                    (t, ct) => service.ExtractManualFrameAsync(clip, t, 320, 180, ct))
                : await service.GenerateManualThumbnailsAsync(clip, times, 320, 180, token);
            timer.Stop();
            Console.WriteLine($"{mode} {images.Count} frames {images[0].Image.Size} {timer.ElapsedMilliseconds} ms");
            foreach (var image in images) image.Dispose();
        }
        return;
    }
    var video = Path.Combine(directory.FullName, "sample.mp4");
    var start = new ProcessStartInfo(tools.FfmpegPath)
    {
        UseShellExecute = false, CreateNoWindow = true,
        ArgumentList = { "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=red:s=320x180:r=10:d=0.5",
            "-f", "lavfi", "-i", "color=blue:s=320x180:r=10:d=0.5", "-f", "lavfi", "-i", "anullsrc=d=3",
            "-filter_complex", "[0:v][1:v]concat=n=2:v=1:a=0[v]", "-map", "[v]", "-map", "2:a",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", video }
    };
    using var ffmpeg = Process.Start(start)!;
    await ffmpeg.WaitForExitAsync();
    Check(ffmpeg.ExitCode == 0, "Test clip generated");
    Check(await processor.GetVideoDurationAsync(video, token) == S(1), "Ignore trailing audio");
    foreach (var step in new[] { 0, -1, 1 })
    {
        var time = await processor.GetFramePositionAsync(video, S(.45), step, token);
        Check(time == TimeSpan.FromMilliseconds(400 + step * 100), $"Visible frame with step {step}");
    }
    using var red = await processor.ExtractManualFrameAsync(video, S(.45), 160, 90, token);
    using var blue = await processor.ExtractManualFrameAsync(video, S(.5), 160, 90, token);
    Check(red.Image.GetPixel(80, 45).R > 220 && blue.Image.GetPixel(80, 45).B > 220, "Exact frame at color boundary");
    var settings = new AppSettings
    {
        ColumnsText = "1", RowsText = "1", ThumbnailWidthText = "160", ThumbnailHeightText = "90",
        ExportFormatIndex = 1, ExportSeparateThumbnails = true, ShowTimestamp = false
    };
    VideoItem Video(ManualGrid? grid) => new()
    {
        FileName = Path.GetFileName(video), FilePath = video, ManualGrid = grid,
        Width = 320, Height = 180, Duration = S(1), FileSizeBytes = new FileInfo(video).Length,
        BitrateBitsPerSecond = 0, VideoCodec = "h264", AudioCodecs = ["aac"]
    };

    var manual = Video(new ManualGrid(3, 1, [S(.5), S(.45), S(.45)]));
    var automatic = Video(null);
    var previews = await processor.GenerateManualPreviewsAsync(video, manual.ManualGrid!.Positions, 4096, 2304, token);
    Check(previews.Count == 2 && Center(previews[S(.45)]).R > 220 && Center(previews[S(.5)]).B > 220,
        "Preview deduplicates timestamps and respects the visible frame at a cut");
    using (var buffer = new MemoryStream(previews[S(.45)]))
    using (var sample = new Bitmap(buffer))
        Check(sample.Width == 160 && sample.Height == 90 && sample.RawFormat.Equals(System.Drawing.Imaging.ImageFormat.Jpeg),
            "Preview uses small JPEGs independently of export format");
    var dense = new ManualGridDraft(10, 10);
    dense.Autofill(S(1));
    var allTimes = dense.Build()!.Positions;
    var callbacks = new System.Collections.Concurrent.ConcurrentBag<TimeSpan>();
    var tiles = await processor.GenerateManualPreviewsAsync(video, allTimes, 320, 180, token,
        batch => { foreach (var time in batch.Keys) callbacks.Add(time); });
    Check(tiles.Count == 100 && callbacks.Order().SequenceEqual(allTimes),
        "Autofill delivers each slot exactly once across parallel batches");
    Check(allTimes.All(time => time < S(.5) ? Center(tiles[time]).R > 220 : Center(tiles[time]).B > 220),
        "Overlapping preview windows preserve the frame on both sides of a cut");
    using (var pending = new CancellationTokenSource())
    {
        try
        {
            await processor.GenerateManualPreviewsAsync(video, allTimes, 320, 180, pending.Token, _ => pending.Cancel());
            throw new Exception("Stale batch completed after cancellation");
        }
        catch (OperationCanceledException) { Check(true, "Reset stops queued preview batches"); }
    }
    var boundary = await processor.GenerateManualPreviewsAsync(video, [S(.5) - TimeSpan.FromTicks(1), S(.5)], 160, 90, token);
    Check(Center(boundary[S(.5) - TimeSpan.FromTicks(1)]).R > 220 && Center(boundary[S(.5)]).B > 220,
        "One tick before a cut still shows the outgoing frame");
    var paused = await processor.GetPlayerPreviewAsync(video, S(.45), 1920, 1080, token);
    using (var buffer = new MemoryStream(paused))
    using (var sample = new Bitmap(buffer))
        Check(sample.Width == 640 && sample.Height == 360 && Center(paused).R > 220, "Player uses a bounded still");
    var captured = VideoProcessingService.CreateTilePreview(paused, (512, 512));
    using (var buffer = new MemoryStream(captured))
    using (var sample = new Bitmap(buffer))
        Check(sample.Width == 160 && sample.Height == 160 && Center(captured).R > 220 && sample.GetPixel(80, 5).R < 20,
            "Capture reuses the visible still and pads a low-resolution tile");
    Check(directory.GetFileSystemInfos().Length == 1, "Previews do not publish output");
    manual.RememberPreviews((4096, 2304), previews);
    var nextSession = Video(null);
    Check(!nextSession.HasManualGrid && nextSession.GetPreviews((4096, 2304)).Count == 0,
        "A fresh import of the same path does not inherit previews or selections");
    var reopened = manual.GetPreviews((4096, 2304));
    reopened.Clear();
    Check(manual.GetPreviews((4096, 2304)).Count == 2 && automatic.GetPreviews((4096, 2304)).Count == 0,
        "An editor reset leaves the applied preview cache intact and isolated by video");
    Check(manual.GetPreviews((160, 90)).Count == 0, "A new thumbnail size invalidates cached previews");
    var outputs = await RollingTaskPool.MapAsync<VideoItem, string>([manual, automatic], 2,
        (item, ct) => VideoExport.ExportAsync(item, directory.FullName, processor, settings, ct));
    Check(outputs[0] != outputs[1] && settings.Columns == 1 && automatic.ManualGrid is null, "Mixed jobs isolate settings and paths");
    using var sheet = new Bitmap(outputs[0]);
    using var auto = new Bitmap(outputs[1]);
    Check(auto.Width == 216 && sheet.Width == 568, "Different grid sizes in one export");
    Check(sheet.GetPixel(rtl ? 460 : 108, sheet.Height - 70).B > 220 && sheet.GetPixel(284, sheet.Height - 70).R > 220
        && sheet.GetPixel(rtl ? 108 : 460, sheet.Height - 70).R > 220, "Unsorted and repeated timestamps follow reading direction");
    var separate = directory.GetFiles("003_00-00-00_450.png", SearchOption.AllDirectories).Single();
    using var frame = new Bitmap(separate.FullName);
    Check(frame.Width == 320 && frame.Height == 180 && frame.GetPixel(160, 90).R > 220, "Numbered full-resolution output");
    var fullSize = settings.CreateRenderSnapshot();
    fullSize.ThumbnailWidthText = "640";
    fullSize.ThumbnailHeightText = "360";
    fullSize.ExportSeparateThumbnails = false;
    using var rendered = new Bitmap(await VideoExport.ExportAsync(manual, directory.FullName, processor, fullSize, token));
    Check(rendered.Width == 2008 && rendered.RawFormat.Equals(System.Drawing.Imaging.ImageFormat.Png),
        "Main render reads original frames at configured dimensions and format despite cached previews");
    var layout = VideoExport.SettingsForGrid(settings, manual.ManualGrid!);
    layout.ThumbnailWidthText = "4096";
    layout.ThumbnailHeightText = "2304";
    using (var placeholder = new MemoryStream())
    {
        ContactSheetRenderer.RenderPlaceholderPreview(manual.FileName, S(1), manual.FileSizeBytes, 320, 180,
            0, "h264", [], layout, true, placeholder);
        placeholder.Position = 0;
        using var sample = new Bitmap(placeholder);
        Check(sample.Width == 960 && sample.Height < 960 && sample.GetPixel(0, 0).R > 220,
            "Light placeholder renders into a bounded memory buffer");
    }
    using var stream = new MemoryStream();
    ContactSheetRenderer.RenderManualPreview(manual.Metadata, manual.FileName, manual.ManualGrid.Positions, previews, layout, stream);
    stream.Position = 0;
    using var preview = new Bitmap(stream);
    Check(preview.Width == 960 && preview.Height < 960 && preview.RawFormat.Equals(System.Drawing.Imaging.ImageFormat.Jpeg),
        "Main window uses a bounded JPEG preview even with large PNG settings");
    Check(preview.GetPixel(rtl ? 800 : 160, preview.Height / 2).B > 220 &&
        preview.GetPixel(rtl ? 160 : 800, preview.Height / 2).R > 220, "Preview matches export direction");
    var changed = Video(manual.ManualGrid);
    changed.RememberPreviews((4096, 2304), previews);
    changed.ManualGrid = null;
    Check(changed.GetPreviews((4096, 2304)).Count == 0, "Returning to automatic selection drops cached previews");
    var existing = directory.GetFileSystemInfos().Select(entry => entry.Name).Order().ToArray();
    try
    {
        await VideoExport.ExportAsync(Video(new ManualGrid(2, 1, [S(.4), S(2)])), directory.FullName,
            processor, settings, token);
        throw new Exception("Invalid video position was accepted");
    }
    catch (InvalidOperationException)
    {
        Check(existing.SequenceEqual(directory.GetFileSystemInfos().Select(entry => entry.Name).Order()),
            "Failed job removes only its staged output");
    }

    using var cancel = new CancellationTokenSource();
    cancel.Cancel();
    try
    {
        await VideoExport.ExportAsync(manual, directory.FullName, processor, settings, cancel.Token);
        throw new Exception("Cancelled export was published");
    }
    catch (OperationCanceledException)
    {
        Check(existing.SequenceEqual(directory.GetFileSystemInfos().Select(entry => entry.Name).Order()),
            "Cancelled job leaves existing outputs intact");
    }

    try
    {
        await processor.GenerateManualPreviewsAsync(video, [S(.5)], 160, 90, cancel.Token);
        throw new Exception("Cancelled preview was returned");
    }
    catch (OperationCanceledException) { Check(true, "Cancelled preview is not returned"); }

    var offset = Path.Combine(directory.FullName, "offset.mp4");
    using var encode = Process.Start(new ProcessStartInfo(tools.FfmpegPath)
    {
        UseShellExecute = false, CreateNoWindow = true,
        ArgumentList = { "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=red:s=160x90:r=24000/1001:d=4",
            "-vf", "drawbox=color=blue:t=fill:enable='eq(n,49)'", "-c:v", "libx264", "-g", "12",
            "-output_ts_offset", "3", offset }
    })!;
    await encode.WaitForExitAsync();
    Check(encode.ExitCode == 0, "Generated fractional-rate video with nonzero start");
    var firstStep = await processor.GetFramePositionAsync(offset, TimeSpan.Zero, 1, token);
    Check(FrameTimestamp.Format(firstStep) == "00:00:00.042" &&
        FrameTimestamp.Format(firstStep, fileName: true) == "00-00-00_042", "Consistent timestamp at 24000/1001 fps");
    var target = await processor.GetFramePositionAsync(offset, S(2.06), 0, token);
    var prior = await processor.GetFramePositionAsync(offset, target, -1, token);
    Check(target.Ticks == (long)Math.Round(49 * 1001m * TimeSpan.TicksPerSecond / 24000), "Frame 49 on original time base");
    var small = await processor.GenerateManualPreviewsAsync(offset, [target, prior, S(0), target], 320, 180, token);
    Check(Center(small[target]).B > 220 && Center(small[prior]).R > 220 && Center(small[S(0)]).R > 220,
        "Preview matches exact offset frames even across separate batches");
    var picks = await processor.GenerateManualThumbnailsAsync(offset, [target, prior, target], 160, 90, token);
    try
    {
        Check(picks[0].Image.GetPixel(80, 45).B > 220 && picks[1].Image.GetPixel(80, 45).R > 220 &&
            picks[2].Image.GetPixel(80, 45).B > 220, "Exact seek past two seconds with stream offset and repeated frame");
    }
    finally
    {
        foreach (var pick in picks) pick.Dispose();
    }

    foreach (var extension in new[] { "mkv", "mov", "avi" })
    {
        var path = Path.Combine(directory.FullName, $"timing.{extension}");
        var avi = extension == "avi";
        // A sparse VFR sequence holds the red frame from 0.4 until 2.5 seconds.
        // AVI instead exercises an unusual fixed rate with a 41.71 ms frame interval.
        var rate = avi ? "100000/4171" : "10";
        var filter = avi ? "drawbox=color=blue:t=fill:enable='eq(n,1)'"
            : "drawbox=color=blue:t=fill:enable='gte(n,5)',setpts=PTS+if(gte(N\\,5)\\,2/TB\\,0)";
        using var create = Process.Start(new ProcessStartInfo(tools.FfmpegPath)
        {
            UseShellExecute = false, CreateNoWindow = true,
            ArgumentList = { "-nostdin", "-v", "error", "-f", "lavfi", "-i", $"color=red:s=160x90:r={rate}:d=1",
                "-vf", filter, "-fps_mode", "passthrough", "-c:v", avi ? "ffv1" : "libx264", path }
        })!;
        await create.WaitForExitAsync();
        Check(create.ExitCode == 0, $"Generated {extension} timing clip");
        var position = avi ? TimeSpan.Zero : S(1.7);
        var held = await processor.GetFramePositionAsync(path, position, 0, token);
        var next = await processor.GetFramePositionAsync(path, position, 1, token);
        var back = await processor.GetFramePositionAsync(path, next, -1, token);
        Check(held == back && held == (avi ? TimeSpan.Zero : S(.4)) && next == (avi ? TimeSpan.FromTicks(417100) : S(2.5)),
            $"{extension} frame step and return");
        var samples = await processor.GenerateManualPreviewsAsync(path, [next, position, held], 320, 180, token);
        Check(Center(samples[next]).B > 220 && Center(samples[position]).R > 220 && Center(samples[held]).R > 220,
            $"{extension} preview matches held frame and next frame");
        if (!avi)
        {
            var gap = await processor.GenerateManualPreviewsAsync(path, [position], 320, 180, token);
            Check(Center(gap[position]).R > 220, $"{extension} sparse single tile falls back to held frame");
        }
        using var result = await processor.ExtractManualFrameAsync(path, next, 160, 90, token);
        Check(result.Image.GetPixel(80, 45).B > 220, $"{extension} frame round trip from source");
    }
}
finally
{
    directory.Delete(recursive: true);
}
Console.WriteLine($"{passed} checks passed.");
