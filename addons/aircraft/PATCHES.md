# addons/aircraft 本地补丁说明

上游：wmigor/godot-aircraft-plugin（MIT），Asset Library "Aircraft" 3.0，脚本纯 GDScript。
下载：https://github.com/wmigor/godot-aircraft-plugin

## 补丁 1：find_children 按脚本类名过滤在本项目不生效

- 文件：`scripts/motor.gd`（_ready）、`scripts/aircraft_body_3d.gd`（_find_objects）
- 原写法：`find_children("*", "Motor")` / `find_children("*", "VehicleThruster3D")`
- 现象：Godot 4.7.2 下 `Object.is_class("Motor")` 返回 false（脚本类不在 ClassDB 里，
  `ClassDB.class_exists("Motor") == false`），find_children 的类型过滤一个子节点都匹配不到：
  Motor._thrusters 为空 → 转速恒 0；AircraftBody3D._motors/_rotors 为空 → 总距传不到旋翼。
- 改法：`find_children("*", "Node3D", true, false)` 取回全部节点，再用 GDScript 的
  `child is Xxx` 判定（is 编译成脚本类继承检查，不受 is_class 限制）。
- 标记：源码里搜索 `[patch:find-children-script-class]`。

升级上游时注意：这三处会被覆盖，需要重新打。
