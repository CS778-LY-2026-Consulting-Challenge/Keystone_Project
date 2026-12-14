extends LobbyScreen
## Keep the local squad above the scrolling list, retaining the server's squad numbers.

const COMPACT_SQUAD := preload("res://screens/lobby/compact_squad.tscn")
const CompactSquad = preload("res://screens/lobby/compact_squad.gd")

@onready var _squad_grid: GridContainer = %SquadGrid
@onready var _readiness: Label = %Readiness
@onready var _own_card: SquadCard = %OwnCard
@onready var _others: Label = %Others
@onready var _scroll: ScrollContainer = $Margin/Layout/Squads


func _ready() -> void:
	super()
	squads_changed.connect(_show_squads)


func _show_squads(squads: Array, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	var waiting := PackedStringArray()
	var total := 0
	var host := ""
	var slot := 0
	var found := false
	for index in squads.size():
		var squad: Dictionary = squads[index]
		for member: Dictionary in squad.members:
			total += 1
			if int(member.playerId) == host_id:
				host = member.displayName
			if not member.ready:
				waiting.append("%s (Squad %d)" % [member.displayName, index + 1])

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
	_readiness.visible = total > 0
	var summary := "%d / %d ready" % [total - waiting.size(), total]
	if not waiting.is_empty():
		summary += "   ·   Waiting for " + ", ".join(waiting)
	if not host.is_empty() and host_id != local_id:
		summary += "   ·   Host: " + host
	_readiness.text = summary
	_readiness.tooltip_text = summary
	while _squad_grid.get_child_count() > slot:
		var extra := _squad_grid.get_child(-1)
		_squad_grid.remove_child(extra)
		extra.queue_free()
	if slot == 0:
		_scroll.scroll_vertical = 0
