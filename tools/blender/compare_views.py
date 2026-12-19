"""Compares two view sheets cell by cell: silhouette overlap, brightness, saturation and house-palette shares.

Usage: python tools/blender/compare_views.py A.png B.png [--grid 8x1] [--grid-b 1x1] [--out tmp_compare.png]
- Godot vs Blender (same frame, step 5 of docs/art-direction/mockup-flow.md): both sheets from
  `model_sheet.tscn ... headings=1 ground=0` and `view_sheet.py ... --ground 0`, same --grid. Every metric applies.
- Mockup vs render (step 4): pass the mockup as A with --grid 1x1 and the render as B with --grid-b 8x1. A mockup is
  not pixel-aligned, so only the palette shares are compared; silhouettes are judged by eye against the checklist.
Exit code 1 when a metric is outside its tolerance, so an agent can loop on it. The tolerances and why: see the doc.
"""
import argparse
import sys

import numpy as np
from PIL import Image

BORDER_PX = 3  # cell border sampled for the background colour
MIN_ROW_PIXELS = 6  # model pixels a pixel row needs to count as part of a sheet row
BG_TOLERANCE = 0.07  # 0..1 per channel: further than this from the background counts as model (~18 of 255)
# Pass bars from the silo, crate and smelter calibration (Godot vs Blender, pitch 0, 48 and 90, 2026-12-19); see mockup-flow.md.
IOU_MIN = 0.95  # silhouette overlap per cell; known-good assets score 0.96+, a moved or missing part drops below
BRIGHTNESS_TOL = 0.15  # relative mean-value (HSV V) difference; known-good max 0.105 (Cycles occludes ambient, Godot does not)
SATURATION_TOL = 0.30  # relative mean-saturation difference; known-good max 0.26 (pitch 0) for the same reason
SHARE_TOL = 0.10  # mockup mode: absolute difference per palette bucket (0.10 = 10 percentage points)
ASPECT_TOL = 0.10  # mockup mode: relative difference of bounding-box height/width per view
# House palette buckets (docs/art-direction/README.md, 60/30/10). Hue in degrees; S and V 0..1.
ORANGE_HUE = (5.0, 40.0)
CYAN_HUE = (170.0, 215.0)
ACCENT_MIN_SAT = 0.40  # below this a pixel is a neutral (ivory or slate), whatever its hue
SLATE_MAX_VALUE = 0.45  # darker neutrals are slate (CHARCOAL); lighter ones split by warmth
BUCKETS = ("ivory", "slate", "orange", "cyan", "other")


def parse_grid(text):
	cols, rows = (int(v) for v in text.lower().split("x"))
	return cols, rows


def row_bands(img, rows):
	"""Row boundaries in pixels. The sheet camera fits the 8 columns to the frame width, so a few rows leave empty
	sky above and below: split at the widest gaps between occupied pixel rows instead of at h / rows."""
	h = img.shape[0]
	if rows == 1:
		return [0, h]
	# A row is occupied when it holds a few model pixels; single stray pixels (Cycles denoises edges) do not count.
	occupied = model_mask(img).sum(axis=1) >= MIN_ROW_PIXELS
	runs, start = [], None
	for y, on in enumerate(occupied):
		if on and start is None:
			start = y
		elif not on and start is not None:
			runs.append((start, y))
			start = None
	if start is not None:
		runs.append((start, h))
	if len(runs) < rows:  # rows touch each other: fall back to equal bands
		return [r * h // rows for r in range(rows + 1)]
	gaps = sorted(range(len(runs) - 1), key=lambda i: runs[i + 1][0] - runs[i][1], reverse=True)[:rows - 1]
	cuts = sorted((runs[i][1] + runs[i + 1][0]) // 2 for i in gaps)
	return [0, *cuts, h]


def cells(img, grid, bands=None):
	cols, rows = grid
	h, w = img.shape[:2]
	bands = bands or [r * h // rows for r in range(rows + 1)]
	for r in range(rows):
		for c in range(cols):
			yield img[bands[r]:bands[r + 1], c * w // cols:(c + 1) * w // cols]


def model_mask(cell):
	# The background is whatever fills the cell border: Godot/Blender sky colour, or a mockup's light grey.
	border = np.concatenate([cell[:BORDER_PX].reshape(-1, 3), cell[-BORDER_PX:].reshape(-1, 3),
		cell[:, :BORDER_PX].reshape(-1, 3), cell[:, -BORDER_PX:].reshape(-1, 3)])
	bg = np.median(border, axis=0)
	return np.abs(cell - bg).max(axis=2) > BG_TOLERANCE


def hsv(rgb):
	mx, mn = rgb.max(axis=-1), rgb.min(axis=-1)
	delta = mx - mn
	sat = np.where(mx > 0, delta / np.maximum(mx, 1e-6), 0.0)
	r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
	safe = np.maximum(delta, 1e-6)
	hue = np.select([mx == r, mx == g], [((g - b) / safe) % 6, (b - r) / safe + 2], (r - g) / safe + 4) * 60.0
	return np.where(delta > 0, hue, 0.0), sat, mx


def shares(pixels):
	if len(pixels) == 0:
		return dict.fromkeys(BUCKETS, 0.0)
	hue, sat, val = hsv(pixels)
	accent = sat >= ACCENT_MIN_SAT
	orange = accent & (hue >= ORANGE_HUE[0]) & (hue <= ORANGE_HUE[1])
	cyan = accent & (hue >= CYAN_HUE[0]) & (hue <= CYAN_HUE[1])
	neutral = ~accent
	warm = pixels[:, 0] >= pixels[:, 2]  # ivory is warm; brushed metal and charcoal are cool
	slate = neutral & ((val <= SLATE_MAX_VALUE) | ~warm)
	ivory = neutral & ~slate
	n = float(len(pixels))
	counts = {"ivory": ivory.sum(), "slate": slate.sum(), "orange": orange.sum(), "cyan": cyan.sum()}
	counts["other"] = n - sum(counts.values())
	return {k: counts[k] / n for k in BUCKETS}


def stats(cell, mask):
	px = cell[mask]
	if len(px) == 0:
		return {"value": 0.0, "sat": 0.0, "shares": shares(px)}
	_, sat, val = hsv(px)
	return {"value": float(val.mean()), "sat": float(sat.mean()), "shares": shares(px)}


def aspect(mask):
	"""Height / width of the model's bounding box: scale-free, so a mockup and a render compare."""
	ys, xs = np.nonzero(mask)
	if len(xs) == 0:
		return 0.0
	return (ys.max() - ys.min() + 1) / float(xs.max() - xs.min() + 1)


def crop(cell, mask, size=300):
	"""The model's bounding box, padded and scaled to size x size, so mockup and render sit side by side."""
	ys, xs = np.nonzero(mask)
	if len(xs) == 0:
		return np.zeros((size, size, 3), np.float32)
	pad = 8
	box = cell[max(ys.min() - pad, 0):ys.max() + pad, max(xs.min() - pad, 0):xs.max() + pad]
	img = Image.fromarray((box * 255).astype(np.uint8))
	scale = size / float(max(img.width, img.height))  # up or down, so small renders sit at mockup size
	img = img.resize((max(int(img.width * scale), 1), max(int(img.height * scale), 1)), Image.LANCZOS)
	out = Image.new("RGB", (size, size), (255, 255, 255))
	out.paste(img, ((size - img.width) // 2, (size - img.height) // 2))
	return np.asarray(out, dtype=np.float32) / 255.0


def rel(a, b):
	return abs(a - b) / max(a, b, 1e-6)


def load(path):
	return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0


def main():
	p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
	p.add_argument("a")
	p.add_argument("b")
	p.add_argument("--grid", default="8x1", help="cols x rows of A (and of B unless --grid-b)")
	p.add_argument("--grid-b", help="cols x rows of B when it differs (mockup vs render)")
	p.add_argument("--pick-b", help="mockup mode: B cell index for each A cell, e.g. 0,2,4,6 for front,right,back,left")
	p.add_argument("--out", help="side-by-side PNG: A | B | silhouette difference (red: only A, blue: only B)")
	args = p.parse_args()
	a_img, b_img = load(args.a), load(args.b)
	grid_a = parse_grid(args.grid)
	grid_b = parse_grid(args.grid_b) if args.grid_b else grid_a
	failed = []

	if grid_a == grid_b and a_img.shape == b_img.shape:
		print("cell |  IoU  | value A  B   | sat A  B     | ivory  slate  orange cyan  (A -> B)")
		strips = []
		bands = row_bands(a_img, grid_a[1])  # same layout in both sheets, so A's bands cut B too
		for i, (ca, cb) in enumerate(zip(cells(a_img, grid_a, bands), cells(b_img, grid_b, bands))):
			ma, mb = model_mask(ca), model_mask(cb)
			union = (ma | mb).sum()
			iou = (ma & mb).sum() / union if union else 1.0
			sa, sb = stats(ca, ma), stats(cb, mb)
			share_txt = "  ".join("%3.0f>%-3.0f" % (sa["shares"][k] * 100, sb["shares"][k] * 100) for k in BUCKETS[:4])
			print("%4d | %.3f | %.2f %.2f    | %.2f %.2f    | %s" % (i, iou, sa["value"], sb["value"], sa["sat"], sb["sat"], share_txt))
			if iou < IOU_MIN:
				failed.append("cell %d silhouette IoU %.3f < %.2f" % (i, iou, IOU_MIN))
			if rel(sa["value"], sb["value"]) > BRIGHTNESS_TOL:
				failed.append("cell %d brightness differs %.0f%%" % (i, rel(sa["value"], sb["value"]) * 100))
			if rel(sa["sat"], sb["sat"]) > SATURATION_TOL:
				failed.append("cell %d saturation differs %.0f%%" % (i, rel(sa["sat"], sb["sat"]) * 100))
			diff = np.zeros_like(ca)
			diff[ma & ~mb] = (1.0, 0.0, 0.0)
			diff[mb & ~ma] = (0.0, 0.3, 1.0)
			diff[ma & mb] = 0.5
			strips.append(np.concatenate([ca, cb, diff], axis=1))
		if args.out:
			Image.fromarray((np.concatenate(strips, axis=0) * 255).astype(np.uint8)).save(args.out)
	else:
		# Not pixel-aligned (a mockup): pair A's cells with B's --pick-b cells, then compare proportions and palette.
		a_cells = list(cells(a_img, grid_a, row_bands(a_img, grid_a[1])))
		b_cells = list(cells(b_img, grid_b, row_bands(b_img, grid_b[1])))
		picks = [int(v) for v in args.pick_b.split(",")] if args.pick_b else list(range(len(a_cells)))
		if len(picks) != len(a_cells):
			sys.exit("--pick-b needs one B cell per A cell (%d)" % len(a_cells))
		print("view | B cell | aspect A  B  | ivory  slate  orange cyan  (A -> B)")
		pa_all, pb_all, strips = [], [], []
		for i, (ca, j) in enumerate(zip(a_cells, picks)):
			cb = b_cells[j]
			ma, mb = model_mask(ca), model_mask(cb)
			asp_a, asp_b = aspect(ma), aspect(mb)
			sa, sb = shares(ca[ma]), shares(cb[mb])
			pa_all.append(ca[ma])
			pb_all.append(cb[mb])
			share_txt = "  ".join("%3.0f>%-3.0f" % (sa[k] * 100, sb[k] * 100) for k in BUCKETS[:4])
			print("%4d | %6d | %.2f %.2f    | %s" % (i, j, asp_a, asp_b, share_txt))
			if rel(asp_a, asp_b) > ASPECT_TOL:
				failed.append("view %d height/width %.2f vs %.2f: proportions differ %.0f%%" % (i, asp_a, asp_b, rel(asp_a, asp_b) * 100))
			strips.append(np.concatenate([crop(ca, ma), crop(cb, mb)], axis=1))
		sa, sb = shares(np.concatenate(pa_all)), shares(np.concatenate(pb_all))
		print("all views    " + "  ".join("%s %3.0f>%-3.0f" % (k, sa[k] * 100, sb[k] * 100) for k in BUCKETS))
		for k in BUCKETS[:4]:
			if abs(sa[k] - sb[k]) > SHARE_TOL:
				failed.append("palette %s share %.0f%% vs %.0f%%" % (k, sa[k] * 100, sb[k] * 100))
		if args.out:
			Image.fromarray((np.concatenate(strips, axis=0) * 255).astype(np.uint8)).save(args.out)

	if failed:
		print("CHECK:\n  " + "\n  ".join(failed))
		sys.exit(1)
	print("PASS: within tolerances")


if __name__ == "__main__":
	main()
