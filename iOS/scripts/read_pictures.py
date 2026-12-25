"""Temporary: measures the pictures from the visual check and prints what is in them, as text.
CUT  words inside an outline the test drew round a text the phone shortened
LAP  two lines of text on top of each other     EDGE  text touching the side of the screen
T    every line of text on the page"""
import subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import numpy as np
from PIL import Image
from scipy import ndimage

def read(image, mode):
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        image.save(f.name)
        out = subprocess.run(["tesseract", f.name, "-", "--psm", str(mode)], capture_output=True, text=True, env={"OMP_THREAD_LIMIT": "1", "PATH": "/usr/bin:/bin"}).stdout
    return [" ".join(l.split()) for l in out.splitlines() if l.strip()]

def patches(mask):
    labels, _ = ndimage.label(mask)
    return [(s[1].start, s[0].start, s[1].stop - s[1].start, s[0].stop - s[0].start) for s in ndimage.find_objects(labels)]

def page(file):
    width = 375 if file.parent.name.startswith("small") else 440
    image = Image.open(file).convert("RGB")
    k = image.width / width
    a = np.array(image).astype(int)
    out = [f"PAGE {file.parent.name} {file.stem}"]
    pink = (a[..., 0] > 200) & (a[..., 1] < 140) & (a[..., 2] > 200)
    strong = (a[..., 0] > 215) & (a[..., 1] < 70) & (a[..., 2] > 215)
    a[pink] = 255
    clean = Image.fromarray(a.astype("uint8"))
    big = lambda im, f: im.resize((max(1, int(im.width * f)), max(1, int(im.height * f))), Image.LANCZOS)
    for x, y, w, h in patches(strong):
        if w > 10 * k and h > 8 * k:
            crop = clean.crop((max(0, x - 2), max(0, y - 2), x + w + 2, y + h + 2))
            framed = Image.new("RGB", (crop.width + 20, crop.height + 20), "white"); framed.paste(crop, (10, 10))
            out.append(f"  CUT {int(x / k)} {int(y / k)} {int(w / k)} {int(h / k)} | " + " / ".join(read(big(framed, 6 / k), 6)))
    flat = file.with_name(file.name.replace("-marked-", "-blocks-"))
    if flat.exists():
        b = np.array(Image.open(flat).convert("RGB")).astype(int)
        small = np.array(image.resize((b.shape[1], b.shape[0]))).astype(int)
        coloured = (small[..., 0] - small[..., 1] > 60)
        near = ndimage.binary_dilation(coloured, iterations=2)
        for x, y, w, h in patches((b[..., 0] > 185) & (b[..., 1] < 88) & (b[..., 2] < 88) & ~near):
            if w >= 5 and h >= 3: out.append(f"  LAP {x} {y} {w} {h}")
        if "widgets" in file.name:
            for x, y, w, h in patches((b[..., 0] >= 253) & (abs(b[..., 1] - 127) < 7) & (abs(b[..., 2] - 127) < 7)):
                if w >= 4 and h >= 3: out.append(f"  SPILL {x} {y} {w} {h}")
        bars = (b[..., 0] > 185) & (b[..., 0] - b[..., 1] > 60) & (abs(b[..., 1] - b[..., 2]) < 25)
        for x, y, w, h in patches(bars):
            if h >= 5 and w >= 8 and (x < 2 or x + w > b.shape[1] - 2): out.append(f"  EDGE {x} {y} {w} {h}")
    return "\n".join(out + ["  T " + l for l in read(big(clean, 3 / k), 4)])

files = sorted(Path(sys.argv[1]).glob("*/*-marked-*.png"))
with ThreadPoolExecutor(4) as pool:
    for text in pool.map(page, files): print(text)
