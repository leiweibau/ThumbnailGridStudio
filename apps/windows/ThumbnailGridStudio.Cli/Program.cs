using System.Drawing.Imaging;
using System.Globalization;
using System.Reflection;
using ThumbnailGridStudio.WinUI.Models;
using ThumbnailGridStudio.WinUI.Services;

namespace ThumbnailGridStudio.Cli;

internal static class Program
{
    private static async Task<int> Main(string[] args)
    {
        Localizer.InitializeCommandLine();
        try
        {
            return await RunAsync(args);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Console.Error.WriteLine(Localizer.Label("error.title", ex.Message));
            return 1;
        }
    }

    private static async Task<int> RunAsync(string[] args)
    {
        CliOptions options;
        try
        {
            options = CliOptions.Parse(args);
        }
        catch (ArgumentException ex)
        {
            Console.Error.WriteLine(ex.Message);
            Console.Error.WriteLine();
            PrintHelp();
            return 2;
        }

        if (options.ShowHelp)
        {
            PrintHelp();
            return 0;
        }

        if (options.InputPaths.Count == 0)
        {
            Console.Error.WriteLine(Localizer.Format("cli.error.required", "--input"));
            PrintHelp();
            return 2;
        }

        var inputs = ExpandInputPaths(options.InputPaths);
        if (inputs.Count == 0)
        {
            Console.Error.WriteLine(Localizer.Get("Cli.NoFiles"));
            return 2;
        }

        var settings = new AppSettings();
        await settings.LoadAsync();
        try
        {
            ApplyOverrides(settings, options.Overrides);
        }
        catch (ArgumentException ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 2;
        }

        var outputDirectory = ResolveOutputDirectory(options.OutputDirectory);
        Directory.CreateDirectory(outputDirectory);

        var tools = FfmpegService.ResolveTools();
        var processor = new VideoProcessingService(tools);

        var successCount = 0;
        var failureCount = 0;
        var completedCount = 0;
        var totalCount = inputs.Count;
        var sync = new object();
        await RollingTaskPool.MapAsync(
            inputs,
            settings.RenderConcurrency,
            async (inputPath, cancellationToken) =>
            {
                var result = await RenderSingleAsync(
                    inputPath,
                    outputDirectory,
                    settings,
                    processor,
                    cancellationToken).ConfigureAwait(false);
                lock (sync)
                {
                    if (result.Succeeded)
                    {
                        successCount++;
                        Console.WriteLine($"[OK] {Path.GetFileName(inputPath)} -> {result.OutputPath}");
                    }
                    else
                    {
                        failureCount++;
                        Console.Error.WriteLine($"[ERR] {Path.GetFileName(inputPath)} -> {result.Error}");
                    }
                }

                var done = Interlocked.Increment(ref completedCount);
                Console.WriteLine(Localizer.Label("Cli.Progress", $"{done}/{totalCount}"));
                return result;
            });

        Console.WriteLine();
        Console.WriteLine(Localizer.Label("Cli.Success", successCount.ToString()) + ", " + Localizer.Label("Cli.Failed", failureCount.ToString()));
        Console.WriteLine(Localizer.Label("Cli.Output", outputDirectory));
        return failureCount == 0 ? 0 : 1;
    }

    private static async Task<RenderResult> RenderSingleAsync(
        string inputPath,
        string outputDirectory,
        AppSettings settings,
        VideoProcessingService processor,
        CancellationToken cancellationToken)
    {
        string? separateThumbnailDirectory = null;
        try
        {
            var metadata = await processor.LoadMetadataAsync(inputPath, cancellationToken).ConfigureAwait(false);
            var thumbSize = settings.ResolveThumbnailSize(metadata.Width, metadata.Height);
            var count = settings.Columns * settings.Rows;
            Func<int, ThumbnailFrame, CancellationToken, Task>? fullResolutionFrameHandler = null;

            if (settings.ExportSeparateThumbnails)
            {
                var folder = OutputPathResolver.GetUniqueDirectoryPath(Path.Combine(
                    outputDirectory,
                    Path.GetFileNameWithoutExtension(inputPath)));
                Directory.CreateDirectory(folder);
                separateThumbnailDirectory = folder;
                fullResolutionFrameHandler = (index, frame, token) =>
                {
                    token.ThrowIfCancellationRequested();
                    ExportSeparateThumbnail(index, frame, folder, settings.ExportFormatIndex);
                    return Task.CompletedTask;
                };
            }

            var thumbnails = (await processor.GenerateThumbnailsAsync(
                inputPath,
                count,
                thumbSize.Width,
                thumbSize.Height,
                metadata.Duration,
                fullResolutionFrameHandler,
                cancellationToken).ConfigureAwait(false)).ToList();

            try
            {
                var outputPath = OutputPathResolver.GetUniqueFilePath(Path.Combine(
                    outputDirectory,
                    $"{Path.GetFileNameWithoutExtension(inputPath)}.{settings.ExportFileExtension}"));

                ContactSheetRenderer.RenderAndSave(metadata, Path.GetFileName(inputPath), thumbnails, settings, outputPath);

                return RenderResult.Success(outputPath);
            }
            finally
            {
                foreach (var frame in thumbnails)
                {
                    frame.Dispose();
                }
            }
        }
        catch (Exception ex)
        {
            if (!string.IsNullOrWhiteSpace(separateThumbnailDirectory))
            {
                try
                {
                    Directory.Delete(separateThumbnailDirectory, recursive: true);
                }
                catch
                {
                    // Keep the original rendering error.
                }
            }

            return RenderResult.Fail(ex.Message);
        }
    }

    private static void ExportSeparateThumbnail(
        int index,
        ThumbnailFrame thumbnail,
        string outputDirectory,
        int exportFormatIndex)
    {
        var format = exportFormatIndex == 1
            ? ImageFormat.Png
            : ImageFormat.Jpeg;
        var extension = exportFormatIndex == 1 ? "png" : "jpg";
        var timestamp = FormatTimestampForFileName(thumbnail.Timestamp);
        var path = Path.Combine(outputDirectory, $"{index + 1:000}_{timestamp}.{extension}");
        thumbnail.Image.Save(path, format);
    }

    private static string FormatTimestampForFileName(TimeSpan timestamp)
    {
        var totalMilliseconds = Math.Max((int)Math.Round(timestamp.TotalMilliseconds), 0);
        var hours = totalMilliseconds / 3_600_000;
        var minutes = (totalMilliseconds % 3_600_000) / 60_000;
        var seconds = (totalMilliseconds % 60_000) / 1000;
        var millis = totalMilliseconds % 1000;
        return string.Create(CultureInfo.InvariantCulture, $"{hours:00}-{minutes:00}-{seconds:00}_{millis:000}");
    }

    private static string ResolveOutputDirectory(string? overrideOutputDirectory)
    {
        if (!string.IsNullOrWhiteSpace(overrideOutputDirectory))
        {
            return Path.GetFullPath(overrideOutputDirectory);
        }

        return Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
            "ThumbnailGridStudio",
            "Exports");
    }

    private static List<string> ExpandInputPaths(IEnumerable<string> rawInputs)
    {
        var files = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var rawInput in rawInputs)
        {
            if (string.IsNullOrWhiteSpace(rawInput))
            {
                continue;
            }

            var path = Path.GetFullPath(rawInput.Trim());
            if (File.Exists(path))
            {
                files.Add(path);
                continue;
            }

            if (Directory.Exists(path))
            {
                try
                {
                    foreach (var file in Directory.EnumerateFiles(path, "*", SearchOption.AllDirectories))
                    {
                        files.Add(file);
                    }
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("[WARN] " + Localizer.Format("View.Error.ImportFailed", path, ex.Message));
                }

                continue;
            }

            Console.Error.WriteLine("[WARN] " + Localizer.Format("cli.error.missing_file", path));
        }

        return files.OrderBy(x => x, StringComparer.OrdinalIgnoreCase).ToList();
    }

    private static void ApplyOverrides(AppSettings settings, IReadOnlyDictionary<string, string> overrides)
    {
        foreach (var (key, value) in overrides)
        {
            switch (key)
            {
                case "columns":
                    settings.ColumnsText = value;
                    break;
                case "rows":
                    settings.RowsText = value;
                    break;
                case "width":
                case "thumb-width":
                    settings.ThumbnailWidthText = NormalizeDimensionValue(value);
                    break;
                case "height":
                case "thumb-height":
                    settings.ThumbnailHeightText = NormalizeDimensionValue(value);
                    break;
                case "spacing":
                    settings.SpacingText = value;
                    break;
                case "format":
                    settings.ExportFormatIndex = ParseFormat(value);
                    break;
                case "background":
                    settings.BackgroundHex = value;
                    break;
                case "metadata-color":
                case "text-color":
                    settings.MetadataHex = value;
                    break;
                case "show-title":
                    settings.ShowFileName = ParseBool(value, key);
                    break;
                case "show-duration":
                    settings.ShowDuration = ParseBool(value, key);
                    break;
                case "show-file-size":
                    settings.ShowFileSize = ParseBool(value, key);
                    break;
                case "show-resolution":
                    settings.ShowResolution = ParseBool(value, key);
                    break;
                case "show-timestamp":
                    settings.ShowTimestamp = ParseBool(value, key);
                    break;
                case "show-bitrate":
                    settings.ShowBitrate = ParseBool(value, key);
                    break;
                case "show-video-codec":
                    settings.ShowVideoCodec = ParseBool(value, key);
                    break;
                case "show-audio-codec":
                    settings.ShowAudioCodec = ParseBool(value, key);
                    break;
                case "title-font":
                    settings.FileNameFontSize = ParseFloat(value, key);
                    break;
                case "duration-font":
                    settings.DurationFontSize = ParseFloat(value, key);
                    break;
                case "file-size-font":
                    settings.FileSizeFontSize = ParseFloat(value, key);
                    break;
                case "resolution-font":
                    settings.ResolutionFontSize = ParseFloat(value, key);
                    break;
                case "timestamp-font":
                    settings.TimestampFontSize = ParseFloat(value, key);
                    break;
                case "bitrate-font":
                    settings.BitrateFontSize = ParseFloat(value, key);
                    break;
                case "video-codec-font":
                    settings.VideoCodecFontSize = ParseFloat(value, key);
                    break;
                case "audio-codec-font":
                    settings.AudioCodecFontSize = ParseFloat(value, key);
                    break;
                case "export-separate":
                    settings.ExportSeparateThumbnails = ParseBool(value, key);
                    break;
                case "concurrency":
                    settings.RenderConcurrency = ParseInt(value, key, 1, 8);
                    break;
                default:
                    throw new ArgumentException(Localizer.Format("cli.error.unknown_option", "--" + key));
            }
        }
    }

    private static int ParseFormat(string value)
    {
        return value.Trim().ToLowerInvariant() switch
        {
            "jpg" => 0,
            "jpeg" => 0,
            "png" => 1,
            _ => throw new ArgumentException(Localizer.Format("cli.error.invalid_value", "--format", value, Localizer.Get("cli.expected.format")))
        };
    }

    private static string NormalizeDimensionValue(string value)
    {
        return value.Trim().Equals("auto", StringComparison.OrdinalIgnoreCase) ? string.Empty : value;
    }

    private static int ParseInt(string value, string optionName, int min, int max)
    {
        if (!int.TryParse(value, out var parsed))
        {
            throw new ArgumentException(Localizer.Format("cli.error.invalid_value", "--" + optionName, value, Localizer.Get("cli.expected.positive_integer")));
        }

        return Math.Clamp(parsed, min, max);
    }

    private static float ParseFloat(string value, string optionName)
    {
        var normalized = value.Replace(',', '.');
        if (!float.TryParse(normalized, NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed))
        {
            throw new ArgumentException(Localizer.Format("cli.error.invalid_value", "--" + optionName, value, Localizer.Get("cli.expected.positive_number")));
        }

        return Math.Clamp(parsed, 8f, 96f);
    }

    private static bool ParseBool(string value, string optionName)
    {
        var normalized = value.Trim().ToLowerInvariant();
        return normalized switch
        {
            "1" => true,
            "0" => false,
            "true" => true,
            "false" => false,
            "yes" => true,
            "no" => false,
            "on" => true,
            "off" => false,
            _ => throw new ArgumentException(Localizer.Format("cli.error.invalid_value", "--" + optionName, value, Localizer.Get("cli.expected.boolean")))
        };
    }

    private static void PrintHelp()
    {
        Console.WriteLine($"ThumbnailGridStudio-cli {GetDisplayVersion()}");
        Console.WriteLine();
        Console.WriteLine($"""
{Localizer.Get("cli.help.usage")}
  ThumbnailGridStudio-cli --input <file-or-dir> [--input <file-or-dir> ...] [options]

{Localizer.Get("cli.help.options")}
  -i, --input <path>            {Localizer.Get("Cli.Input")}
  -o, --output-dir <dir>        {Localizer.Get("Cli.Output")} (%USERPROFILE%\Pictures\ThumbnailGridStudio\Exports)
      --columns <int>              {Localizer.Get("Settings.Columns")}
      --rows <int>                 {Localizer.Get("Settings.Rows")}
      --width <int|auto>           {Localizer.Get("Settings.ThumbWidth")}
      --height <int|auto>          {Localizer.Get("Settings.ThumbHeight")}
      --spacing <int>              {Localizer.Get("Settings.Spacing")}
      --format <jpg|png>           {Localizer.Get("Settings.ExportFormat")}
      --background <HEX>           {Localizer.Get("Settings.BgHex")}
      --metadata-color <HEX>       {Localizer.Get("Settings.TextHex")}
      --show-title <bool>          {Localizer.Get("Settings.ShowTitle")}
      --show-duration <bool>       {Localizer.Get("Settings.ShowDuration")}
      --show-file-size <bool>      {Localizer.Get("Settings.ShowFileSize")}
      --show-resolution <bool>     {Localizer.Get("Settings.ShowResolution")}
      --show-timestamp <bool>      {Localizer.Get("Settings.ShowTimestamp")}
      --show-bitrate <bool>        {Localizer.Get("Settings.ShowBitrate")}
      --show-video-codec <bool>    {Localizer.Get("Settings.ShowVideoCodec")}
      --show-audio-codec <bool>    {Localizer.Get("Settings.ShowAudioCodec")}
      --title-font <px>            {Localizer.Get("Settings.ShowTitle")}
      --duration-font <px>         {Localizer.Get("Settings.ShowDuration")}
      --file-size-font <px>        {Localizer.Get("Settings.ShowFileSize")}
      --resolution-font <px>       {Localizer.Get("Settings.ShowResolution")}
      --timestamp-font <px>        {Localizer.Get("Settings.ShowTimestamp")}
      --bitrate-font <px>          {Localizer.Get("Settings.ShowBitrate")}
      --video-codec-font <px>      {Localizer.Get("Settings.ShowVideoCodec")}
      --audio-codec-font <px>      {Localizer.Get("Settings.ShowAudioCodec")}
      --export-separate <bool>     {Localizer.Get("Settings.ExportSeparate")}
      --concurrency <1-8>          {Localizer.Get("Settings.RenderConcurrency")}
  -h, --help                    {Localizer.Get("cli.help.help")}

{Localizer.Get("Cli.Defaults")}
  %LOCALAPPDATA%\ThumbnailGridStudio\settings.json
  --output, --thumb-width, --thumb-height, --text-color.
""");
    }

    private static string GetDisplayVersion()
    {
        var assembly = typeof(Program).Assembly;
        var informational = assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        if (!string.IsNullOrWhiteSpace(informational))
        {
            var plusIndex = informational.IndexOf('+');
            return plusIndex >= 0 ? informational[..plusIndex] : informational;
        }

        return assembly.GetName().Version?.ToString() ?? "unknown";
    }

    private readonly record struct RenderResult(bool Succeeded, string? OutputPath, string? Error)
    {
        public static RenderResult Success(string outputPath) => new(true, outputPath, null);
        public static RenderResult Fail(string error) => new(false, null, error);
    }

    private sealed class CliOptions
    {
        public bool ShowHelp { get; private set; }
        public List<string> InputPaths { get; } = [];
        public string? OutputDirectory { get; private set; }
        public Dictionary<string, string> Overrides { get; } = new(StringComparer.OrdinalIgnoreCase);

        public static CliOptions Parse(string[] args)
        {
            var options = new CliOptions();
            for (var i = 0; i < args.Length; i++)
            {
                var arg = args[i];
                if (!arg.StartsWith('-'))
                {
                    options.InputPaths.Add(arg);
                    continue;
                }

                switch (arg)
                {
                    case "-h":
                    case "--help":
                        options.ShowHelp = true;
                        break;
                    case "-i":
                    case "--input":
                        options.InputPaths.Add(ReadValue(args, ref i, arg));
                        break;
                    case "-o":
                    case "--output-dir":
                    case "--output":
                        options.OutputDirectory = ReadValue(args, ref i, arg);
                        break;
                    default:
                        if (!arg.StartsWith("--", StringComparison.Ordinal))
                        {
                            throw new ArgumentException(Localizer.Format("cli.error.unknown_option", arg));
                        }

                        var key = arg[2..];
                        var value = ReadValue(args, ref i, arg);
                        options.Overrides[key] = value;
                        break;
                }
            }

            return options;
        }

        private static string ReadValue(string[] args, ref int index, string optionName)
        {
            if (index + 1 >= args.Length)
            {
                throw new ArgumentException(Localizer.Format("cli.error.missing_value", optionName));
            }

            index++;
            return args[index];
        }
    }
}
