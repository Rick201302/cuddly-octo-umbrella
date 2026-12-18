extends "res://scripts/ui/terminal/apps/supply_app.gd"

## ARMORY 军械库已并入军需处：桌面只保留「军需处」一个入口。
## 这里保留兼容壳，旧调用方若仍 preload/new 这个脚本，打开就是军需处的「武器」分区，
## 买断与装配提示都在军需处货架里，不再单独维护一份列表。
