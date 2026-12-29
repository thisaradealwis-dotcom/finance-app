#!/usr/bin/env bash
set -euo pipefail

readonly OUTPUT_DIR="$(mktemp -d)"
trap 'rm -rf "$OUTPUT_DIR"' EXIT
readonly CLEAN_IMAGE="$OUTPUT_DIR/sinhala_receipt.png"
readonly THERMAL_IMAGE="$OUTPUT_DIR/sinhala_thermal_receipt.png"

python3 - "$CLEAN_IMAGE" "$THERMAL_IMAGE" <<'PY'
import sys
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

image = Image.new("RGB", (1200, 700), "white")
draw = ImageDraw.Draw(image)
sinhala = "/usr/share/fonts/truetype/noto/NotoSansSinhala-Regular.ttf"
latin = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
title = ImageFont.truetype(sinhala, 52)
body = ImageFont.truetype(sinhala, 40)
digits = ImageFont.truetype(latin, 42)

y = 30
draw.text((50, y), "ලංකා වෙළඳසැල", font=title, fill="black")
y += 95
draw.text((50, y), "දිනය: 2026-12-28", font=body, fill="black")
y += 75
draw.text((50, y), "කිරි", font=body, fill="black")
draw.text((850, y), "450.00", font=digits, fill="black")
y += 75
draw.text((50, y), "පාන්", font=body, fill="black")
draw.text((850, y), "220.00", font=digits, fill="black")
y += 90
draw.line((40, y, 1160, y), fill="black", width=3)
y += 35
draw.text((50, y), "මුළු එකතුව", font=title, fill="black")
draw.text((820, y + 10), "670.00", font=digits, fill="black")
image.save(sys.argv[1])

# Simulate a faint, slightly skewed thermal receipt. This is synthetic data,
# not a photograph of a real person or merchant's receipt.
thermal = image.rotate(1.2, expand=False, fillcolor="white").convert("L")
thermal = ImageEnhance.Contrast(thermal).enhance(0.6)
thermal = ImageEnhance.Brightness(thermal).enhance(0.94)
thermal = thermal.filter(ImageFilter.GaussianBlur(0.5))
thermal.save(sys.argv[2])
PY

run_ocr() {
  local image="$1"
  local language="$2"
  tesseract "$image" stdout \
    --tessdata-dir assets/tessdata \
    -l "$language" --oem 1 --psm 6 2>/dev/null
}

for language in sin eng+sin; do
  for image in "$CLEAN_IMAGE" "$THERMAL_IMAGE"; do
    output="$(run_ocr "$image" "$language")"
    for expected in "ලංකා වෙළඳසැල" "කිරි" "පාන්" "මුළු එකතුව" "450.00" "220.00" "670.00"; do
      if ! grep -Fq "$expected" <<< "$output"; then
        echo "OCR ($language) did not recognize expected text in $image: $expected" >&2
        printf '%s\n' "$output" >&2
        exit 1
      fi
    done
  done
done

echo "Clean and degraded synthetic Sinhala receipt OCR passed for sin and eng+sin."
