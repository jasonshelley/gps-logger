"""Makes the replay's voice pack (CPU).

  node keys.js > keys.json
  python make_pack.py keys.json parler workdir out_dir     # the stock commentator (Jason's pick, 2026-12-30)
  python make_pack.py keys.json charlie workdir out_dir    # clips from eleven_pack.py, put in workdir by check_clips.py
  python make_pack.py keys.json ref.wav workdir out_dir    # a voice copied from ref.wav (Chatterbox; Jason's own, 2026-12-28)

The stock commentator is Parler-TTS mini v1.1 (Apache 2.0) from a written description of the voice (VOICE below), no
real person's voice. Parler needs transformers 4.46, so it runs in its own environment with faster-whisper added.

Each clip is checked by a speech recogniser (faster-whisper) and made again, up to 6 times, when
the names are misheard ("Matt" -> "Met"), "Jase" is drawn out (over 0.5 s), or too many words are wrong.
Clips are kept in workdir/<md5>.wav, so a run can be stopped and started again.
out_dir gets pack.m4a (all clips in a row, 0.15 s apart) and pack.json {clips:{key:[start,len]}}.
"""
import sys, os, json, re, hashlib, difflib, subprocess
import numpy as np, soundfile as sf, torch, torchaudio as ta, torchaudio.functional as F

VOICE = ('Gary speaks with a very excited, energetic, fast-paced delivery like a sports commentator, with an '
         'Australian accent. The recording is very clear and close-up.')
keys = json.load(open(sys.argv[1])); ref, work, out = sys.argv[2], sys.argv[3], sys.argv[4]
os.makedirs(work, exist_ok=True); os.makedirs(out, exist_ok=True)
words = lambda s: re.sub(r"[^a-z0-9' ]", ' ', s.lower().replace('-', ' ')).split()
ONES = 'zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen'.split()
TENS = ',,twenty,thirty,forty,fifty,sixty,seventy,eighty,ninety'.split(',')
def say(n):
    if n < 20: return ONES[n]
    if n < 100: return TENS[n // 10] + (' ' + ONES[n % 10] if n % 10 else '')
    return ONES[n // 100] + ' hundred' + (' and ' + say(n % 100) if n % 100 else '')
class _Num(dict):
    def get(self, w, d=None): return say(int(w)) if w.isdigit() and int(w) < 1000 else d
NUM = _Num()
def norm(ws):
    o = []
    for w in ws:
        w = NUM.get(w, w)
        if ' ' in w:
            o += w.split(); continue
        if re.fullmatch(r"j[ae][iy]?[sc]e?s?|jays|jace|jason|jase|jace's|jase's|jason's", w): w = 'jace'
        o.append(w)
    return o

def check(text, wav, sr, asr):
    a = F.resample(torch.from_numpy(wav), sr, 16000).numpy()
    segs, _ = asr.transcribe(a, word_timestamps=True)
    ws = [w for s in segs for w in (s.words or [])]
    heard = norm(words(' '.join(w.word for w in ws))); want = norm(words(text))
    if 'matt' in want and not any(h in ('matt', "matt's", 'matty', 'mat', "mat's") for h in heard): return False, 'matt', heard
    if 'jace' in want and 'jace' not in heard: return False, 'jase', heard
    for w in ws:
        if re.search(r'j[ae]', w.word.lower()) and re.search(r'[sc]e?\b', w.word.lower()) and w.end - w.start > .5:
            return False, f'long jase {w.end-w.start:.2f}', heard
    r = difflib.SequenceMatcher(None, want, heard).ratio()
    return r >= .75, f'ratio {r:.2f}', heard

def trim(w, sr):
    e = np.abs(w) > .02; idx = np.where(e)[0]
    if not len(idx): return w
    a = max(0, idx[0] - int(.04 * sr)); b = min(len(w), idx[-1] + int(.08 * sr))
    return w[a:b]

todo = [(k, t) for k, t in keys.items() if not os.path.exists(f'{work}/{hashlib.md5(t.encode()).hexdigest()}.wav')]
print(len(keys), 'clips,', len(todo), 'to make', flush=True)
if todo:
    from faster_whisper import WhisperModel
    asr = WhisperModel('base.en', device='cpu', compute_type='int8')
    if ref == 'parler':
        from parler_tts import ParlerTTSForConditionalGeneration
        from transformers import AutoTokenizer
        MID = 'parler-tts/parler-tts-mini-v1.1'
        pm = ParlerTTSForConditionalGeneration.from_pretrained(MID); tok = AutoTokenizer.from_pretrained(MID)
        dt = AutoTokenizer.from_pretrained(pm.config.text_encoder._name_or_path)(VOICE, return_tensors='pt')
        SRATE = pm.config.sampling_rate
        def gen(t, tries):
            torch.manual_seed(7 + tries); p = tok(t, return_tensors='pt')
            return pm.generate(input_ids=dt.input_ids, attention_mask=dt.attention_mask, prompt_input_ids=p.input_ids,
                               prompt_attention_mask=p.attention_mask).cpu().numpy().squeeze().astype(np.float32)
    else:
        from chatterbox.tts import ChatterboxTTS
        m = ChatterboxTTS.from_pretrained(device='cpu'); SRATE = m.sr
        gen = lambda t, tries: m.generate(t, audio_prompt_path=ref, exaggeration=.5, cfg_weight=.5)[0].numpy()
    for n, (k, t) in enumerate(todo):
        best = None
        for tries in range(6):
            w = gen(t, tries)
            ok, why, heard = check(t, w, SRATE, asr)
            print(n, repr(t), tries, ok, why, ' '.join(heard), flush=True)
            if ok or best is None: best = w
            if ok: break
        sf.write(f'{work}/{hashlib.md5(t.encode()).hexdigest()}.wav', trim(best, SRATE), SRATE)

# the pack: loudness evened out, 0.15 s of silence between clips
SR = 24000; gap = np.zeros(int(.15 * SR), np.float32); parts = [gap]; idx = {}; pos = len(gap)
for k, t in keys.items():
    w, sr = sf.read(f'{work}/{hashlib.md5(t.encode()).hexdigest()}.wav', dtype='float32')
    if sr != SR: w = F.resample(torch.from_numpy(w), sr, SR).numpy()
    rms = np.sqrt(np.mean(w[np.abs(w) > .01] ** 2) + 1e-9); w = np.clip(w * (.1 / rms), -1, 1)
    idx[k] = [round(pos / SR, 3), round(len(w) / SR, 3)]; parts += [w, gap]; pos += len(w) + len(gap)
sf.write(f'{work}/pack.wav', np.concatenate(parts), SR)
subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', f'{work}/pack.wav', '-c:a', 'aac', '-b:a', '64k', f'{out}/pack.m4a'], check=True)
json.dump({'voice': {'parler': 'stock commentator (Parler-TTS)', 'charlie': 'Charlie (ElevenLabs, elevenlabs.io)'}.get(ref, 'Jason (cloned with his OK, 2026-12-28)'), 'clips': idx}, open(f'{out}/pack.json', 'w'), separators=(',', ':'))
print('pack', pos / SR, 's,', os.path.getsize(f'{out}/pack.m4a') // 1024, 'KB', flush=True)
