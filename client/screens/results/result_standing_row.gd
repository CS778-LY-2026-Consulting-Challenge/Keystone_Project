extends PanelContainer
## A ranked squad and its members, with the names and portraits in the same order.

const PlayerView = preload("res://match/player/player.gd")
const DEFAULT_FRAMES: SpriteFrames = preload("res://match/player/others_frames.tres")
const MEMBER_PORTRAIT = preload("res://screens/results/result_member_portrait.tscn")

@onready var _place: Label = %Place
@onready var _squad_name: Label = %SquadName
@onready var _member_names: Label = %Members
@onready var _portraits: HBoxContainer = %RosterPortraits
@onready var _winner: Label = %Winner

var is_local := false


func set_entry(entry: Dictionary, list_position: int) -> void:
	is_local = bool(entry.get("is_local", false))
	var is_winner := bool(entry.get("is_winner", false))
	_place.text = "#%d" % int(entry.get("display_place", entry.get("rank", list_position)))
	_squad_name.text = "Your squad" if is_local else "Squad %d" % list_position
	_winner.visible = is_winner
	if is_local:
		theme_type_variation = &"LocalStandingRow"
	elif is_winner:
		theme_type_variation = &"WinnerStandingRow"

	var members: Array = entry.get("members", [])
	_member_names.text = member_names(members)
	_member_names.visible = not members.is_empty()
	for member: Dictionary in members:
		var slot := MEMBER_PORTRAIT.instantiate() as PanelContainer
		var avatar := slot.get_node("Portrait") as TextureRect
		avatar.texture = portrait_for(member.character)
		slot.tooltip_text = member.display_name
		if member.is_self:
			slot.theme_type_variation = &"OwnMemberPortrait"
		_portraits.add_child(slot)


static func member_names(members: Array) -> String:
	var names := PackedStringArray()
	for member: Dictionary in members:
		names.append(member.display_name)
	return ", ".join(names)


## Older rosters may omit the character. Show the same fallback as the arena.
static func portrait_for(character: String) -> Texture2D:
	var frames := PlayerView.frames_for(character) if not character.is_empty() else null
	return (frames if frames != null else DEFAULT_FRAMES).get_frame_texture(&"idle_down", 0)
