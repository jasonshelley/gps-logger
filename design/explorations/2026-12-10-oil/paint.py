"""Oil-paint pieces for the logger mockups. The brushwork is borrowed from Jason's
painting itself: the detail (high-pass) of a patch of its water or sky is laid
over a flat colour, so panels and medals carry the same strokes as the scene.
Edges are ragged like the end of a brush stroke."""
import math, random
import numpy as np
from PIL import Image
import cv2

SRC = cv2.imread('/home/user/gps-logger/assets/backgrounds/painted/sunset.jpg')
LUM = cv2.cvtColor(SRC, cv2.COLOR_BGR2GRAY).astype(np.float32) / 255


def hexrgb(h):
    h = h.lstrip('#'); return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float32) / 255


def detail(w, h, region='water', scale=0.5, seed=0, sigma=5, rot=False):
    """Brushwork of the painting, w x h screen pixels, mean 0."""
    rnd = random.Random(seed)
    src = cv2.resize(LUM, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    if rot:
        src = cv2.rotate(src, cv2.ROTATE_90_CLOCKWISE)
    H, W = src.shape
    y0, y1 = {'water': (0.68, 0.80), 'sky': (0.68, 0.80)}[region] if not rot else (0.1, 0.9)
    yy = int(rnd.uniform(y0, y1 - h / H) * H) if (y1 - y0) * H > h else int(y0 * H)
    xx = rnd.randint(int(W * 0.25), max(int(W * 0.25), int(W * 0.75) - w)) if W * 0.5 > w else max(0, (W - w) // 2)
    p = src[yy:yy + h, xx:xx + w]
    if p.shape != (h, w):
        p = cv2.resize(p, (w, h))
    hp = p - cv2.GaussianBlur(p, (0, 0), sigma)
    return hp / (hp.std() + 1e-6)


def soft_strokes(W, H, seed, n=None, S=4):
    """Broad, soft brush strokes, value -1..1, mostly horizontal."""
    rnd = random.Random(seed)
    c = np.zeros((H * S, W * S), np.float32)
    n = n or int(W * H / 120)
    for _ in range(n):
        x, y = rnd.uniform(-10, W), rnd.uniform(0, H)
        L, a = rnd.uniform(14, 50), rnd.uniform(-0.18, 0.18)
        w = rnd.uniform(2.5, 6)
        v = rnd.choice([-1, 1]) * rnd.uniform(0.4, 1)
        cv2.line(c, (int(x * S), int(y * S)), (int((x + L * math.cos(a)) * S), int((y + L * math.sin(a)) * S)), v, int(w * S), cv2.LINE_AA)
    c = cv2.GaussianBlur(c, (0, 0), 1.1 * S)
    c = cv2.resize(c, (W, H), interpolation=cv2.INTER_AREA)
    return c / (np.abs(c).max() + 1e-6)


def ragged_mask(w, h, pad, seed, ends=4.0, sides=1.0, S=4):
    """A rectangle whose left and right edges are the ends of brush strokes (one
    offset per stroke band, 4-7 px tall) and whose top and bottom wander gently.
    Drawn at 4x and scaled down so the edge is smooth."""
    rnd = np.random.default_rng(seed)
    W, H = (w + 2 * pad) * S, (h + 2 * pad) * S
    ys, xs = np.mgrid[0:H, 0:W].astype(np.float32) / S
    def bands():
        out = np.zeros(H, np.float32); y = 0
        while y < H:
            bh = int(rnd.uniform(4, 7) * S)
            out[y:y + bh] = rnd.uniform(0, 1) ** 1.5
            y += bh
        k = 2 * S + 1
        return np.convolve(out, np.ones(k) / k, mode='same')
    def wander(n, k):
        v = rnd.standard_normal(n + 2 * k).astype(np.float32)
        v = np.convolve(v, np.ones(k) / k, mode='same')[k:-k]
        return v / (v.std() + 1e-6)
    lft = pad + bands() * ends
    rgt = pad + w - bands() * ends
    top = pad + wander(W, 30 * S) * sides
    bot = pad + h + wander(W, 30 * S) * sides
    m = (xs > lft[:, None]) & (xs < rgt[:, None]) & (ys > top[None, :]) & (ys < bot[None, :])
    m = cv2.resize(m.astype(np.float32), (w + 2 * pad, h + 2 * pad), interpolation=cv2.INTER_AREA)
    return m


def panel(w, h, base, seed=1, amt=0.10, alpha=1.0, edge=None, light=0.0, pad=5, frame=None, region='water'):
    W, H = w + 2 * pad, h + 2 * pad
    m = ragged_mask(w, h, pad, seed, ends=0.8, sides=0.35) if frame else ragged_mask(w, h, pad, seed)
    col = np.ones((H, W, 3), np.float32) * hexrgb(base)
    d = detail(W, H, region, seed=seed)
    col = col + d[..., None] * amt * 0.35 + soft_strokes(W, H, seed + 3)[..., None] * amt * 0.6
    # soft light from the top, shade at the bottom, like a thick coat of paint
    yy = np.linspace(-1, 1, H)[:, None, None]
    col = col * (1 + light * -yy * 0.5)
    if edge is not None:  # a darker brushed edge
        inner = cv2.erode(m, np.ones((3, 3), np.uint8), iterations=2)
        ring = np.clip(m - cv2.GaussianBlur(inner, (0, 0), 0.8), 0, 1)
        col = col * (1 - ring[..., None]) + hexrgb(edge) * (1 + d[..., None] * 0.08) * ring[..., None]
    if frame is not None:
        fc, fw = frame
        inner = cv2.erode(m, np.ones((3, 3), np.uint8), iterations=fw)
        ring = np.clip(m - cv2.GaussianBlur(inner, (0, 0), 0.7), 0, 1)
        dd = detail(W, H, 'water', seed=seed + 50, sigma=2)
        g = hexrgb(fc) * (1 + dd[..., None] * 0.22) * (1 + -yy * 0.18)
        col = col * (1 - ring[..., None]) + np.clip(g, 0, 1) * ring[..., None]
        # thin dark line inside the gold, like a frame's rebate
        rin = np.clip(inner - cv2.erode(inner, np.ones((3, 3), np.uint8), iterations=1), 0, 1) * 0.7
        col = col * (1 - rin[..., None]) + hexrgb('#24180F') * rin[..., None]
    a = np.clip(m * alpha, 0, 1)
    out = np.dstack([np.clip(col, 0, 1), a])
    return Image.fromarray((out * 255 + 0.5).astype(np.uint8), 'RGBA')


def medal(size, gold='#D9A640', seed=3, rim='#3B2A20', face=None, sym=None, sym_rgb='#3B2A20'):
    pad = 3
    W = size + 2 * pad
    ys, xs = np.mgrid[0:W, 0:W].astype(np.float32)
    c = (W - 1) / 2
    ang = np.arctan2(ys - c, xs - c)
    rnd = np.random.default_rng(seed)
    # uneven radius: a hand-painted circle
    k = rnd.standard_normal(6)
    rr = size / 2 + 0.5 * sum(k[i] * np.cos((i + 2) * ang + k[i] * 3) for i in range(3)) * 0.45
    dist = np.sqrt((xs - c) ** 2 + (ys - c) ** 2)
    m = np.clip(rr - dist + 0.5, 0, 1)
    base = hexrgb(face or gold)
    # light from the top-left across the face
    lx = ((c - xs) + (c - ys)) / size
    col = base * (1 + lx[..., None] * 0.35)
    d = detail(W, W, 'sky', scale=0.7, seed=seed + 9, sigma=3)
    # curve the strokes round the coin by rotating the detail per ring
    col = col + soft_strokes(W, W, seed + 4, n=16)[..., None] * 0.09
    ring = np.clip(m - np.clip(rr - 2.4 - dist + 0.5, 0, 1), 0, 1)
    col = col * (1 - ring[..., None]) + hexrgb(rim) * (1 + d[..., None] * 0.1) * ring[..., None]
    # glint
    g = np.exp(-(((xs - c + size * 0.2) ** 2) / 6 + ((ys - c + size * 0.24) ** 2) / 2.5))
    col = col + g[..., None] * 0.35
    img = Image.fromarray((np.dstack([np.clip(col, 0, 1), m]) * 255 + 0.5).astype(np.uint8), 'RGBA')
    if sym is not None:
        s = sym.resize((int(size * 0.6),) * 2, Image.LANCZOS)
        img.alpha_composite(s, ((W - s.width) // 2, (W - s.height) // 2))
    return img


if __name__ == '__main__':
    bg = Image.open('/tmp/oil/bg_sunset.png').convert('RGBA').resize((166 * 3, 288), Image.NEAREST)
    out = Image.new('RGBA', (520, 300), (180, 160, 170, 255))
    out.alpha_composite(bg.crop((0, 0, 520, 288)), (0, 0))
    out.alpha_composite(panel(150, 66, '#3A2C33', light=0.3), (2, 6))
    out.alpha_composite(panel(150, 66, '#EDE0C6', light=0.2, edge='#8C7A66', seed=4), (172, 6))
    out.alpha_composite(panel(150, 66, '#3D3350', alpha=0.62, seed=5), (342, 6))
    out.alpha_composite(panel(150, 66, '#2E2228', seed=6, frame=('#C9A24A', 3)), (2, 100))
    for i, g in enumerate(['#D9A640', '#E3B34E', '#C8902E']):
        out.alpha_composite(medal(40, g, seed=i + 7), (180 + i * 56, 110))
    out.resize((1040, 600), Image.NEAREST).save('/tmp/oil/paint_test.png')
