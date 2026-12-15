extends RefCounted
## 人物外观数据接口（纯数据：不建节点、不读物品表、不改联机字段）。
##
## PlayerVisual.cfg 的旧字段（helmet_level / helmet_parts / armor_level / armor_parts /
## rig_id / backpack）仍是联机同步的唯一来源，旧客户端不发新字段照常工作。
## 本轮共享 soldier_body.glb 是「一体式外观包」：盔、胸挂、胸板、背包都烘焙在
## 蒙皮网格里；装备只被解析成标签，按装备换模型留给后续版本
## （equipment_driven_visuals = false）。
##
## 新增的两个可选 cfg 字段：
##   appearance_profile: "" / "integrated" = GLB 自带整身装具（默认）
##                       "overlay" = 旧版程序化方块覆盖层（回归对比用）
##   slot_tags: ["helmet:high_cut", "armor:chest", ...] 结构化槽位标签，供以后换装用。

const VERSION := 1
const BODY_GLB := "res://assets/characters/soldier_body.glb"
const ARMS_GLB := "res://assets/characters/soldier_arms.glb"
const DEFAULT_PROFILE := "integrated"
const PROFILES := ["integrated", "overlay"]

## 运行时材质契约（enemy.gd 按前缀覆盖）：v3 一体式蒙皮人物只导出这 5 个材质名。
## 旧 MatSkin / MatEye 已从人物 GLB 移除（护目镜/面罩为 MatGoggle/MatGear，不露皮肤）。
const MATERIALS := {
	"uniform": "MatUniform", "gear": "MatGear", "boot": "MatBoot",
	"eyewear": "MatGoggle", "metal": "MatMetal",
}
const MATERIAL_WHITELIST := ["MatUniform", "MatGear", "MatBoot", "MatGoggle", "MatMetal"]

## 装备部位名（Items.ARMOR_CARRIERS / Items.HELMETS 的 parts）-> 标签分组。
const SLOT_GROUPS := {
	"top": "helmet", "high_cut": "helmet", "low_cut": "helmet", "ears": "helmet",
	"face": "helmet", "jaw": "helmet",
	"chest": "armor", "abdomen": "armor", "back": "armor", "left_side": "armor",
	"right_side": "armor", "left_shoulder": "armor", "right_shoulder": "armor",
	"shoulders": "armor", "thighs": "armor", "knees": "armor",
}
const LAYERS := ["helmet", "armor", "rig", "backpack"]


static func normalize_profile(profile: Variant) -> String:
	var p := String(profile).strip_edges().to_lower()
	if p == "":
		return DEFAULT_PROFILE
	return p if p in PROFILES else DEFAULT_PROFILE


## 接受 "helmet:top" / "top" / "armor:chest"；空串或未知分组返回 ""。
static func normalize_tag(raw: Variant) -> String:
	var s := String(raw).strip_edges().to_lower()
	if s == "":
		return ""
	var sep := s.find(":")
	if sep < 0:
		sep = s.find(".")
	if sep > 0:
		var group := s.substr(0, sep).strip_edges()
		var tag := s.substr(sep + 1).strip_edges()
		if group == "" or tag == "":
			return ""
		return group + ":" + tag
	if SLOT_GROUPS.has(s):
		return String(SLOT_GROUPS[s]) + ":" + s
	return ""


static func normalize_tags(raw: Variant, limit := 64) -> Array:
	var out: Array = []
	var pieces: Array = []
	if raw is Array:
		pieces = raw
	elif raw is String:
		pieces = String(raw).split(",", false)
	for item in pieces:
		var t := normalize_tag(item)
		if t != "" and not out.has(t) and out.size() < limit:
			out.append(t)
	return out


## 从旧 cfg 字段解析槽位标签（不读 Items，纯字符串映射）。
static func tags_from_cfg(cfg: Dictionary) -> Array:
	var out: Array = []
	var helmet_parts: Variant = cfg.get("helmet_parts", [])
	if helmet_parts is Array:
		for part in helmet_parts:
			var tag := normalize_tag(String(part))
			if tag != "" and not out.has(tag):
				out.append(tag)
	var armor_parts: Variant = cfg.get("armor_parts", [])
	if armor_parts is Array:
		for part in armor_parts:
			var t := String(part).strip_edges().to_lower()
			if t == "":
				continue
			var tag := String(SLOT_GROUPS.get(t, "armor")) + ":" + t
			if not out.has(tag):
				out.append(tag)
	var rig_id := String(cfg.get("rig_id", ""))
	if rig_id != "" and not out.has("rig:" + rig_id):
		out.append("rig:" + rig_id)
	var backpack := String(cfg.get("backpack", ""))
	if backpack != "" and not out.has("backpack:" + backpack):
		out.append("backpack:" + backpack)
	for tag in normalize_tags(cfg.get("slot_tags", [])):
		if not out.has(tag):
			out.append(tag)
	return out


static func _tags_in(tags: Array, group: String) -> Array:
	var out: Array = []
	var prefix := group + ":"
	for t in tags:
		if String(t).begins_with(prefix):
			out.append(String(t).substr(prefix.length()))
	return out


## 稳定的外观描述（纯字典）。cfg 应已由 PlayerVisual.normalize_cfg 补全，但缺字段也能解析。
static func resolve(cfg: Dictionary) -> Dictionary:
	var profile := normalize_profile(cfg.get("appearance_profile", ""))
	var tags := tags_from_cfg(cfg)
	var helmet_tags := _tags_in(tags, "helmet")
	var armor_tags := _tags_in(tags, "armor")
	var rig_ids := _tags_in(tags, "rig")
	var pack_ids := _tags_in(tags, "backpack")
	var overlay_layers: Array = []
	if int(cfg.get("helmet_level", 0)) > 0:
		overlay_layers.append("helmet")
	if String(cfg.get("rig_id", "")) != "":
		overlay_layers.append("rig")
	if String(cfg.get("backpack", "")) != "":
		overlay_layers.append("backpack")
	var armor_parts: Variant = cfg.get("armor_parts", [])
	if armor_parts is Array:
		for part in ["chest", "back", "shoulders", "thighs", "knees"]:
			if part in armor_parts:
				overlay_layers.append("armor")
				break
	return {
		"version": VERSION,
		"profile": profile,
		"body_glb": BODY_GLB,
		"arms_glb": ARMS_GLB,
		"materials": MATERIALS.duplicate(),
		"material_whitelist": MATERIAL_WHITELIST.duplicate(),
		"body_color": cfg.get("body_color", Color(1, 1, 1)),
		"gear_color": cfg.get("gear_color", Color(1, 1, 1)),
		"slot_tags": tags,
		"helmet_tags": helmet_tags,
		"armor_tags": armor_tags,
		"rig_tag": String(rig_ids[0]) if rig_ids.size() > 0 else "",
		"backpack_tag": String(pack_ids[0]) if pack_ids.size() > 0 else "",
		"baked_layers": LAYERS.duplicate() if profile == "integrated" else [],
		"overlay_layers": overlay_layers if profile == "overlay" else [],
		"equipment_driven_visuals": false,
	}


## 缓存/重建签名：profile 或解析后的标签变化才需要重建外观。
static func profile_key(cfg: Dictionary) -> String:
	return "v%d|%s|%s" % [VERSION, normalize_profile(cfg.get("appearance_profile", "")), ",".join(tags_from_cfg(cfg))]
