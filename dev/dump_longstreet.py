import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import gen_presets as gp
m, label = gp.build_longstreet()
SYM = {'dune_crest_low': 'l', 'dune_crest': 'm', 'dune_crest_high': 'H',
       'dune_slope_low': '1', 'dune_slope': '2', 'dune_slope_high': '3'}
fine = {}
overlaps = []
for e in m.fine:
    cells = []
    if e['kind'] == 'wall':
        along = e['rot'] % 2 == 0
        steps = max(1, int(-(-e['len'] // gp.CELL)))
        for i in range(steps):
            off = -e['len'] * 0.5 + (i + 0.5) * e['len'] / steps
            cells.append(m.cell_at(e['x'] + off, e['z']) if along else m.cell_at(e['x'], e['z'] + off))
        sym = 'W' if e['h'] >= 1.6 else 'w'
    else:
        c = m.cell_at(e['x'], e['z'])
        w, d = gp.footprint(e['id'], e['rot'])
        cells = [(c[0] + i, c[1] + j) for i in range(w) for j in range(d)]
        sym = {'bus_wreck': 'B', 'container': 'C', 'car_wreck': 'c', 'sandbag': 's',
               'barricade': 'b', 'crates': 'k', 'barrel_fire': 'f', 'tire_stack': 't',
               'billboard': 'P', 'dead_tree': 'T', 'street_sign': 'i', 'light_pole': 'p',
               'traffic_cone': 'o'}.get(e['id'], '?')
    for c in cells:
        if c in m.taken:
            overlaps.append((c, e.get('id', 'wall')))
        elif c in fine:
            overlaps.append((c, 'fine+' + e.get('id', 'wall')))
        fine[c] = sym
print('   ' + ''.join(str(gx % 10) for gx in range(m.cols)))
for gy in range(m.rows):
    line = ''
    for gx in range(m.cols):
        t = m.taken.get((gx, gy))
        if t is not None:
            line += SYM.get(m.cells[t][0], '#')
        elif (gx, gy) in fine:
            line += fine[(gx, gy)]
        else:
            line += '.'
    print('%2d %s' % (gy, line))
print('fine=%d cells=%d overlaps=%d' % (len(m.fine), len(m.cells), len(overlaps)))
for c, tid in overlaps:
    print('  OVERLAP cell=%s tile=%s' % (c, tid))