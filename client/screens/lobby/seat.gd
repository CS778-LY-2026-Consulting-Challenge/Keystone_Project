extends VBoxContainer
## One seat on a squad card: the player's character standing on a ring, their name under it, and HOST, YOU
## and whether they are ready under that. An open seat shows an empty spot. Laid out in seat.tscn.

const Avatar = preload("res://screens/lobby/avatar.gd")
const PixelIcon = preload("res://screens/ui/pixel_icon.gd")

@onready var avatar: Avatar = $Avatar
@onready var name_label: Label = $Name
@onready var host: Label = $Badges/Host
@onready var you: Label = $Badges/You
@onready var ready_icon: PixelIcon = $Badges/Ready


## Shows `member` from lobby_state on this seat.
func show_member(member: Dictionary, host_id: int, local_id: int) -> void:
	var player_id := int(member.get("playerId", 0))
	var is_you := player_id == local_id
	var is_ready: bool = member.get("ready") == true
	avatar.open = false
	var character: Variant = member.get("character")
	avatar.character = character if character is String else ""
	avatar.ring = "yellow" if is_you else "panel_light"
	name_label.text = str(member.get("displayName", ""))
	name_label.tooltip_text = name_label.text
	name_label.theme_type_variation = &"SeatNameYou" if is_you else &"SeatName"
	host.visible = host_id > 0 and player_id == host_id
	you.visible = is_you
	ready_icon.show()
	ready_icon.icon_name = "check" if is_ready else "dots"
	ready_icon.tint = "green" if is_ready else "faded"
	ready_icon.tooltip_text = "Ready" if is_ready else "Still loading"


func show_open() -> void:
	avatar.open = true
	name_label.text = "Open seat"
	name_label.tooltip_text = ""
	name_label.theme_type_variation = &"SeatNameOpen"
	host.hide()
	you.hide()
	ready_icon.hide()
