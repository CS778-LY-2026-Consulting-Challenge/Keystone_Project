extends Button
## One line of the lobby layout's menu: a big title with a caption under it. The chosen line, by mouse
## or keys, slides right behind a yellow arrow. A line that is not ready yet shows a SOON badge.

const StartArt = preload("res://screens/start/start_art.gd")

const TITLE_SIZE := 46
const CAPTION_SIZE := 22
const INDENT := 64.0
const SLIDE := 18.0
const ARROW_ROWS: Array[String] = ["y...", "yy..", "yyy.", "yyyy", "yyy.", "yy..", "y..."]

var caption := ""
var badge := ""

var _chosen := 0.0
var _style := StyleBoxEmpty.new()
var _tween: Tween


func _init(title: String, caption_text: String, badge_text := "") -> void:
	text = title
	caption = caption_text
	badge = badge_text
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	_style.content_margin_left = INDENT
	_style.content_margin_top = 4
	_style.content_margin_bottom = 36
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, _style)
	add_theme_font_override("font", StartArt.font(0.9, 1))
	add_theme_font_size_override("font_size", TITLE_SIZE)
	add_theme_constant_override("outline_size", 10)
	add_theme_color_override("font_outline_color", StartArt.INK)
	add_theme_color_override("font_color", StartArt.TEXT)
	for state in ["font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		add_theme_color_override(state, StartArt.YELLOW)
	add_theme_color_override("font_disabled_color", StartArt.DISABLED_TEXT)


func _ready() -> void:
	focus_entered.connect(_set_chosen.bind(true))
	focus_exited.connect(_set_chosen.bind(false))
	mouse_entered.connect(func() -> void:
		if not disabled:
			grab_focus())


func set_disabled_with_focus(value: bool) -> void:
	disabled = value
	focus_mode = FOCUS_NONE if value else FOCUS_ALL
	if value and has_focus():
		release_focus()


func _set_chosen(chosen: bool) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_apply_chosen, _chosen, 1.0 if chosen else 0.0, 0.22)


func _apply_chosen(value: float) -> void:
	_chosen = value
	_style.content_margin_left = INDENT + SLIDE * value
	queue_redraw()


func _draw() -> void:
	var font := StartArt.font(0.4)
	var title_font := get_theme_font("font")
	var title_width := title_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE).x
	var title_middle := 4.0 + (size.y - 40.0) / 2.0
	var left := _style.content_margin_left
	if _chosen > 0.01:
		var pixel := 5.0
		var arrow_at := Vector2(left - 46.0 + 10.0 * _chosen - 10.0, title_middle - ARROW_ROWS.size() * pixel / 2.0)
		var color := Color(StartArt.YELLOW, clampf(_chosen, 0.0, 1.0))
		StartArt.draw_bitmap(self, ARROW_ROWS, {"y": color}, arrow_at.round(), pixel, Color(StartArt.INK, color.a))
	var caption_color := StartArt.DISABLED_TEXT if disabled else StartArt.MUTED.lerp(StartArt.TEXT, clampf(_chosen, 0.0, 1.0))
	draw_string_outline(font, Vector2(left + 2.0, size.y - 10.0), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE, 6, StartArt.INK)
	draw_string(font, Vector2(left + 2.0, size.y - 10.0), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE, caption_color)
	if not badge.is_empty():
		var badge_font := StartArt.font(0.9, 2)
		var badge_size := badge_font.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 18)
		var rect := Rect2(Vector2(left + title_width + 18.0, title_middle - 16.0), Vector2(badge_size.x + 20.0, 32.0))
		var style := StartArt.box(StartArt.ORANGE, Color("9c3a1d"), 4, 3, 4)
		draw_style_box(style, rect)
		draw_string(badge_font, Vector2(rect.position.x + 10.0, rect.position.y + 21.0), badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, StartArt.INK)
