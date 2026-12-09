extends VBoxContainer
## A name filter changes the displayed rows, never the camera's candidate pool.

signal player_requested(player_id: int)
signal return_ghost_requested

const PlayerCard = preload("res://screens/results/spectator_player_card.gd")
const MAX_LIST_HEIGHT := 172.0

@onready var _return_ghost: Button = %ReturnGhost
@onready var _toggle: Button = %PlayersToggle
@onready var _search: LineEdit = %Search
@onready var _list: ItemList = %SpectatorPlayers
@onready var _no_matches: Label = %NoMatches

var _players: Array[Dictionary] = []
var _visible_rows: Dictionary[int, int] = {}
var _watched_id := 0
var _spectating := false
var _can_return := false


func _ready() -> void:
	_return_ghost.pressed.connect(return_ghost_requested.emit)
	_toggle.toggled.connect(_set_expanded)
	_search.text_changed.connect(func(_text: String) -> void: _rebuild_rows())
	_search.text_submitted.connect(func(_text: String) -> void:
		if _list.item_count == 1:
			_choose(0)
	)
	_list.item_selected.connect(_choose)


func set_players(players: Array[Dictionary]) -> void:
	_players = players
	_refresh_availability()
	_rebuild_rows()


func set_spectating(active: bool, can_return: bool) -> void:
	_spectating = active
	_can_return = can_return
	_refresh_availability()


func set_watched_player(player_id: int) -> void:
	if _watched_id == player_id:
		return
	_watched_id = player_id
	_sync_selection()


func reset() -> void:
	_spectating = false
	_can_return = false
	_watched_id = 0
	_players = []
	_toggle.set_pressed_no_signal(false)
	_set_expanded(false)
	_refresh_availability()
	_visible_rows.clear()
	_list.clear()


func search_has_focus() -> bool:
	return _search.is_visible_in_tree() and _search.has_focus()


func close_from_keyboard() -> bool:
	if not _toggle.is_visible_in_tree() or not _toggle.button_pressed:
		return false
	_toggle.button_pressed = false
	_toggle.grab_focus()
	return true


func _refresh_availability() -> void:
	_toggle.visible = _spectating and not _players.is_empty()
	_return_ghost.visible = _spectating and _can_return
	visible = _toggle.visible or _return_ghost.visible
	if not _toggle.visible and _toggle.button_pressed:
		_toggle.button_pressed = false


func _set_expanded(expanded: bool) -> void:
	_toggle.text = "Hide players" if expanded else "Show players"
	_search.visible = expanded
	if expanded:
		_rebuild_rows()
		_search.grab_focus()
	else:
		_search.clear()
		_list.hide()
		_no_matches.hide()


func _rebuild_rows() -> void:
	if not _toggle.button_pressed:
		return
	var query := _search.text.strip_edges()
	_list.clear()
	_visible_rows.clear()
	for player: Dictionary in _players:
		var display_name: String = player.display_name
		if not query.is_empty() and display_name.findn(query) < 0:
			continue
		var label := display_name + " — eliminated you" if player.eliminated_you else display_name
		var row := _list.add_item(label, PlayerCard.portrait_for(player.character))
		_list.set_item_metadata(row, player.player_id)
		_list.set_item_tooltip(row, label)
		_list.set_item_custom_fg_color(row, player.color)
		_visible_rows[player.player_id] = row

	# Keep the full list scrollable while letting narrow searches take less screen space.
	var row_height := maxi(_list.fixed_icon_size.y, _list.get_theme_font_size("font_size"))
	row_height += _list.get_theme_constant("v_separation")
	var padding := _list.get_theme_stylebox("panel").get_minimum_size().y
	_list.custom_minimum_size.y = minf(MAX_LIST_HEIGHT, padding + row_height * _list.item_count)
	_list.visible = _list.item_count > 0
	_no_matches.visible = not _list.visible
	_sync_selection()


func _sync_selection() -> void:
	_list.deselect_all()
	if _toggle.button_pressed and _visible_rows.has(_watched_id):
		_list.select(_visible_rows[_watched_id])
		_list.ensure_current_is_visible()


func _choose(row: int) -> void:
	if row >= 0 and row < _list.item_count:
		_list.grab_focus()
		player_requested.emit(int(_list.get_item_metadata(row)))
