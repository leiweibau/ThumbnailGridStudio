using System.Collections.ObjectModel;
using System.Globalization;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Media.Imaging;
using ThumbnailGridStudio.WinUI.Helpers;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;
using Windows.Graphics.Imaging;

namespace ThumbnailGridStudio.WinUI.ViewModels;

public sealed class MainViewModel : ObservableObject
{
    private const int MaxConcurrentImports = 4;
    private static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mp4", ".mov", ".m4v", ".avi", ".mkv", ".webm"
    };

    private readonly DispatcherQueue? _dispatcherQueue;
    private bool _isWorking;
    private int _completed;
    private int _total;
    private string _lastError = string.Empty;
    private VideoItem? _selectedVideo;
    private BitmapSource? _previewImage;
    private CancellationTokenSource? _previewCts;
    private CancellationTokenSource? _settingsSaveCts;
    private bool _isLoadingSettings;
    private string? _placeholderPreviewKey;
    private bool _lightPlaceholder;
    private bool _pendingPreviewRefresh;
    private bool _isEditing;
    private long _settingsRevision;

    public MainViewModel()
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();

        Videos.CollectionChanged += (_, _) => NotifyUiStateChanged();
        Settings.PropertyChanged += (_, e) =>
        {
            if (_isLoadingSettings)
            {
                return;
            }

            if (IsDerivedSettingProperty(e.PropertyName))
            {
                return;
            }

            if (IsPreviewSettingProperty(e.PropertyName))
            {
                _settingsRevision++;
                TriggerPreviewRefresh();
            }

            QueueSettingsSave();
        };
        _ = LoadSettingsAsync();
    }

    public ObservableCollection<VideoItem> Videos { get; } = [];
    public AppSettings Settings { get; } = new();

    public VideoItem? SelectedVideo
    {
        get => _selectedVideo;
        set
        {
            if (SetProperty(ref _selectedVideo, value))
            {
                NotifyUiStateChanged();
                NotifySelectedVideoChanged();
                TriggerPreviewRefresh();
            }
        }
    }

    public bool IsWorking
    {
        get => _isWorking;
        private set
        {
            if (SetProperty(ref _isWorking, value))
            {
                NotifyUiStateChanged();
                UpdateEditAvailability();
                if (!value && _pendingPreviewRefresh)
                {
                    _pendingPreviewRefresh = false;
                    TriggerPreviewRefresh();
                }
            }
        }
    }

    public double ProgressPercent => _total <= 0 ? 0 : (_completed / (double)_total) * 100d;
    public string ProgressText => _total <= 0 ? string.Empty : $"{_completed}/{_total}";

    public string LastError
    {
        get => _lastError;
        internal set => SetProperty(ref _lastError, value);
    }

    public BitmapSource? PreviewImage
    {
        get => _previewImage;
        private set
        {
            if (SetProperty(ref _previewImage, value))
            {
                if (value is null)
                {
                    _placeholderPreviewKey = null;
                }

                OnPropertyChanged(nameof(HasPreview));
            }
        }
    }

    public bool HasPreview => PreviewImage is not null;
    public string SelectedTitle => SelectedVideo?.FileName ?? Localizer.Get("View.PreviewFallbackTitle");
    public string SelectedDuration => SelectedVideo?.DurationText ?? "00:00";
    public string SelectedFileSize => SelectedVideo?.FileSizeText ?? "0 KB";
    public string SelectedResolution => SelectedVideo?.ResolutionText ?? "0 x 0 px";

    public bool IsEditing
    {
        get => _isEditing;
        internal set
        {
            if (!SetProperty(ref _isEditing, value)) return;
            NotifyUiStateChanged();
            UpdateEditAvailability();
        }
    }

    private void UpdateEditAvailability()
    {
        foreach (var video in Videos) video.CanEdit = !IsWorking && !IsEditing;
    }

    public bool CanAdd => !IsWorking && !IsEditing;
    public bool CanRemove => SelectedVideo is not null && CanAdd;
    public bool CanClear => Videos.Count > 0 && CanAdd;
    public bool CanExport => Videos.Count > 0 && CanAdd;
    public string DefaultOutputDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
        "ThumbnailGridStudio",
        "Exports");

    public async Task AddVideosAsync(IEnumerable<string> filePaths)
    {
        if (!CanAdd) return;
        LastError = string.Empty;
        IsWorking = true;

        try
        {
            var tools = FfmpegService.ResolveTools();
            var processor = new VideoProcessingService(tools);

            var existing = new HashSet<string>(Videos.Select(v => v.FilePath), StringComparer.OrdinalIgnoreCase);
            var candidates = filePaths
                .Where(File.Exists)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .Where(path => !existing.Contains(path))
                .ToList();

            var unsupportedExtensionCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var inputs = new List<string>(candidates.Count);
            foreach (var path in candidates)
            {
                if (IsSupportedVideo(path))
                {
                    inputs.Add(path);
                    continue;
                }

                AddExtensionCount(unsupportedExtensionCounts, path);
            }

            _completed = 0;
            _total = inputs.Count;
            NotifyProgress();

            var indexedInputs = inputs.Select((path, index) => (path, index)).ToList();
            var importResults = await RollingTaskPool.MapAsync(
                indexedInputs,
                MaxConcurrentImports,
                async (entry, cancellationToken) =>
                {
                    try
                    {
                        var metadata = await processor.LoadMetadataAsync(entry.path, cancellationToken).ConfigureAwait(false);
                        return new ImportResult(entry.path, metadata, null, false);
                    }
                    catch (Exception ex)
                    {
                        var unsupported = ex is UnsupportedVideoException || IsUnsupportedImportError(ex.Message);
                        return new ImportResult(entry.path, null, ex.Message, unsupported);
                    }
                },
                _ =>
                {
                    Interlocked.Increment(ref _completed);
                    RunOnUi(NotifyProgress);
                });

            foreach (var result in importResults)
            {
                if (result.Metadata is not null)
                {
                    var item = new VideoItem
                    {
                        FilePath = result.Path,
                        FileName = Path.GetFileName(result.Path),
                        Duration = result.Metadata.Duration,
                        FileSizeBytes = result.Metadata.FileSizeBytes,
                        Width = result.Metadata.Width,
                        Height = result.Metadata.Height,
                        BitrateBitsPerSecond = result.Metadata.BitrateBitsPerSecond,
                        VideoCodec = result.Metadata.VideoCodec,
                        AudioCodecs = result.Metadata.AudioCodecs ?? Array.Empty<string>()
                    };

                    Videos.Add(item);
                    SelectedVideo ??= item;
                    continue;
                }

                if (!string.IsNullOrWhiteSpace(result.Error))
                {
                    if (result.IsUnsupported)
                    {
                        AddExtensionCount(unsupportedExtensionCounts, result.Path);
                    }
                    else
                    {
                        LastError = string.Format(
                            CultureInfo.CurrentCulture,
                            Localizer.Get("View.Error.ImportFailed"),
                            Path.GetFileName(result.Path),
                            result.Error);
                    }
                }
            }

            if (unsupportedExtensionCounts.Count > 0)
            {
                var summary = FormatUnsupportedExtensionSummary(unsupportedExtensionCounts);
                LastError = string.Format(
                    CultureInfo.CurrentCulture,
                    Localizer.Get("View.Error.UnsupportedExtensions"),
                    summary);
            }
        }
        catch (Exception ex)
        {
            LastError = ex.Message;
        }
        finally
        {
            IsWorking = false;
        }
    }

    public async Task RenderAllAsync(string outputDirectory)
    {
        if (!CanExport) return;
        _previewCts?.Cancel();
        _pendingPreviewRefresh = true;
        LastError = string.Empty;
        IsWorking = true;

        try
        {
            var tools = FfmpegService.ResolveTools();
            var processor = new VideoProcessingService(tools);
            Directory.CreateDirectory(outputDirectory);
            var snapshot = Videos.ToList();
            var revision = _settingsRevision;
            var renderSettings = Settings.CreateRenderSnapshot();

            _completed = 0;
            _total = snapshot.Count;
            NotifyProgress();

            foreach (var item in snapshot)
            {
                item.StatusText = Localizer.Get("View.Status.Waiting");
            }

            await RollingTaskPool.MapAsync(
                snapshot,
                renderSettings.RenderConcurrency,
                async (item, cancellationToken) =>
                {
                    await RenderSingleAsync(
                        item,
                        outputDirectory,
                        processor,
                        renderSettings,
                        revision,
                        cancellationToken).ConfigureAwait(false);
                    return true;
                });
        }
        catch (Exception ex)
        {
            LastError = ex.Message;
        }
        finally
        {
            IsWorking = false;
        }
    }

    public void RemoveSelected()
    {
        if (!CanRemove || SelectedVideo is null)
        {
            return;
        }

        var index = Videos.IndexOf(SelectedVideo);
        if (index < 0)
        {
            return;
        }

        Videos.RemoveAt(index);
        if (Videos.Count == 0)
        {
            SelectedVideo = null;
            PreviewImage = null;
            return;
        }

        SelectedVideo = Videos[Math.Clamp(index, 0, Videos.Count - 1)];
    }

    public void ClearAll()
    {
        if (!CanClear) return;
        Videos.Clear();
        SelectedVideo = null;
        PreviewImage = null;
        LastError = string.Empty;
        _completed = 0;
        _total = 0;
        NotifyProgress();
    }

    public void ApplyManualGrid(VideoItem item, ManualGrid? grid, Dictionary<TimeSpan, byte[]>? preview)
    {
        item.ManualGrid = grid;
        item.OutputPath = null;
        item.StatusText = Localizer.Get("View.Status.Ready");
        LastError = string.Empty;
        SelectedVideo = item;
        PreviewImage = null;
        if (preview is not null) item.RememberPreviews(Settings.ResolveThumbnailSize(item.Width, item.Height), preview);
        TriggerPreviewRefresh(immediate: true);
    }

    public void ResetRenderedOutputs(bool resetSelectionToStartupPlaceholder = false)
    {
        foreach (var item in Videos)
        {
            item.OutputPath = null;
            item.StatusText = Localizer.Get("View.Status.Ready");
        }

        if (resetSelectionToStartupPlaceholder && SelectedVideo is not null)
        {
            SelectedVideo = null;
            return;
        }

        TriggerPreviewRefresh();
    }

    private async Task RenderSingleAsync(
        VideoItem item,
        string outputDirectory,
        VideoProcessingService processor,
        AppSettings renderSettings,
        long revision,
        CancellationToken cancellationToken)
    {
        RunOnUi(() => item.StatusText = Localizer.Get("View.Status.Rendering"));
        try
        {
            var output = await VideoExport.ExportAsync(
                item, outputDirectory, processor, renderSettings, cancellationToken).ConfigureAwait(false);
            RunOnUi(() =>
            {
                if (_settingsRevision != revision) return;
                item.OutputPath = output;
                item.StatusText = Localizer.Format("View.Status.Exported", Path.GetFileName(output));
                if (SelectedVideo == item)
                {
                    TriggerPreviewRefresh();
                }
            });
        }
        catch (Exception ex)
        {
            RunOnUi(() =>
            {
                item.StatusText = Localizer.Format("View.Status.Error", ex.Message);
                LastError = Localizer.Format("View.Error.ExportFailed", item.FileName, ex.Message);
            });
        }
        finally
        {
            Interlocked.Increment(ref _completed);
            RunOnUi(NotifyProgress);
        }
    }

    public Task RenderAllToDefaultAsync()
    {
        var directory = DefaultOutputDirectory;
        Directory.CreateDirectory(directory);
        return RenderAllAsync(directory);
    }

    public void SetPlaceholderTheme(bool light)
    {
        if (_lightPlaceholder == light) return;
        _lightPlaceholder = light;
        if (IsWorking)
        {
            _pendingPreviewRefresh = true;
            return;
        }

        TriggerPreviewRefresh();
    }

    private void TriggerPreviewRefresh(bool immediate = false)
    {
        _previewCts?.Cancel();
        _previewCts?.Dispose();
        _previewCts = new CancellationTokenSource();
        var token = _previewCts.Token;
        _ = RefreshPreviewAsync(token, immediate);
    }

    private async Task LoadSettingsAsync()
    {
        try
        {
            _isLoadingSettings = true;
            await Settings.LoadAsync();
        }
        catch
        {
            // Ignore setting load failures.
        }
        finally
        {
            _isLoadingSettings = false;
        }

        TriggerPreviewRefresh();
    }

    private void QueueSettingsSave()
    {
        _settingsSaveCts?.Cancel();
        _settingsSaveCts?.Dispose();
        _settingsSaveCts = new CancellationTokenSource();
        var token = _settingsSaveCts.Token;
        _ = SaveSettingsDebouncedAsync(token);
    }

    private async Task SaveSettingsDebouncedAsync(CancellationToken token)
    {
        try
        {
            await Task.Delay(300, token);
            token.ThrowIfCancellationRequested();
            await Settings.SaveAsync();
        }
        catch (OperationCanceledException)
        {
            // Ignore stale save requests.
        }
        catch
        {
            // Saving settings should never break the app flow.
        }
    }

    private async Task RefreshPreviewAsync(CancellationToken cancellationToken, bool immediate)
    {
        try
        {
            if (IsWorking)
            {
                _pendingPreviewRefresh = true;
                return;
            }

            if (!immediate) await Task.Delay(220, cancellationToken);
            cancellationToken.ThrowIfCancellationRequested();

            var item = SelectedVideo;
            if (item is not null && !string.IsNullOrWhiteSpace(item.OutputPath) && File.Exists(item.OutputPath))
            {
                var image = await LoadExportPreviewAsync(item.OutputPath, item.ManualGrid is not null, cancellationToken);
                cancellationToken.ThrowIfCancellationRequested();
                _placeholderPreviewKey = null;
                PreviewImage = image;
                return;
            }
            if (item?.ManualGrid is { } grid)
            {
                await RenderManualPreviewAsync(item, grid, cancellationToken);
                return;
            }

            var renderSettings = Settings.CreateRenderSnapshot();
            var title = item?.FileName ?? Localizer.Get("View.PreviewFallbackTitle");
            var duration = item?.Duration ?? TimeSpan.Zero;
            var fileSizeBytes = item?.FileSizeBytes ?? 0;
            var width = item?.Width ?? 0;
            var height = item?.Height ?? 0;
            var bitrateBitsPerSecond = item?.BitrateBitsPerSecond ?? 0;
            var videoCodec = item?.VideoCodec ?? string.Empty;
            var audioCodecs = item?.AudioCodecs ?? Array.Empty<string>();
            var previewKey = BuildPlaceholderPreviewKey(
                title,
                duration,
                fileSizeBytes,
                width,
                height,
                bitrateBitsPerSecond,
                videoCodec,
                audioCodecs,
                _lightPlaceholder,
                renderSettings);

            if (string.Equals(previewKey, _placeholderPreviewKey, StringComparison.Ordinal) && PreviewImage is not null)
            {
                return;
            }

            await RenderPlaceholderPreviewAsync(
                title,
                duration,
                fileSizeBytes,
                width,
                height,
                bitrateBitsPerSecond,
                videoCodec,
                audioCodecs,
                renderSettings,
                _lightPlaceholder,
                previewKey,
                cancellationToken);
        }
        catch (OperationCanceledException)
        {
            // Ignore stale preview updates.
        }
        catch (Exception ex)
        {
            if (!cancellationToken.IsCancellationRequested && SelectedVideo?.ManualGrid is not null)
                LastError = Localizer.Format("Manual.PreviewError", SelectedVideo.FileName, ex.Message);
        }
    }

    private async Task RenderManualPreviewAsync(VideoItem item, ManualGrid grid, CancellationToken token)
    {
        var settings = VideoExport.SettingsForGrid(Settings, grid);
        var size = settings.ResolveThumbnailSize(item.Width, item.Height);
        var previews = item.GetPreviews(size);
        var missing = grid.Positions.Except(previews.Keys).ToArray();
        using var buffer = new MemoryStream();
        await Task.Run(async () =>
        {
            token.ThrowIfCancellationRequested();
            if (missing.Length > 0)
            {
                var service = new VideoProcessingService(FfmpegService.ResolveTools());
                var loaded = await service.GenerateManualPreviewsAsync(item.FilePath, missing, size.Width, size.Height, token)
                    .ConfigureAwait(false);
                foreach (var (time, jpeg) in loaded) previews.Add(time, jpeg);
            }
            token.ThrowIfCancellationRequested();
            ContactSheetRenderer.RenderManualPreview(item.Metadata, item.FileName, grid.Positions, previews, settings, buffer);
        }, token);
        token.ThrowIfCancellationRequested();
        if (missing.Length > 0) item.RememberPreviews(size, previews);
        await ShowPreviewAsync(buffer, null, token);
    }

    private async Task ShowPreviewAsync(MemoryStream buffer, string? placeholderKey, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        buffer.Position = 0;
        using var source = buffer.AsRandomAccessStream();
        var image = new BitmapImage();
        await image.SetSourceAsync(source);
        token.ThrowIfCancellationRequested();
        _placeholderPreviewKey = placeholderKey;
        PreviewImage = image;
    }

    private async Task RenderPlaceholderPreviewAsync(
        string title,
        TimeSpan duration,
        long fileSizeBytes,
        int width,
        int height,
        long bitrateBitsPerSecond,
        string videoCodec,
        IReadOnlyList<string> audioCodecs,
        AppSettings renderSettings,
        bool lightPlaceholder,
        string previewKey,
        CancellationToken cancellationToken)
    {
        using var buffer = new MemoryStream();
        await Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            ContactSheetRenderer.RenderPlaceholderPreview(
                title,
                duration,
                fileSizeBytes,
                width,
                height,
                bitrateBitsPerSecond,
                videoCodec,
                audioCodecs,
                renderSettings,
                lightPlaceholder,
                buffer);
        }, cancellationToken);
        await ShowPreviewAsync(buffer, previewKey, cancellationToken);
    }

    private static string BuildPlaceholderPreviewKey(
        string title,
        TimeSpan duration,
        long fileSizeBytes,
        int width,
        int height,
        long bitrateBitsPerSecond,
        string videoCodec,
        IReadOnlyList<string> audioCodecs,
        bool lightPlaceholder,
        AppSettings settings)
    {
        return string.Join('|',
            lightPlaceholder,
            title,
            duration.Ticks.ToString(CultureInfo.InvariantCulture),
            fileSizeBytes.ToString(CultureInfo.InvariantCulture),
            width.ToString(CultureInfo.InvariantCulture),
            height.ToString(CultureInfo.InvariantCulture),
            bitrateBitsPerSecond.ToString(CultureInfo.InvariantCulture),
            videoCodec,
            string.Join(';', audioCodecs),
            settings.ColumnsText,
            settings.RowsText,
            settings.ThumbnailWidthText,
            settings.ThumbnailHeightText,
            settings.SpacingText,
            settings.BackgroundHex,
            settings.MetadataHex,
            settings.FileNameFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.DurationFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.FileSizeFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.ResolutionFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.TimestampFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.BitrateFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.VideoCodecFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.AudioCodecFontSize.ToString("R", CultureInfo.InvariantCulture),
            settings.ShowFileName,
            settings.ShowDuration,
            settings.ShowFileSize,
            settings.ShowResolution,
            settings.ShowTimestamp,
            settings.ShowBitrate,
            settings.ShowVideoCodec,
            settings.ShowAudioCodec);
    }

    private static bool IsSupportedVideo(string path)
    {
        return SupportedExtensions.Contains(Path.GetExtension(path));
    }

    private static bool IsDerivedSettingProperty(string? propertyName)
    {
        return propertyName is nameof(AppSettings.Columns)
            or nameof(AppSettings.Rows)
            or nameof(AppSettings.ThumbnailWidth)
            or nameof(AppSettings.ThumbnailHeight);
    }

    private static bool IsPreviewSettingProperty(string? propertyName)
    {
        return propertyName is not nameof(AppSettings.ExportFormatIndex)
            and not nameof(AppSettings.ExportSeparateThumbnails)
            and not nameof(AppSettings.RenderConcurrency);
    }

    private static bool IsUnsupportedImportError(string? error)
    {
        if (string.IsNullOrWhiteSpace(error))
        {
            return false;
        }

        return error.Contains("Invalid data found when processing input", StringComparison.OrdinalIgnoreCase)
            || error.Contains("could not find codec parameters", StringComparison.OrdinalIgnoreCase)
            || error.Contains("unsupported", StringComparison.OrdinalIgnoreCase);
    }

    private static void AddExtensionCount(IDictionary<string, int> target, string path)
    {
        var ext = Path.GetExtension(path);
        var normalized = string.IsNullOrWhiteSpace(ext)
            ? Localizer.Get("View.Error.NoExtension")
            : ext.TrimStart('.').ToLowerInvariant();

        if (!target.TryAdd(normalized, 1))
        {
            target[normalized]++;
        }
    }

    private static string FormatUnsupportedExtensionSummary(IReadOnlyDictionary<string, int> extensionCounts)
    {
        var ordered = extensionCounts
            .OrderBy(kvp => kvp.Key, StringComparer.CurrentCultureIgnoreCase)
            .Select(kvp => string.Format(
                CultureInfo.CurrentCulture,
                Localizer.Get("View.Error.ExtensionCountItem"),
                kvp.Value,
                kvp.Key));
        return string.Join(", ", ordered);
    }

    private void NotifyProgress()
    {
        OnPropertyChanged(nameof(ProgressPercent));
        OnPropertyChanged(nameof(ProgressText));
    }

    private void NotifyUiStateChanged()
    {
        OnPropertyChanged(nameof(CanAdd));
        OnPropertyChanged(nameof(CanRemove));
        OnPropertyChanged(nameof(CanClear));
        OnPropertyChanged(nameof(CanExport));
    }

    private void NotifySelectedVideoChanged()
    {
        OnPropertyChanged(nameof(SelectedTitle));
        OnPropertyChanged(nameof(SelectedDuration));
        OnPropertyChanged(nameof(SelectedFileSize));
        OnPropertyChanged(nameof(SelectedResolution));
    }

    private void RunOnUi(Action action)
    {
        if (_dispatcherQueue is null)
        {
            action();
            return;
        }

        if (_dispatcherQueue.HasThreadAccess)
        {
            action();
            return;
        }

        _dispatcherQueue.TryEnqueue(() => action());
    }

    private static async Task<BitmapSource> LoadExportPreviewAsync(string path, bool manual, CancellationToken token)
    {
        if (!manual) return new BitmapImage(new Uri(path));
        using var file = File.OpenRead(path);
        using var source = file.AsRandomAccessStream();
        var decoder = await BitmapDecoder.CreateAsync(source);
        token.ThrowIfCancellationRequested();
        // Decode to a bounded buffer so the XAML source itself has the preview dimensions.
        var scale = Math.Min(1d, 1600d / Math.Max(decoder.PixelWidth, decoder.PixelHeight));
        var transform = new BitmapTransform
        {
            ScaledWidth = Math.Max(1u, (uint)Math.Round(decoder.PixelWidth * scale)),
            ScaledHeight = Math.Max(1u, (uint)Math.Round(decoder.PixelHeight * scale))
        };
        var data = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied,
            transform, ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage);
        token.ThrowIfCancellationRequested();
        var image = new WriteableBitmap((int)transform.ScaledWidth, (int)transform.ScaledHeight);
        using var pixels = image.PixelBuffer.AsStream();
        pixels.Write(data.DetachPixelData());
        image.Invalidate();
        return image;
    }

    private sealed record ImportResult(string Path, VideoMetadata? Metadata, string? Error, bool IsUnsupported);
}
