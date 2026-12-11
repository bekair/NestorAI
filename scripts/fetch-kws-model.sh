#!/usr/bin/env bash
# Downloads the sherpa-onnx keyword-spotting model into Resources/KWS and
# generates keywords.txt from scripts/wake-words.txt using the model's own BPE
# vocabulary. Runs in CI (macOS); output is gitignored.
set -euo pipefail

MODEL="sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/${MODEL}.tar.bz2"
STEM="epoch-12-avg-2-chunk-16-left-64.int8.onnx"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Resources/KWS"
WORK="$ROOT/build/kws"
BPE="$ROOT/build/kws-bpe/bpe.model"  # generation-only; kept out of the app bundle
WAKE_WORDS="$ROOT/scripts/wake-words.txt"

have_all() {
  for f in "encoder-$STEM" "decoder-$STEM" "joiner-$STEM" tokens.txt; do
    [ -s "$DEST/$f" ] || return 1
  done
  [ -s "$BPE" ]
}

mkdir -p "$DEST" "$WORK" "$(dirname "$BPE")"

if ! have_all; then
  echo "Downloading $MODEL"
  curl -fsSL --retry 3 "$URL" -o "$WORK/model.tar.bz2"
  tar -xjf "$WORK/model.tar.bz2" -C "$WORK"
  SRC="$WORK/$MODEL"
  for part in encoder decoder joiner; do
    cp "$SRC/$part-$STEM" "$DEST/"
  done
  cp "$SRC/tokens.txt" "$DEST/"
  cp "$SRC/bpe.model" "$BPE"
else
  echo "Using cached $MODEL"
fi

echo "Generating keywords.txt"
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install --quiet --disable-pip-version-check sentencepiece
"$WORK/venv/bin/python" - "$BPE" "$DEST/tokens.txt" "$WAKE_WORDS" "$DEST/keywords.txt" <<'PY'
import sys
import sentencepiece as spm

bpe_model, tokens_path, raw_path, out_path = sys.argv[1:]
sp = spm.SentencePieceProcessor(model_file=bpe_model)
with open(tokens_path, encoding="utf-8") as f:
    vocab = {line.split()[0] for line in f if line.strip()}

lines = []
with open(raw_path, encoding="utf-8") as f:
    for raw in f:
        raw = raw.strip()
        if not raw or raw.startswith("#"):
            continue
        phrase, _, tag = raw.partition("@")
        pieces = sp.encode(phrase.strip().upper(), out_type=str)
        missing = [p for p in pieces if p not in vocab]
        if missing:
            sys.exit(f"Tokens not in model vocabulary for '{phrase.strip()}': {missing}")
        line = " ".join(pieces)
        if tag.strip():
            line += " @" + tag.strip()
        lines.append(line)

if not lines:
    sys.exit("No wake words found in " + raw_path)

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
print("keywords.txt:")
print("\n".join(lines))
PY

ls -la "$DEST"
