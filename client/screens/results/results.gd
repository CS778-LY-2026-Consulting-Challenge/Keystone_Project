extends CanvasLayer

signal play_again_requested
signal leave_requested
signal knockout_choice_requested(choice: String)
signal spectate_prev_requested
signal spectate_next_requested
signal spectate_player_requested(player_id: int)

const ArtStyle = preload("res://match/art_style.gd")

const LOCAL_SQUAD_COLOR := Color(0.50, 0.88, 0.72, 1)
const OTHER_PLAYER_COLOR := Color("e5eff5")
const KNOCKOUT_ATTACKER_COLOR := Color("ff7480")
const SPECTATOR_DOCK_MARGIN := 32.0
const SPECTATOR_DOCK_WIDTH := 416.0
const SPECTATOR_LIST_HEIGHT := 172.0
const SPECTATOR_TEXT_SIZE := 20
const TRANSITION_NOTICE_SECONDS := 4.0
const GHOST_COOLDOWN_BG := Color(0.055, 0.10, 0.12, 1)
const GHOST_HINT_CHOOSING := "Move at 80% speed and place bombs with Space to help your squad."
const GHOST_HINT_ACTIVE := "80% speed · Bombs hurt rivals & break walls · Fades in final stage"
const GHOST_PLAY_ENDED_NOTICE := "The final collapse warning ended ghost play."

var _heading := ""
var _rank := 0
var _cause := ""
var _summary := ""
var _local_members: PackedStringArray = []
var _standings: Array[Dictionary] = []
var _watching := ""
var _watching_index := 0
var _watching_total := 0
var _finished := false
var _ghost_mode := ""
var _can_return_as_ghost := false
var _ghost_play_ended := false
var _ghost_cooldown := ""
var _transition_notice := ""
var _transition_timer: Timer
var _compact_dock := false
var _ghost_cooldown_remaining_ms := 0
var _ghost_cooldown_total_ms := 0
var _become_ghost: Button
var _leave_match: Button
var _players_toggle: Button
var _spectator_list: ItemList
var _ghost_hint: Label
var _ghost_cooldown_bar: ProgressBar
var _ghost_bar_fill_charging: StyleBoxFlat
var _ghost_bar_fill_ready: StyleBoxFlat
var _combat_stats_label: Label

@onready var _screen: Control = %Screen
@onready var _result_title: Label = %ResultTitle
@onready var _rank_label: Label = %Rank
@onready var _your_squad_label: Label = %YourSquad
@onready var _summary_label: Label = %Summary
@onready var _result_cause: Label = %ResultCause
@onready var _standings_separator: HSeparator = %StandingsSeparator
@onready var _standings_label: Label = %StandingsLabel
@onready var _standings_panel: PanelContainer = %StandingsPanel
@onready var _standings_scroll: ScrollContainer = %StandingsScroll
@onready var _standings_list: VBoxContainer = %Standings
@onready var _result_play_again: Button = %ResultPlayAgain
@onready var _result_spectate: Button = %ResultSpectate
@onready var _dock: CenterContainer = %Dock
@onready var _dock_card: PanelContainer = _dock.get_node("Card")
@onready var _prev_target: Button = %PrevTarget
@onready var _title: Label = %Title
@onready var _next_target: Button = %NextTarget
@onready var _cause_label: Label = %Cause
@onready var _spectate: Button = %Spectate
@onready var _play_again: Button = %PlayAgain


func _ready() -> void:
	_combat_stats_label = Label.new()
	_combat_stats_label.name = "CombatStats"
	_combat_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_combat_stats_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_combat_stats_label.add_theme_font_size_override("font_size", 24)
	_combat_stats_label.hide()
	var result_content := _rank_label.get_parent()
	result_content.add_child(_combat_stats_label)
	result_content.move_child(_combat_stats_label, _rank_label.get_index() + 1)

	_play_again.pressed.connect(func() -> void: play_again_requested.emit())
	_result_play_again.pressed.connect(func() -> void: play_again_requested.emit())
	_result_spectate.pressed.connect(_toggle_spectate_from_results)
	_prev_target.pressed.connect(func() -> void: spectate_prev_requested.emit())
	_next_target.pressed.connect(func() -> void: spectate_next_requested.emit())
	_spectate.toggled.connect(_on_spectate_toggled)
	_become_ghost = Button.new()
	_become_ghost.name = "BecomeGhost"
	_become_ghost.text = "Become a ghost"
	_become_ghost.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_become_ghost.theme_type_variation = &"PrimaryButton"
	_become_ghost.hide()
	var actions := _spectate.get_parent()
	var content := actions.get_parent()
	content.add_child(_become_ghost)
	content.move_child(_become_ghost, actions.get_index())
	_become_ghost.pressed.connect(_request_choice.bind("ghost"))
	_leave_match = Button.new()
	_leave_match.name = "LeaveMatch"
	_leave_match.text = "Leave match"
	_leave_match.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(_leave_match)
	_leave_match.pressed.connect(func() -> void: leave_requested.emit())
	_create_ghost_controls()
	_create_spectator_list()
	_transition_timer = Timer.new()
	_transition_timer.one_shot = true
	_transition_timer.wait_time = TRANSITION_NOTICE_SECONDS
	_transition_timer.timeout.connect(func() -> void:
		_transition_notice = ""
		_refresh()
	)
	add_child(_transition_timer)


func _create_ghost_controls() -> void:
	var content := _cause_label.get_parent()
	_ghost_hint = Label.new()
	_ghost_hint.name = "GhostHint"
	_ghost_hint.theme_type_variation = &"Muted"
	_ghost_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ghost_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ghost_hint.add_theme_font_size_override("font_size", 20)
	_ghost_hint.add_theme_color_override("font_color", ArtStyle.GHOST_TINT)
	_ghost_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_hint.hide()
	content.add_child(_ghost_hint)
	content.move_child(_ghost_hint, _cause_label.get_index() + 1)

	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = GHOST_COOLDOWN_BG
	bar_bg.set_corner_radius_all(6)

	_ghost_bar_fill_charging = StyleBoxFlat.new()
	_ghost_bar_fill_charging.bg_color = ArtStyle.GHOST_TINT
	_ghost_bar_fill_charging.set_corner_radius_all(6)

	_ghost_bar_fill_ready = StyleBoxFlat.new()
	_ghost_bar_fill_ready.bg_color = LOCAL_SQUAD_COLOR
	_ghost_bar_fill_ready.set_corner_radius_all(6)

	_ghost_cooldown_bar = ProgressBar.new()
	_ghost_cooldown_bar.name = "GhostCooldownBar"
	_ghost_cooldown_bar.custom_minimum_size = Vector2(0.0, 14.0)
	_ghost_cooldown_bar.show_percentage = false
	_ghost_cooldown_bar.focus_mode = Control.FOCUS_NONE
	_ghost_cooldown_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_cooldown_bar.min_value = 0.0
	_ghost_cooldown_bar.max_value = 1.0
	_ghost_cooldown_bar.value = 1.0
	_ghost_cooldown_bar.add_theme_stylebox_override("background", bar_bg)
	_ghost_cooldown_bar.add_theme_stylebox_override("fill", _ghost_bar_fill_ready)
	_ghost_cooldown_bar.hide()
	content.add_child(_ghost_cooldown_bar)
	content.move_child(_ghost_cooldown_bar, _ghost_hint.get_index() + 1)


func _create_spectator_list() -> void:
	var content := _cause_label.get_parent()
	_players_toggle = Button.new()
	_players_toggle.name = "PlayersToggle"
	_players_toggle.text = "Show players"
	_players_toggle.toggle_mode = true
	_players_toggle.hide()
	content.add_child(_players_toggle)
	content.move_child(_players_toggle, _cause_label.get_index() + 1)
	_players_toggle.toggled.connect(func(expanded: bool) -> void:
		_refresh_spectator_list()
		if expanded:
			_spectator_list.ensure_current_is_visible()
	)

	_spectator_list = ItemList.new()
	_spectator_list.name = "SpectatorPlayers"
	_spectator_list.custom_minimum_size.y = SPECTATOR_LIST_HEIGHT
	_spectator_list.add_theme_font_size_override("font_size", SPECTATOR_TEXT_SIZE)
	_spectator_list.add_theme_constant_override("v_separation", 8)
	_spectator_list.hide()
	content.add_child(_spectator_list)
	content.move_child(_spectator_list, _players_toggle.get_index() + 1)
	_spectator_list.item_selected.connect(func(index: int) -> void:
		spectate_player_requested.emit(int(_spectator_list.get_item_metadata(index)))
	)


func reset() -> void:
	hide()
	_combat_stats_label.hide()
	_finished = false
	_ghost_mode = ""
	_can_return_as_ghost = false
	_ghost_play_ended = false
	_ghost_cooldown = ""
	_clear_transition_notice()
	_set_spectator_layout(false)
	_ghost_cooldown_remaining_ms = 0
	_ghost_cooldown_total_ms = 0
	_ghost_hint.hide()
	_ghost_cooldown_bar.hide()
	_heading = ""
	_rank = 0
	_cause = ""
	_summary = ""
	_local_members = []
	_standings = []
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_spectate.set_pressed_no_signal(false)
	_spectator_list.clear()
	_refresh_spectator_list()
	_clear_standings()
	_update_dock_focus()
	_screen.hide()
	_dock.hide()


func show_knockout(cause: String) -> void:
	_finished = false
	_heading = "Knocked out"
	_rank = 0
	_cause = cause
	_summary = ""
	_local_members = []
	_standings = []
	_refresh()
	show()
	_release_own_focus()


func set_ghost_mode(mode: String, can_return: bool, ghost_play_ended: bool = false) -> void:
	var returned_as_ghost := mode == "ghost" and _ghost_mode == "spectating"
	if mode != _ghost_mode:
		_clear_transition_notice()
	_ghost_mode = mode
	_can_return_as_ghost = can_return
	_ghost_play_ended = ghost_play_ended
	_spectate.set_pressed_no_signal(mode == "spectating")
	_release_own_focus()
	_update_dock_focus()
	if returned_as_ghost:
		show_transition_notice("You are back in control of your ghost.")
	else:
		_refresh()


## A new camera or control transition replaces the previous brief notice.
func show_transition_notice(notice: String) -> void:
	_transition_notice = notice
	_transition_timer.start()
	_refresh()


func _clear_transition_notice() -> void:
	_transition_timer.stop()
	_transition_notice = ""


func set_ghost_cooldown(remaining_ms: int, cooldown_ms: int = 0) -> void:
	_ghost_cooldown_remaining_ms = maxi(0, remaining_ms)
	if cooldown_ms > 0:
		_ghost_cooldown_total_ms = cooldown_ms
	var seconds := ceili(_ghost_cooldown_remaining_ms / 1000.0)
	var text := "Bomb ready — Space" if seconds <= 0 else "Bomb ready in %d s" % seconds
	_update_ghost_cooldown_bar()
	if _ghost_cooldown != text:
		_ghost_cooldown = text
		_refresh()


func _update_ghost_cooldown_bar() -> void:
	if _ghost_cooldown_bar == null:
		return
	var total := float(_ghost_cooldown_total_ms) if _ghost_cooldown_total_ms > 0 else float(maxi(_ghost_cooldown_remaining_ms, 1))
	var remaining := clampf(float(_ghost_cooldown_remaining_ms), 0.0, total)
	_ghost_cooldown_bar.max_value = total
	_ghost_cooldown_bar.value = total - remaining
	var ready := _ghost_cooldown_remaining_ms <= 0
	_ghost_cooldown_bar.add_theme_stylebox_override("fill", _ghost_bar_fill_ready if ready else _ghost_bar_fill_charging)


func show_result(
		heading: String,
		rank: int,
		cause: String,
		summary: String = "",
		local_members: PackedStringArray = PackedStringArray(),
		standings: Array[Dictionary] = [],
		combat_stats: Dictionary = {}
) -> void:
	_finished = true
	_ghost_mode = ""
	_can_return_as_ghost = false
	_clear_transition_notice()
	_ghost_play_ended = false
	_heading = heading
	_rank = rank
	_cause = cause
	_summary = summary
	_local_members = local_members
	_standings = standings
	_combat_stats_label.visible = not combat_stats.is_empty()
	if _combat_stats_label.visible:
		_combat_stats_label.text = "Kills %d · Damage %d" % [combat_stats.kills, combat_stats.damage]
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_spectate.set_pressed_no_signal(false)
	_populate_standings()
	_refresh()
	show()
	_update_dock_focus()
	# An in-flight bomb key must not activate an action on this screen.
	_release_own_focus()


func _release_own_focus() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var focused := viewport.gui_get_focus_owner()
	if focused != null and is_ancestor_of(focused):
		viewport.gui_release_focus()


func _update_dock_focus() -> void:
	# Space places bombs during ghost play. Mouse clicks still work on the dock,
	# and the buttons can receive keyboard focus again once the player spectates.
	var focus_mode := Control.FOCUS_NONE if _ghost_mode == "ghost" else Control.FOCUS_ALL
	for button: Button in [_become_ghost, _leave_match, _spectate, _play_again, _prev_target, _next_target, _players_toggle]:
		button.focus_mode = focus_mode


func is_spectating() -> bool:
	return visible and _spectate.button_pressed


func set_spectator_target(display_name: String, index: int = 0, total: int = 0) -> void:
	if (
		display_name != _watching
		or index != _watching_index
		or total != _watching_total
	):
		_watching = display_name
		_watching_index = index
		_watching_total = total
		_refresh()
	if total > 0 and index < _spectator_list.item_count and not _spectator_list.is_selected(index):
		_spectator_list.select(index)
		if _spectator_list.visible:
			_spectator_list.ensure_current_is_visible()


## The match calls this when the set of living targets changes.
func set_spectator_players(players: Array[Dictionary]) -> void:
	var previous_id := 0
	var selected := _spectator_list.get_selected_items()
	if not selected.is_empty():
		previous_id = int(_spectator_list.get_item_metadata(selected[0]))
	_spectator_list.clear()
	for player: Dictionary in players:
		var text: String = player.display_name
		var color := LOCAL_SQUAD_COLOR if player.squadmate else OTHER_PLAYER_COLOR
		if player.eliminated_you:
			text += " — eliminated you"
			color = KNOCKOUT_ATTACKER_COLOR
		var index := _spectator_list.add_item(text)
		_spectator_list.set_item_custom_fg_color(index, color)
		_spectator_list.set_item_metadata(index, player.player_id)
		if player.player_id == previous_id:
			_spectator_list.select(index)
	_refresh_spectator_list()


func _refresh_spectator_list() -> void:
	var available := is_spectating() and _spectator_list.item_count > 0
	_players_toggle.visible = available
	if not available:
		_players_toggle.set_pressed_no_signal(false)
	var expanded := _players_toggle.button_pressed
	_players_toggle.text = "Hide players" if expanded else "Show players"
	_spectator_list.visible = expanded


func _toggle_spectate_from_results() -> void:
	_spectate.button_pressed = true


func _on_spectate_toggled(pressed: bool) -> void:
	if pressed and _ghost_mode in ["choosing", "ghost"]:
		_spectate.set_pressed_no_signal(false)
		_request_choice("spectate")
	else:
		if not pressed:
			_clear_transition_notice()
		_refresh()


func _request_choice(choice: String) -> void:
	_release_own_focus()
	knockout_choice_requested.emit(choice)


func _clear_standings() -> void:
	for child: Node in _standings_list.get_children():
		_standings_list.remove_child(child)
		child.queue_free()


func _populate_standings() -> void:
	_clear_standings()
	_standings_scroll.scroll_vertical = 0
	for i in range(_standings.size()):
		var entry: Dictionary = _standings[i]
		var entry_rank := int(entry.get("rank", i + 1))
		var is_local := bool(entry.get("is_local", false))
		var members: PackedStringArray = entry.get("members", PackedStringArray())
		var squad_label := "Your squad" if is_local else "Squad %d" % (i + 1)
		var text := "#%d  %s — %s" % [entry_rank, squad_label, ", ".join(members)] if not members.is_empty() else "#%d  %s" % [entry_rank, squad_label]
		var row := Label.new()
		row.text = text
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_theme_font_size_override("font_size", 24)
		if is_local:
			row.add_theme_color_override("font_color", LOCAL_SQUAD_COLOR)
		_standings_list.add_child(row)


## Spectators have their own corner so the centre of the map stays in view.
## Restore the scene's original layout when returning to ghost play or results.
func _set_spectator_layout(compact: bool) -> void:
	if _compact_dock == compact:
		return
	_compact_dock = compact
	_dock.grow_horizontal = Control.GROW_DIRECTION_END if compact else Control.GROW_DIRECTION_BOTH
	_dock.anchor_right = 0.0 if compact else 1.0
	_dock.offset_left = SPECTATOR_DOCK_MARGIN if compact else 0.0
	_dock.offset_right = SPECTATOR_DOCK_MARGIN + SPECTATOR_DOCK_WIDTH if compact else 0.0
	_dock_card.custom_minimum_size.x = SPECTATOR_DOCK_WIDTH if compact else 560.0
	_cause_label.custom_minimum_size.x = 0.0 if compact else 510.0
	_title.add_theme_font_size_override("font_size", 26 if compact else 38)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if compact else TextServer.OVERRUN_NO_TRIMMING
	for control: Control in [_cause_label, _prev_target, _next_target, _players_toggle, _become_ghost, _leave_match, _spectate, _play_again]:
		if compact:
			control.add_theme_font_size_override("font_size", SPECTATOR_TEXT_SIZE)
		else:
			control.remove_theme_font_size_override("font_size")


func _refresh() -> void:
	var spectating := _spectate.button_pressed
	_set_spectator_layout(spectating)
	var show_results_screen := _finished and not spectating
	_screen.visible = show_results_screen
	_dock.visible = not show_results_screen
	_become_ghost.visible = _ghost_mode == "choosing" or _can_return_as_ghost
	_become_ghost.text = "Return as a ghost" if _can_return_as_ghost else "Become a ghost"
	_become_ghost.tooltip_text = ""
	if _can_return_as_ghost and not _watching.is_empty():
		_become_ghost.tooltip_text = "Land beside the player you follow if a tile is open. Otherwise, return near your last position."
	_play_again.visible = true
	_play_again.theme_type_variation = &"PrimaryButton" if not _become_ghost.visible and _ghost_mode != "ghost" else &""
	_spectate.visible = _ghost_mode != "spectating"

	_result_title.text = _heading
	_rank_label.text = "Squad rank #%d" % _rank
	_rank_label.visible = _rank > 0
	_your_squad_label.text = "Your squad: %s" % ", ".join(_local_members)
	_your_squad_label.visible = not _local_members.is_empty()
	_summary_label.text = _summary
	_summary_label.visible = not _summary.is_empty()
	_result_cause.text = _cause
	_result_cause.visible = not _cause.is_empty()
	var has_standings := not _standings.is_empty()
	_standings_separator.visible = has_standings
	_standings_label.visible = has_standings
	_standings_panel.visible = has_standings

	_title.text = _heading
	_prev_target.visible = spectating and _watching_total > 1
	_next_target.visible = spectating and _watching_total > 1
	_ghost_cooldown_bar.visible = not spectating and _ghost_mode == "ghost"
	if _ghost_cooldown_bar.visible:
		_update_ghost_cooldown_bar()
	if not spectating and _ghost_mode == "ghost":
		_ghost_hint.text = GHOST_HINT_ACTIVE
		_ghost_hint.show()
	elif not spectating and _ghost_mode == "choosing":
		_ghost_hint.text = GHOST_HINT_CHOOSING
		_ghost_hint.show()
	else:
		_ghost_hint.hide()
	_refresh_spectator_list()
	if spectating:
		_title.text = "Spectating"
		if not _watching.is_empty():
			_title.text = ("Possessing %s" if _can_return_as_ghost else "Watching %s") % _watching
		var details: PackedStringArray = []
		if _ghost_play_ended:
			details.append(GHOST_PLAY_ENDED_NOTICE)
		elif _can_return_as_ghost:
			details.append("You can return as a ghost before the final warning.")
		elif _ghost_mode == "spectating" and not _cause.is_empty():
			details.append(_cause)

		if _watching_total > 0:
			if not _transition_notice.is_empty():
				details.append(_transition_notice)
			details.append("Survivor %d / %d" % [_watching_index + 1, _watching_total])
		else:
			details.append("No living players to watch.")
		_cause_label.text = "\n".join(details)
		_cause_label.visible = true
	elif _ghost_mode == "ghost":
		_title.text = "Ghost"
		_cause_label.text = _ghost_cooldown
		if not _transition_notice.is_empty():
			_cause_label.text += "\n" + _transition_notice
		_cause_label.visible = true
	else:
		_cause_label.text = _cause
		_cause_label.visible = not _cause.is_empty()
