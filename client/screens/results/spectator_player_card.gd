extends PanelContainer
## The watched player's identity and loadout share a card with camera navigation.

signal previous_requested
signal next_requested

const StandingRow = preload("res://screens/results/result_standing_row.gd")

@export var dock_style: StyleBox
@export var full_heart: Texture2D
@export var empty_heart: Texture2D

@onready var previous_button: Button = %Previous
@onready var next_button: Button = %Next
@onready var _portrait: TextureRect = %Portrait
@onready var _player_name: Label = %PlayerName
@onready var _view_mode: Label = %ViewMode
@onready var _hearts: HBoxContainer = %Hearts
@onready var _kills: Label = %Kills
@onready var _damage: Label = %Damage
@onready var _items: HBoxContainer = %Items

var _character := ""
var _power_ups: Dictionary = {}


func _ready() -> void:
	previous_button.pressed.connect(previous_requested.emit)
	next_button.pressed.connect(next_requested.emit)


func set_navigation(can_return: bool, index: int, total: int) -> void:
	var mode := "Possessing" if can_return else "Watching"
	_view_mode.text = "%s  ·  %d / %d" % [mode, index + 1, total] if total > 0 else mode
	previous_button.visible = total > 1
	next_button.visible = total > 1


func set_player(display_name: String, character: String, name_color: Color, hp: int, power_ups: Dictionary, totals: Dictionary) -> void:
	_player_name.text = display_name
	_player_name.tooltip_text = display_name
	_player_name.modulate = name_color
	if character != _character:
		_character = character
		_portrait.texture = portrait_for(character)
	_hearts.tooltip_text = "%d / %d hearts" % [hp, _hearts.get_child_count()]
	for index in _hearts.get_child_count():
		_hearts.get_child(index).texture = full_heart if index < hp else empty_heart
	_kills.text = str(totals.get("kills", "—"))
	_damage.text = str(totals.get("damage", "—"))
	if _power_ups != power_ups:
		_power_ups = power_ups
		_update_items()


## Reuse the same fallback and idle frame in the card and the player list.
static func portrait_for(character: String) -> Texture2D:
	return StandingRow.portrait_for(character)


func _update_items() -> void:
	%BombCount.text = "×%d" % int(_power_ups.get("bombs", 1))
	%RangeCount.text = "×%d" % int(_power_ups.get("range", 1))
	var speed := int(_power_ups.get("speed", 0))
	%Speed.visible = speed > 0
	%SpeedCount.text = "+%d" % speed
	for name: String in ["Kick", "Shield", "Remote", "Pierce"]:
		_items.get_node(name).visible = _power_ups.get(name.to_lower(), false)
