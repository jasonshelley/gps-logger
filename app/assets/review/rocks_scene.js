// The TV review's fishing-in-one-place scene (docs/tv-review.md): the real shoreline as a cartoon in 3D,
// lit by a sun and moon that sit where they really were. rocks.js says where the shore is and when.
// Everything is in metres. The camera looks to compass bearing `face`; x is right, y up, -z away from us.
// The map has no heights, so how the rocks, grass and trees rise from the shoreline is made up.
import * as THREE from './three.module.min.js';
import {sunAt,moonAt} from './rocks_sky.js';
const R=Math.PI/180,mix=(a,b,t)=>a+(b-a)*t,cl=(x,a=0,b=1)=>Math.min(b,Math.max(a,x)),ss=(a,b,x)=>{const t=cl((x-a)/(b-a));return t*t*(3-2*t)};

// the light, by the sun's height in degrees: overhead sky, sky at the horizon, glow round the sun, sunlight, its strength, fill light, its strength, deep water
const LIGHT=[
 [ 70,'#2F8FDC','#C4E8F5','#FFF6D8','#FFF7E4',1.7,'#C6E2F2',1.15,'#1C86C4'],
 [ 40,'#3594DD','#C2E7F5','#FFF5CE','#FFF5DC',2.1,'#C2E1F2',1.3,'#1C86C4'],
 [ 26,'#3F9BE0','#BFE6F5','#FFF3C4','#FFF2D2',3.0,'#BFE0F2',1.5,'#1C86C4'],
 [ 14,'#4596DA','#D5E6E2','#FFE7A0','#FFE6B0',3.8,'#BFD8EA',1.35,'#1D7FB8'],
 [  7,'#4C86C6','#F4DDB0','#FFC861','#FFC877',5.6,'#B4C2DE',1.2,'#2272A6'],
 [  2,'#5272B0','#FBBE84','#FF8A2E','#FF9C48',8.5,'#A5A8D2',1.1,'#2A5E92'],
 [ -1,'#46599A','#F79A76','#FF6F3A','#FF7A3C',8,'#9091C6',1.1,'#2A4A80'],
 [ -4,'#2E3F7C','#D47C86','#F2623F','#FF7A3C',0,'#7379B8',1.0,'#20386C'],
 [ -8,'#182658','#6C5A8E','#B84F62','#FF7A3C',0,'#5562A4',.92,'#152A56'],
 [-13,'#0D183C','#25346A','#4A3F70','#FF7A3C',0,'#4A5A9C',.85,'#0E1E42'],
 [-18,'#0A1230','#16224C','#1C2850','#FF7A3C',0,'#465698',.82,'#0B1838']].map(k=>k.map((v,i)=>typeof v==='string'?new THREE.Color(v):v));
function light(alt){let i=0;while(i<LIGHT.length-2&&alt<LIGHT[i+1][0])i++;const a=LIGHT[i],b=LIGHT[i+1],t=cl((a[0]-alt)/(a[0]-b[0]));
 return a.map((v,j)=>v.isColor?v.clone().lerp(b[j],t):mix(v,b[j],t))}
// the same colours for the strip along the bottom of the screen
export const skyCss=alt=>{const l=light(alt);return'#'+l[2].clone().lerp(l[1],.35).getHexString()};

// ---------------------------------------------------------------- the made-up shore
const fr=x=>x-Math.floor(x),hash=(x,y)=>fr(Math.sin(x*127.1+y*311.7)*43758.5453);
function noise(x,y){const i=Math.floor(x),j=Math.floor(y),u=ss(0,1,x-i),v=ss(0,1,y-j);return mix(mix(hash(i,j),hash(i+1,j),u),mix(hash(i,j+1),hash(i+1,j+1),u),v)*2-1}
// land.inside(x,z): metres in from the shoreline, minus = out in the water. The land behind the anglers stays low
// enough that the sun is seen to set, and what's between them and the camera stays out of the way.
function ground(land,men){const near=(x,z)=>Math.min(...men.map(m=>Math.hypot(x-m[0],z-m[1])));
 const inside=(x,z)=>{const d=land.inside(x,z),k=ss(4,14,near(x,z));return d+k*(noise(x/9,z/9)*1.5+noise(x/3.6,z/3.6)*.8)};
 const height=(x,z,d=inside(x,z))=>{if(d<0)return Math.max(-5,d*.75);
  let h=ss(0,1.6,d)*1.7+ss(4.6,5.6,d)*1.1+ss(8.4,9.6,d)*1.3;                 // rock shelves, in steps
  h+=ss(12,70,d)*(8+noise(x/38,z/38)*4)*ss(-6,-60,z);h+=noise(x/2.3,z/2.3)*.22;
  return z>-8?Math.min(h,4.4):h};
 return{inside,height}}

const SKY=`uniform vec3 zen,hor,glow,sunDir,moonDir;uniform float amt,night;
vec3 skyAt(vec3 d){float y=max(d.y,0.);vec3 c=mix(hor,zen,pow(clamp(y*1.9,0.,1.),.62));
 vec2 a=normalize(d.xz+1e-5),b=normalize(sunDir.xz+1e-5);float w=max(dot(a,b),0.);
 c=mix(c,glow,amt*pow(w,7.)*exp(-y*5.5)*.85);
 float s=max(dot(d,normalize(vec3(sunDir.x,max(sunDir.y,-.02),sunDir.z))),0.);return c+glow*amt*.28*pow(s,60.);}`;

export function makeScene(canvas,o){
 const land=o.land,GRASS=new THREE.Color('#8CC862'),AREA=land.area,{inside,height}=ground(o.land,o.stand);
 const gl=new THREE.WebGLRenderer({canvas,antialias:true,powerPreference:'high-performance'});gl.shadowMap.enabled=true;gl.shadowMap.type=THREE.PCFSoftShadowMap;
 const sc=new THREE.Scene(),cam=new THREE.PerspectiveCamera(46,16/9,1,4000);cam.position.set(0,27,86);cam.rotation.x=-7.2*R;cam.updateMatrixWorld();
 const U={zen:{value:new THREE.Color()},hor:{value:new THREE.Color()},glow:{value:new THREE.Color()},deep:{value:new THREE.Color()},sunCol:{value:new THREE.Color()},sunDir:{value:new THREE.Vector3()},moonDir:{value:new THREE.Vector3()},amt:{value:1},night:{value:0},time:{value:0}};
 // sky, with the sun, the moon and the stars
 const sky=new THREE.Mesh(new THREE.SphereGeometry(3000,48,32),new THREE.ShaderMaterial({uniforms:U,side:THREE.BackSide,depthWrite:false,vertexShader:`varying vec3 d;void main(){d=position;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}`,fragmentShader:`varying vec3 d;uniform float time;${SKY}
 float h(vec3 p){return fract(sin(dot(p,vec3(12.99,78.23,37.72)))*43758.5453);}
 float h2(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
 float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+vec2(1,0)),f.x),mix(h2(i+vec2(0,1)),h2(i+vec2(1,1)),f.x),f.y);}
 void main(){vec3 v=normalize(d);vec3 c=skyAt(v);
  // thin streaks of cloud that catch the last light
  float az=atan(v.x,-v.z),st=n(vec2(az*7.+3.,v.y*62.))*.6+n(vec2(az*17.,v.y*130.+9.))*.4;float band=smoothstep(.04,.09,v.y)*smoothstep(.30,.16,v.y);
  c=mix(c,mix(hor,glow,.35+.4*amt)*1.06,smoothstep(.60,.70,st)*band*.34*(1.-.75*night));
  // the sun: a disc three degrees wide
  float a=degrees(acos(clamp(dot(v,sunDir),-1.,1.)));vec3 sun=mix(vec3(1.,.66,.20),vec3(1.,.95,.72),smoothstep(-.02,.20,sunDir.y));
  c=mix(c,sun,smoothstep(1.56,1.48,a));c=mix(c,sun,.45*smoothstep(4.6,1.5,a)*step(1.5,a));
  // stars
  vec3 q=v*150.,id=floor(q);float r=h(id);vec3 ctr=id+.5;float tw=.75+.25*sin(time*1.3+r*900.);c+=vec3(.9,.93,1.)*step(.9885,r)*smoothstep(.34,.05,length(q-ctr))*night*night*tw*smoothstep(.03,.12,v.y);
  // the moon: lit from the side the sun is on
  float m=degrees(acos(clamp(dot(v,moonDir),-1.,1.)));if(m<1.35){vec3 rt=normalize(cross(vec3(0,1,0),moonDir)),up=cross(moonDir,rt);vec2 p=vec2(dot(v,rt),dot(v,up))/sin(radians(1.3));float rr=min(dot(p,p),1.);vec3 nn=rt*p.x+up*p.y-moonDir*sqrt(1.-rr);
   float lit=smoothstep(-.02,.08,dot(nn,sunDir)),vis=.25+.75*smoothstep(0.,.5,night);c=mix(c,mix(c+vec3(.03,.035,.05)*night,vec3(1.,.97,.86),lit),smoothstep(1.32,1.24,m)*vis);}
  gl_FragColor=vec4(c,1.);
  #include <colorspace_fragment>
 }`}));sc.add(sky);
 // shoreline, baked so the water knows how far it is from the rocks
 const N=1024,half=new Uint16Array(N*N);for(let j=0;j<N;j++)for(let i=0;i<N;i++)half[j*N+i]=THREE.DataUtils.toHalfFloat(cl(inside(AREA.x0+(i+.5)/N*AREA.w,AREA.z0+(j+.5)/N*AREA.h),-60,60));
 const shore=new THREE.DataTexture(half,N,N,THREE.RedFormat,THREE.HalfFloatType);shore.minFilter=shore.magFilter=THREE.LinearFilter;shore.needsUpdate=true;
 const wu={...U,shore:{value:shore},rings:{value:[0,1,2,3].map(()=>new THREE.Vector4(0,0,-1,0))}};
 const water=new THREE.Mesh(new THREE.PlaneGeometry(7000,7000).rotateX(-Math.PI/2),new THREE.ShaderMaterial({uniforms:wu,vertexShader:`varying vec3 p;void main(){vec4 w=modelMatrix*vec4(position,1.);p=w.xyz;gl_Position=projectionMatrix*viewMatrix*w;}`,fragmentShader:`varying vec3 p;uniform sampler2D shore;uniform vec3 deep,sunCol;uniform float time;uniform vec4 rings[4];${SKY}
 float h2(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
 float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+vec2(1,0)),f.x),mix(h2(i+vec2(0,1)),h2(i+vec2(1,1)),f.x),f.y);}
 float wv(vec2 q){return n(q*vec2(.10,.24)+vec2(time*.10,time*.22))+.55*n(q*vec2(.27,.62)-vec2(time*.17,-time*.30))+.25*n(q*vec2(.8,1.7)+time*.5);}
 void main(){vec2 q=p.xz;vec3 V=normalize(p-cameraPosition);float far=length(p-cameraPosition);float e=.35+far*.004;
  float a=wv(q),bx=wv(q+vec2(e,0.)),bz=wv(q+vec2(0.,e));float k=mix(.55,.16,smoothstep(60.,900.,far));vec3 nn=normalize(vec3((a-bx)/e*k,1.,(a-bz)/e*k));
  vec3 r=reflect(V,nn);r.y=abs(r.y);float f=.10+.80*pow(1.-max(dot(-V,nn),0.),3.2);vec3 c=mix(deep,skyAt(r),clamp(f,0.,.92));
  // the path of light under the sun, in cartoon flecks; the moon gets a faint one
  vec3 s=normalize(vec3(sunDir.x,max(sunDir.y,.012),sunDir.z));vec2 ra=normalize(r.xz),sa=normalize(s.xz);float side=acos(clamp(dot(ra,sa),-1.,1.)),up=abs(r.y-s.y);
  float path=exp(-side*side*70.)*exp(-up*up*22.);float fl=smoothstep(.46,.60,path*(.45+.62*a));c=mix(c,sunCol*1.05,fl*amt*smoothstep(-.035,.02,sunDir.y)*.9);
  vec3 ms=normalize(moonDir);float mp=exp(-pow(acos(clamp(dot(ra,normalize(ms.xz)),-1.,1.)),2.)*160.)*exp(-pow(r.y-ms.y,2.)*26.);c+=vec3(.55,.6,.7)*smoothstep(.55,.75,mp*(.4+.6*a))*night*.30*step(0.,moonDir.y);
  // foam and shallows round the rocks, like the white shoreline on the map
  vec2 uv=(q-vec2(${AREA.x0.toFixed(1)},${AREA.z0.toFixed(1)}))/vec2(${AREA.w.toFixed(1)},${AREA.h.toFixed(1)});vec3 br=hor*.45+deep*.5+vec3(.10);if(uv.x>0.&&uv.x<1.&&uv.y>0.&&uv.y<1.){float d=-texture2D(shore,uv).r;float sw=.5+.5*sin(time*.9+n(q*.09)*5.);
   c=mix(c,c*.6+vec3(.04,.22,.24)*(.25+.75*(1.-night)),smoothstep(9.,1.,d)*.55);
   float w1=1.1+sw*1.3+n(q*.6+time*.2)*.9;float foam=smoothstep(w1,w1-.35,d)+.6*smoothstep(.5,.2,abs(d-w1-2.4-sw))*step(.45,n(q*.35-time*.1));vec3 fc=mix(vec3(1.),br*1.5,.45+.4*night);c=mix(c,fc,clamp(foam,0.,1.)*mix(.95,.6,night));}
  // rings where a fish came out
  for(int i=0;i<4;i++){vec4 g=rings[i];if(g.z<0.)continue;float l=length(q-g.xy);for(int j=0;j<3;j++){float rr=(g.z-float(j)*.45)*4.2;if(rr>0.)c=mix(c,vec3(1.),smoothstep(.55,.15,abs(l-rr))*max(0.,1.-g.z/2.8)*.85);}}
  c=mix(c,hor,smoothstep(900.,3200.,far)*.55);
  gl_FragColor=vec4(c,1.);
  #include <colorspace_fragment>
 }`}));sc.add(water);
 // The far shore: land.far(bearing in degrees off the middle, metres away) says where there is any. Flat ground out
 // to the horizon, with a low ridge along the back of it.
 const farMat=new THREE.MeshBasicMaterial({side:THREE.DoubleSide}),flatMat=new THREE.MeshBasicMaterial({side:THREE.DoubleSide});{
  const RINGS=[700,850,1000,1200,1450,1750,2100,2600,3200,4000,5000,6300,8000,10000,12500,16000],AZ=[];for(let a=-56;a<=56;a+=.7)AZ.push(a);
  const has=AZ.map(a=>RINGS.map(d=>land.far(a,d)));
  // beyond 2.5 km everything is drawn nearer, inside the sky, keeping its place on the screen
  const at=(a,d,h)=>{const k=Math.min(1,2500/d),x=Math.sin(a*R)*d,z=-Math.cos(a*R)*d;return[x*k,27+(h-27)*k,86+(z-86)*k]},fp=[],rp=[];
  const tri=(o,p,q,r)=>o.push(...p,...q,...r);
  // the ridge stands at the furthest land on each bearing
  const back=AZ.map((q,i)=>{let j=RINGS.length-1;while(j>0&&!has[i][j])j--;return j}),hi=(q,i)=>{const d=RINGS[back[i]],n=[-3,-2,-1,0,1,2,3].filter(k=>back[i+k]>0).length/7;return(d*.011+9+noise(q/3.1,4.4)*d*.005+noise(q*1.1,7)*d*.002)*ss(.35,1,n)};
  AZ.slice(1).forEach((a,i)=>{const b=AZ[i];
   RINGS.slice(1).forEach((d,j)=>{if(!has[i][j]||!has[i+1][j]||!has[i][j+1]&&!has[i+1][j+1])return;const e=RINGS[j];tri(fp,at(b,e,2),at(a,e,2),at(b,d,2));tri(fp,at(a,e,2),at(a,d,2),at(b,d,2))});
   if(back[i]>0&&back[i+1]>0){const d=RINGS[back[i]],e=RINGS[back[i+1]];tri(rp,at(b,d,0),at(a,e,0),at(b,d,hi(b,i)));tri(rp,at(a,e,0),at(a,e,hi(a,i+1)),at(b,d,hi(b,i)))}});
  [[fp,flatMat],[rp,farMat]].forEach(([p,m])=>{const g=new THREE.BufferGeometry();g.setAttribute('position',new THREE.Float32BufferAttribute(p,3));const e=new THREE.Mesh(g,m);e.frustumCulled=false;sc.add(e)})}
 // land: flat-coloured facets in the colours of the review's map
 const NX=270,NZ=230,warp=(u,n,mid,fine,lo,hi)=>{const t=u/n*2-1,a=Math.abs(t),L=fine*n/2,side=t<0?mid-lo:hi-mid;return mid+Math.sign(t)*(a*L+Math.max(0,side-L)*a**4)},pos=[],col=[],H=[],nx=NX,nz=NZ;
 for(let j=0;j<=nz;j++)for(let i=0;i<=nx;i++){const x=warp(i,nx,0,1.05,AREA.x0,AREA.x0+AREA.w)+noise(i*.9,j*.9)*.3,z=warp(j,nz,-20,.9,AREA.z0,AREA.z0+AREA.h)+noise(i*.9+40,j*.9)*.3;H.push([x,height(x,z),z])}
 const PAL={wet:new THREE.Color('#7B6A5C'),low:new THREE.Color('#B79C7E'),rock:new THREE.Color('#D8BE96'),top:new THREE.Color('#E6D0A4'),grass:new THREE.Color('#9BD770'),wood:new THREE.Color('#6FBF4A')},tmp=new THREE.Color();
 const face=(a,b,c)=>{if(Math.max(a[1],b[1],c[1])<-2.5)return;const y=(a[1]+b[1]+c[1])/3,x=(a[0]+b[0]+c[0])/3,z=(a[2]+b[2]+c[2])/3,st=Math.max(a[1],b[1],c[1])-Math.min(a[1],b[1],c[1]),j=noise(x/5,z/5)+hash(x,z)*.5;
  let k=y<.55?PAL.wet:y<1.5||st>1.1?PAL.low:y<3?PAL.rock:PAL.top;if(y>3.55+j*.3&&(st<1.5||z<-110)&&inside(x,z)>13)k=noise(x/11,z/11)>.05?PAL.wood:PAL.grass;tmp.copy(k).multiplyScalar(.95+hash(z,x)*.1);for(const q of[a,b,c]){pos.push(...q);col.push(tmp.r,tmp.g,tmp.b)}};
 for(let j=0;j<nz;j++)for(let i=0;i<nx;i++){const a=H[j*(nx+1)+i],b=H[j*(nx+1)+i+1],c=H[(j+1)*(nx+1)+i],d=H[(j+1)*(nx+1)+i+1];face(a,c,b);face(b,c,d)}
 const lg=new THREE.BufferGeometry();lg.setAttribute('position',new THREE.Float32BufferAttribute(pos,3));lg.setAttribute('color',new THREE.Float32BufferAttribute(col,3));lg.computeVertexNormals();
 const add=(m,p=sc)=>{m.castShadow=m.receiveShadow=true;p.add(m);return m};add(new THREE.Mesh(lg,new THREE.MeshLambertMaterial({vertexColors:true,side:THREE.DoubleSide})));
 const mat=c=>new THREE.MeshLambertMaterial({color:c,flatShading:true});
 // boulders and trees: the things that throw long shadows
 const bg=new THREE.IcosahedronGeometry(1,1),bp=bg.attributes.position;for(let i=0;i<bp.count;i++){const v=new THREE.Vector3().fromBufferAttribute(bp,i),s=.82+.36*hash(Math.round(v.x*9)+3,Math.round(v.y*9)*7+Math.round(v.z*9));bp.setXYZ(i,v.x*s,v.y*s*.8,v.z*s)}bg.computeVertexNormals();
 const rock=mat('#CDB28A');for(let i=0,n=0;i<900&&n<46;i++){const x=-110+hash(i,5)*220,z=18-hash(i,6)*130,d=inside(x,z),s=(d<0?1.6:1)*(.9+hash(i,7)*1.7);
  if(d>7||d<(z<-12?-4:-1.5)||d<0&&hash(i,8)>.35||o.stand.concat(o.cast).some(m=>Math.hypot(x-m[0],z-m[1])<6+s)||o.stand.some((m,w)=>Math.abs((x-m[0])*(o.cast[w][1]-m[1])-(z-m[1])*(o.cast[w][0]-m[0]))<30&&Math.hypot(x-m[0],z-m[1])<26&&d<1))continue;
  n++;const m=add(new THREE.Mesh(bg,rock));m.position.set(x,Math.max(-.2,height(x,z))+s*.35,z);m.scale.setScalar(s);m.rotation.y=i*2.1}
 const tr=mat('#6B4A34'),lf=[mat('#4FA544'),mat('#63B84C')],tg=new THREE.CylinderGeometry(.35,.55,5,6).translate(0,2.5,0);
 for(let i=0,n=0;i<900&&n<70;i++){const far=Math.pow(hash(i,2),1.6)*330,z=-30-far,x=(hash(i,1)*2-1)*(80+far*.62);if(inside(x,z)<14||noise(x/26,z/26)<-.15||o.stand.some(m=>Math.abs(x/(86-z)-m[0]/(86-m[1]))<.09&&far<60))continue;n++;const g=new THREE.Group(),s=.6+hash(i,3)*.45;add(new THREE.Mesh(tg,tr),g);[[0,6.4,0,2.9],[1.9,5.3,.6,2],[-1.7,5.6,-.5,2.1]].forEach(([a,b,c,r],k)=>{const m=add(new THREE.Mesh(bg,lf[(i+k)%2]),g);m.position.set(a,b,c);m.scale.setScalar(r)});g.position.set(x,height(x,z)-.2,z);g.scale.setScalar(s);g.rotation.y=i;sc.add(g)}
 // the two anglers, drawn three times life size so they read from the couch
 const skin=mat('#E8B58E'),dark=mat('#2B3A44'),hat=mat('#F8F1D4'),cyl=(a,b,h,n=8)=>new THREE.CylinderGeometry(a,b,h,n);
 const men=o.players.map((pl,w)=>{const g=new THREE.Group(),[x,z]=o.stand[w],shirt=mat(pl.colour);shirt.emissive.set(pl.colour);g.position.set(x,Math.max(.6,height(x,z))-.1,z);g.scale.setScalar(3.1);
  [-.16,.16].forEach(a=>{const m=add(new THREE.Mesh(cyl(.12,.13,.8),dark),g);m.position.set(a,.4,0)});
  const b=add(new THREE.Mesh(cyl(.3,.26,.72,10),shirt),g);b.position.y=1.12;const hd=add(new THREE.Mesh(new THREE.SphereGeometry(.21,12,10),skin),g);hd.position.y=1.68;
  const br=add(new THREE.Mesh(cyl(.36,.36,.05,14),hat),g);br.position.y=1.79;const cr=add(new THREE.Mesh(cyl(.17,.21,.17,12),hat),g);cr.position.y=1.89;
  const lamp=new THREE.Mesh(new THREE.SphereGeometry(.075,8,8),new THREE.MeshBasicMaterial({color:'#FFF6D0'}));lamp.position.set(0,1.75,.3);g.add(lamp);
  // arms and rod swing together
  const arm=new THREE.Group();arm.position.set(0,1.32,.1);[-.27,.27].forEach(a=>{const m=add(new THREE.Mesh(cyl(.075,.075,.6),shirt),arm);m.position.set(a*.75,-.02,.26);m.rotation.set(Math.PI/2,0,-a*.9)});
  const pts=Array.from({length:9},()=>new THREE.Vector3()),rod=[];for(let i=0;i<8;i++){const m=new THREE.Mesh(cyl(1,1,1,5),dark);m.castShadow=true;arm.add(m);rod.push(m)}
  g.add(arm);g.rotation.y=Math.atan2(o.cast[w][0]-x,o.cast[w][1]-z);sc.add(g);
  const line=new THREE.Line(new THREE.BufferGeometry().setAttribute('position',new THREE.BufferAttribute(new Float32Array(39),3)),new THREE.LineBasicMaterial({color:'#fff',transparent:true,opacity:.75}));line.frustumCulled=false;sc.add(line);
  const spot=new THREE.PointLight('#FFE3B8',0,34,1.3);spot.position.set(x+1.2,g.position.y+6.2,z+3.2);sc.add(spot);
  const cast=o.cast[w];const fl=new THREE.Mesh(new THREE.SphereGeometry(.45,10,8),new THREE.MeshBasicMaterial({color:pl.bright}));sc.add(fl);
  return{shirt,g,arm,pts,rod,line,lamp,spot,cast,fl,bend:0,head:new THREE.Vector3(x,g.position.y+6.6,z)}});
 // the fish that jumps: the logger doesn't know what it was, so it is just "a fish"
 const fs=new THREE.Shape();fs.moveTo(2.3,0);fs.quadraticCurveTo(.9,1.15,-1,.28);fs.lineTo(-2.2,1);fs.lineTo(-1.8,0);fs.lineTo(-2.2,-1);fs.lineTo(-1,-.28);fs.quadraticCurveTo(.9,-1.15,2.3,0);
 const fish=new THREE.Group(),fo=new THREE.Mesh(new THREE.ShapeGeometry(fs),new THREE.MeshBasicMaterial({color:'#14191D',side:2})),fi=new THREE.Mesh(new THREE.ShapeGeometry(fs),new THREE.MeshBasicMaterial({color:'#F8F1D4',side:2})),ey=new THREE.Mesh(new THREE.CircleGeometry(.17,12),new THREE.MeshBasicMaterial({color:'#14191D'}));
 fo.scale.set(1.16,1.34,1);fi.position.z=.03;ey.position.set(1.35,.17,.06);fish.add(fo,fi,ey);fish.scale.setScalar(1.35);fish.visible=false;sc.add(fish);
 // lights
 const sun=new THREE.DirectionalLight(),fill=new THREE.HemisphereLight(),moonL=new THREE.DirectionalLight('#9DB4FF',0);sun.castShadow=true;sun.shadow.mapSize.set(2048,2048);Object.assign(sun.shadow.camera,{left:-95,right:95,top:70,bottom:-70,near:10,far:620});sun.shadow.bias=-.0006;sun.shadow.normalBias=.35;sc.add(sun,sun.target,fill,moonL);sun.target.position.set(-32,0,-28);
 const shade=new THREE.Mesh(new THREE.PlaneGeometry(420,320).rotateX(-Math.PI/2),new THREE.ShadowMaterial({color:'#0B2A4A',opacity:.3}));shade.position.set(0,.06,-10);shade.receiveShadow=true;sc.add(shade);
 const toDir=(az,alt,v)=>{const a=(az-o.face)*R,b=alt*R;return v.set(Math.sin(a)*Math.cos(b),Math.sin(b),-Math.cos(a)*Math.cos(b))};
 const up=new THREE.Vector3(0,1,0),va=new THREE.Vector3(),vb=new THREE.Vector3();let jump=null;const rings=wu.rings.value;let ri=0;
 return{
  // the middle 1080 lines always show the same; a longer or squarer screen sees more round them
  size(w,h,r){gl.setPixelRatio(r);gl.setSize(w,h,false);cam.aspect=w/h;cam.fov=2*Math.atan(Math.tan(23*R)*h/1080)/R;cam.updateProjectionMatrix()},
  catch(w,T){jump={w,T};const g=rings[ri++%4],c=men[w].cast;g.set(c[0],c[1],0,T)},
  gone(){gl.dispose();gl.forceContextLoss()},
  // where a player's head is on the screen, 0 to 1
  headAt(w){va.copy(men[w].head).project(cam);return[(va.x+1)/2,(1-va.y)/2]},
  // ms: the moment in the session. T: seconds of screen time, for the waves.
  draw(ms,T){const s=sunAt(ms,o.lat,o.lng),m=moonAt(ms,o.lat,o.lng),l=light(s.alt),n=ss(-3,-12,s.alt);
   U.zen.value.copy(l[1]);U.hor.value.copy(l[2]);U.glow.value.copy(l[3]);U.sunCol.value.copy(l[4]).lerp(new THREE.Color('#fff'),.18);U.deep.value.copy(l[8]);U.amt.value=ss(-13,-1,s.alt)*(1-.55*ss(6,24,s.alt));U.night.value=n;U.time.value=T;
   toDir(s.az,s.alt-.67,U.sunDir.value);toDir(m.az,m.alt,U.moonDir.value);                 // -.67 so the big cartoon disc goes under at the real sunset
   toDir(s.az,Math.max(s.alt,1.6),va);sun.position.copy(sun.target.position).addScaledVector(va,300);sun.color.copy(l[4]);sun.intensity=l[5]*ss(-.9,.6,s.alt);
   fill.color.copy(l[6]);fill.groundColor.copy(l[6]).multiplyScalar(.62);fill.intensity=l[7]*1.35;shade.material.opacity=.34*ss(-.9,2,s.alt);
   toDir(m.az,Math.max(m.alt,8),va);moonL.position.copy(va);moonL.intensity=.55*n*ss(-2,3,m.alt);
   farMat.color.copy(l[2]).lerp(l[1],.62).multiplyScalar(.72);flatMat.color.copy(l[6]).multiply(GRASS).lerp(farMat.color,.45);
   const lampOn=ss(-3.2,-5.5,s.alt);
   for(const g of rings)if(g.z>=0){g.z=T-g.w;if(g.z>2.8||g.z<0)g.z=-1}
   fish.visible=false;if(jump){const t=(T-jump.T)/1.5;if(t>=0&&t<1){const a=men[jump.w],e=a.head;fish.visible=true;const k=t;fish.position.set(mix(a.cast[0],e.x+3,k),Math.sin(k*Math.PI*.86)*(o.over[jump.w]?21:13)+k*3-.8,mix(a.cast[1],e.z+4,k));const dx=e.x-a.cast[0];const q=1.7*ss(0,.12,k)*(1-ss(.9,1,k));fish.rotation.set(0,0,-cl(Math.atan2(Math.cos(k*Math.PI*.86)*34,Math.abs(dx)),-.8,.9));if(dx>0)fish.rotation.z*=-1;fish.scale.set(dx>0?q:-q,q,q)}else if(t>=1.5)jump=null}
   men.forEach((a,w)=>{const on=jump&&jump.w===w&&T-jump.T<1.4?1:0;a.bend+=(on-a.bend)*.16;const sway=Math.sin(T*.8+w*2)*.02;a.arm.rotation.x=-.12-a.bend*.35+sway;
    for(let i=0;i<9;i++){const u=i/8;a.pts[i].set(0,.05+u*1.55-u*u*(.25+a.bend*1.5),.45+u*(1.9-a.bend*.25))}
    a.rod.forEach((q,i)=>{const p=a.pts[i],r=a.pts[i+1];vb.subVectors(r,p);const L=vb.length();q.position.copy(p).addScaledVector(vb,.5);q.quaternion.setFromUnitVectors(up,vb.normalize());const th=mix(.034,.012,i/8);q.scale.set(th,L*1.04,th)});
    a.g.updateMatrixWorld(true);va.copy(a.pts[8]).applyMatrix4(a.arm.matrixWorld);const f=a.line.geometry.attributes.position,bob=Math.sin(T*1.7+w)*.12;a.fl.position.set(a.cast[0],.25+bob-a.bend*.9,a.cast[1]);for(let i=0;i<13;i++){const u=i/12;f.setXYZ(i,mix(va.x,a.cast[0],u),mix(va.y,.4,u)-Math.sin(u*Math.PI)*1.6*(1-a.bend),mix(va.z,a.cast[1],u))}f.needsUpdate=true;a.line.material.opacity=mix(.7,.3,n);
    a.shirt.emissiveIntensity=.12+.43*ss(6,-6,s.alt);a.lamp.visible=lampOn>.05;a.spot.intensity=lampOn*36});
   gl.render(sc,cam);return{sun:s,moon:m}}}}
