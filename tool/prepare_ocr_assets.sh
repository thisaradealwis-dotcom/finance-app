#!/usr/bin/env bash
set -euo pipefail

# Official Tesseract 4.1.0 fast LSTM models. Pin the tag so CI builds are
# repeatable. Models are bundled into the APK; OCR does not download at runtime.
readonly MODEL_TAG="4.1.0"
readonly MODEL_BASE="https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/${MODEL_TAG}"
readonly MODEL_DIR="assets/tessdata"

mkdir -p "$MODEL_DIR"

for language in eng sin; do
  target="$MODEL_DIR/${language}.traineddata"
  curl --fail --location --retry 3 --retry-delay 2 \
    "$MODEL_BASE/${language}.traineddata" \
    --output "$target"
  if [[ ! -s "$target" ]]; then
    echo "Missing or empty OCR model: $target" >&2
    exit 1
  fi
  size=$(wc -c < "$target")
  if (( size < 100000 )); then
    echo "OCR model is unexpectedly small ($size bytes): $target" >&2
    exit 1
  fi
  echo "Prepared $target ($size bytes)"
done
