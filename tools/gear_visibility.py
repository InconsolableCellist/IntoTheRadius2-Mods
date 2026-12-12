#!/usr/bin/env python3
"""How much of the player's gear (vest, pouches, magazines) the avatar leaves visible.

Reads the gear-fit captures that ItR2Avatar writes with gearfit=1, per view angle:
  <base>-A.png  the scene as others see it (for the eye only)
  <base>-C.png  the gear actors alone, on black
  <base>-E.png  the gear plus the avatar painted black
  <base>-F.png  the gear plus the stock game body painted black (the reference)
Gear pixels are those lit in C. A gear pixel is covered in E (or F) when it
differs from C there. Gear behind the torso is hidden by any body, so the
avatar is judged by what it covers beyond the stock body ("extra covered").

Prints per view and overall the share of the gear the stock body shows that
the avatar also shows, and writes <base>-V.png: A dimmed; gear green, hidden
by the stock body too blue, hidden only by the avatar red.

usage: gear_visibility.py <shots dir> <prefix>   e.g. shots s8fit-01-gear-local
"""
import glob
import os
import sys

from PIL import Image, ImageChops


def count(m):
    return sum(1 for v in m.getdata() if v)


def main():
    shots, prefix = sys.argv[1], sys.argv[2]
    total_vis = total = 0
    for c_path in sorted(glob.glob(os.path.join(shots, prefix + "*-C.png"))):
        base = c_path[:-6]
        c = Image.open(c_path).convert("RGB")
        gear = c.convert("L").point(lambda v: 255 if v > 6 else 0)

        def cover(path):
            x = Image.open(path).convert("RGB")
            return ImageChops.multiply(gear, ImageChops.difference(x, c).convert("L").point(lambda v: 255 if v > 20 else 0))

        covered, stock = cover(base + "-E.png"), cover(base + "-F.png")
        extra = ImageChops.subtract(covered, stock)
        n_gear, n_cov, n_stock, n_extra = count(gear), count(covered), count(stock), count(extra)
        vis_ref = n_gear - n_stock
        total += vis_ref
        total_vis += vis_ref - n_extra
        view = os.path.basename(base)[len(prefix):].strip("-") or "0"
        print(f"{view:>5}: gear {n_gear:6d} px; covered by avatar {n_cov:6d}, by stock body {n_stock:6d}; "
              f"extra covered by avatar {n_extra:6d} = {n_extra / max(1, vis_ref):5.1%} of what the stock body shows")
        out = Image.eval(Image.open(base + "-A.png").convert("RGB"), lambda v: v // 3)
        out.paste((40, 220, 40), mask=gear)
        out.paste((60, 60, 160), mask=stock)
        out.paste((230, 30, 30), mask=extra)
        out.save(base + "-V.png")
    if total:
        print(f"  all: the avatar leaves {total_vis / total:.1%} of the gear the stock body shows")


if __name__ == "__main__":
    main()
