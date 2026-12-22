using System.Text.Json;

namespace ePhotoGuide;

/// <summary>Reads shared/search-cases.json, the same checks the macOS tests use.</summary>
public sealed record SearchCases(SearchCases.Case[] Photos, SearchCases.Case[] Videos)
{
    public sealed record Case(string Query, string Expected, double? From, double? To, int? Within);

    public static SearchCases Load(string file) =>
        JsonSerializer.Deserialize<SearchCases>(File.ReadAllText(file), JsonSerializerOptions.Web)!;

    /// <summary>Runs every query and describes the ones that failed.</summary>
    public List<string> Failures(VectorIndex index, Encoder encoder)
    {
        var failures = new List<string>();
        foreach (var test in Photos)
        {
            var best = index.Search(encoder.EmbedText(test.Query), MediaFilter.Photos).Take(test.Within ?? 1).ToList();
            if (!best.Any(h => Path.GetFileName(h.Path) == test.Expected))
                failures.Add($"{test.Query}: expected {test.Expected}, got {string.Join(", ", best.Select(Describe))}");
        }
        foreach (var test in Videos)
        {
            var best = index.Search(encoder.EmbedText(test.Query), MediaFilter.Videos).FirstOrDefault();
            if (best is null || Path.GetFileName(best.Path) != test.Expected || best.Time < test.From || best.Time >= test.To)
                failures.Add($"{test.Query}: expected {test.Expected} at {test.From}-{test.To} s, got {(best is null ? "nothing" : Describe(best))}");
        }
        return failures;
    }

    private static string Describe(SearchHit hit) =>
        FormattableString.Invariant($"{Path.GetFileName(hit.Path)} {hit.Time:0.0} ({hit.Score:0.000})");
}
