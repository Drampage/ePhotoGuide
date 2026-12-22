# Third-party notices

The code of ePhotoGuide is under the MIT License (see `LICENSE`). The parts below have their own licenses.

## Model (both platforms)

**SigLIP 2, `google/siglip2-base-patch16-256`**, with its Gemma tokenizer files. Copyright Google.
Apache License 2.0, full text in `licenses/Apache-2.0.txt`. The weights are not in this repository;
`scripts/fetch-models.sh` downloads these conversions, and the release archives contain them:

- macOS: [palmier-io/siglip2-base-coreml](https://huggingface.co/palmier-io/siglip2-base-coreml), Apache 2.0.
  Changed by its authors: converted to Core ML, weights palettized to 8 bits. The build compiles it to `.mlmodelc`.
- Windows: [onnx-community/siglip2-base-patch16-256-ONNX](https://huggingface.co/onnx-community/siglip2-base-patch16-256-ONNX).
  Changed by its authors: converted to ONNX and quantized (text 8-bit, vision 4-bit). The model card states no
  license of its own; the original weights are under Apache 2.0.

## macOS app

Only Apple system frameworks and the SQLite library that ships with macOS.

## Windows app

| Component | License |
|---|---|
| .NET and WPF runtime (Microsoft) | MIT; see `licenses/dotnet-*.txt` in the archive |
| ONNX Runtime (Microsoft) | MIT; see `licenses/onnxruntime-*.txt` in the archive |
| Microsoft.Data.Sqlite, System.Numerics.Tensors (Microsoft) | MIT |
| SQLitePCLRaw (SourceGear) | Apache License 2.0 |
| SQLite | Public domain |
| Windows SDK projection for .NET (Microsoft) | Windows SDK license terms, https://aka.ms/WinSDKLicenseURL |

SkiaSharp (MIT) and xUnit (Apache 2.0) are used only by the tests and are not distributed.

## Demo photos and video

CC0 or released into the public domain by their authors. Sources: `demo-media/SOURCES.md`.
