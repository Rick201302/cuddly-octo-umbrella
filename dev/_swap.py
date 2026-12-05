import subprocess, shutil, os
root = r'D:/deepseek/AI_NAS'
preset = os.path.join(root, 'TacticalStrike', 'assets', 'maps', 'presets', '远郊长街.json')
keep = os.path.join(root, 'TacticalStrike', 'dev', 'ls_new.json')
shutil.copyfile(preset, keep)
data = subprocess.run(['git', 'show', 'HEAD:TacticalStrike/assets/maps/presets/远郊长街.json'],
                     capture_output=True, cwd=root, check=True).stdout
open(preset, 'wb').write(data)
print('old json bytes=%d' % len(data))
