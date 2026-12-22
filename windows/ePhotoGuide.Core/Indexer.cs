namespace ePhotoGuide;

public sealed record IndexProgress(int Done, int Total, int CloudOnly, int Failed);

public static class Indexer
{
    /// <summary>
    /// Processes new and changed files. Cancelling keeps everything finished so far.
    /// Reports after every file; cloud placeholders are counted and never opened.
    /// </summary>
    public static async Task RunAsync(IReadOnlyCollection<MediaItem> items, VectorIndex index, Encoder encoder,
        IMediaReader reader, IProgress<IndexProgress>? progress, CancellationToken cancel)
    {
        var pending = index.Sync(items);
        var (done, cloud, failed) = (0, 0, 0);
        foreach (var item in pending)
        {
            cancel.ThrowIfCancellationRequested();
            try
            {
                if (item.IsCloudOnly || FolderScanner.IsCloudPlaceholder(item.Path)) cloud++;
                else
                {
                    var frames = new List<(double?, float[])>();
                    await foreach (var frame in reader.ReadAsync(item, cancel).WithCancellation(cancel))
                    {
                        cancel.ThrowIfCancellationRequested();
                        frames.Add((frame.Time, encoder.EmbedImage(frame.Rgb)));
                    }
                    cancel.ThrowIfCancellationRequested();
                    if (frames.Count == 0) failed++;
                    else index.Insert(item, frames);
                }
            }
            // One damaged or unsupported file does not stop the rest; a broken index does.
            catch (Exception e) when (e is not (OperationCanceledException or Microsoft.Data.Sqlite.SqliteException))
            {
                failed++;
            }
            progress?.Report(new IndexProgress(++done, pending.Count, cloud, failed));
        }
    }
}
