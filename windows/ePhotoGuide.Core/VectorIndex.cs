using System.Numerics.Tensors;
using System.Runtime.InteropServices;
using Microsoft.Data.Sqlite;

namespace ePhotoGuide;

/// <summary>
/// Vectors of photos and video frames: in memory for search and in an SQLite file on this computer.
/// Holds no pictures. Same format as the macOS app, see docs/index-format.md.
/// </summary>
public sealed class VectorIndex : IDisposable
{
    public const int Dimension = 768;
    private const double PhotoTime = -1;
    /// <summary>How much weaker a neighbouring frame may be and still count as the same scene.</summary>
    private const float SameSceneRatio = 0.8f;

    private readonly record struct Row(double Time, float[] Vector);
    private sealed record Entry(double Modified, List<Row> Rows);

    private readonly Lock _lock = new();
    private readonly SqliteConnection _db;
    private readonly Dictionary<string, Entry> _entries = new(StringComparer.Ordinal);

    /// <param name="file">Null keeps the index in memory only.</param>
    public VectorIndex(string? file)
    {
        if (file is not null) Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        _db = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = file ?? ":memory:", Pooling = false }.ToString());
        _db.Open();
        // secure_delete: cleared data must not linger in the file.
        Execute("""
            PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, modified REAL NOT NULL) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS vectors(
                id TEXT NOT NULL, time REAL NOT NULL, vector BLOB NOT NULL, PRIMARY KEY(id, time)) WITHOUT ROWID;
            """);
        using var command = _db.CreateCommand();
        command.CommandText = """
            SELECT v.id, v.time, v.vector, i.modified FROM vectors v JOIN items i ON i.id = v.id ORDER BY v.id, v.time
            """;
        using var reader = command.ExecuteReader();
        while (reader.Read())
        {
            var halves = MemoryMarshal.Cast<byte, Half>(reader.GetFieldValue<byte[]>(2));
            if (halves.Length != Dimension) continue;
            var vector = new float[Dimension];
            TensorPrimitives.ConvertToSingle(halves, vector);
            var id = reader.GetString(0);
            if (!_entries.TryGetValue(id, out var entry)) _entries[id] = entry = new Entry(reader.GetDouble(3), []);
            entry.Rows.Add(new Row(reader.GetDouble(1), vector));
        }
    }

    public int Count { get { lock (_lock) return _entries.Count; } }

    /// <summary>The user stopped indexing or cleared the index: it does not start again by itself.</summary>
    public bool IsPaused
    {
        get
        {
            lock (_lock)
            {
                using var command = _db.CreateCommand();
                command.CommandText = "PRAGMA user_version";
                return (long)command.ExecuteScalar()! == 1;
            }
        }
        set { lock (_lock) Execute($"PRAGMA user_version = {(value ? 1 : 0)}"); }
    }

    /// <summary>Drops files that are gone and returns those that have to be processed.</summary>
    public List<MediaItem> Sync(IReadOnlyCollection<MediaItem> items)
    {
        lock (_lock)
        {
            var current = items.Select(i => i.Path).ToHashSet(StringComparer.Ordinal);
            var gone = _entries.Keys.Where(id => !current.Contains(id)).ToList();
            if (gone.Count > 0)
            {
                using var transaction = _db.BeginTransaction();
                foreach (var id in gone) DeleteRows(id);
                transaction.Commit();
                foreach (var id in gone) _entries.Remove(id);
            }
            return items.Where(i => !_entries.TryGetValue(i.Path, out var entry) || entry.Modified != i.Modified).ToList();
        }
    }

    /// <summary>Stores a photo or all frames of a video at once, so an interrupted video leaves nothing behind.</summary>
    public void Insert(MediaItem item, IReadOnlyList<(double? Time, float[] Vector)> frames)
    {
        lock (_lock)
        {
            using var transaction = _db.BeginTransaction();
            DeleteRows(item.Path);
            Execute("INSERT INTO items VALUES($id, $modified)", ("$id", item.Path), ("$modified", item.Modified));
            foreach (var (time, vector) in frames)
            {
                var halves = new Half[Dimension];
                TensorPrimitives.ConvertToHalf(vector, halves);
                Execute("INSERT OR REPLACE INTO vectors VALUES($id, $time, $vector)", ("$id", item.Path),
                    ("$time", time ?? PhotoTime), ("$vector", MemoryMarshal.AsBytes(halves.AsSpan()).ToArray()));
            }
            transaction.Commit();
            _entries[item.Path] = new Entry(item.Modified, frames.Select(f => new Row(f.Time ?? PhotoTime, f.Vector)).ToList());
        }
    }

    public void Clear()
    {
        lock (_lock)
        {
            Execute("DELETE FROM vectors; DELETE FROM items; VACUUM; PRAGMA wal_checkpoint(TRUNCATE);");
            _entries.Clear();
        }
    }

    /// <summary>Closest files. A video is scored by its best frame and points to the start of that scene.</summary>
    public List<SearchHit> Search(float[] query, MediaFilter filter = MediaFilter.All, int limit = 200)
    {
        lock (_lock)
        {
            var hits = new List<SearchHit>();
            foreach (var (id, entry) in _entries)
            {
                if (entry.Rows.Count == 0) continue;
                var isVideo = entry.Rows[0].Time >= 0;
                if (filter == (isVideo ? MediaFilter.Photos : MediaFilter.Videos)) continue;
                var scores = entry.Rows.Select(r => TensorPrimitives.Dot(r.Vector, query)).ToArray();
                var best = Array.IndexOf(scores, scores.Max());
                var start = best;
                while (start > 0 && scores[start - 1] >= scores[best] * SameSceneRatio) start--;
                hits.Add(new SearchHit(id, scores[best], isVideo ? entry.Rows[start].Time : null));
            }
            return hits.OrderByDescending(h => h.Score).Take(limit).ToList();
        }
    }

    private void DeleteRows(string id)
    {
        Execute("DELETE FROM vectors WHERE id = $id", ("$id", id));
        Execute("DELETE FROM items WHERE id = $id", ("$id", id));
    }

    private void Execute(string sql, params (string Name, object Value)[] parameters)
    {
        using var command = _db.CreateCommand();
        command.CommandText = sql;
        foreach (var (name, value) in parameters) command.Parameters.AddWithValue(name, value);
        command.ExecuteNonQuery();
    }

    public void Dispose() => _db.Dispose();
}
