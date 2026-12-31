const {chromium}=require('playwright');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:172,height:320},deviceScaleFactor:1});
for(const o of 'ABCD')for(const n of ['catches','awards','session']){await p.goto('file:///tmp/oil/h_'+o+'_'+n+'.html');await p.waitForTimeout(200);await p.screenshot({path:'/tmp/oil/s_'+o+'_'+n+'.png'});}
await b.close();})();
