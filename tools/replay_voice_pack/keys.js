// Lists every clip the replay page can ask the voice pack for, as JSON {key: words to say}.
// Uses the page's own LINES and voiceKeys, so the two can't drift apart.
// node keys.js [path/to/web/replay/index.html] > keys.json
const fs=require('fs'),path=require('path');
const s=fs.readFileSync(process.argv[2]||path.join(__dirname,'../../web/replay/index.html'),'utf8');
const LINES=eval('('+s.match(/const LINES=(\{[\s\S]*?\});/)[1]+')');
const VOICE_SPLIT=eval(s.match(/const VOICE_SPLIT=(\/.*\/);/)[1]);
eval(s.match(/function voiceKeys[\s\S]*?\[\]\}\)\}/)[0]);
const names=['Jase','Matt'],out={};
const ones='zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen'.split(' ');
const tens=',,twenty,thirty,forty,fifty,sixty,seventy,eighty,ninety'.split(',');
const say=n=>n<20?ones[n]:n<100?tens[Math.floor(n/10)]+(n%10?'-'+ones[n%10]:''):ones[Math.floor(n/100)]+' hundred'+(n%100?' and '+say(n%100):'');
// the voice says "Jase" better spelt "Jace" (it drew "Jase" out to "Jasee")
const spoken=t=>t.replace(/\bjase\b/gi,'Jace');
for(const [cat,arr] of Object.entries(LINES)){if(/^solo/.test(cat))continue;// one angler: never Jase v Matt
 for(const tpl of arr)for(const w of [0,1]){const v={w:names[w],o:names[1-w],vs:names.join(' versus '),p:names.join(' and ')};
  // the original casing of each text piece, for the voice
  const raw=tpl.split(VOICE_SPLIT).filter(p=>!VOICE_SPLIT.test(p)).map(p=>p.replace(/\{(w|o|vs|p)\}/g,(_,k)=>v[k]).replace(/^[\s.,!?–-]+/,'').trim()).filter(t=>t&&/[a-z]/i.test(t));
  for(const t of raw)out[t.toLowerCase()]=spoken(t)}}
// the names said in front of a big moment ("Matt! ...")
for(const n of names)out['n:'+n.toLowerCase()]=spoken(n)+'!';
for(let d=1;d<=15;d++)out['d:'+d]=`Drift ${say(d)}.`;
for(let m=60;m<=180;m+=10)out['m:'+m]=`${say(m)} minutes`;
for(let h=1;h<=10;h++)for(let l=0;l<=h;l++)out[`s:${h}-${l}`]=h===l?`It's ${say(h)} all.`:`${say(h)} to ${say(l)}.`;
// sanity: every key the page makes for these names must be here
for(const [cat,arr] of Object.entries(LINES)){if(/^solo/.test(cat))continue;for(const tpl of arr)for(const w of [0,1])
 for(const k of voiceKeys(tpl,{w:names[w],o:names[1-w],vs:names.join(' versus '),p:names.join(' and '),d:3,mins:'70 minutes'},[5,4]))if(!(k in out))throw new Error('missing '+k)}
console.log(JSON.stringify(out,null,1));
