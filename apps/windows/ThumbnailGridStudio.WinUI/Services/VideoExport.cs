using System.Globalization;
using ThumbnailGridStudio.WinUI.Models;

namespace ThumbnailGridStudio.WinUI.Services;

internal static class VideoExport
{
    internal static AppSettings SettingsForGrid(AppSettings settings, ManualGrid grid)
    {
        var copy = settings.CreateRenderSnapshot();
        copy.ColumnsText = grid.Columns.ToString(CultureInfo.InvariantCulture);
        copy.RowsText = grid.Rows.ToString(CultureInfo.InvariantCulture);
        return copy;
    }

    public static async Task<string> ExportAsync(
        VideoItem item, string outputDirectory, VideoProcessingService processor,
        AppSettings settings, CancellationToken token)
    {
        var grid = item.ManualGrid;
        var render = grid is null ? settings : SettingsForGrid(settings, grid);
        var size = render.ResolveThumbnailSize(item.Width, item.Height);
        var stem = Path.GetFileNameWithoutExtension(item.FileName);
        var target = Path.Combine(outputDirectory, $"{stem}.{render.ExportFileExtension}");
        // Stage each job separately. Two inputs can have the same base name.
        var stage = Path.Combine(outputDirectory, $".tgs-{Guid.NewGuid():N}");
        var sheet = Path.Combine(stage, $"sheet.{render.ExportFileExtension}");
        var framesPath = Path.Combine(stage, "frames");
        IReadOnlyList<ThumbnailFrame>? thumbnails = null;
        Directory.CreateDirectory(stage);
        try
        {
            Func<int, ThumbnailFrame, CancellationToken, Task>? save = null;
            if (render.ExportSeparateThumbnails)
            {
                Directory.CreateDirectory(framesPath);
                save = (index, frame, cancellation) =>
                {
                    cancellation.ThrowIfCancellationRequested();
                    ExportSeparateThumbnail(index, frame, framesPath, render);
                    return Task.CompletedTask;
                };
            }

            thumbnails = grid is null
                ? await processor.GenerateThumbnailsAsync(item.FilePath, render.Columns * render.Rows,
                    size.Width, size.Height, item.Duration, save, token).ConfigureAwait(false)
                : await processor.GenerateManualThumbnailsAsync(item.FilePath, grid.Positions,
                    size.Width, size.Height, token, save).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if (grid is not null && thumbnails.Count != grid.Columns * grid.Rows)
                throw new InvalidOperationException(Localizer.Get("error.no_thumbnails"));

            ContactSheetRenderer.RenderAndSave(item.Metadata, item.FileName, thumbnails, render, sheet);
            token.ThrowIfCancellationRequested();
            lock (PublishLock)
            {
                var output = OutputPathResolver.GetUniqueFilePath(target);
                File.Move(sheet, output);
                try
                {
                    if (render.ExportSeparateThumbnails)
                    {
                        var folder = OutputPathResolver.GetUniqueDirectoryPath(Path.Combine(outputDirectory, stem));
                        Directory.Move(framesPath, folder);
                    }
                    return output;
                }
                catch
                {
                    File.Delete(output);
                    throw;
                }
            }
        }
        finally
        {
            if (thumbnails is not null)
                foreach (var frame in thumbnails) frame.Dispose();
            try { Directory.Delete(stage, recursive: true); }
            catch (IOException) { /* Do not hide the original export failure. */ }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static readonly object PublishLock = new();

    private static void ExportSeparateThumbnail(
        int index,
        ThumbnailFrame thumbnail,
        string outputDirectory,
        AppSettings renderSettings)
    {
        var timestamp = FrameTimestamp.Format(thumbnail.Timestamp, fileName: true);
        var name = $"{index + 1:000}_{timestamp}.{renderSettings.ExportFileExtension}";
        var path = Path.Combine(outputDirectory, name);
        var format = renderSettings.ExportFormatIndex == 1
            ? System.Drawing.Imaging.ImageFormat.Png
            : System.Drawing.Imaging.ImageFormat.Jpeg;
        thumbnail.Image.Save(path, format);
    }
}
