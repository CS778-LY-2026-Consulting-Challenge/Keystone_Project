extends CanvasLayer
## Shown below the match timer when the connection stalls (#114) or the view is catching up (#148).
## main.gd updates it from Connection's signals. The Wi-Fi sign lights up one arc at a time.
## The sign is pixel art drawn in code, like the HUD hearts, so it needs no image file.

const ArtStyle = preload("res://match/art_style.gd")
const HudView = preload("res://match/hud/hud.gd")

const TEXT := "Connection lost. Reconnecting…"
const RESYNC_TEXT := "Resyncing"
## Above the match HUD (layer 10).
const LAYER := 20
## The Wi-Fi sign in art pixels: 0 is the dot, 1 to 3 are the arcs from the inside out. A 1 px outline is added.
const ICON_ROWS: Array[String] = [
	"...3333333...",
	".333.....333.",
	"33.........33",
	"....22222....",
	"..22.....22..",
	"..2.......2..",
	".....111.....",
	"....1...1....",
	".............",
	"......0......",
	"......0......",
]
const ARC_COUNT := 3
## Screen pixels per art pixel: the map's zoom, as for the hearts (#117).
const PIXEL_SIZE := ArtStyle.CAMERA_ZOOM
## The dot is always lit. One more arc lights up every STEP_TIME seconds, then the arcs go dark and it starts again.
const STEP_TIME := 0.3
const LIT_COLOR := HudView.TIMER_COLOR
## Arcs that are not lit yet. Lighter than the empty hearts, so the whole sign shows on the dark panel.
const DARK_COLOR := Color("6a6480")
## The same text style as the HUD timer.
const FONT_SIZE := 48
const OUTLINE_SIZE := 12
## Screen pixels from the top of the screen to the notice: just below the HUD timer, which ends at 84.
const TOP := 104
## Screen pixels between the sign and the text.
const GAP := 16
## The panel behind the sign and the text, and the space inside it, in screen pixels.
const PANEL_COLOR := Color(ArtStyle.MARKER_OUTLINE_COLOR, 0.7)
const PANEL_PADDING := Vector2(24, 8)

const _ORTHOGONAL: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

var _icon: Control
var _label: Label
var _time := 0.0


func _init() -> void:
	name = "Reconnecting"
	layer = LAYER
	visible = false

	var top := MarginContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.add_theme_constant_override("margin_top", TOP)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.set_content_margin(SIDE_LEFT, PANEL_PADDING.x)
	style.set_content_margin(SIDE_RIGHT, PANEL_PADDING.x)
	style.set_content_margin(SIDE_TOP, PANEL_PADDING.y)
	style.set_content_margin(SIDE_BOTTOM, PANEL_PADDING.y)
	panel.add_theme_stylebox_override("panel", style)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GAP)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)

	_icon = Control.new()
	_icon.custom_minimum_size = Vector2(ICON_ROWS[0].length() + 2, ICON_ROWS.size() + 2) * PIXEL_SIZE
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon.draw.connect(_draw_icon)
	row.add_child(_icon)

	_label = Label.new()
	_label.text = TEXT
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.add_theme_constant_override("outline_size", OUTLINE_SIZE)
	_label.add_theme_color_override("font_color", LIT_COLOR)
	_label.add_theme_color_override("font_outline_color", ArtStyle.MARKER_OUTLINE_COLOR)
	row.add_child(_label)

	visibility_changed.connect(_on_visibility_changed)
	set_process(false)


func show_status(stalled: bool, resyncing: bool) -> void:
	_label.text = RESYNC_TEXT if resyncing else TEXT
	visible = stalled or resyncing


## How many arcs are lit now, from 0 to ARC_COUNT.
func lit_arcs() -> int:
	return int(_time / STEP_TIME) % (ARC_COUNT + 1)


func _on_visibility_changed() -> void:
	# Each time it shows, it starts again from the dot alone.
	_time = 0.0
	set_process(visible)
	_icon.queue_redraw()


func _process(delta: float) -> void:
	var before := lit_arcs()
	_time += delta
	if lit_arcs() != before:
		_icon.queue_redraw()


## Draws the outline first, one art pixel out from every pixel of the sign on each side, then the sign over it.
func _draw_icon() -> void:
	var pixel := Vector2.ONE * PIXEL_SIZE
	for y in range(ICON_ROWS.size()):
		for x in range(ICON_ROWS[y].length()):
			if ICON_ROWS[y][x] == ".":
				continue
			for offset: Vector2i in _ORTHOGONAL:
				var cell := Vector2(x + 1 + offset.x, y + 1 + offset.y)
				_icon.draw_rect(Rect2(cell * PIXEL_SIZE, pixel), ArtStyle.MARKER_OUTLINE_COLOR)
	var lit := lit_arcs()
	for y in range(ICON_ROWS.size()):
		for x in range(ICON_ROWS[y].length()):
			var level := ICON_ROWS[y][x]
			if level == ".":
				continue
			var color := LIT_COLOR if int(level) <= lit else DARK_COLOR
			_icon.draw_rect(Rect2(Vector2(x + 1, y + 1) * PIXEL_SIZE, pixel), color)
