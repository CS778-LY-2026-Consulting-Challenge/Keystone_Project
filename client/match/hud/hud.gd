extends CanvasLayer
## The match HUD (#106): your hearts, your power-ups (#145), the match timer and the notice when the final stage starts.
## MatchView adds it from match.gd, calls start() with match_start and feeds it from each snapshot.
## It is a CanvasLayer, so it stays put on screen while the match camera moves.

const Hearts = preload("res://match/hud/hearts.gd")
const CombatStatsView = preload("res://match/hud/combat_stats.gd")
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
## Notices for your bomb hits (#238) sit in the top-right corner under the match counters and the volume control
## (audio_controls.gd, which ends at 152), right-aligned, so they keep clear of the timer, the area name, the collapse
## warning and the final stage notice in the middle. A long name is cut short with "…" to stay in FEEDBACK_WIDTH.
## Newest at the bottom, at most FEEDBACK_MAX at a time. Each stays FEEDBACK_TIME seconds and fades out over the last
## FEEDBACK_FADE_TIME.
const FEEDBACK_RIGHT := 32.0
const FEEDBACK_WIDTH := 400.0
const FEEDBACK_TOP := 168.0
const FEEDBACK_MAX := 3
const FEEDBACK_TIME := 2.5
const FEEDBACK_FADE_TIME := 0.5
## The banner for a knockout (#238): a big title and the names, between the final stage notice (which ends at 332)
## and your player in the middle of the screen, so it also clears the knockout dock at the bottom. Knockouts less
## than STREAK_WINDOW_MSEC apart make a streak, and the title names it. Knockouts while the banner is up add their
## names, up to BANNER_NAMES_MAX and then "+N", cut short with "…" past the banner's width.
const BANNER_TOP_SHARE := 0.31
const BANNER_WIDTH := 1200.0
const BANNER_NAMES_MAX := 3
const BANNER_POP_SCALE := 1.9
const BANNER_POP_TIME := 0.22
const BANNER_TIME := 1.6
const BANNER_FADE_TIME := 0.35
const STREAK_WINDOW_MSEC := 4000
const STREAK_TITLES: Array[String] = ["KNOCKOUT!", "DOUBLE KNOCKOUT!", "TRIPLE KNOCKOUT!", "QUAD KNOCKOUT!"]
const FEEDBACK_HIT_COLOR := Color("f4f1e8")
const FEEDBACK_KNOCKOUT_COLOR := Color("ffd166")
## Power-up icons (#145, #318), one 96 px tile each in the order of map.gd's POWER_UP_TILES: bomb, blast, speed, kick, shield, heal,
## remote, pierce, bomb pass.
const POWER_UPS_TEX := preload("res://assets/power_ups/power_ups.png")
const POWER_UP_ICON_SIZE := 44
## The controls hint in the bottom-left corner: its distance from the screen edges, and its size with the three rows
## it starts with.
const CONTROLS_HINT_LEFT := 32.0
const CONTROLS_HINT_BOTTOM := 32.0
const CONTROLS_HINT_SIZE := Vector2(346, 164)
## Icon tiles in POWER_UPS_TEX.
const KICK_ICON := 3
const REMOTE_ICON := 6
const PIERCE_ICON := 7
const BOMB_PASS_ICON := 8
## What each power-up icon in the HUD does, shown when you hover it (#246, #318).
const POWER_UP_TOOLTIPS := {
	"bombs": "Bombs: how many you can have out at once",
	"range": "Range: how far your blasts reach",
	"speed": "Speed: you move faster",
	"kick": "Kick: walk into a bomb to send it sliding",
	"shield": "Shield: the next hit costs no heart",
	"remote": "Remote: press E to set off all your bombs",
	"pierce": "Pierce: your blasts go through crates",
	"bombPass": "Bomb Pass: walk right through bombs",
}
## Shown on the Kick icon while Bomb Pass is also held, since Bomb Pass takes precedence (#318).
const KICK_OVERRIDDEN_TOOLTIP := "Kick: overridden by Bomb Pass (you walk through bombs instead)"
## Extra rows in the controls hint while you hold these power-ups (#246, #318), in this order.
const POWER_UP_HINT_ROWS := [
	{"key": "kick", "icon": KICK_ICON, "action": "Walk into a bomb: kick it"},
	{"key": "remote", "cap": "E", "action": "Set off your bombs"},
	{"key": "pierce", "icon": PIERCE_ICON, "action": "Blasts go through crates"},
	{"key": "bombPass", "icon": BOMB_PASS_ICON, "action": "Walk through bombs"},
]

## match_start.matchDurationMs and match_start.finalStageAtMs, or -1 when match_start had none.
var _match_duration_ms := -1
var _final_stage_at_ms := -1
var _in_final_stage := false
var _notice_tween: Tween
var _controls_hint: PanelContainer
var _hint_rows: VBoxContainer
## The controls hint rows for power-ups you hold, by key in POWER_UP_HINT_ROWS.
var _power_up_hint_rows := {}
var _player_count: Label
var _power_ups: HBoxContainer
var _combat_stats: CombatStatsView
var _feedback: VBoxContainer
var _banner: VBoxContainer
var _banner_title: Label
var _banner_name: Label
var _banner_tween: Tween
var _streak := 0
var _banner_names := PackedStringArray()
var _last_knockout_msec := -STREAK_WINDOW_MSEC

@onready var _hearts: Hearts = $Hearts
@onready var _timer: Label = $Timer
@onready var _final_stage: Label = $FinalStage


func _ready() -> void:
	var counters := HBoxContainer.new()
	counters.name = "MatchCounters"
	counters.mouse_filter = Control.MOUSE_FILTER_IGNORE
	counters.alignment = BoxContainer.ALIGNMENT_END
	counters.add_theme_constant_override("separation", 24)
	add_child(counters)
	counters.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	counters.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	counters.offset_left = -32
	counters.offset_right = -32
	counters.offset_top = 32
	counters.offset_bottom = 76

	_player_count = Label.new()
	_player_count.name = "PlayerCount"
	_player_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_player_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_player_count.add_theme_font_size_override("font_size", 30)
	_player_count.add_theme_color_override("font_color", TIMER_COLOR)
	_player_count.add_theme_color_override("font_outline_color", Color("1b1826"))
	_player_count.add_theme_constant_override("outline_size", 8)
	counters.add_child(_player_count)
	_player_count.hide()

	# Sharing a row with the alive count leaves the space below for audio controls.
	_combat_stats = CombatStatsView.new(true)
	counters.add_child(_combat_stats)
	counters.move_child(_combat_stats, 0)

	# Under the hearts. Empty, and so hidden, until you pick up your first power-up.
	_power_ups = HBoxContainer.new()
	_power_ups.name = "PowerUps"
	_power_ups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_ups.add_theme_constant_override("separation", 14)
	add_child(_power_ups)
	_power_ups.position = Vector2(32, 84)
	_power_ups.hide()

	_feedback = VBoxContainer.new()
	_feedback.name = "Feedback"
	_feedback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_feedback.add_theme_constant_override("separation", 2)
	add_child(_feedback)
	_feedback.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_feedback.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_feedback.offset_left = -FEEDBACK_RIGHT - FEEDBACK_WIDTH
	_feedback.offset_right = -FEEDBACK_RIGHT
	_feedback.offset_top = FEEDBACK_TOP

	_banner = VBoxContainer.new()
	_banner.name = "KnockoutBanner"
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_theme_constant_override("separation", -12)
	add_child(_banner)
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.anchor_top = BANNER_TOP_SHARE
	_banner.anchor_bottom = BANNER_TOP_SHARE
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_banner.offset_left = -BANNER_WIDTH / 2.0
	_banner.offset_right = BANNER_WIDTH / 2.0
	_banner.offset_top = 0
	_banner.offset_bottom = 150
	_banner.pivot_offset = Vector2(BANNER_WIDTH / 2.0, 60)
	_banner_title = _outlined_label(64, FEEDBACK_KNOCKOUT_COLOR, 14)
	_banner.add_child(_banner_title)
	_banner_name = _outlined_label(28, FEEDBACK_HIT_COLOR, 8)
	_banner_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_banner.add_child(_banner_name)
	_banner.hide()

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
	_controls_hint.offset_left = CONTROLS_HINT_LEFT
	_controls_hint.offset_top = -CONTROLS_HINT_BOTTOM - CONTROLS_HINT_SIZE.y
	_controls_hint.offset_right = CONTROLS_HINT_LEFT + CONTROLS_HINT_SIZE.x
	_controls_hint.offset_bottom = -CONTROLS_HINT_BOTTOM

	_hint_rows = VBoxContainer.new()
	_hint_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_rows.add_theme_constant_override("separation", 10)
	_controls_hint.add_child(_hint_rows)
	_add_hint_row(PackedStringArray(["W", "A", "S", "D"]), 36, "Move")
	_add_hint_row(PackedStringArray(["Space"]), 162, "Place bomb")
	_add_hint_row(PackedStringArray(["Esc"]), 68, "Menu")


## A row of the controls hint: keycaps, or a power-up icon when icon is set, then what they do.
func _add_hint_row(caps: PackedStringArray, key_width: int, action: String, icon := -1) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	_hint_rows.add_child(row)
	var keys_box := HBoxContainer.new()
	keys_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	keys_box.custom_minimum_size = Vector2(162, 38)
	keys_box.add_theme_constant_override("separation", 6)
	row.add_child(keys_box)
	if icon >= 0:
		keys_box.add_child(_power_up_icon(icon, 38))
	for cap: String in caps:
		var keycap := _hint_label(cap)
		keycap.custom_minimum_size = Vector2(key_width, 38)
		keycap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var style := StyleBoxFlat.new()
		style.bg_color = Color("2c4148")
		style.set_corner_radius_all(4)
		keycap.add_theme_stylebox_override("normal", style)
		keys_box.add_child(keycap)
	row.add_child(_hint_label("  " + action))
	return row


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


func set_combat_stats(stats: Dictionary) -> void:
	_combat_stats.show_totals(stats)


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
	_hearts.reset()
	clear_feedback()
	_streak = 0
	_banner_names.clear()
	_last_knockout_msec = -STREAK_WINDOW_MSEC
	if _banner_tween != null:
		_banner_tween.kill()
	_banner.hide()
	set_power_ups({})
	_controls_hint.show()
	_player_count.hide()
	# Hidden, and the next match's first totals don't bump.
	_combat_stats.show_totals({})


## Your power-ups from the latest snapshot: {bombs, range, speed, kick, shield}, or {} for the ones you start with.
## Shows how many bombs you may have out, your blast range and speed, and whether you can kick bombs or have a shield.
func set_power_ups(power_ups: Dictionary) -> void:
	# Take the old icons out now, not at the end of the frame, so old and new never show together.
	for child in _power_ups.get_children():
		_power_ups.remove_child(child)
		child.queue_free()
	_power_ups.visible = not power_ups.is_empty()
	_set_power_up_hints(power_ups)
	if power_ups.is_empty():
		return
	_add_power_up(0, "x%d" % int(power_ups.get("bombs", 1)), "bombs")
	_add_power_up(1, "x%d" % int(power_ups.get("range", 1)), "range")
	if int(power_ups.get("speed", 0)) > 0:
		_add_power_up(2, "+%d" % int(power_ups.speed), "speed")
	var has_bomb_pass: bool = power_ups.get("bombPass", false)
	if power_ups.get("kick", false):
		_add_power_up(KICK_ICON, "", "kick", KICK_OVERRIDDEN_TOOLTIP if has_bomb_pass else "")
	if power_ups.get("shield", false):
		_add_power_up(4, "", "shield")
	if power_ups.get("remote", false):
		_add_power_up(REMOTE_ICON, "E", "remote")
	if power_ups.get("pierce", false):
		_add_power_up(PIERCE_ICON, "", "pierce")
	if has_bomb_pass:
		_add_power_up(BOMB_PASS_ICON, "", "bombPass")


## Adds a controls hint row for each action power-up you hold and takes away the rest (#246).
## Bomb Pass takes precedence over Kick (#318), so hide the Kick hint while both are held.
func _set_power_up_hints(power_ups: Dictionary) -> void:
	var has_bomb_pass: bool = power_ups.get("bombPass", false)
	for entry: Dictionary in POWER_UP_HINT_ROWS:
		var key: String = entry.key
		var held: bool = power_ups.get(key, false) and not (key == "kick" and has_bomb_pass)
		if held and not _power_up_hint_rows.has(key):
			var caps := PackedStringArray([entry.cap]) if entry.has("cap") else PackedStringArray()
			_power_up_hint_rows[key] = _add_hint_row(caps, 36, entry.action, int(entry.get("icon", -1)))
		elif not held and _power_up_hint_rows.has(key):
			var row: Node = _power_up_hint_rows[key]
			_power_up_hint_rows.erase(key)
			_hint_rows.remove_child(row)
			row.queue_free()
	# Keep the rows in the order of POWER_UP_HINT_ROWS, under Move, Place bomb and Menu.
	var index := 3
	for entry: Dictionary in POWER_UP_HINT_ROWS:
		if _power_up_hint_rows.has(entry.key):
			_hint_rows.move_child(_power_up_hint_rows[entry.key], index)
			index += 1
	# Grow upwards and to the right for the new rows, and shrink back when they go. Never smaller than the
	# three rows the hint starts with.
	var fit := _controls_hint.get_combined_minimum_size()
	_controls_hint.offset_right = CONTROLS_HINT_LEFT + maxf(CONTROLS_HINT_SIZE.x, fit.x)
	_controls_hint.offset_top = -CONTROLS_HINT_BOTTOM - maxf(CONTROLS_HINT_SIZE.y, fit.y)


## The text of the controls hint, one line per row, for the checks.
func controls_hint_text() -> PackedStringArray:
	var lines := PackedStringArray()
	for row in _hint_rows.get_children():
		var parts := PackedStringArray()
		for label in row.find_children("*", "Label", true, false):
			parts.append((label as Label).text.strip_edges())
		lines.append(" ".join(parts))
	return lines


func _power_up_icon(kind: int, icon_size: int) -> TextureRect:
	var icon := TextureRect.new()
	var atlas := AtlasTexture.new()
	var size := POWER_UPS_TEX.get_height()
	atlas.atlas = POWER_UPS_TEX
	atlas.region = Rect2(kind * size, 0, size, size)
	icon.texture = atlas
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(icon_size, icon_size)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return icon


func _add_power_up(kind: int, text: String, key: String, tooltip_override := "") -> void:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 2)
	var icon := _power_up_icon(kind, POWER_UP_ICON_SIZE)
	# Hovering the icon says what it does (#246).
	icon.tooltip_text = tooltip_override if not tooltip_override.is_empty() else POWER_UP_TOOLTIPS[key]
	icon.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(icon)
	if not text.is_empty():
		var label := _hint_label(text)
		label.add_theme_color_override("font_outline_color", Color("1b1826"))
		label.add_theme_constant_override("outline_size", 6)
		row.add_child(label)
	_power_ups.add_child(row)


## Shows a notice such as "You hit Name" in the top-right corner (#238). Several in a row stack instead of hiding
## each other; past FEEDBACK_MAX the oldest goes.
func show_feedback(text: String) -> void:
	while _feedback.get_child_count() >= FEEDBACK_MAX:
		var oldest := _feedback.get_child(0)
		_feedback.remove_child(oldest)
		oldest.queue_free()
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_size_override("font_size", 28)
	label.add_theme_color_override("font_color", FEEDBACK_HIT_COLOR)
	label.add_theme_color_override("font_outline_color", Color("1b1826"))
	label.add_theme_constant_override("outline_size", 8)
	_feedback.add_child(label)
	var tween := label.create_tween()
	tween.tween_interval(FEEDBACK_TIME - FEEDBACK_FADE_TIME)
	tween.tween_property(label, "modulate:a", 0.0, FEEDBACK_FADE_TIME)
	tween.tween_callback(label.queue_free)


## The big banner for a knockout by your bomb (#238): "KNOCKOUT!" over the name, or "DOUBLE KNOCKOUT!" and so on
## for a streak. Knockouts while it is up, such as two players caught by one blast, add their names to it instead of
## hiding the ones before. Returns the title. now_msec is the time it happened, so the checks can set it.
func celebrate_knockout(player_name: String, now_msec := Time.get_ticks_msec()) -> String:
	_streak = _streak + 1 if now_msec - _last_knockout_msec < STREAK_WINDOW_MSEC else 1
	_last_knockout_msec = now_msec
	var title := STREAK_TITLES[_streak - 1] if _streak <= STREAK_TITLES.size() else "KNOCKOUT ×%d!" % _streak
	if _streak == 1 or not _banner.visible:
		_banner_names.clear()
	_banner_names.append(player_name)
	_banner_title.text = title
	_banner_name.text = _names_text(_banner_names)
	_banner.show()
	_banner.modulate.a = 1.0
	_banner.scale = Vector2.ONE * BANNER_POP_SCALE
	if _banner_tween != null:
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.tween_property(_banner, "scale", Vector2.ONE, BANNER_POP_TIME) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_banner_tween.tween_interval(BANNER_TIME - BANNER_POP_TIME - BANNER_FADE_TIME)
	_banner_tween.tween_property(_banner, "modulate:a", 0.0, BANNER_FADE_TIME)
	_banner_tween.tween_callback(_banner.hide)
	return title


## "Ann, Bob, Cat +2": the first BANNER_NAMES_MAX names, then how many more.
static func _names_text(names: PackedStringArray) -> String:
	if names.size() <= BANNER_NAMES_MAX:
		return ", ".join(names)
	return "%s +%d" % [", ".join(names.slice(0, BANNER_NAMES_MAX)), names.size() - BANNER_NAMES_MAX]


func _outlined_label(font_size: int, color: Color, outline: int) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color("1b1826"))
	label.add_theme_constant_override("outline_size", outline)
	return label


## The texts of the notices on screen, oldest first, for the checks.
func feedback_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	for label in _feedback.get_children():
		texts.append((label as Label).text)
	return texts


func clear_feedback() -> void:
	for child in _feedback.get_children():
		_feedback.remove_child(child)
		child.queue_free()


## Your hearts from the latest snapshot. Losing or gaining one makes it flash.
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
