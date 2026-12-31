import sys, cv2, numpy as np
sys.path.insert(0, '/home/user/gps-logger/tools')
import convert_backgrounds as cb
src = '/home/user/gps-logger/assets/backgrounds/evening.jpg'
im = cv2.imread(src)
H, W = im.shape[:2]
jt, jb = cb.SOURCES['evening']['jetty']

def shift(region, dh=0, ds=1.0, dv=1.0, only=None):
    hsv = cv2.cvtColor(region, cv2.COLOR_BGR2HSV).astype(np.float32)
    h, s, v = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    mask = np.ones_like(h, bool) if only is None else only(h, s, v)
    h[mask] = (h[mask] + dh) % 180
    s[mask] = np.clip(s[mask] * ds, 0, 255)
    v[mask] = np.clip(v[mask] * dv, 0, 255)
    return cv2.cvtColor(hsv.astype(np.uint8), cv2.COLOR_HSV2BGR)

warm = lambda h, s, v: ((h < 25) | (h > 165)) & (s > 60)   # reds and oranges, not the trees or reeds

variants = {}
# A: Matt's half moves from red to the same orange-gold sunset as Jase's sky.
a = im.copy(); a[jb:] = shift(a[jb:], dh=9, ds=0.9, dv=1.05, only=warm); variants['A'] = a
# B: both halves to one golden hour: A, plus Jase's sky a touch deeper and warmer.
b = a.copy(); b[:jt] = shift(b[:jt], dh=-2, ds=1.15, dv=0.97, only=warm); variants['B'] = b
# C: later dusk: both halves deeper orange, a bit darker, Matt's water amber.
c = im.copy()
c[:jt] = shift(c[:jt], dh=-3, ds=1.25, dv=0.9, only=warm)
c[:jt] = shift(c[:jt], dh=0, ds=0.9, dv=0.85, only=lambda h, s, v: (h > 70) & (h < 110))  # teal water darker
c[jb:] = shift(c[jb:], dh=6, ds=1.0, dv=0.95, only=warm)
variants['C'] = c
variants['0'] = im.copy()
for k, img in variants.items():
    p = f'/tmp/eve/evening_{k}.jpg'
    cv2.imwrite(p, img, [cv2.IMWRITE_JPEG_QUALITY, 95])
    small, pills, jetty, colours = cb.convert('evening', p)
    cv2.imwrite(f'/tmp/eve/page_{k}.png', small)
    print(k, pills, jetty, colours)
