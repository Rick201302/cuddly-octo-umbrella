extends "res://scripts/ui/terminal/terminal_app.gd"

## 军需处（QUARTERMASTER）：塔科夫式采购工作台。
## 左货架单击选中查看详情，双击/按钮/拖入右栏加入待购；只有明确点「确认购买」才调用原 GameState 购买入口。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

const CATEGORIES := [
    {"id": "weapon", "name": "武器"},
    {"id": "gear", "name": "装具"},
    {"id": "item", "name": "物品"},
    {"id": "throwable", "name": "手雷"},
    {"id": "support", "name": "支援标记物"},
    {"id": "attachment", "name": "配件"},
    {"id": "optic", "name": "瞄具"},
    {"id": "ammo", "name": "弹药"},
]
## 装具分区下的二级筛选：按部位/类型看货，和塔科夫商人的装备页一样先分大类再分件。
const GEAR_FILTERS := [
    {"id": "all", "name": "全部"},
    {"id": "helmet", "name": "头盔"},
    {"id": "mask", "name": "面罩"},
    {"id": "headset", "name": "耳机"},
    {"id": "carrier", "name": "防弹衣"},
    {"id": "plate", "name": "插板"},
    {"id": "rig", "name": "胸挂"},
]
const GEAR_KIND_NAMES := {
    "carrier": "防弹衣", "helmet": "头盔", "mask": "面罩",
    "headset": "耳机", "rig": "胸挂", "plate": "插板",
}
const GRID_COLUMNS := 3
const SLOT_SIZE := Vector2(184, 118)
const DRAG_TYPE := "supply_item"
const MAX_QTY_PER_SKU := 99


## 一个暗区货格：面板不画默认底，由 _draw 自己铺暗底、细格线与四角定位角标。
class GridSlot extends PanelContainer:
    signal focus_requested
    signal add_requested

    const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

    var item: Dictionary = {}
    var app: Node = null
    var slot_index := 0
    var _hover := false
    var _selected := false

    func setup(data: Dictionary, index: int, owner_app: Node) -> void:
        item = data
        slot_index = index
        app = owner_app
        custom_minimum_size = Vector2(184, 118)
        size_flags_horizontal = Control.SIZE_EXPAND_FILL
        mouse_filter = Control.MOUSE_FILTER_STOP
        mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
        add_theme_stylebox_override("panel", StyleBoxEmpty.new())
        tooltip_text = "%s
单击查看详情；双击或点按钮加入待购。" % String(item.get("tip", ""))
        name = "Slot_%s_%s" % [String(item.get("cat", "")), String(item.get("id", ""))]
        set_meta("darkzone_grid_slot", true)
        set_meta("slot_category", String(item.get("cat", "")))
        set_meta("slot_id", String(item.get("id", "")))
        mouse_entered.connect(_on_mouse_entered)
        mouse_exited.connect(_on_mouse_exited)
        build_content()

    func set_selected(value: bool) -> void:
        if _selected == value:
            return
        _selected = value
        queue_redraw()

    func _on_mouse_entered() -> void:
        _hover = true
        queue_redraw()

    func _on_mouse_exited() -> void:
        _hover = false
        queue_redraw()

    func _notification(what: int) -> void:
        if what == NOTIFICATION_RESIZED:
            queue_redraw()

    ## 暗区网格绘制：深色槽底 + 16px 细格线 + 内嵌定位框 + 四角角标 + 顶部色条。
    func _draw() -> void:
        var w := size.x
        var h := size.y
        if w <= 0.0 or h <= 0.0:
            return
        var can_buy := bool(item.get("can_buy", false))
        var base := TacticalUIScript.SURFACE_CARD
        if not can_buy:
            base = TacticalUIScript.SURFACE_DISABLED
        if _selected:
            base = TacticalUIScript.SURFACE_PRESSED
        elif _hover and can_buy:
            base = TacticalUIScript.SURFACE_HOVER
        draw_rect(Rect2(Vector2.ZERO, size), base, true)
        # 暗区背景细格线
        var step := 16.0
        var line_col := Color(1.0, 1.0, 1.0, 0.035)
        var x := step
        while x < w:
            draw_line(Vector2(x, 0.0), Vector2(x, h), line_col, 1.0)
            x += step
        var y := step
        while y < h:
            draw_line(Vector2(0.0, y), Vector2(w, y), line_col, 1.0)
            y += step
        # 内嵌货位框
        var inner := TacticalUIScript.ACCENT if _selected else (TacticalUIScript.ACCENT_DIM if can_buy else TacticalUIScript.BORDER_SUBTLE)
        inner.a = 0.9 if _selected else (0.55 if can_buy else 0.5)
        draw_rect(Rect2(7.0, 7.0, w - 14.0, h - 14.0), inner, false, 2.0 if _selected else 1.0)
        # 四角定位角标
        var mark := TacticalUIScript.ACCENT_HOVER if _selected else (TacticalUIScript.ACCENT if (_hover and can_buy) else (TacticalUIScript.ACCENT_DIM if can_buy else TacticalUIScript.TEXT_FAINT))
        var arm := 9.0
        var pad := 2.0
        draw_line(Vector2(pad, pad), Vector2(pad + arm, pad), mark, 2.0)
        draw_line(Vector2(pad, pad), Vector2(pad, pad + arm), mark, 2.0)
        draw_line(Vector2(w - pad, pad), Vector2(w - pad - arm, pad), mark, 2.0)
        draw_line(Vector2(w - pad, pad), Vector2(w - pad, pad + arm), mark, 2.0)
        draw_line(Vector2(pad, h - pad), Vector2(pad + arm, h - pad), mark, 2.0)
        draw_line(Vector2(pad, h - pad), Vector2(pad, h - pad - arm), mark, 2.0)
        draw_line(Vector2(w - pad, h - pad), Vector2(w - pad - arm, h - pad), mark, 2.0)
        draw_line(Vector2(w - pad, h - pad), Vector2(w - pad, h - pad - arm), mark, 2.0)
        # 顶部色条：选中/在售亮琥珀，灰掉则弱描边
        var top_col := TacticalUIScript.ACCENT_HOVER if _selected else (TacticalUIScript.ACCENT if can_buy else TacticalUIScript.BORDER_SUBTLE)
        draw_rect(Rect2(0.0, 0.0, w, 2.0), top_col, true)
        # 右下角条码刻度
        var bar_col := TacticalUIScript.TEXT_FAINT
        bar_col.a = 0.6
        var bx := w - 34.0
        var bars := [3.0, 1.0, 2.0, 1.0, 3.0, 2.0, 1.0]
        for i in bars.size():
            draw_rect(Rect2(bx, h - 9.0, float(bars[i]), 3.0), bar_col, true)
            bx += float(bars[i]) + 1.0

    func build_content() -> void:
        var pad := MarginContainer.new()
        pad.add_theme_constant_override("margin_left", 10)
        pad.add_theme_constant_override("margin_right", 10)
        pad.add_theme_constant_override("margin_top", 8)
        pad.add_theme_constant_override("margin_bottom", 6)
        pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(pad)
        var col := VBoxContainer.new()
        col.add_theme_constant_override("separation", 2)
        col.mouse_filter = Control.MOUSE_FILTER_IGNORE
        pad.add_child(col)

        var top := HBoxContainer.new()
        top.add_theme_constant_override("separation", 4)
        top.mouse_filter = Control.MOUSE_FILTER_IGNORE
        col.add_child(top)
        var code := _make_label("%s-%02d" % [String(item.get("code", "ITM")), slot_index + 1], 10, TacticalUIScript.ACCENT_DIM)
        code.name = "CodeLabel"
        code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        top.add_child(code)
        var status_col := TacticalUIScript.SUCCESS if bool(item.get("owned", false)) else (TacticalUIScript.ACCENT if bool(item.get("can_buy", false)) else TacticalUIScript.TEXT_DIM)
        var status := _make_label(String(item.get("status", "")), 10, status_col)
        status.name = "StatusLabel"
        top.add_child(status)

        var name_label := _make_label(String(item.get("name", "")), 13, TacticalUIScript.TEXT_PRIMARY)
        name_label.name = "NameLabel"
        name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        name_label.clip_text = true
        name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        col.add_child(name_label)

        var sub := _make_label(String(item.get("sub", "")), 10, TacticalUIScript.TEXT_DIM)
        sub.name = "SubLabel"
        sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        sub.clip_text = true
        sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        col.add_child(sub)

        var spacer := Control.new()
        spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
        spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
        col.add_child(spacer)

        var bottom := HBoxContainer.new()
        bottom.add_theme_constant_override("separation", 4)
        bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
        col.add_child(bottom)
        var price := _make_label("¥%s" % _money(int(item.get("price", 0))), 12, TacticalUIScript.ACCENT if bool(item.get("can_buy", false)) else TacticalUIScript.TEXT_DIM)
        price.name = "PriceLabel"
        price.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        bottom.add_child(price)

        var buy := Button.new()
        buy.name = "BuyButton"
        buy.custom_minimum_size = Vector2(76, 24)
        buy.focus_mode = Control.FOCUS_NONE
        buy.clip_text = true
        buy.add_theme_font_size_override("font_size", 11)
        var can_buy := bool(item.get("can_buy", false))
        if can_buy:
            buy.text = "加入待购"
            buy.tooltip_text = "加入右侧待购清单，尚未扣款；确认购买时才结算。"
        else:
            var disabled_text := String(item.get("action", ""))
            if not (disabled_text in ["未解锁", "已达上限", "已拥有"]):
                disabled_text = String(item.get("status", "不可购买"))
            buy.text = disabled_text
            buy.disabled = true
            buy.tooltip_text = String(item.get("tip", "当前不可购买"))
        _style_action_button(buy, can_buy)
        buy.pressed.connect(_on_add_pressed)
        bottom.add_child(buy)

    func _style_action_button(btn: Button, enabled: bool) -> void:
        if enabled:
            btn.add_theme_stylebox_override("normal", TacticalUIScript.make_box(TacticalUIScript.ACCENT, TacticalUIScript.ACCENT, 0, 1, 6, 2))
            btn.add_theme_stylebox_override("hover", TacticalUIScript.make_box(TacticalUIScript.ACCENT_HOVER, TacticalUIScript.ACCENT_HOVER, 0, 1, 6, 2))
            btn.add_theme_stylebox_override("pressed", TacticalUIScript.make_box(TacticalUIScript.ACCENT_DIM, TacticalUIScript.ACCENT_DIM, 0, 1, 6, 2))
            btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_DARK)
            btn.add_theme_color_override("font_hover_color", TacticalUIScript.TEXT_DARK)
            btn.add_theme_color_override("font_pressed_color", TacticalUIScript.TEXT_DARK)
        else:
            btn.add_theme_stylebox_override("normal", TacticalUIScript.make_box(TacticalUIScript.SURFACE_DISABLED, TacticalUIScript.BORDER_SUBTLE, 0, 1, 6, 2))
            btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_DISABLED)
            btn.add_theme_color_override("font_hover_color", TacticalUIScript.TEXT_DISABLED)
            btn.add_theme_color_override("font_pressed_color", TacticalUIScript.TEXT_DISABLED)

    func _make_label(text: String, font_size: int, color: Color) -> Label:
        var l := Label.new()
        l.text = text
        l.add_theme_font_size_override("font_size", font_size)
        l.add_theme_color_override("font_color", color)
        l.mouse_filter = Control.MOUSE_FILTER_IGNORE
        return l

    func _money(value: int) -> String:
        var s := str(maxi(value, 0))
        var out := ""
        while s.length() > 3:
            out = "," + s.substr(s.length() - 3) + out
            s = s.substr(0, s.length() - 3)
        return s + out

    func _on_add_pressed() -> void:
        add_requested.emit()

    ## 单击只选中看详情，双击才加入待购；绝不在货格直接扣款。
    func _gui_input(event: InputEvent) -> void:
        if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            accept_event()
            focus_requested.emit()
            if event.double_click:
                add_requested.emit()

    ## 拖到右侧采购栏只是加入待购，不结算。
    func _get_drag_data(_at_position: Vector2) -> Variant:
        if not bool(item.get("can_buy", false)):
            return null
        var preview := PanelContainer.new()
        preview.add_theme_stylebox_override("panel", TacticalUIScript.make_box(TacticalUIScript.SURFACE_PRESSED, TacticalUIScript.ACCENT, 0, 1, 10, 6))
        var pl := Label.new()
        pl.text = "加入待购  %s  ¥%d" % [String(item.get("name", "")), int(item.get("price", 0))]
        pl.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
        pl.add_theme_color_override("font_color", TacticalUIScript.ACCENT_HOVER)
        preview.add_child(pl)
        set_drag_preview(preview)
        return drag_payload()

    ## 拖拽负载（单独拆出，方便检查脚本直接取用，不触发真实拖拽预览）。
    func drag_payload() -> Dictionary:
        if not bool(item.get("can_buy", false)):
            return {}
        return {"type": "supply_item", "cat": String(item.get("cat", "")), "id": String(item.get("id", ""))}


## 右侧采购栏：整栏都是拖拽落点，接受商品后只加入待购清单。
class CartDrop extends PanelContainer:
    var app: Node = null
    var _hot := false

    func _ready() -> void:
        _apply_style()

    func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
        var ok := data is Dictionary and String(data.get("type", "")) == DRAG_TYPE
        if ok:
            _set_hot(true)
        return ok

    func _drop_data(_at_position: Vector2, data: Variant) -> void:
        _set_hot(false)
        if app != null and data is Dictionary:
            app.call("_add_to_cart_from_drag", String(data.get("cat", "")), String(data.get("id", "")))

    func _notification(what: int) -> void:
        if what == NOTIFICATION_DRAG_END or what == NOTIFICATION_MOUSE_EXIT:
            _set_hot(false)

    func _set_hot(value: bool) -> void:
        if _hot == value:
            return
        _hot = value
        _apply_style()

    func _apply_style() -> void:
        var border := TacticalUIScript.ACCENT if _hot else TacticalUIScript.BORDER_SUBTLE
        var bg := TacticalUIScript.SURFACE_HOVER if _hot else TacticalUIScript.SURFACE
        add_theme_stylebox_override("panel", TacticalUIScript.make_box(bg, border, 0, 2 if _hot else 1, 8, 8))


var _grid: GridContainer
var _cash: Label
var _feed: Label
var _limits: Label
var _tray: CartDrop
var _tabs: Dictionary = {}
var _gear_row: HBoxContainer = null
var _gear_tabs: Dictionary = {}
var _gear_filter := "all"
var _category := "weapon"
var _last_purchase: Dictionary = {}
var _last_error := ""

var _search_edit: LineEdit = null
var _search_clear: Button = null
var _result_label: Label = null
var _empty_label: Label = null
var _search_query := ""

var _selected_cat := ""
var _selected_id := ""
var _detail_kind: Label = null
var _detail_name: Label = null
var _detail_price: Label = null
var _detail_attr: Label = null
var _detail_limit: Label = null
var _detail_desc: Label = null

## key = "cat:id" -> {cat,id,qty,price}；待购只存在内存，不碰 GameState。
var _cart: Dictionary = {}
var _cart_list: VBoxContainer = null
var _cart_scroll: ScrollContainer = null
var _cart_empty: Label = null
var _cart_count_label: Label = null
var _cart_total: Label = null
var _confirm_btn: Button = null
var _clear_cart_btn: Button = null


func _build() -> void:
    name = "SupplyApp"
    size_flags_vertical = Control.SIZE_EXPAND_FILL
    set_meta("app_id", "supply")
    add_theme_constant_override("separation", 5)
    _build_header()
    _build_search()
    _build_tabs()
    add_child(TacticalUIScript.hline())
    _build_body()
    _refresh()


func _build_header() -> void:
    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", 10)
    add_child(head)

    var titles := VBoxContainer.new()
    titles.add_theme_constant_override("separation", 0)
    titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    head.add_child(titles)

    var title := Label.new()
    title.text = "军需处 · QUARTERMASTER"
    title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
    title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
    titles.add_child(title)

    var wallet := VBoxContainer.new()
    wallet.add_theme_constant_override("separation", 0)
    wallet.alignment = BoxContainer.ALIGNMENT_CENTER
    head.add_child(wallet)

    var cash_cap := Label.new()
    cash_cap.text = "CREDITS // 余额"
    cash_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    cash_cap.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
    cash_cap.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
    wallet.add_child(cash_cap)

    _cash = Label.new()
    _cash.name = "CashLabel"
    _cash.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    _cash.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
    _cash.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
    wallet.add_child(_cash)


func _build_search() -> void:
    var row := HBoxContainer.new()
    row.name = "SearchRow"
    row.add_theme_constant_override("separation", 6)
    add_child(row)

    _search_edit = LineEdit.new()
    _search_edit.name = "SearchInput"
    _search_edit.placeholder_text = "搜索名称、口径、类别…（空格分隔多关键词）"
    _search_edit.clear_button_enabled = true
    _search_edit.custom_minimum_size = Vector2(0, 26)
    _search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _search_edit.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
    _search_edit.text_changed.connect(_on_search_changed)
    row.add_child(_search_edit)

    _search_clear = Button.new()
    _search_clear.name = "SearchClearButton"
    _search_clear.text = "清空"
    _search_clear.custom_minimum_size = Vector2(44, 26)
    _search_clear.focus_mode = Control.FOCUS_NONE
    _search_clear.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
    _style_compact_button(_search_clear)
    _search_clear.disabled = true
    _search_clear.pressed.connect(_clear_search)
    row.add_child(_search_clear)

    _result_label = Label.new()
    _result_label.name = "SearchResultLabel"
    _result_label.text = "共 0 件"
    _result_label.custom_minimum_size = Vector2(102, 0)
    _result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    _result_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    _result_label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
    _result_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
    row.add_child(_result_label)


func _build_tabs() -> void:
    var row := HBoxContainer.new()
    row.name = "CategoryTabs"
    row.add_theme_constant_override("separation", 4)
    add_child(row)
    for cat in CATEGORIES:
        var id := String(cat.get("id", ""))
        var btn := Button.new()
        btn.name = "Tab_" + id
        btn.text = String(cat.get("name", ""))
        btn.focus_mode = Control.FOCUS_NONE
        btn.custom_minimum_size = Vector2(90, 27)
        btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        btn.clip_text = true
        btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
        btn.pressed.connect(_set_category.bind(id))
        btn.set_meta("category", id)
        row.add_child(btn)
        _tabs[id] = btn
    # 装具二级筛选条：只有切到装具分区才显示。
    _gear_row = HBoxContainer.new()
    _gear_row.name = "GearFilters"
    _gear_row.add_theme_constant_override("separation", 4)
    _gear_row.visible = false
    add_child(_gear_row)
    for gf in GEAR_FILTERS:
        var gid := String(gf.get("id", ""))
        var gbtn := Button.new()
        gbtn.name = "GearFilter_" + gid
        gbtn.text = String(gf.get("name", gid))
        gbtn.focus_mode = Control.FOCUS_NONE
        gbtn.custom_minimum_size = Vector2(66, 24)
        gbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        gbtn.clip_text = true
        gbtn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
        gbtn.pressed.connect(_set_gear_filter.bind(gid))
        gbtn.set_meta("gear_filter", gid)
        _gear_row.add_child(gbtn)
        _gear_tabs[gid] = gbtn


func _build_body() -> void:
    var split := HBoxContainer.new()
    split.name = "ShopSplit"
    split.size_flags_vertical = Control.SIZE_EXPAND_FILL
    split.add_theme_constant_override("separation", 8)
    add_child(split)

    var shop_col := VBoxContainer.new()
    shop_col.name = "ShopColumn"
    shop_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    shop_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
    shop_col.add_theme_constant_override("separation", 4)
    split.add_child(shop_col)

    var scroll := ScrollContainer.new()
    scroll.name = "ShopScroll"
    scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    shop_col.add_child(scroll)

    var list_col := VBoxContainer.new()
    list_col.name = "ShopList"
    list_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    list_col.add_theme_constant_override("separation", 8)
    scroll.add_child(list_col)

    _grid = GridContainer.new()
    _grid.name = "ShopGrid"
    _grid.columns = GRID_COLUMNS
    _grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _grid.add_theme_constant_override("h_separation", 6)
    _grid.add_theme_constant_override("v_separation", 6)
    _grid.set_meta("darkzone_grid", true)
    _grid.set_meta("columns", GRID_COLUMNS)
    list_col.add_child(_grid)

    _empty_label = _ui_label("", TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_DIM)
    _empty_label.name = "EmptyState"
    _empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    _empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _empty_label.custom_minimum_size = Vector2(0, 96)
    _empty_label.visible = false
    list_col.add_child(_empty_label)

    _build_rail(split)


func _build_rail(parent: Node) -> void:
    _tray = CartDrop.new()
    _tray.name = "CartRail"
    _tray.app = self
    _tray.set_meta("supply_drop_target", true)
    _tray.set_meta("cart_drop_target", true)
    _tray.custom_minimum_size = Vector2(196, 0)
    _tray.size_flags_vertical = Control.SIZE_EXPAND_FILL
    parent.add_child(_tray)

    var col := VBoxContainer.new()
    col.name = "CartRailBody"
    col.add_theme_constant_override("separation", 4)
    _tray.add_child(col)

    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", 4)
    col.add_child(head)
    var title := _ui_label("采购清单 // CART", TacticalUIScript.FONT_SM, TacticalUIScript.ACCENT)
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    head.add_child(title)
    _cart_count_label = _ui_label("0 项", 10, TacticalUIScript.TEXT_DIM)
    _cart_count_label.name = "CartCountLabel"
    head.add_child(_cart_count_label)

    # 选中详情：固定高度内可滚动，宽度贴合 196px 右栏，不把确认按钮顶出窗口。
    var detail_panel := PanelContainer.new()
    detail_panel.name = "DetailPanel"
    detail_panel.add_theme_stylebox_override("panel", TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER_SUBTLE, 0, 1, 5, 4))
    col.add_child(detail_panel)
    var detail_scroll := ScrollContainer.new()
    detail_scroll.name = "DetailScroll"
    detail_scroll.custom_minimum_size = Vector2(0, 112)
    detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    detail_panel.add_child(detail_scroll)
    var detail_box := VBoxContainer.new()
    detail_box.name = "DetailBox"
    detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    detail_box.add_theme_constant_override("separation", 2)
    detail_scroll.add_child(detail_box)

    _detail_kind = _ui_label("物品检视", 10, TacticalUIScript.ACCENT)
    _detail_kind.name = "DetailKindLabel"
    detail_box.add_child(_detail_kind)
    _detail_name = _ui_label("未选中商品", 12, TacticalUIScript.TEXT_PRIMARY)
    _detail_name.name = "DetailNameLabel"
    _detail_name.clip_text = true
    _detail_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    detail_box.add_child(_detail_name)
    _detail_price = _ui_label("", 11, TacticalUIScript.ACCENT)
    _detail_price.name = "DetailPriceLabel"
    _detail_price.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    detail_box.add_child(_detail_price)
    _detail_attr = _ui_label("", 10, TacticalUIScript.TEXT_PRIMARY)
    _detail_attr.name = "DetailAttrLabel"
    _detail_attr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    detail_box.add_child(_detail_attr)
    _detail_limit = _ui_label("", 10, TacticalUIScript.TEXT_MUTED)
    _detail_limit.name = "DetailLimitLabel"
    _detail_limit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    detail_box.add_child(_detail_limit)
    _detail_desc = _ui_label("", 10, TacticalUIScript.TEXT_DIM)
    _detail_desc.name = "DetailDescLabel"
    _detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    detail_box.add_child(_detail_desc)

    col.add_child(TacticalUIScript.hline())

    var cart_head := HBoxContainer.new()
    cart_head.add_theme_constant_override("separation", 4)
    col.add_child(cart_head)
    var cart_title := _ui_label("待购清单", 11, TacticalUIScript.ACCENT)
    cart_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    cart_head.add_child(cart_title)
    _clear_cart_btn = Button.new()
    _clear_cart_btn.name = "ClearCartButton"
    _clear_cart_btn.text = "清空"
    _clear_cart_btn.custom_minimum_size = Vector2(38, 20)
    _clear_cart_btn.focus_mode = Control.FOCUS_NONE
    _clear_cart_btn.add_theme_font_size_override("font_size", 10)
    _style_compact_button(_clear_cart_btn)
    _clear_cart_btn.disabled = true
    _clear_cart_btn.tooltip_text = "清空待购清单（未扣款）"
    _clear_cart_btn.pressed.connect(clear_cart)
    cart_head.add_child(_clear_cart_btn)

    var cart_host := VBoxContainer.new()
    cart_host.name = "CartHost"
    cart_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
    cart_host.add_theme_constant_override("separation", 2)
    col.add_child(cart_host)

    _cart_empty = _ui_label("待购清单为空
拖入商品或双击货格加入", 10, TacticalUIScript.TEXT_DIM)
    _cart_empty.name = "CartEmptyState"
    _cart_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _cart_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    _cart_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _cart_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _cart_empty.custom_minimum_size = Vector2(0, 42)
    cart_host.add_child(_cart_empty)

    _cart_scroll = ScrollContainer.new()
    _cart_scroll.name = "CartScroll"
    _cart_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    _cart_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _cart_scroll.custom_minimum_size = Vector2(0, 42)
    _cart_scroll.visible = false
    cart_host.add_child(_cart_scroll)

    _cart_list = VBoxContainer.new()
    _cart_list.name = "CartList"
    _cart_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _cart_list.add_theme_constant_override("separation", 3)
    _cart_scroll.add_child(_cart_list)

    _limits = _ui_label("", 10, TacticalUIScript.TEXT_MUTED)
    _limits.name = "LimitsLabel"
    _limits.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    col.add_child(_limits)

    var total_row := HBoxContainer.new()
    total_row.add_theme_constant_override("separation", 4)
    col.add_child(total_row)
    var total_cap := _ui_label("合计", 11, TacticalUIScript.TEXT_DIM)
    total_cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    total_row.add_child(total_cap)
    _cart_total = _ui_label("¥0", 13, TacticalUIScript.ACCENT)
    _cart_total.name = "CartTotalLabel"
    _cart_total.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    total_row.add_child(_cart_total)

    _confirm_btn = Button.new()
    _confirm_btn.name = "ConfirmPurchaseButton"
    _confirm_btn.text = "确认购买 ¥0"
    _confirm_btn.custom_minimum_size = Vector2(0, 30)
    _confirm_btn.focus_mode = Control.FOCUS_NONE
    _confirm_btn.clip_text = true
    _confirm_btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
    _style_primary_compact(_confirm_btn)
    _confirm_btn.disabled = true
    _confirm_btn.tooltip_text = "按清单逐项结算；余额或上限变化时仅保留成功项，失败项留在清单。"
    _confirm_btn.pressed.connect(_on_confirm_pressed)
    col.add_child(_confirm_btn)

    _feed = _ui_label("", 10, TacticalUIScript.TEXT_MUTED)
    _feed.name = "FeedLabel"
    _feed.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _feed.custom_minimum_size = Vector2(0, 28)
    col.add_child(_feed)


func _ui_label(text: String, font_size: int, color: Color) -> Label:
    var l := Label.new()
    l.text = text
    l.add_theme_font_size_override("font_size", font_size)
    l.add_theme_color_override("font_color", color)
    l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    return l


func _style_compact_button(btn: Button) -> void:
    btn.add_theme_stylebox_override("normal", TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER_SUBTLE, 0, 1, 4, 2))
    btn.add_theme_stylebox_override("hover", TacticalUIScript.make_box(TacticalUIScript.SURFACE_HOVER, TacticalUIScript.ACCENT_HOVER, 0, 1, 4, 2))
    btn.add_theme_stylebox_override("pressed", TacticalUIScript.make_box(TacticalUIScript.SURFACE_PRESSED, TacticalUIScript.ACCENT, 0, 1, 4, 2))
    btn.add_theme_stylebox_override("disabled", TacticalUIScript.make_box(TacticalUIScript.SURFACE_DISABLED, TacticalUIScript.BORDER_SUBTLE, 0, 1, 4, 2))
    btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
    btn.add_theme_color_override("font_hover_color", TacticalUIScript.ACCENT_HOVER)
    btn.add_theme_color_override("font_pressed_color", TacticalUIScript.ACCENT_HOVER)
    btn.add_theme_color_override("font_disabled_color", TacticalUIScript.TEXT_DISABLED)


func _style_primary_compact(btn: Button) -> void:
    btn.add_theme_stylebox_override("normal", TacticalUIScript.make_box(TacticalUIScript.ACCENT, TacticalUIScript.ACCENT, 0, 1, 8, 4))
    btn.add_theme_stylebox_override("hover", TacticalUIScript.make_box(TacticalUIScript.ACCENT_HOVER, TacticalUIScript.ACCENT_HOVER, 0, 1, 8, 4))
    btn.add_theme_stylebox_override("pressed", TacticalUIScript.make_box(TacticalUIScript.ACCENT_DIM, TacticalUIScript.ACCENT_DIM, 0, 1, 8, 4))
    btn.add_theme_stylebox_override("disabled", TacticalUIScript.make_box(TacticalUIScript.SURFACE_DISABLED, TacticalUIScript.BORDER_SUBTLE, 0, 1, 8, 4))
    btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_DARK)
    btn.add_theme_color_override("font_hover_color", TacticalUIScript.TEXT_DARK)
    btn.add_theme_color_override("font_pressed_color", TacticalUIScript.TEXT_DARK)
    btn.add_theme_color_override("font_disabled_color", TacticalUIScript.TEXT_DISABLED)


func _set_category(id: String) -> void:
    if not _tabs.has(id):
        return
    if _category != id:
        _category = id
        _selected_cat = ""
        _selected_id = ""
    _refresh()


func _set_gear_filter(id: String) -> void:
    if not _gear_tabs.has(id):
        return
    _gear_filter = id
    _refresh()


func _on_search_changed(text: String) -> void:
    _search_query = text.strip_edges()
    _refresh()


func set_search_query(text: String) -> void:
    _search_query = text.strip_edges()
    if _search_edit != null and is_instance_valid(_search_edit):
        _search_edit.set_block_signals(true)
        _search_edit.text = text
        _search_edit.set_block_signals(false)
    _refresh()


func _clear_search() -> void:
    set_search_query("")


func _category_name(id: String) -> String:
    for c in CATEGORIES:
        if String(c.get("id", "")) == id:
            return String(c.get("name", id))
    return id


func _entry_matches_query(entry: Dictionary) -> bool:
    if _search_query == "":
        return true
    var hay := _entry_search_haystack(entry)
    for token in _search_query.to_lower().split(" ", false):
        if hay.find(token) < 0:
            return false
    return true


func _entry_search_haystack(entry: Dictionary) -> String:
    var cat := String(entry.get("cat", ""))
    var info := _entry_inspect(entry)
    var parts: Array = [
        cat, String(entry.get("id", "")), String(entry.get("name", "")),
        String(entry.get("sub", "")), String(entry.get("code", "")),
        String(entry.get("status", "")), String(entry.get("action", "")),
        String(entry.get("tip", "")), _category_name(cat),
        String(info.get("kind", "")), String(info.get("title", "")),
        String(info.get("price_stock", "")), String(info.get("meta", "")),
        String(info.get("desc", "")),
    ]
    if cat == "gear":
        var gkind := GameState.gear_kind(String(entry.get("id", "")))
        parts.append(String(GEAR_KIND_NAMES.get(gkind, gkind)))
    return " ".join(parts).to_lower()


func _refresh() -> void:
    if _grid == null:
        return
    _cash.text = "$%s" % _money(int(GameState.credits))
    for id in _tabs.keys():
        var btn: Button = _tabs[id]
        var cat_name := _category_name(String(id))
        btn.text = "%s %d" % [cat_name, _tab_count(String(id))]
        TacticalUIScript.style_tab_button(btn, String(id) == _category)
    if _gear_row != null:
        _gear_row.visible = _category == "gear"
    for fid in _gear_tabs.keys():
        TacticalUIScript.style_choice_button(_gear_tabs[fid], String(fid) == _gear_filter)
    if _search_clear != null:
        _search_clear.disabled = _search_query == ""
    for c in _grid.get_children():
        _grid.remove_child(c)
        c.queue_free()
    var all_rows: Array = _entries(_category)
    var rows: Array = []
    for raw_e in all_rows:
        var e: Dictionary = raw_e
        if _entry_matches_query(e):
            rows.append(e)
    var selected_visible := false
    for i in rows.size():
        var data: Dictionary = rows[i]
        var slot := GridSlot.new()
        slot.setup(data, i, self)
        var is_sel := _selected_cat == String(data.get("cat", "")) and _selected_id == String(data.get("id", ""))
        if is_sel:
            slot.set_selected(true)
            selected_visible = true
        slot.focus_requested.connect(_on_slot_focus.bind(slot))
        slot.add_requested.connect(_on_slot_add_requested.bind(slot))
        _grid.add_child(slot)
    if not selected_visible:
        _selected_cat = ""
        _selected_id = ""
    if _empty_label != null:
        _empty_label.visible = rows.is_empty()
        if rows.is_empty():
            if _search_query != "":
                _empty_label.text = "没有匹配「%s」的商品
清空搜索或换个关键词" % _search_query
            else:
                _empty_label.text = "当前分区暂无商品"
    if _result_label != null:
        if _search_query != "":
            _result_label.text = "显示 %d / %d 件" % [rows.size(), all_rows.size()]
        else:
            _result_label.text = "共 %d 件" % all_rows.size()
    _limits.text = "携带配额 手雷 %d / %d · 支援 %d / %d" % [
        _throwable_total(), GameState.max_throwables(),
        GameState.support_carry_total(), GameState.support_carry_limit()]
    _refresh_cart_ui()
    _refresh_detail_ui()


func _on_slot_focus(slot: GridSlot) -> void:
    if slot == null or not is_instance_valid(slot):
        return
    _select_item(String(slot.item.get("cat", "")), String(slot.item.get("id", "")))


func _on_slot_add_requested(slot: GridSlot) -> void:
    if slot == null or not is_instance_valid(slot):
        return
    add_to_cart(String(slot.item.get("cat", "")), String(slot.item.get("id", "")), 1)


func _select_item(category: String, id: String) -> void:
    _selected_cat = category
    _selected_id = id
    for c in _grid.get_children():
        if c is GridSlot and c.has_method("set_selected"):
            var s := c as GridSlot
            s.set_selected(String(s.item.get("cat", "")) == category and String(s.item.get("id", "")) == id)
    _refresh_detail_ui()


func _sync_slot_selection() -> void:
    for c in _grid.get_children():
        if c is GridSlot and c.has_method("set_selected"):
            var s := c as GridSlot
            s.set_selected(String(s.item.get("cat", "")) == _selected_cat and String(s.item.get("id", "")) == _selected_id)


func _refresh_detail_ui() -> void:
    if _detail_kind == null or not is_instance_valid(_detail_kind):
        return
    var entry: Dictionary = {}
    if _selected_cat != "" and _selected_id != "":
        entry = _find_entry(_selected_cat, _selected_id)
    if entry.is_empty():
        _selected_cat = ""
        _selected_id = ""
        _detail_kind.text = "物品检视"
        _detail_name.text = "未选中商品"
        _detail_price.text = ""
        _detail_attr.text = "单击货格查看当前价、库存与属性。
双击、点按钮或拖到右栏加入待购。"
        _detail_limit.text = ""
        _detail_desc.text = ""
        _detail_desc.visible = false
        return
    var info := _entry_inspect(entry)
    _detail_kind.text = String(info.get("kind", "物品"))
    _detail_name.text = String(info.get("title", ""))
    _detail_name.tooltip_text = _detail_name.text
    _detail_price.text = String(info.get("price_stock", ""))
    _detail_attr.text = String(info.get("meta", ""))
    var max_q := _max_qty_for_cart(entry)
    var limit_text := "限制：%s / %s · 待购上限 %d 件" % [
        String(entry.get("status", "")), String(entry.get("action", "")), max_q]
    var tip := String(entry.get("tip", ""))
    if tip != "":
        limit_text += "\n" + tip
    _detail_limit.text = limit_text
    _detail_desc.text = String(info.get("desc", ""))
    _detail_desc.visible = _detail_desc.text != ""


func _entry_key(category: String, id: String) -> String:
    return category + ":" + id


func _find_entry(category: String, id: String) -> Dictionary:
    for raw_e in _entries(category):
        var e: Dictionary = raw_e
        if String(e.get("id", "")) == id:
            return e
    return {}


func cart_qty(category: String, id: String) -> int:
    var key := _entry_key(category, id)
    if not _cart.has(key):
        return 0
    return int((_cart[key] as Dictionary).get("qty", 0))


func cart_total_units() -> int:
    var total := 0
    for raw_k in _cart.keys():
        total += int((_cart[raw_k] as Dictionary).get("qty", 0))
    return total


func cart_total_price() -> int:
    var total := 0
    for raw_k in _cart.keys():
        var line: Dictionary = _cart[raw_k]
        var cat := String(line.get("cat", ""))
        var id := String(line.get("id", ""))
        var e := _find_entry(cat, id)
        var unit := int(line.get("price", 0))
        if not e.is_empty():
            unit = int(e.get("price", unit))
        total += unit * int(line.get("qty", 0))
    return total


func _add_to_cart_from_drag(category: String, id: String) -> void:
    add_to_cart(category, id, 1)


func add_to_cart(category: String, id: String, amount: int = 1) -> bool:
    var entry := _find_entry(category, id)
    if entry.is_empty():
        _cart_error("未找到商品：%s/%s" % [category, id])
        return false
    _select_item(category, id)
    var display_name := String(entry.get("name", id))
    if not bool(entry.get("can_buy", false)):
        _cart_error("当前不可加入待购：%s（%s）" % [display_name, String(entry.get("tip", "当前不可购买"))])
        return false
    var max_q := _max_qty_for_cart(entry)
    if max_q <= 0:
        _cart_error("「%s」已达待购上限：%s" % [display_name, String(entry.get("tip", "配额已满"))])
        return false
    var key := _entry_key(category, id)
    var cur := cart_qty(category, id)
    if cur >= max_q:
        _cart_error("「%s」已达待购上限 %d 件（未扣款）" % [display_name, max_q])
        return false
    var want := maxi(1, amount)
    var next_q := mini(cur + want, max_q)
    var line: Dictionary = _cart.get(key, {})
    line["cat"] = category
    line["id"] = id
    line["qty"] = next_q
    line["price"] = int(entry.get("price", 0))
    _cart[key] = line
    _last_error = ""
    if next_q < cur + want:
        _set_feed("「%s」数量受上限约束，待购保持 %d 件（未扣款）" % [display_name, next_q], TacticalUIScript.ACCENT)
    else:
        _set_feed("已加入待购：%s ×%d（未扣款）" % [display_name, next_q], TacticalUIScript.TEXT_MUTED)
    _refresh_cart_ui()
    _refresh_detail_ui()
    return true


func _cart_error(text: String) -> void:
    _last_error = text
    _set_feed(text, TacticalUIScript.DANGER)


func adjust_cart(category: String, id: String, delta: int) -> bool:
    var key := _entry_key(category, id)
    if not _cart.has(key) or delta == 0:
        return false
    var line: Dictionary = _cart[key]
    var cur := int(line.get("qty", 1))
    var entry := _find_entry(category, id)
    if entry.is_empty():
        _cart_error("商品已下架，无法调整数量：%s" % id)
        return false
    var display_name := String(entry.get("name", id))
    if delta > 0:
        if not bool(entry.get("can_buy", false)):
            _cart_error("当前不可继续加购：%s（%s）" % [display_name, String(entry.get("tip", "当前不可购买"))])
            return false
        var max_q := _max_qty_for_cart(entry)
        if cur >= max_q:
            _cart_error("「%s」已达待购上限 %d 件" % [display_name, max_q])
            return false
        var next_q := mini(cur + delta, max_q)
        line["qty"] = next_q
        line["price"] = int(entry.get("price", 0))
        _cart[key] = line
        _last_error = ""
        _set_feed("待购数量：%s ×%d（未扣款）" % [display_name, next_q], TacticalUIScript.TEXT_MUTED)
        _select_item(category, id)
    else:
        var next_q := cur + delta
        if next_q < 1:
            _last_error = "数量至少为 1；如需取消请移除该商品。"
            _set_feed(_last_error, TacticalUIScript.DANGER)
            return false
        line["qty"] = next_q
        _cart[key] = line
        _last_error = ""
        _set_feed("待购数量：%s ×%d（未扣款）" % [display_name, next_q], TacticalUIScript.TEXT_MUTED)
        _select_item(category, id)
    _refresh_cart_ui()
    _refresh_detail_ui()
    return true


func remove_cart(category: String, id: String) -> bool:
    var key := _entry_key(category, id)
    if not _cart.has(key):
        return false
    var entry := _find_entry(category, id)
    var display_name := String(entry.get("name", id))
    _cart.erase(key)
    _last_error = ""
    _set_feed("已从待购移除：%s（未扣款）" % display_name, TacticalUIScript.TEXT_MUTED)
    _refresh_cart_ui()
    _refresh_detail_ui()
    return true


func clear_cart() -> void:
    if _cart.is_empty():
        return
    _cart.clear()
    _last_error = ""
    _set_feed("已清空待购清单（未扣款）", TacticalUIScript.TEXT_MUTED)
    _refresh_cart_ui()
    _refresh_detail_ui()


func _max_qty_for_cart(entry: Dictionary) -> int:
    var max_q := _max_qty_for(entry)
    if max_q <= 0:
        return 0
    var cat := String(entry.get("cat", ""))
    var id := String(entry.get("id", ""))
    if cat == "throwable" or cat == "support":
        var reserved_other := 0
        var self_key := _entry_key(cat, id)
        for raw_k in _cart.keys():
            var k := String(raw_k)
            if k == self_key:
                continue
            var line: Dictionary = _cart[k]
            if String(line.get("cat", "")) == cat:
                reserved_other += int(line.get("qty", 0))
        return maxi(0, max_q - reserved_other)
    return max_q


func _max_qty_for(entry: Dictionary) -> int:
    if entry.is_empty() or not bool(entry.get("can_buy", false)):
        return 0
    var cat := String(entry.get("cat", ""))
    var id := String(entry.get("id", ""))
    var max_q := MAX_QTY_PER_SKU
    match cat:
        "item":
            var cap := GameState.medical_stack_max(id)
            max_q = mini(max_q, maxi(0, cap - GameState.item_count(id)))
        "throwable":
            max_q = mini(max_q, maxi(0, GameState.max_throwables() - _throwable_total()))
        "support":
            max_q = mini(max_q, maxi(0, GameState.support_carry_limit() - GameState.support_carry_total()))
    return max_q


func _refresh_cart_ui() -> void:
    if _cart_list == null or not is_instance_valid(_cart_list):
        return
    for c in _cart_list.get_children():
        _cart_list.remove_child(c)
        c.queue_free()
    for raw_k in _cart.keys():
        var key := String(raw_k)
        var line: Dictionary = _cart[key]
        var cat := String(line.get("cat", ""))
        var id := String(line.get("id", ""))
        var qty := int(line.get("qty", 1))
        var entry := _find_entry(cat, id)
        var can_buy := not entry.is_empty() and bool(entry.get("can_buy", false))
        var display_name := String(entry.get("name", id))
        var unit := int(line.get("price", 0))
        if not entry.is_empty():
            unit = int(entry.get("price", unit))
        var max_q := _max_qty_for_cart(entry) if not entry.is_empty() else 0
        var row := PanelContainer.new()
        row.name = "CartRow_%s_%s" % [cat, id]
        row.set_meta("cart_key", key)
        row.set_meta("cart_cat", cat)
        row.set_meta("cart_id", id)
        row.set_meta("cart_qty", qty)
        row.add_theme_stylebox_override("panel", TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER_SUBTLE, 0, 1, 4, 3))
        _cart_list.add_child(row)
        var box := VBoxContainer.new()
        box.add_theme_constant_override("separation", 2)
        row.add_child(box)

        var top := HBoxContainer.new()
        top.add_theme_constant_override("separation", 4)
        box.add_child(top)
        var nm := _ui_label(display_name, 11, TacticalUIScript.TEXT_PRIMARY)
        nm.name = "CartNameLabel"
        nm.clip_text = true
        nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        nm.tooltip_text = display_name
        top.add_child(nm)
        var sub := _ui_label("¥%s" % _money(unit * qty), 11, TacticalUIScript.ACCENT if can_buy else TacticalUIScript.DANGER)
        sub.name = "CartSubtotalLabel"
        top.add_child(sub)

        var controls := HBoxContainer.new()
        controls.add_theme_constant_override("separation", 2)
        box.add_child(controls)
        var info := _ui_label("¥%s × %d%s" % [_money(unit), qty, "" if can_buy else " · 不可买"], 10, TacticalUIScript.TEXT_MUTED)
        info.name = "CartPriceInfoLabel"
        info.clip_text = true
        info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        controls.add_child(info)

        var minus_btn := _make_icon_button("−", "CartMinus")
        minus_btn.disabled = qty <= 1
        minus_btn.tooltip_text = "减少 1 件"
        minus_btn.pressed.connect(adjust_cart.bind(cat, id, -1))
        controls.add_child(minus_btn)

        var qty_lbl := _ui_label(str(qty), 11, TacticalUIScript.TEXT_PRIMARY)
        qty_lbl.name = "CartQtyLabel"
        qty_lbl.custom_minimum_size = Vector2(16, 0)
        qty_lbl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
        qty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        controls.add_child(qty_lbl)

        var plus_btn := _make_icon_button("+", "CartPlus")
        plus_btn.disabled = (not can_buy) or max_q <= qty
        plus_btn.tooltip_text = "增加 1 件"
        plus_btn.pressed.connect(adjust_cart.bind(cat, id, 1))
        controls.add_child(plus_btn)

        var remove_btn := _make_icon_button("×", "CartRemove")
        remove_btn.tooltip_text = "移出待购清单"
        remove_btn.pressed.connect(remove_cart.bind(cat, id))
        controls.add_child(remove_btn)

    var is_empty := _cart.is_empty()
    if _cart_scroll != null:
        _cart_scroll.visible = not is_empty
    if _cart_empty != null:
        _cart_empty.visible = is_empty
    if _cart_count_label != null:
        _cart_count_label.text = "0 项" if is_empty else "%d 项 / %d 件" % [_cart.size(), cart_total_units()]
    var total := cart_total_price()
    if _cart_total != null:
        _cart_total.text = "¥%s" % _money(total)
    if _confirm_btn != null:
        _confirm_btn.text = "确认购买 ¥%s" % _money(total)
        _confirm_btn.disabled = is_empty
        _confirm_btn.tooltip_text = "待购清单为空。" if is_empty else "按清单逐项结算 ¥%s；中途失败会如实提示并保留剩余。" % _money(total)
    if _clear_cart_btn != null:
        _clear_cart_btn.disabled = is_empty


func _make_icon_button(text: String, node_name: String) -> Button:
    var btn := Button.new()
    btn.name = node_name
    btn.text = text
    btn.custom_minimum_size = Vector2(20, 20)
    btn.focus_mode = Control.FOCUS_NONE
    btn.clip_text = true
    btn.add_theme_font_size_override("font_size", 11)
    _style_compact_button(btn)
    return btn


func _on_confirm_pressed() -> void:
    confirm_cart()


func confirm_cart() -> Dictionary:
    var result := {"ok": false, "spent": 0, "units": 0, "items": [], "failed": [], "message": "", "remaining": {}}
    if _cart.is_empty():
        _last_error = "待购清单为空。"
        _set_feed(_last_error, TacticalUIScript.TEXT_MUTED)
        result["message"] = _last_error
        return result
    var order: Array = []
    for raw_k in _cart.keys():
        var line: Dictionary = _cart[raw_k]
        order.append({"key": String(raw_k), "cat": String(line.get("cat", "")), "id": String(line.get("id", "")), "qty": int(line.get("qty", 0))})
    var successes: Array = []
    var failures: Array = []
    var total_spent := 0
    var total_units := 0
    for raw_line in order:
        var line: Dictionary = raw_line
        var key := String(line["key"])
        var cat := String(line["cat"])
        var id := String(line["id"])
        var want_qty := int(line["qty"])
        var bought := 0
        var line_spent := 0
        var line_name := id
        var fail_reason := ""
        while bought < want_qty:
            # 每一件前都实时重查 _entries：余额、解锁、堆叠、携带配额都以 GameState 最新状态为准。
            var entry := _find_entry(cat, id)
            if entry.is_empty():
                fail_reason = "商品已下架"
                break
            line_name = String(entry.get("name", id))
            if not bool(entry.get("can_buy", false)):
                var tip := String(entry.get("tip", ""))
                if tip == "":
                    tip = String(entry.get("action", "当前不可购买"))
                fail_reason = "当前不可购买：%s" % tip
                break
            var price := int(entry.get("price", 0))
            if not GameState.can_afford(price):
                fail_reason = "余额不足（需 ¥%s，当前 ¥%s）" % [_money(price), _money(maxi(int(GameState.credits), 0))]
                break
            var before_credits := int(GameState.credits)
            var ok := _dispatch_purchase(entry)
            if not ok:
                fail_reason = "购买未成功（余额不足或购买条件已变化）"
                break
            var spent := maxi(0, before_credits - int(GameState.credits))
            bought += 1
            line_spent += spent
            total_units += 1
            total_spent += spent
        var remaining_qty := want_qty - bought
        if bought > 0 and _cart.has(key):
            if remaining_qty <= 0:
                _cart.erase(key)
            else:
                _cart[key]["qty"] = remaining_qty
        if bought > 0:
            successes.append({"cat": cat, "id": id, "name": line_name, "qty": bought, "spent": line_spent})
        if remaining_qty > 0:
            failures.append({"cat": cat, "id": id, "name": line_name, "qty": remaining_qty, "reason": fail_reason})
    var ok_all := failures.is_empty() and total_units > 0
    var success_parts: Array[String] = []
    for raw_s in successes:
        var s: Dictionary = raw_s
        success_parts.append("%s×%d" % [String(s.get("name", "")), int(s.get("qty", 0))])
    var fail_parts: Array[String] = []
    for raw_f in failures:
        var f: Dictionary = raw_f
        fail_parts.append("%s×%d（%s）" % [String(f.get("name", "")), int(f.get("qty", 0)), String(f.get("reason", ""))])
    var message := ""
    if failures.is_empty():
        message = "已购入 %d 件：%s，实付 ¥%s" % [total_units, "、".join(success_parts), _money(total_spent)]
        _last_error = ""
    elif total_units > 0:
        message = "部分成功：已购入 %s，实付 ¥%s；失败：%s；失败剩余保留在待购清单" % ["、".join(success_parts), _money(total_spent), "；".join(fail_parts)]
        _last_error = message
    else:
        message = "购买失败：%s；待购清单保留，未扣款" % "；".join(fail_parts)
        _last_error = message
    _last_purchase = {"mode": "cart", "spent": total_spent, "units": total_units, "items": successes, "failed": failures}
    _refresh()
    _set_feed(message, TacticalUIScript.SUCCESS if ok_all else TacticalUIScript.DANGER)
    result["ok"] = ok_all
    result["spent"] = total_spent
    result["units"] = total_units
    result["items"] = successes
    result["failed"] = failures
    result["message"] = message
    result["remaining"] = _cart.duplicate(true)
    return result


func _entry_inspect(entry: Dictionary) -> Dictionary:
    var cat := String(entry.get("cat", ""))
    var id := String(entry.get("id", ""))
    var title := String(entry.get("name", id))
    var price := int(entry.get("price", 0))
    var kind := "物品"
    var price_stock := "当前价 ¥%s" % _money(price)
    var attrs := ""
    var desc := ""
    match cat:
        "weapon":
            kind = "武器"
            var def: WeaponDef = WeaponDefsScript.by_id(id)
            var copies := GameState.weapon_copies(id)
            var stock_text := "∞" if copies >= 999 else str(copies)
            price_stock = "当前价 ¥%s　实物库存 %s 把" % [_money(price), stock_text]
            if def != null:
                var rate := 60.0 / maxf(def.fire_interval, 0.001)
                attrs = "口径 %s　伤害 %.0f　射速 %d 发/分\n弹匣 %d 发　换弹 %.2f 秒\n重量 %.2f kg" % [
                    String(def.caliber).replace("x", "×"), def.damage,
                    int(round(rate)), def.mag_size, def.reload_time, def.weight]
                desc = "型号 %s · 槽位 %s" % [String(def.model_style), String(def.slot)]
            else:
                attrs = String(entry.get("sub", ""))
        "gear":
            var gkind := GameState.gear_kind(id)
            var copies := GameState.gear_copies(id)
            var stock_text := "∞" if copies >= 999 else str(copies)
            kind = "护具 · %s" % String(GEAR_KIND_NAMES.get(gkind, gkind))
            price_stock = "当前价 ¥%s　实物库存 %s 件" % [_money(price), stock_text]
            match gkind:
                "carrier":
                    var cdef: Dictionary = ItemsScript.armor_carrier(id)
                    var part_names: Array = []
                    for raw_p in cdef.get("parts", []):
                        part_names.append(String(ItemsScript.plate_part_label(String(raw_p))))
                    attrs = "重量 %.2f kg\n挂板位：%s" % [float(cdef.get("weight", 0.0)), "、".join(part_names)]
                    desc = String(cdef.get("desc", ""))
                "plate":
                    var parsed: Dictionary = GameState.parse_plate_gear_id(id)
                    var mat: Dictionary = ItemsScript.plate_material(String(parsed.get("material", "")))
                    var lvl := int(parsed.get("level", 0))
                    attrs = "挡弹率 %d%%　耐久 %.0f\n重量 %.2f kg　移动倍率 %.2f" % [
                        int(round(ItemsScript.plate_block(String(parsed.get("material", "")), lvl) * 100.0)),
                        ItemsScript.plate_max_hp(String(parsed.get("material", "")), lvl),
                        float(mat.get("weight", 0.0)),
                        ItemsScript.plate_speed_mult(String(parsed.get("material", "")))]
                    desc = String(mat.get("desc", ""))
                "helmet":
                    var hdef: Dictionary = ItemsScript.helmet_def(id)
                    attrs = "挡弹率 %d%%　视野遮挡 %d%%\n重量 %.2f kg" % [
                        int(round(float(hdef.get("block", 0.0)) * 100.0)),
                        int(round(float(hdef.get("vision_occlusion", 0.0)) * 100.0)),
                        float(hdef.get("weight", 0.0))]
                    desc = String(hdef.get("desc", ""))
                "mask":
                    var mkdef: Dictionary = ItemsScript.mask_def(id)
                    attrs = "挡弹率 %d%%　防护等级 %d\n重量 %.2f kg" % [
                        int(round(float(mkdef.get("block", 0.0)) * 100.0)),
                        int(mkdef.get("level", 0)), float(mkdef.get("weight", 0.0))]
                    desc = String(mkdef.get("desc", ""))
                "headset":
                    var hsdef: Dictionary = ItemsScript.headset_def(id)
                    attrs = "耳鸣倍率 %.2f　重量 %.2f kg" % [
                        float(hsdef.get("tinnitus_mult", 1.0)), float(hsdef.get("weight", 0.0))]
                    desc = String(hsdef.get("desc", ""))
                "rig":
                    var rdef: Dictionary = ItemsScript.rig(id)
                    attrs = "弹匣 %d　投掷 %d　医疗 %d\n重量 %.2f kg　人机工效 -%d%%" % [
                        int(rdef.get("max_magazines", 0)), int(rdef.get("max_throwables", 0)),
                        int(rdef.get("max_medical", 0)), float(rdef.get("weight", 0.0)),
                        int(round(float(rdef.get("ergo_penalty", 0.0)) * 100.0))]
                    desc = String(rdef.get("desc", ""))
                _:
                    attrs = String(entry.get("sub", ""))
        "item":
            kind = "医疗物资"
            var con: Dictionary = ItemsScript.consumable(id)
            var cap := GameState.medical_stack_max(id)
            price_stock = "当前价 ¥%s　背包库存 %d / %d" % [_money(price), GameState.item_count(id), cap]
            attrs = "重量 %.2f kg　堆叠上限 %d\n携带占格 %d" % [
                float(con.get("weight", 0.0)), cap, maxi(1, int(con.get("carry_size", 1)))]
            var use_t := float(con.get("use_time", 0.0))
            if use_t > 0.0:
                attrs += "\n使用耗时 %.1f 秒" % use_t
            desc = String(con.get("desc", ""))
        "throwable":
            kind = "投掷物"
            var con: Dictionary = ItemsScript.consumable(id)
            var total := _throwable_total()
            var cap := GameState.max_throwables()
            var carry := int(GameState.deployed_throwables.get(id, 0))
            price_stock = "当前价 ¥%s　携带 %d 枚 · 配额 %d / %d" % [_money(price), carry, total, cap]
            attrs = "买断状态：%s\n重量 %.2f kg　携带占格 %d" % [
                "已买断" if GameState.throwable_owned(id) else "未买断",
                float(con.get("weight", 0.0)), maxi(1, int(con.get("carry_size", 1)))]
            var use_t2 := float(con.get("use_time", 0.0))
            if use_t2 > 0.0:
                attrs += "　使用耗时 %.1f 秒" % use_t2
            desc = String(con.get("desc", ""))
            if desc == "":
                desc = String(entry.get("tip", ""))
        "support":
            kind = "支援标记物"
            var total := GameState.support_carry_total()
            var cap := GameState.support_carry_limit()
            var carry := GameState.support_carry_count(id)
            price_stock = "当前价 ¥%s　携带 %d 枚 · 配额 %d / %d" % [_money(price), carry, total, cap]
            attrs = "买断状态：%s　解锁：%s\n每枚占 1 个支援携带位" % [
                "已买断" if GameState.support_owned(id) else "未买断",
                "已解锁" if GameState.support_unlocked(id) else "未解锁"]
            desc = String(entry.get("tip", ""))
        "attachment", "optic":
            var adef: Dictionary = ItemsScript.attachment(id)
            var slot_id := String(adef.get("slot", ""))
            var slot_name := String(ItemsScript.SLOT_NAME.get(slot_id, slot_id))
            kind = ("瞄具 · %s" if cat == "optic" else "配件 · %s") % slot_name
            price_stock = "当前价 ¥%s　库存 %d 件" % [_money(price), GameState.item_count(id)]
            var parts: Array = ["槽位 %s" % slot_name, "买断：%s" % ("已买断" if GameState.owned_attachment(id) else "未买断")]
            _append_attachment_mods(parts, adef)
            attrs = "　".join(parts)
            desc = String(adef.get("desc", ""))
        "ammo":
            var mdef: Dictionary = ItemsScript.ammo_def(id)
            var cal := String(mdef.get("caliber_id", ""))
            var cal_name := String(ItemsScript.CALIBER_LABELS.get(cal, cal))
            kind = "弹药 · %s" % cal_name
            price_stock = "当前价 ¥%s / 盒　库存 %d 发" % [_money(price), GameState.item_count(id)]
            attrs = "口径 %s　每盒 30 发\n伤害倍率 ×%.2f　穿甲修正 %+d%%" % [
                cal_name, float(mdef.get("damage_mult", 1.0)),
                int(round(float(mdef.get("armor_pen", 0.0)) * 100.0))]
            if bool(mdef.get("tracer", false)):
                attrs += "\n曳光弹：弹道可见"
            if mdef.has("pellets"):
                attrs += "\n弹丸数 %d" % int(mdef.get("pellets", 1))
            desc = String(mdef.get("desc", ""))
    return {"kind": kind, "title": title, "price_stock": price_stock, "meta": attrs, "desc": desc}


func _append_attachment_mods(parts: Array, adef: Dictionary) -> void:
    var mods := [
        ["recoil_mult", "后坐"], ["spread_mult", "散布"], ["spread_hip_mult", "腰射散布"],
        ["flash_mult", "枪口焰"], ["noise_mult", "枪声"], ["stamina_mult", "体力消耗"],
        ["ads_speed_mult", "开镜速度"], ["reload_mult", "换弹"], ["mag_mult", "弹匣容量"],
    ]
    for raw_m in mods:
        var key := String(raw_m[0])
        var label := String(raw_m[1])
        if adef.has(key):
            parts.append("%s ×%.2f" % [label, float(adef.get(key, 1.0))])
    if adef.has("ergo_penalty"):
        var ep := float(adef.get("ergo_penalty", 0.0))
        if ep > 0.0:
            parts.append("人机工效 -%d%%" % int(round(ep * 100.0)))


func _set_feed(text: String, color: Color) -> void:
    if _feed == null:
        return
    _feed.text = text
    _feed.tooltip_text = text
    _feed.add_theme_color_override("font_color", color)
    _feed.set_meta("last_text", text)


func _money(value: int) -> String:
    var s := str(maxi(value, 0))
    var out := ""
    while s.length() > 3:
        out = "," + s.substr(s.length() - 3) + out
        s = s.substr(0, s.length() - 3)
    return s + out


## 生成某个分区的货格数据。字段：cat/id/name/sub/price/owned/status/can_buy/action/tip/code。
func _entries(category: String) -> Array[Dictionary]:
    var out: Array[Dictionary] = []
    match category:
        "gear":
            out.append_array(_gear_entries())
        "weapon":
            for w in WeaponDefsScript.all():
                var wid := String(w.id)
                if WeaponDefsScript.ui_hidden(wid) or WeaponDefsScript.is_special(wid):
                    continue
                var copies := GameState.weapon_copies(wid)
                var owned := copies > 0
                var unlocked := GameState.weapon_unlocked(wid)
                var gate: Dictionary = GameState.tree_gate("weapon", wid)
                var wprice := GameState.weapon_price_of(wid)
                var can_buy := unlocked and wprice > 0 and not GameState.armory_active()
                var action := "购买"
                var status := "在售"
                var tip := "每次购买得到一把实物；阵亡只失去带进场的那一把，战备库里的备用枪保留。"
                if owned:
                    action = "再购一把"
                    status = "已拥有"
                    tip = "再购一把会新增一份实物库存；阵亡只失去带进场的那一把。"
                if not unlocked:
                    can_buy = false
                    action = "未解锁"
                    status = "未解锁"
                    tip = String(gate.get("text", "升级树尚未解锁"))
                elif GameState.armory_active():
                    can_buy = false
                    action = "已拥有" if owned else "未解锁"
                var held := "∞" if copies >= 999 else str(copies)
                out.append({
                    "cat": "weapon", "id": wid, "code": "WPN",
                    "name": String(w.display_name),
                    "sub": "口径 %s · 实物 %s" % [String(w.caliber), held],
                    "price": wprice,
                    "owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
                })
        "item":
            for raw_id in GameState.MEDICAL_SHOP_IDS:
                var iid := String(raw_id)
                var item: Dictionary = ItemsScript.item(iid)
                var held := GameState.item_count(iid)
                var stack_cap := GameState.medical_stack_max(iid)
                var full := stack_cap > 0 and held >= stack_cap
                out.append({
                    "cat": "item", "id": iid, "code": "MED",
                    "name": String(item.get("name", iid)),
                    "sub": "医疗物资 · 背包 %d / %d" % [held, stack_cap],
                    "price": int(item.get("price", 0)),
                    "owned": false, "status": "已满" if full else "在售",
                    "can_buy": not full, "action": "已达上限" if full else "购买",
                    "tip": "背包里已到堆叠上限。" if full else "付款后直接放进背包。",
                })
        "throwable":
            var t_cap := GameState.max_throwables()
            var t_total := _throwable_total()
            for raw_id in GameState.THROWABLE_IDS:
                var tid := String(raw_id)
                var owned := GameState.throwable_owned(tid)
                var carry := int(GameState.deployed_throwables.get(tid, 0))
                var full := t_total >= t_cap
                var status := "未买断"
                if owned:
                    status = "已装备" if carry > 0 else "已买断"
                if full:
                    status = "已满"
                out.append({
                    "cat": "throwable", "id": tid, "code": "THR",
                    "name": String(GameState.THROWABLE_NAMES.get(tid, tid)),
                    "sub": "携带 %d · 总配额 %d / %d" % [carry, t_total, t_cap],
                    "price": GameState.throwable_price_of(tid),
                    "owned": owned, "status": status, "can_buy": not full,
                    "action": "已达上限" if full else ("买断" if not owned else "购买"),
                    "tip": "手雷携带上限 %d 已满。" % t_cap if full else "购买后立即占 1 个手雷携带位，上限 %d。" % t_cap,
                })
        "support":
            var s_cap := GameState.support_carry_limit()
            var s_total := GameState.support_carry_total()
            for raw_id in GameState.SUPPORT_MARKER_IDS:
                var sid := String(raw_id)
                var owned := GameState.support_owned(sid)
                var unlocked := GameState.support_unlocked(sid)
                var carry := GameState.support_carry_count(sid)
                var full := s_total >= s_cap
                var can_buy := unlocked and not full
                var action := "已达上限" if full else ("买断" if not owned else "购买")
                var status := "已装备" if carry > 0 else ("已买断" if owned else "在售")
                var tip := "购买后立即占 1 个支援标记携带位，上限 %d。" % s_cap
                # 携带位已满优先于未解锁提示：此时任何标记物都买不了，按钮统一显示「已达上限」。
                if full:
                    action = "已达上限"
                    status = "已满"
                    tip = "支援标记携带上限 %d 已满。" % s_cap
                elif not unlocked:
                    action = "未解锁"
                    status = "未解锁"
                    var gate: Dictionary = GameState.tree_gate("support", sid)
                    tip = String(gate.get("text", "升级树尚未解锁"))
                out.append({
                    "cat": "support", "id": sid, "code": "SUP",
                    "name": GameState.support_name(sid),
                    "sub": "携带 %d · 总配额 %d / %d" % [carry, s_total, s_cap],
                    "price": GameState.support_price(sid),
                    "owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
                })
        "attachment", "optic":
            # 配件/瞄具买断制：首次购入记买断权并进库存；已买断后按标价补一件实体。
            var want_slot := "optic" if category == "optic" else ""
            for raw_a in ItemsScript.all_attachments():
                var adef: Dictionary = raw_a
                var aid := String(adef.get("id", ""))
                var aslot := String(adef.get("slot", ""))
                var aprice := int(adef.get("price", 0))
                if aprice <= 0 or aid == ItemsScript.default_attachment(aslot):
                    continue
                if category == "optic" and aslot != "optic":
                    continue
                if category == "attachment" and aslot == "optic":
                    continue
                var aowned := GameState.owned_attachment(aid)
                var gate: Dictionary = GameState.tree_gate("attachment", aid)
                var unlocked := bool(gate.get("ok", true))
                var held := GameState.item_count(aid)
                var can_buy := unlocked
                var action := "买断" if not aowned else "补购"
                var status := "已买断" if aowned else "在售"
                var tip := "买断后进背包网格，可拖到枪卡上安装。"
                if not unlocked:
                    action = "未解锁"
                    status = "未解锁"
                    tip = String(gate.get("text", "升级树尚未解锁"))
                out.append({
                    "cat": category, "id": aid, "code": "OPT" if category == "optic" else "ATT",
                    "name": String(adef.get("name", aid)),
                    "sub": "%s · 库存 %d" % [String(ItemsScript.SLOT_NAME.get(aslot, aslot)), held],
                    "price": aprice,
                    "owned": aowned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
                })
        "ammo":
            # 弹药按盒（30 发）出售，单价沿用部署整备价 AMMO_DEPLOY_PRICE。
            for raw_ammo in ItemsScript.all_ammo_defs():
                var mdef: Dictionary = raw_ammo
                var mid := String(mdef.get("id", ""))
                var cal := String(mdef.get("caliber_id", ""))
                var held := GameState.item_count(mid)
                out.append({
                    "cat": "ammo", "id": mid, "code": "AMO",
                    "name": String(mdef.get("name", mid)),
                    "sub": "%s · 库存 %d 发" % [String(ItemsScript.CALIBER_LABELS.get(cal, cal)), held],
                    "price": GameState.AMMO_DEPLOY_PRICE,
                    "owned": false, "status": "在售", "can_buy": true, "action": "购买",
                    "tip": "一盒 30 发，付款后直接进入背包；口径须与枪械匹配。",
                })
    return out


## 分区标签上的件数：装具显示全部件数，不被二级筛选影响。
func _tab_count(id: String) -> int:
    if id != "gear":
        return _entries(id).size()
    var keep := _gear_filter
    _gear_filter = "all"
    var total := _gear_entries().size()
    _gear_filter = keep
    return total


## 装具货格：头盔 / 面罩 / 耳机 / 防弹衣 / 插板 / 胸挂，每次购买新增一件实物（走 GameState.buy_gear）。
## 价格、挡弹率、重量直接取 Items 真源，和部署台/升级树同一口径。
func _gear_entries() -> Array[Dictionary]:
    var out: Array[Dictionary] = []
    var want := _gear_filter
    if want == "all" or want == "helmet":
        for helmet in ItemsScript.helmets():
            var hid := String(helmet.get("id", ""))
            var hprice := int(helmet.get("price", 0))
            if hprice <= 0:
                continue
            var cut := String(ItemsScript.HELMET_CUT_NAMES.get(ItemsScript.helmet_cut(hid), ""))
            out.append(_gear_card(hid, String(helmet.get("name", hid)), "HLM",
                "%s · 护头 %d%% · %.1f kg" % [cut,
                    int(round(float(helmet.get("block", 0.0)) * 100.0)), float(helmet.get("weight", 0.0))],
                hprice))
    if want == "all" or want == "mask":
        for mask in ItemsScript.masks():
            var mkid := String(mask.get("id", ""))
            var mprice := int(mask.get("price", 0))
            if mprice <= 0:
                continue
            out.append(_gear_card(mkid, String(mask.get("name", mkid)), "MSK",
                "挡脸 %d%% · %.2f kg" % [
                    int(round(float(mask.get("block", 0.0)) * 100.0)), float(mask.get("weight", 0.0))],
                mprice))
    if want == "all" or want == "headset":
        for headset in ItemsScript.headsets():
            var hsid := String(headset.get("id", ""))
            var hsprice := int(headset.get("price", 0))
            if hsprice <= 0:
                continue
            out.append(_gear_card(hsid, String(headset.get("name", hsid)), "HDS",
                "耳鸣 %d%% · %.2f kg" % [
                    int(round(float(headset.get("tinnitus_mult", 1.0)) * 100.0)), float(headset.get("weight", 0.0))],
                hsprice))
    if want == "all" or want == "carrier":
        for carrier in ItemsScript.armor_carriers():
            var cid := String(carrier.get("id", ""))
            var cprice := int(carrier.get("price", 0))
            if cprice <= 0:
                continue
            out.append(_gear_card(cid, String(carrier.get("name", cid)), "ARM",
                "%d 个挂板位 · %.1f kg" % [ItemsScript.carrier_parts(cid).size(), float(carrier.get("weight", 0.0))],
                cprice))
    if want == "all" or want == "plate":
        for mat in ItemsScript.plate_materials():
            var mid := String(mat.get("id", ""))
            for lv in ItemsScript.plate_levels():
                var lvl := int(lv.get("level", 0))
                if lvl <= 0:
                    continue
                var pid := GameState.plate_gear_id(mid, lvl)
                out.append(_gear_card(pid, "%s插板 %s" % [String(mat.get("name", mid)), String(lv.get("name", ""))], "PLT",
                    "挡弹 %d%% · %.1f kg" % [
                        int(round(ItemsScript.plate_block(mid, lvl) * 100.0)), float(mat.get("weight", 0.0))],
                    ItemsScript.plate_price(mid, lvl)))
    if want == "all" or want == "rig":
        for rig in ItemsScript.rigs():
            var rid := String(rig.get("id", ""))
            var rprice := int(rig.get("price", 0))
            if rprice <= 0:
                continue
            out.append(_gear_card(rid, String(rig.get("name", rid)), "RIG",
                "弹匣 %d · 投掷 %d · 医疗 %d" % [int(rig.get("max_magazines", 0)),
                    int(rig.get("max_throwables", 0)), int(rig.get("max_medical", 0))],
                rprice))
    return out


func _gear_card(id: String, name: String, code: String, sub: String, price: int) -> Dictionary:
    var gate: Dictionary = GameState.tree_gate(GameState.gear_kind(id), GameState.gear_unlock_target(id))
    # gear_unlocked() 额外放行开局三件与 0 价默认件；每次购买新增一件实物库存。
    var unlocked := GameState.gear_unlocked(id)
    var copies := GameState.gear_copies(id)
    var owned := copies > 0
    var can_buy := unlocked and price > 0 and not GameState.armory_active()
    var action := "购买"
    var status := "在售"
    var tip := "每次购买得到一件实物，可在部署台配装上阵。"
    if owned:
        action = "再购一件" if unlocked else "已拥有"
        status = "已拥有"
        tip = "再购一件会新增一份实物库存；阵亡只失去穿进场的这一件，战备库里的备件保留。"
    if not unlocked:
        can_buy = false
        action = "未解锁"
        status = "未解锁"
        tip = String(gate.get("text", "升级树尚未解锁"))
    elif GameState.armory_active():
        can_buy = false
    # 实物库存：和武器货格一样在副标题标出持有份数（全解锁/0 价默认件视为无限）。
    var held := "∞" if copies >= 999 else str(copies)
    var shown_sub := "%s · 实物 %s" % [sub, held] if price > 0 else sub
    return {
        "cat": "gear", "id": id, "code": code, "name": name, "sub": shown_sub, "price": price,
        "owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
    }

func _throwable_total() -> int:
    var total := 0
    for raw_id in GameState.THROWABLE_IDS:
        total += int(GameState.deployed_throwables.get(String(raw_id), 0))
    return total


## 对外统一入口（程序/回归/兼容）：绕过待购清单，直接购买一次。货架交互不再调用它。
func purchase(category: String, id: String) -> bool:
    for e in _entries(category):
        if String((e as Dictionary).get("id", "")) == id:
            return _attempt_purchase(e)
    _last_error = "未找到商品：%s/%s" % [category, id]
    _set_feed(_last_error, TacticalUIScript.DANGER)
    return false


func _attempt_purchase(entry: Dictionary) -> bool:
    if not bool(entry.get("can_buy", false)):
        _last_error = String(entry.get("tip", "该商品当前不可购买。"))
        _set_feed(_last_error, TacticalUIScript.DANGER)
        return false
    var cat := String(entry.get("cat", ""))
    var id := String(entry.get("id", ""))
    var price := int(entry.get("price", 0))
    var display_name := String(entry.get("name", id))
    var before := int(GameState.credits)
    var ok := _dispatch_purchase(entry)
    if not ok:
        _last_error = "购买失败：余额不足或未满足购买条件（%s）" % display_name
        _set_feed(_last_error, TacticalUIScript.DANGER)
        return false
    var spent := maxi(0, before - int(GameState.credits))
    _last_purchase = {"cat": cat, "id": id, "name": display_name, "price": price, "spent": spent}
    _last_error = ""
    if spent > 0:
        _set_feed("已购入「%s」  -$%s" % [display_name, _money(spent)], TacticalUIScript.SUCCESS)
    else:
        _set_feed("已购入「%s」" % display_name, TacticalUIScript.SUCCESS)
    _refresh()
    return true


## 只负责把一件已校验过的条目交给既有 GameState/私有购买路径；不碰 UI、不自动刷新。
func _dispatch_purchase(entry: Dictionary) -> bool:
    var cat := String(entry.get("cat", ""))
    var id := String(entry.get("id", ""))
    var price := int(entry.get("price", 0))
    match cat:
        "gear":
            return GameState.buy_gear(id)
        "weapon":
            return GameState.buy_weapon(id)
        "item":
            return GameState.buy_item(id)
        "throwable":
            return _buy_throwable(id, price)
        "support":
            return _buy_support(id, price)
        "attachment", "optic":
            return _buy_attachment(id, price)
        "ammo":
            return _buy_ammo_box(id, price)
    return false


## 手雷：首次购买走 buy_throwable() 买断；再次购买或已买断后按单价补一枚携带，
## 总额受 GameState.max_throwables() 限制，满了不扣款。
func _buy_throwable(id: String, price: int) -> bool:
    if _throwable_total() >= GameState.max_throwables():
        return false
    if not GameState.throwable_owned(id):
        if not GameState.buy_throwable(id):
            return false
        GameState.deployed_throwables[id] = int(GameState.deployed_throwables.get(id, 0)) + 1
        return true
    if not GameState.spend(price):
        return false
    GameState.deployed_throwables[id] = int(GameState.deployed_throwables.get(id, 0)) + 1
    GameState.persist_progress()
    return true


## 支援标记物：首次购买走 buy_support() 买断；再次购买按单价补一枚携带，
## 总额受 GameState.support_carry_limit() 限制，用 bump_support_carry() 占位，满了不扣款。
func _buy_support(id: String, price: int) -> bool:
    if GameState.support_carry_total() >= GameState.support_carry_limit():
        return false
    if not GameState.support_owned(id):
        if not GameState.support_unlocked(id):
            return false
        if not GameState.buy_support(id):
            return false
        GameState.bump_support_carry(id, 1)
        return true
    if not GameState.spend(price):
        return false
    if not GameState.bump_support_carry(id, 1):
        # 抢占失败（并发/上限变化）把刚扣的钱退回去。
        if GameState.economy_enabled and not GameState.infinite_funds:
            GameState.credits += price
        return false
    GameState.persist_progress()
    return true


## 配件/瞄具：首次走 buy_item() 买断（含升级树门禁）；已买断后按标价补一件库存实体。
func _buy_attachment(id: String, price: int) -> bool:
    if not GameState.owned_attachment(id):
        return GameState.buy_item(id)
    if not GameState.spend(price):
        return false
    GameState.add_item(id, 1)
    GameState.persist_progress()
    return true


## 弹药按盒出售：一盒 30 发，扣一次整备价，直接进库存。
func _buy_ammo_box(id: String, price: int) -> bool:
    if not ItemsScript.is_ammo(id):
        return false
    if not GameState.spend(price):
        return false
    GameState.add_item(id, 30)
    GameState.persist_progress()
    return true
