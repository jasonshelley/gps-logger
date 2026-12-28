// Where the sun and moon really are, from a time and a place. No network needed.
// Standard low-precision formulas (Astronomical Almanac / Meeus), good to about 0.1 degree for the sun and 0.5 for the moon.
const R=Math.PI/180,OBL=23.4397*R;
const day=ms=>ms/864e5+2440587.5-2451545;
const ra=(l,b)=>Math.atan2(Math.sin(l)*Math.cos(OBL)-Math.tan(b)*Math.sin(OBL),Math.cos(l));
const dec=(l,b)=>Math.asin(Math.sin(b)*Math.cos(OBL)+Math.cos(b)*Math.sin(OBL)*Math.sin(l));
// azimuth clockwise from north and height above the horizon, both in degrees
function look(d,lat,lng,l,b){const H=(280.16+360.9856235*d+lng)*R-ra(l,b),e=dec(l,b),p=lat*R;
 const alt=Math.asin(Math.sin(p)*Math.sin(e)+Math.cos(p)*Math.cos(e)*Math.cos(H));
 const az=Math.atan2(Math.sin(H),Math.cos(H)*Math.sin(p)-Math.tan(e)*Math.cos(p));
 return{alt:alt/R,az:((az/R+180)%360+360)%360}}
export function sunAt(ms,lat,lng){const d=day(ms),M=(357.5291+.98560028*d)*R;
 const l=M+(1.9148*Math.sin(M)+.02*Math.sin(2*M)+.0003*Math.sin(3*M)+102.9372)*R+Math.PI;return look(d,lat,lng,l,0)}
export function moonAt(ms,lat,lng){const d=day(ms),L=(218.316+13.176396*d)*R,M=(134.963+13.064993*d)*R,F=(93.272+13.22935*d)*R;
 return look(d,lat,lng,L+6.289*R*Math.sin(M),5.128*R*Math.sin(F))}
// the moment in [a,b] the sun drops past a height (sunset is -0.833), or null if it never does
export function sunDown(a,b,lat,lng,h=-.833){const f=t=>sunAt(t,lat,lng).alt-h;for(let t=a;t<b;t+=6e5){let x=t,y=Math.min(b,t+6e5);
  if(f(x)>0&&f(y)<=0){for(let i=0;i<30;i++){const m=(x+y)/2;f(m)>0?x=m:y=m}return x}}return null}
