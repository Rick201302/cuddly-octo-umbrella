"""一次性补丁：配装页对内置配装只显示"读取 + 内置"标记。"""

import io

PATH = "scripts/ui/deploy_screen.gd"
OLD = '''			var load_button := Button.new()
			load_button.text = "读取"
			load_button.custom_minimum_size = Vector2(64, 28)
			load_button.set_meta("not_a_choice", true)
			load_button.pressed.connect(_on_load_preset.bind(preset_name))
			card.add_child(load_button)

'''
NEW = '''			# 内置配装：只给"读取"，不提供保存/重命名/删除（写死在代码里，删了也会回来）。
			var builtin := GameState.is_builtin_preset(preset_name)
			if builtin:
				var tag := Label.new()
				tag.text = "内置"
				tag.add_theme_font_size_override("font_size", 11)
				tag.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
				tag.custom_minimum_size = Vector2(40, 28)
				tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				card.add_child(tag)

			var load_button := Button.new()
			load_button.text = "读取"
			load_button.custom_minimum_size = Vector2(64, 28)
			load_button.set_meta("not_a_choice", true)
			load_button.pressed.connect(_on_load_preset.bind(preset_name))
			card.add_child(load_button)
			if builtin:
				parent.add_child(grid)
				grid.add_child(card)
				continue

'''


def main() -> int:
    text = io.open(PATH, encoding="utf-8").read()
    if OLD not in text:
        print("MISS")
        return 1
    io.open(PATH, "w", encoding="utf-8", newline="\n").write(text.replace(OLD, NEW, 1))
    print("OK")
    return 0


raise SystemExit(main())
