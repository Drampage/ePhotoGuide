using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using static ePhotoGuide.App;

namespace ePhotoGuide;

public partial class MainWindow : Window
{
    /// <summary>WPF has no virtualizing tile panel, so the grid shows a limited number of tiles.</summary>
    private const int MaxCards = 200;

    private readonly Settings _settings;
    private readonly DispatcherTimer _typing = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private readonly WindowsMediaReader _reader = new();
    private VectorIndex? _index;
    private List<MediaItem> _items = [];
    private Dictionary<string, MediaItem> _itemsByPath = [];
    private CancellationTokenSource? _cancel;
    private Task _work = Task.CompletedTask;
    private IndexProgress? _progress;
    private string? _message;
    private int _searchVersion;

    public MainWindow(Settings settings, bool demo = false)
    {
        InitializeComponent();
        _settings = settings;

        FoldersMode.Content = L("Папки", "Folders");
        DemoMode.Content = L("Демо", "Demo");
        FilterAll.Content = L("Всё", "All");
        FilterPhotos.Content = L("Фото", "Photos");
        FilterVideos.Content = L("Видео", "Videos");
        RefreshButton.Content = L("Обновить", "Refresh");
        ClearButton.Content = L("Очистить индекс…", "Clear index…");
        ChooseButton.Content = L("Выбрать папку…", "Choose a folder…");
        ICloudButton.Content = L("Добавить «Фото iCloud»", "Add iCloud Photos");
        EmptyTitle.Text = L("Где искать?", "Where should we search?");
        Query.ToolTip = L("Например: кожаная куртка", "For example: leather jacket");
        System.Windows.Automation.AutomationProperties.SetName(Query, L("Поиск", "Search"));

        (demo ? DemoMode : FoldersMode).IsChecked = true;
        FoldersMode.Checked += async (_, _) => await ReloadAsync();
        DemoMode.Checked += async (_, _) => await ReloadAsync();
        foreach (var filter in new[] { FilterAll, FilterPhotos, FilterVideos }) filter.Checked += async (_, _) => await ShowAsync();
        Query.TextChanged += (_, _) => { _typing.Stop(); _typing.Start(); };
        _typing.Tick += async (_, _) => { _typing.Stop(); await ShowAsync(); };
        ChooseButton.Click += async (_, _) => await ChooseFoldersAsync();
        ICloudButton.Click += async (_, _) => await AddFoldersAsync([Settings.ICloudPhotosFolder!]);
        RefreshButton.Click += async (_, _) => await ReloadAsync();
        StopButton.Click += async (_, _) => await StopOrResumeAsync();
        ClearButton.Click += async (_, _) => await ClearAsync();
        Results.MouseDoubleClick += (_, _) => OpenSelected();
        Results.KeyDown += (_, e) => { if (e.Key == Key.Enter) OpenSelected(); };
        Loaded += async (_, _) => await ReloadAsync();
        Closed += (_, _) => _cancel?.Cancel();
    }

    private bool IsDemo => DemoMode.IsChecked == true;

    private MediaFilter Filter => FilterPhotos.IsChecked == true ? MediaFilter.Photos
        : FilterVideos.IsChecked == true ? MediaFilter.Videos : MediaFilter.All;

    /// <summary>Waits until indexing ends and the results for the current query are shown.</summary>
    internal async Task SettleAsync()
    {
        await Dispatcher.InvokeAsync(() => { }, DispatcherPriority.ContextIdle); // the Loaded event starts the work
        await _work;
        _typing.Stop();
        await ShowAsync();
    }

    /// <summary>Reads the folders again and processes what is new.</summary>
    private async Task ReloadAsync(bool resume = false)
    {
        await CancelWorkAsync();
        ShowFolders();
        var folders = IsDemo ? [DemoDirectory] : _settings.Folders.ToList();
        var file = IsDemo ? null : Settings.IndexFile;
        var cancel = _cancel = new CancellationTokenSource();
        _work = RunAsync(folders, file, resume, cancel.Token);
        await _work;
    }

    private async Task RunAsync(List<string> folders, string? indexFile, bool resume, CancellationToken cancel)
    {
        _index?.Dispose();
        _index = null;
        _progress = null;
        _message = L("Читаю список файлов…", "Reading the list of files…");
        SetItems([]);
        UpdateStatus();
        try
        {
            SetItems(await Task.Run(() => FolderScanner.Scan(folders, cancel), cancel));
            _message = L("Загружаю модель…", "Loading the model…");
            await ShowAsync();
            var index = _index = await Task.Run(() => new VectorIndex(indexFile), cancel);
            var encoder = await App.Encoder.Value;
            _message = null;
            if (resume) index.IsPaused = false;
            await ShowAsync();
            if (index.IsPaused)
            {
                await Task.Run(() => index.Sync(_items), cancel);
                return;
            }
            var last = DateTime.MinValue;
            var progress = new Progress<IndexProgress>(async p =>
            {
                if (cancel.IsCancellationRequested) return;
                _progress = p;
                // At most twice a second, otherwise a large library freezes the window.
                if (p.Done < p.Total && DateTime.UtcNow - last < TimeSpan.FromMilliseconds(500)) return;
                last = DateTime.UtcNow;
                UpdateStatus();
                if (Query.Text.Trim() != "") await ShowAsync();
            });
            await Task.Run(() => Indexer.RunAsync(_items, index, encoder, _reader, progress, cancel), cancel);
        }
        catch (OperationCanceledException) { }
        catch (DirectoryNotFoundException e)
        {
            _message = L($"Папка недоступна: {e.Message}. Подключите диск или уберите её из списка.",
                $"Folder is unavailable: {e.Message}. Connect the disk or remove it from the list.");
        }
        catch (Exception e)
        {
            _message = L("Ошибка: ", "Error: ") + e.Message;
        }
        finally
        {
            if (_progress is { } p) _progress = p with { Done = p.Total };
            UpdateStatus();
        }
    }

    private async Task CancelWorkAsync()
    {
        // A loop: while we waited, another click could have started new work.
        while (!_work.IsCompleted)
        {
            _cancel?.Cancel();
            await _work;
        }
    }

    private async Task StopOrResumeAsync()
    {
        if (_index is { IsPaused: true }) { await ReloadAsync(resume: true); return; }
        await CancelWorkAsync();
        if (_index is { } index) index.IsPaused = true;
        _progress = null;
        UpdateStatus();
    }

    private async Task ClearAsync()
    {
        var answer = MessageBox.Show(this,
            L("Очистить индекс? Фото и видео останутся на месте, но для поиска их придётся обработать заново.",
                "Clear the index? Your photos and videos stay untouched, but have to be processed again before you can search."),
            "ePhotoGuide", MessageBoxButton.OKCancel, MessageBoxImage.Question);
        if (answer != MessageBoxResult.OK) return;
        await CancelWorkAsync();
        if (_index is { } index)
        {
            await Task.Run(index.Clear);
            index.IsPaused = true;
        }
        _progress = null;
        await ShowAsync();
    }

    private async Task ChooseFoldersAsync()
    {
        var dialog = new OpenFolderDialog { Multiselect = true };
        if (dialog.ShowDialog(this) == true) await AddFoldersAsync(dialog.FolderNames);
    }

    private async Task AddFoldersAsync(IEnumerable<string> folders)
    {
        _settings.Folders = _settings.Folders.Union(folders, StringComparer.OrdinalIgnoreCase).ToList();
        _settings.Save();
        await ReloadAsync(resume: true);
    }

    private async Task RemoveFolderAsync(string folder)
    {
        _settings.Folders.Remove(folder);
        _settings.Save();
        await ReloadAsync();
    }

    private void ShowFolders()
    {
        FolderBar.Children.Clear();
        if (IsDemo) return;
        foreach (var folder in _settings.Folders)
        {
            var remove = new Button
            {
                Content = Path.GetFileName(Path.TrimEndingDirectorySeparator(folder)) + "  ✕",
                ToolTip = L("Убрать: ", "Remove: ") + folder,
                Margin = new Thickness(0, 0, 8, 0),
            };
            remove.Click += async (_, _) => await RemoveFolderAsync(folder);
            FolderBar.Children.Add(remove);
        }
        if (_settings.Folders.Count == 0) return;
        var add = new Button { Content = L("Добавить папку…", "Add a folder…") };
        add.Click += async (_, _) => await ChooseFoldersAsync();
        FolderBar.Children.Add(add);
    }

    private void SetItems(List<MediaItem> items)
    {
        _items = items;
        _itemsByPath = items.ToDictionary(i => i.Path);
    }

    private async Task ShowAsync()
    {
        var version = ++_searchVersion;
        var (query, filter, index) = (Query.Text.Trim(), Filter, _index);
        List<MediaCard> cards;
        if (query != "" && index is not null)
        {
            var encoder = await App.Encoder.Value;
            List<SearchHit> hits;
            try { hits = await Task.Run(() => index.Search(encoder.EmbedText(query), filter, MaxCards)); }
            catch (ObjectDisposedException) { return; }
            if (version != _searchVersion) return; // the query changed meanwhile
            cards = hits.Where(h => _itemsByPath.ContainsKey(h.Path))
                .Select((h, i) => new MediaCard(_itemsByPath[h.Path], h, i + 1)).ToList();
        }
        else
        {
            cards = _items.Where(i => filter == MediaFilter.All || i.IsVideo == (filter == MediaFilter.Videos))
                .Take(MaxCards).Select(i => new MediaCard(i, null, null)).ToList();
        }
        UpdateStatus();
        // While indexing goes on the same results come again: keep the tiles that did not change.
        var shown = (Results.ItemsSource as List<MediaCard> ?? []).ToDictionary(c => (c.Item, c.Time, c.Title));
        cards = cards.Select(c => shown.GetValueOrDefault((c.Item, c.Time, c.Title), c)).ToList();
        Results.ItemsSource = cards;
        foreach (var card in cards.Where(c => !c.IsLoadStarted))
        {
            if (version != _searchVersion) return;
            await card.LoadAsync();
        }
    }

    private void UpdateStatus()
    {
        var working = _progress is { } p && p.Done < p.Total;
        var paused = _index is { IsPaused: true };
        Progress.Visibility = working ? Visibility.Visible : Visibility.Collapsed;
        StopButton.Visibility = working || paused ? Visibility.Visible : Visibility.Collapsed;
        StopButton.Content = paused ? L("Продолжить", "Resume") : L("Остановить", "Stop");
        if (working) (Progress.Maximum, Progress.Value) = (_progress!.Total, _progress.Done);

        var parts = new List<string>();
        if (_message is not null) parts.Add(_message);
        if (working) parts.Add(L($"Обработано {_progress!.Done} из {_progress.Total}", $"Processed {_progress!.Done} of {_progress.Total}"));
        else if (paused) parts.Add(L("Индексация остановлена", "Indexing is stopped"));
        if (_index is not null) parts.Add(L($"Доступно для поиска: {_index.Count} из {_items.Count}", $"Searchable: {_index.Count} of {_items.Count}"));
        var cloud = _items.Count(i => i.IsCloudOnly);
        if (cloud > 0) parts.Add(L($"Только в облаке: {cloud}", $"Only in the cloud: {cloud}"));
        if (_progress is { Failed: > 0 }) parts.Add(L($"Не прочитано: {_progress.Failed}", $"Unreadable: {_progress.Failed}"));
        Status.Text = string.Join("   ", parts);
        Status.ToolTip = Status.Text;

        var noFolders = !IsDemo && _settings.Folders.Count == 0;
        EmptyState.Visibility = noFolders ? Visibility.Visible : Visibility.Collapsed;
        EmptyText.Text = L("Выберите папку с фото и видео. Приложение читает только выбранные папки и всё обрабатывает на этом компьютере.",
            "Choose a folder with photos and videos. The app reads only the folders you pick and processes everything on this computer.");
        ICloudButton.Visibility = Settings.ICloudPhotosFolder is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void OpenSelected()
    {
        if (Results.SelectedItem is MediaCard card) new ViewerWindow(card) { Owner = this }.Show();
    }
}
