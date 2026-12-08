@tool
extends Button
## One line of the start screen's menu: a big title with a caption under it. The chosen line, by mouse
## or keys, slides right behind a yellow arrow. A line that is not ready yet shows a badge such as SOON.
## Its fonts, colours and indent come from the MenuItem type in ui_theme.tres.

const UiArt = preload("res://screens/ui/ui_art.gd")

const CAPTION_SIZE := 22
const SLIDE := 18.0
const ARROW_ROWS: Array[String] = ["y...", "yy..", "yyy.", "yyyy", "yyy.", "yy..", "y..."]

@export var caption := "":
	set(value):
		caption = value
		queue_redraw()
@export var badge := "":
	set(value):
		badge = value
		queue_redraw()

var _chosen := 0.0
## While the game runs, this line's own copy of the theme's style, so it can slide on its own.
var _style: StyleBox
var _indent := 0.0
var _tween: Tween


func _ready() -> void:
	UiArt.follow_palette(self)
	if Engine.is_editor_hint():
		return
	_style = get_theme_stylebox("normal").duplicate()
	_indent = _style.content_margin_left
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, _style)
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
	_style.content_margin_left = _indent + SLIDE * value
	queue_redraw()


func _draw() -> void:
	var font := UiArt.font(0.4)
	var title_size := get_theme_font_size("font_size")
	var title_width := get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	var title_middle := 4.0 + (size.y - 40.0) / 2.0
	var left := get_theme_stylebox("normal").content_margin_left
	if _chosen > 0.01:
		var pixel := 5.0
		var arrow_at := Vector2(left - 46.0 + 10.0 * _chosen - 10.0, title_middle - ARROW_ROWS.size() * pixel / 2.0)
		var color := Color(UiArt.palette.yellow, clampf(_chosen, 0.0, 1.0))
		UiArt.draw_bitmap(self, ARROW_ROWS, {"y": color}, arrow_at.round(), pixel, Color(UiArt.palette.ink, color.a))
	var caption_color := UiArt.palette.faded if disabled else UiArt.palette.muted.lerp(UiArt.palette.text, clampf(_chosen, 0.0, 1.0))
	draw_string_outline(font, Vector2(left + 2.0, size.y - 10.0), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE, 6, UiArt.palette.ink)
	draw_string(font, Vector2(left + 2.0, size.y - 10.0), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE, caption_color)
	if not badge.is_empty():
		var badge_font := UiArt.font(0.9, 2)
		var badge_size := badge_font.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 18)
		var rect := Rect2(Vector2(left + title_width + 18.0, title_middle - 16.0), Vector2(badge_size.x + 20.0, 32.0))
		var style := UiArt.box("orange", "orange_dark", 4, 3, 4)
		draw_style_box(style, rect)
		draw_string(badge_font, Vector2(rect.position.x + 10.0, rect.position.y + 21.0), badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, UiArt.palette.ink)
