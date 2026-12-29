using System.Globalization;

namespace ClickAPK;

// Source-linked into each assembly so the UI, background work and standalone
// package reader share the same language rules without an extra runtime DLL.
internal static class Localization
{
    internal static string Normalize(string value) => value switch
    {
        "zh-Hans" or "en" => value,
        _ => "system"
    };

    internal static CultureInfo Resolve(string choice, CultureInfo system)
    {
        bool chinese = Normalize(choice) switch
        {
            "zh-Hans" => true,
            "en" => false,
            _ => system.TwoLetterISOLanguageName == "zh"
        };
        return CultureInfo.GetCultureInfo(chinese ? "zh-CN" : "en-US");
    }

    internal static void Apply(string choice, CultureInfo system)
    {
        var language = Resolve(choice, system);
        CultureInfo.DefaultThreadCurrentUICulture = language;
        CultureInfo.CurrentUICulture = language;
    }

    // Async continuations created before a switch can retain the old thread culture.
    internal static bool IsChinese =>
        (CultureInfo.DefaultThreadCurrentUICulture ?? CultureInfo.CurrentUICulture).TwoLetterISOLanguageName == "zh";

    internal static string T(string zh, string en) => IsChinese ? zh : en;
}
