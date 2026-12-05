import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import gen_presets as gp
m, label = gp.build_longstreet()
want = {(14, 12), (17, 12), (17, 55), (24, 4)}
for e in m.fine:
    if e['kind'] == 'wall':
        along = e['rot'] % 2 == 0
        steps = max(1, int(-(-e['len'] // gp.CELL)))
        cells = []
        for i in range(steps):
            off = -e['len'] * 0.5 + (i + 0.5) * e['len'] / steps
            cells.append(m.cell_at(e['x'] + off, e['z']) if along else m.cell_at(e['x'], e['z'] + off))
    else:
        c = m.cell_at(e['x'], e['z'])
        w, d = gp.footprint(e['id'], e['rot'])
        cells = [(c[0] + i, c[1] + j) for i in range(w) for j in range(d)]
    hit = want & set(cells)
    if hit:
        print('cell %s <- %s' % (sorted(hit), e))