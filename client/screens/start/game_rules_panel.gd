extends "res://screens/start/modal_window.gd"
## A short reference before joining a room. The full player guide lives in shared/game-rules.md.

const ActionButton = preload("res://screens/start/action_button.gd")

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

var close_button: Button


func _init() -> void:
	super(34.0)
	card.custom_minimum_size.x = CARD_WIDTH
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 22)
	card.add_child(column)

	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "How to Play"
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.add_theme_font_override("font", StartArt.font(1.0, 2))
	title.add_theme_font_size_override("font_size", 48)
	header.add_child(title)
	close_button = ActionButton.make_icon("close", "Close (Esc)", 56.0, 4.0)
	close_button.name = "Close"
	close_button.pressed.connect(close)
	header.add_child(close_button)

	var controls := HBoxContainer.new()
	controls.name = "Controls"
	controls.add_theme_constant_override("separation", 12)
	column.add_child(controls)
	for entry: Array in CONTROLS:
		_add_control(controls, entry[0], entry[1])

	var tips := GridContainer.new()
	tips.name = "Tips"
	tips.columns = 2
	tips.add_theme_constant_override("h_separation", 12)
	tips.add_theme_constant_override("v_separation", 12)
	column.add_child(tips)
	for tip: Dictionary in TIPS:
		_add_tip(tips, tip)


func open() -> void:
	_pop_in()
	close_button.grab_focus()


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

	var atlas := AtlasTexture.new()
	atlas.atlas = tip.atlas
	atlas.region = Rect2(float(tip.frame) * ICON_FRAME_SIZE, 0, ICON_FRAME_SIZE, ICON_FRAME_SIZE)
	var icon := TextureRect.new()
	icon.texture = atlas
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
