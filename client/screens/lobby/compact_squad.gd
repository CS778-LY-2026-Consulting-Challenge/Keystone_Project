extends PanelContainer
## A row for another squad. The shared seats keep names, tooltips and characters in sync.

signal join_pressed(squad_id: int)

const Seat = preload("res://screens/lobby/seat.gd")

var squad_id := 0

@onready var _title: Label = $Row/Title
@onready var _join: Button = $Row/Action/Join
@onready var _seats: Array[Seat] = [$Row/Seat1, $Row/Seat2, $Row/Seat3]


func _ready() -> void:
	_join.pressed.connect(func() -> void: join_pressed.emit(squad_id))


func show_squad(number: int, squad: Dictionary, host_id: int, local_id: int, can_join: bool) -> void:
	squad_id = int(squad.squadId)
	var members: Array = squad.members
	_title.text = "Squad %d" % number
	_join.visible = members.size() < _seats.size()
	_join.disabled = not can_join
	for index in _seats.size():
		if index < members.size():
			var seat := _seats[index]
			seat.show_member(members[index], host_id, local_id)
			if not members[index].ready:
				seat.avatar.ring = "orange"
				seat.name_label.tooltip_text += " (Still loading)"
		else:
			_seats[index].show_open()
