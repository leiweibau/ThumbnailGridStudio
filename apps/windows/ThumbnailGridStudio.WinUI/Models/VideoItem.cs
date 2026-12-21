using ThumbnailGridStudio.WinUI.Helpers;
using ThumbnailGridStudio.WinUI.Services;

namespace ThumbnailGridStudio.WinUI.Models;

public sealed class VideoItem : ObservableObject
{
    private string _statusText = Localizer.Get("View.Status.Ready");
    private ManualGrid? _manualGrid;
    private bool _canEdit;
    private string? _outputPath;

    public required string FilePath { get; init; }
    public required string FileName { get; init; }
    public required TimeSpan Duration { get; init; }
    public required long FileSizeBytes { get; init; }
    public required int Width { get; init; }
    public required int Height { get; init; }
    public required long BitrateBitsPerSecond { get; init; }
    public required string VideoCodec { get; init; }
    public required IReadOnlyList<string> AudioCodecs { get; init; }
    public TimeSpan? VideoDuration { get; set; }

    // Session state belongs to this import, never to the saved app settings.
    public ManualGrid? ManualGrid
    {
        get => _manualGrid;
        internal set
        {
            if (SetProperty(ref _manualGrid, value))
            {
                _previewCache = null;
                OnPropertyChanged(nameof(HasManualGrid));
            }
        }
    }

    // Only keep compressed previews for this import's applied grid. The editor
    // and background renderer each work on a copy of the timestamp mapping.
    private sealed record PreviewCache((int Width, int Height) Size, DateTime Modified,
        Dictionary<TimeSpan, byte[]> Frames);
    private PreviewCache? _previewCache;

    internal Dictionary<TimeSpan, byte[]> GetPreviews((int Width, int Height) size) =>
        _previewCache is { } cache && cache.Size == size && cache.Modified == File.GetLastWriteTimeUtc(FilePath)
            ? new(cache.Frames) : [];

    internal void RememberPreviews((int Width, int Height) size, Dictionary<TimeSpan, byte[]> frames)
    {
        if (ManualGrid is not null)
            _previewCache = new(size, File.GetLastWriteTimeUtc(FilePath), new(frames));
    }

    public bool HasManualGrid => ManualGrid is not null;
    public string EditLabel => Localizer.Get("Manual.Edit");
    public string AppliedLabel => Localizer.Get("Manual.Applied");
    public bool CanEdit
    {
        get => _canEdit;
        internal set => SetProperty(ref _canEdit, value);
    }

    public VideoMetadata Metadata => new(Duration, Width, Height, FileSizeBytes, BitrateBitsPerSecond, VideoCodec, AudioCodecs);

    public string MetadataText =>
        $"{FormatDuration(Duration)}  •  {FormatFileSize(FileSizeBytes)}  •  {Math.Max(Width, 0)} x {Math.Max(Height, 0)} px";

    public string DurationText => FormatDuration(Duration);
    public string FileSizeText => FormatFileSize(FileSizeBytes);
    public string ResolutionText => $"{Math.Max(Width, 0)} x {Math.Max(Height, 0)} px";

    public string StatusText
    {
        get => _statusText;
        set => SetProperty(ref _statusText, value);
    }

    public string? OutputPath
    {
        get => _outputPath;
        set => SetProperty(ref _outputPath, value);
    }

    private static string FormatDuration(TimeSpan duration)
    {
        if (duration.TotalHours >= 1)
        {
            return $"{(int)duration.TotalHours}:{duration.Minutes:00}:{duration.Seconds:00}";
        }

        return $"{duration.Minutes:00}:{duration.Seconds:00}";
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

        return $"{value:0.##} {suffixes[suffix]}";
    }
}
