import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import gen_presets as gp

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'maps', 'presets')
data = json.load(open(os.path.join(root, '临城街区_medium.json'), encoding='utf-8'))
m, label, _placed = gp.build_district('medium')
gen = m.to_dict()
print('json tiles=%d fine=%d | gen tiles=%d fine=%d' % (
    len(data.get('tiles', [])), len(data.get('fine', [])), len(gen.get('tiles', [])), len(gen.get('fine', []))))


def key(e):
    return (int(e.get('x', 0)), int(e.get('y', 0)), e.get('id', ''), int(e.get('rot', 0)))


jt = {key(e) for e in data.get('tiles', [])}
gt = {key(e) for e in gen.get('tiles', [])}
print('json only=%d gen only=%d same=%d' % (len(jt - gt), len(gt - jt), len(jt & gt)))
print('json only sample:', sorted(jt - gt)[:8])
print('gen only sample :', sorted(gt - jt)[:8])
