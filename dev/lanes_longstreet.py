import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import gen_presets as gp
m, label = gp.build_longstreet()
TALL_TILE = {'dune_crest', 'dune_crest_high', 'house_4x4', 'house_8x4', 'house_8x8',
             'house_2story', 'house_3story', 'house_awning'}
TALL_PROP = {'bus_wreck', 'container', 'crates'}
block_ew = set()   # 挡住东西向视线的格
block_ns = set()   # 挡住南北向视线的格
for (gx, gy), (tid, rot) in m.cells.items():
    w, d = gp.footprint(tid, rot)
    if tid in TALL_TILE:
        for i in range(w):
            for j in range(d):
                block_ew.add((gx + i, gy + j)); block_ns.add((gx + i, gy + j))
    elif tid.startswith('wall_'):
        along_x = rot % 2 == 0
        tall = tid in ('wall_brick', 'wall_corrugated', 'wall_concrete', 'wall_window', 'wall_pier', 'wall_corner')
        if tall:
            if along_x: block_ns.add((gx, gy))
            else: block_ew.add((gx, gy))
for e in m.fine:
    if e['kind'] == 'wall':
        along = e['rot'] % 2 == 0
        steps = max(1, int(-(-e['len'] // gp.CELL)))
        if e['h'] >= 1.6:
            for i in range(steps):
                off = -e['len'] * 0.5 + (i + 0.5) * e['len'] / steps
                c = m.cell_at(e['x'] + off, e['z']) if along else m.cell_at(e['x'], e['z'] + off)
                (block_ns if along else block_ew).add(c)
    elif e['id'] in TALL_PROP:
        c = m.cell_at(e['x'], e['z'])
        w, d = gp.footprint(e['id'], e['rot'])
        for i in range(w):
            for j in range(d):
                block_ew.add((c[0] + i, c[1] + j)); block_ns.add((c[0] + i, c[1] + j))
def runs(block, cols, rows, horizontal):
    out = []
    for a in range(rows if horizontal else cols):
        start = None
        for b in range((cols if horizontal else rows) + 1):
            c = (b, a) if horizontal else (a, b)
            free = b < (cols if horizontal else rows) and c not in block
            if free and start is None: start = b
            if not free and start is not None:
                if b - start >= 15:
                    out.append((a, start, b - 1, (b - start) * 4))
                start = None
    return out
print('--- 东西向通视 >= 60m（行, 起列, 止列, 米）---')
for a, s, e, L in runs(block_ew, m.cols, m.rows, True):
    print('  row %2d  cols %2d-%2d  %3d m' % (a, s, e, L))
print('--- 南北向通视 >= 60m（列, 起行, 止行, 米）---')
for a, s, e, L in runs(block_ns, m.cols, m.rows, False):
    print('  col %2d  rows %2d-%2d  %3d m' % (a, s, e, L))