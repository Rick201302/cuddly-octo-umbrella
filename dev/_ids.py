"""打印配件与武器 id，供内置配装选型用。"""

import io
import re

text = io.open("scripts/game/items.gd", encoding="utf-8").read()

atts = re.findall(r'\{[^{}]*"id": "([a-z0-9_]+)"[^{}]*"slot": "([a-z_]+)"[^{}]*\}', text)
print("ATTACHMENTS:")
for aid, slot in atts:
    print("  %-16s %s" % (aid, slot))

weapons = re.findall(r'\{[^{}]*"id": "([a-z0-9_]+)"[^{}]*"class": "([a-z_]+)"[^{}]*\}', text)
print("WEAPONS:", len(weapons))
for wid, cls in weapons:
    print("  %-16s %s" % (wid, cls))
