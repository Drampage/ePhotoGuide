using System.IO.Enumeration;

namespace ePhotoGuide;

/// <summary>Finds photos and videos in the folders the user picked, including subfolders.</summary>
public static class FolderScanner
{
    private static readonly HashSet<string> PhotoExtensions = new(StringComparer.OrdinalIgnoreCase)
        { ".jpg", ".jpeg", ".png", ".heic", ".heif", ".webp", ".avif", ".bmp", ".gif", ".tif", ".tiff", ".dng" };
    private static readonly HashSet<string> VideoExtensions = new(StringComparer.OrdinalIgnoreCase)
        { ".mp4", ".mov", ".m4v", ".avi", ".wmv", ".mkv" };

    // Cloud Files attributes that FileAttributes does not name. iCloud, OneDrive and others set them
    // on files whose content is still online: opening such a file would start a download.
    private const FileAttributes RecallOnOpen = (FileAttributes)0x00040000;
    private const FileAttributes RecallOnDataAccess = (FileAttributes)0x00400000;

    public static bool IsCloudPlaceholder(FileAttributes attributes) =>
        (attributes & (FileAttributes.Offline | RecallOnOpen | RecallOnDataAccess)) != 0;

    /// <summary>Checked again right before reading: a file can go back to the cloud after the scan.</summary>
    public static bool IsCloudPlaceholder(string path) => IsCloudPlaceholder(File.GetAttributes(path));

    /// <summary>Newest first. Throws when a folder is missing, so that an unplugged disk does not empty the index.</summary>
    public static List<MediaItem> Scan(IEnumerable<string> folders, CancellationToken cancel = default)
    {
        var items = new Dictionary<string, MediaItem>(); // the picked folders may contain one another
        var options = new EnumerationOptions
        {
            RecurseSubdirectories = true,
            IgnoreInaccessible = true,
            AttributesToSkip = FileAttributes.Hidden | FileAttributes.System,
        };
        foreach (var folder in folders.Select(Path.GetFullPath))
        {
            if (!Directory.Exists(folder)) throw new DirectoryNotFoundException(folder);
            // Attributes come from the directory listing, no file is opened here.
            var files = new FileSystemEnumerable<MediaItem>(folder, (ref FileSystemEntry entry) =>
                new MediaItem(entry.ToFullPath(), IsVideo(entry.FileName),
                    entry.LastWriteTimeUtc.ToUnixTimeMilliseconds() / 1000.0, IsCloudPlaceholder(entry.Attributes)), options)
            {
                ShouldIncludePredicate = (ref FileSystemEntry entry) => !entry.IsDirectory && IsMedia(entry.FileName),
                // Links and junctions can loop. Cloud folders are reparse points too, but have no link target.
                ShouldRecursePredicate = (ref FileSystemEntry entry) =>
                    (entry.Attributes & FileAttributes.ReparsePoint) == 0 || entry.ToFileSystemInfo().LinkTarget is null,
            };
            foreach (var item in files)
            {
                cancel.ThrowIfCancellationRequested();
                items[item.Path] = item;
            }
        }
        return items.Values.OrderByDescending(i => i.Modified).ThenBy(i => i.Path, StringComparer.Ordinal).ToList();
    }

    private static bool IsVideo(ReadOnlySpan<char> name) => VideoExtensions.Contains(Path.GetExtension(name).ToString());

    private static bool IsMedia(ReadOnlySpan<char> name)
    {
        var extension = Path.GetExtension(name).ToString();
        return PhotoExtensions.Contains(extension) || VideoExtensions.Contains(extension);
    }
}
