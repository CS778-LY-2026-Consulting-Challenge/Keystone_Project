extends CanvasLayer

signal play_again_requested
signal leave_requested
signal knockout_choice_requested(choice: String)
signal spectate_prev_requested
signal spectate_next_requested
signal spectate_player_requested(player_id: int)
signal ghost_notice_visibility_changed(shown: bool)

const ArtStyle = preload("res://match/art_style.gd")
const GhostDock = preload("res://screens/results/ghost_dock.gd")
const MatchResults = preload("res://screens/results/match_results.gd")
const MATCH_RESULTS_SCENE = preload("res://screens/results/match_results.tscn")
const SpectatorPlayerCard = preload("res://screens/results/spectator_player_card.gd")
const SpectatorPlayerPicker = preload("res://screens/results/spectator_player_picker.gd")
const SPECTATOR_PICKER_SCENE = preload("res://screens/results/spectator_player_picker.tscn")
const SPECTATOR_CARD_SCENE = preload("res://screens/results/spectator_player_card.tscn")
const GhostCutoffNotice = preload("res://screens/results/ghost_cutoff_notice.gd")
const GHOST_CUTOFF_SCENE = preload("res://screens/results/ghost_cutoff_notice.tscn")
const GHOST_DOCK_SCENE = preload("res://screens/results/ghost_dock.tscn")

const LOCAL_SQUAD_COLOR := Color(0.50, 0.88, 0.72, 1)
const OTHER_PLAYER_COLOR := Color("e5eff5")
const KNOCKOUT_ATTACKER_COLOR := Color("ff7480")
const SPECTATOR_DOCK_MARGIN := 32.0
const SPECTATOR_DOCK_WIDTH := 416.0
const SPECTATOR_TEXT_SIZE := 20
const TRANSITION_NOTICE_SECONDS := 4.0
const GHOST_HINT_CHOOSING := "Move at 80% speed and place bombs with Space to help your squad."

var _heading := ""
var _cause := ""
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
var _spectator_picker: SpectatorPlayerPicker
var _spectator_card: SpectatorPlayerCard
var _ghost_hint: Label
var _ghost_dock: GhostDock
var _ghost_cutoff_notice: GhostCutoffNotice
var _screen: MatchResults

@onready var _dock: CenterContainer = %Dock
@onready var _dock_card: PanelContainer = _dock.get_node("Card")
@onready var _title: Label = %Title
@onready var _cause_label: Label = %Cause
@onready var _spectate: Button = %Spectate
@onready var _play_again: Button = %PlayAgain


func _ready() -> void:
	# Swap in the standalone final screen while retaining the existing match dock.
	var legacy_screen: Control = %Screen
	remove_child(legacy_screen)
	legacy_screen.queue_free()
	_screen = MATCH_RESULTS_SCENE.instantiate() as MatchResults
	add_child(_screen)
	_screen.reset()
	_screen.play_again_requested.connect(play_again_requested.emit)
	_screen.spectate_requested.connect(_toggle_spectate_from_results)

	_play_again.pressed.connect(play_again_requested.emit)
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
	_ghost_cutoff_notice = GHOST_CUTOFF_SCENE.instantiate() as GhostCutoffNotice
	_ghost_cutoff_notice.hide()
	add_child(_ghost_cutoff_notice)
	_ghost_cutoff_notice.visibility_changed.connect(func() -> void:
		ghost_notice_visibility_changed.emit(_ghost_cutoff_notice.is_visible_in_tree())
	)
	_spectator_card = SPECTATOR_CARD_SCENE.instantiate() as SpectatorPlayerCard
	_spectator_card.hide()
	content.add_child(_spectator_card)
	content.move_child(_spectator_card, 0)
	_spectator_card.previous_requested.connect(spectate_prev_requested.emit)
	_spectator_card.next_requested.connect(spectate_next_requested.emit)
	_spectator_picker = SPECTATOR_PICKER_SCENE.instantiate() as SpectatorPlayerPicker
	_spectator_picker.hide()
	content.add_child(_spectator_picker)
	content.move_child(_spectator_picker, _cause_label.get_index() + 1)
	_spectator_picker.player_requested.connect(spectate_player_requested.emit)
	_spectator_picker.return_ghost_requested.connect(_request_choice.bind("ghost"))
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



func reset() -> void:
	_ghost_cutoff_notice.clear()
	hide()
	_screen.reset()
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
	_cause = ""
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_spectate.set_pressed_no_signal(false)
	_spectator_picker.reset()
	_update_dock_focus()
	_dock.hide()
	_spectator_card.hide()


func show_knockout(cause: String) -> void:
	_finished = false
	_heading = "Knocked out"
	_cause = cause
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
		show_transition_notice("Ghost controls restored.")
	else:
		_refresh()


## A new camera or control transition replaces the previous brief notice.
func show_transition_notice(notice: String) -> void:
	_transition_notice = notice
	_transition_timer.start()
	_refresh()


func show_target_lost_notice() -> void:
	show_transition_notice("Target out. View switched.")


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
		local_members: Array = [],
		standings: Array[Dictionary] = [],
		combat_stats: Dictionary = {},
		combat_report: Dictionary = {},
		character: String = "",
		outcome: String = "draw"
) -> void:
	_ghost_cutoff_notice.clear()
	_finished = true
	_ghost_mode = ""
	_can_return_as_ghost = false
	_clear_transition_notice()
	_ghost_play_ended = false
	_heading = heading
	_cause = cause
	_screen.set_result(heading, rank, cause, summary, local_members, standings, combat_stats, combat_report, character, outcome)
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_spectate.set_pressed_no_signal(false)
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
	for button: Button in [_become_ghost, _leave_match, _spectate, _play_again]:
		button.focus_mode = focus_mode


func is_spectating() -> bool:
	return visible and _spectate.button_pressed


func set_spectator_target(display_name: String, index: int = 0, total: int = 0, player_id: int = 0) -> void:
	if (
		display_name != _watching
		or index != _watching_index
		or total != _watching_total
	):
		_watching = display_name
		_watching_index = index
		_watching_total = total
		_refresh()
	_spectator_picker.set_watched_player(player_id)


func set_spectator_profile(character: String, squadmate: bool, eliminated_you: bool, hp: int, power_ups: Dictionary, totals: Dictionary) -> void:
	var name_color := LOCAL_SQUAD_COLOR if squadmate else OTHER_PLAYER_COLOR
	if eliminated_you:
		name_color = KNOCKOUT_ATTACKER_COLOR
	_spectator_card.set_player(_watching, character, name_color, hp, power_ups, totals)


## The match calls this when the set of living targets changes.
func set_spectator_players(players: Array[Dictionary]) -> void:
	for player: Dictionary in players:
		var color := LOCAL_SQUAD_COLOR if player.squadmate else OTHER_PLAYER_COLOR
		player["color"] = KNOCKOUT_ATTACKER_COLOR if player.eliminated_you else color
	_spectator_picker.set_players(players)


func spectator_search_has_focus() -> bool:
	return _spectator_picker.search_has_focus()


func close_spectator_picker() -> bool:
	return _spectator_picker.close_from_keyboard()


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
	if compact:
		_dock_card.add_theme_stylebox_override("panel", _spectator_card.dock_style)
	else:
		_dock_card.remove_theme_stylebox_override("panel")
	_cause_label.custom_minimum_size.x = 0.0 if compact else 510.0
	_title.add_theme_font_size_override("font_size", 26 if compact else 38)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if compact else TextServer.OVERRUN_NO_TRIMMING
	for control: Control in [_cause_label, _become_ghost, _leave_match, _spectate, _play_again]:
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
	_become_ghost.visible = _ghost_mode == "choosing"
	_play_again.visible = true
	_play_again.theme_type_variation = &"PrimaryButton" if not _become_ghost.visible and not _can_return_as_ghost else &""
	_spectate.visible = _ghost_mode != "spectating"

	_title.text = _heading
	var show_player_card := spectating and _watching_total > 0
	_spectator_card.visible = show_player_card
	_title.get_parent().visible = not show_player_card
	_spectator_card.set_navigation(_can_return_as_ghost, _watching_index, _watching_total)
	_ghost_hint.visible = not spectating and _ghost_mode == "choosing"
	_spectator_picker.set_spectating(spectating, _can_return_as_ghost)
	if spectating:
		_title.text = "Spectating"
	_cause_label.text = _spectator_status() if spectating else _cause
	_cause_label.visible = not _cause_label.text.is_empty()


func _spectator_status() -> String:
	if not _transition_notice.is_empty():
		return _transition_notice
	if _ghost_mode == "spectating" and not _can_return_as_ghost and not _ghost_play_ended and not _cause.is_empty():
		return _cause
	if _watching_total == 0:
		return "No living players to watch."
	return ""
