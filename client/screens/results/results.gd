extends CanvasLayer

signal play_again_requested
signal spectate_prev_requested
signal spectate_next_requested

const LOCAL_SQUAD_COLOR := Color(0.50, 0.88, 0.72, 1)

var _heading := ""
var _rank := 0
var _cause := ""
var _summary := ""
var _local_members: PackedStringArray = []
var _standings: Array[Dictionary] = []
var _watching := ""
var _watching_index := 0
var _watching_total := 0
var _watching_squad_only := false
var _finished := false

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
@onready var _dock: Control = %Dock
@onready var _prev_target: Button = %PrevTarget
@onready var _title: Label = %Title
@onready var _next_target: Button = %NextTarget
@onready var _cause_label: Label = %Cause
@onready var _spectate: Button = %Spectate


func _ready() -> void:
	%PlayAgain.pressed.connect(func() -> void: play_again_requested.emit())
	_result_play_again.pressed.connect(func() -> void: play_again_requested.emit())
	_result_spectate.pressed.connect(_toggle_spectate_from_results)
	_prev_target.pressed.connect(func() -> void: spectate_prev_requested.emit())
	_next_target.pressed.connect(func() -> void: spectate_next_requested.emit())
	_spectate.toggled.connect(func(_enabled: bool) -> void: _refresh())


func reset() -> void:
	hide()
	_finished = false
	_heading = ""
	_rank = 0
	_cause = ""
	_summary = ""
	_local_members = []
	_standings = []
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_watching_squad_only = false
	_spectate.set_pressed_no_signal(false)
	_clear_standings()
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


func show_result(
		heading: String,
		rank: int,
		cause: String,
		summary: String = "",
		local_members: PackedStringArray = PackedStringArray(),
		standings: Array[Dictionary] = []
) -> void:
	_finished = true
	_heading = heading
	_rank = rank
	_cause = cause
	_summary = summary
	_local_members = local_members
	_standings = standings
	_watching = ""
	_watching_index = 0
	_watching_total = 0
	_watching_squad_only = false
	_spectate.set_pressed_no_signal(false)
	_populate_standings()
	_refresh()
	show()
	# Release focus so an in-flight bomb key (Space) cannot immediately trigger Play again or Spectate.
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func is_spectating() -> bool:
	return visible and _spectate.button_pressed


func set_spectator_target(display_name: String, index: int = 0, total: int = 0, squad_only: bool = false) -> void:
	if (
		display_name != _watching
		or index != _watching_index
		or total != _watching_total
		or squad_only != _watching_squad_only
	):
		_watching = display_name
		_watching_index = index
		_watching_total = total
		_watching_squad_only = squad_only
		_refresh()


func _toggle_spectate_from_results() -> void:
	_spectate.button_pressed = true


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


func _refresh() -> void:
	var spectating := _spectate.button_pressed
	var show_results_screen := _finished and not spectating
	_screen.visible = show_results_screen
	_dock.visible = not show_results_screen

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
	if spectating:
		_title.text = "Spectating" if _watching.is_empty() else "Watching %s" % _watching
		if _watching_total > 0:
			var label := "Squadmate" if _watching_squad_only else "Survivor"
			_cause_label.text = "%s %d / %d" % [label, _watching_index + 1, _watching_total]
			_cause_label.visible = true
		else:
			_cause_label.text = ""
			_cause_label.visible = false
	else:
		_cause_label.text = _cause
		_cause_label.visible = not _cause.is_empty()
