import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import gen_presets as gp

m, label = gp.build_longstreet()


def fine_cells(e):
    cells = []
    if e['kind'] == 'wall':
        along = e['rot'] % 2 == 0
        steps = max(1, int(-(-e['len'] // gp.CELL)))
        for i in range(steps):
            off = -e['len'] * 0.5 + (i + 0.5) * e['len'] / steps
            cells.append(m.cell_at(e['x'] + off, e['z']) if along else m.cell_at(e['x'], e['z'] + off))
    else:
        c = m.cell_at(e['x'], e['z'])
        w, d = gp.footprint(e['id'], e['rot'])
        cells = [(c[0] + i, c[1] + j) for i in range(w) for j in range(d)]
    return cells


targets = [(14, 13), (14, 20), (19, 40), (18, 15)]
if len(sys.argv) > 1:
    targets = [tuple(int(v) for v in a.split(',')) for a in sys.argv[1:]]
for target in targets:
    print('==== target', target)
    for dy in range(-2, 3):
        row = ''
        for dx in range(-2, 3):
            c = (target[0] + dx, target[1] + dy)
            t = m.taken.get(c)
            sym = '.'
            if t is not None:
                sym = {'dune_crest_low': 'l', 'dune_crest': 'm', 'dune_crest_high': 'H',
                       'dune_slope_low': '1', 'dune_slope': '2', 'dune_slope_high': '3'}.get(m.cells[t][0], '#')
            else:
                for e in m.fine:
                    if c in fine_cells(e):
                        sym = 'W' if (e['kind'] == 'wall' and e['h'] >= 1.6) else ('w' if e['kind'] == 'wall' else e.get('id', '?')[:1].upper())
                        break
            row += sym + ' '
        print('   ', row)
    for e in m.fine:
        cs = fine_cells(e)
        if any(abs(c[0] - target[0]) <= 1 and abs(c[1] - target[1]) <= 1 for c in cs):
            print('   fine', {k: v for k, v in e.items() if k != 'kind'}, 'kind=', e['kind'], 'cells=', cs)
