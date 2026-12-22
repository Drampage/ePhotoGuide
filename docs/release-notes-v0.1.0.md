# ePhotoGuide 0.1.0

The first release: find photos and videos by describing them in English or Russian, entirely on your computer.

- Search your Apple Photos library (macOS) or chosen folders (macOS, Windows)
- Search inside videos and start playback at the matching moment
- Items that are only in iCloud are marked and never downloaded
- The index is kept between launches; indexing can be stopped, resumed and cleared
- Built-in demo with public-domain photos

**Downloads**

- `ePhotoGuide-0.1.0-macos-arm64-unsigned.zip`: macOS 15 or later, Apple silicon. Not signed with a Developer ID and not
  notarized, so macOS asks you to allow it in System Settings → Privacy & Security.
- `ePhotoGuide-0.1.0-windows-x64-unsigned.zip`: Windows 10 (2004) or later, x64. Preview: checked automatically,
  not yet by hand. Not signed.
- `SHA256SUMS.txt`: checksums

**Known limits**

- "Leather jacket" can rank a long leather coat first; close concepts may swap places.
- Speed on very large libraries has not been measured.
