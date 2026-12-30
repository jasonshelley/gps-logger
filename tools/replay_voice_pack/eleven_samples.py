"""Commentator samples from ElevenLabs for Jason to hear (2026-12-30: "I'd like the best voice possible").

Run by .github/workflows/voice-samples.yml with the ELEVENLABS_KEY secret (the key never leaves GitHub). Voice Design
makes new voices from a written description (no real person's voice; the free plan keeps up to three), each preview
calling the same four moments as the stock samples. It also tries one Australian library voice, to see whether the free
plan allows library voices through the API. Writes voice-samples/eleven/*.mp3 and results.json.
"""
import os, json, base64, urllib.request, urllib.error
KEY = os.environ['ELEVENLABS_KEY']; OUT = 'voice-samples/eleven'; os.makedirs(OUT, exist_ok=True)
LINES = ("G'day and welcome along! It's Jace versus Matt, and the lines are in the water! "
         "And he's on! Matt's got one! First blood to Matt! "
         "Oh, what a turnaround! Jace hits the front, three to two! "
         "That's full time! Jace takes the day, five to four! What a session!")
DESIGNS = {
 'booming': "A booming, larger-than-life Australian male television sports commentator in his fifties calling a grand final. "
            "Broad Australian accent, fast, punchy, rising excitement on every big moment. Crisp, clear studio recording.",
 'radio':   "An excited Australian male radio sports caller in his thirties. Quick-fire delivery, warm broad Aussie accent, "
            "huge energy and enthusiasm, grins through every line. Clear, close microphone, no background noise.",
}
res = {}  # run 1
def call(method, path, body=None):
    req = urllib.request.Request('https://api.elevenlabs.io' + path, method=method, headers={'xi-api-key': KEY, 'Content-Type': 'application/json'},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=180) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, e.read()

for name, desc in DESIGNS.items():
    for model in ('eleven_ttv_v3', 'eleven_multilingual_ttv_v2'):
        st, b = call('POST', '/v1/text-to-voice/design?output_format=mp3_44100_128', {'voice_description': desc, 'text': LINES, 'model_id': model, 'seed': 11})
        if st == 200: break
    if st != 200: res[name] = {'status': st, 'error': b[:400].decode('utf8', 'replace')}; continue
    out = []
    for n, p in enumerate(json.loads(b)['previews']):
        f = f'{OUT}/{name}-{n + 1}.mp3'; open(f, 'wb').write(base64.b64decode(p['audio_base_64']))
        out.append({'file': f, 'generated_voice_id': p['generated_voice_id'], 'secs': p.get('duration_secs')})
    res[name] = {'model': model, 'description': desc, 'previews': out}

st, b = call('GET', '/v1/shared-voices?page_size=5&accent=australian&search=commentator')
lib = json.loads(b).get('voices', []) if st == 200 else []
res['library'] = {'status': st, 'found': [{k: v.get(k) for k in ('name', 'voice_id', 'public_owner_id', 'free_users_allowed', 'description')} for v in lib]}
if lib:
    v = lib[0]; st, b = call('POST', f"/v1/voices/add/{v['public_owner_id']}/{v['voice_id']}", {'new_name': 'Library test'})
    res['library']['add'] = {'status': st, 'body': b[:300].decode('utf8', 'replace')}
    if st == 200:
        vid = json.loads(b)['voice_id']; st, b = call('POST', f'/v1/text-to-speech/{vid}?output_format=mp3_44100_128', {'text': LINES, 'model_id': 'eleven_multilingual_v2'})
        res['library']['tts'] = st
        if st == 200: open(f'{OUT}/library-1.mp3', 'wb').write(b)
        else: res['library']['tts_error'] = b[:300].decode('utf8', 'replace')
st, b = call('GET', '/v1/user/subscription'); res['subscription'] = {k: json.loads(b).get(k) for k in ('tier', 'character_count', 'character_limit')} if st == 200 else st
json.dump(res, open(f'{OUT}/results.json', 'w'), indent=1); print(json.dumps(res, indent=1))
