using System.Text;
using System.Text.Json;

namespace ePhotoGuide;

/// <summary>Gemma tokenizer (BPE with byte fallback) that SigLIP 2 was trained with.</summary>
public sealed class Tokenizer
{
    private const long Pad = 0, Eos = 1, Unknown = 3;

    private readonly Dictionary<string, int> _vocab = new(StringComparer.Ordinal);
    private readonly Dictionary<(string, string), int> _ranks = [];

    public Tokenizer(string file)
    {
        using var stream = File.OpenRead(file);
        using var json = JsonDocument.Parse(stream);
        var model = json.RootElement.GetProperty("model");
        foreach (var token in model.GetProperty("vocab").EnumerateObject()) _vocab[token.Name] = token.Value.GetInt32();
        foreach (var pair in model.GetProperty("merges").EnumerateArray())
            _ranks.TryAdd((pair[0].GetString()!, pair[1].GetString()!), _ranks.Count);
    }

    /// <summary>Token ids, the end token and padding up to <paramref name="length"/>.</summary>
    public long[] Encode(string text, int length)
    {
        var symbols = text.ToLowerInvariant().Replace(' ', '▁').EnumerateRunes().Select(r => r.ToString()).ToList();
        while (symbols.Count > 1)
        {
            var (best, index) = (int.MaxValue, -1);
            for (var i = 0; i < symbols.Count - 1; i++)
                if (_ranks.TryGetValue((symbols[i], symbols[i + 1]), out var rank) && rank < best) (best, index) = (rank, i);
            if (index < 0) break;
            symbols[index] += symbols[index + 1];
            symbols.RemoveAt(index + 1);
        }
        var ids = symbols.SelectMany(Ids).Take(length - 1).Append(Eos).ToList();
        return [.. ids, .. Enumerable.Repeat(Pad, length - ids.Count)];
    }

    private IEnumerable<long> Ids(string symbol) => _vocab.TryGetValue(symbol, out var id)
        ? [id]
        : Encoding.UTF8.GetBytes(symbol).Select(b => _vocab.TryGetValue($"<0x{b:X2}>", out var byteId) ? byteId : Unknown);
}
