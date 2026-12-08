extends HBoxContainer
## Displays the personal totals in the live HUD.
## MatchView supplies the server's totals. This control only formats them.

const TEXT_COLOR := Color("f4f1e8")
const PANEL_BACKGROUND := Color("13252d")
const PANEL_BORDER := Color("36535c")
const KILLS_COLOR := Color("ffd47b")
const DAMAGE_COLOR := Color("a8dcf2")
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
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8 if _compact else 14)
	_kills_value = _add_counter("Kills", KILLS_COLOR)
	_damage_value = _add_counter("Damage" if _compact else "Damage (hearts)", DAMAGE_COLOR)
	hide()


## An empty dictionary means the server has not supplied stats. Zero totals still get a visible card.
func show_totals(stats: Dictionary, animate := true) -> void:
	visible = not stats.is_empty()
	if not visible or not animate:
		if _kills_bump != null:
			_kills_bump.kill()
		(_kills_value.get_parent().get_parent() as Control).scale = Vector2.ONE
	if not visible:
		_kills = -1
		return
	var went_up := _kills >= 0 and int(stats.kills) > _kills
	_kills = int(stats.kills)
	_kills_value.text = str(stats.kills)
	_damage_value.text = str(stats.damage)
	if went_up and _compact and animate:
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


func _add_counter(caption: String, accent: Color) -> Label:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Keep the HUD to one line. The results cards share the width of their parent.
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not _compact:
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var background := StyleBoxFlat.new()
	background.bg_color = PANEL_BACKGROUND
	background.border_color = PANEL_BORDER
	background.set_border_width_all(1)
	background.set_corner_radius_all(6 if _compact else 8)
	background.set_content_margin_all(10 if _compact else 14)
	if _compact:
		background.content_margin_top = 5
		background.content_margin_bottom = 5
	panel.add_theme_stylebox_override("panel", background)
	add_child(panel)

	var content: BoxContainer = HBoxContainer.new() if _compact else VBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 8 if _compact else 2)
	panel.add_child(content)

	var title := Label.new()
	title.text = caption
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", TEXT_COLOR)

	var value := Label.new()
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.add_theme_font_size_override("font_size", 24 if _compact else 38)
	value.add_theme_color_override("font_color", accent)
	if _compact:
		content.add_child(title)
		content.add_child(value)
	else:
		content.add_child(value)
		content.add_child(title)
	return value
