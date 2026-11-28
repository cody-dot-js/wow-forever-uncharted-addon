#!/usr/bin/env python3
"""Build Data.lua and dot.tga for Uncharted.

The game reports only the map areas a character has discovered. This script
reads all areas of each zone from the client tables, traces the map art of each
area into an outline, and writes the result as Lua.

Usage:
    pip install pillow numpy scipy
    python tools/build_data.py [--build 1.60.1.71139] [--cache tools/.cache] [--preview MAP_ID]

Input comes from wago.tools (client tables as CSV, map art as BLP) and is kept
in the cache directory. Run it again after a game patch that changes the maps.
"""
import argparse, colorsys, csv, math, os, time, urllib.request
import concurrent.futures as futures
from collections import defaultdict

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as ndi

TABLES = ['WorldMapOverlay', 'WorldMapOverlayTile', 'UiMapXMapArt', 'UiMapArt',
          'UiMapArtStyleLayer', 'UiMap', 'AreaTable']
TILE = 256        # map art tiles are 256 pixels
LOW = 45          # alpha (0-255) above which an area can own a pixel
GAP = 2           # pixels removed from each region edge, so neighbours do not touch
TOLERANCE = 2.2   # outline simplification, in map art pixels
MIN_PART = 0.06   # keep a separate blob only if it has this share of the area
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


# ------------------------------------------------------------------ download

def fetch(url, path, magic=None):
    if os.path.exists(path) and os.path.getsize(path) > 100:
        return True
    for attempt in range(4):
        try:
            request = urllib.request.Request(url, headers={'User-Agent': 'uncharted-build'})
            body = urllib.request.urlopen(request, timeout=60).read()
            if magic is None or body[:len(magic)] == magic:
                with open(path, 'wb') as f:
                    f.write(body)
                return True
        except OSError:
            pass
        time.sleep(2 + 3 * attempt)
    return False


def table(cache, name):
    with open(f'{cache}/db2/{name}.csv', newline='') as f:
        return list(csv.DictReader(f))


# ------------------------------------------------------------------ geometry

def compose(width, height, files, cache):
    """Joins the tiles of one overlay into one alpha image."""
    cols, rows = math.ceil(width / TILE), math.ceil(height / TILE)
    alpha = np.zeros((height, width), np.uint8)
    for row in range(rows):
        for col in range(cols):
            tile = np.array(Image.open(f'{cache}/blp/{files[row * cols + col]}.blp').convert('RGBA'))[:, :, 3]
            w = min(TILE, width - col * TILE)
            h = min(TILE, height - row * TILE)
            alpha[row * TILE:row * TILE + h, col * TILE:col * TILE + w] = tile[:h, :w]
    return alpha


# Neighbours as (dy, dx), clockwise from west.
NEIGHBOURS = [(0, -1), (-1, -1), (-1, 0), (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1)]


def trace(mask):
    """Moore-neighbour boundary trace of one blob. The mask has a zero border."""
    ys, xs = np.nonzero(mask)
    first = np.lexsort((xs, ys))[0]
    start = (int(ys[first]), int(xs[first]))
    points, current, back = [start], start, 0
    for _ in range(mask.size * 4):
        for step in range(8):
            direction = (back + 1 + step) % 8
            y, x = current[0] + NEIGHBOURS[direction][0], current[1] + NEIGHBOURS[direction][1]
            if mask[y, x]:
                back = (direction + 4) % 8
                current = (y, x)
                break
        else:
            break
        if current == start:
            break
        points.append(current)
    return [(x, y) for y, x in points]


def simplify(points, tolerance):
    """Ramer-Douglas-Peucker on an open line."""
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points) - 1)]
    while stack:
        a, b = stack.pop()
        (ax, ay), (bx, by) = points[a], points[b]
        dx, dy = bx - ax, by - ay
        length = math.hypot(dx, dy) or 1e-9
        worst, index = 0, None
        for i in range(a + 1, b):
            distance = abs((points[i][0] - ax) * dy - (points[i][1] - ay) * dx) / length
            if distance > worst:
                worst, index = distance, i
        if index is not None and worst > tolerance:
            keep[index] = True
            stack += [(a, index), (index, b)]
    return [p for p, k in zip(points, keep) if k]


def simplify_ring(points, tolerance):
    """Splits the closed ring at its farthest point, so the shape stays."""
    far = max(range(len(points)), key=lambda i: (points[i][0] - points[0][0]) ** 2 + (points[i][1] - points[0][1]) ** 2)
    return simplify(points[:far + 1], tolerance)[:-1] + simplify(points[far:] + [points[0]], tolerance)[:-1]


def regions(overlays, width, height):
    """Gives each map pixel to the overlay with the most alpha there, so the
    regions of one map do not overlap. Returns (rings, centre, mask) or None
    for each overlay. Coordinates are map art pixels."""
    soft = np.zeros((len(overlays), height + 2, width + 2), np.float32)
    for i, o in enumerate(overlays):
        h, w = o['alpha'].shape
        y0, x0 = max(0, -o['y']), max(0, -o['x'])
        y1, x1 = min(h, height - o['y']), min(w, width - o['x'])
        if y1 > y0 and x1 > x0:
            blurred = ndi.gaussian_filter(o['alpha'].astype(np.float32), 2.0)
            soft[i, 1 + o['y'] + y0:1 + o['y'] + y1, 1 + o['x'] + x0:1 + o['x'] + x1] = blurred[y0:y1, x0:x1]
    owner, top = soft.argmax(0), soft.max(0)
    result = []
    for i in range(len(overlays)):
        mask = (owner == i) & (top > LOW)
        if mask.sum() < 80:
            mask = soft[i] > LOW  # neighbours cover it fully: use its own shape
        mask = ndi.binary_fill_holes(ndi.binary_opening(mask, iterations=2))
        mask = ndi.binary_erosion(mask, iterations=GAP)
        labels, count = ndi.label(mask)
        if count == 0:
            result.append(None)
            continue
        sizes = ndi.sum(mask, labels, range(1, count + 1))
        rings = []
        for blob in np.argsort(-sizes):
            if sizes[blob] >= max(40, MIN_PART * sizes.sum()):
                ring = simplify_ring(trace(labels == blob + 1), TOLERANCE)
                if len(ring) >= 3:
                    rings.append([(x - 1, y - 1) for x, y in ring])
        # The centre is the point farthest from the edge of the largest blob.
        # An area can be inside this one (an island in a lake). The outline
        # goes around it, but the centre must not be in it.
        others = (owner != i) & (top > LOW)
        depth = ndi.distance_transform_edt((labels == int(np.argmax(sizes)) + 1) & ~others)
        cy, cx = np.unravel_index(np.argmax(depth), depth.shape)
        result.append((rings, (int(cx) - 1, int(cy) - 1), mask) if rings else None)
    return result


def assign_hues(masks):
    """Gives each region a hue (0-1). Regions that touch get hues far apart."""
    n = len(masks)
    grown = [ndi.binary_dilation(m, iterations=6) for m in masks]
    touch = [[i != j and bool((grown[i] & grown[j]).any()) for j in range(n)] for i in range(n)]
    slots, free = [None] * n, set(range(n))

    def gap(a, b):
        d = abs(a - b) % n
        return min(d, n - d)

    for i in sorted(range(n), key=lambda i: -sum(touch[i])):
        near = [slots[j] for j in range(n) if touch[i][j] and slots[j] is not None]
        used = [s for s in slots if s is not None]
        best = max(free, key=lambda s: (min([gap(s, t) for t in near], default=n),
                                        min([gap(s, t) for t in used], default=n), -s))
        slots[i] = best
        free.discard(best)
    return [round(s / n, 3) for s in slots]


# ---------------------------------------------------------------------- main

def lua_string(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"') + '"'


def write_dot(path):
    """A white 32x32 disc with a black ring, as an uncompressed 32-bit TGA.
    The add-on tints the texture: the centre takes the colour of the area and
    the ring stays black, so a dot is clear on light and on dark map art."""
    alpha = Image.new('L', (256, 256), 0)
    ImageDraw.Draw(alpha).ellipse([8, 8, 247, 247], fill=255)
    white = Image.new('L', (256, 256), 0)
    ImageDraw.Draw(white).ellipse([52, 52, 203, 203], fill=255)
    alpha, white = (layer.resize((32, 32), Image.LANCZOS) for layer in (alpha, white))
    image = Image.merge('RGBA', [white, white, white, alpha])
    image.save(path, format='TGA', compression=None)


def preview(path, zone, width, height):
    image = Image.new('RGB', (width * 2, height * 2), (40, 36, 30))
    draw = ImageDraw.Draw(image)
    for area in zone:
        colour = tuple(int(v * 255) for v in colorsys.hsv_to_rgb(area['hue'], 0.85, 1))
        for ring in area['rings']:
            carry = 0
            for (x1, y1), (x2, y2) in zip(ring[-1:] + ring[:-1], ring):
                length = math.hypot(x2 - x1, y2 - y1)
                t = carry
                while t < length:
                    x, y = x1 + (x2 - x1) * t / length, y1 + (y2 - y1) * t / length
                    draw.ellipse([x * 2 - 5, y * 2 - 5, x * 2 + 5, y * 2 + 5], fill=colour, outline=(0, 0, 0), width=2)
                    t += 11
                carry = t - length
        draw.text((area['cx'] * 2 - 20, area['cy'] * 2), area['name'], fill=colour)
    image.save(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--build', default='1.60.1.71139', help='client build on wago.tools')
    parser.add_argument('--cache', default=os.path.join(ROOT, 'tools', '.cache'))
    parser.add_argument('--preview', type=int, help='also write preview-<map id>.png to the cache')
    args = parser.parse_args()
    cache = args.cache
    os.makedirs(f'{cache}/db2', exist_ok=True)
    os.makedirs(f'{cache}/blp', exist_ok=True)

    for name in TABLES:
        if not fetch(f'https://wago.tools/db2/{name}/csv?build={args.build}', f'{cache}/db2/{name}.csv'):
            raise SystemExit(f'cannot download table {name}')

    art_maps = defaultdict(list)
    for row in table(cache, 'UiMapXMapArt'):
        art_maps[row['UiMapArtID']].append(int(row['UiMapID']))
    style = {row['ID']: row['UiMapArtStyleID'] for row in table(cache, 'UiMapArt')}
    layer = {row['UiMapArtStyleID']: (int(row['LayerWidth']), int(row['LayerHeight']))
             for row in table(cache, 'UiMapArtStyleLayer') if row['LayerIndex'] == '0'}
    area_name = {row['ID']: row['AreaName_lang'] for row in table(cache, 'AreaTable')}
    map_name = {int(row['ID']): row['Name_lang'] for row in table(cache, 'UiMap')}
    tiles = defaultdict(list)
    for row in sorted(table(cache, 'WorldMapOverlayTile'), key=lambda r: (int(r['RowIndex']), int(r['ColIndex']))):
        if row['LayerIndex'] == '0':
            tiles[row['WorldMapOverlayID']].append(int(row['FileDataID']))

    # Only overlays of a map in this client, with art.
    by_art, skipped = defaultdict(list), []
    for row in sorted(table(cache, 'WorldMapOverlay'), key=lambda r: int(r['ID'])):
        if row['UiMapArtID'] not in art_maps:
            continue
        width, height, files = int(row['TextureWidth']), int(row['TextureHeight']), tiles[row['ID']]
        if not width or not height or len(files) < math.ceil(width / TILE) * math.ceil(height / TILE):
            skipped.append(row['ID'])
            continue
        ids = [int(row[f'AreaID_{i}']) for i in range(4) if row[f'AreaID_{i}'] != '0']
        names = list(dict.fromkeys(area_name[str(i)] for i in ids if str(i) in area_name))
        by_art[row['UiMapArtID']].append(dict(
            id=int(row['ID']), x=int(row['OffsetX']), y=int(row['OffsetY']), w=width, h=height,
            areas=ids, name=' / '.join(names) or 'Unknown', tiles=files))

    wanted = sorted({f for overlays in by_art.values() for o in overlays for f in o['tiles']})
    url = 'https://wago.tools/api/casc/{}?version=' + args.build + '&download'
    with futures.ThreadPoolExecutor(4) as pool:
        ok = list(pool.map(lambda f: fetch(url.format(f), f'{cache}/blp/{f}.blp', b'BLP2'), wanted))
    if not all(ok):
        raise SystemExit(f'cannot download {ok.count(False)} of {len(wanted)} textures')

    zones = defaultdict(list)
    for art, overlays in by_art.items():
        width, height = layer[style[art]]
        for o in overlays:
            o['alpha'] = compose(o['w'], o['h'], o['tiles'], cache)
        kept = []
        for o, region in zip(overlays, regions(overlays, width, height)):
            if region is None:
                skipped.append(str(o['id']))
                continue
            o['rings'], (o['cx'], o['cy']), o['mask'] = region
            kept.append(o)
        for o, hue in zip(kept, assign_hues([o['mask'] for o in kept])):
            o['hue'] = hue
        for map_id in art_maps[art]:
            zones[map_id] = (kept, width, height)

    lines = [f'-- Generated by tools/build_data.py from the WoW Forever {args.build} client tables.',
             '-- Do not edit. All coordinates are map art pixels.',
             'local _, ns = ...', 'ns.Data = {']
    for map_id in sorted(zones):
        kept, width, height = zones[map_id]
        lines.append(f'  [{map_id}] = {{ name = {lua_string(map_name[map_id])}, w = {width}, h = {height},')
        for o in kept:
            rings = ', '.join('{' + ','.join(f'{x},{y}' for x, y in ring) + '}' for ring in o['rings'])
            lines.append(
                f"    {{ id = {o['id']}, name = {lua_string(o['name'])}, areas = {{{','.join(map(str, o['areas']))}}}, "
                f"x = {o['x']}, y = {o['y']}, w = {o['w']}, h = {o['h']}, cx = {o['cx']}, cy = {o['cy']}, hue = {o['hue']}, "
                f"tiles = {{{','.join(map(str, o['tiles']))}}}, rings = {{ {rings} }} }},")
        lines.append('  },')
    lines.append('}')
    with open(os.path.join(ROOT, 'Data.lua'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    write_dot(os.path.join(ROOT, 'dot.tga'))

    total = sum(len(z[0]) for z in zones.values())
    print(f'{len(zones)} zones, {total} areas, {len(skipped)} skipped (no art): {" ".join(skipped)}')
    if args.preview in zones:
        kept, width, height = zones[args.preview]
        preview(f'{cache}/preview-{args.preview}.png', kept, width, height)
        print(f'preview: {cache}/preview-{args.preview}.png')


if __name__ == '__main__':
    main()
