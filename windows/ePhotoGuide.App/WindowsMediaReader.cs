using System.IO;
using System.Runtime.CompilerServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Media.Editing;
using Windows.Storage;
using Windows.Storage.Streams;
using BitmapDecoder = Windows.Graphics.Imaging.BitmapDecoder;

namespace ePhotoGuide;

/// <summary>
/// Decodes photos and video frames with the codecs built into Windows.
/// HEIC and HEVC need the free "HEIF Image Extensions" and "HEVC Video Extensions" from Microsoft Store.
/// </summary>
public sealed class WindowsMediaReader : IMediaReader
{
    public async IAsyncEnumerable<Frame> ReadAsync(MediaItem item, [EnumeratorCancellation] CancellationToken cancel)
    {
        var file = await StorageFile.GetFileFromPathAsync(item.Path);
        if (!item.IsVideo)
        {
            using var stream = await file.OpenReadAsync();
            yield return new Frame(null, await SquareRgbAsync(stream));
            yield break;
        }
        var (composition, duration) = await OpenVideoAsync(file);
        foreach (var time in VideoSampling.Times(duration))
        {
            cancel.ThrowIfCancellationRequested();
            using var stream = await FrameAsync(composition, time);
            yield return new Frame(time, await SquareRgbAsync(stream));
        }
    }

    /// <summary>A picture for the screen; for videos the frame at <paramref name="time"/>.</summary>
    public static async Task<(BitmapSource Image, double? Duration)> PreviewAsync(MediaItem item, double? time, int maxPixels)
    {
        var file = await StorageFile.GetFileFromPathAsync(item.Path);
        if (!item.IsVideo)
        {
            using var stream = await file.OpenReadAsync();
            return (await BitmapAsync(stream, maxPixels), null);
        }
        var (composition, duration) = await OpenVideoAsync(file);
        using var frame = await FrameAsync(composition, time ?? 0);
        return (await BitmapAsync(frame, maxPixels), duration);
    }

    private static async Task<(MediaComposition, double)> OpenVideoAsync(StorageFile file)
    {
        var clip = await MediaClip.CreateFromFileAsync(file);
        var composition = new MediaComposition();
        composition.Clips.Add(clip);
        return (composition, clip.OriginalDuration.TotalSeconds);
    }

    // Width 0 keeps the aspect ratio.
    private static async Task<IRandomAccessStream> FrameAsync(MediaComposition composition, double time) =>
        await composition.GetThumbnailAsync(TimeSpan.FromSeconds(time), 0, 360, VideoFramePrecision.NearestFrame);

    private static async Task<byte[]> SquareRgbAsync(IRandomAccessStream stream)
    {
        const uint size = Encoder.ImageSize;
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var bgra = await PixelsAsync(decoder, size, size); // stretched on purpose, see Encoder.EmbedImage
        var rgb = new byte[size * size * 3];
        for (var i = 0; i < size * size; i++)
            (rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]) = (bgra[i * 4 + 2], bgra[i * 4 + 1], bgra[i * 4]);
        return rgb;
    }

    private static async Task<BitmapSource> BitmapAsync(IRandomAccessStream stream, int maxPixels)
    {
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var scale = Math.Min(1, (double)maxPixels / Math.Max(decoder.PixelWidth, decoder.PixelHeight));
        var width = Math.Max(1, (uint)(decoder.PixelWidth * scale));
        var height = Math.Max(1, (uint)(decoder.PixelHeight * scale));
        var pixels = await PixelsAsync(decoder, width, height);
        // The scale applies before the EXIF rotation, which swaps the sides of portrait photos.
        if (decoder.OrientedPixelWidth != decoder.PixelWidth) (width, height) = (height, width);
        var image = BitmapSource.Create((int)width, (int)height, 96, 96, PixelFormats.Bgr32, null, pixels, (int)width * 4);
        image.Freeze();
        return image;
    }

    private static async Task<byte[]> PixelsAsync(BitmapDecoder decoder, uint width, uint height)
    {
        var transform = new BitmapTransform
        {
            ScaledWidth = width, ScaledHeight = height, InterpolationMode = BitmapInterpolationMode.Fant,
        };
        var data = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, transform,
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
        return data.DetachPixelData();
    }
}
