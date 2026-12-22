using System.IO;
using System.Text.Json;

namespace ePhotoGuide;

/// <summary>Chosen folders, kept in %LocalAppData%\ePhotoGuide next to the index.</summary>
public sealed class Settings
{
    public static string Directory { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ePhotoGuide");

    private static string FilePath => Path.Combine(Directory, "settings.json");

    /// <summary>The name includes the model: vectors of different models cannot be compared.</summary>
    public static string IndexFile => Path.Combine(Directory, "folders-siglip2-b16-256-onnx.sqlite");

    public List<string> Folders { get; set; } = [];

    /// <summary>Where iCloud for Windows puts photos by default, if the user has it.</summary>
    public static string? ICloudPhotosFolder
    {
        get
        {
            var pictures = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "iCloud Photos");
            return new[] { Path.Combine(pictures, "Photos"), pictures }.FirstOrDefault(System.IO.Directory.Exists);
        }
    }

    public static Settings Load()
    {
        try { return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new(); }
        catch (Exception e) when (e is IOException or JsonException) { return new(); }
    }

    public void Save()
    {
        System.IO.Directory.CreateDirectory(Directory);
        File.WriteAllText(FilePath, JsonSerializer.Serialize(this));
    }
}
