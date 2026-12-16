import sys, os
PROJ = r'D:\deepseek\AI_NAS\TacticalStrike'
sys.path.insert(0, os.path.join(PROJ, 'tools', 'blender'))
import gen_weapons as L
import guns_legacy
L.BUILDERS.update(guns_legacy.BUILDERS)
ids = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else ['ar15', 'akm', 'smg']
for wid in ids:
    L.export_weapon(wid)