p = 'D:/deepseek/AI_NAS/TacticalStrike/scripts/game/tile_kit.gd'
t = open(p, 'rb').read().decode('utf-8')
lines = t.split(chr(10))
print('lines', len(lines), 'bytes', len(t.encode('utf-8')))
print('tail:', repr(lines[-2]), '|', repr(lines[-1]))
for name in ['func _house_awning', 'func _roof_flat', 'func _roof_slope', 'func _roof_damaged', 'func _roof_awning', 'func _dune_slope', 'func _dune_crest', 'func _add_dune_surface', 'func _add_dune_body', 'func _add_skirt', 'generate_mipmaps', 'PrismMesh', 'DUNE_PEAK', 'DUNE_LEAN']:
    print(name, name in t)
print('debug leftovers:', 'Color(1.0, 0.0, 0.0)' in t, 'mat_sand_wall' in t, 'cast_shadow' in t)
