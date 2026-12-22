#!/usr/bin/env bash
# Downloads the SigLIP 2 model for one platform into models/ and verifies SHA-256.
# Usage: scripts/fetch-models.sh macos|windows     (on Windows run it from Git Bash)
set -euo pipefail
cd "$(dirname "$0")/.."

sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

fetch() { # url sha256 target
  if [[ -f $3 && $(sha "$3") == "$2" ]]; then echo "ok       $3"; return; fi
  echo "download $3"
  curl -fsSL --retry 3 -o "$3.part" "$1"
  if [[ $(sha "$3.part") != "$2" ]]; then echo "Checksum mismatch: $1" >&2; rm -f "$3.part"; exit 1; fi
  mv "$3.part" "$3"
}

case "${1:-}" in
  macos)
    base=https://huggingface.co/palmier-io/siglip2-base-coreml/resolve/753b68cedb8061dde4ca3d5fb90dff1e382642a0
    mkdir -p models/macos/download
    fetch $base/ImageEncoder.mlpackage.zip 426115f240ead5faf69b073e08dd1b959d850ca5c592537cd81886992283b2fb models/macos/download/ImageEncoder.zip
    fetch $base/TextEncoder.mlpackage.zip 48f80e35ce40a9dcdc55bef986a104d3153e1cfa78229bb45c4724f3f3427368 models/macos/download/TextEncoder.zip
    fetch $base/tokenizer.zip c37f2a8e8555d8561109564c4f60ee962b0072abddcfcfd599d321469d6d1ef5 models/macos/download/tokenizer.zip
    for name in ImageEncoder TextEncoder; do
      rm -rf "models/macos/$name.mlpackage"
      ditto -xk "models/macos/download/$name.zip" models/macos
    done
    unzip -ojq models/macos/download/tokenizer.zip tokenizer/tokenizer.json -d models/macos
    ;;
  windows)
    base=https://huggingface.co/onnx-community/siglip2-base-patch16-256-ONNX/resolve/d1114256522a37ffa257a0a58017348ab0058db2
    mkdir -p models/windows
    fetch $base/onnx/text_model_int8.onnx 6f59b39d880c413042314b79302b74d0dd93b273caf8fbfdb1eb2df61a7fefd4 models/windows/text_model_int8.onnx
    fetch $base/onnx/vision_model_q4.onnx 712064dae0cce3fb4c94497c7dfd65d11f4ad34eadafe09442208474068cf777 models/windows/vision_model_q4.onnx
    fetch $base/tokenizer.json cb9140fae3ac5122c972d37adf83e1248471a38147ad76f8215c8872c6fd8322 models/windows/tokenizer.json
    ;;
  *) echo "Usage: $0 macos|windows" >&2; exit 2 ;;
esac
