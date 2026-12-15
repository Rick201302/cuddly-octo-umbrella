#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""TacticalStrike DLC 离线校验器（Python 3.8+，仅使用标准库）。

校验对象是 dlc.json 包清单，不执行 DLC 内容，也不启动 Godot。
合法 id 列表从仓库里的 GDScript 表解析，避免把约束写死在两个地方。
"""
import argparse
import json
import math
import re
import sys
from pathlib import Path


class ReferenceLoadError(Exception):
    """无法从运行时脚本解析合法取值表。"""


class DuplicateKeyError(ValueError):
    """JSON 同一对象中出现重复键。"""


# ------------------------------------------------------------------ GDScript 字面量提取

def _strip_gd_comments(text):
    out = []
    i = 0
    n = len(text)
    quote = None
    while i < n:
        c = text[i]
        if quote is not None:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == quote:
                quote = None
            i += 1
            continue
        if c == '"' or c == "'":
            quote = c
            out.append(c)
            i += 1
            continue
        if c == "#":
            while i < n and text[i] not in "\r\n":
                out.append(" ")
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def _quoted_end(text, start):
    quote = text[start]
    i = start + 1
    while i < len(text):
        if text[i] == "\\":
            i += 2
            continue
        if text[i] == quote:
            return i
        i += 1
    raise ValueError("字符串未闭合（位置 %d）" % start)


def _decode_string_token(token):
    if token.startswith('"'):
        return json.loads(token)
    return token[1:-1]


def _matching_end(text, start):
    pairs = {"[": "]", "{": "}", "(": ")"}
    stack = []
    i = start
    while i < len(text):
        c = text[i]
        if c == '"' or c == "'":
            i = _quoted_end(text, i) + 1
            continue
        if c in pairs:
            stack.append(pairs[c])
        elif c in ")]}":
            if not stack or stack[-1] != c:
                raise ValueError("括号不匹配（位置 %d）" % i)
            stack.pop()
            if not stack:
                return i
        i += 1
    raise ValueError("括号未闭合（位置 %d）" % start)


def _const_block(clean_source, source_name, name):
    m = re.search(r"(?m)^\s*const\s+" + re.escape(name) + r"\b", clean_source)
    if not m:
        raise ReferenceLoadError("%s 中找不到常量 %s" % (source_name, name))
    eq = clean_source.find("=", m.end())
    nl = clean_source.find("\n", m.end())
    if eq < 0 or (nl >= 0 and eq > nl):
        raise ReferenceLoadError("%s 的常量 %s 不是可解析的字面量" % (source_name, name))
    i = eq + 1
    while i < len(clean_source) and clean_source[i].isspace():
        i += 1
    if i >= len(clean_source) or clean_source[i] not in "[{":
        raise ReferenceLoadError("%s 的常量 %s 不是数组或字典字面量" % (source_name, name))
    try:
        end = _matching_end(clean_source, i)
    except ValueError as exc:
        raise ReferenceLoadError("%s 的常量 %s 解析失败：%s" % (source_name, name, exc))
    return clean_source[i:end + 1]


def _top_level_keys(block):
    """取字典字面量第一层的字符串键。"""
    keys = []
    i = 1
    depth = 0
    while i < len(block) - 1:
        c = block[i]
        if c == '"' or c == "'":
            j = _quoted_end(block, i)
            if depth == 0:
                k = j + 1
                while k < len(block) and block[k].isspace():
                    k += 1
                if k < len(block) and block[k] == ":":
                    keys.append(_decode_string_token(block[i:j + 1]))
                    i = k + 1
                    continue
            i = j + 1
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        i += 1
    return keys


def _top_level_strings(block):
    """取数组字面量第一层的字符串元素。"""
    values = []
    i = 1
    depth = 0
    while i < len(block) - 1:
        c = block[i]
        if c == '"' or c == "'":
            j = _quoted_end(block, i)
            if depth == 0:
                values.append(_decode_string_token(block[i:j + 1]))
            i = j + 1
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        i += 1
    return values


def _array_object_blocks(block):
    """取数组字面量第一层的对象字面量文本。"""
    entries = []
    i = 1
    while i < len(block) - 1:
        c = block[i]
        if c == '"' or c == "'":
            i = _quoted_end(block, i) + 1
            continue
        if c == "{":
            j = _matching_end(block, i)
            entries.append(block[i:j + 1])
            i = j + 1
            continue
        i += 1
    return entries


def _regex_ids(block):
    pattern = r'"id"\s*:\s*"((?:[^"\\]|\\.)*)"'
    ids = []
    for m in re.finditer(pattern, block):
        ids.append(json.loads('"' + m.group(1) + '"'))
    return ids


def _regex_string_field(block, key):
    pattern = r'"' + re.escape(key) + r'"\s*:\s*"((?:[^"\\]|\\.)*)"'
    m = re.search(pattern, block)
    if not m:
        return None
    return json.loads('"' + m.group(1) + '"')


class ReferenceData:
    """从 GDScript 源码解析内置合法 id 与枚举，作为校验依据。"""

    def __init__(self, project_root):
        self.root = Path(project_root).resolve()
        self._cache = {}
        items_gs = "scripts/game/items.gd"
        weapons_gs = "scripts/weapons/weapon_defs.gd"
        factions_gs = "scripts/ai/factions.gd"
        enemies_gs = "scripts/ai/enemy_types.gd"
        game_state_gs = "scripts/game/game_state.gd"
        mission_gs = "scripts/game/mission_defs.gd"
        campaign_gs = "scripts/game/campaign.gd"

        self.slots = _top_level_strings(self._block(items_gs, "SLOTS"))
        if not self.slots:
            raise ReferenceLoadError("%s 的 SLOTS 为空" % items_gs)

        self.attachment_pairs = set()
        self.attachment_ids = set()
        for obj in _array_object_blocks(self._block(items_gs, "ATTACHMENTS")):
            aid = _regex_string_field(obj, "id")
            slot = _regex_string_field(obj, "slot")
            if not aid or not slot:
                raise ReferenceLoadError("%s 的 ATTACHMENTS 条目缺少 id 或 slot" % items_gs)
            self.attachment_pairs.add((slot, aid))
            self.attachment_ids.add(aid)
        if not self.attachment_pairs:
            raise ReferenceLoadError("%s 的 ATTACHMENTS 为空" % items_gs)

        self.item_tables = {}
        for table in ("ARMOR_CARRIERS", "PLATE_MATERIALS", "HELMETS", "MASKS",
                      "HEADSETS", "RIGS", "CONSUMABLES", "AMMO", "AMMO_DEFS",
                      "GEAR", "MISSION_ITEMS", "PLATES"):
            ids = set(_regex_ids(self._block(items_gs, table)))
            if not ids:
                raise ReferenceLoadError("%s 的 %s 未提取到 id" % (items_gs, table))
            self.item_tables[table] = ids

        self.plate_levels = set()
        for m in re.finditer(r'"level"\s*:\s*(\d+)', self._block(items_gs, "PLATE_LEVELS")):
            self.plate_levels.add(int(m.group(1)))
        if not self.plate_levels:
            raise ReferenceLoadError("%s 的 PLATE_LEVELS 未提取到 level" % items_gs)

        self.legacy_ammo_ids = set(_top_level_keys(self._block(items_gs, "AMMO_LEGACY_TO_DEF")))
        self.ammo_ids = (self.item_tables["AMMO"] | self.item_tables["AMMO_DEFS"]
                         | self.legacy_ammo_ids)
        self.ammo_def_ids = self.item_tables["AMMO_DEFS"] | self.legacy_ammo_ids
        self.caliber_ids = set(_top_level_keys(self._block(items_gs, "CALIBERS")))
        if not self.caliber_ids:
            raise ReferenceLoadError("%s 的 CALIBERS 未提取到键" % items_gs)

        # item_overrides 实际只覆盖这些表；配件与旧 GEAR 查询不调用 _dlc_patch。
        self.item_override_ids = (self.item_tables["CONSUMABLES"] | self.item_tables["AMMO"]
                                  | self.item_tables["AMMO_DEFS"]
                                  | self.item_tables["MISSION_ITEMS"])
        self.all_item_ids = set(self.attachment_ids) | set(self.legacy_ammo_ids)
        for ids in self.item_tables.values():
            self.all_item_ids |= ids

        self.weapon_ids = set(_regex_ids(self._block(weapons_gs, "DATA")))
        if not self.weapon_ids:
            raise ReferenceLoadError("%s 的 DATA 未提取到武器 id" % weapons_gs)
        self.weapon_slots = set(_top_level_strings(self._block(weapons_gs, "SLOT_ORDER"))) or {"large", "sidearm"}
        # 与 WeaponDefs._make() 的 match w.model_style 分支一致；未知值会落到 rifle 兜底。
        self.weapon_styles = {"rifle", "smg", "shotgun", "sniper", "pistol", "lmg"}

        factions_clean = self._clean(factions_gs)
        self.factions = set(json.loads('"' + m.group(1) + '"')
                            for m in re.finditer(r'"id"\s*:\s*"((?:[^"\\]|\\.)*)"', factions_clean))
        if not self.factions:
            raise ReferenceLoadError("%s 未提取到派系 id" % factions_gs)

        enemies_clean = self._clean(enemies_gs)
        m = re.search(r"(?ms)^\s*static\s+func\s+all\s*\([^)]*\)[^\n]*:\s*\n(.*?)(?=^\s*static\s+func\s+)", enemies_clean)
        if not m:
            raise ReferenceLoadError("%s 中找不到 static func all()" % enemies_gs)
        m2 = re.search(r"=\s*\[(.*?)\]", m.group(1), re.S)
        if not m2:
            raise ReferenceLoadError("%s 的 all() 未找到兵种列表" % enemies_gs)
        self.enemy_kinds = set(re.findall(r"_([a-z0-9_]+)\(\)", m2.group(1)))
        self.enemy_kinds.discard("dlc_apply")
        if not self.enemy_kinds:
            raise ReferenceLoadError("%s 的 all() 未提取到兵种 kind" % enemies_gs)

        self.objectives = set(_top_level_keys(self._block(mission_gs, "OBJECTIVE_TYPES")))
        if not self.objectives:
            raise ReferenceLoadError("%s 的 OBJECTIVE_TYPES 为空" % mission_gs)

        self.time_modes = set(_top_level_strings(self._block(game_state_gs, "TIME_MODES")))
        if not self.time_modes:
            raise ReferenceLoadError("%s 的 TIME_MODES 为空" % game_state_gs)
        self.throwable_ids = set(_top_level_strings(self._block(game_state_gs, "THROWABLE_IDS")))
        self.medical_ids = set(_top_level_strings(self._block(game_state_gs, "MEDICAL_IDS")))
        if not self.throwable_ids or not self.medical_ids:
            raise ReferenceLoadError("%s 的投掷物或医疗物资表为空" % game_state_gs)
        self.device_ids = set(_top_level_keys(self._block(game_state_gs, "DEVICE_NAMES")))
        self.device_ids.add("")
        if len(self.device_ids) <= 1:
            raise ReferenceLoadError("%s 的 DEVICE_NAMES 为空" % game_state_gs)

        self.builtin_chapter_ids = set(_regex_ids(self._block(campaign_gs, "CHAPTERS")))
        if not self.builtin_chapter_ids:
            raise ReferenceLoadError("%s 的 CHAPTERS 未提取到章节 id" % campaign_gs)

        # main.gd 的 _make_level() 分支与 game_state.gd 的默认值对应。
        self.map_ids = {"ruined", "district", "longstreet", "ind04", "custom"}
        self.map_sizes = {"small", "medium", "large"}

        self.armor_carriers = self.item_tables["ARMOR_CARRIERS"]
        self.plate_materials = self.item_tables["PLATE_MATERIALS"]
        self.helmets = self.item_tables["HELMETS"]
        self.masks = self.item_tables["MASKS"]
        self.headsets = self.item_tables["HEADSETS"]
        self.rigs = self.item_tables["RIGS"]

    def _clean(self, rel):
        if rel in self._cache:
            return self._cache[rel]
        path = self.root / rel
        try:
            raw = path.read_text(encoding="utf-8-sig")
        except (OSError, UnicodeDecodeError) as exc:
            raise ReferenceLoadError("无法读取 %s：%s" % (rel, exc))
        clean = _strip_gd_comments(raw)
        self._cache[rel] = clean
        return clean

    def _block(self, rel, name):
        return _const_block(self._clean(rel), rel, name)


# ------------------------------------------------------------------ 校验规则

TOP_LEVEL_KEYS = {"id", "name", "version", "author", "description", "enabled", "chapters", "content"}
CONTENT_KEYS = {"items", "item_overrides", "weapons", "weapon_overrides", "enemies", "enemy_overrides", "models"}
ITEM_KINDS = ("consumable", "ammo", "mission_item")

WEAPON_REQUIRED = ("id", "name", "caliber", "slot", "mode", "style", "fire_interval", "mag",
                   "reserve", "reload", "range", "optic", "price", "hip", "ads")
WEAPON_OPTIONAL = ("ammo", "caliber_id", "scale", "pellets", "shell", "len", "special", "weight", "sfx")
WEAPON_ALLOWED = set(WEAPON_REQUIRED) | set(WEAPON_OPTIONAL)
WEAPON_LEGACY_HINTS = {
    "display_name": "name", "firing_mode": "mode", "mag_size": "mag", "max_range": "range",
    "damage_scale": "scale", "ammo_id": "ammo", "shell_reload": "shell",
    "automatic": "由 mode 推导（mode == \"auto\" 时为全自动）",
    "damage": "伤害由 caliber_id / scale / pellets 计算，没有 damage 字段",
    "rpm": "不会被 _make() 读取，请用 fire_interval（秒/发）控制射速",
    "reload_time": "reload", "spread_hip": "hip", "spread_ads": "ads", "model_style": "style",
}
CHAPTER_KEYS = {"id", "name", "subtitle", "map_id", "map_size", "time_mode", "night", "faction",
                "enemy_count", "objectives", "extraction", "boss", "allies", "reward_points",
                "reward_credits", "loadout", "tips", "extra_faction", "extra_count"}
LOADOUT_KEYS = {"slots", "carrier", "plate_material", "plate_level", "helmet", "mask", "headset",
                "rig", "device", "attachments", "ammo", "throwables", "medical", "support_carry"}
SLOT_KEYS = ("large1", "large2", "sidearm")
AMMO_CFG_KEYS = {"type", "magazines", "loose"}


def _type_name(value):
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "布尔值"
    if isinstance(value, (int, float)):
        return "数值"
    if isinstance(value, str):
        return "字符串"
    if isinstance(value, list):
        return "数组"
    if isinstance(value, dict):
        return "对象"
    return type(value).__name__


def _choices_text(values):
    return "、".join('"%s"' % v for v in sorted(values))


def _is_blank(value):
    return isinstance(value, str) and value.strip() == ""


class PackageValidator:
    def __init__(self, refs, file_path):
        self.refs = refs
        self.file_path = Path(file_path)
        self.folder = self.file_path.parent.name
        self.errors = []
        self.dlc_new_item_ids = set()
        self.dlc_ammo_ids = set()
        self.dlc_weapon_ids = set()
        self.dlc_enemy_ids = set()
        self.dlc_enemy_kinds = set()

    def err(self, field, message):
        self.errors.append((field, message))

    # ------------------------------ 基础类型辅助

    def _string(self, obj, key, prefix, required=False, allow_empty=True):
        field = prefix + "." + key if prefix else key
        if key not in obj:
            if required:
                self.err(field, "缺少必填字段（应为字符串）")
            return None
        value = obj[key]
        if not isinstance(value, str):
            self.err(field, "类型错误：应为字符串，实际是%s" % _type_name(value))
            return None
        if not allow_empty and value.strip() == "":
            self.err(field, "不能为空字符串")
            return None
        if allow_empty is False and value != value.strip():
            # 仅用于强制非空的 id 类字段；普通文本允许保留首尾空格。
            pass
        return value

    def _choice(self, obj, key, prefix, choices, required=False, allow_empty=False, label=""):
        value = self._string(obj, key, prefix, required=required, allow_empty=allow_empty)
        field = prefix + "." + key if prefix else key
        if value is None:
            return None
        if value not in choices:
            what = label or "取值"
            self.err(field, "%s无效：%r（可选：%s）" % (what, value, _choices_text(choices)))
        return value

    def _integer(self, obj, key, prefix, min_value=None, max_value=None, required=False):
        field = prefix + "." + key if prefix else key
        if key not in obj:
            if required:
                self.err(field, "缺少必填字段（应为整数）")
            return None
        value = obj[key]
        if isinstance(value, bool) or not isinstance(value, int):
            self.err(field, "类型错误：应为整数，实际是%s" % _type_name(value))
            return None
        if min_value is not None and value < min_value:
            self.err(field, "数值不得小于 %d，当前为 %d" % (min_value, value))
            return None
        if max_value is not None and value > max_value:
            self.err(field, "数值不得大于 %d，当前为 %d" % (max_value, value))
            return None
        return value

    def _number(self, obj, key, prefix, min_value=None, exclusive_min=None, required=False):
        field = prefix + "." + key if prefix else key
        if key not in obj:
            if required:
                self.err(field, "缺少必填字段（应为数值）")
            return None
        value = obj[key]
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            self.err(field, "类型错误：应为数值，实际是%s" % _type_name(value))
            return None
        if not math.isfinite(value):
            self.err(field, "数值必须是有限数")
            return None
        if min_value is not None and value < min_value:
            self.err(field, "数值不得小于 %s，当前为 %s" % (min_value, value))
            return None
        if exclusive_min is not None and value <= exclusive_min:
            self.err(field, "数值必须大于 %s，当前为 %s" % (exclusive_min, value))
            return None
        return value

    def _boolean(self, obj, key, prefix, required=False):
        field = prefix + "." + key if prefix else key
        if key not in obj:
            if required:
                self.err(field, "缺少必填字段（应为布尔值 true/false）")
            return None
        value = obj[key]
        if not isinstance(value, bool):
            self.err(field, "类型错误：应为布尔值 true/false，实际是%s" % _type_name(value))
            return None
        return value

    # ------------------------------ 入口

    def run(self, data):
        self._validate_top(data)
        package_id = data.get("id")
        if not isinstance(package_id, str) or package_id.strip() == "":
            package_id = self.folder
        self.package_id = package_id
        content = data.get("content")
        if "content" in data:
            if not isinstance(content, dict):
                self.err("content", "类型错误：应为对象，实际是%s" % _type_name(content))
            else:
                self._validate_content(content)
        if "chapters" in data:
            if not isinstance(data["chapters"], list):
                self.err("chapters", "类型错误：应为数组，实际是%s" % _type_name(data["chapters"]))
            else:
                self._validate_chapters(data["chapters"])
        summary = {
            "id": package_id,
            "chapters": len(data.get("chapters", [])) if isinstance(data.get("chapters", []), list) else 0,
            "items": len(content.get("items", [])) if isinstance(content, dict) and isinstance(content.get("items", []), list) else 0,
            "weapons": len(content.get("weapons", [])) if isinstance(content, dict) and isinstance(content.get("weapons", []), list) else 0,
            "enemies": len(content.get("enemies", [])) if isinstance(content, dict) and isinstance(content.get("enemies", []), list) else 0,
            "models": len(content.get("models", {})) if isinstance(content, dict) and isinstance(content.get("models", {}), dict) else 0,
        }
        return self.errors, summary

    def _validate_top(self, data):
        for key in data:
            if key not in TOP_LEVEL_KEYS:
                self.err(key, "未知顶层字段（运行时不会读取；允许：%s）" % _choices_text(TOP_LEVEL_KEYS))
        if "id" in data:
            self._string(data, "id", "", allow_empty=False)
        if "name" in data:
            self._string(data, "name", "", allow_empty=False)
        if "version" in data:
            self._string(data, "version", "", allow_empty=True)
        if "author" in data:
            self._string(data, "author", "", allow_empty=True)
        if "description" in data:
            self._string(data, "description", "", allow_empty=True)
        if "enabled" in data:
            self._boolean(data, "enabled", "")

    # ------------------------------ content

    def _validate_content(self, content):
        for key in content:
            if key not in CONTENT_KEYS:
                self.err("content." + key, "未知 content 字段（运行时不会读取；允许：%s）" % _choices_text(CONTENT_KEYS))
        if "items" in content:
            self._validate_items(content["items"])
        if "item_overrides" in content:
            self._validate_item_overrides(content["item_overrides"])
        if "weapons" in content:
            self._validate_weapons(content["weapons"])
        if "weapon_overrides" in content:
            self._validate_weapon_overrides(content["weapon_overrides"])
        if "enemies" in content:
            self._validate_enemies(content["enemies"])
        if "enemy_overrides" in content:
            self._validate_enemy_overrides(content["enemy_overrides"])
        if "models" in content:
            self._validate_models(content["models"])

    def _validate_items(self, items):
        if not isinstance(items, list):
            self.err("content.items", "类型错误：应为数组，实际是%s" % _type_name(items))
            return
        seen = {}
        for idx, item in enumerate(items):
            p = "content.items[%d]" % idx
            if not isinstance(item, dict):
                self.err(p, "列表项必须是对象，实际是%s" % _type_name(item))
                continue
            iid = self._string(item, "id", p, required=True, allow_empty=False)
            if iid is not None:
                if iid in seen:
                    self.err(p + ".id", '新增物品 id "%s" 重复（首次出现在 content.items[%d]）；后一项会整条覆盖前一项' % (iid, seen[iid]))
                elif iid in self.refs.all_item_ids:
                    self.err(p + ".id", '物品 id "%s" 与内置物品相同：新条目会被内置条目遮蔽；修改内置物品请用 item_overrides' % iid)
                else:
                    seen[iid] = idx
                if iid not in self.refs.all_item_ids:
                    self.dlc_new_item_ids.add(iid)
            kind = self._string(item, "kind", p, required=True, allow_empty=False)
            if kind is not None and kind not in ITEM_KINDS:
                self.err(p + ".kind", '不支持的物品 kind "%s"（可选：%s）' % (kind, _choices_text(ITEM_KINDS)))
            if kind == "ammo" and iid is not None and iid not in self.refs.all_item_ids:
                self.dlc_ammo_ids.add(iid)
            if "name" in item:
                self._string(item, "name", p, allow_empty=False)
            if "desc" in item:
                self._string(item, "desc", p, allow_empty=True)
            self._integer(item, "price", p, min_value=0)
            self._number(item, "weight", p, min_value=0)

    def _validate_item_patch_fields(self, patch, p):
        if "name" in patch:
            self._string(patch, "name", p, allow_empty=False)
        if "desc" in patch:
            self._string(patch, "desc", p, allow_empty=True)
        self._integer(patch, "price", p, min_value=0)
        self._number(patch, "weight", p, min_value=0)
        for key in ("heal", "blood", "stop_bleed", "pain", "stamina", "adrenaline",
                    "damage", "pen", "damage_mult", "armor_pen"):
            if key in patch:
                number_value = patch[key]
                if isinstance(number_value, bool) or not isinstance(number_value, (int, float)):
                    self.err(p + "." + key, "类型错误：应为数值，实际是%s" % _type_name(number_value))

    def _validate_item_overrides(self, overrides):
        if not isinstance(overrides, dict):
            self.err("content.item_overrides", "类型错误：应为对象，实际是%s" % _type_name(overrides))
            return
        for target, patch in overrides.items():
            p = 'content.item_overrides["%s"]' % target
            if target.strip() == "":
                self.err(p, "覆盖目标 id 不能为空")
            elif target not in self.refs.item_override_ids:
                hint = ""
                if target in self.dlc_new_item_ids:
                    hint = "；item_overrides 只合并进内置表，不能覆盖本包新增物品"
                elif target in self.refs.all_item_ids:
                    hint = "；该 id 属于不经过 item_overrides 的表（如配件、旧 GEAR、护甲部件）"
                self.err(p, '覆盖目标 "%s" 不存在或不受支持；有效范围仅内置耗材、AMMO、AMMO_DEFS、任务物品%s' % (target, hint))
            if not isinstance(patch, dict):
                self.err(p, "类型错误：应为对象（要覆盖的字段），实际是%s" % _type_name(patch))
                continue
            self._validate_item_patch_fields(patch, p)

    def _validate_weapon_fields(self, obj, p, is_patch, known_ammo):
        for key in obj:
            if is_patch and key == "id":
                self.err(p + ".id", "覆盖层不能修改武器 id（id 是查找键，改了会与 by_id 不一致）")
                continue
            if key not in WEAPON_ALLOWED:
                hint = WEAPON_LEGACY_HINTS.get(key)
                if hint:
                    self.err(p + "." + key, "未知武器字段（WeaponDefs._make() 不读取）；应使用 %s" % hint)
                else:
                    self.err(p + "." + key, "未知武器字段（WeaponDefs._make() 不读取）")
        if not is_patch:
            for key in WEAPON_REQUIRED:
                if key not in obj:
                    self.err(p + "." + key, "缺少必填字段（WeaponDefs._make() 会直接读取 raw[\"%s\"]）" % key)

        if (not is_patch or "id" in obj) and "id" in obj:
            self._string(obj, "id", p, allow_empty=False)
        for key in ("name", "caliber", "mode"):
            if key in obj:
                self._string(obj, key, p, allow_empty=False)
        if "slot" in obj:
            self._choice(obj, "slot", p, self.refs.weapon_slots, allow_empty=False, label="武器槽位")
        if "style" in obj:
            self._choice(obj, "style", p, self.refs.weapon_styles, allow_empty=False, label="模型姿态")
        for key in ("fire_interval", "hip", "ads", "range"):
            if key in obj:
                self._number(obj, key, p, exclusive_min=0)
        if "reload" in obj:
            self._number(obj, "reload", p, min_value=0)
        if "mag" in obj:
            self._integer(obj, "mag", p, min_value=1)
        if "reserve" in obj:
            self._integer(obj, "reserve", p, min_value=0)
        if "price" in obj:
            self._integer(obj, "price", p, min_value=0)
        if "pellets" in obj:
            self._integer(obj, "pellets", p, min_value=1)
        if "scale" in obj:
            self._number(obj, "scale", p, exclusive_min=0)
        if "len" in obj:
            self._number(obj, "len", p, exclusive_min=0)
        if "weight" in obj:
            self._number(obj, "weight", p, exclusive_min=0)
        for key in ("shell", "special"):
            if key in obj:
                self._boolean(obj, key, p)
        if "optic" in obj:
            value = self._string(obj, "optic", p, allow_empty=False)
            if value is not None and ("optic", value) not in self.refs.attachment_pairs:
                self.err(p + ".optic", '瞄具 id "%s" 不在 ATTACHMENTS 的 optic 槽中' % value)
        if "ammo" in obj:
            value = self._string(obj, "ammo", p, allow_empty=True)
            if value is not None and value != "" and value not in known_ammo:
                self.err(p + ".ammo", '弹药 id "%s" 不存在（不在内置弹药/别名表，也不在本包 items(kind=ammo) 中）' % value)
        if "caliber_id" in obj:
            value = self._string(obj, "caliber_id", p, allow_empty=False)
            if value is not None and value not in self.refs.caliber_ids:
                self.err(p + ".caliber_id", '口径 id "%s" 不在 Items.CALIBERS 中（可选：%s）' % (value, _choices_text(self.refs.caliber_ids)))
        if "sfx" in obj:
            self._string(obj, "sfx", p, allow_empty=False)

    def _validate_weapons(self, weapons):
        if not isinstance(weapons, list):
            self.err("content.weapons", "类型错误：应为数组，实际是%s" % _type_name(weapons))
            return
        known_ammo = self.refs.ammo_ids | self.dlc_ammo_ids
        seen = {}
        for idx, weapon in enumerate(weapons):
            p = "content.weapons[%d]" % idx
            if not isinstance(weapon, dict):
                self.err(p, "列表项必须是对象，实际是%s" % _type_name(weapon))
                continue
            raw_id = weapon.get("id")
            if isinstance(raw_id, str) and raw_id.strip() != "":
                if raw_id in seen:
                    self.err(p + ".id", '新增武器 id "%s" 重复（首次出现在 content.weapons[%d]）；后一项会整条覆盖前一项' % (raw_id, seen[raw_id]))
                elif raw_id in self.refs.weapon_ids:
                    self.err(p + ".id", '武器 id "%s" 与内置武器相同：by_id()/all() 会先返回内置武器，新武器无法生效；修改内置武器请用 weapon_overrides' % raw_id)
                else:
                    seen[raw_id] = idx
                    self.dlc_weapon_ids.add(raw_id)
            self._validate_weapon_fields(weapon, p, False, known_ammo)

    def _validate_weapon_overrides(self, overrides):
        if not isinstance(overrides, dict):
            self.err("content.weapon_overrides", "类型错误：应为对象，实际是%s" % _type_name(overrides))
            return
        known_ammo = self.refs.ammo_ids | self.dlc_ammo_ids
        known_weapons = self.refs.weapon_ids | self.dlc_weapon_ids
        for target, patch in overrides.items():
            p = 'content.weapon_overrides["%s"]' % target
            if target.strip() == "":
                self.err(p, "覆盖目标 id 不能为空")
            elif target not in known_weapons:
                self.err(p, '覆盖目标武器 "%s" 不存在（不是内置 DATA 武器，也不在 content.weapons 中）' % target)
            if not isinstance(patch, dict):
                self.err(p, "类型错误：应为对象（要覆盖的字段），实际是%s" % _type_name(patch))
                continue
            self._validate_weapon_fields(patch, p, True, known_ammo)

    def _validate_enemies(self, enemies):
        if not isinstance(enemies, list):
            self.err("content.enemies", "类型错误：应为数组，实际是%s" % _type_name(enemies))
            return
        seen_ids = {}
        seen_kinds = {}
        for idx, enemy in enumerate(enemies):
            p = "content.enemies[%d]" % idx
            if not isinstance(enemy, dict):
                self.err(p, "列表项必须是对象，实际是%s" % _type_name(enemy))
                continue
            iid = self._string(enemy, "id", p, required=True, allow_empty=False)
            kind = self._string(enemy, "kind", p, required=True, allow_empty=False)
            if iid is not None:
                if iid in seen_ids:
                    self.err(p + ".id", '新增敌人 id "%s" 重复（首次出现在 content.enemies[%d]）' % (iid, seen_ids[iid]))
                else:
                    seen_ids[iid] = idx
                    self.dlc_enemy_ids.add(iid)
            if kind is not None:
                if kind in self.refs.enemy_kinds:
                    self.err(p + ".kind", '兵种 kind "%s" 与内置兵种相同：请用 enemy_overrides 修改内置兵种，而不是新增同 kind 条目' % kind)
                elif kind in seen_kinds:
                    self.err(p + ".kind", '新增兵种 kind "%s" 重复（首次出现在 content.enemies[%d]）；by_kind() 只会取到第一条' % (kind, seen_kinds[kind]))
                else:
                    seen_kinds[kind] = idx
                    self.dlc_enemy_kinds.add(kind)
            if "label" in enemy:
                self._string(enemy, "label", p, allow_empty=False)

    def _validate_enemy_overrides(self, overrides):
        if not isinstance(overrides, dict):
            self.err("content.enemy_overrides", "类型错误：应为对象，实际是%s" % _type_name(overrides))
            return
        known_kinds = self.refs.enemy_kinds | self.dlc_enemy_kinds
        for target, patch in overrides.items():
            p = 'content.enemy_overrides["%s"]' % target
            if target.strip() == "":
                self.err(p, "覆盖目标兵种 kind 不能为空")
            elif target not in known_kinds:
                self.err(p, '兵种 kind "%s" 不存在（既不是内置兵种，也不在本包 content.enemies 中）' % target)
            if not isinstance(patch, dict):
                self.err(p, "类型错误：应为对象（要覆盖的字段），实际是%s" % _type_name(patch))
                continue
            if "kind" in patch:
                self.err(p + ".kind", "覆盖层不能修改 kind（by_kind() 用 kind 查找，改了会与查询键不一致）")
            if "label" in patch:
                self._string(patch, "label", p, allow_empty=False)

    def _validate_models(self, models):
        if not isinstance(models, dict):
            self.err("content.models", "类型错误：应为对象，实际是%s" % _type_name(models))
            return
        known_weapons = self.refs.weapon_ids | self.dlc_weapon_ids
        known_kinds = self.refs.enemy_kinds | self.dlc_enemy_kinds
        for key, value in models.items():
            p = 'content.models["%s"]' % key
            if ":" not in key:
                self.err(p, '模型键格式错误：必须是 "weapon:<武器id>" 或 "character:<兵种kind>"')
            else:
                prefix, target = key.split(":", 1)
                if prefix not in ("weapon", "character"):
                    self.err(p, '模型键前缀 "%s" 无效；只支持 "weapon:" 与 "character:"' % prefix)
                elif target.strip() == "" or target != target.strip():
                    self.err(p, "模型键的目标 id 不能为空，也不能带首尾空白")
                elif prefix == "weapon" and target not in known_weapons:
                    self.err(p, '模型键引用的武器 id "%s" 不存在（不是内置武器，也不在本包 content.weapons 中）' % target)
                elif prefix == "character" and target not in known_kinds:
                    self.err(p, '模型键引用的兵种 kind "%s" 不存在（不是内置兵种，也不在本包 content.enemies 中）' % target)
            if not isinstance(value, str):
                self.err(p, "模型路径必须是字符串，实际是%s" % _type_name(value))
                continue
            if value.strip() == "":
                self.err(p, "模型路径不能为空字符串")
                continue
            self._validate_model_path(p, value)

    def _validate_model_path(self, field, value):
        folder = self.folder
        prefixes = (
            "res://dlc/%s/" % folder,
            "user://dlc/%s/" % folder,
            "user://mods/dlc/%s/" % folder,
        )
        if "\\" in value:
            self.err(field, "模型路径必须使用正斜杠 /，不能用反斜杠：%r" % value)
            return
        matched = None
        for prefix in prefixes:
            if value.startswith(prefix):
                matched = prefix
                break
        if matched is None:
            self.err(field, '模型必须随包放在 res://dlc/%s/、user://dlc/%s/ 或 user://mods/dlc/%s/ 下（%s 是 dlc.json 所在目录名），当前路径 %r 不符合' % (folder, folder, folder, folder, value))
            return
        rest = value[len(matched):]
        if not rest or rest.endswith("/"):
            self.err(field, "模型路径缺少文件名：%r" % value)
            return
        parts = rest.split("/")
        if any(part in ("", ".", "..") for part in parts):
            self.err(field, "模型路径包含空段、. 或 ..：%r" % value)
            return
        if not value.lower().endswith(".glb"):
            self.err(field, "模型文件扩展名必须是 .glb（GDScript 侧只加载 GLB）：%r" % value)
            return
        if value.startswith("res://"):
            target = (self.refs.root / value[len("res://"):]).resolve()
            try:
                inside = target == self.refs.root or self.refs.root in target.parents
            except ValueError:
                inside = False
            if not inside or not target.is_file():
                self.err(field, "res:// 模型文件不存在：%s（运行时 ResourceLoader.exists() 会失败并静默回退）" % target)
        # user:// 指向玩家数据目录，离线校验无法可靠定位；这里检查结构、扩展名与随包前缀。

    # ------------------------------ chapters / loadout / tips

    def _validate_chapters(self, chapters):
        known_weapons = self.refs.weapon_ids | self.dlc_weapon_ids
        known_ammo = self.refs.ammo_ids | self.dlc_ammo_ids
        seen = {}
        for idx, chapter in enumerate(chapters):
            p = "chapters[%d]" % idx
            if not isinstance(chapter, dict):
                self.err(p, "列表项必须是对象，实际是%s" % _type_name(chapter))
                continue
            for key in chapter:
                if key not in CHAPTER_KEYS:
                    self.err(p + "." + key, "未知章节字段（runtime 不会读取；允许：%s）" % _choices_text(CHAPTER_KEYS))
            cid = self._string(chapter, "id", p, required=True, allow_empty=False)
            if cid is not None:
                if cid in self.refs.builtin_chapter_ids and self.package_id != "core_campaign":
                    self.err(p + ".id", '章节 id "%s" 与内置战役章节冲突：原版启用时扫描顺序更靠前，本条目会被静默丢弃' % cid)
                elif cid in seen:
                    self.err(p + ".id", '章节 id "%s" 重复（首次出现在 chapters[%d]）；后声明的章节会被静默丢弃' % (cid, seen[cid]))
                else:
                    seen[cid] = idx
            if "name" in chapter:
                self._string(chapter, "name", p, allow_empty=True)
            if "subtitle" in chapter:
                self._string(chapter, "subtitle", p, allow_empty=True)
            if "map_id" in chapter:
                self._choice(chapter, "map_id", p, self.refs.map_ids, allow_empty=False, label="地图 id")
            if "map_size" in chapter:
                self._choice(chapter, "map_size", p, self.refs.map_sizes, allow_empty=False, label="地图尺寸")
            if "time_mode" in chapter:
                self._choice(chapter, "time_mode", p, self.refs.time_modes, allow_empty=False, label="时段模式")
            for key in ("night", "extraction", "boss"):
                if key in chapter:
                    self._boolean(chapter, key, p)
            if "faction" in chapter:
                self._choice(chapter, "faction", p, self.refs.factions, allow_empty=False, label="派系 id")
            if "extra_faction" in chapter:
                self._choice(chapter, "extra_faction", p, self.refs.factions, allow_empty=False, label="增援派系 id")
            if "enemy_count" in chapter:
                self._integer(chapter, "enemy_count", p, min_value=-1)
            if "extra_count" in chapter:
                self._integer(chapter, "extra_count", p, min_value=0)
            for key in ("allies", "reward_points", "reward_credits"):
                if key in chapter:
                    self._integer(chapter, key, p, min_value=0)
            if "objectives" in chapter:
                objectives = chapter["objectives"]
                if not isinstance(objectives, list):
                    self.err(p + ".objectives", "类型错误：应为数组，实际是%s" % _type_name(objectives))
                else:
                    for j, objective in enumerate(objectives):
                        op = "%s.objectives[%d]" % (p, j)
                        if not isinstance(objective, str) or objective.strip() == "":
                            self.err(op, "目标类型必须是非空字符串")
                        elif objective not in self.refs.objectives:
                            self.err(op, '未知目标类型 "%s"（可选：%s）' % (objective, _choices_text(self.refs.objectives)))
            if "tips" in chapter:
                self._validate_tips(chapter["tips"], p + ".tips")
            if "loadout" in chapter:
                loadout = chapter["loadout"]
                if not isinstance(loadout, dict):
                    self.err(p + ".loadout", "类型错误：应为对象，实际是%s" % _type_name(loadout))
                else:
                    self._validate_loadout(loadout, p + ".loadout", known_weapons, known_ammo)

    def _validate_tips(self, tips, p):
        if not isinstance(tips, list):
            self.err(p, "类型错误：应为数组，实际是%s" % _type_name(tips))
            return
        for j, tip in enumerate(tips):
            tp = "%s[%d]" % (p, j)
            if not isinstance(tip, dict):
                self.err(tp, "提示项必须是对象，实际是%s" % _type_name(tip))
                continue
            for key in tip:
                if key not in ("at", "text"):
                    self.err(tp + "." + key, "未知提示字段（CampaignTutorial 只读取 at 与 text）")
            if "at" not in tip:
                self.err(tp + ".at", "缺少必填字段（触发时间，数值 >= 0）")
            else:
                self._number(tip, "at", tp, min_value=0)
            if "text" not in tip:
                self.err(tp + ".text", "缺少必填字段（提示文字）")
            else:
                self._string(tip, "text", tp, allow_empty=False)

    def _gear_ref(self, loadout, key, p, choices, label, allow_empty=False):
        if key not in loadout:
            return
        value = self._string(loadout, key, p, allow_empty=allow_empty)
        if value is not None and value not in choices:
            self.err(p + "." + key, '未知%s id "%s"（可选：%s）' % (label, value, _choices_text(choices)))

    def _validate_loadout(self, lo, p, known_weapons, known_ammo):
        for key in lo:
            if key not in LOADOUT_KEYS:
                self.err(p + "." + key, "未知 loadout 字段（apply_campaign_loadout 不会读取；允许：%s）" % _choices_text(LOADOUT_KEYS))

        occupied_raw = set()
        declared_slots = set()
        if "slots" in lo:
            slots = lo["slots"]
            sp = p + ".slots"
            if not isinstance(slots, dict):
                self.err(sp, "类型错误：应为对象（槽位 -> 武器 id），实际是%s" % _type_name(slots))
            else:
                for key in slots:
                    if key not in SLOT_KEYS:
                        self.err(sp + "." + key, "未知武器槽位（可选：%s；运行时只读取这三格）" % _choices_text(SLOT_KEYS))
                for key in SLOT_KEYS:
                    if key not in slots:
                        continue
                    value = slots[key]
                    field = sp + "." + key
                    if not isinstance(value, str):
                        self.err(field, "类型错误：应为武器 id 字符串（留空写 \"\"），实际是%s" % _type_name(value))
                        continue
                    if value == "":
                        continue
                    if value.strip() == "":
                        self.err(field, "空白字符串不是有效武器 id；不装备请写空字符串 \"\"")
                        continue
                    occupied_raw.add(value)
                    declared_slots.add(key)
                    if value not in known_weapons:
                        self.err(field, '武器 id "%s" 不存在（既不是内置武器，也不在本包 content.weapons 中）' % value)

        self._gear_ref(lo, "carrier", p, self.refs.armor_carriers, "防弹衣载体")
        self._gear_ref(lo, "plate_material", p, self.refs.plate_materials, "插板材质")
        self._gear_ref(lo, "helmet", p, self.refs.helmets, "头盔")
        self._gear_ref(lo, "mask", p, self.refs.masks, "面罩")
        self._gear_ref(lo, "headset", p, self.refs.headsets, "耳机")
        self._gear_ref(lo, "rig", p, self.refs.rigs, "胸挂")
        self._gear_ref(lo, "device", p, self.refs.device_ids, "设备", allow_empty=True)
        if "plate_level" in lo:
            level = self._integer(lo, "plate_level", p)
            if level is not None and level not in self.refs.plate_levels:
                self.err(p + ".plate_level", "插板等级无效：%d（可选：%s）" % (level, "、".join(str(x) for x in sorted(self.refs.plate_levels))))

        if "attachments" in lo:
            atts = lo["attachments"]
            ap = p + ".attachments"
            if not isinstance(atts, dict):
                self.err(ap, "类型错误：应为对象（武器 id -> {槽位: 配件 id}），实际是%s" % _type_name(atts))
            else:
                for wid, mapping in atts.items():
                    wp = '%s["%s"]' % (ap, wid)
                    if wid.strip() == "":
                        self.err(wp, "武器 id 不能为空")
                    elif wid not in known_weapons:
                        self.err(wp, '武器 id "%s" 不存在（既不是内置武器，也不在本包 content.weapons 中）' % wid)
                    elif wid not in occupied_raw:
                        self.err(wp, '武器 "%s" 不在本配装的 slots 中，这组配件不会生效' % wid)
                    if not isinstance(mapping, dict):
                        self.err(wp, "类型错误：应为对象（槽位 -> 配件 id），实际是%s" % _type_name(mapping))
                        continue
                    for slot, aid in mapping.items():
                        fp = wp + "." + slot
                        if slot not in self.refs.slots:
                            self.err(fp, "未知配件槽位（可选：%s）" % _choices_text(self.refs.slots))
                            continue
                        if not isinstance(aid, str) or aid.strip() == "":
                            self.err(fp, "配件 id 必须是非空字符串，实际是%s" % _type_name(aid))
                            continue
                        if (slot, aid) not in self.refs.attachment_pairs:
                            valid_ids = sorted(x[1] for x in self.refs.attachment_pairs if x[0] == slot)
                            self.err(fp, '配件 "%s" 不在槽位 "%s" 的可用配件表中（可选：%s）' % (aid, slot, _choices_text(valid_ids)))

        if "ammo" in lo:
            ammo = lo["ammo"]
            ap = p + ".ammo"
            if not isinstance(ammo, dict):
                self.err(ap, "类型错误：应为对象（槽位 -> 弹药配置），实际是%s" % _type_name(ammo))
            else:
                for slot, cfg in ammo.items():
                    sp = ap + "." + slot
                    if slot not in SLOT_KEYS:
                        self.err(sp, "未知弹药槽位（可选：%s）" % _choices_text(SLOT_KEYS))
                        continue
                    if slot not in declared_slots:
                        self.err(sp, 'slots.%s 未配置武器或槽位为空，这份弹药配置不会生效' % slot)
                    if not isinstance(cfg, dict):
                        self.err(sp, "弹药配置必须是对象，实际是%s" % _type_name(cfg))
                        continue
                    for key in cfg:
                        if key not in AMMO_CFG_KEYS:
                            self.err(sp + "." + key, "未知弹药配置字段（可选：%s）" % _choices_text(AMMO_CFG_KEYS))
                    if "type" not in cfg:
                        self.err(sp + ".type", "缺少必填字段（弹药 id）")
                    else:
                        ammo_id = self._string(cfg, "type", sp, allow_empty=False)
                        if ammo_id is not None and ammo_id not in known_ammo:
                            self.err(sp + ".type", '弹药 id "%s" 不存在（不在内置 AMMO/AMMO_DEFS/别名表，也不在本包 kind=ammo 物品中）' % ammo_id)
                    self._integer(cfg, "magazines", sp, min_value=0)
                    self._integer(cfg, "loose", sp, min_value=0)

        if "throwables" in lo:
            items = lo["throwables"]
            tp = p + ".throwables"
            if not isinstance(items, dict):
                self.err(tp, "类型错误：应为对象（投掷物 id -> 数量），实际是%s" % _type_name(items))
            else:
                for key in items:
                    if key not in self.refs.throwable_ids:
                        self.err(tp + "." + key, "未知投掷物 id（THROWABLE_IDS 可选：%s；其它键会被忽略）" % _choices_text(self.refs.throwable_ids))
                    self._integer(items, key, tp, min_value=0)

        if "medical" in lo:
            items = lo["medical"]
            mp = p + ".medical"
            if not isinstance(items, dict):
                self.err(mp, "类型错误：应为对象（医疗物资 id -> 数量），实际是%s" % _type_name(items))
            else:
                for key in items:
                    if key not in self.refs.medical_ids:
                        hint = "；vital_monitor 是装备，不在 MEDICAL_IDS 中" if key == "vital_monitor" else ""
                        self.err(mp + "." + key, "未知医疗物资 id（MEDICAL_IDS 可选：%s；其它键会被忽略%s）" % (_choices_text(self.refs.medical_ids), hint))
                    self._integer(items, key, mp, min_value=0)

        if "support_carry" in lo:
            self._integer(lo, "support_carry", p, min_value=0)


# ------------------------------------------------------------------ 文件读取与 CLI

def _reject_duplicate_pairs(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise DuplicateKeyError(key)
        obj[key] = value
    return obj


def _reject_json_constant(value):
    raise ValueError("不允许非有限数 %s" % value)


def validate_file(path, refs):
    try:
        text = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError as exc:
        return [("<文件>", "不是有效的 UTF-8 编码：%s" % exc)], None
    except OSError as exc:
        return [("<文件>", "无法读取：%s" % exc)], None
    try:
        data = json.loads(text, object_pairs_hook=_reject_duplicate_pairs, parse_constant=_reject_json_constant)
    except DuplicateKeyError as exc:
        return [("<JSON>", 'JSON 对象中存在重复键 "%s"（同一对象内键必须唯一）' % exc.args[0])], None
    except json.JSONDecodeError as exc:
        return [("<JSON>", "JSON 语法错误：第 %d 行第 %d 列，%s" % (exc.lineno, exc.colno, exc.msg))], None
    except ValueError as exc:
        return [("<JSON>", "JSON 内容无效：%s" % exc)], None
    if not isinstance(data, dict):
        return [("<根>", "顶层必须是 JSON 对象，实际是%s" % _type_name(data))], None
    validator = PackageValidator(refs, path)
    errors, summary = validator.run(data)
    return errors, summary


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="TacticalStrike DLC 离线校验器：检查 dlc.json 的结构、类型、内置引用与 models 路径。Python 3.8+，仅标准库。")
    parser.add_argument("paths", nargs="+", metavar="路径", help="dlc.json 路径，或包含 dlc.json 的包目录；可一次传多个")
    args = parser.parse_args(argv)

    project_root = Path(__file__).resolve().parent.parent
    try:
        refs = ReferenceData(project_root)
    except ReferenceLoadError as exc:
        print("错误: 无法加载运行时约束：%s" % exc)
        return 2

    passed = 0
    failed = 0
    for raw in args.paths:
        target = Path(raw).expanduser()
        if not target.is_absolute():
            target = Path.cwd() / target
        if target.is_dir():
            target = target / "dlc.json"
        if not target.exists():
            failed += 1
            print("失败: %s（文件不存在）" % target)
            continue
        if not target.is_file():
            failed += 1
            print("失败: %s（不是普通文件）" % target)
            continue
        target = target.resolve()
        errors, summary = validate_file(target, refs)
        if errors:
            failed += 1
            print("失败: %s（%d 个错误）" % (target, len(errors)))
            for field, message in errors:
                print("  %s:%s: %s" % (target, field, message))
        else:
            passed += 1
            print("通过: %s（id=%s，章节=%d，新增物品=%d，新增武器=%d，新增敌人=%d，模型=%d）" % (
                target, summary["id"], summary["chapters"], summary["items"], summary["weapons"],
                summary["enemies"], summary["models"]))
    print("汇总: 通过 %d，失败 %d" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
