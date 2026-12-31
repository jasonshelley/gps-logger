import sys, cv2, numpy as np
sys.path.insert(0, '/home/user/gps-logger/tools')
import convert_backgrounds as cb
exec(open('/tmp/eve/grade.py').read().split("variants = {}")[0].split("im = cv2.imread(src)")[1].replace("H, W","_H,_W"), globals()) if False else None
src = '/home/user/gps-logger/assets/backgrounds/evening.jpg'
im = cv2.imread(src); jt, jb = cb.SOURCES['evening']['jetty']; bar = cb.SOURCES['evening']['bar']
def warm_mask(img):
    hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
    h, s = hsv[..., 0].astype(int), hsv[..., 1].astype(int)
    v = hsv[..., 2].astype(int)
    return (((h < 28) | (h > 160)) & (s > 50) & (v > 120))
def transfer(dst, ref):
    """Moves dst's warm pixels to ref's warm colours (mean and spread in Lab)."""
    md, mr = warm_mask(dst), warm_mask(ref)
    d = cv2.cvtColor(dst, cv2.COLOR_BGR2LAB).astype(np.float32)
    r = cv2.cvtColor(ref, cv2.COLOR_BGR2LAB).astype(np.float32)
    out = d.copy()
    for c in range(3):
        dm, ds = d[..., c][md].mean(), d[..., c][md].std() + 1e-3
        rm, rs = r[..., c][mr].mean(), r[..., c][mr].std()
        out[..., c][md] = (d[..., c][md] - dm) * (rs / ds) + rm
    out = np.clip(out, 0, 255).astype(np.uint8)
    return cv2.cvtColor(out, cv2.COLOR_LAB2BGR)
A = cv2.imread('/tmp/eve/evening_A.jpg')
top, bot = im[bar:jt].copy(), im[jb:].copy()
# D: one golden sunset: Jase's warm colours take on Matt's (A) gold.
d = A.copy(); d[bar:jt] = transfer(top, A[jb:])
# E: one soft peach sunset: Matt's warm colours take on Jase's peach.
e = im.copy(); e[jb:] = transfer(bot, top)
for k, img in {'D': d, 'E': e}.items():
    p = f'/tmp/eve/evening_{k}.jpg'
    cv2.imwrite(p, img, [cv2.IMWRITE_JPEG_QUALITY, 95])
    small, *_ = cb.convert('evening', p)
    cv2.imwrite(f'/tmp/eve/page_{k}.png', small)
