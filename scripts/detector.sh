# Sourced by the builds of both apps: fetches the voice detector.
vad=Resources/silero-vad-v6.2-F32.gguf
if [ ! -f "$vad" ]; then
  curl -fsSL -o "$vad.part" https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/resolve/main/silero-vad-v6.2-F32.gguf
  mv "$vad.part" "$vad"
fi
echo "0d871a800c420fdd5d1b17a3aea4296d1c39608f0ff4a9295eb76457eb1c88e6  $vad" | shasum -a 256 -c - >/dev/null
