"""Makes every commentary clip in ElevenLabs' built-in Australian voice "Charlie" (Jason's pick, 2026-12-30), free plan
(credit "elevenlabs.io" shown on the replay page and in videos), with eleven_v3 and an [excited] delivery.

Run by .github/workflows/voice-samples.yml with the ELEVENLABS_KEY secret. Reads keys.json (node keys.js), writes
voice-samples/charlie/<md5 of the words>.mp3 and skips clips already there, so a run picks up where the last stopped.
To remake a clip, delete its file. The free plan has 10,000 credits a month (a character each): BUDGET stops a run
before it eats into the rest. make_pack.py checks the clips and builds the pack from them.
"""
import os, sys, json, hashlib, urllib.request, urllib.error
KEY = os.environ['ELEVENLABS_KEY']; OUT = 'voice-samples/charlie'; BUDGET = int(os.environ.get('BUDGET', '1500'))
os.makedirs(OUT, exist_ok=True); keys = json.load(open(sys.argv[1]))
def call(method, path, body=None):
    req = urllib.request.Request('https://api.elevenlabs.io' + path, method=method, headers={'xi-api-key': KEY, 'Content-Type': 'application/json'},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=180) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, e.read()
st, b = call('GET', '/v1/voices'); vid = next(v['voice_id'] for v in json.loads(b)['voices'] if v['name'].startswith('Charlie'))
used = made = 0; fails = {}
for k, t in keys.items():
    f = f'{OUT}/{hashlib.md5(t.encode()).hexdigest()}.mp3'
    if os.path.exists(f): continue
    # Charlie says "Jase" right as it's spelt; "Jace" (spelt so for the earlier voice) can come out as "Chase"
    text = '[excited] ' + t.replace('Jace', 'Jase')
    if used + len(text) > BUDGET: print('budget reached'); break
    st, b = call('POST', f'/v1/text-to-speech/{vid}?output_format=mp3_44100_128', {'text': text, 'model_id': 'eleven_v3'})
    used += len(text)
    if st == 200: open(f, 'wb').write(b); made += 1
    else: fails[k] = f'{st} {b[:200]!r}'
    if st in (401, 402, 429): break
left = sum(not os.path.exists(f'{OUT}/{hashlib.md5(t.encode()).hexdigest()}.mp3') for t in keys.values())
print(json.dumps({'made': made, 'chars': used, 'left': left, 'fails': fails}, indent=1))
json.dump({'made': made, 'chars': used, 'left': left, 'fails': fails}, open(f'{OUT}/last-run.json', 'w'), indent=1)
