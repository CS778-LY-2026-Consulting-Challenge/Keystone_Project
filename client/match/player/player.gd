extends Node2D

const LOCAL_NAME_COLOR := Color("a5f5cf")
const REMOTE_NAME_COLOR := Color(0.91, 0.95, 1, 1)
## Frame order in the player sprite sheets. Keep this order when replacing them.
const FACING_FRAMES := {
	"down": 0,
	"left": 1,
	"right": 2,
	"up": 3,
}

## Unknown facings already warned about, so a bad value logs once instead of on every snapshot.
static var _warned_facings: Dictionary[String, bool] = {}

@export var local_texture: Texture2D
@export var remote_texture: Texture2D

@onready var _body: Sprite2D = $Body
@onready var _name_label: Label = $NameLabel


func configure(display_name: String, is_local: bool) -> void:
	_body.texture = local_texture if is_local else remote_texture
	_name_label.text = display_name
	z_index = 1 if is_local else 0
	_name_label.add_theme_color_override("font_color", LOCAL_NAME_COLOR if is_local else REMOTE_NAME_COLOR)


func set_facing(facing: String) -> void:
	if not FACING_FRAMES.has(facing):
		if not _warned_facings.has(facing):
			_warned_facings[facing] = true
			push_warning("Player.set_facing() ignored unknown facing '%s'." % facing)
		return

	_body.frame = FACING_FRAMES[facing]
