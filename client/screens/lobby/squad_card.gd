class_name SquadCard
extends PanelContainer
## One squad in the lobby: its number, its three seats and a Join button.
## The lobby makes one card per squad in lobby_state.squads and calls show_squad() on every update.

signal join_pressed(squad_id: int)

const ArtStyle := preload("res://match/art_style.gd")

const SEATS := 3
const TEXT_COLOR := Color(0.94, 0.98, 0.97)
const MUTED_COLOR := Color(0.72, 0.81, 0.81)
const DIM_COLOR := Color(0.38, 0.48, 0.49)
const READY_COLOR := Color(0.50, 0.88, 0.72)
const WAITING_COLOR := Color(0.45, 0.55, 0.56)
const CHIP_TEXT_COLOR := Color(0.055, 0.10, 0.12)

var squad_id := 0

var _header: HBoxContainer
var _title: Label
var _tag: Label
var _join: Button
var _seats: Array[Dictionary] = []
var _own_style := _card_style(Color(0.06, 0.15, 0.24), ArtStyle.SQUAD_COLOR, 3)
var _taken_style := _card_style(Color(0.09, 0.15, 0.17), Color(0.22, 0.34, 0.35), 1)
var _empty_style := _card_style(Color(0.065, 0.11, 0.13), Color(0.15, 0.24, 0.25), 1)


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	add_child(content)

	_header = HBoxContainer.new()
	_header.add_theme_constant_override("separation", 14)
	content.add_child(_header)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 32)
	_header.add_child(_title)
	_tag = _chip()
	_tag.size_flags_vertical = SIZE_SHRINK_CENTER
	_header.add_child(_tag)
	var spacer := Control.new()
	spacer.size_flags_horizontal = SIZE_EXPAND_FILL
	_header.add_child(spacer)
	_join = Button.new()
	_join.text = "Join"
	_join.custom_minimum_size = Vector2(120, 0)
	_join.add_theme_font_size_override("font_size", 22)
	_join.size_flags_vertical = SIZE_SHRINK_CENTER
	_join.tooltip_text = "Move to this squad."
	_join.pressed.connect(func() -> void: join_pressed.emit(squad_id))
	_header.add_child(_join)

	for seat in SEATS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		row.size_flags_vertical = SIZE_EXPAND_FILL
		content.add_child(row)
		var dot := Panel.new()
		dot.custom_minimum_size = Vector2(16, 16)
		dot.size_flags_vertical = SIZE_SHRINK_CENTER
		var dot_style := StyleBoxFlat.new()
		dot_style.set_corner_radius_all(8)
		dot.add_theme_stylebox_override("panel", dot_style)
		row.add_child(dot)
		var name_label := Label.new()
		name_label.size_flags_horizontal = SIZE_EXPAND_FILL
		name_label.add_theme_font_size_override("font_size", 26)
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.clip_text = true
		row.add_child(name_label)
		var host_chip := _chip()
		host_chip.size_flags_vertical = SIZE_SHRINK_CENTER
		_set_chip(host_chip, "HOST", MUTED_COLOR)
		row.add_child(host_chip)
		var you_chip := _chip()
		you_chip.size_flags_vertical = SIZE_SHRINK_CENTER
		_set_chip(you_chip, "YOU", ArtStyle.SELF_COLOR)
		row.add_child(you_chip)
		_seats.append({"dot": dot_style, "name": name_label, "host": host_chip, "you": you_chip})


func _ready() -> void:
	# Keep the header as tall as the Join button, so cards without one line up with their row.
	_header.custom_minimum_size.y = _join.get_combined_minimum_size().y


## Shows squad `number` (counted from 1). `can_join` is false while the match is starting.
func show_squad(number: int, squad: Dictionary, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	squad_id = int(squad.get("squadId", 0))
	var members: Array = squad.get("members", [])
	var is_own := squad_id == own_squad_id
	var full := members.size() >= SEATS

	_title.text = "Squad %d" % number
	_title.add_theme_color_override("font_color", TEXT_COLOR if is_own or not members.is_empty() else MUTED_COLOR)
	if is_own:
		add_theme_stylebox_override("panel", _own_style)
		_set_chip(_tag, "YOUR SQUAD", ArtStyle.SQUAD_COLOR)
	elif members.is_empty():
		add_theme_stylebox_override("panel", _empty_style)
		_set_chip(_tag, "EMPTY", DIM_COLOR)
	elif full:
		add_theme_stylebox_override("panel", _taken_style)
		_set_chip(_tag, "FULL", DIM_COLOR)
	else:
		add_theme_stylebox_override("panel", _taken_style)
		_set_chip(_tag, "%d / %d" % [members.size(), SEATS], MUTED_COLOR)
	_join.visible = not is_own and not full
	_join.disabled = not can_join

	for seat in SEATS:
		var row: Dictionary = _seats[seat]
		var name_label: Label = row.name
		var dot: StyleBoxFlat = row.dot
		if seat < members.size():
			var member: Dictionary = members[seat]
			var player_id := int(member.get("playerId", 0))
			name_label.text = str(member.get("displayName", ""))
			name_label.add_theme_color_override("font_color", ArtStyle.SELF_COLOR if player_id == local_id else TEXT_COLOR)
			dot.bg_color = READY_COLOR if member.get("ready") == true else WAITING_COLOR
			dot.draw_center = true
			dot.set_border_width_all(0)
			row.host.visible = player_id == host_id
			row.you.visible = player_id == local_id
		else:
			name_label.text = "Open seat"
			name_label.add_theme_color_override("font_color", DIM_COLOR)
			dot.draw_center = false
			dot.border_color = DIM_COLOR
			dot.set_border_width_all(2)
			row.host.visible = false
			row.you.visible = false


func _chip() -> Label:
	var chip := Label.new()
	chip.add_theme_font_size_override("font_size", 18)
	chip.add_theme_color_override("font_color", CHIP_TEXT_COLOR)
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(6)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	chip.add_theme_stylebox_override("normal", style)
	return chip


func _set_chip(chip: Label, text: String, color: Color) -> void:
	chip.text = text
	(chip.get_theme_stylebox("normal") as StyleBoxFlat).bg_color = color


static func _card_style(background: Color, border: Color, border_width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(18)
	style.content_margin_left = 26
	style.content_margin_right = 26
	style.content_margin_top = 16
	style.content_margin_bottom = 18
	return style
