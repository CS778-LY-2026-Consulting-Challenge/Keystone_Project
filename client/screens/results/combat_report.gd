extends VBoxContainer
## Personal results grouped by the players on either side of your hits.

signal toggled

const StandingRow = preload("res://screens/results/result_standing_row.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")
const PLAYER_COLUMN := 0
const DAMAGE_COLUMN := 1
const KNOCKOUT_COLUMN := 2

@onready var _toggle: Button = %Toggle
@onready var _directions: HBoxContainer = %Directions
@onready var _dealt_button: Button = %DamageDealt
@onready var _taken_button: Button = %DamageTaken
@onready var _table: Tree = %Players

var _can_return_to_standings := false
var _dealt: Array = []
var _taken: Array = []


func _ready() -> void:
	_table.set_column_title(PLAYER_COLUMN, "Player")
	for column in [DAMAGE_COLUMN, KNOCKOUT_COLUMN]:
		_table.set_column_title_alignment(column, HORIZONTAL_ALIGNMENT_CENTER)
		_table.set_column_expand(column, false)
	_table.set_column_custom_minimum_width(DAMAGE_COLUMN, 142)
	_table.set_column_custom_minimum_width(KNOCKOUT_COLUMN, 174)
	_toggle.toggled.connect(_on_toggled)
	_dealt_button.pressed.connect(_select_direction.bind(false))
	_taken_button.pressed.connect(_select_direction.bind(true))


func reset() -> void:
	_dealt = []
	_taken = []
	_table.clear()
	_toggle.set_pressed_no_signal(false)
	_show_table(false)
	hide()


func set_rows(dealt: Array, taken: Array, has_standings: bool) -> void:
	reset()
	_can_return_to_standings = has_standings
	_dealt = dealt
	_taken = taken
	if _dealt.is_empty() and _taken.is_empty():
		return
	_dealt_button.visible = not _dealt.is_empty()
	_taken_button.visible = not _taken.is_empty()
	_select_direction(_dealt.is_empty())
	show()


func _select_direction(taken: bool) -> void:
	var rows := _taken if taken else _dealt
	if rows.is_empty():
		return
	_dealt_button.set_pressed_no_signal(not taken)
	_taken_button.set_pressed_no_signal(taken)
	_table.set_column_title(DAMAGE_COLUMN, "Hearts lost" if taken else "Hearts removed")
	_table.set_column_title(KNOCKOUT_COLUMN, "Knocked you out" if taken else "Knocked out")
	var final_blow := "This player took your last heart." if taken else "You took this player's last heart."
	_render_rows(rows, final_blow)


func _render_rows(rows: Array, final_blow: String) -> void:
	_table.clear()
	var sorted := rows.duplicate()
	sorted.sort_custom(_comes_before)
	var root := _table.create_item()
	for row: Dictionary in sorted:
		var item := _table.create_item(root)
		item.set_metadata(PLAYER_COLUMN, row.player_id)
		item.set_text(PLAYER_COLUMN, row.display_name)
		item.set_tooltip_text(PLAYER_COLUMN, row.display_name)
		item.set_icon(PLAYER_COLUMN, StandingRow.portrait_for(row.character))
		item.set_icon_max_width(PLAYER_COLUMN, 30)
		item.set_text(DAMAGE_COLUMN, str(row.damage))
		item.set_custom_color(DAMAGE_COLUMN, UiArt.palette.peach)
		item.set_text(KNOCKOUT_COLUMN, "Yes" if row.killed else "—")
		item.set_tooltip_text(KNOCKOUT_COLUMN, final_blow if row.killed else "")
		if row.killed:
			item.set_custom_color(KNOCKOUT_COLUMN, UiArt.palette.gold)
		for column in range(_table.columns):
			item.set_selectable(column, false)
			if column != PLAYER_COLUMN:
				item.set_text_alignment(column, HORIZONTAL_ALIGNMENT_CENTER)
	_table.scroll_to_item(root.get_first_child())


func is_expanded() -> bool:
	return _table.visible


func _on_toggled(expanded: bool) -> void:
	_show_table(expanded)
	toggled.emit()


func _show_table(expanded: bool) -> void:
	_table.visible = expanded
	_directions.visible = expanded
	if expanded:
		_toggle.text = "Back to squad standings" if _can_return_to_standings else "Hide combat details"
	else:
		_toggle.text = "Show combat details"


static func _comes_before(left: Dictionary, right: Dictionary) -> bool:
	if left.damage != right.damage:
		return left.damage > right.damage
	if left.killed != right.killed:
		return left.killed
	var name_order := str(left.display_name).nocasecmp_to(str(right.display_name))
	return name_order < 0 if name_order != 0 else left.player_id < right.player_id
