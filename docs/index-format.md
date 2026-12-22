# Index format

Both apps keep one SQLite file per source, on the user's computer only:

- macOS: `~/Library/Application Support/<bundle id>/photos-siglip2-b16-256.sqlite` and `folders-siglip2-b16-256.sqlite`
- Windows: `%LocalAppData%\ePhotoGuide\folders-siglip2-b16-256-onnx.sqlite`

| Table | Columns |
|---|---|
| `items` | `id TEXT PRIMARY KEY` (PhotoKit identifier or file path), `modified REAL` |
| `vectors` | `id TEXT`, `time REAL` (seconds; `-1` for photos), `vector BLOB` (768 little-endian Float16, length 1), `PRIMARY KEY (id, time)` |

- `PRAGMA user_version = 1` means the user stopped indexing; `0` means it may run.
- `secure_delete` is on and clearing the index vacuums the file, so no names stay on disk.
- No pictures, thumbnails or queries are stored.
- An item is processed again when `modified` changes.
- The table layout is the same on both platforms, but the files are not interchangeable: the converted models differ
  slightly, and vectors of different models must not be compared. That is why the model is part of the file name.

A video contributes one frame every 2 seconds, at most 300 frames spread over its length. Its score is the best frame;
playback starts at the beginning of that scene (walking back while the score stays at 80% of the best or more).
