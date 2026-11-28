p = 'D:/deepseek/AI_NAS/TacticalStrike/scripts/game/tile_kit.gd'
t = open(p, 'rb').read().decode('utf-8')
lines = t.split(chr(10))
start = None
for i, l in enumerate(lines):
    if l.startswith('func _add_skirt('):
        start = i
        break
assert start is not None, 'no skirt'
new = open('D:/deepseek/AI_NAS/TacticalStrike/dev/skirt_fn.txt', 'rb').read().decode('utf-8').split(chr(10))
out = lines[:start] + new + ['']
open(p, 'wb').write(chr(10).join(out).encode('utf-8'))
print('skirt replaced at line', start + 1, 'new total', len(out))
