using Windows.Graphics;

namespace ThumbnailGridStudio.WinUI.Models;

internal sealed record WindowBounds(int X, int Y, int Width, int Height, int Dpi, bool Maximized)
{
    internal bool IsValid => Width is > 0 and <= 100_000 && Height is > 0 and <= 100_000
        && X is >= -100_000 and <= 100_000 && Y is >= -100_000 and <= 100_000 && Dpi is >= 48 and <= 960;

    internal RectInt32 Fit(RectInt32 workArea, int currentDpi)
    {
        var scale = (double)currentDpi / Dpi;
        var width = Math.Clamp((int)Math.Round(Width * scale), 1, workArea.Width);
        var height = Math.Clamp((int)Math.Round(Height * scale), 1, workArea.Height);
        return new RectInt32(
            Math.Clamp(X, workArea.X, workArea.X + workArea.Width - width),
            Math.Clamp(Y, workArea.Y, workArea.Y + workArea.Height - height),
            width, height);
    }
}
