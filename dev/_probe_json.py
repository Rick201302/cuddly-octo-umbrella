import json, os, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'maps', 'presets')
name = sys.argv[1]
targets = [tuple(int(v) for v in a.split(',')) for a in sys.argv[2:]]
data = json.load(open(os.path.join(root, name), encoding='utf-8'))
cell = float(data.get('cell', 4.0))
cols = int(data.get('cols', 0))
rows = int(data.get('rows', 0))
origin = data.get('origin', [0, 0, 0])
print('cell=%.2f cols=%d rows=%d origin=%s tiles=%d fine=%d' % (
    cell, cols, rows, origin, len(data.get('tiles', [])), len(data.get('fine', []))))


def footprint(tid, rot):
    fp = {}
    return fp


tiles = {}
for e in data.get('tiles', []):
    tid = e.get('id', '')
    if tid.startswith('ground_'):
        continue
    gx, gy, rot = int(e.get('x', 0)), int(e.get('y', 0)), int(e.get('rot', 0))
    tiles.setdefault((gx, gy), []).append((tid, rot))

fine = {}
for e in data.get('fine', []):
    kind = e.get('kind', 'wall')
    x, z = float(e.get('x', 0.0)), float(e.get('z', 0.0))
    gx = int((x - origin[0]) // cell)
    gy = int((z - origin[2]) // cell)
    fine.setdefault((gx, gy), []).append(e)

for t in targets:
    print('==== cell', t)
    for dy in range(-2, 3):
        row = ''
        for dx in range(-2, 3):
            c = (t[0] + dx, t[1] + dy)
            tl = tiles.get(c)
            fn = fine.get(c)
            if tl:
                row += '%-10s' % (tl[0][0][:9] + ('' if len(tl) == 1 else '+'))
            elif fn:
                row += '%-10s' % ('F:' + str(fn[0].get('id', 'wall'))[:8])
            else:
                row += '%-10s' % '.'
        print('   ', row)
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            c = (t[0] + dx, t[1] + dy)
            for tid, rot in tiles.get(c, []):
                print('    tile', c, tid, 'rot', rot)
            for e in fine.get(c, []):
                print('    fine', c, {k: v for k, v in e.items()})
