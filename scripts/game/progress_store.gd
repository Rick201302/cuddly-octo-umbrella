class_name ProgressStore
extends RefCounted

## 三个存档槽的成长数据各存一份：等级/许可、军械库、部署物、生涯、每日、战役。
## 文件名把槽号拼在后面（user://profile_2.cfg），换槽就换一整套，互不串档。
##
## 老版本这些文件不带槽号（user://profile.cfg）。第一次跑新版时只复制进 1 号槽，
## 不删原件：玩家换回 1 号槽至少还有东西，删错了也没法从别处找回。

const SAVE_SLOTS := 3
const KINDS := ["profile", "armory", "devices", "career", "daily", "campaign"]

## 当前活动槽（1 起）。由 SaveSystem.select_slot()/save()/load() 同步。
static var slot := 1


## 第 slot 号槽里某类成长数据的路径。
static func path_for(kind: String) -> String:
	return "user://%s_%d.cfg" % [kind, clampi(slot, 1, SAVE_SLOTS)]


## 不带槽号的老路径。
static func legacy_path(kind: String) -> String:
	return "user://%s.cfg" % kind


static func set_slot(value: int) -> void:
	slot = clampi(value, 1, SAVE_SLOTS)


## 某一档某类数据的备份路径：删档前先复制到这里，删错了还能恢复。
static func backup_path_for(kind: String, target_slot: int) -> String:
	return "user://%s_%d.cfg.bak" % [kind, clampi(target_slot, 1, SAVE_SLOTS)]


## 删档前把这一档的成长数据全部复制成 .bak。返回复制成功的文件数。
static func backup_slot(target_slot: int) -> int:
	var slot_n := clampi(target_slot, 1, SAVE_SLOTS)
	var copied := 0
	for kind in KINDS:
		var path := "user://%s_%d.cfg" % [kind, slot_n]
		if not FileAccess.file_exists(path):
			continue
		var err := DirAccess.copy_absolute(
				ProjectSettings.globalize_path(path),
				ProjectSettings.globalize_path(backup_path_for(kind, slot_n)))
		if err != OK:
			push_warning("ProgressStore: 备份失败（%s，%s）" % [kind, error_string(err)])
			continue
		copied += 1
	return copied


static func has_backup(target_slot: int) -> bool:
	var slot_n := clampi(target_slot, 1, SAVE_SLOTS)
	for kind in KINDS:
		if FileAccess.file_exists(backup_path_for(kind, slot_n)):
			return true
	return false


## 把备份盖回原来的文件名。只盖有备份的类别，返回恢复的文件数。
static func restore_backup(target_slot: int) -> int:
	var slot_n := clampi(target_slot, 1, SAVE_SLOTS)
	var restored := 0
	for kind in KINDS:
		var bak := backup_path_for(kind, slot_n)
		if not FileAccess.file_exists(bak):
			continue
		var path := "user://%s_%d.cfg" % [kind, slot_n]
		var err := DirAccess.copy_absolute(
				ProjectSettings.globalize_path(bak),
				ProjectSettings.globalize_path(path))
		if err != OK:
			push_warning("ProgressStore: 恢复失败（%s，%s）" % [kind, error_string(err)])
			continue
		restored += 1
	return restored


## 删掉某一档的全部成长数据（删存档用）。文件不存在不算错。
## 先复制一份 .bak 再删：误删之后「恢复」按钮能把整档找回来。
static func erase_slot(target_slot: int) -> void:
	backup_slot(target_slot)
	var slot_n := clampi(target_slot, 1, SAVE_SLOTS)
	for kind in KINDS:
		var path := "user://%s_%d.cfg" % [kind, slot_n]
		if not FileAccess.file_exists(path):
			continue
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## 老档迁移：把不带槽号的老文件复制进 target_slot（默认 1 号槽），
## 目标文件已存在就不动。老玩家升级后继续玩哪一档，成长数据就落哪一档。
static func migrate_legacy(target_slot := 1) -> void:
	var slot_n := clampi(target_slot, 1, SAVE_SLOTS)
	for kind in KINDS:
		var old_path := legacy_path(kind)
		var new_path := "user://%s_%d.cfg" % [kind, slot_n]
		if not FileAccess.file_exists(old_path):
			continue
		if FileAccess.file_exists(new_path):
			continue
		var err := DirAccess.copy_absolute(
				ProjectSettings.globalize_path(old_path),
				ProjectSettings.globalize_path(new_path))
		if err != OK:
			push_warning("ProgressStore: 老档迁移失败（%s，%s）" % [kind, error_string(err)])
