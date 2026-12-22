using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using static ePhotoGuide.App;

namespace ePhotoGuide;

/// <summary>Shows a photo or plays a video from the matching moment.</summary>
public sealed class ViewerWindow : Window
{
    private readonly ContentControl _content = new();
    private readonly MediaElement _player = new() { LoadedBehavior = MediaState.Manual, UnloadedBehavior = MediaState.Close };
    private readonly Slider _position = new() { Margin = new Thickness(12, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private bool _isPlaying, _isUpdating;

    public ViewerWindow(MediaCard card)
    {
        (Title, Width, Height) = (card.Item.Title, 960, 720);
        WindowStartupLocation = WindowStartupLocation.CenterOwner;

        var bar = new DockPanel { Margin = new Thickness(12) };
        var show = new Button { Content = L("Показать в Проводнике", "Show in Explorer") };
        show.Click += (_, _) => Process.Start("explorer.exe", $"/select,\"{card.Item.Path}\"");
        DockPanel.SetDock(show, Dock.Right);
        bar.Children.Add(show);
        if (card.Item.IsVideo) AddPlayerControls(bar, card);
        else bar.Children.Add(new TextBlock { Text = card.Item.Title, VerticalAlignment = VerticalAlignment.Center });

        var layout = new DockPanel();
        DockPanel.SetDock(bar, Dock.Bottom);
        layout.Children.Add(bar);
        layout.Children.Add(_content);
        Content = layout;
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        Closed += (_, _) => { _timer.Stop(); _player.Close(); };
        Loaded += async (_, _) => await OpenAsync(card);
    }

    private async Task OpenAsync(MediaCard card)
    {
        try
        {
            if (card.Item.IsCloudOnly || FolderScanner.IsCloudPlaceholder(card.Item.Path))
                ShowMessage(L("Файл хранится только в облаке. Скачайте его в Проводнике, и он откроется здесь.",
                    "This file is only in the cloud. Download it in Explorer to open it here."));
            else if (card.Item.IsVideo)
            {
                _content.Content = _player;
                _player.Source = new Uri(card.Item.Path);
                _player.Play(); // MediaElement opens the file only when told to play
            }
            else
            {
                var (image, _) = await Task.Run(() => WindowsMediaReader.PreviewAsync(card.Item, null, 2400));
                _content.Content = new Image { Source = image };
            }
        }
        catch (Exception e) { ShowMessage(e.Message); }
    }

    private void AddPlayerControls(DockPanel bar, MediaCard card)
    {
        var play = new Button { Content = "⏸", Width = 44 };
        System.Windows.Automation.AutomationProperties.SetName(play, L("Пауза или продолжение", "Pause or play"));
        play.Click += (_, _) =>
        {
            if (_isPlaying) _player.Pause(); else _player.Play();
            _isPlaying = !_isPlaying;
            play.Content = _isPlaying ? "⏸" : "▶";
        };
        bar.Children.Add(play);
        bar.Children.Add(_position);

        _player.MediaOpened += (_, _) =>
        {
            if (_player.NaturalDuration.HasTimeSpan) _position.Maximum = _player.NaturalDuration.TimeSpan.TotalSeconds;
            _player.Position = TimeSpan.FromSeconds(card.Time ?? 0);
            _isPlaying = true;
            _timer.Start();
        };
        _player.MediaFailed += (_, e) => ShowMessage(e.ErrorException.Message);
        _timer.Tick += (_, _) =>
        {
            _isUpdating = true;
            _position.Value = _player.Position.TotalSeconds;
            _isUpdating = false;
        };
        _position.ValueChanged += (_, e) => { if (!_isUpdating) _player.Position = TimeSpan.FromSeconds(e.NewValue); };
    }

    private void ShowMessage(string text) => _content.Content = new TextBlock
    {
        Text = text, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxWidth = 480,
        VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
    };
}
