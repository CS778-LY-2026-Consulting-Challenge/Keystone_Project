@tool
extends Control
## The Wi-Fi sign of the reconnecting notice (#114): pixel art drawn in code like the HUD hearts, so it needs no
## image file. The dot is always lit, and `lit` arcs from the inside out. Its colours come from the menu palette.

const ArtStyle = preload("res://match/art_style.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")

## The sign in art pixels: 0 is the dot, 1 to 3 are the arcs from the inside out. draw_bitmap() adds the outline.
const ROWS: Array[String] = [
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
const PIXEL_SIZE := float(ArtStyle.CAMERA_ZOOM)

## How many arcs are lit, from 0 to ARC_COUNT.
@export_range(0, ARC_COUNT) var lit := ARC_COUNT:
	set(value):
		if lit != value:
			lit = value
			queue_redraw()


func _ready() -> void:
	UiArt.follow_palette(self)
	custom_minimum_size = Vector2(ROWS[0].length() + 2, ROWS.size() + 2) * PIXEL_SIZE


func _draw() -> void:
	var colors := {"0": UiArt.palette.text}
	for arc in range(1, ARC_COUNT + 1):
		colors[str(arc)] = UiArt.palette.text if arc <= lit else UiArt.palette.faded
	UiArt.draw_bitmap(self, ROWS, colors, Vector2.ONE * PIXEL_SIZE, PIXEL_SIZE, UiArt.palette.ink)
