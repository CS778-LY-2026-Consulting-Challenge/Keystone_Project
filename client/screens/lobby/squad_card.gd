class_name SquadCard
extends PanelContainer
## One squad in the lobby: its number, its three seats side by side and a Join button. It is laid out in
## squad_card.tscn; the lobby adds one per squad in lobby_state.squads and calls show_squad() on every update.

signal join_pressed(squad_id: int)

const Seat = preload("res://screens/lobby/seat.gd")

const SEATS := 3

var squad_id := 0

@onready var _header: HBoxContainer = %Header
@onready var _title: Label = %Title
@onready var _tag: Label = %Tag
@onready var _join: Button = %Join
@onready var _seats: Array[Seat] = [%Seat1, %Seat2, %Seat3]


func _ready() -> void:
	_join.pressed.connect(func() -> void: join_pressed.emit(squad_id))
	# Keep the header as tall as the Join button, so cards without one line up with their row.
	_header.custom_minimum_size.y = _join.get_combined_minimum_size().y


## Shows squad `number` (counted from 1). `can_join` is false while the match is starting.
func show_squad(number: int, squad: Dictionary, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	squad_id = int(squad.get("squadId", 0))
	var members: Array = squad.get("members", [])
	var is_own := squad_id == own_squad_id
	var full := members.size() >= SEATS

	_title.text = "Squad %d" % number
	_title.theme_type_variation = &"SquadTitle" if is_own or not members.is_empty() else &"SquadTitleEmpty"
	if is_own:
		theme_type_variation = &"OwnSquadCard"
		_set_tag("YOUR SQUAD", &"ChipYellow")
	elif members.is_empty():
		theme_type_variation = &"EmptySquadCard"
		_set_tag("EMPTY", &"ChipFaded")
	elif full:
		theme_type_variation = &"SquadCard"
		_set_tag("FULL", &"ChipFaded")
	else:
		theme_type_variation = &"SquadCard"
		_set_tag("%d / %d" % [members.size(), SEATS], &"ChipDark")
	_join.visible = not is_own and not full
	_join.disabled = not can_join

	for seat in SEATS:
		if seat < members.size():
			_seats[seat].show_member(members[seat], host_id, local_id)
		else:
			_seats[seat].show_open()


func _set_tag(text: String, look: StringName) -> void:
	_tag.text = text
	_tag.theme_type_variation = look
