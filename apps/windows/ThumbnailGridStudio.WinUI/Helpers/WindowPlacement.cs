using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using ThumbnailGridStudio.WinUI.Models;
using Windows.Graphics;
using WinRT.Interop;

namespace ThumbnailGridStudio.WinUI.Helpers;

internal static class WindowPlacement
{
    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    internal static int Dpi(Window window)
    {
        var dpi = GetDpiForWindow(WindowNative.GetWindowHandle(window));
        return dpi == 0 ? 96 : (int)dpi;
    }

    internal static RectInt32 WorkArea(DisplayArea display)
    {
        // WorkArea is monitor-relative. AppWindow uses desktop coordinates.
        var area = display.WorkArea;
        area.X += display.OuterBounds.X;
        area.Y += display.OuterBounds.Y;
        return area;
    }

    internal static void Track(Window window, string fileName)
    {
        var app = window.AppWindow;
        var path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "ThumbnailGridStudio", fileName);
        var saved = Load(path);
        if (saved is not null)
        {
            var rect = new RectInt32(saved.X, saved.Y, saved.Width, saved.Height);
            var display = DisplayArea.GetFromRect(rect, DisplayAreaFallback.Nearest);
            var area = WorkArea(display);
            // Move the hidden window to its destination before querying its DPI.
            if (display.DisplayId.Value != DisplayArea.GetFromWindowId(app.Id, DisplayAreaFallback.Nearest).DisplayId.Value)
                app.Move(new PointInt32(area.X, area.Y));
            app.MoveAndResize(saved.Fit(area, Dpi(window)));
        }

        WindowBounds CurrentBounds() => new(app.Position.X, app.Position.Y,
            app.Size.Width, app.Size.Height, Dpi(window), false);

        var last = CurrentBounds();
        void TrackChange(AppWindow sender, AppWindowChangedEventArgs args)
        {
            if (!args.DidPositionChange && !args.DidSizeChange && !args.DidPresenterChange) return;
            if (sender.Presenter is not OverlappedPresenter presenter) return;
            // Keep the normal rectangle when maximized. Minimize must not
            // overwrite either the previous state or the normal rectangle.
            if (presenter.State == OverlappedPresenterState.Maximized)
                last = last with { Maximized = true };
            else if (presenter.State == OverlappedPresenterState.Restored)
                last = CurrentBounds();
        }

        app.Changed += TrackChange;
        window.Closed += (_, _) =>
        {
            app.Changed -= TrackChange;
            if (last.IsValid) Save(path, last);
        };
        if (saved?.Maximized == true && app.Presenter is OverlappedPresenter presenter)
            presenter.Maximize();
    }

    private static WindowBounds? Load(string path)
    {
        try
        {
            if (File.Exists(path) && JsonSerializer.Deserialize<WindowBounds>(File.ReadAllText(path)) is { IsValid: true } bounds)
                return bounds;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            Debug.WriteLine(ex);
        }
        return null;
    }

    private static void Save(string path, WindowBounds bounds)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, JsonSerializer.Serialize(bounds));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Debug.WriteLine(ex);
        }
    }
}
