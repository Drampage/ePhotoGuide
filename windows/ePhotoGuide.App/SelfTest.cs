using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ePhotoGuide;

/// <summary>
/// Checks a finished build on its own demo files: real Windows decoding of photos and video,
/// search in Russian and English, and the main window. Exit code 0 means success.
/// </summary>
internal static class SelfTest
{
    public static async Task<int> RunAsync(string casesFile, string reportFile, string screenshotFile)
    {
        var problems = new List<string>();
        try
        {
            var encoder = await App.Encoder.Value;
            using var index = new VectorIndex(null);
            var items = FolderScanner.Scan([App.DemoDirectory]);
            await Task.Run(() => Indexer.RunAsync(items, index, encoder, new WindowsMediaReader(), null, default));
            if (items.Count == 0 || index.Count != items.Count) problems.Add($"Indexed {index.Count} of {items.Count} demo files");
            problems.AddRange(SearchCases.Load(casesFile).Failures(index, encoder));
            await CaptureWindowAsync(screenshotFile, problems);
        }
        catch (Exception e) { problems.Add(e.ToString()); }
        File.WriteAllLines(reportFile, problems.Count == 0 ? ["OK"] : problems);
        return problems.Count == 0 ? 0 : 1;
    }

    private static async Task CaptureWindowAsync(string file, List<string> problems)
    {
        var window = new MainWindow(new Settings(), demo: true);
        window.Show();
        window.Query.Text = "leather jacket";
        await window.SettleAsync();
        if (window.Results.Items.Count == 0) problems.Add("The window shows no results");
        await Task.Delay(500); // let WPF draw the tiles
        var content = (FrameworkElement)window.Content;
        var bitmap = new RenderTargetBitmap((int)content.ActualWidth, (int)content.ActualHeight, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(content);
        var encoder = new PngBitmapEncoder { Frames = { BitmapFrame.Create(bitmap) } };
        using (var stream = File.Create(file)) encoder.Save(stream);
        window.Close();
    }
}
