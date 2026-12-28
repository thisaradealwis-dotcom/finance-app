#!/usr/bin/env bash
set -euo pipefail

readonly OUTPUT_DIR="$(mktemp -d)"
trap 'rm -rf "$OUTPUT_DIR"' EXIT
readonly IMAGE="$OUTPUT_DIR/sinhala_receipt.png"

python3 - "$IMAGE" <<'PY'
import sys
from PIL import Image, ImageDraw, ImageFont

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

PY

run_ocr() {
  local language="$1"
  tesseract "$IMAGE" stdout \
    --tessdata-dir assets/tessdata \
    -l "$language" --oem 1 --psm 6 2>/dev/null
}

sinhala_output="$(run_ocr sin)"
combined_output="$(run_ocr eng+sin)"

for expected in "ලංකා වෙළඳසැල" "කිරි" "පාන්" "මුළු එකතුව" "450.00" "220.00" "670.00"; do
  if ! grep -Fq "$expected" <<< "$sinhala_output"; then
    echo "Sinhala OCR did not recognize expected text: $expected" >&2
    printf '%s\n' "$sinhala_output" >&2
    exit 1
  fi
  if ! grep -Fq "$expected" <<< "$combined_output"; then
    echo "Combined English+Sinhala OCR did not recognize expected text: $expected" >&2
    printf '%s\n' "$combined_output" >&2
    exit 1
  fi
done

echo "Synthetic Sinhala receipt OCR passed for sin and eng+sin."
