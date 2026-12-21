using System.Globalization;
using System.Text.Json;

namespace ThumbnailGridStudio.WinUI.Services;

public sealed partial class VideoProcessingService
{
    // Keep the integer PTS through decoding. Round only when crossing the player
    // boundary, using the same conversion for comparisons and returned positions.
    private volatile VideoTimeline? _lastTimeline;

    private sealed record VideoTimeline(FileInfo Source, long Start, decimal TicksPerUnit, TimeSpan Duration)
    {
        // Publish only completed windows. Concurrent exports can replace the cache
        // without changing the timeline or frame list used by an in-flight call.
        public volatile long[] RecentFrames = [];

        public TimeSpan Position(long pts) =>
            TimeSpan.FromTicks((long)Math.Round((pts - Start) * TicksPerUnit));

        // Invert Position using its rounded tick boundary. A fractional frame
        // rate can put an exact, previously captured timestamp just below a unit.
        public long LastUnitAt(TimeSpan position)
        {
            var stamp = Start + (long)Math.Floor((position.Ticks + .5m) / TicksPerUnit);
            return Position(stamp) > position ? stamp - 1 : stamp;
        }

        public string AbsoluteSeconds(TimeSpan position) =>
            ((Start * TicksPerUnit + position.Ticks) / TimeSpan.TicksPerSecond)
                .ToString("0.######", CultureInfo.InvariantCulture);
    }

    public async Task<TimeSpan> GetVideoDurationAsync(string path, CancellationToken token) =>
        (await ReadTimelineAsync(path, token).ConfigureAwait(false)).Duration;

    private async Task<VideoTimeline> ReadTimelineAsync(string path, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var source = new FileInfo(path);
        source.Refresh();
        if (_lastTimeline is { } cached && cached.Source.FullName == source.FullName &&
            cached.Source.LastWriteTimeUtc == source.LastWriteTimeUtc && cached.Source.Length == source.Length)
        {
            return cached;
        }

        var (output, _) = await RunProcessAsync(_tools.FfprobePath,
            [
                "-v", "error", "-select_streams", "V:0", "-show_entries",
                "stream=time_base,start_pts,duration_ts:stream_tags=duration", "-of", "json", path
            ], TimeSpan.FromSeconds(25), token).ConfigureAwait(false);
        using var document = JsonDocument.Parse(output);
        var streams = document.RootElement.GetProperty("streams");
        if (streams.GetArrayLength() == 0)
        {
            throw new UnsupportedVideoException("Error.NoVideo");
        }

        var stream = streams[0];
        var ratio = stream.GetProperty("time_base").GetString()?.Split('/');
        if (ratio is not [var numerator, var denominator] ||
            !int.TryParse(numerator, out var n) || !int.TryParse(denominator, out var d) || n <= 0 || d <= 0)
        {
            throw new UnsupportedVideoException("Error.Duration");
        }

        var unit = (decimal)TimeSpan.TicksPerSecond * n / d;
        var start = stream.TryGetProperty("start_pts", out var pts) ? pts.GetInt64() : 0;
        var duration = TimeSpan.Zero;
        if (stream.TryGetProperty("duration_ts", out var length) && length.GetInt64() > 0)
        {
            duration = TimeSpan.FromTicks((long)Math.Round(length.GetInt64() * unit));
        }
        else if (stream.TryGetProperty("tags", out var tags) && tags.TryGetProperty("DURATION", out var tag))
        {
            // Matroska stores the track end as HH:MM:SS.nnnnnnnnn.
            var end = tag.GetString()?.Split(':');
            if (end is [var hours, var minutes, var seconds] &&
                int.TryParse(hours, out var h) && int.TryParse(minutes, out var m) &&
                decimal.TryParse(seconds, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var s))
            {
                var ticks = (h * 3600m + m * 60m + s) * TimeSpan.TicksPerSecond - start * unit;
                duration = TimeSpan.FromTicks((long)Math.Max(0, Math.Round(ticks)));
            }
        }

        return _lastTimeline = new VideoTimeline(source, start, unit, duration);
    }

    public async Task<TimeSpan> GetFramePositionAsync(
        string path, TimeSpan position, int step, CancellationToken token)
    {
        if (step is < -1 or > 1)
        {
            throw new ArgumentOutOfRangeException(nameof(step));
        }

        var timeline = await ReadTimelineAsync(path, token).ConfigureAwait(false);
        if (timeline.Duration > TimeSpan.Zero && position > timeline.Duration)
        {
            position = timeline.Duration;
        }

        var pts = await FindFrameAsync(path, timeline, position < TimeSpan.Zero ? TimeSpan.Zero : position,
            step, token).ConfigureAwait(false);
        return timeline.Position(pts);
    }

    private async Task<long> FindFrameAsync(
        string path, VideoTimeline timeline, TimeSpan position, int step, CancellationToken token,
        TimeSpan lookAhead = default)
    {
        token.ThrowIfCancellationRequested();
        var recent = timeline.RecentFrames;
        var index = Array.FindLastIndex(recent, pts => timeline.Position(pts) <= position);
        if (index >= 0 && index + step >= 0 &&
            (index + 1 < recent.Length || (step <= 0 && timeline.Position(recent[index]) == position)))
        {
            return recent[index + step];
        }

        // A seek can land on the current keyframe. Include its predecessor and
        // allow for B-frame reordering beyond the requested presentation time.
        // Widen the window when a sparse stream has no adjacent frame in range.
        var before = TimeSpan.FromSeconds(1);
        var after = before + lookAhead;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            var from = position <= before ? "" : timeline.AbsoluteSeconds(position - before);
            var until = timeline.Duration > TimeSpan.Zero && position + after >= timeline.Duration
                ? "" : timeline.AbsoluteSeconds(position + after);
            var (output, error) = await RunProcessAsync(_tools.FfprobePath,
                [
                    "-v", "error", "-select_streams", "V:0", "-read_intervals", $"{from}%{until}",
                    "-show_entries", "frame=best_effort_timestamp", "-of", "json", path
                ], TimeSpan.FromSeconds(45), token).ConfigureAwait(false);
            if (!string.IsNullOrWhiteSpace(error))
            {
                throw new InvalidOperationException(error.Trim());
            }

            using var document = JsonDocument.Parse(output);
            var frames = new List<long>();
            foreach (var frame in document.RootElement.GetProperty("frames").EnumerateArray())
            {
                if (!frame.TryGetProperty("best_effort_timestamp", out var stamp))
                {
                    throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));
                }

                var pts = stamp.GetInt64();
                if (frames.Count == 0 || frames[^1] < pts)
                {
                    frames.Add(pts);
                }
            }

            index = frames.FindLastIndex(pts => timeline.Position(pts) <= position);
            var needEarlier = from.Length > 0 && (index < 0 || index + step < 0);
            // Without a declared duration, bound the search at end-of-file.
            var needLater = until.Length > 0 && index + 1 == frames.Count &&
                (timeline.Duration > TimeSpan.Zero || after < TimeSpan.FromSeconds(64));
            if (needEarlier || needLater)
            {
                if (needEarlier) before *= 4;
                if (needLater) after *= 4;
                continue;
            }

            if (index < 0)
            {
                throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));
            }
            timeline.RecentFrames = frames.ToArray();
            return frames[Math.Clamp(index + step, 0, frames.Count - 1)];
        }
    }

    private static List<string> ManualInput(VideoTimeline timeline, long firstPts, TimeSpan? preroll = null)
    {
        var arguments = new List<string> { "-nostdin", "-v", "error", "-xerror", "-copyts" };
        var seek = timeline.Position(firstPts) - (preroll ?? TimeSpan.FromSeconds(1));
        if (seek > TimeSpan.Zero)
        {
            arguments.AddRange(["-noaccurate_seek", "-seek_timestamp", "1", "-ss", timeline.AbsoluteSeconds(seek)]);
        }
        return arguments;
    }

    public async Task<ThumbnailFrame> ExtractManualFrameAsync(
        string path, TimeSpan timestamp, int maxWidth, int maxHeight, CancellationToken token)
    {
        var frames = await GenerateManualThumbnailsAsync(path, [timestamp], maxWidth, maxHeight, token)
            .ConfigureAwait(false);
        return frames[0];
    }

    public async Task<IReadOnlyList<ThumbnailFrame>> GenerateManualThumbnailsAsync(
        string path, IReadOnlyList<TimeSpan> positions, int maxWidth, int maxHeight, CancellationToken token,
        Func<int, ThumbnailFrame, CancellationToken, Task>? fullResolutionFrameHandler = null)
    {
        var timeline = await ReadTimelineAsync(path, token).ConfigureAwait(false);
        var frames = new List<ThumbnailFrame>(positions.Count);
        var decoded = new Dictionary<TimeSpan, ThumbnailFrame>();
        var width = Math.Max(1, maxWidth);
        var height = Math.Max(1, maxHeight);
        var scale = fullResolutionFrameHandler is null
            ? $",scale={width}:{height}:force_original_aspect_ratio=decrease,format=bgr24,pad={width}:{height}:(ow-iw)/2:(oh-ih)/2"
            : "";
        var directory = Directory.CreateTempSubdirectory("tgs-manual-");
        try
        {
            for (var i = 0; i < positions.Count; i++)
            {
                token.ThrowIfCancellationRequested();
                var timestamp = positions[i];
                if (decoded.TryGetValue(timestamp, out var cached))
                {
                    frames.Add(new ThumbnailFrame(cached.Image, timestamp));
                    continue;
                }
                if (timestamp < TimeSpan.Zero || (timeline.Duration > TimeSpan.Zero && timestamp > timeline.Duration))
                {
                    throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));
                }

                var output = Path.Combine(directory.FullName, $"{i}.bmp");
                await FrameExtractionGate.WaitAsync(token).ConfigureAwait(false);
                try
                {
                    var pts = await FindFrameAsync(path, timeline, timestamp, 0, token).ConfigureAwait(false);
                    var arguments = ManualInput(timeline, pts);
                    arguments.AddRange([
                        "-i", path, "-map", "0:V:0", "-vf", $"select=eq(pts\\,{pts}){scale}",
                        "-frames:v", "1", "-fps_mode", "passthrough", "-c:v", "bmp", output
                    ]);
                    await RunProcessAsync(_tools.FfmpegPath, arguments, TimeSpan.FromSeconds(45), token)
                        .ConfigureAwait(false);
                }
                finally
                {
                    FrameExtractionGate.Release();
                }

                token.ThrowIfCancellationRequested();
                if (!File.Exists(output))
                {
                    throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));
                }
                if (fullResolutionFrameHandler is null)
                {
                    frames.Add(new ThumbnailFrame(output, timestamp));
                    decoded.Add(timestamp, frames[^1]);
                }
                else
                {
                    using var original = new ThumbnailFrame(output, timestamp);
                    await fullResolutionFrameHandler(i, original, token).ConfigureAwait(false);
                    token.ThrowIfCancellationRequested();
                    using var resized = ResizeAndPad(original.Image, width, height);
                    frames.Add(new ThumbnailFrame(resized, timestamp));
                }
                File.Delete(output);
            }
            return frames;
        }
        catch
        {
            foreach (var frame in frames)
            {
                frame.Dispose();
            }
            throw;
        }
        finally
        {
            try { directory.Delete(recursive: true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
