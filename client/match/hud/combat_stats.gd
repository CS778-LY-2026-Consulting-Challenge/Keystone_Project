extends HBoxContainer
## Displays the same personal totals in the live HUD and the results card.
## MatchView supplies the server's totals. This control only formats them. It looks like the menu screens: the
## badges are the KillsChip and DamageChip types of ui_theme.tres, which it carries, so it keeps that look on a
## screen with another theme.

const UI_THEME := preload("res://screens/ui/ui_theme.tres")
## The results card shows the totals bigger than the HUD.
const CARD_VALUE_SIZE := 38
## In the HUD, the kills badge bumps from KILLS_BUMP_SCALE when the count goes up (#238).
const KILLS_BUMP_SCALE := 1.4
const KILLS_BUMP_TIME := 0.3

var _compact: bool
var _kills_value: Label
var _damage_value: Label
## The kills shown, or -1 before the first totals, so the first totals and a resume don't bump.
var _kills := -1
var _kills_bump: Tween


func _init(compact: bool) -> void:
	_compact = compact


func _ready() -> void:
	name = "CombatStats"
	theme = UI_THEME
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8 if _compact else 14)
	_kills_value = _add_counter("KILLS", &"KillsChip", &"HudKills")
	_damage_value = _add_counter("DAMAGE" if _compact else "DAMAGE (HEARTS)", &"DamageChip", &"HudDamage")
	hide()


## An empty dictionary means the server has not supplied stats. Zero totals still get a visible card.
func show_totals(stats: Dictionary) -> void:
	visible = not stats.is_empty()
	if not visible:
		_kills = -1
		if _kills_bump != null:
			_kills_bump.kill()
		(_kills_value.get_parent().get_parent() as Control).scale = Vector2.ONE
		return
	var went_up := _kills >= 0 and int(stats.kills) > _kills
	_kills = int(stats.kills)
	_kills_value.text = str(stats.kills)
	_damage_value.text = str(stats.damage)
	if went_up and _compact:
		_bump_kills()


func _bump_kills() -> void:
	var badge := _kills_value.get_parent().get_parent() as Control
	if _kills_bump != null:
		_kills_bump.kill()
	badge.pivot_offset = badge.size / 2.0
	badge.scale = Vector2.ONE * KILLS_BUMP_SCALE
	_kills_bump = badge.create_tween()
	_kills_bump.tween_property(badge, "scale", Vector2.ONE, KILLS_BUMP_TIME).set_trans(Tween.TRANS_BACK) \
			.set_ease(Tween.EASE_OUT)


func _add_counter(caption: String, chip_type: StringName, value_type: StringName) -> Label:
	var panel := PanelContainer.new()
	panel.theme_type_variation = chip_type
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Keep the HUD to one line. The results cards share the width of their parent.
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not _compact:
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(panel)

	var content: BoxContainer = HBoxContainer.new() if _compact else VBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 10 if _compact else 2)
	panel.add_child(content)

	var title := Label.new()
	title.text = caption
	title.theme_type_variation = &"FieldLabel"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	var value := Label.new()
	value.theme_type_variation = value_type
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if _compact:
		content.add_child(title)
		content.add_child(value)
	else:
		value.add_theme_font_size_override("font_size", CARD_VALUE_SIZE)
		content.add_child(value)
		content.add_child(title)
	return value
