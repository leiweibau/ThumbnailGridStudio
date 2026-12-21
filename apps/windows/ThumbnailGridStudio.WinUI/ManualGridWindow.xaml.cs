using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using ThumbnailGridStudio.WinUI.Helpers;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;
using Windows.Graphics;
using Windows.System;
using static ThumbnailGridStudio.WinUI.Services.Localizer;

namespace ThumbnailGridStudio.WinUI;

public sealed partial class ManualGridWindow : Window
{
    private readonly VideoItem _item;
    private readonly ManualGridDraft _draft;
    private readonly FfmpegTools _tools = FfmpegService.ResolveTools();
    private readonly VideoProcessingService _service;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly (int Width, int Height) _thumbnailSize;
    private bool _syncing;
    private bool _closing;
    private bool _confirming;

    public event Action<ManualGrid?>? Applied;

    public ManualGridWindow(VideoItem item, AppSettings settings)
    {
        _item = item;
        _service = new(_tools);
        _draft = new(settings.Columns, settings.Rows, item.ManualGrid);
        _thumbnailSize = settings.ResolveThumbnailSize(item.Width, item.Height);
        foreach (var (time, jpeg) in item.GetPreviews(_thumbnailSize))
            _previews[time] = new Preview(jpeg, BitmapSource(jpeg));
        InitializeComponent();
        if (IsRightToLeft) Root.FlowDirection = FlowDirection.RightToLeft;
        VideoInfo.FlowDirection = Root.FlowDirection;
        Title = Get("Manual.Title");
        WindowTitleBar.Configure(this, EditorHeader, DragArea);
        if (AppWindowTitleBar.IsCustomizationSupported())
            AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        EditorHeader.Loaded += (_, _) => UpdateHeaderInsets();
        FileTitle.Text = item.FileName;
        var details = new[] { item.MetadataText, item.VideoCodec, string.Join(", ", item.AudioCodecs) };
        Metadata.Text = string.Join("  •  ", details.Where(value => !string.IsNullOrWhiteSpace(value)));
        ColumnsBox.Header = Get("Settings.Columns");
        RowsBox.Header = Get("Settings.Rows");
        ColumnsBox.ItemsSource = Enumerable.Range(1, 10).ToArray();
        RowsBox.ItemsSource = Enumerable.Range(1, 10).ToArray();
        Autofill.Content = Get("Manual.Autofill");
        Reset.Content = Get("Manual.ResetGrid");
        ApplyButton.Content = Get("Manual.Apply");
        CaptureText.Text = Get("Manual.Capture");
        LabelControl(Capture, "Manual.Capture");
        ReturnToAutomatic.Visibility = item.ManualGrid is null ? Visibility.Collapsed : Visibility.Visible;
        LabelControl(ReturnToAutomatic, "Manual.Reset");
        LabelControl(Previous, "Manual.Previous");
        LabelControl(Next, "Manual.Next");
        AutomationProperties.SetName(Timeline, Get("Manual.Seek"));
        SyncSize();
        RebuildCells();
        UpdateControls();
        SizeEditor(initial: true);
        WindowPlacement.Track(this, "manual-grid-window.json");
        AppWindow.Changed += OnWindowChanged;
        AppWindow.Closing += OnWindowClosing;
        Closed += OnClosed;
    }

    private static void LabelControl(Control control, string key)
    {
        var label = Get(key);
        AutomationProperties.SetName(control, label);
        ToolTipService.SetToolTip(control, label);
    }

    private void SizeEditor(bool initial)
    {
        var scale = WindowPlacement.Dpi(this) / 96d;
        var current = AppWindow.ClientSize;
        var width = initial ? (int)(1100 * scale) : Math.Max(current.Width, (int)(1000 * scale));
        var height = initial ? (int)(720 * scale) : Math.Max(current.Height, (int)(650 * scale));
        if (initial || current.Width < width || current.Height < height)
        {
            var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
            var outer = AppWindow.Size;
            width = Math.Min(width, Math.Max(1, area.Width - (outer.Width - current.Width)));
            height = Math.Min(height, Math.Max(1, area.Height - (outer.Height - current.Height)));
        }
        if (current.Width != width || current.Height != height)
            AppWindow.ResizeClient(new SizeInt32(width, height));
    }

    private void OnWindowChanged(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (_closing) return;
        if (args.DidSizeChange && sender.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored })
            SizeEditor(initial: false);
        if (args.DidSizeChange || args.DidPresenterChange || args.DidPositionChange)
            UpdateHeaderInsets();
    }

    private void UpdateHeaderInsets()
    {
        // Caption insets use physical pixels. XAML padding uses logical pixels.
        var scale = EditorHeader.XamlRoot?.RasterizationScale ?? 1d;
        var bar = AppWindow.TitleBar;
        EditorHeader.Padding = new Thickness(bar.LeftInset / scale, 0, bar.RightInset / scale + 16, 0);
    }

    private void SyncSize()
    {
        _syncing = true;
        ColumnsBox.SelectedIndex = _draft.Columns - 1;
        RowsBox.SelectedIndex = _draft.Rows - 1;
        _syncing = false;
    }

    private void OnResize(object sender, SelectionChangedEventArgs args)
    {
        if (_syncing || ColumnsBox.SelectedIndex < 0 || RowsBox.SelectedIndex < 0) return;
        if (!_draft.TryResize(ColumnsBox.SelectedIndex + 1, RowsBox.SelectedIndex + 1))
        {
            SyncSize();
            Notice.Text = Get("Manual.Resize");
            return;
        }
        RebuildCells();
        Refresh();
    }

    private void OnAutofill(object sender, RoutedEventArgs args)
    {
        if (_draft.Autofill(_duration)) Refresh();
    }

    private void SelectSlot(int index)
    {
        _draft.Select(index);
        if (_draft.Positions[index] is { } time) Seek(time);
        Refresh();
    }

    private void ClearSlot(int index)
    {
        if (_draft.Positions[index] is null) return;
        _draft.Clear(index);
        Refresh();
    }

    private void OnEditorKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (_confirming || _closing) return;
        if (ColumnsBox.IsDropDownOpen || RowsBox.IsDropDownOpen) return;
        if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            RequestClose();
            return;
        }
        var focus = FocusManager.GetFocusedElement(Root.XamlRoot);
        if (focus is ComboBox or Slider or TextBox) return;
        if (args.Key == VirtualKey.Delete)
        {
            args.Handled = true;
            ClearSlot(_draft.SelectedIndex);
        }
        else if (args.Key is VirtualKey.Left or VirtualKey.Right)
        {
            args.Handled = true;
            Step(args.Key == VirtualKey.Left ? -1 : 1);
        }
    }

    private void OnApply(object sender, RoutedEventArgs args)
    {
        if (_draft.Build() is { } grid) Commit(grid);
    }

    private void OnReset(object sender, RoutedEventArgs args)
    {
        _draft.ClearAll();
        Refresh();
    }

    private void OnReturnToAutomatic(object sender, RoutedEventArgs args) => Commit(null);

    private void Commit(ManualGrid? grid)
    {
        _closing = true;
        Applied?.Invoke(grid);
        Close();
    }

    private void OnWindowClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_closing || !_draft.IsDirty) return;
        args.Cancel = true;
        DispatcherQueue.TryEnqueue(RequestClose);
    }

    private async void RequestClose()
    {
        if (_closing || _confirming) return;
        if (_draft.IsDirty)
        {
            _confirming = true;
            CancelNavigation();
            Pause();
            UpdateControls();
            var dialog = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                FlowDirection = Root.FlowDirection,
                Title = Get("Manual.Confirm"),
                CloseButtonText = Get("Manual.Keep"),
                PrimaryButtonText = Get("Manual.Discard"),
                DefaultButton = ContentDialogButton.Close
            };
            var result = await dialog.ShowAsync();
            _confirming = false;
            if (result != ContentDialogResult.Primary) return;
        }
        _closing = true;
        Close();
    }

    private void OnClosed(object sender, WindowEventArgs args)
    {
        _closing = true;
        AppWindow.Changed -= OnWindowChanged;
        AppWindow.Closing -= OnWindowClosing;
        _lifetime.Cancel();
        StopPlayer();
        _previewRequests.Cancel();
        _previewRequests.Dispose();
        _previews.Clear();
        _lifetime.Dispose();
    }
}
