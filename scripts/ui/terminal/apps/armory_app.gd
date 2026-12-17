extends "res://scripts/ui/terminal/apps/supply_app.gd"

## ARMORY 军械库已并入超市：桌面只保留「超市」一个入口。
## 这里保留兼容壳，旧调用方若仍 preload/new 这个脚本，打开就是超市的「武器」分区，
## 买断与装配提示都在超市货架里，不再单独维护一份列表。
