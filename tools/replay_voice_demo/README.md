# Replay video with a recorded voice

This makes a replay video with the commentary spoken in the MP4. The page can't record the phone's own voice. It was first used on 2026-12-25 for a demo with a stock voice (Kokoro `bm_george`, British male, since there's no Australian voice offline). The same steps would take Peter's own recorded lines instead of `voice.py`.

1. `node record.js dur.json ev.json v.mp4` plays the sample link (`replay/sample-replay-link.txt` in the project files) in headless Chromium and records it with **Make a video**. `window.replayHooks` (see `web/replay/index.html`) holds each line for its real length from `dur.json`, and logs every line and sound with its time. `Math.random` is seeded, so the same lines come out each run.
2. `python3 -I voice.py ev.json dur.json` speaks each new line to a WAV and records its length.
3. Run 1 and 2 again until the list of lines stops changing (usually twice).
4. `python3 -I mix.py` lays the lines, whistles and horns at their logged times. Then mux with ffmpeg: `-map 0:v -map 1:a -c:v libx264 -c:a aac`.

These run in the cloud sandbox, and paths are under `/tmp`: MapLibre from npm in `/tmp/mlpkg`, stand-in vector tiles in `/tmp/tiles`, and the Kokoro model in `/tmp/tts` (from the kokoro-onnx GitHub release).
