extends CanvasLayer
## The match HUD (#106): your hearts, your power-ups (#145), the match timer and the notice when the final stage starts.
## MatchView adds it from match.gd, calls start() with match_start and feeds it from each snapshot.
## It is a CanvasLayer, so it stays put on screen while the match camera moves.

const Hearts = preload("res://match/hud/hearts.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")

## The final stage notice shows for this many seconds after the final stage starts.
const FINAL_STAGE_NOTICE_TIME := 3.0
## The notice grows in from NOTICE_POP_SCALE over NOTICE_POP_TIME, and fades out over its last NOTICE_FADE_TIME.
const NOTICE_POP_SCALE := 1.4
const NOTICE_POP_TIME := 0.25
const NOTICE_FADE_TIME := 0.5
const TIMER_COLOR := Color("f4f1e8")
## The timer turns this colour once the final stage starts. The notice uses it too.
const FINAL_STAGE_COLOR := Color("ff6b57")
## Power-up icons (#145), one 96 px tile each in the order of map.gd's POWER_UP_TILES: bomb, blast, speed, kick, shield, heal,
## remote, pierce.
const POWER_UPS_TEX := preload("res://assets/power_ups/power_ups.png")
const POWER_UP_ICON_SIZE := 44

## match_start.matchDurationMs and match_start.finalStageAtMs, or -1 when match_start had none.
var _match_duration_ms := -1
var _final_stage_at_ms := -1
var _in_final_stage := false
var _notice_tween: Tween
var _controls_hint: PanelContainer
var _player_count: Label
var _power_ups: HBoxContainer

@onready var _hearts: Hearts = $Hearts
@onready var _timer: Label = $Timer
@onready var _final_stage: Label = $FinalStage


func _ready() -> void:
	_player_count = Label.new()
	_player_count.name = "PlayerCount"
	_player_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_player_count.add_theme_font_size_override("font_size", 30)
	_player_count.add_theme_color_override("font_color", TIMER_COLOR)
	_player_count.add_theme_color_override("font_outline_color", Color("1b1826"))
	_player_count.add_theme_constant_override("outline_size", 8)
	add_child(_player_count)
	_player_count.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_player_count.offset_left = -332
	_player_count.offset_right = -32
	_player_count.offset_top = 32
	_player_count.offset_bottom = 76
	_player_count.hide()

	# Under the hearts. Empty, and so hidden, until you pick up your first power-up.
	_power_ups = HBoxContainer.new()
	_power_ups.name = "PowerUps"
	_power_ups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_ups.add_theme_constant_override("separation", 14)
	add_child(_power_ups)
	_power_ups.position = Vector2(32, 84)
	_power_ups.hide()

	_controls_hint = PanelContainer.new()
	_controls_hint.name = "ControlsHint"
	_controls_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.055, 0.09, 0.12, 0.85)
	background.set_corner_radius_all(8)
	background.content_margin_left = 16
	background.content_margin_right = 16
	background.content_margin_top = 12
	background.content_margin_bottom = 12
	_controls_hint.add_theme_stylebox_override("panel", background)
	add_child(_controls_hint)
	_controls_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_controls_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_controls_hint.offset_left = 32
	_controls_hint.offset_top = -196
	_controls_hint.offset_right = 378
	_controls_hint.offset_bottom = -32

	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 10)
	_controls_hint.add_child(rows)
	for entry: Dictionary in [
		{"caps": PackedStringArray(["W", "A", "S", "D"]), "key_width": 36, "action": "Move"},
		{"caps": PackedStringArray(["Space"]), "key_width": 162, "action": "Place bomb"},
		{"caps": PackedStringArray(["Esc"]), "key_width": 68, "action": "Menu"},
	]:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 6)
		rows.add_child(row)
		var keys_box := HBoxContainer.new()
		keys_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		keys_box.custom_minimum_size = Vector2(162, 38)
		keys_box.add_theme_constant_override("separation", 6)
		row.add_child(keys_box)
		for cap: String in entry.caps:
			var keycap := _hint_label(cap)
			keycap.custom_minimum_size = Vector2(int(entry.key_width), 38)
			keycap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var style := StyleBoxFlat.new()
			style.bg_color = Color("2c4148")
			style.set_corner_radius_all(4)
			keycap.add_theme_stylebox_override("normal", style)
			keys_box.add_child(keycap)
		var caption := _hint_label("  " + str(entry.action))
		row.add_child(caption)


func _hint_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color", TIMER_COLOR)
	return label


func set_player_count(alive: int, total: int) -> void:
	_player_count.text = "Alive %d / %d" % [alive, total]
	_player_count.visible = total > 0


func set_controls_visible(active: bool) -> void:
	_controls_hint.visible = active


## Resets the HUD for a new match. Pass -1 for a time match_start does not give: without matchDurationMs the timer
## counts up from 0:00, and without finalStageAtMs no notice shows.
func start(match_duration_ms: int, final_stage_at_ms: int) -> void:
	_match_duration_ms = match_duration_ms
	_final_stage_at_ms = final_stage_at_ms
	_in_final_stage = false
	if _notice_tween != null:
		_notice_tween.kill()
	_final_stage.hide()
	_timer.add_theme_color_override("font_color", TIMER_COLOR)
	_timer.text = _format_time(0)
	_hearts.hearts = ProtocolV0.MAX_HEARTS
	set_power_ups({})
	_controls_hint.show()
	_player_count.hide()


## Your power-ups from the latest snapshot: {bombs, range, speed, kick, shield}, or {} for the ones you start with.
## Shows how many bombs you may have out, your blast range and speed, and whether you can kick bombs or have a shield.
func set_power_ups(power_ups: Dictionary) -> void:
	# Take the old icons out now, not at the end of the frame, so old and new never show together.
	for child in _power_ups.get_children():
		_power_ups.remove_child(child)
		child.queue_free()
	_power_ups.visible = not power_ups.is_empty()
	if power_ups.is_empty():
		return
	_add_power_up(0, "x%d" % int(power_ups.get("bombs", 1)))
	_add_power_up(1, "x%d" % int(power_ups.get("range", 1)))
	if int(power_ups.get("speed", 0)) > 0:
		_add_power_up(2, "+%d" % int(power_ups.speed))
	if power_ups.get("kick", false):
		_add_power_up(3, "")
	if power_ups.get("shield", false):
		_add_power_up(4, "")
	if power_ups.get("remote", false):
		_add_power_up(6, "E")
	if power_ups.get("pierce", false):
		_add_power_up(7, "")


func _add_power_up(kind: int, text: String) -> void:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 2)
	var icon := TextureRect.new()
	var atlas := AtlasTexture.new()
	var size := POWER_UPS_TEX.get_height()
	atlas.atlas = POWER_UPS_TEX
	atlas.region = Rect2(kind * size, 0, size, size)
	icon.texture = atlas
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(POWER_UP_ICON_SIZE, POWER_UP_ICON_SIZE)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	if not text.is_empty():
		var label := _hint_label(text)
		label.add_theme_color_override("font_outline_color", Color("1b1826"))
		label.add_theme_constant_override("outline_size", 6)
		row.add_child(label)
	_power_ups.add_child(row)


## Your hearts from the latest snapshot. Losing one makes it flash.
func set_hearts(hearts: int) -> void:
	_hearts.hearts = hearts


## The snapshot's elapsedMs: the timer shows the time left, or the time since the start when match_start gave no
## matchDurationMs. Returns true only when this update starts showing the final-stage notice.
func set_elapsed(elapsed_ms: int) -> bool:
	_timer.text = _format_time(elapsed_ms)
	if _final_stage_at_ms < 0 or _in_final_stage or elapsed_ms < _final_stage_at_ms:
		return false
	_in_final_stage = true
	_timer.add_theme_color_override("font_color", FINAL_STAGE_COLOR)
	# A client that comes in late, for example after a resume, shows only what is left of the notice.
	var notice_left := FINAL_STAGE_NOTICE_TIME - (elapsed_ms - _final_stage_at_ms) / 1000.0
	if notice_left <= 0.0:
		return false
	_show_final_stage_notice(notice_left)
	return true


func _format_time(elapsed_ms: int) -> String:
	var seconds: int
	if _match_duration_ms > 0:
		# Round the time left up, as the lobby countdown does, so 0:00 shows only when time is up.
		seconds = ceili(maxi(_match_duration_ms - elapsed_ms, 0) / 1000.0)
	else:
		seconds = floori(elapsed_ms / 1000.0)
	return "%d:%02d" % [floori(seconds / 60.0), seconds % 60]


func _show_final_stage_notice(duration: float) -> void:
	if _notice_tween != null:
		_notice_tween.kill()
	_final_stage.pivot_offset = _final_stage.size / 2.0
	_final_stage.scale = Vector2.ONE * NOTICE_POP_SCALE
	_final_stage.modulate.a = 1.0
	_final_stage.show()
	_notice_tween = create_tween()
	_notice_tween.tween_property(_final_stage, "scale", Vector2.ONE, minf(NOTICE_POP_TIME, duration)) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_notice_tween.tween_interval(maxf(duration - NOTICE_POP_TIME - NOTICE_FADE_TIME, 0.0))
	_notice_tween.tween_property(_final_stage, "modulate:a", 0.0, minf(NOTICE_FADE_TIME, duration))
	_notice_tween.tween_callback(_final_stage.hide)
