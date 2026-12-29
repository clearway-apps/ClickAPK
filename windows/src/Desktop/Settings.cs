using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using Microsoft.Win32;

namespace ClickAPK.Desktop;

[DataContract]
public sealed class Entry
{
    [DataMember] public string Time, Title, Target, Result, Version;
    [DataMember(EmitDefaultValue=false)] public string ResultStage;
    [DataMember] public string[] Sources, Hashes;
}

[DataContract]
public sealed class Settings
{
    [DataMember] public string Language = "system";
    [DataMember] public string AdbPath = "";
    [DataMember] public List<Entry> History = new();
    static readonly string Profile = Program.Installed ? "desktop.json" : "portable.json";
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string PathName = Path.Combine(Local, "ClickAPK", Profile);
    static readonly DataContractJsonSerializer Serializer = new(typeof(Settings));
    static readonly CultureInfo SystemLanguage = CultureInfo.CurrentUICulture;

    internal void ApplyLanguage()
    {
        // Profiles created before language selection have no Language member.
        Language = Localization.Normalize(Language);
        Localization.Apply(Language, SystemLanguage);
    }

    internal void SyncExplorerLanguage()
    {
        // Explorer needs only the selected language, never the desktop history.
        if (!Program.Installed) return;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(@"Software\ClickAPK");
            if ((key.GetValue("Language") as string) != Language)
                key.SetValue("Language", Language, RegistryValueKind.String);
        }
        catch (Exception e) when (e is UnauthorizedAccessException || e is System.Security.SecurityException || e is IOException)
        {
            // A policy can deny registry access. Keep the desktop preference usable.
        }
    }

    public static Settings Load()
    {
        try
        {
            // Read the previous profile only for a first launch. Save always targets ClickAPK.
            var path = File.Exists(PathName) ? PathName : Path.Combine(Local, "ClickAndroid", Profile);
            using var input = File.OpenRead(path);
            var s = (Settings)Serializer.ReadObject(input);
            if (s?.History != null) return s;
        }
        catch (Exception e) when (e is IOException || e is SerializationException || e is UnauthorizedAccessException) { }
        return new Settings();
    }

    public void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(PathName));
        var temp = PathName + ".new";
        using (var output = File.Create(temp)) Serializer.WriteObject(output,this);
        if (File.Exists(PathName)) File.Replace(temp,PathName,null);
        else File.Move(temp,PathName);
    }
}
