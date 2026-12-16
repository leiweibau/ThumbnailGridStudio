using System.Globalization;
using System.Text.Json;

namespace ThumbnailGridStudio.WinUI.Services;

public static class Localizer
{
    private static readonly Dictionary<string, string> English = Load("en")!;
    private static readonly Lazy<Dictionary<string, string>> Active = new(() =>
    {
        var language = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
        return Load(language == "zh" ? "zh-Hans" : language) ?? English;
    });

    public static bool IsRightToLeft => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ar";

    private static Dictionary<string, string>? Load(string language)
    {
        using var stream = typeof(Localizer).Assembly.GetManifestResourceStream($"Localization.{language}.json");
        return stream is null ? null : JsonSerializer.Deserialize<Dictionary<string, string>>(stream);
    }

    public static string Get(string key) => Active.Value.TryGetValue(key, out var value) ? value : English[key];

    public static string Format(string key, params object[] args) =>
        string.Format(CultureInfo.CurrentUICulture, Get(key), args);

    public static string Label(string label, string value) => Format("common.label_value", Get(label), value);

    public static void InitializeCommandLine()
    {
        Console.OutputEncoding = new System.Text.UTF8Encoding(false);
        foreach (var variable in new[] { "LC_ALL", "LC_MESSAGES", "LANG" })
        {
            var locale = Environment.GetEnvironmentVariable(variable);
            if (string.IsNullOrWhiteSpace(locale)) continue;
            var name = locale.Trim().Split('.', '@')[0].Replace('_', '-');
            try
            {
                CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(name is "C" or "POSIX" ? "en" : name);
            }
            catch (CultureNotFoundException)
            {
                CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("en");
            }
            break;
        }
    }
}
