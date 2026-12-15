#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""DLC 离线校验器自测：标准库 unittest，Python 3.8+。

直接运行：  python dev/dlc_validator_check.py
全部测试只读仓库文件；坏样本写入系统临时目录，结束后自动清理。
"""
import copy
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VALIDATOR = ROOT / "tools" / "validate_dlc.py"
TEMPLATE = ROOT / "dlc" / "templates" / "minimal" / "dlc.json"
CORE = ROOT / "dlc" / "core_campaign" / "dlc.json"


def load_validator():
    spec = importlib.util.spec_from_file_location("tactical_strike_validate_dlc", str(VALIDATOR))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run_cli(*args):
    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHONUTF8"] = "1"
    return subprocess.run(
        [sys.executable, str(VALIDATOR)] + [str(a) for a in args],
        cwd=str(ROOT), env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        encoding="utf-8", errors="replace",
    )


class ValidatorCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_validator()
        cls.refs = cls.mod.ReferenceData(ROOT)
        with TEMPLATE.open("r", encoding="utf-8") as f:
            cls.base = json.load(f)

    def setUp(self):
        self.data = copy.deepcopy(self.base)
        self.path = TEMPLATE

    def validate(self, data=None, path=None):
        validator = self.mod.PackageValidator(self.refs, path or self.path)
        errors, _summary = validator.run(self.data if data is None else data)
        return errors

    def assertGood(self, data=None):
        errors = self.validate(data)
        self.assertEqual(errors, [], msg=self._fmt(errors))

    def assertBad(self, field, contains=None, data=None):
        errors = self.validate(data)
        self.assertTrue(errors, "预期校验失败，但样本通过了")
        fields = [f for f, _ in errors]
        self.assertIn(field, fields, msg=self._fmt(errors))
        if contains is not None:
            messages = [m for f, m in errors if f == field]
            self.assertTrue(any(contains in m for m in messages),
                            msg="字段 %s 的错误信息未包含 %r：%s" % (field, contains, messages))
        return errors

    @staticmethod
    def _fmt(errors):
        return "\n".join("%s: %s" % pair for pair in errors)

    def new_weapon(self, **overrides):
        weapon = {
            "id": "test_rifle", "name": "测试步枪", "caliber": "5.56x45",
            "slot": "large", "mode": "auto", "style": "rifle", "fire_interval": 0.1,
            "mag": 30, "reserve": 90, "reload": 2.0, "range": 300,
            "optic": "reddot_tube", "price": 1000, "hip": 1.2, "ads": 0.8,
        }
        weapon.update(overrides)
        return weapon

    def loadout(self):
        return self.data["chapters"][0]["loadout"]


class BuiltinAndTemplateTest(ValidatorCase):
    def test_core_campaign_passes(self):
        errors, summary = self.mod.validate_file(CORE, self.refs)
        self.assertEqual(errors, [], msg=self._fmt(errors))
        self.assertEqual(summary["id"], "core_campaign")
        self.assertEqual(summary["chapters"], 4)

    def test_minimal_template_passes(self):
        errors, summary = self.mod.validate_file(TEMPLATE, self.refs)
        self.assertEqual(errors, [], msg=self._fmt(errors))
        self.assertEqual(summary["id"], "minimal_example")
        self.assertEqual(summary["chapters"], 1)

    def test_template_is_not_a_runtime_pack_directory(self):
        # 运行时只扫描 res://dlc 的直接子目录；dlc/templates 根下不得有 dlc.json。
        self.assertEqual(TEMPLATE, ROOT / "dlc" / "templates" / "minimal" / "dlc.json")
        self.assertFalse((ROOT / "dlc" / "templates" / "dlc.json").exists())
        self.assertEqual(TEMPLATE.parent.name, "minimal")

    def test_template_can_use_user_model_path(self):
        self.data["content"] = {"models": {"weapon:ar15": "user://dlc/minimal/test.glb"}}
        self.assertGood()


class CliTest(ValidatorCase):
    def test_cli_core_template_and_directory_pass(self):
        proc = run_cli(CORE, TEMPLATE.parent)
        self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
        self.assertIn("通过: ", proc.stdout)
        self.assertIn("id=core_campaign", proc.stdout)
        self.assertIn("id=minimal_example", proc.stdout)
        self.assertIn("汇总: 通过 2，失败 0", proc.stdout)
        self.assertEqual(proc.stderr, "")

    def test_cli_bad_file_reports_path_field_and_exit_code(self):
        self.data["chapters"][0]["map_id"] = "atlantis"
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "dlc.json"
            bad.write_text(json.dumps(self.data, ensure_ascii=False), encoding="utf-8")
            proc = run_cli(bad)
            self.assertEqual(proc.returncode, 1, msg=proc.stdout + proc.stderr)
            self.assertIn(str(bad.resolve()) + ":chapters[0].map_id:", proc.stdout)
            self.assertIn("atlantis", proc.stdout)
            self.assertIn("地图 id", proc.stdout)
            self.assertIn("汇总: 通过 0，失败 1", proc.stdout)

    def test_cli_missing_path_fails(self):
        missing = ROOT / "dlc" / "__no_such_pack__" / "dlc.json"
        proc = run_cli(missing)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("文件不存在", proc.stdout)
        self.assertIn("汇总: 通过 0，失败 1", proc.stdout)

    def test_cli_broken_runtime_tables_exit_2(self):
        original = self.mod.ReferenceData
        def broken(_root):
            raise self.mod.ReferenceLoadError("模拟：运行时约束缺失")
        self.mod.ReferenceData = broken
        out = io.StringIO()
        try:
            with redirect_stdout(out):
                code = self.mod.main([str(TEMPLATE)])
        finally:
            self.mod.ReferenceData = original
        self.assertEqual(code, 2)
        self.assertIn("无法加载运行时约束", out.getvalue())
        self.assertIn("模拟：运行时约束缺失", out.getvalue())


class JsonFileTest(ValidatorCase):
    def check_text(self, text, field, contains):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "dlc.json"
            path.write_text(text, encoding="utf-8")
            errors, summary = self.mod.validate_file(path, self.refs)
            self.assertIsNone(summary)
            messages = [m for f, m in errors if f == field]
            self.assertTrue(any(contains in m for m in messages), msg=self._fmt(errors))
            return errors

    def test_syntax_error_has_line_and_column(self):
        errors = self.check_text('{"id": "x", "name": }', "<JSON>", "JSON 语法错误")
        self.assertIn("第 1 行", errors[0][1])

    def test_duplicate_keys_rejected(self):
        self.check_text('{"id": "a", "id": "b"}', "<JSON>", "重复键")
        self.check_text('{"id":"x","name":"x","content":{"items":[],"items":[]}}', "<JSON>", "重复键")

    def test_nan_and_infinity_rejected(self):
        self.check_text('{"id":"x","name":"x","enabled":NaN}', "<JSON>", "非有限数")
        self.check_text('{"id":"x","name":"x","enabled":true,"content":{"items":[{"id":"z","kind":"consumable","price":Infinity}]}}', "<JSON>", "非有限数")

    def test_non_object_root_rejected(self):
        self.check_text("[]", "<根>", "顶层必须是 JSON 对象")
        self.check_text('"text"', "<根>", "顶层必须是 JSON 对象")

    def test_invalid_utf8_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "dlc.json"
            path.write_bytes(b'{"id": "\xff"}')
            errors, summary = self.mod.validate_file(path, self.refs)
            self.assertIsNone(summary)
            self.assertEqual(errors[0][0], "<文件>")
            self.assertIn("UTF-8", errors[0][1])

    def test_utf8_bom_is_accepted(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "dlc.json"
            path.write_text(json.dumps(self.data, ensure_ascii=False), encoding="utf-8-sig")
            errors, summary = self.mod.validate_file(path, self.refs)
            self.assertEqual(errors, [], msg=self._fmt(errors))
            self.assertEqual(summary["id"], "minimal_example")


class TopLevelAndContentTest(ValidatorCase):
    def test_unknown_top_field(self):
        self.data["extra"] = 1
        self.assertBad("extra", "未知顶层字段")

    def test_wrong_types(self):
        self.data["enabled"] = "yes"
        self.data["version"] = 1
        self.assertBad("enabled", "布尔值")
        self.assertBad("version", "字符串")

    def test_blank_id_and_name_rejected(self):
        self.data["id"] = "   "
        self.data["name"] = ""
        self.assertBad("id", "不能为空")
        self.assertBad("name", "不能为空")

    def test_unknown_content_field(self):
        self.data["content"] = {"mystery": {}}
        self.assertBad("content.mystery", "未知 content 字段")

    def test_items_kind_and_builtin_id(self):
        self.data["content"] = {"items": [{"id": "test_item", "kind": "gun"}]}
        self.assertBad("content.items[0].kind", "不支持的物品 kind")
        self.data["content"] = {"items": [{"id": "medkit", "kind": "consumable"}]}
        self.assertBad("content.items[0].id", "与内置物品相同")

    def test_new_item_duplicate_and_bad_price(self):
        self.data["content"] = {"items": [
            {"id": "test_item", "kind": "consumable", "price": 10},
            {"id": "test_item", "kind": "consumable"},
        ]}
        self.assertBad("content.items[1].id", "重复")
        self.data["content"] = {"items": [{"id": "test_item", "kind": "consumable", "price": "10"}]}
        self.assertBad("content.items[0].price", "整数")

    def test_item_overrides_scope(self):
        self.data["content"] = {"item_overrides": {"medkit": {"price": 50}}}
        self.assertGood()
        self.data["content"] = {"item_overrides": {"no_such_item": {"price": 1}}}
        self.assertBad('content.item_overrides["no_such_item"]', "不存在或不受支持")
        attachment_id = sorted(self.refs.attachment_ids)[0]
        self.data["content"] = {"item_overrides": {attachment_id: {"price": 1}}}
        self.assertBad('content.item_overrides["%s"]' % attachment_id, "不存在或不受支持")
        self.data["content"] = {"items": [{"id": "test_new", "kind": "consumable"}],
                                "item_overrides": {"test_new": {"price": 1}}}
        self.assertBad('content.item_overrides["test_new"]', "不能覆盖本包新增物品")


class WeaponAndEnemyTest(ValidatorCase):
    def test_valid_new_weapon_and_dlc_ammo_references(self):
        self.data["content"] = {
            "items": [{"id": "test_ammo", "kind": "ammo", "name": "测试弹药", "price": 10}],
            "weapons": [self.new_weapon(ammo="test_ammo", caliber_id=sorted(self.refs.caliber_ids)[0])],
        }
        self.assertGood()

    def test_weapon_required_and_legacy_fields(self):
        weapon = self.new_weapon()
        del weapon["caliber"]
        self.data["content"] = {"weapons": [weapon]}
        self.assertBad("content.weapons[0].caliber", "缺少必填字段")
        self.data["content"] = {"weapons": [self.new_weapon(display_name="旧字段")]}
        self.assertBad("content.weapons[0].display_name", "name")
        self.data["content"] = {"weapons": [self.new_weapon(mag_size=30)]}
        self.assertBad("content.weapons[0].mag_size", "mag")

    def test_weapon_value_constraints(self):
        cases = [
            ({"slot": "banana"}, "slot", "武器槽位"),
            ({"style": "banana"}, "style", "模型姿态"),
            ({"mag": 0}, "mag", "不得小于"),
            ({"reserve": -1}, "reserve", "不得小于"),
            ({"hip": 0}, "hip", "必须大于"),
            ({"pellets": 0}, "pellets", "不得小于"),
            ({"price": 1.5}, "price", "整数"),
            ({"optic": "no_such_optic"}, "optic", "不在 ATTACHMENTS"),
            ({"ammo": "no_such_ammo"}, "ammo", "不存在"),
            ({"caliber_id": "no_such_caliber"}, "caliber_id", "不在 Items.CALIBERS"),
        ]
        for overrides, key, text in cases:
            with self.subTest(key=key, overrides=overrides):
                self.data["content"] = {"weapons": [self.new_weapon(**overrides)]}
                self.assertBad("content.weapons[0]." + key, text)
        other_attachment = sorted(x for x in self.refs.attachment_pairs if x[0] != "optic")[0][1]
        self.data["content"] = {"weapons": [self.new_weapon(optic=other_attachment)]}
        self.assertBad("content.weapons[0].optic", "不在 ATTACHMENTS")

    def test_weapon_id_collisions_and_duplicates(self):
        builtin_id = sorted(self.refs.weapon_ids)[0]
        self.data["content"] = {"weapons": [self.new_weapon(id=builtin_id)]}
        self.assertBad("content.weapons[0].id", "与内置武器相同")
        self.data["content"] = {"weapons": [self.new_weapon(), self.new_weapon()]}
        self.assertBad("content.weapons[1].id", "重复")

    def test_weapon_overrides_scope_and_immutable_id(self):
        self.data["content"] = {"weapon_overrides": {"ar15": {"price": 1234}}}
        self.assertGood()
        self.data["content"] = {"weapons": [self.new_weapon()],
                                "weapon_overrides": {"test_rifle": {"price": 2345}}}
        self.assertGood()
        self.data["content"] = {"weapon_overrides": {"no_such_weapon": {"price": 1}}}
        self.assertBad('content.weapon_overrides["no_such_weapon"]', "不存在")
        self.data["content"] = {"weapon_overrides": {"ar15": {"id": "renamed"}}}
        self.assertBad('content.weapon_overrides["ar15"].id', "不能修改武器 id")
        self.data["content"] = {"weapon_overrides": {"ar15": {"mag": 0}}}
        self.assertBad('content.weapon_overrides["ar15"].mag', "不得小于")

    def test_enemies_and_enemy_overrides(self):
        self.data["content"] = {"enemies": [{"id": "test_enemy", "kind": "test_enemy_kind", "label": "测试敌人"}],
                                "enemy_overrides": {"test_enemy_kind": {"label": "改过的敌人"}}}
        self.assertGood()
        builtin_kind = sorted(self.refs.enemy_kinds)[0]
        self.data["content"] = {"enemies": [{"id": "test_enemy", "kind": builtin_kind}]}
        self.assertBad("content.enemies[0].kind", "与内置兵种相同")
        self.data["content"] = {"enemies": [{"id": "test_enemy", "kind": "test_kind"},
                                            {"id": "test_enemy_2", "kind": "test_kind"}]}
        self.assertBad("content.enemies[1].kind", "重复")
        self.data["content"] = {"enemies": [{"id": "test_enemy", "kind": "test_kind"}, {"id": "test_enemy_2"}]}
        self.assertBad("content.enemies[1].kind", "缺少必填字段")
        self.data["content"] = {"enemy_overrides": {"no_such_kind": {"label": "x"}}}
        self.assertBad('content.enemy_overrides["no_such_kind"]', "不存在")
        self.data["content"] = {"enemy_overrides": {builtin_kind: {"kind": "renamed"}}}
        self.assertBad('content.enemy_overrides["%s"].kind' % builtin_kind, "不能修改 kind")

    def test_enemy_and_model_references_to_package_entries(self):
        self.data["content"] = {
            "items": [{"id": "test_ammo", "kind": "ammo", "name": "测试弹药"}],
            "weapons": [self.new_weapon(ammo="test_ammo")],
            "enemies": [{"id": "test_enemy", "kind": "test_enemy_kind", "label": "测试敌人"}],
            "models": {
                "weapon:test_rifle": "user://dlc/minimal/test_rifle.glb",
                "character:test_enemy_kind": "user://mods/dlc/minimal/test_enemy.glb",
            },
        }
        self.assertGood()


class ModelPathTest(ValidatorCase):
    def check_bad_model(self, key, value, contains):
        self.data["content"] = {"models": {key: value}}
        field = 'content.models["%s"]' % key
        self.assertBad(field, contains)

    def test_good_prefixes_accepted(self):
        for value in ("user://dlc/minimal/a.glb", "user://mods/dlc/minimal/sub/a.glb"):
            with self.subTest(value=value):
                self.data["content"] = {"models": {"weapon:ar15": value}}
                self.assertGood()

    def test_bad_prefixes_and_traversal(self):
        cases = [
            ("res://dlc/other_pack/a.glb", "不符合"),
            ("user://dlc/other_pack/a.glb", "不符合"),
            ("dlc/minimal/a.glb", "不符合"),
            ("user://dlc/minimal/a.tscn", ".glb"),
            ("user://dlc/minimal/../a.glb", ".."),
            ("user://dlc/minimal\\a.glb", "正斜杠"),
            ("user://dlc/minimal/", "缺少文件名"),
            ("", "不能为空"),
            ("res://dlc/minimal/no_such_file.glb", "不存在"),
        ]
        for value, contains in cases:
            with self.subTest(value=value):
                self.check_bad_model("weapon:ar15", value, contains)

    def test_model_keys_must_reference_existing_entries(self):
        self.check_bad_model("weapon:no_such_weapon", "user://dlc/minimal/a.glb", "不存在")
        self.check_bad_model("character:no_such_kind", "user://dlc/minimal/a.glb", "不存在")
        self.check_bad_model("prop:ar15", "user://dlc/minimal/a.glb", "前缀")
        self.check_bad_model("ar15", "user://dlc/minimal/a.glb", "格式错误")


class ChapterAndLoadoutTest(ValidatorCase):
    def chapter(self):
        return self.data["chapters"][0]

    def test_unknown_chapter_field(self):
        self.chapter()["extra_field"] = 1
        self.assertBad("chapters[0].extra_field", "未知章节字段")

    def test_chapter_id_required_unique_and_reserved(self):
        self.chapter()["id"] = "01"
        self.assertBad("chapters[0].id", "内置战役章节冲突")
        self.chapter()["id"] = ""
        self.assertBad("chapters[0].id", "不能为空")
        second = copy.deepcopy(self.base["chapters"][0])
        self.data = copy.deepcopy(self.base)
        self.data["chapters"].append(second)
        self.assertBad("chapters[1].id", "重复")

    def test_chapter_enums_and_numbers(self):
        cases = [
            ("map_id", "atlantis", "地图 id"),
            ("map_size", "huge", "地图尺寸"),
            ("time_mode", "noon", "时段模式"),
            ("faction", "aliens", "派系 id"),
            ("extra_faction", "aliens", "增援派系 id"),
            ("enemy_count", -2, "不得小于"),
            ("allies", -1, "不得小于"),
            ("objectives", ["unknown_goal"], "未知目标类型"),
            ("extraction", "yes", "布尔值"),
        ]
        for key, value, text in cases:
            with self.subTest(key=key):
                self.data = copy.deepcopy(self.base)
                self.chapter()[key] = value
                field = "chapters[0].objectives[0]" if key == "objectives" else "chapters[0]." + key
                self.assertBad(field, text)

    def test_tips_structure(self):
        self.chapter()["tips"] = [{"text": "缺少时间"}]
        self.assertBad("chapters[0].tips[0].at", "缺少必填字段")
        self.chapter()["tips"] = [{"at": -1, "text": "负时间"}]
        self.assertBad("chapters[0].tips[0].at", "不得小于")
        self.chapter()["tips"] = [{"at": 1, "text": "", "extra": 1}]
        self.assertBad("chapters[0].tips[0].text", "不能为空")
        self.assertBad("chapters[0].tips[0].extra", "未知提示字段")

    def test_loadout_unknown_fields_and_slots(self):
        self.loadout()["mystery"] = 1
        self.loadout()["slots"]["optic"] = "reddot_tube"
        self.loadout()["slots"]["sidearm"] = "no_such_weapon"
        self.assertBad("chapters[0].loadout.mystery", "未知 loadout 字段")
        self.assertBad("chapters[0].loadout.slots.optic", "未知武器槽位")
        self.assertBad("chapters[0].loadout.slots.sidearm", "不存在")

    def test_attachment_must_belong_to_equipped_weapon_and_valid_slot(self):
        not_equipped = sorted(self.refs.weapon_ids - {"ar15", "pistol"})[0]
        self.loadout()["attachments"][not_equipped] = {"optic": "reddot_tube"}
        self.assertBad('chapters[0].loadout.attachments["%s"]' % not_equipped, "不在本配装的 slots 中")
        self.loadout()["attachments"] = {"ar15": {"laser": "reddot_tube"}}
        self.assertBad('chapters[0].loadout.attachments["ar15"].laser', "未知配件槽位")
        self.loadout()["attachments"] = {"ar15": {"optic": "no_such_optic"}}
        self.assertBad('chapters[0].loadout.attachments["ar15"].optic', "不在槽位")

    def test_ammo_requires_slot_type_and_nonnegative_integers(self):
        del self.loadout()["slots"]["sidearm"]
        self.assertBad("chapters[0].loadout.ammo.sidearm", "未配置武器或槽位为空")
        self.data = copy.deepcopy(self.base)
        self.loadout()["ammo"]["large1"]["type"] = "no_such_ammo"
        self.loadout()["ammo"]["sidearm"]["magazines"] = -1
        self.loadout()["ammo"]["sidearm"]["loose"] = 1.5
        self.assertBad("chapters[0].loadout.ammo.large1.type", "不存在")
        self.assertBad("chapters[0].loadout.ammo.sidearm.magazines", "不得小于")
        self.assertBad("chapters[0].loadout.ammo.sidearm.loose", "整数")
        del self.loadout()["ammo"]["sidearm"]["type"]
        self.assertBad("chapters[0].loadout.ammo.sidearm.type", "缺少必填字段")
        self.loadout()["ammo"]["optic"] = {"type": "ammo_9mm_fmj"}
        self.assertBad("chapters[0].loadout.ammo.optic", "未知弹药槽位")

    def test_gear_references_plate_level_and_consumables(self):
        self.loadout()["carrier"] = "no_such_carrier"
        self.loadout()["plate_level"] = 9
        self.loadout()["throwables"] = {"nuke": 1}
        self.loadout()["medical"] = {"vital_monitor": 1}
        self.loadout()["support_carry"] = -1
        self.assertBad("chapters[0].loadout.carrier", "未知防弹衣载体")
        self.assertBad("chapters[0].loadout.plate_level", "插板等级无效")
        self.assertBad("chapters[0].loadout.throwables.nuke", "未知投掷物")
        self.assertBad("chapters[0].loadout.medical.vital_monitor", "不在 MEDICAL_IDS")
        self.assertBad("chapters[0].loadout.support_carry", "不得小于")

    def test_loadout_can_use_new_weapon_and_dlc_ammo(self):
        self.data["content"] = {
            "items": [{"id": "test_ammo", "kind": "ammo", "name": "测试弹药"}],
            "weapons": [self.new_weapon(ammo="test_ammo")],
        }
        self.loadout()["slots"] = {"large1": "test_rifle", "sidearm": ""}
        self.loadout()["attachments"] = {}
        self.loadout()["ammo"] = {"large1": {"type": "test_ammo", "magazines": 2, "loose": 0}}
        self.assertGood()


if __name__ == "__main__":
    unittest.main(verbosity=2)
