extends CanvasLayer
## Shown below the match timer when the connection stalls (#114) or the view is catching up (#148). main.gd adds it
## from reconnecting_notice.tscn, which lays it out in the shared menu style, and updates it from Connection's
## signals. The Wi-Fi sign (wifi_sign.gd) lights up one arc at a time. It sits above the match HUD (layer 10).

const WifiSign = preload("res://main/wifi_sign.gd")

const TEXT := "Connection lost. Reconnecting…"
const RESYNC_TEXT := "Resyncing"
const ARC_COUNT := WifiSign.ARC_COUNT
## The dot is always lit. One more arc lights up every STEP_TIME seconds, then the arcs go dark and it starts again.
const STEP_TIME := 0.3

var _time := 0.0

@onready var _sign: WifiSign = %Sign
@onready var _label: Label = %Label


func _ready() -> void:
	# The scene shows the notice, so the editor shows it. In the game it waits for a stall.
	visible = false
	_sign.lit = 0
	visibility_changed.connect(_on_visibility_changed)
	set_process(false)


func show_status(stalled: bool, resyncing: bool) -> void:
	_label.text = TEXT if stalled else RESYNC_TEXT
	visible = stalled or resyncing


## How many arcs are lit now, from 0 to ARC_COUNT.
func lit_arcs() -> int:
	return int(_time / STEP_TIME) % (ARC_COUNT + 1)


func _on_visibility_changed() -> void:
	# Each time it shows, it starts again from the dot alone.
	_time = 0.0
	set_process(visible)
	_sign.lit = lit_arcs()


func _process(delta: float) -> void:
	_time += delta
	_sign.lit = lit_arcs()
