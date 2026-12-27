// node demo_rec.js durations.json events.json out.mp4
const {chromium}=require('playwright');const fs=require('fs');
const [durF,evF,outF]=process.argv.slice(2);const dur=fs.existsSync(durF)?JSON.parse(fs.readFileSync(durF,'utf8')):{};
(async()=>{const link=fs.readFileSync('/mnt/project-files/replay/sample-replay-link.txt','utf8').match(/#(\S+)/)[1];
const b=await chromium.launch({args:['--autoplay-policy=no-user-gesture-required','--use-gl=swiftshader','--enable-unsafe-swiftshader','--ignore-gpu-blocklist']});const p=await b.newPage({viewport:{width:390,height:844}});
await p.route('**/maplibre-gl.js',r=>r.fulfill({body:fs.readFileSync('/tmp/mlpkg/package/dist/maplibre-gl.js'),contentType:'application/javascript'}));
await p.route('**/maplibre-gl.css',r=>r.fulfill({body:fs.readFileSync('/tmp/mlpkg/package/dist/maplibre-gl.css'),contentType:'text/css'}));
await p.route('https://tiles.openfreemap.org/planet',r=>r.fulfill({contentType:'application/json',body:JSON.stringify({tilejson:'3.0.0',tiles:['https://tiles.openfreemap.org/t/{z}/{x}/{y}.pbf'],minzoom:0,maxzoom:15,vector_layers:[]})}));
await p.route('https://tiles.openfreemap.org/t/**',r=>{const m=r.request().url().match(/t\/(\d+)\/(\d+)\/(\d+)/);const f=`/tmp/tiles/${m[1]}/${m[2]}/${m[3]}.pbf`;fs.existsSync(f)?r.fulfill({body:fs.readFileSync(f),contentType:'application/x-protobuf'}):r.fulfill({status:204,body:''})});
await p.route('https://tiles.openfreemap.org/fonts/**',r=>r.fulfill({status:404,body:''}));
await p.addInitScript(d=>{let s=12345;Math.random=()=>{s=(s*1103515245+12345)%2147483648;return s/2147483648};
 window.__ev=[];window.replayHooks={lineLength:t=>d[t]!==undefined?d[t]:Math.max(1.2,t.split(' ').length*.36),onLine:(t,ts)=>__ev.push({k:'line',t,ts}),onSound:(k,n,ts)=>__ev.push({k,n,ts}),onRecordStart:ts=>__ev.push({k:'rec',ts})}},dur);
await p.goto('file:///tmp/gps-logger/web/replay/index.html#'+link);await p.waitForTimeout(3000);
await p.click('#vid');await p.waitForSelector('#vbox video',{timeout:300000});
const buf=await p.evaluate(async()=>{const v=document.querySelector('#vbox video');const r=await fetch(v.src);const a=new Uint8Array(await r.arrayBuffer());let s='';for(let i=0;i<a.length;i+=8192)s+=String.fromCharCode(...a.subarray(i,i+8192));return btoa(s)});
fs.writeFileSync(outF,Buffer.from(buf,'base64'));fs.writeFileSync(evF,JSON.stringify(await p.evaluate(()=>__ev),null,1));await b.close()})();
