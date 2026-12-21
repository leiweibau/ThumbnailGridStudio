using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;
using static ThumbnailGridStudio.WinUI.Services.Localizer;

namespace ThumbnailGridStudio.WinUI;

public sealed partial class ManualGridWindow
{
    private sealed record Cell(Button Tile, Image Image, Button Row, Button Delete, MenuFlyoutItem Clear);
    private readonly List<Cell> _cells = [];
    private sealed record Preview(byte[] Jpeg, BitmapImage Source);
    private readonly Dictionary<TimeSpan, Preview> _previews = [];
    private readonly HashSet<TimeSpan> _pendingPreviews = [];
    private CancellationTokenSource _previewRequests = new();

    private void RebuildCells()
    {
        _cells.Clear();
        Slots.Children.Clear();
        Slots.ColumnDefinitions.Clear();
        Slots.RowDefinitions.Clear();
        SlotRows.Children.Clear();
        for (var c = 0; c < _draft.Columns; c++) Slots.ColumnDefinitions.Add(new ColumnDefinition());
        for (var r = 0; r < _draft.Rows; r++) Slots.RowDefinitions.Add(new RowDefinition());
        for (var i = 0; i < _draft.Positions.Count; i++)
        {
            var index = i;
            var image = new Image { Stretch = Stretch.Uniform, FlowDirection = FlowDirection.LeftToRight };
            var label = new Border
            {
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(180, 0, 0, 0)),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                CornerRadius = new CornerRadius(3),
                Padding = new Thickness(4, 0, 4, 0),
                Child = new TextBlock { Text = $"{index + 1}", FontSize = 12, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) }
            };
            var tile = new Button
            {
                Content = new Grid { Children = { image, label } },
                HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch,
                Padding = new Thickness(0), BorderThickness = new Thickness(2), MinHeight = 0, MinWidth = 0
            };
            Grid.SetRow(tile, index / _draft.Columns);
            Grid.SetColumn(tile, index % _draft.Columns);
            Slots.Children.Add(tile);
            var row = new Button
            {
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
                FontFamily = new FontFamily("Consolas"), FlowDirection = FlowDirection.LeftToRight,
                BorderThickness = new Thickness(2)
            };
            var delete = new Button { Content = new FontIcon { Glyph = "\uE74D", FontSize = 15 } };
            AutomationProperties.SetAutomationId(tile, $"ManualTile{index + 1}");
            AutomationProperties.SetAutomationId(row, $"ManualRow{index + 1}");
            AutomationProperties.SetAutomationId(delete, $"ManualDelete{index + 1}");
            LabelControl(delete, "Manual.Delete");
            var line = new Grid { ColumnSpacing = 4 };
            line.ColumnDefinitions.Add(new ColumnDefinition());
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(delete, 1);
            line.Children.Add(row);
            line.Children.Add(delete);
            SlotRows.Children.Add(line);

            var clear = new MenuFlyoutItem { Text = Get("Manual.Delete") };
            var menu = new MenuFlyout { Items = { clear } };
            row.ContextFlyout = tile.ContextFlyout = menu;
            row.Click += (_, _) => SelectSlot(index);
            tile.Click += (_, _) => SelectSlot(index);
            delete.Click += (_, _) => ClearSlot(index);
            clear.Click += (_, _) => ClearSlot(index);
            _cells.Add(new(tile, image, row, delete, clear));
        }
    }

    private void Refresh()
    {
        Notice.Text = "";
        CancelNavigation();
        var needed = _draft.Positions.OfType<TimeSpan>().ToHashSet();
        foreach (var time in _previews.Keys.Except(needed).ToArray()) _previews.Remove(time);
        if (!_pendingPreviews.IsSubsetOf(needed))
        {
            _previewRequests.Cancel();
            _previewRequests.Dispose();
            _previewRequests = new();
            _pendingPreviews.Clear();
        }
        var missing = needed.Except(_previews.Keys).Except(_pendingPreviews).ToArray();
        if (missing.Length > 0)
        {
            _pendingPreviews.UnionWith(missing);
            _ = LoadPreviewsAsync(missing, _previewRequests.Token);
        }

        for (var i = 0; i < _cells.Count; i++)
        {
            var cell = _cells[i];
            var position = _draft.Positions[i];
            var text = $"{i + 1,3}    {(position.HasValue ? FrameTimestamp.Format(position.Value) : "—")}";
            cell.Row.Content = text;
            AutomationProperties.SetName(cell.Tile, text);
            cell.Clear.IsEnabled = cell.Delete.IsEnabled = position.HasValue;
            cell.Image.Source = position is { } time ? _previews.GetValueOrDefault(time)?.Source : null;
            foreach (var button in new[] { cell.Tile, cell.Row })
            {
                if (i == _draft.SelectedIndex)
                    button.BorderBrush = (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"];
                else button.ClearValue(Control.BorderBrushProperty);
            }
        }
        if (Root.IsLoaded) _cells[_draft.SelectedIndex].Row.StartBringIntoView();
        UpdateControls();
    }

    private async Task LoadPreviewsAsync(TimeSpan[] times, CancellationToken token)
    {
        var queue = DispatcherQueue;
        try
        {
            await _service.GenerateManualPreviewsAsync(_item.FilePath, times, _thumbnailSize.Width,
                _thumbnailSize.Height, token, batch => queue.TryEnqueue(() =>
                {
                    if (token.IsCancellationRequested) return;
                    foreach (var (time, jpeg) in batch)
                    {
                        _pendingPreviews.Remove(time);
                        try
                        {
                            var preview = _previews[time] = new Preview(jpeg, BitmapSource(jpeg));
                            for (var i = 0; i < _cells.Count; i++)
                                if (_draft.Positions[i] == time) _cells[i].Image.Source = preview.Source;
                        }
                        catch (Exception ex) { Notice.Text = Format("View.Status.Error", ex.Message); }
                    }
                }));
        }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested) return;
            _pendingPreviews.ExceptWith(times);
            Notice.Text = Format("View.Status.Error", ex.Message);
        }
    }

    private static BitmapImage BitmapSource(byte[] jpeg)
    {
        using var stream = new MemoryStream(jpeg, writable: false);
        using var input = stream.AsRandomAccessStream();
        var image = new BitmapImage();
        image.SetSource(input);
        return image;
    }

    internal Dictionary<TimeSpan, byte[]> TakePreviewFrames() =>
        _previews.ToDictionary(entry => entry.Key, entry => entry.Value.Jpeg);
}
