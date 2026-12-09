A='/tmp/wd/'
FONT="@font-face{font-family:F;src:url(file:///home/user/gps-logger/app/assets/fonts/Fredoka.ttf);font-weight:100 900}"
opts={
 'A':dict(tile='A_honey',edge='#4A2A12',shadow='#2A170A',text='#FFF4DC',outline='#4A2A12',sub='#FFE7B8'),
 'B':dict(tile='B_drift',edge='#3E3A33',shadow='#24211C',text='#FFFFFF',outline='#2B3440',sub='#F2F4F6'),
 'C':dict(tile='C_painted',edge='#0A1220',shadow='#060B14',text='#FFD24D',outline='#0A1220',sub='#F4F6F8'),
 'D':dict(tile='D_redgum',edge='#2E120A',shadow='#1A0905',text='#FFF4DC',outline='#2E120A',sub='#FFE2CC'),
}
for k,o in opts.items():
    ol=o['outline']
    sh=",".join(f"{x}px {y}px 0 {ol}" for x in (-2,-1,0,1,2) for y in (-2,-1,0,1,2) if (x,y)!=(0,0))
    html=f"""<!doctype html><meta charset=utf-8><style>{FONT}*{{margin:0;box-sizing:border-box}}body{{width:172px;height:320px;overflow:hidden;font-family:F;font-weight:700;background:url({A}catches.png)}}
.sign{{position:absolute;left:13px;top:34px;width:146px;height:122px;border:2px solid {o['edge']};border-radius:6px;background:url({A}{o['tile']}.png);image-rendering:pixelated;box-shadow:0 3px 0 {o['shadow']}}}
.t{{position:absolute;top:6px;left:0;right:0;text-align:center;font-size:24px;color:{o['text']};text-shadow:{sh}}}
.coin{{position:absolute;left:8px;top:44px;width:44px;height:44px;border-radius:22px;background:#FFD24D;border:3px solid #16324A;box-shadow:0 3px 0 #0A1220;display:flex;align-items:center;justify-content:center}}
.coin img{{width:26px;height:26px}}
.n{{position:absolute;left:58px;top:46px;font-size:16px;color:{o['text']};text-shadow:{sh.replace('2px','1px')}}}
.s{{position:absolute;left:58px;top:68px;font-size:12px;line-height:14px;color:{o['sub']};text-shadow:{sh.replace('2px','1px')}}}
</style><div class=sign><div class=t>CATCH!</div><div class=coin><img src='/tmp/aw/sym_navy_1.png'></div><div class=n>HOT SPOT</div><div class=s>3 FISH ON<br>ONE DRIFT</div></div>"""
    open(A+'s_'+k+'.html','w').write(html)
