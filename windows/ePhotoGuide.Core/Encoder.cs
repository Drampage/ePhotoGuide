using System.Numerics.Tensors;
using Microsoft.ML.OnnxRuntime;

namespace ePhotoGuide;

/// <summary>SigLIP 2 on this computer: maps text and images into the same vector space.</summary>
public sealed class Encoder : IDisposable
{
    public const int ImageSize = 256;
    private const int ContextLength = 64;
    private static readonly string[] Output = ["pooler_output"];

    private readonly Tokenizer _tokenizer;
    private readonly InferenceSession _text, _vision;

    public Encoder(string modelDirectory)
    {
        // Windows builds of ONNX Runtime report usage events through ETW unless told not to.
        OrtEnv.Instance().DisableTelemetryEvents();
        using var options = new SessionOptions
        {
            // Half of the cores: indexing runs in the background and must not freeze the computer.
            IntraOpNumThreads = Math.Max(1, Environment.ProcessorCount / 2),
        };
        options.AddSessionConfigEntry("session.intra_op.allow_spinning", "0");
        _tokenizer = new Tokenizer(Path.Combine(modelDirectory, "tokenizer.json"));
        _text = new InferenceSession(Path.Combine(modelDirectory, "text_model_int8.onnx"), options);
        _vision = new InferenceSession(Path.Combine(modelDirectory, "vision_model_q4.onnx"), options);
    }

    public float[] EmbedText(string text)
    {
        using var input = OrtValue.CreateTensorValueFromMemory(_tokenizer.Encode(text, ContextLength), [1, ContextLength]);
        return Run(_text, "input_ids", input);
    }

    /// <param name="rgb">ImageSize × ImageSize pixels, 3 bytes each. SigLIP expects the picture stretched to a square.</param>
    public float[] EmbedImage(byte[] rgb)
    {
        const int area = ImageSize * ImageSize;
        if (rgb.Length != area * 3) throw new ArgumentException("Unexpected image size", nameof(rgb));
        var planes = new float[area * 3];
        for (var i = 0; i < area; i++)
            for (var channel = 0; channel < 3; channel++)
                planes[channel * area + i] = rgb[i * 3 + channel] / 127.5f - 1;
        using var input = OrtValue.CreateTensorValueFromMemory(planes, [1, 3, ImageSize, ImageSize]);
        return Run(_vision, "pixel_values", input);
    }

    private static float[] Run(InferenceSession session, string name, OrtValue input)
    {
        using var options = new RunOptions();
        using var results = session.Run(options, [name], [input], Output);
        var vector = results[0].GetTensorDataAsSpan<float>().ToArray();
        TensorPrimitives.Divide(vector, TensorPrimitives.Norm(vector), vector);
        return vector;
    }

    public void Dispose()
    {
        _text.Dispose();
        _vision.Dispose();
    }
}
