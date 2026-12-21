using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using ThumbnailGridStudio.WinUI.Models;

namespace ThumbnailGridStudio.WinUI.Services;

public static class ContactSheetRenderer
{
    internal static void RenderPlaceholderPreview(
        string title,
        TimeSpan duration,
        long fileSizeBytes,
        int width,
        int height,
        long bitrateBitsPerSecond,
        string videoCodec,
        IReadOnlyList<string> audioCodecs,
        AppSettings settings,
        bool lightPlaceholder,
        Stream output)
    {
        var count = Math.Max(settings.Columns * settings.Rows, 1);
        var thumbSize = settings.ResolvePlaceholderThumbnailSize();
        var frames = new List<ThumbnailFrame>(count);
        try
        {
            var scale = Math.Min(1d, 160d / Math.Max(thumbSize.Width, thumbSize.Height));
            using var placeholder = CreatePlaceholderThumbnail((int)Math.Round(thumbSize.Width * scale),
                (int)Math.Round(thumbSize.Height * scale), lightPlaceholder);
            for (var i = 0; i < count; i++)
            {
                frames.Add(new ThumbnailFrame(placeholder, TimeSpan.FromSeconds(i * 10)));
            }

            var metadata = new VideoMetadata(
                Duration: duration,
                Width: width,
                Height: height,
                FileSizeBytes: fileSizeBytes,
                BitrateBitsPerSecond: bitrateBitsPerSecond,
                VideoCodec: videoCodec,
                AudioCodecs: audioCodecs ?? Array.Empty<string>());

            Render(metadata, title, frames, settings, (bitmap, _) => bitmap.Save(output, ImageFormat.Jpeg),
                lightPlaceholder, preview: true, placeholder: true);
        }
        finally
        {
            foreach (var frame in frames)
            {
                frame.Dispose();
            }
        }
    }

    public static void RenderAndSave(
        VideoMetadata metadata,
        string fileName,
        IReadOnlyList<ThumbnailFrame> thumbnails,
        AppSettings settings,
        string outputPath,
        bool lightPlaceholder = false)
    {
        Render(metadata, fileName, thumbnails, settings, (bitmap, format) => bitmap.Save(outputPath, format),
            lightPlaceholder, preview: false);
    }

    internal static void RenderManualPreview(VideoMetadata metadata, string fileName,
        IReadOnlyList<TimeSpan> positions, IReadOnlyDictionary<TimeSpan, byte[]> previews,
        AppSettings settings, Stream output)
    {
        var frames = new Dictionary<TimeSpan, ThumbnailFrame>();
        try
        {
            foreach (var time in positions.Distinct())
            {
                using var stream = new MemoryStream(previews[time], writable: false);
                using var image = new Bitmap(stream);
                frames[time] = new ThumbnailFrame(image, time);
            }
            Render(metadata, fileName, positions.Select(time => frames[time]).ToArray(), settings,
                (bitmap, _) => bitmap.Save(output, ImageFormat.Jpeg), lightPlaceholder: false, preview: true);
        }
        finally
        {
            foreach (var frame in frames.Values) frame.Dispose();
        }
    }

    private static void Render(VideoMetadata metadata, string fileName, IReadOnlyList<ThumbnailFrame> thumbnails,
        AppSettings settings, Action<Bitmap, ImageFormat> save, bool lightPlaceholder, bool preview, bool placeholder = false)
    {
        var horizontalPadding = 28;
        var verticalPadding = 28;
        var metadataToGridGap = 10;
        var (thumbWidth, thumbHeight) = placeholder ? settings.ResolvePlaceholderThumbnailSize()
            : preview || thumbnails.Count == 0 ? settings.ResolveThumbnailSize(metadata.Width, metadata.Height)
            : (thumbnails[0].Image.Width, thumbnails[0].Image.Height);
        var gridWidth = settings.Columns * thumbWidth + Math.Max(0, settings.Columns - 1) * settings.Spacing;
        var gridHeight = settings.Rows * thumbHeight + Math.Max(0, settings.Rows - 1) * settings.Spacing;
        var headerHeight = CalculateHeaderHeight(metadata, settings);
        var canvasWidth = horizontalPadding * 2 + gridWidth;
        var canvasHeight = verticalPadding * 2 + headerHeight + metadataToGridGap + gridHeight;

        // Scale the drawing surface, not the finished bitmap. A 10x10 grid of
        // large thumbnails must never allocate an export-size preview.
        var scale = preview ? Math.Min(1d, 960d / Math.Max(canvasWidth, canvasHeight)) : 1d;
        using var bitmap = new Bitmap(Math.Max(1, (int)Math.Round(canvasWidth * scale)),
            Math.Max(1, (int)Math.Round(canvasHeight * scale)));
        using var graphics = Graphics.FromImage(bitmap);
        graphics.ScaleTransform((float)scale, (float)scale);
        graphics.SmoothingMode = SmoothingMode.AntiAlias;
        graphics.InterpolationMode = preview ? InterpolationMode.Bilinear : InterpolationMode.HighQualityBicubic;
        graphics.PixelOffsetMode = preview ? PixelOffsetMode.Default : PixelOffsetMode.HighQuality;
        var lightCanvas = lightPlaceholder && settings.BackgroundHex == "1F2126" && settings.MetadataHex == "FFFFFF";
        graphics.Clear(lightCanvas ? Color.White : ParseHexColor(settings.BackgroundHex, Color.FromArgb(31, 33, 38)));

        var headerTop = verticalPadding;
        var gridTop = verticalPadding + headerHeight + metadataToGridGap;
        DrawHeader(graphics, metadata, fileName, settings, horizontalPadding, headerTop, lightCanvas);
        DrawGrid(graphics, thumbnails, settings, horizontalPadding, gridTop, thumbWidth, thumbHeight, lightPlaceholder);

        var format = settings.ExportFormatIndex == 1 ? ImageFormat.Png : ImageFormat.Jpeg;
        save(bitmap, format);
    }

    private static void DrawHeader(Graphics graphics, VideoMetadata metadata, string fileName, AppSettings settings, int leftPadding, int topY, bool lightCanvas)
    {
        using var direction = new StringFormat();
        if (Localizer.IsRightToLeft) direction.FormatFlags |= StringFormatFlags.DirectionRightToLeft;
        void DrawText(string text, Font font, Brush brush, PointF point)
        {
            if (Localizer.IsRightToLeft) point.X = graphics.VisibleClipBounds.Right - point.X;
            graphics.DrawString(text, font, brush, point, direction);
        }

        var unknownValue = Localizer.Get("Render.Value.Unknown");
        const float secondColumnGapPx = 150f;

        using var titleBrush = new SolidBrush(lightCanvas ? Color.FromArgb(28, 33, 42) : Color.White);
        using var metaBrush = new SolidBrush(lightCanvas ? Color.FromArgb(55, 63, 76) : ParseHexColor(settings.MetadataHex, Color.White));
        using var titleFont = new Font(FontFamily.GenericSansSerif, settings.FileNameFontSize, FontStyle.Bold);
        using var durationFont = new Font(FontFamily.GenericSansSerif, settings.DurationFontSize, FontStyle.Regular);
        using var fileSizeFont = new Font(FontFamily.GenericSansSerif, settings.FileSizeFontSize, FontStyle.Regular);
        using var resolutionFont = new Font(FontFamily.GenericSansSerif, settings.ResolutionFontSize, FontStyle.Regular);
        using var bitrateFont = new Font(FontFamily.GenericSansSerif, settings.BitrateFontSize, FontStyle.Regular);
        using var videoCodecFont = new Font(FontFamily.GenericSansSerif, settings.VideoCodecFontSize, FontStyle.Regular);
        using var audioCodecFont = new Font(FontFamily.GenericSansSerif, settings.AudioCodecFontSize, FontStyle.Regular);

        var y = topY;
        if (settings.ShowFileName)
        {
            var titleText = Path.GetFileName(fileName);
            var titleSize = graphics.MeasureString(titleText, titleFont);
            DrawText(titleText, titleFont, titleBrush, new PointF(leftPadding, y));
            y += (int)Math.Ceiling(titleSize.Height) + 6;
        }

        var durationText = settings.ShowDuration ? Localizer.Label("Render.Label.Duration", FormatDuration(metadata.Duration)) : null;
        var fileSizeText = settings.ShowFileSize ? Localizer.Label("Render.Label.Size", FormatFileSize(metadata.FileSizeBytes)) : null;
        var resolutionText = settings.ShowResolution ? Localizer.Label("Render.Label.Resolution", $"{Math.Max(metadata.Width, 0)} × {Math.Max(metadata.Height, 0)}") : null;
        var bitrateText = settings.ShowBitrate ? Localizer.Label("Render.Label.Bitrate", FormatBitrate(metadata.BitrateBitsPerSecond, unknownValue)) : null;

        var firstColumnWidth = 0f;
        if (!string.IsNullOrWhiteSpace(durationText))
        {
            firstColumnWidth = Math.Max(firstColumnWidth, graphics.MeasureString(durationText, durationFont).Width);
        }

        if (!string.IsNullOrWhiteSpace(resolutionText))
        {
            firstColumnWidth = Math.Max(firstColumnWidth, graphics.MeasureString(resolutionText, resolutionFont).Width);
        }

        var secondColumnX = leftPadding + firstColumnWidth + (firstColumnWidth > 0f ? secondColumnGapPx : 0f);

        if (!string.IsNullOrWhiteSpace(durationText) || !string.IsNullOrWhiteSpace(fileSizeText))
        {
            var line2Height = 0f;
            if (!string.IsNullOrWhiteSpace(durationText))
            {
                DrawText(durationText, durationFont, metaBrush, new PointF(leftPadding, y));
                line2Height = Math.Max(line2Height, graphics.MeasureString(durationText, durationFont).Height);
            }

            if (!string.IsNullOrWhiteSpace(fileSizeText))
            {
                var fileSizeX = !string.IsNullOrWhiteSpace(durationText) ? secondColumnX : leftPadding;
                DrawText(fileSizeText, fileSizeFont, metaBrush, new PointF(fileSizeX, y));
                line2Height = Math.Max(line2Height, graphics.MeasureString(fileSizeText, fileSizeFont).Height);
            }

            y += (int)Math.Ceiling(line2Height) + 4;
        }

        if (!string.IsNullOrWhiteSpace(resolutionText) || !string.IsNullOrWhiteSpace(bitrateText))
        {
            var line3Height = 0f;
            if (!string.IsNullOrWhiteSpace(resolutionText))
            {
                DrawText(resolutionText, resolutionFont, metaBrush, new PointF(leftPadding, y));
                line3Height = Math.Max(line3Height, graphics.MeasureString(resolutionText, resolutionFont).Height);
            }

            if (!string.IsNullOrWhiteSpace(bitrateText))
            {
                var bitrateX = !string.IsNullOrWhiteSpace(resolutionText) ? secondColumnX : leftPadding;
                DrawText(bitrateText, bitrateFont, metaBrush, new PointF(bitrateX, y));
                line3Height = Math.Max(line3Height, graphics.MeasureString(bitrateText, bitrateFont).Height);
            }

            y += (int)Math.Ceiling(line3Height) + 4;
        }

        if (settings.ShowVideoCodec)
        {
            var videoText = Localizer.Label("Render.Label.Video", FormatCodec(metadata.VideoCodec, unknownValue));
            DrawText(videoText, videoCodecFont, metaBrush, new PointF(leftPadding, y));
            var line4Size = graphics.MeasureString(videoText, videoCodecFont);
            y += (int)Math.Ceiling(line4Size.Height) + 4;
        }

        if (settings.ShowAudioCodec)
        {
            IReadOnlyList<string> audioCodecs = metadata.AudioCodecs is { Count: > 0 }
                ? metadata.AudioCodecs
                : new List<string> { unknownValue };

            foreach (var codec in audioCodecs)
            {
                var audioText = Localizer.Label("Render.Label.Audio", FormatCodec(codec, unknownValue));
                DrawText(audioText, audioCodecFont, metaBrush, new PointF(leftPadding, y));
                var lineSize = graphics.MeasureString(audioText, audioCodecFont);
                y += (int)Math.Ceiling(lineSize.Height) + 4;
            }
        }
    }

    private static void DrawSegmentLine(
        Graphics graphics,
        Brush brush,
        float x,
        float y,
        IReadOnlyList<(string Text, Font Font)> segments,
        string separator,
        out int lineHeight)
    {
        var cursorX = x;
        var maxHeight = 0f;

        for (var i = 0; i < segments.Count; i++)
        {
            var segment = segments[i];
            graphics.DrawString(segment.Text, segment.Font, brush, new PointF(cursorX, y));
            var segmentSize = graphics.MeasureString(segment.Text, segment.Font);
            cursorX += segmentSize.Width;
            maxHeight = Math.Max(maxHeight, segmentSize.Height);

            if (i >= segments.Count - 1)
            {
                continue;
            }

            var separatorSize = graphics.MeasureString(separator, segment.Font);
            graphics.DrawString(separator, segment.Font, brush, new PointF(cursorX, y));
            cursorX += separatorSize.Width;
            maxHeight = Math.Max(maxHeight, separatorSize.Height);
        }

        lineHeight = (int)Math.Ceiling(maxHeight);
    }

    private static void DrawGrid(
        Graphics graphics,
        IReadOnlyList<ThumbnailFrame> thumbnails,
        AppSettings settings,
        int leftPadding,
        int topPadding,
        int thumbWidth,
        int thumbHeight,
        bool lightPlaceholder)
    {
        for (var row = 0; row < settings.Rows; row++)
        {
            for (var column = 0; column < settings.Columns; column++)
            {
                var index = row * settings.Columns + column;
                var displayColumn = Localizer.IsRightToLeft ? settings.Columns - 1 - column : column;
                var x = leftPadding + displayColumn * (thumbWidth + settings.Spacing);
                var y = topPadding + row * (thumbHeight + settings.Spacing);
                var target = new Rectangle(x, y, thumbWidth, thumbHeight);

                using (var bgBrush = new SolidBrush(Color.FromArgb(24, 255, 255, 255)))
                {
                    graphics.FillRectangle(bgBrush, target);
                }

                if (index >= thumbnails.Count)
                {
                    continue;
                }

                DrawCoverImage(graphics, thumbnails[index], target);
                if (settings.ShowTimestamp)
                {
                    DrawTimestampBadge(graphics, thumbnails[index].Timestamp, target, settings.TimestampFontSize, lightPlaceholder);
                }
            }
        }
    }

    private static void DrawCoverImage(Graphics graphics, ThumbnailFrame frame, Rectangle target)
    {
        var source = frame.Image;
        var scale = Math.Max(target.Width / (float)source.Width, target.Height / (float)source.Height);
        var drawWidth = source.Width * scale;
        var drawHeight = source.Height * scale;
        var drawX = target.X + (target.Width - drawWidth) / 2f;
        var drawY = target.Y + (target.Height - drawHeight) / 2f;

        graphics.SetClip(target);
        graphics.DrawImage(source, drawX, drawY, drawWidth, drawHeight);
        graphics.ResetClip();
    }

    private static void DrawTimestampBadge(Graphics graphics, TimeSpan timestamp, Rectangle target, float fontSize, bool lightPlaceholder)
    {
        var text = FormatDuration(timestamp);
        using var font = new Font(FontFamily.GenericMonospace, fontSize, FontStyle.Bold);
        var textSize = graphics.MeasureString(text, font);
        var badge = new RectangleF(
            target.Right - textSize.Width - 18f,
            target.Bottom - textSize.Height - 12f,
            textSize.Width + 12f,
            textSize.Height + 6f);

        using var badgeBrush = new SolidBrush(lightPlaceholder ? Color.FromArgb(215, 255, 255, 255) : Color.FromArgb(150, 0, 0, 0));
        using var textBrush = new SolidBrush(lightPlaceholder ? Color.FromArgb(36, 44, 58) : Color.White);
        graphics.FillRectangle(badgeBrush, badge);
        graphics.DrawString(text, font, textBrush, new PointF(badge.X + 6f, badge.Y + 3f));
    }

    private static int CalculateHeaderHeight(VideoMetadata metadata, AppSettings settings)
    {
        using var titleFont = new Font(FontFamily.GenericSansSerif, settings.FileNameFontSize, FontStyle.Bold);
        using var durationFont = new Font(FontFamily.GenericSansSerif, settings.DurationFontSize, FontStyle.Regular);
        using var fileSizeFont = new Font(FontFamily.GenericSansSerif, settings.FileSizeFontSize, FontStyle.Regular);
        using var resolutionFont = new Font(FontFamily.GenericSansSerif, settings.ResolutionFontSize, FontStyle.Regular);
        using var bitrateFont = new Font(FontFamily.GenericSansSerif, settings.BitrateFontSize, FontStyle.Regular);
        using var videoCodecFont = new Font(FontFamily.GenericSansSerif, settings.VideoCodecFontSize, FontStyle.Regular);
        using var audioCodecFont = new Font(FontFamily.GenericSansSerif, settings.AudioCodecFontSize, FontStyle.Regular);

        var height = 18;
        if (settings.ShowFileName)
        {
            height += (int)Math.Ceiling(titleFont.GetHeight()) + 10;
        }

        if (settings.ShowDuration || settings.ShowFileSize)
        {
            var line2Height = Math.Max(durationFont.GetHeight(), fileSizeFont.GetHeight());
            height += (int)Math.Ceiling(line2Height) + 8;
        }

        if (settings.ShowResolution || settings.ShowBitrate)
        {
            var line3Height = Math.Max(resolutionFont.GetHeight(), bitrateFont.GetHeight());
            height += (int)Math.Ceiling(line3Height) + 6;
        }

        if (settings.ShowVideoCodec)
        {
            height += (int)Math.Ceiling(videoCodecFont.GetHeight()) + 6;
        }

        if (settings.ShowAudioCodec)
        {
            var audioLineCount = Math.Max(metadata.AudioCodecs?.Count ?? 0, 1);
            height += audioLineCount * ((int)Math.Ceiling(audioCodecFont.GetHeight()) + 6);
        }

        return Math.Max(height, 18);
    }

    private static Color ParseHexColor(string hex, Color fallback)
    {
        var value = hex.Trim().TrimStart('#');
        if (value.Length != 6)
        {
            return fallback;
        }

        try
        {
            var r = Convert.ToInt32(value[..2], 16);
            var g = Convert.ToInt32(value.Substring(2, 2), 16);
            var b = Convert.ToInt32(value.Substring(4, 2), 16);
            return Color.FromArgb(r, g, b);
        }
        catch
        {
            return fallback;
        }
    }

    private static string FormatDuration(TimeSpan duration)
    {
        if (duration.TotalHours >= 1)
        {
            return $"{(int)duration.TotalHours}:{duration.Minutes:00}:{duration.Seconds:00}";
        }

        return $"{Math.Max(duration.Minutes, 0):00}:{Math.Max(duration.Seconds, 0):00}";
    }

    private static string FormatFileSize(long size)
    {
        string[] suffixes = ["B", "KB", "MB", "GB", "TB"];
        var value = (double)Math.Max(size, 0);
        var suffix = 0;
        while (value >= 1024 && suffix < suffixes.Length - 1)
        {
            value /= 1024;
            suffix += 1;
        }

        return string.Create(Localizer.Culture, $"{value:0.##} {suffixes[suffix]}");
    }

    private static string FormatBitrate(long bitrateBitsPerSecond, string unknownText)
    {
        if (bitrateBitsPerSecond <= 0)
        {
            return unknownText;
        }

        var kbps = bitrateBitsPerSecond / 1000d;
        if (kbps >= 1000d)
        {
            return Localizer.Format("metadata.megabits", kbps / 1000d);
        }

        return Localizer.Format("metadata.kilobits", kbps);
    }

    private static string FormatCodec(string? codecName, string unknownText)
    {
        if (string.IsNullOrWhiteSpace(codecName))
        {
            return unknownText;
        }

        return codecName.Trim();
    }

    private static Bitmap CreatePlaceholderThumbnail(int width, int height, bool light)
    {
        var w = Math.Max(width, 1);
        var h = Math.Max(height, 1);
        var bitmap = new Bitmap(w, h);
        using var g = Graphics.FromImage(bitmap);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;

        using var background = new LinearGradientBrush(
            new Rectangle(0, 0, w, h),
            light ? Color.FromArgb(237, 241, 247) : Color.FromArgb(16, 18, 24),
            light ? Color.FromArgb(207, 216, 229) : Color.FromArgb(5, 7, 11),
            90f);
        g.FillRectangle(background, 0, 0, w, h);

        using var gloss = new GraphicsPath();
        gloss.AddEllipse(-w / 3f, -h * 0.9f, w * 1.6f, h * 2.0f);
        using var glossBrush = new PathGradientBrush(gloss)
        {
            CenterColor = light ? Color.FromArgb(210, 255, 255, 255) : Color.FromArgb(52, 195, 205, 220),
            SurroundColors = [Color.FromArgb(0, 195, 205, 220)]
        };
        g.FillPath(glossBrush, gloss);

        using var borderPen = new Pen(light ? Color.FromArgb(42, 63, 79, 101) : Color.FromArgb(38, 255, 255, 255), 1f);
        g.DrawRectangle(borderPen, 0, 0, w - 1, h - 1);

        return bitmap;
    }
}
