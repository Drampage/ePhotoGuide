using System.Runtime.CompilerServices;
using SkiaSharp;
using Xunit;

namespace ePhotoGuide.Tests;

/// <summary>Runs on any system. Real Windows decoding is covered by the app's --self-test.</summary>
public sealed class CoreTests : IDisposable
{
    private static readonly string Root = Path.GetFullPath(Path.Combine(SourceDirectory(), "../.."));
    private static readonly string Demo = Path.Combine(Root, "demo-media");
    private static readonly Lazy<Encoder> SharedEncoder = new(() => new Encoder(Path.Combine(Root, "models/windows")));

    private readonly string _folder = Directory.CreateTempSubdirectory("ePhotoGuideTests-").FullName;
    private string IndexFile => Path.Combine(_folder, "index.sqlite");

    private static string SourceDirectory([CallerFilePath] string path = "") => Path.GetDirectoryName(path)!;

    public void Dispose() => Directory.Delete(_folder, true);

    [Fact]
    public async Task FindsPhotosAmongSimilarOnesAndTheRightMomentInVideo()
    {
        using var index = new VectorIndex(null);
        await Indexer.RunAsync(FolderScanner.Scan([Demo]), index, SharedEncoder.Value, new PhotoReader(), null, default);
        Assert.Equal(12, index.Count);
        Assert.Empty(SearchCases.Load(Path.Combine(Root, "shared/search-cases.json")).Failures(index, SharedEncoder.Value));
    }

    [Fact]
    public async Task CancelKeepsFinishedFilesAndTheNextRunContinues()
    {
        var items = FolderScanner.Scan([Demo]);
        using (var index = new VectorIndex(IndexFile))
        {
            using var cancel = new CancellationTokenSource();
            var progress = new InlineProgress(p => { if (p.Done == 3) cancel.Cancel(); });
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                Indexer.RunAsync(items, index, SharedEncoder.Value, new PhotoReader(), progress, cancel.Token));
            Assert.Equal(3, index.Count);
            index.IsPaused = true;
        }
        using (var index = new VectorIndex(IndexFile))
        {
            Assert.True(index.IsPaused);
            Assert.Equal(9, index.Sync(items).Count);
        }
    }

    [Fact]
    public async Task CloudPlaceholdersAreCountedAndNeverOpened()
    {
        using var index = new VectorIndex(null);
        IndexProgress? last = null;
        var items = new[] { new MediaItem(Path.Combine(Demo, "pizza.jpg"), false, 1, IsCloudOnly: true) };
        await Indexer.RunAsync(items, index, SharedEncoder.Value, new ForbiddenReader(), new InlineProgress(p => last = p), default);
        Assert.Equal(new IndexProgress(1, 1, 1, 0), last);
        Assert.Equal(0, index.Count);
    }

    [Theory]
    [InlineData(0x00400000, true)]  // FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS
    [InlineData(0x00040000, true)]  // FILE_ATTRIBUTE_RECALL_ON_OPEN
    [InlineData(0x00001000, true)]  // FILE_ATTRIBUTE_OFFLINE
    [InlineData(0x00080020, false)] // PINNED | ARCHIVE: kept on this computer
    [InlineData(0x00000020, false)]
    public void RecognizesCloudPlaceholders(int attributes, bool expected) =>
        Assert.Equal(expected, FolderScanner.IsCloudPlaceholder((FileAttributes)attributes));

    [Fact]
    public void ScansNestedFoldersOnce()
    {
        var nested = Directory.CreateDirectory(Path.Combine(_folder, "Отпуск 2024", "день 1")).FullName;
        foreach (var name in new[] { Path.Combine(_folder, "a.jpg"), Path.Combine(nested, "b.HEIC"), Path.Combine(nested, "c.mov"),
                     Path.Combine(_folder, "notes.txt") })
            File.WriteAllText(name, "");
        Assert.Equal(["a.jpg", "b.HEIC", "c.mov"], FolderScanner.Scan([_folder, nested]).Select(i => i.Title).Order());
        Assert.Throws<DirectoryNotFoundException>(() => FolderScanner.Scan([Path.Combine(_folder, "missing")]));
    }

    [Fact]
    public void IndexSurvivesRestartDropsDeletedAndClearsTheFile()
    {
        var items = new[] { "a", "b", "secret-name" }.Select(p => new MediaItem(p, false, 1)).ToArray();
        using (var index = new VectorIndex(IndexFile))
            for (var i = 0; i < items.Length; i++) index.Insert(items[i], [(null, Hot(i))]);
        using (var index = new VectorIndex(IndexFile))
        {
            var changed = items[2] with { Modified = 2 };
            Assert.Equal([changed], index.Sync([items[1], changed]));
            Assert.Equal(["secret-name", "b"], index.Search(Hot(2)).Select(h => h.Path));
            index.Clear();
            Assert.Empty(index.Search(Hot(2)));
        }
        foreach (var file in Directory.GetFiles(_folder))
            Assert.True(File.ReadAllBytes(file).AsSpan().IndexOf("secret-name"u8) < 0, file);
    }

    [Fact]
    public void VideoPointsToTheStartOfTheMatchingScene()
    {
        using var index = new VectorIndex(null);
        var frames = new[] { 0.1f, 0.9f, 0.95f, 1f, 0.1f }.Select((s, i) => ((double?)(i * 2), Hot(0, s))).ToList();
        index.Insert(new MediaItem("v", true, 1), frames);
        index.Insert(new MediaItem("p", false, 1), [(null, Hot(5))]);
        Assert.Equal(new SearchHit("v", 1, 2), index.Search(Hot(0)).First());
        Assert.Equal(["p"], index.Search(Hot(0), MediaFilter.Photos).Select(h => h.Path));
    }

    [Fact]
    public void SamplesLongVideosWithinLimit()
    {
        Assert.Equal([0, 2, 4], VideoSampling.Times(5));
        Assert.Equal(300, VideoSampling.Times(7200).Count);
        Assert.Equal([0], VideoSampling.Times(double.NaN));
    }

    private static float[] Hot(int position, float value = 1)
    {
        var vector = new float[VectorIndex.Dimension];
        vector[position] = value;
        return vector;
    }

    private sealed class InlineProgress(Action<IndexProgress> report) : IProgress<IndexProgress>
    {
        public void Report(IndexProgress value) => report(value);
    }

    private sealed class ForbiddenReader : IMediaReader
    {
        public IAsyncEnumerable<Frame> ReadAsync(MediaItem item, CancellationToken cancel) =>
            throw new InvalidOperationException("A cloud placeholder was opened");
    }

    /// <summary>Decodes photos with Skia. For the demo video it returns the photos the video was made from.</summary>
    private sealed class PhotoReader : IMediaReader
    {
        private static readonly string[] Scenes = ["mountain_lake.jpg", "pizza.jpg", "leather_jacket.jpg", "bicycles.jpg"];

        public async IAsyncEnumerable<Frame> ReadAsync(MediaItem item, [EnumeratorCancellation] CancellationToken cancel)
        {
            await Task.Yield();
            if (!item.IsVideo) yield return new Frame(null, Decode(item.Path));
            else
                foreach (var time in VideoSampling.Times(Scenes.Length * 5))
                    yield return new Frame(time, Decode(Path.Combine(Demo, Scenes[(int)time / 5])));
        }

        private static byte[] Decode(string path)
        {
            using var source = SKBitmap.Decode(path);
            using var scaled = source.Resize(new SKImageInfo(Encoder.ImageSize, Encoder.ImageSize, SKColorType.Rgba8888),
                new SKSamplingOptions(SKFilterMode.Linear, SKMipmapMode.Linear));
            var rgba = scaled.GetPixelSpan();
            var rgb = new byte[Encoder.ImageSize * Encoder.ImageSize * 3];
            for (var i = 0; i < rgb.Length / 3; i++) rgba.Slice(i * 4, 3).CopyTo(rgb.AsSpan(i * 3));
            return rgb;
        }
    }
}
