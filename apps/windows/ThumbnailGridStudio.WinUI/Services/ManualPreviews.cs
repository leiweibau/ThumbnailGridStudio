using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;

namespace ThumbnailGridStudio.WinUI.Services;

public sealed partial class VideoProcessingService
{
    // Preview bytes can be shared between WinUI and the contact sheet without
    // cloning bitmaps. Export always decodes the chosen timestamps separately.
    internal async Task<Dictionary<TimeSpan, byte[]>> GenerateManualPreviewsAsync(
        string path, IEnumerable<TimeSpan> positions, int width, int height, CancellationToken token,
        Action<Dictionary<TimeSpan, byte[]>>? onBatch = null)
    {
        token.ThrowIfCancellationRequested();
        var times = positions.Distinct().Order().ToArray();
        if (times.Length == 0) return [];
        var timeline = await ReadTimelineAsync(path, token).ConfigureAwait(false);
        var size = PreviewSize(width, height, 160);
        var batches = new List<TimeSpan[]>();
        for (int first = 0, end; first < times.Length; first = end)
        {
            // Share seeks for nearby slots, but never decode through long gaps.
            end = first + 1;
            while (end < times.Length && end - first < 24 &&
                   times[end] - times[end - 1] <= TimeSpan.FromSeconds(2) &&
                   times[end] - times[first] <= TimeSpan.FromSeconds(5))
                end++;
            batches.Add(times[first..end]);
        }

        var results = await RollingTaskPool.MapAsync<TimeSpan[], Dictionary<TimeSpan, byte[]>>(
            batches, MaxConcurrentFrameExtractions,
            (batch, ct) => DecodePreviewBatchAsync(timeline with { }, batch, size, ct, tiles: true),
            onBatch, token).ConfigureAwait(false);
        return results.SelectMany(batch => batch).ToDictionary();
    }

    internal async Task<byte[]> GetPlayerPreviewAsync(
        string path, TimeSpan position, int width, int height, CancellationToken token)
    {
        var timeline = await ReadTimelineAsync(path, token).ConfigureAwait(false);
        var frames = await DecodePreviewBatchAsync(timeline, [position], PreviewSize(width, height, 640), token)
            .ConfigureAwait(false);
        return frames[position];
    }

    // The paused player already decoded the visible frame. A manual capture
    // can make its tile locally without launching FFmpeg a second time.
    internal static byte[] CreateTilePreview(byte[] still, (int Width, int Height) size)
    {
        var (width, height) = PreviewSize(size.Width, size.Height, 160);
        using var input = new MemoryStream(still, writable: false);
        using var source = new Bitmap(input);
        using var tile = new Bitmap(width, height);
        using (var graphics = Graphics.FromImage(tile))
        {
            graphics.Clear(Color.Black);
            graphics.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.Bilinear;
            var scale = Math.Min((float)width / source.Width, (float)height / source.Height);
            var w = source.Width * scale;
            var h = source.Height * scale;
            graphics.DrawImage(source, (width - w) / 2, (height - h) / 2, w, h);
        }
        using var output = new MemoryStream();
        tile.Save(output, ImageFormat.Jpeg);
        return output.ToArray();
    }

    private static (int Width, int Height) PreviewSize(int width, int height, int maxEdge)
    {
        if (width <= 0 || height <= 0) (width, height) = (640, 360);
        var scale = Math.Min(1d, (double)maxEdge / Math.Max(width, height));
        return (Math.Max(1, (int)Math.Round(width * scale)), Math.Max(1, (int)Math.Round(height * scale)));
    }

    private async Task<Dictionary<TimeSpan, byte[]>> DecodePreviewBatchAsync(
        VideoTimeline timeline, TimeSpan[] times, (int Width, int Height) size, CancellationToken token,
        bool tiles = false)
    {
        if (times[0] < TimeSpan.Zero || (timeline.Duration > TimeSpan.Zero && times[^1] > timeline.Duration))
            throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));

        await FrameExtractionGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            if (tiles)
            {
                var targets = times.Select(timeline.LastUnitAt).ToArray();
                try
                {
                    var images = await ReadPreviewImagesAsync(timeline, times, targets, size, token, fastSeek: true)
                        .ConfigureAwait(false);
                    if (images is not null) return images;
                }
                catch (InvalidOperationException) when (!token.IsCancellationRequested)
                {
                    // Some demuxers cannot seek directly to the requested window.
                    // Retry below with the normal preroll and decoded timestamps.
                }
            }

            // Sparse VFR streams can hold the previous frame longer than the
            // preview window. Resolve their exact timestamps as for the player.
            var pts = new long[times.Length];
            for (var i = 0; i < times.Length; i++)
                pts[i] = await FindFrameAsync(timeline.Source.FullName, timeline, times[i], 0, token, times[^1] - times[i])
                    .ConfigureAwait(false);
            return await ReadPreviewImagesAsync(timeline, times, pts, size, token, fastSeek: false)
                .ConfigureAwait(false) ?? throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));
        }
        finally
        {
            FrameExtractionGate.Release();
        }
    }

    private static string PreviewFilter(long[] targets, long window, string scale)
    {
        // Keep only the last frame at or before each target. Trim before
        // reversing so neither memory nor decoding grows with the video length.
        if (targets.Length == 1)
            return $"trim=start_pts={targets[0] - window}:end_pts={targets[0] + 1},{scale},reverse";

        // Scale the candidates once before sharing them between overlapping
        // intervals. Each branch contributes one frame in timestamp order.
        var candidates = string.Join("+", targets.Select(p => $"between(pts\\,{p - window}\\,{p})"));
        var indexes = Enumerable.Range(0, targets.Length);
        var inputs = string.Concat(indexes.Select(i => $"[in{i}]"));
        var outputs = string.Concat(indexes.Select(i => $"[out{i}]"));
        var branches = string.Concat(targets.Select((p, i) =>
            $"[in{i}]trim=start_pts={p - window}:end_pts={p + 1},reverse,trim=end_frame=1,setpts=PTS-STARTPTS[out{i}];"));
        return $"trim=end_pts={targets[^1] + 1},select={candidates},{scale},split={targets.Length}{inputs};" +
               $"{branches}{outputs}concat=n={targets.Length}:v=1:a=0,setpts=N/TB";
    }

    private async Task<Dictionary<TimeSpan, byte[]>?> ReadPreviewImagesAsync(
        VideoTimeline timeline, TimeSpan[] times, long[] pts, (int Width, int Height) size,
        CancellationToken token, bool fastSeek)
    {
        var path = timeline.Source.FullName;
        var unique = pts.Distinct().Order().ToArray();
        var (width, height) = size;
        var scale = $"scale={width}:{height}:force_original_aspect_ratio=decrease:flags=fast_bilinear," +
            $"format=yuvj444p,pad={width}:{height}:(ow-iw)/2:(oh-ih)/2";
        var window = fastSeek ? (long)Math.Ceiling(100 * TimeSpan.TicksPerMillisecond / timeline.TicksPerUnit) : 0;
        var filter = fastSeek ? PreviewFilter(unique, window, scale)
            : "select=" + string.Join("+", unique.Select(p => $"eq(pts\\,{p})")) + "," + scale;
        var arguments = fastSeek
            ? ManualInput(timeline, Math.Max(timeline.Start, unique[0] - window), TimeSpan.FromMilliseconds(1))
            : ManualInput(timeline, unique[0]);
        arguments.AddRange([
            "-threads", "2", "-filter_threads", "1", "-i", path, "-map", "0:V:0", "-vf", filter,
            "-frames:v", unique.Length.ToString(CultureInfo.InvariantCulture), "-fps_mode", "passthrough",
            "-threads:v", "1", "-c:v", "mjpeg", "-q:v", "8", "-map_metadata", "-1", "-f", "image2pipe", "pipe:1"
        ]);
        using var output = new MemoryStream();
        await RunProcessAsync(_tools.FfmpegPath, arguments, TimeSpan.FromSeconds(45), token, output)
            .ConfigureAwait(false);

        // Our MJPEG encoder emits concatenated JPEGs without embedded thumbnails.
        // Require one complete image per selected PTS before assigning any slot.
        var images = new Dictionary<long, byte[]>();
        var bytes = output.GetBuffer();
        var length = (int)output.Length;
        var start = 0;
        foreach (var stamp in unique)
        {
            token.ThrowIfCancellationRequested();
            var end = bytes.AsSpan(start, length - start).IndexOf((ReadOnlySpan<byte>)[0xff, 0xd9]);
            if (end < 2 || bytes[start] != 0xff || bytes[start + 1] != 0xd8)
                return null;
            images[stamp] = bytes[start..(start + end + 2)];
            start += end + 2;
        }
        if (start != length) return null;
        var result = new Dictionary<TimeSpan, byte[]>();
        for (var i = 0; i < times.Length; i++) result[times[i]] = images[pts[i]];
        return result;
    }
}
