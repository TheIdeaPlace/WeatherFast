"""Temporary: reads the words in the pictures from the visual check and prints them as text.
CUT = words inside an outline the test drew round a text the phone shortened; T = every line on the page."""
import subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import numpy as np
from PIL import Image

def read(image, mode):
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        image.save(f.name)
        out = subprocess.run(["tesseract", f.name, "-", "--psm", str(mode)], capture_output=True, text=True, env={"OMP_THREAD_LIMIT": "1", "PATH": "/usr/bin:/bin"}).stdout
    return [" ".join(l.split()) for l in out.splitlines() if l.strip()]

def page(file, boxes):
    width = 375 if file.parent.name.startswith("small") else 440
    image = Image.open(file).convert("RGB")
    scale = image.width / width
    a = np.array(image).astype(int)
    pink = (a[..., 0] > 200) & (a[..., 1] < 140) & (a[..., 2] > 200)
    near = pink.copy()
    for d in range(1, 4):
        for axis in (0, 1):
            near |= np.roll(pink, d, axis) | np.roll(pink, -d, axis)
    a[pink] = 255
    clean = Image.fromarray(a.astype("uint8"))
    big = lambda im, k: im.resize((int(im.width * k), int(im.height * k)), Image.LANCZOS)
    out = [f"PAGE {file.parent.name} {file.stem}"]
    for x, y, w, h in boxes:
        crop = clean.crop([int(v * scale) for v in (x - 2, y - 2, x + w + 2, y + h + 2)])
        framed = Image.new("RGB", (crop.width + 20, crop.height + 20), "white"); framed.paste(crop, (10, 10))
        out.append(f"  CUT {x} {y} {w} {h} | " + " / ".join(read(big(framed, 6 / scale), 6)))
    out += ["  T " + l for l in read(big(clean, 3 / scale), 4)]
    plain = file.with_name(file.name.replace("-marked-", "-plain-"))
    if plain.exists():
        b = np.array(Image.open(plain).convert("RGB")).astype(int)
        if b.shape == a.shape:
            moved = (abs(b - a).max(-1) > 90) & ~near
            out.append(f"  PLAIN {moved.sum()} of {moved.size} pixels differ away from the outlines")
    return "\n".join(out)

# Second look: do unmarked pages say the same, and are the "overlaps" just red weather symbols?
laps, key = {}, None
for line in Path(sys.argv[2]).read_text().splitlines():
    if line.startswith("PAGE"): key = tuple(line.split()[1:3])
    elif "LAP" in line:
        x, y, w, h = [int(v) for v in line.split("|")[0].split()[1:5]]
        file = Path(sys.argv[1]) / key[0] / (key[1] + ".png")
        im = Image.open(file).convert("RGB"); k = im.width / (375 if key[0].startswith("small") else 440)
        a = np.array(im.crop([int(v * k) for v in (x, y, x + w, y + h)])).astype(int)
        red = (a[..., 0] > 185) & (a[..., 1] < 110) & (a[..., 2] < 110)
        print(f"LAP {key[0]} {key[1]} {x} {y}: {100 * red.mean():.0f}% red with no bars drawn")
def plain(file):
    im = Image.open(file).convert("RGB"); k = im.width / (375 if file.parent.name.startswith("small") else 440)
    return "\n".join([f"PAGE {file.parent.name} {file.stem}"] + ["  T " + l for l in read(im.resize((int(im.width * 3 / k), int(im.height * 3 / k)), Image.LANCZOS), 4)])
with ThreadPoolExecutor(4) as pool:
    for text in pool.map(plain, sorted(Path(sys.argv[1]).glob("*/*-plain-*.png"))): print(text)
