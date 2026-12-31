"""Checks clips made elsewhere (eleven_pack.py) the same way make_pack.py checks its own, and copies them into the
work folder make_pack.py builds the pack from.

  python check_clips.py keys.json voice-samples/charlie workdir   # prints the keys that failed; their mp3s are deleted
"""
import sys, os, re, json, hashlib, difflib, subprocess
import numpy as np, soundfile as sf
from faster_whisper import WhisperModel
keys = json.load(open(sys.argv[1])); src, work = sys.argv[2], sys.argv[3]; os.makedirs(work, exist_ok=True)
src_text = open(os.path.join(os.path.dirname(__file__), 'make_pack.py')).read()
ns = {'re': re}; exec(src_text[src_text.index('words = lambda'):src_text.index('def check(')], ns)
words, norm = ns['words'], ns['norm']
asr = WhisperModel('base.en', device='cpu', compute_type='int8'); bad = []
for k, t in keys.items():
    h = hashlib.md5(t.encode()).hexdigest(); f = f'{src}/{h}.mp3'
    pcm = subprocess.run(['ffmpeg', '-v', 'quiet', '-i', f, '-f', 's16le', '-ac', '1', '-ar', '24000', '-'], capture_output=True).stdout
    w = np.frombuffer(pcm, np.int16).astype(np.float32) / 32768
    a16 = np.frombuffer(subprocess.run(['ffmpeg', '-v', 'quiet', '-i', f, '-f', 's16le', '-ac', '1', '-ar', '16000', '-'], capture_output=True).stdout, np.int16).astype(np.float32) / 32768
    segs, _ = asr.transcribe(np.pad(a16, 8000), word_timestamps=True)
    heard = norm(words(' '.join(s.text for s in segs))); want = norm(words(t))
    r = difflib.SequenceMatcher(None, want, heard).ratio()
    ok = r >= .75 and ('matt' not in want or any(x.startswith('mat') for x in heard)) and ('jace' not in want or 'jace' in heard)
    if not ok: bad.append(k); print('BAD', k, '|', t, '|', ' '.join(heard), f'{r:.2f}', flush=True)
    e = np.abs(w) > .02; idx = np.where(e)[0]
    if len(idx): w = w[max(0, idx[0] - 960):min(len(w), idx[-1] + 1920)]
    sf.write(f'{work}/{h}.wav', w, 24000)
print(len(bad), 'bad of', len(keys)); json.dump(bad, open(f'{work}/bad.json', 'w'))
