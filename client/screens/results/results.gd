extends CanvasLayer

signal play_again_requested
signal leave_requested
signal knockout_choice_requested(choice: String)
signal spectate_prev_requested
signal spectate_next_requested
signal spectate_player_requested(player_id: int)
signal ghost_notice_visibility_changed(shown: bool)

const ArtStyle = preload("res://match/art_style.gd")
const CombatStatsView = preload("res://match/hud/combat_stats.gd")
const GhostDock = preload("res://screens/results/ghost_dock.gd")
const GhostCutoffNotice = preload("res://screens/results/ghost_cutoff_notice.gd")
const GHOST_CUTOFF_SCENE = preload("res://screens/results/ghost_cutoff_notice.tscn")
const GHOST_DOCK_SCENE = preload("res://screens/results/ghost_dock.tscn")

const LOCAL_SQUAD_COLOR := Color(0.50, 0.88, 0.72, 1)
const OTHER_PLAYER_COLOR := Color("e5eff5")
const KNOCKOUT_ATTACKER_COLOR := Color("ff7480")
const SPECTATOR_DOCK_MARGIN := 32.0
const SPECTATOR_DOCK_WIDTH := 416.0
const SPECTATOR_LIST_HEIGHT := 172.0
const SPECTATOR_TEXT_SIZE := 20
const TRANSITION_NOTICE_SECONDS := 4.0
const GHOST_HINT_CHOOSING := "Move at 80% speed and place bombs with Space to help your squad."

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
var _transition_notice := ""
var _transition_timer: Timer
var _compact_dock := false
var _become_ghost: Button
var _leave_match: Button
var _players_toggle: Button
var _spectator_list: ItemList
var _ghost_cutoff_notice: GhostCutoffNotice
var _ghost_hint: Label
var _ghost_dock: GhostDock
var _combat_stats: CombatStatsView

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
	_combat_stats = CombatStatsView.new(false)
	var result_content := _rank_label.get_parent()
	result_content.add_child(_combat_stats)
	result_content.move_child(_combat_stats, _rank_label.get_index() + 1)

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
	_create_ghost_choice_hint()
	_ghost_dock = GHOST_DOCK_SCENE.instantiate() as GhostDock
	_ghost_dock.hide()
	add_child(_ghost_dock)
	_ghost_dock.play_again_requested.connect(func() -> void: play_again_requested.emit())
	_ghost_dock.spectate_requested.connect(_request_choice.bind("spectate"))
	_ghost_dock.leave_requested.connect(func() -> void: leave_requested.emit())
	_create_spectator_list()
	_ghost_cutoff_notice = GHOST_CUTOFF_SCENE.instantiate() as GhostCutoffNotice
	_ghost_cutoff_notice.hide()
	add_child(_ghost_cutoff_notice)
	_ghost_cutoff_notice.visibility_changed.connect(func() -> void:
		ghost_notice_visibility_changed.emit(_ghost_cutoff_notice.is_visible_in_tree())
	)
	_transition_timer = Timer.new()
	_transition_timer.one_shot = true
	_transition_timer.wait_time = TRANSITION_NOTICE_SECONDS
	_transition_timer.timeout.connect(func() -> void:
		_transition_notice = ""
		_refresh()
	)
	add_child(_transition_timer)


func _create_ghost_choice_hint() -> void:
	var content := _cause_label.get_parent()
	_ghost_hint = Label.new()
	_ghost_hint.name = "GhostHint"
	_ghost_hint.text = GHOST_HINT_CHOOSING
	_ghost_hint.theme_type_variation = &"Muted"
	_ghost_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ghost_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ghost_hint.add_theme_font_size_override("font_size", 20)
	_ghost_hint.add_theme_color_override("font_color", ArtStyle.GHOST_TINT)
	_ghost_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_hint.hide()
	content.add_child(_ghost_hint)
	content.move_child(_ghost_hint, _cause_label.get_index() + 1)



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
	_ghost_cutoff_notice.clear()
	hide()
	_combat_stats.hide()
	_finished = false
	_ghost_mode = ""
	_can_return_as_ghost = false
	_ghost_play_ended = false
	_clear_transition_notice()
	_set_spectator_layout(false)
	_ghost_hint.hide()
	_ghost_dock.set_cooldown(0, 1)
	_ghost_dock.set_transition_notice("")
	_ghost_dock.hide()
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
	var just_ended := ghost_play_ended and not _ghost_play_ended
	if mode != _ghost_mode:
		_clear_transition_notice()
	_ghost_mode = mode
	_can_return_as_ghost = can_return
	_ghost_play_ended = ghost_play_ended
	_spectate.set_pressed_no_signal(mode == "spectating")
	_release_own_focus()
	_update_dock_focus()
	if just_ended:
		_ghost_cutoff_notice.show_finished()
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


## Only show advance warning to players who are using ghost play or can still enter it.
func update_ghost_cutoff(remaining_ms: int) -> void:
	var can_play := _ghost_mode == "ghost" or _ghost_mode == "choosing" or _can_return_as_ghost
	_ghost_cutoff_notice.update_countdown(remaining_ms if not _finished and can_play else -1)


func set_ghost_cooldown(remaining_ms: int, cooldown_ms: int = 0) -> void:
	_ghost_dock.set_cooldown(remaining_ms, cooldown_ms)


func show_result(
		heading: String,
		rank: int,
		cause: String,
		summary: String = "",
		local_members: PackedStringArray = PackedStringArray(),
		standings: Array[Dictionary] = [],
		combat_stats: Dictionary = {}
) -> void:
	_ghost_cutoff_notice.clear()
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
	_combat_stats.show_totals(combat_stats)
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
	# The active ghost bar has mouse-only actions so Space still places bombs.
	# The knockout and spectator dock can take focus when it becomes visible again.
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
	var show_ghost_dock := not _finished and not spectating and _ghost_mode == "ghost"
	_screen.visible = show_results_screen
	_dock.visible = not show_results_screen and not show_ghost_dock
	_ghost_dock.visible = show_ghost_dock
	_ghost_dock.set_transition_notice(_transition_notice if show_ghost_dock else "")
	_become_ghost.visible = _ghost_mode == "choosing" or _can_return_as_ghost
	_become_ghost.text = "Return as a ghost" if _can_return_as_ghost else "Become a ghost"
	_become_ghost.tooltip_text = ""
	if _can_return_as_ghost and not _watching.is_empty():
		_become_ghost.tooltip_text = "Land beside the player you follow if a tile is open. Otherwise, return near your last position."
	_play_again.visible = true
	_play_again.theme_type_variation = &"PrimaryButton" if not _become_ghost.visible else &""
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
	_ghost_hint.visible = not spectating and _ghost_mode == "choosing"
	_refresh_spectator_list()
	if spectating:
		_title.text = "Spectating"
		if not _watching.is_empty():
			_title.text = ("Possessing %s" if _can_return_as_ghost else "Watching %s") % _watching
		var details: PackedStringArray = []
		if _can_return_as_ghost:
			details.append("You can return as a ghost before ghost play ends.")
		elif _ghost_mode == "spectating" and not _ghost_play_ended and not _cause.is_empty():
			details.append(_cause)

		if _watching_total > 0:
			if not _transition_notice.is_empty():
				details.append(_transition_notice)
			details.append("Survivor %d / %d" % [_watching_index + 1, _watching_total])
		else:
			details.append("No living players to watch.")
		_cause_label.text = "\n".join(details)
		_cause_label.visible = true
	else:
		_cause_label.text = _cause
		_cause_label.visible = not _cause.is_empty()
