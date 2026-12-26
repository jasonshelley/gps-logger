// The TV review's drive for a session fished from one spot on the shore (docs/tv-review.md): nothing moves on
// the map, so the sun does. Finds the real shoreline round the spot, stands the two anglers on it, turns to
// face the sunset (or sunrise) and plays the session with the light as it really was.
// index.html loads this with import() and falls back to the boat drive if play() says false.
import {makeScene,skyCss} from './rocks_scene.js';
import {sunAt,moonAt,sunDown} from './rocks_sky.js';
const R=Math.PI/180,WORLD_M=40075016.686;
const AREA={x0:-650,z0:-820,w:1300,h:920},CW=1024,CH=Math.round(CW*AREA.h/AREA.w),CELL=AREA.w/CW;
const SPOT=[8,-15];                                         // where the shore nearest the spot sits in the scene

// ---------------------------------------------------------------- when, and which way to look
// The sunset or sunrise to tell the time by: {t: session minutes, name}, or null when neither is near.
function sunEvent(o){const ms=t=>o.ms(t),min=u=>o.t0+(u-ms(o.t0))/6e4,A=ms(o.t0),B=ms(o.t1);
 const set=sunDown(A,B+72e5,o.lat,o.lon);if(set&&sunAt(A,o.lat,o.lon).alt>-.833)return{t:min(set),name:'Sunset',az:sunAt(set,o.lat,o.lon).az+6};
 // sunrise is a sunset with time run backwards
 for(let u=A;u<B;u+=6e5){const f=v=>sunAt(v,o.lat,o.lon).alt+.833;if(f(u)<0&&f(Math.min(B,u+6e5))>=0){let x=u,y=Math.min(B,u+6e5);for(let i=0;i<30;i++){const m=(x+y)/2;f(m)<0?x=m:y=m}return{t:min(x),name:'Sunrise',az:sunAt(x,o.lat,o.lon).az-6}}}
 return null}
function facing(o,ev){if(ev)return ev.az;const mid=o.ms((o.t0+o.t1)/2),s=sunAt(mid,o.lat,o.lon),m=moonAt(mid,o.lat,o.lon);return s.alt>-6?s.az:m.alt>0?m.az:270}

// ---------------------------------------------------------------- the shoreline
// Water shapes painted white on black, turned so the way we face is up, then measured: metres in from the shore.
function paintWater(o,face,area,cw,ch,shapes){const c=document.createElement('canvas');c.width=cw;c.height=ch;const g=c.getContext('2d',{willReadFrequently:true}),k=cw/area.w,cs=Math.cos(face*R),sn=Math.sin(face*R);
 g.fillStyle='#000';g.fillRect(0,0,cw,ch);g.fillStyle='#fff';shapes.forEach(({path,x,y,m,rule})=>{// x,y: the spot in the path's units (y south); m: metres to a unit
  const e=-x*m,s=-y*m;g.setTransform(k*m*cs,-k*m*sn,k*m*sn,k*m*cs,k*(e*cs+s*sn-area.x0),k*(-e*sn+s*cs-area.z0));g.fill(path,rule||'nonzero')});
 const d=g.getImageData(0,0,cw,ch).data,w=new Uint8Array(cw*ch);for(let i=0;i<w.length;i++)w[i]=d[i*4]>127?1:0;return w}
// distance to the nearest marked cell, squared, in cells (Felzenszwalb and Huttenlocher's transform)
function nearest(mark,W,H){const f=new Float64Array(W*H);for(let i=0;i<f.length;i++)f[i]=mark(i)?0:1e12;const n=Math.max(W,H),v=new Int32Array(n),z=new Float64Array(n+1),d=new Float64Array(n);
 const run=(at,step,len)=>{for(let q=0;q<len;q++)d[q]=f[at+q*step];let k=0;v[0]=0;z[0]=-1e20;z[1]=1e20;for(let q=1;q<len;q++){let s;do{const p=v[k];s=(d[q]+q*q-d[p]-p*p)/(2*q-2*p)}while(s<=z[k]&&--k>-1);k++;v[k]=q;z[k]=s;z[k+1]=1e20}
  k=0;for(let q=0;q<len;q++){while(z[k+1]<q)k++;const p=v[k];f[at+q*step]=(q-p)*(q-p)+d[p]}};
 for(let x=0;x<W;x++)run(x,W,H);for(let y=0;y<H;y++)run(y*W,1,W);return f}
function shoreline(water){const toLand=nearest(i=>!water[i],CW,CH),toWater=nearest(i=>water[i],CW,CH),d=new Float32Array(CW*CH);
 for(let i=0;i<d.length;i++)d[i]=Math.max(-400,Math.min(400,(water[i]?-(Math.sqrt(toLand[i])-.5):Math.sqrt(toWater[i])-.5)*CELL));
 return(x,z)=>{const u=Math.max(0,Math.min(CW-1.001,(x-AREA.x0)/CELL-.5)),v=Math.max(0,Math.min(CH-1.001,(z-AREA.z0)/CELL-.5)),i=u|0,j=v|0,a=u-i,b=v-j,k=j*CW+i;return(d[k]*(1-a)+d[k+1]*a)*(1-b)+(d[k+CW]*(1-a)+d[k+CW+1]*a)*b}}
const merc=(lon,lat)=>[(lon+180)/360,(1-Math.log(Math.tan(Math.PI/4+lat*R/2))/Math.PI)/2];
// a built-in map layer (ground.json), with the spot in its units
const layer=(L,o)=>{const[x,y]=merc(o.lon,o.lat);return{path:new Path2D(L.water),x:(x-L.ox)*L.k,y:(y-L.oy)*L.k,m:WORLD_M*Math.cos(o.lat*R)/L.k}};
// the water in OpenFreeMap's tiles, read off the review's own map. null if it can't be had.
async function tileWater(o){const until=performance.now()+9000,wait=ms=>new Promise(r=>setTimeout(r,ms));let gl;while(!((gl=o.map())&&gl.isStyleLoaded())){if(performance.now()>until||!o.alive())return null;await wait(100)}
 const el=gl.getContainer(),need=2150,zoom=Math.log2(WORLD_M*Math.cos(o.lat*R)/512*Math.min(el.clientWidth,el.clientHeight)/need);
 gl.jumpTo({center:[o.lon,o.lat],zoom});const ok=await Promise.race([new Promise(r=>gl.once('idle',()=>r(true))),wait(Math.max(0,until-performance.now()))]);
 if(!ok||!gl.areTilesLoaded())return null;
 const c=merc(o.lon,o.lat),k=WORLD_M*Math.cos(o.lat*R),out=gl.queryRenderedFeatures({layers:['water']}).map(f=>{const p=new Path2D(),g=f.geometry;
  (g.type==='Polygon'?[g.coordinates]:g.type==='MultiPolygon'?g.coordinates:[]).forEach(P=>P.forEach(ring=>{ring.forEach(([lon,lat],i)=>{const q=merc(lon,lat),x=(q[0]-c[0])*k,y=(q[1]-c[1])*k;i?p.lineTo(x,y):p.moveTo(x,y)});p.closePath()}));return{path:p,x:0,y:0,m:1,rule:'evenodd'}});
 return out.length?out:null}
// {inside, far, area}, or null when there's no map or the spot isn't at the water's edge
async function findShore(o,face){const shapes=o.ground?[layer(o.ground,o)]:await tileWater(o);if(!shapes||!o.alive())return null;
 const raw=shoreline(paintWater(o,face,AREA,CW,CH,shapes));
 // The nearest bit of shoreline. Out in the water it's a boat at anchor, and well inland it's something else.
 const d0=raw(0,0);if(d0<-25||d0>60)return null;let best=null,bd=1e9;for(let x=-70;x<=70;x+=1.5)for(let z=-70;z<=70;z+=1.5){const r=Math.hypot(x,z);if(r<bd&&Math.abs(raw(x,z))<1.2){bd=r;best=[x,z]}}
 if(!best)return null;const dx=best[0]-SPOT[0],dz=best[1]-SPOT[1],inside=(x,z)=>raw(x+dx,z+dz);
 // further off than the area measured: the built-in coast, painted 33 km across
 const F={x0:-16500,z0:-16500,w:33000,h:33000},C=o.coast,b=C&&C.box,wide=C&&o.lon>b[0]&&o.lon<b[2]&&o.lat>b[1]&&o.lat<b[3]?paintWater(o,face,F,512,512,[layer(C,o)]):null;
 const far=(a,d)=>{const x=Math.sin(a*R)*d,z=86-Math.cos(a*R)*d;if(d<1000&&Math.abs(x)<560&&z>-740)return inside(x,z)>0;if(!wide)return d<3000&&inside(Math.max(-560,Math.min(560,x)),Math.max(-740,z))>0;
  const i=Math.floor((x-F.x0)/F.w*512),j=Math.floor((z-F.z0)/F.h*512);return i>=0&&j>=0&&i<512&&j<512&&!wide[j*512+i]};
 return{inside,far,area:AREA}}

// Two places to stand a few steps back from the edge, side by side on the screen, and where each one casts.
function places(land){const c=[];for(let x=-24;x<=40;x+=2)for(let z=-44;z<=0;z+=2){const d=land.inside(x,z);if(d>1.8&&d<7)c.push([x,z,Math.abs(d-3.2)+Math.hypot(x-SPOT[0],z-SPOT[1])*.12])}
 let two=null,bs=1e9;c.forEach(a=>c.forEach(b=>{const dx=b[0]-a[0];if(dx<9||dx>19)return;const s=a[2]+b[2]+Math.abs(dx-13.5)*.5+Math.abs(a[1]-b[1])*.25;if(s<bs){bs=s;two=[a,b]}}));
 if(!two)two=[[SPOT[0]-6.5,SPOT[1]],[SPOT[0]+6.5,SPOT[1]]];
 const cast=[];two.forEach((m,w)=>{let best=[m[0]+(w?16:-16),m[1]+10],bv=-1e9;for(let a=0;a<360;a+=10)for(const r of[16,20,25]){const x=m[0]+Math.sin(a*R)*r,z=m[1]+Math.cos(a*R)*r;if(z>3||z<-80||Math.abs(x)>70)continue;
   let wet=0;for(let i=4;i<=12;i++)if(land.inside(m[0]+(x-m[0])*i/11,m[1]+(z-m[1])*i/11)<-.6)wet++;
   const v=wet+Math.min(4,-land.inside(x,z)*.4)+Math.abs(x-m[0])*.09+(cast[0]?Math.min(12,Math.hypot(x-cast[0][0],z-cast[0][1]))*.35:0);if(v>bv){bv=v;best=[x,z]}}cast.push(best)});
 const stand=two.map(m=>[m[0],m[1]]),between=(q,a,b)=>q>Math.min(a,b)-3&&q<Math.max(a,b)+3;
 return{stand,cast,over:[0,1].map(w=>between(stand[1-w][0],stand[w][0],cast[w][0]))}}

// ---------------------------------------------------------------- the strip: score lines over the colour of the sky at each moment
const SW=1720,SH=168,SL=226;
function strip(o,ev){const s=o.s,span=Math.max(1,o.t1-o.t0),X=t=>SL+(t-o.t0)/span*(SW-2*SL),mx=Math.max(...s.sc,3),Y=n=>120-n/mx*88,every=span>540?120:60,hrs=[],mark=ev&&ev.t<=o.t1?ev:null;
 for(let t=Math.ceil(o.t0/every)*every;t<o.t1;t+=every)if(!mark||Math.abs(X(t)-X(mark.t))>100)hrs.push(t);
 return{X,Y,h:`<svg viewBox="0 0 ${SW} ${SH}" width="${SW}" height="${SH}"><defs><linearGradient id="sky">${Array.from({length:31},(_,i)=>`<stop offset="${i/30*100}%" stop-color="${skyCss(sunAt(o.ms(o.t0+span*i/30),o.lat,o.lon).alt)}"/>`).join('')}</linearGradient></defs>
<rect x="${SL-14}" y="14" width="${SW-2*SL+28}" height="114" rx="14" fill="url(#sky)"/><rect id="todo" y="14" height="114" fill="#1E262B" opacity=".62"/>
${hrs.map(t=>`<text x="${X(t)}" y="156" text-anchor="middle" font-size="27" fill="#B9C7CC">${o.clock(t).replace(':00','')}</text>`).join('')}
${mark?`<g transform="translate(${X(mark.t)},0)"><line y1="14" y2="128" stroke="#14191D" stroke-width="3" stroke-dasharray="7 7"/><text y="156" text-anchor="middle" font-size="27" font-weight="600" fill="#F6C64A">${mark.name}</text></g>`:''}
${[0,1].map(w=>`<path id="o${w}" fill="none" stroke="#14191D" stroke-width="17" stroke-linejoin="round" stroke-linecap="round"/>`).join('')}${[0,1].map(w=>`<path id="r${w}" fill="none" stroke="${w?'#4FB8EC':'#A97FE8'}" stroke-width="9" stroke-linejoin="round" stroke-linecap="round"/>`).join('')}<line id="ph" y1="8" y2="134" stroke="#fff" stroke-width="5"/></svg>`}}

const CSS=`#sun{position:absolute;left:0;top:0}#sun canvas{position:absolute;display:block}
.sNow{position:absolute;left:0;top:134px;background:rgba(20,25,29,.88);border-radius:26px;padding:14px 32px 18px;min-width:330px}.sNow b{display:block;font:700 68px/1 Fredoka,sans-serif}.sNow span{display:block;margin-top:8px;font-size:32px;line-height:1.1;color:var(--cream)}
.sTag{position:absolute;transform:translate(-50%,-100%);font:700 34px/50px Fredoka,sans-serif;padding:0 20px;border-radius:16px;border:4px solid #fff;color:#fff;white-space:nowrap}
.sLow{position:absolute;left:0;top:786px;width:1728px;height:176px}.sDisc{position:absolute;top:724px;width:168px;height:168px;border-radius:50%;border:11px solid var(--gold);box-shadow:0 0 0 6px var(--char);display:flex;align-items:center;justify-content:center;font:700 98px/1 Fredoka,sans-serif;color:#fff;-webkit-text-stroke:9px var(--char);paint-order:stroke fill}
.sPlate{position:absolute;top:878px;width:148px;height:56px;line-height:44px;border-radius:14px;background:var(--cream);border:6px solid var(--char);color:var(--char);font-size:34px;font-weight:700;text-align:center;overflow:hidden;white-space:nowrap}
.sNow~#ban{top:146px;left:350px}`;
let seen=null;                                              // the last session's shore, so going back to it is quick

// Plays the session into #scr and #sun. o is what index.html's runStay hands over. False: not this kind of session after all.
export async function play(o){const s=o.s,ev=sunEvent(o),face=facing(o,ev),$=i=>document.getElementById(i);
 const land=seen&&seen.s===s?seen.land:await findShore(o,face);if(!land||!o.alive())return false;seen={s,land};
 const at=places(land),box=$('sun'),cv=document.createElement('canvas');let sc;
 try{sc=makeScene(cv,{lat:o.lat,lng:o.lon,face,land,...at,players:[{colour:'#8650CC',bright:'#BC98F2'},{colour:'#2FA0D8',bright:'#6CCBF7'}]})}catch(e){return false}
 if(!$('sunCss')){const c=document.createElement('style');c.id='sunCss';c.textContent=CSS;document.head.appendChild(c)}
 box.innerHTML='';box.appendChild(cv);const q=strip(o,ev),A=o.names,esc=o.esc;
 $('scr').innerHTML=`${[0,1].map(w=>`<b class="sTag b${w}" id="g${w}">${esc(A[w])}</b>`).join('')}<div class="sNow"><b id="clk"></b><span id="til"></span></div><div class="board sLow">${q.h}</div>${[0,1].map(w=>`<div class="sDisc b${w}" style="${w?'right':'left'}:20px" id="d${w}">0</div><div class="sPlate" style="${w?'right':'left'}:30px;${A[w].length>7?`font-size:${Math.floor(34*7/A[w].length)}px`:''}">${esc(A[w])}</div>`).join('')}<div id="ban"></div><div id="pic"></div>`;
 // as many dots as the screen shows, fewer if it can't keep up
 let ease=1,W=0;const fit=()=>{const f=$('fit').getBoundingClientRect(),k=f.width/1920||1,w=Math.round(Math.min(2720,Math.max(1920,innerWidth/k))),h=Math.round(Math.min(1480,Math.max(1080,document.body.classList.contains('tall')?1080:innerHeight/k)));W=w;
  cv.style.cssText=`width:${w}px;height:${h}px;left:${(1920-w)/2}px;top:${(1080-h)/2}px`;sc.size(w,h,Math.min(1,Math.max(.35,k*Math.min(2,devicePixelRatio||1)))*ease);
  [0,1].forEach(i=>{const[x,y]=sc.headAt(i);$('g'+i).style.left=x*w-(w-1920)/2-96+'px';$('g'+i).style.top=y*h-(h-1080)/2-6+'px'})};
 addEventListener('resize',fit);fit();
 const E=[...s.C.map(c=>({t:c.t,c})),...s.F.map(f=>({t:f.t,f}))].sort((a,b)=>a.t-b.t),P=s.P,got=[[],[]],queue=[];let ei=0,now=o.t0,T=0,last=0,slow=0,stop=null,over=false;
 const load=i=>{const e=E.slice(i).find(e=>e.f);if(e)e.f.l.forEach(p=>{if(!p.img){p.img=new Image();p.img.onerror=()=>{p.bad=1};p.img.src=p.url}})};
 const hit=c=>{got[c.w].push(c.t);if(o.calm)return;sc.catch(c.w,T);$('ban').innerHTML=`<span class="b${c.w}">${esc(A[c.w])}! ${got[0].length}–${got[1].length}</span>`;o.whistle()};
 const photo=p=>{const e=$('pic');if(p.bad||!p.img||!p.img.naturalWidth){e.innerHTML='';return false}const w=p.img.naturalWidth,h=p.img.naturalHeight,k=Math.min(1240/w,580/h),pw=Math.round(w*k),ph=Math.round(h*k),x=864-pw/2,y=430-ph/2;
  e.innerHTML=`<figure style="left:${x}px;top:${y}px;width:${pw+20}px;height:${ph+20}px;transform-origin:${parseFloat($('g0').style.left)-x}px ${parseFloat($('g0').style.top)-y}px"><figcaption>${o.clock(p.at)}</figcaption></figure>`;e.firstChild.prepend(p.img);o.click();return true};
 const next=()=>{stop=queue.shift()||null;if(stop&&stop.on()===false)next()};
 const meet=e=>{if(e.c)queue.push({s:o.FISH_S,on:()=>hit(e.c)});else{e.f.l.forEach(p=>queue.push({s:o.PHOTO_S,on:()=>photo(p),off:()=>{$('pic').innerHTML=''}}));load(ei+1)}};
 const about=()=>{if(!ev)return'';const d=Math.round((ev.t-now)/5)*5,m=Math.abs(d),t=m<60?m+' min':Math.floor(m/60)+' h'+(m%60?' '+m%60+' min':'');return m>180?'':d>0?`${ev.name} in ${t}`:d===0?ev.name:`${t} after ${ev.name.toLowerCase()}`};
 const draw=()=>{[0,1].forEach(w=>{const f=w?3:-3;let p=`M${q.X(o.t0)},${q.Y(0)+f}`;got[w].forEach((t,n)=>{p+=`H${q.X(t)}V${q.Y(n+1)+f}`});p+=`H${q.X(now)}`;$('r'+w).setAttribute('d',p);$('o'+w).setAttribute('d',p);$('d'+w).textContent=got[w].length});
  $('ph').setAttribute('x1',q.X(now));$('ph').setAttribute('x2',q.X(now));$('todo').setAttribute('x',q.X(now));$('todo').setAttribute('width',Math.max(0,q.X(o.t1)+14-q.X(now)));$('clk').textContent=o.clock(now);$('til').textContent=about();sc.draw(o.ms(now),T)};
 const step=dt=>{T+=dt;if(!o.paused()){if(stop){stop.s-=dt;if(stop.s<=0){if(stop.off)stop.off();next()}}
   else if(!over){let i=0;while(i<P.length-1&&P[i+1].t<=now)i++;now+=dt*o.DRIVE_X/60;if(i+1<P.length&&P[i+1].m==='g')now=Math.max(now,P[i+1].t);// the logger was off
    if(ei<E.length&&E[ei].t<=now){now=E[ei].t;meet(E[ei++]);next()}else if(now>=o.t1){now=o.t1;over=true;o.end()}}}draw()};
 const go=ts=>{if(!cv.isConnected||!o.alive()){removeEventListener('resize',fit);sc.gone();return}const dt=last?(ts-last)/1000:0;last=ts;
  slow=dt>.042?slow+1:Math.max(0,slow-1);if(slow>45&&ease>.5){ease*=.75;slow=0;fit()}step(Math.min(.25,dt));requestAnimationFrame(go)};
 s.rocks={ev:ev&&ev.t<o.t1?ev:null};
 if(o.calm){s.C.forEach(hit);now=o.t1;draw();o.end();requestAnimationFrame(function idle(){if(cv.isConnected&&o.alive())requestAnimationFrame(idle);else sc.gone()});return true}
 load(0);queue.push({s:o.INTRO_S,on:()=>{o.intro();$('ban').innerHTML=`<span class="vs"><i class="b0">${esc(A[0])}</i> v <i class="b1">${esc(A[1])}</i></span>`}});next();requestAnimationFrame(go);
 play.at=t=>{now=t;while(ei<E.length&&E[ei].t<t){if(E[ei].c)got[E[ei].c.w].push(E[ei].t);ei++}queue.length=0;stop=null;$('ban').innerHTML=''};
 return true}
