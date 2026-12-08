extends "res://screens/start/modal_window.gd"
## A short reference before joining a room. The full player guide lives in shared/game-rules.md.

const ActionButton = preload("res://screens/start/action_button.gd")
const ItemDemo = preload("res://screens/start/item_guide_demo.gd")
const MapView = preload("res://match/map/map.gd")

const CARD_WIDTH := 1140.0
const ICON_FRAME_SIZE := 96
const CONTROLS := [
	[["W", "A", "S", "D"], "Move (or arrow keys)"],
	[["Space"], "Drop bomb"],
	[["Esc"], "Match menu"],
]
const TIPS := [
	{
		"heading": "Survive",
		"text": "Last squad standing wins. Squads still alive at 0:00 tie for first.",
		"atlas": preload("res://assets/sprites/bonihe/heart.png"),
		"frame": 0,
		"accent": Color("ffd276"),
	},
	{
		"heading": "Bomb crates",
		"text": "Crates can hide items. Move away before the 2-second blast.",
		"atlas": preload("res://assets/bomb/bomb.png"),
		"frame": 0,
		"accent": Color("ffad87"),
	},
	{
		"heading": "Read the island",
		"text": "Leave flashing tiles. Ice speeds you up. Mud and quicksand slow you down. Cover hides you from distant rivals.",
		"atlas": preload("res://assets/map/collapse_stages.png"),
		"frame": 1,
		"accent": Color("abe8ca"),
	},
	{
		"heading": "After knockout",
		"text": "Spectate, or become a ghost if ghost play is available.",
		"atlas": preload("res://assets/sprites/bonihe/ghost.png"),
		"frame": 0,
		"accent": Color("d6c4ff"),
	},
]

const ITEMS := [
	["b", "Bomb"],
	["r", "Range"],
	["s", "Speed"],
	["k", "Kick"],
	["p", "Shield"],
	["h", "Heal"],
	["d", "Remote"],
	["x", "Pierce"],
]

var close_button: Button
var page_button: Button
var _title: Label
var _quick_page: VBoxContainer
var _items_page: HBoxContainer
var _item_title: Label
var _demo: ItemDemo
var _item_buttons: Dictionary[String, Button] = {}


func _init() -> void:
	super(34.0)
	card.custom_minimum_size.x = CARD_WIDTH
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 22)
	card.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	column.add_child(header)
	_title = Label.new()
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	_title.add_theme_font_override("font", StartArt.font(1.0, 2))
	_title.add_theme_font_size_override("font_size", 48)
	header.add_child(_title)
	page_button = ActionButton.make("Items", "secondary", 23, Vector2(18, 9), 5)
	page_button.name = "PageButton"
	page_button.pressed.connect(func() -> void: _show_items(not _items_page.visible))
	header.add_child(page_button)
	close_button = ActionButton.make_icon("close", "Close (Esc)", 56.0, 4.0)
	close_button.name = "Close"
	close_button.pressed.connect(close)
	header.add_child(close_button)

	_quick_page = VBoxContainer.new()
	_quick_page.add_theme_constant_override("separation", 22)
	column.add_child(_quick_page)
	_build_quick_page()
	_items_page = HBoxContainer.new()
	_items_page.name = "ItemsPage"
	_items_page.add_theme_constant_override("separation", 14)
	column.add_child(_items_page)
	_build_items_page()
	_set_page(false)


func _build_quick_page() -> void:
	var controls := HBoxContainer.new()
	controls.name = "Controls"
	controls.add_theme_constant_override("separation", 12)
	_quick_page.add_child(controls)
	for entry: Array in CONTROLS:
		_add_control(controls, entry[0], entry[1])

	var tips := GridContainer.new()
	tips.name = "Tips"
	tips.columns = 2
	tips.add_theme_constant_override("h_separation", 12)
	tips.add_theme_constant_override("v_separation", 12)
	_quick_page.add_child(tips)
	for tip: Dictionary in TIPS:
		_add_tip(tips, tip)


func open() -> void:
	_set_page(false)
	_pop_in()
	close_button.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and is_visible_in_tree() and _items_page.visible and event.is_action_pressed("ui_cancel"):
		_show_items(false)
		get_viewport().set_input_as_handled()
		return
	super(event)


func _set_page(show_items: bool) -> void:
	_title.text = "Items" if show_items else "How to Play"
	page_button.text = "Back" if show_items else "Items"
	close_button.tooltip_text = "Close" if show_items else "Close (Esc)"
	_quick_page.visible = not show_items
	_items_page.visible = show_items


func _show_items(show_items: bool) -> void:
	_set_page(show_items)
	if show_items:
		var selected := _item_buttons[_demo.item_code]
		_demo.play(_demo.item_code)
		selected.grab_focus()
	else:
		page_button.grab_focus()


func _build_items_page() -> void:
	var list := GridContainer.new()
	list.name = "ItemButtons"
	list.columns = 2
	list.add_theme_constant_override("h_separation", 8)
	list.add_theme_constant_override("v_separation", 8)
	_items_page.add_child(list)

	var group := ButtonGroup.new()
	for entry: Array in ITEMS:
		var code: String = entry[0]
		var heading: String = entry[1]
		var button := ActionButton.make(heading, "secondary", 23, Vector2(12, 8), 5)
		button.custom_minimum_size = Vector2(210, 72)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.icon = _frame_texture(MapView.POWER_UPS_TEX, MapView.POWER_UP_TILES.find(code))
		button.expand_icon = true
		button.add_theme_constant_override("icon_max_width", 43)
		button.add_theme_color_override("font_pressed_color", StartArt.YELLOW_LIGHT)
		button.add_theme_color_override("font_hover_pressed_color", StartArt.YELLOW_LIGHT)
		button.toggle_mode = true
		button.button_group = group
		button.pressed.connect(_select_item.bind(code, heading))
		list.add_child(button)
		_item_buttons[code] = button

	var preview := PanelContainer.new()
	preview.size_flags_horizontal = SIZE_EXPAND_FILL
	preview.add_theme_stylebox_override("panel", StartArt.panel_box(16.0, 1.0))
	_items_page.add_child(preview)
	var column := VBoxContainer.new()
	preview.add_child(column)

	_item_title = Label.new()
	_item_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_item_title.add_theme_color_override("font_color", StartArt.YELLOW_LIGHT)
	_item_title.add_theme_font_override("font", StartArt.font(0.9))
	_item_title.add_theme_font_size_override("font_size", 29)
	column.add_child(_item_title)

	_demo = ItemDemo.new()
	_demo.name = "ItemDemo"
	column.add_child(_demo)
	_item_buttons["b"].set_pressed_no_signal(true)
	_select_item("b", "Bomb")


func _select_item(code: String, heading: String) -> void:
	_item_title.text = heading + " · Rare" if MapView.RARE_POWER_UPS.contains(code) else heading
	_demo.play(code)


func _add_control(parent: Container, keys: Array, action: String) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	var well := StartArt.box(StartArt.PANEL_EDGE, StartArt.INK, 0, 2, 5)
	well.set_content_margin_all(14)
	panel.add_theme_stylebox_override("panel", well)
	parent.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	var key_row := HBoxContainer.new()
	key_row.alignment = BoxContainer.ALIGNMENT_CENTER
	key_row.add_theme_constant_override("separation", 5)
	column.add_child(key_row)

	var key_style := StartArt.box(Color("f4e9c8"), Color("9d8568"), 6, 2, 5)
	key_style.shine = Color(1, 1, 1, 0.35)
	key_style.set_content_margin_all(9)
	key_style.content_margin_bottom = 14
	for key: String in keys:
		var cap := Label.new()
		cap.text = key
		cap.custom_minimum_size = Vector2(46, 48)
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		cap.add_theme_color_override("font_color", StartArt.INK)
		cap.add_theme_font_override("font", StartArt.font(1.0))
		cap.add_theme_font_size_override("font_size", 23)
		cap.add_theme_stylebox_override("normal", key_style)
		key_row.add_child(cap)

	var description := Label.new()
	description.text = action
	description.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	description.add_theme_font_size_override("font_size", 23)
	column.add_child(description)


func _add_tip(parent: Container, tip: Dictionary) -> void:
	var accent: Color = tip.accent
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	var style := StartArt.box(StartArt.PANEL_LIGHT.lerp(accent, 0.10), StartArt.PANEL_EDGE, 4, 2, 6)
	style.set_content_margin_all(16)
	style.content_margin_bottom = 20
	panel.add_theme_stylebox_override("panel", style)
	parent.add_child(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 13)
	panel.add_child(row)

	var icon := TextureRect.new()
	icon.texture = _frame_texture(tip.atlas, tip.frame)
	icon.texture_filter = TEXTURE_FILTER_NEAREST
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(58, 58)
	icon.size_flags_vertical = SIZE_SHRINK_BEGIN
	row.add_child(icon)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 4)
	row.add_child(column)

	var title := Label.new()
	title.text = tip.heading
	title.add_theme_color_override("font_color", accent)
	title.add_theme_font_override("font", StartArt.font(0.9))
	title.add_theme_font_size_override("font_size", 28)
	column.add_child(title)

	var body := Label.new()
	body.text = tip.text
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("font_size", 25)
	body.add_theme_constant_override("line_spacing", 4)
	column.add_child(body)


func _frame_texture(source: Texture2D, frame: int) -> AtlasTexture:
	var atlas := AtlasTexture.new()
	atlas.atlas = source
	atlas.region = Rect2(float(frame) * ICON_FRAME_SIZE, 0, ICON_FRAME_SIZE, ICON_FRAME_SIZE)
	return atlas
