using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;

namespace ThumbnailGridStudio.WinUI.Helpers;

internal static class WindowTitleBar
{
    // A window can provide a single drag area or define its own non-client regions.
    internal static void Configure(Window window, FrameworkElement header, UIElement? dragArea)
    {
        window.ExtendsContentIntoTitleBar = true;
        window.SetTitleBar(dragArea);
        if (!AppWindowTitleBar.IsCustomizationSupported()) return;

        var titleBar = window.AppWindow.TitleBar;
        titleBar.ExtendsContentIntoTitleBar = true;
        titleBar.IconShowOptions = IconShowOptions.HideIconAndSystemMenu;
        titleBar.ButtonBackgroundColor = Colors.Transparent;
        titleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
        // Native caption buttons are outside the XAML theme resource tree.
        void UpdateCaptionColors()
        {
            var foreground = header.ActualTheme == ElementTheme.Dark ? Colors.White : Colors.Black;
            titleBar.ButtonForegroundColor = foreground;
            titleBar.ButtonHoverForegroundColor = foreground;
            titleBar.ButtonPressedForegroundColor = foreground;
            titleBar.ButtonInactiveForegroundColor = Windows.UI.Color.FromArgb(153, foreground.R, foreground.G, foreground.B);
        }

        header.ActualThemeChanged += (_, _) => UpdateCaptionColors();
        UpdateCaptionColors();
    }
}
