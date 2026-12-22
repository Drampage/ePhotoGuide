namespace ePhotoGuide;

/// <summary>A photo or video file. The path is its identifier.</summary>
public sealed record MediaItem(string Path, bool IsVideo, double Modified, bool IsCloudOnly = false)
{
    public string Title => System.IO.Path.GetFileName(Path);
}

public enum MediaFilter { All, Photos, Videos }

/// <summary>Best match in one file. Time is where the matching scene starts, null for photos.</summary>
public sealed record SearchHit(string Path, float Score, double? Time);

/// <summary>A video frame, or a photo when Time is null, already scaled to the encoder input.</summary>
public sealed record Frame(double? Time, byte[] Rgb);

/// <summary>Decodes local files. Implementations must not download anything.</summary>
public interface IMediaReader
{
    /// <summary>One frame for a photo, sampled frames in ascending time order for a video.</summary>
    IAsyncEnumerable<Frame> ReadAsync(MediaItem item, CancellationToken cancel);
}

public static class VideoSampling
{
    /// <summary>A frame every two seconds, at most 300 per video: above 10 minutes the step grows.</summary>
    public static IReadOnlyList<double> Times(double duration)
    {
        if (!double.IsFinite(duration) || duration <= 0) return [0];
        var step = Math.Max(2, duration / 300);
        return Enumerable.Range(0, 300).Select(i => i * step).TakeWhile(t => t < duration).ToList();
    }
}
