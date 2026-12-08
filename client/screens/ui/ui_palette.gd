@tool
extends Resource
## The colours of the menu screens, by name. ui_palette.tres holds the one palette they all use: the
## theme's text and boxes (ui_theme.tres) and everything drawn in code take their colours from it, so a
## colour changed here changes on every screen at once, in the editor too. Pictures, such as the logo, the
## island and the characters, keep their own colours.

@export_group("Base")
## Outlines, text outlines and the darkest shade.
@export var ink := Color("1b1826"):
	set(value):
		ink = value
		emit_changed()
@export var text := Color("f6f2e6"):
	set(value):
		text = value
		emit_changed()
## Captions and hints.
@export var muted := Color("bab4cf"):
	set(value):
		muted = value
		emit_changed()
## Text on something that is locked or empty.
@export var faded := Color("7a7494"):
	set(value):
		faded = value
		emit_changed()

@export_group("Accents")
## Primary buttons, the chosen line, your own things.
@export var yellow := Color("ffd84a"):
	set(value):
		yellow = value
		emit_changed()
@export var yellow_light := Color("fff0a3"):
	set(value):
		yellow_light = value
		emit_changed()
## The side under a yellow face.
@export var yellow_dark := Color("c9781e"):
	set(value):
		yellow_dark = value
		emit_changed()
## Badges such as SOON.
@export var orange := Color("e46d3a"):
	set(value):
		orange = value
		emit_changed()
@export var orange_dark := Color("9c3a1d"):
	set(value):
		orange_dark = value
		emit_changed()
## Errors on a card, and buttons that cannot be undone, such as Leave match.
@export var red := Color("f0426b"):
	set(value):
		red = value
		emit_changed()
## The side under a red face.
@export var red_dark := Color("a3203f"):
	set(value):
		red_dark = value
		emit_changed()
## Errors on a dark strip, where red is hard to read.
@export var pink := Color("ffb3c4"):
	set(value):
		pink = value
		emit_changed()
## Ready, free and other good news.
@export var green := Color("7ee0a1"):
	set(value):
		green = value
		emit_changed()

@export_group("Panels")
## Cards, windows and dark buttons.
@export var panel := Color("2b2644"):
	set(value):
		panel = value
		emit_changed()
## A dark button under the mouse.
@export var panel_light := Color("3a3459"):
	set(value):
		panel_light = value
		emit_changed()
## The side under a panel.
@export var panel_dark := Color("17142a"):
	set(value):
		panel_dark = value
		emit_changed()
## A page sunk into a card.
@export var inset := Color("1d1930"):
	set(value):
		inset = value
		emit_changed()
## Empty slots, and the side of a locked button.
@export var hole := Color("15121f"):
	set(value):
		hole = value
		emit_changed()
## The face of a locked button.
@export var locked := Color("29253b"):
	set(value):
		locked = value
		emit_changed()


@export_group("Guide")
## The face of a key cap in How to Play.
@export var key := Color("f4e9c8"):
	set(value):
		key = value
		emit_changed()
@export var key_dark := Color("9d8568"):
	set(value):
		key_dark = value
		emit_changed()
## Accents for the How to Play tips: winning, bombs, the island and knockouts.
@export var gold := Color("ffd276"):
	set(value):
		gold = value
		emit_changed()
@export var peach := Color("ffad87"):
	set(value):
		peach = value
		emit_changed()
@export var mint := Color("abe8ca"):
	set(value):
		mint = value
		emit_changed()
@export var lavender := Color("d6c4ff"):
	set(value):
		lavender = value
		emit_changed()


## The names of the colours, in the order the Inspector shows them.
func names() -> PackedStringArray:
	var found := PackedStringArray()
	for property in get_property_list():
		if property.type == TYPE_COLOR and property.usage & PROPERTY_USAGE_STORAGE:
			found.append(property.name)
	return found


## A colour by name, optionally see-through, such as pick("yellow", 0.35). An unknown name shows magenta,
## so it stands out.
func pick(color_name: String, alpha := 1.0) -> Color:
	var value: Variant = get(color_name)
	if not value is Color:
		push_error("The palette has no colour called \"%s\"." % color_name)
		return Color.MAGENTA
	return Color(value as Color, (value as Color).a * alpha)
