extends LobbyScreen
## Keep the local squad above the scrolling list, retaining the server's squad numbers.

const COMPACT_SQUAD := preload("res://screens/lobby/compact_squad.tscn")
const CompactSquad = preload("res://screens/lobby/compact_squad.gd")

@onready var _own_card: SquadCard = %OwnCard
@onready var _others: Label = %Others
@onready var _scroll: ScrollContainer = $Margin/Layout/Squads


func _show_squads(squads: Array, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	var slot := 0
	var found := false
	for index in squads.size():
		var squad: Dictionary = squads[index]
		if int(squad.squadId) == own_squad_id:
			_own_card.show_squad(index + 1, squad, own_squad_id, host_id, local_id, can_join)
			found = true
			continue

		# Reuse rows as players join, leave or switch. Only a room size change needs more rows.
		if slot == _squad_grid.get_child_count():
			var row: CompactSquad = COMPACT_SQUAD.instantiate()
			row.join_pressed.connect(_request_switch)
			_squad_grid.add_child(row)
		var card: CompactSquad = _squad_grid.get_child(slot)
		card.show_squad(index + 1, squad, host_id, local_id, can_join)
		slot += 1

	_own_card.visible = found
	_others.visible = slot > 0
	while _squad_grid.get_child_count() > slot:
		var extra := _squad_grid.get_child(-1)
		_squad_grid.remove_child(extra)
		extra.queue_free()
	if slot == 0:
		_scroll.scroll_vertical = 0
