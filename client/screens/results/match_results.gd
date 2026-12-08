extends Control
## The final standings and personal combat reports share a results sheet.

signal play_again_requested
signal spectate_requested

const MenuHero = preload("res://screens/start/hero.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")
const OUTCOME_STYLES := {"win": &"WinTitle", "loss": &"LossTitle", "draw": &"DrawTitle"}
const StandingRow = preload("res://screens/results/result_standing_row.gd")
const STANDING_ROW_SCENE = preload("res://screens/results/result_standing_row.tscn")
const CombatReport = preload("res://screens/results/combat_report.gd")
const KickedBombStats = preload("res://screens/results/kicked_bomb_stats.gd")

@onready var _title: Label = %ResultTitle
@onready var _rank: Label = %Rank
@onready var _portrait: MenuHero = %PlayerSkin
@onready var _your_squad: Label = %YourSquad
@onready var _summary: Label = %Summary
@onready var _cause: Label = %ResultCause
@onready var _metrics: HBoxContainer = %Metrics
@onready var _kills_value: Label = %KillsValue
@onready var _damage_value: Label = %DamageValue
@onready var _kicked_bomb_stats: KickedBombStats = %KickedBombStats
@onready var _combat_report: CombatReport = %CombatReport
@onready var _details: PanelContainer = %Details
@onready var _details_heading: Label = %DetailsHeading
@onready var _standings_panel: PanelContainer = %StandingsPanel
@onready var _standings_scroll: ScrollContainer = %StandingsScroll
@onready var _standings_list: VBoxContainer = %Standings
@onready var _find_my_squad: Button = %MySquad

var _local_standing: StandingRow


func _ready() -> void:
	%ResultPlayAgain.pressed.connect(play_again_requested.emit)
	%ResultSpectate.pressed.connect(spectate_requested.emit)
	_combat_report.toggled.connect(_refresh_details)
	_find_my_squad.pressed.connect(_scroll_to_my_squad)
	visibility_changed.connect(_sync_motion)
	_sync_motion()


func _sync_motion() -> void:
	# The menu island, logo and character only animate while the results are visible.
	process_mode = PROCESS_MODE_INHERIT if is_visible_in_tree() else PROCESS_MODE_DISABLED


func reset() -> void:
	hide()
	_metrics.hide()
	_kicked_bomb_stats.hide()
	_combat_report.reset()
	_clear_standings()


func set_result(
		heading: String, rank: int, cause: String, summary: String,
		local_members: Array, standings: Array[Dictionary],
		combat_stats: Dictionary, combat_report: Dictionary, character: String = "", outcome: String = "draw"
) -> void:
	_title.text = heading
	var title_style := "win" if outcome == "placement" and rank == 1 else outcome
	_title.theme_type_variation = OUTCOME_STYLES.get(title_style, &"DrawTitle")
	_portrait.character = character if UiArt.character_frames(character) != null else "knight"
	var show_rank := rank > 0 and outcome != "placement"
	_set_optional_text(_rank, "Squad rank #%d" % rank if show_rank else "")
	var teammate_names := StandingRow.member_names(local_members)
	_set_optional_text(_your_squad, "Your squad: %s" % teammate_names if not teammate_names.is_empty() else "")
	_set_optional_text(_summary, summary)
	_set_optional_text(_cause, cause)

	_metrics.visible = not combat_stats.is_empty()
	_kills_value.text = str(combat_stats.get("kills", 0))
	_damage_value.text = str(combat_stats.get("damage", 0))
	_kicked_bomb_stats.set_totals(combat_stats.get("kickedBombs", {}))
	_combat_report.set_rows(combat_report.get("dealt", []), combat_report.get("taken", []), not standings.is_empty())
	_set_standings(standings)
	_refresh_details()


func _set_optional_text(label: Label, value: String) -> void:
	label.text = value
	label.visible = not value.is_empty()


func _clear_standings() -> void:
	_local_standing = null
	for child: Node in _standings_list.get_children():
		_standings_list.remove_child(child)
		child.queue_free()
	_standings_scroll.scroll_vertical = 0


func _set_standings(standings: Array[Dictionary]) -> void:
	_clear_standings()
	for index in standings.size():
		var row := STANDING_ROW_SCENE.instantiate() as StandingRow
		_standings_list.add_child(row)
		row.set_entry(standings[index], index + 1)
		if row.is_local:
			_local_standing = row


func _refresh_details() -> void:
	var has_standings := _standings_list.get_child_count() > 0
	var report_open := _combat_report.is_expanded()
	_details.visible = has_standings or _combat_report.visible
	_standings_panel.visible = has_standings and not report_open
	_find_my_squad.visible = _local_standing != null and not report_open
	_details_heading.text = "Combat details" if report_open or not has_standings else "Squad standings"


func _scroll_to_my_squad() -> void:
	if _local_standing != null:
		_standings_scroll.ensure_control_visible(_local_standing)
