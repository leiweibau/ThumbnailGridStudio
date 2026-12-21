using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls.Primitives;
using System.Diagnostics;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;
using Windows.Media.Core;
using Windows.Media.Playback;
using static ThumbnailGridStudio.WinUI.Services.Localizer;

namespace ThumbnailGridStudio.WinUI;

public sealed partial class ManualGridWindow
{
    private MediaPlayer? _player;
    private MediaSource? _source;
    private string? _temporary;
    private CancellationTokenSource? _navigation;
    private CancellationTokenSource? _stillRequest;
    private byte[]? _stillJpeg;
    private TimeSpan _duration;
    private TimeSpan _position;
    private bool _ready;
    private bool _playing;
    private bool _updatingTime;
    private bool _knownVideoEnd;

    private async void OnLoaded(object sender, RoutedEventArgs args)
    {
        Root.Loaded -= OnLoaded;
        Refresh();
        var token = _lifetime.Token;
        try
        {
            _duration = _item.VideoDuration ?? TimeSpan.Zero;
            if (_duration <= TimeSpan.Zero)
                _duration = await _service.GetVideoDurationAsync(_item.FilePath, token);
            if (_closing) return;
            _knownVideoEnd = _duration > TimeSpan.Zero;
            if (_knownVideoEnd) _item.VideoDuration = _duration;
        }
        catch (Exception ex)
        {
            if (_closing) return;
            Notice.Text = Format("View.Status.Error", ex.Message);
        }
        SetDuration(_duration);
        Seek(_draft.Positions[_draft.SelectedIndex] ?? TimeSpan.Zero);
        await OpenPlayerAsync(token);
    }

    private void SetDuration(TimeSpan time)
    {
        _duration = time < TimeSpan.Zero ? TimeSpan.Zero : time;
        Duration.Text = FrameTimestamp.Format(_duration);
        _updatingTime = true;
        Timeline.Maximum = _duration.TotalSeconds;
        _updatingTime = false;
        SetTime(_position);
    }

    private void UpdateControls()
    {
        var movable = _duration > TimeSpan.Zero;
        PlayButton.IsEnabled = _ready && movable;
        LabelControl(PlayButton, _playing ? "Manual.Pause" : "Manual.Play");
        PlayIcon.Glyph = _playing ? "\uE769" : "\uE768";
        Timeline.IsEnabled = movable;
        Next.IsEnabled = Previous.IsEnabled = movable && _navigation is null;
        Capture.IsEnabled = movable && _navigation is null && _draft.CanCapture;
        Autofill.IsEnabled = _knownVideoEnd && _draft.CanAutofill(_duration);
        Reset.IsEnabled = _draft.HasFrames;
        ApplyButton.IsEnabled = _draft.IsComplete;
    }

    private void SetTime(TimeSpan time)
    {
        _position = time;
        _updatingTime = true;
        Timeline.Value = time.TotalSeconds;
        _updatingTime = false;
        Elapsed.Text = FrameTimestamp.Format(time);
    }

    private void OnSeek(object sender, RangeBaseValueChangedEventArgs args)
    {
        if (!_updatingTime && !_closing && _duration > TimeSpan.Zero)
            Seek(TimeSpan.FromSeconds(args.NewValue));
    }

    private void Pause()
    {
        if (!_playing) return;
        _playing = false;
        _player!.Pause();
        var position = _player.PlaybackSession.Position;
        SetTime(position > _duration ? _duration : position);
        UpdateControls();
    }

    private void OnPlay(object sender, RoutedEventArgs args)
    {
        if (_playing)
        {
            Pause();
            Seek(_position);
            return;
        }
        CancelNavigation();
        _stillRequest?.Cancel();
        if (_position >= _duration) SetTime(TimeSpan.Zero);
        _stillJpeg = null;
        Still.Source = null;
        _player!.PlaybackSession.Position = _position;
        _playing = true;
        _player.Play();
        UpdateControls();
    }

    private void OnPositionChanged(MediaPlaybackSession session, object args)
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closing || !_playing || session != _player?.PlaybackSession) return;
            var position = session.Position;
            if (position >= _duration) Seek(_duration);
            else SetTime(position);
        });
    }

    // Always decode the paused view from the original stream. Native seeking
    // and a transcoded fallback can both land on an adjacent frame.
    private async void Seek(TimeSpan time)
    {
        Pause();
        CancelNavigation();
        SetTime(time);
        UpdateControls();
        _stillJpeg = null;
        Still.Source = null;
        if (_ready) _player!.PlaybackSession.Position = time;
        _stillRequest?.Cancel();
        using var request = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _stillRequest = request;
        var token = request.Token;
        try
        {
            await Task.Delay(85, token);
            var jpeg = await _service.GetPlayerPreviewAsync(_item.FilePath, time, _item.Width, _item.Height, token);
            if (token.IsCancellationRequested) return;
            Still.Source = BitmapSource(jpeg);
            _stillJpeg = jpeg;
        }
        catch (Exception ex)
        {
            if (!token.IsCancellationRequested)
            {
                Still.Source = null;
                Notice.Text = Format("View.Status.Error", ex.Message);
            }
        }
        finally
        {
            if (_stillRequest == request) _stillRequest = null;
        }
    }

    private void OnPrevious(object sender, RoutedEventArgs args) => Step(-1);
    private void OnNext(object sender, RoutedEventArgs args) => Step(1);
    private void OnCapture(object sender, RoutedEventArgs args) => Step(0);
    private void CancelNavigation()
    {
        _navigation?.Cancel();
        _navigation = null;
    }

    private async void Step(int direction)
    {
        if (_navigation != null || _duration <= TimeSpan.Zero) return;
        Pause();
        using var request = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _navigation = request;
        UpdateControls();
        var index = _draft.SelectedIndex;
        try
        {
            var frame = await _service.GetFramePositionAsync(_item.FilePath, _position, direction, request.Token);
            if (request.IsCancellationRequested || index != _draft.SelectedIndex) return;
            if (direction == 0 && _draft.CanCapture)
            {
                if (_stillJpeg is not null && !_previews.ContainsKey(frame) && !_pendingPreviews.Contains(frame))
                {
                    var jpeg = VideoProcessingService.CreateTilePreview(_stillJpeg, _thumbnailSize);
                    _previews[frame] = new Preview(jpeg, BitmapSource(jpeg));
                }
                _draft.Capture(frame);
                Refresh();
                if (_stillJpeg is not null)
                {
                    SetTime(frame);
                    return;
                }
            }
            Seek(frame);
        }
        catch (Exception ex)
        {
            if (!request.IsCancellationRequested) Notice.Text = Format("View.Status.Error", ex.Message);
        }
        finally
        {
            if (_navigation == request) _navigation = null;
            if (!_closing) UpdateControls();
        }
    }

    private async Task OpenPlayerAsync(CancellationToken token, int firstAttempt = 0)
    {
        Busy.IsActive = true;
        for (var attempt = firstAttempt; attempt < 3 && !token.IsCancellationRequested; attempt++)
        {
            try
            {
                var path = _item.FilePath;
                if (attempt > 0)
                {
                    path = _temporary = Path.Combine(Path.GetTempPath(), $"tgs-{Guid.NewGuid():N}.mp4");
                    await PreparePreviewAsync(path, attempt == 1, token);
                }
                token.ThrowIfCancellationRequested();
                var opened = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                var player = _player = new MediaPlayer { AutoPlay = false };
                Video.SetMediaPlayer(player);
                player.MediaOpened += (_, _) => opened.TrySetResult(true);
                var nextAttempt = attempt + 1;
                player.MediaFailed += (_, _) =>
                {
                    if (opened.TrySetResult(false)) return;
                    DispatcherQueue.TryEnqueue(async () =>
                    {
                        if (_closing || player != _player || !_ready) return;
                        StopPlayer();
                        Seek(_position);
                        await OpenPlayerAsync(token, nextAttempt);
                    });
                };
                player.MediaEnded += (_, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (!_closing && player == _player && _playing) Seek(_duration);
                });
                player.PlaybackSession.PositionChanged += OnPositionChanged;
                player.Source = _source = MediaSource.CreateFromUri(new Uri(path));
                if (await opened.Task.WaitAsync(TimeSpan.FromSeconds(15), token) &&
                    !token.IsCancellationRequested && player.PlaybackSession.NaturalVideoWidth > 0)
                {
                    // Some containers provide no track duration. Allow manual
                    // seeking but never use a container duration for autofill.
                    if (!_knownVideoEnd) SetDuration(player.PlaybackSession.NaturalDuration);
                    player.PlaybackSession.Position = _position;
                    _ready = true;
                    Busy.IsActive = false;
                    UpdateControls();
                    return;
                }
            }
            catch (Exception) when (token.IsCancellationRequested) { return; }
            catch (Exception ex) { Debug.WriteLine(ex); }
            if (token.IsCancellationRequested) return;
            StopPlayer();
        }
        if (!_closing)
        {
            Busy.IsActive = false;
            Notice.Text = Get("error.unreadable_video");
        }
    }

    private async Task PreparePreviewAsync(string path, bool remux, CancellationToken token)
    {
        var start = new ProcessStartInfo(_tools.FfmpegPath)
        {
            UseShellExecute = false, CreateNoWindow = true,
            ArgumentList = { "-nostdin", "-v", "error", "-i", _item.FilePath, "-map", "0:V:0", "-an" }
        };
        string[] options = remux ? ["-c:v", "copy"] :
            ["-vf", "scale=960:540:force_original_aspect_ratio=decrease:force_divisible_by=2", "-c:v",
             "libx264", "-pix_fmt", "yuv420p", "-preset", "veryfast", "-fps_mode", "vfr"];
        foreach (var option in options) start.ArgumentList.Add(option);
        start.ArgumentList.Add(path);
        using var process = Process.Start(start) ?? throw new InvalidOperationException();
        using var registration = token.Register(() =>
        {
            try { process.Kill(entireProcessTree: true); }
            catch (InvalidOperationException) { }
            catch (System.ComponentModel.Win32Exception) { }
        });
        await process.WaitForExitAsync();
        if (process.ExitCode != 0) throw new InvalidOperationException();
    }

    private void StopPlayer()
    {
        _ready = _playing = false;
        if (_player != null)
        {
            _player.PlaybackSession.PositionChanged -= OnPositionChanged;
            try
            {
                _player.Source = null;
                Video.SetMediaPlayer(null);
            }
            catch (Exception ex) when (ex is ObjectDisposedException or System.Runtime.InteropServices.COMException)
            {
                // Closing the window can already have detached the native view.
                Debug.WriteLine(ex);
            }
            _player.Dispose();
            _player = null;
            _source?.Dispose();
            _source = null;
        }
        if (_temporary is { } path)
        {
            _temporary = null;
            _ = DeleteTemporaryAsync(path);
        }
    }

    private static async Task DeleteTemporaryAsync(string path)
    {
        for (var attempt = 0; attempt < 10; attempt++)
        {
            try { File.Delete(path); return; }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            await Task.Delay(250).ConfigureAwait(false);
        }
    }
}
