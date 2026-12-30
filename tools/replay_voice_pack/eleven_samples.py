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
res = {}  # run 2
def call(method, path, body=None):
    req = urllib.request.Request('https://api.elevenlabs.io' + path, method=method, headers={'xi-api-key': KEY, 'Content-Type': 'application/json'},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=180) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, e.read()

# Run 1 (2026-12-30): Voice Design through the API is paid-only ("Creating a voice through the API is only available on a
# paid plan"), and no Australian library voice matched "commentator". So: the built-in Australian voices, and the
# Australian library voices the free plan allows, read with eleven_v3's excited delivery.
V3 = ("[excited] G'day and welcome along! It's Jace versus Matt, and the lines are in the water! "
      "[shouting] And he's on! Matt's got one! First blood to Matt! "
      "[excited] Oh, what a turnaround! Jace hits the front, three to two! "
      "[shouting] That's full time! Jace takes the day, five to four! [laughs] What a session!")
def speak(vid, name):
    for model, text in (('eleven_v3', V3), ('eleven_multilingual_v2', LINES)):
        st, b = call('POST', f'/v1/text-to-speech/{vid}?output_format=mp3_44100_128', {'text': text, 'model_id': model})
        if st == 200: open(f'{OUT}/{name}.mp3', 'wb').write(b); return {'model': model}
    return {'status': st, 'error': b[:300].decode('utf8', 'replace')}
st, b = call('GET', '/v1/voices')
mine = json.loads(b).get('voices', []) if st == 200 else []
res['voices'] = {'status': st, 'all': [(v['name'], v.get('category'), (v.get('labels') or {}).get('accent')) for v in mine]}
for v in mine:
    if 'austral' in json.dumps(v.get('labels') or {}).lower() or 'austral' in (v.get('description') or '').lower():
        res['voices'][v['name']] = speak(v['voice_id'], 'builtin-' + v['name'].split()[0].lower())
lib = []
for q in ('&search=sports', '&search=energetic', '&search=excited', ''):
    st, b = call('GET', '/v1/shared-voices?page_size=30&accent=australian&gender=male' + q)
    if st == 200: lib += [v for v in json.loads(b).get('voices', []) if v.get('free_users_allowed') and v['voice_id'] not in [x['voice_id'] for x in lib]]
res['library'] = {'found': [{k: v.get(k) for k in ('name', 'voice_id', 'use_case', 'descriptive', 'description')} for v in lib[:12]]}
def score(v):
    t = json.dumps(v).lower(); return sum(w in t for w in ('sport', 'commentat', 'energetic', 'excited', 'hype', 'announcer', 'radio', 'enthusias'))
for n, v in enumerate(sorted(lib, key=score, reverse=True)[:2]):
    st, b = call('POST', f"/v1/voices/add/{v['public_owner_id']}/{v['voice_id']}", {'new_name': v['name'][:40]})
    r = {'name': v['name'], 'add': st}
    if st == 200: r.update(speak(json.loads(b)['voice_id'], f'library-{n + 1}'))
    else: r['error'] = b[:300].decode('utf8', 'replace')
    res['library'][f'try{n + 1}'] = r
st, b = call('GET', '/v1/user/subscription'); res['subscription'] = {k: json.loads(b).get(k) for k in ('tier', 'character_count', 'character_limit')} if st == 200 else st
json.dump(res, open(f'{OUT}/results.json', 'w'), indent=1); print(json.dumps(res, indent=1))
