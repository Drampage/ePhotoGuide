using System.ComponentModel;
using System.Windows;
using System.Windows.Media;
using static ePhotoGuide.App;

namespace ePhotoGuide;

/// <summary>One tile in the grid.</summary>
public sealed class MediaCard(MediaItem item, SearchHit? hit, int? position) : INotifyPropertyChanged
{
    public MediaItem Item => item;
    public double? Time => hit?.Time;
    public string Title => position is null ? item.Title : $"{position}. {item.Title}";
    public ImageSource? Image { get; private set; }
    public string Duration { get; private set; } = "";
    public string Badge => item.IsCloudOnly ? L("Только в облаке", "Only in the cloud") : Time is { } time ? "▶ " + Clock(time) : "";
    public Visibility BadgeVisibility => Badge == "" ? Visibility.Collapsed : Visibility.Visible;
    public Visibility DurationVisibility => Duration == "" ? Visibility.Collapsed : Visibility.Visible;

    public bool IsLoadStarted { get; private set; }

    public event PropertyChangedEventHandler? PropertyChanged;

    public async Task LoadAsync()
    {
        IsLoadStarted = true;
        try
        {
            // Never open a placeholder: that would download it.
            if (item.IsCloudOnly || FolderScanner.IsCloudPlaceholder(item.Path)) return;
            var (image, duration) = await Task.Run(() => WindowsMediaReader.PreviewAsync(item, Time, 400));
            Image = image;
            if (duration is { } seconds) Duration = Clock(seconds);
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(null));
        }
        catch (Exception) { } // no preview: the tile stays grey, the file is counted as unreadable by the indexer
    }

    public static string Clock(double seconds)
    {
        var time = TimeSpan.FromSeconds(Math.Floor(seconds));
        return time.TotalHours >= 1 ? time.ToString(@"h\:mm\:ss") : time.ToString(@"m\:ss");
    }
}
