# ePhotoGuide

Find your photos and videos by describing them, in English or Russian. Everything runs on your computer.

![Searching the demo photos for "red dress"](docs/images/search.png)

- Type what you remember: "red dress", "собака на траве", "bicycles in the street".
- Videos are searched frame by frame and open at the matching moment.
- Sources: your Apple Photos library (macOS) or folders you pick (macOS and Windows).
- A built-in demo lets you try it before you give it access to anything.

## Status

| Platform | State of 0.1.0 |
|---|---|
| macOS 15 or later, Apple silicon | Works. Not signed or notarized by Apple yet, see below. |
| Windows 10 (2004) / 11, x64 | Preview. The packed app passes its automated checks on Windows Server 2025 (GitHub Actions), but **nobody has tried it by hand on a Windows 10/11 PC yet**. |

## Install

Archives are attached to [Releases](../../releases). Each contains the app and the model, so nothing is downloaded later.

### macOS

1. Unpack `ePhotoGuide-0.1.0-macos-arm64-unsigned.zip` and move ePhotoGuide to Applications.
2. Open it. macOS blocks it the first time because the build has no Developer ID signature.
3. If you trust this build, go to System Settings → Privacy & Security, find ePhotoGuide near the bottom and choose
   **Open Anyway**. Otherwise build the app yourself, see below.
4. Pick Apple Photos, Folders or Demo. macOS asks for access to Photos only if you pick Apple Photos.

### Windows

1. Unpack `ePhotoGuide-0.1.0-windows-x64-unsigned.zip` completely.
2. Run `ePhotoGuide.exe`. SmartScreen warns about an unknown publisher because the build is not signed.
3. Choose a folder. With iCloud for Windows, the folder is usually `Pictures\iCloud Photos\Photos`.

HEIC photos and HEVC videos need Microsoft's HEIF Image Extensions and HEVC Video Extensions from Microsoft Store.

### Space

About 400 MB on macOS (plus a 360 MB model cache made by the system on first launch) and 550 MB on Windows.
The index needs about 1.5 KB per photo and per video frame.

## Photos that are only in iCloud

ePhotoGuide never downloads anything from iCloud. Photos that are only in the cloud are marked "Only in the cloud":

- macOS, Apple Photos: if a local preview exists, it is used and the photo is searchable. Otherwise it is skipped.
- Folders on both platforms: placeholders are skipped without opening them. Download the file in Finder or
  Explorer, then press Refresh.

## Privacy

- Photos, previews, the index and your queries stay on your computer. There is no account, telemetry or update check.
- The app only reads your media. It never changes or deletes it.
- The index holds file names or Photos identifiers and numeric vectors, no pictures ([format](docs/index-format.md)).
  It is not encrypted. **Clear index** erases it.

## Limits

- Results are ranked, not filtered: something is always first, even when nothing matches.
- Close concepts can swap places. In the demo, "leather jacket" puts a long leather coat above the jacket.
- Videos are sampled every 2 seconds, and sparser when longer than 10 minutes, so short moments can be missed.
- It does not recognise people by name, read text in pictures, or search by date or place.
- English and Russian are tested. The model knows other languages, but they are untested here.
- Speed on very large libraries has not been measured yet.

## Build from source

The model (about 360 MB) is fetched once and checked against pinned SHA-256 sums.

macOS 15+ with Apple silicon and the Xcode 26 Command Line Tools:

```bash
scripts/fetch-models.sh macos
macos/build.sh        # dist/ePhotoGuide.app
macos/test.sh
```

Windows with the .NET 10 SDK and Git Bash:

```bash
scripts/fetch-models.sh windows
dotnet run --project windows/ePhotoGuide.Core.Tests -c Release
dotnet publish windows/ePhotoGuide.App -c Release -o dist/ePhotoGuide
```

Both platforms share the test queries in [`shared/search-cases.json`](shared/search-cases.json).
Releases are described in [`docs/RELEASING.md`](docs/RELEASING.md).

## License

The code is under the [MIT License](LICENSE). The model is Google's SigLIP 2 under Apache 2.0. Dependencies and
demo media are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
