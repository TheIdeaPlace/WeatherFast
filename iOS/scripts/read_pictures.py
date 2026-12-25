"""Temporary: print one small area of two pictures as numbers, to explain a measurement."""
import sys
from PIL import Image
for size, n, x, y in (("small-largest", "05", 68, 567), ("small-largest", "06", 68, 174)):
    for kind in ("blocks", "marked"):
        im = Image.open(f"{sys.argv[1]}/{size}/day-{kind}-{n}.png").convert("RGB")
        print("AREA", size, n, kind, im.size)
        for j in range(y - 24, y + 30, 2):
            print("AREA " + "".join("#" if (r > 185 and g < 88 and b < 88) else "r" if r - g > 60 and g - b < 30 else "o" if r - b > 60 else "k" if r < 110 else "." for r, g, b in (im.getpixel((i, j)) for i in range(x - 40, x + 70))))
