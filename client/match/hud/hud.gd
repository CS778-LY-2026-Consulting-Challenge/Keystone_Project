extends CanvasLayer
## The match HUD (#106): your hearts, your power-ups (#145), the match timer and the notice when the final stage starts,
## the 3, 2, 1, GO! before the match starts, the match counters, the notices for your hits and knockouts (#238) and the
## controls hint. It is laid out in hud.tscn in the shared menu style (screens/ui), and its look comes from
## ui_theme.tres. This script adds only what comes from the server: power-up icons, combat stats, notices and the
## power-up rows of the controls hint.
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
## The start countdown shows the last START_COUNTDOWN_SHOWN whole seconds before the match starts: 3, 2, 1, then GO!
## Each pops in from START_POP_SCALE over START_POP_TIME. GO! stays START_GO_TIME seconds and grows to START_GO_END_SCALE
## as it fades out over its last START_GO_FADE_TIME.
const START_COUNTDOWN_SHOWN := 3
const START_POP_SCALE := 1.8
const START_POP_TIME := 0.25
const START_GO_TIME := 0.8
const START_GO_FADE_TIME := 0.35
const START_GO_END_SCALE := 1.3
## Notices for your bomb hits (#238) sit in the top-right corner under the match counters (which end at 76),
## right-aligned, so they keep clear of the timer, the area name, the collapse warning and the final stage notice in
## the middle. Each is as wide as its text, up to FEEDBACK_WIDTH (the width of Feedback in hud.tscn); a longer name
## is cut short with "…". Newest at the bottom, at most FEEDBACK_MAX at a time. Each stays FEEDBACK_TIME seconds and
## fades out over the last FEEDBACK_FADE_TIME.
const FEEDBACK_WIDTH := 400.0
const FEEDBACK_MAX := 3
const FEEDBACK_TIME := 2.5
const FEEDBACK_FADE_TIME := 0.5
## The banner for a knockout (#238): a big title and the names, between the final stage notice (which ends at 332)
## and your player in the middle of the screen, so it also clears the knockout dock at the bottom. Knockouts less
## than STREAK_WINDOW_MSEC apart make a streak, and the title names it. Knockouts while the banner is up add their
## names, up to BANNER_NAMES_MAX and then "+N", cut short with "…" past the banner's width.
const BANNER_NAMES_MAX := 3
const BANNER_POP_SCALE := 1.9
const BANNER_POP_TIME := 0.22
const BANNER_TIME := 1.6
const BANNER_FADE_TIME := 0.35
const STREAK_WINDOW_MSEC := 4000
const STREAK_TITLES: Array[String] = ["KNOCKOUT!", "DOUBLE KNOCKOUT!", "TRIPLE KNOCKOUT!", "QUAD KNOCKOUT!"]
## Power-up icons (#145, #318, #319, #320, #322), one 96 px tile each in the order of map.gd's POWER_UP_TILES: bomb, blast,
## speed, kick, shield, heal, remote, pierce, throw glove, bomb pass, fast fuse, skull.
const POWER_UPS_TEX := preload("res://assets/power_ups/power_ups.png")
const POWER_UP_ICON_SIZE := 44
## The width of the keys in a row of the controls hint, as in hud.tscn, and the size of a power-up icon there.
const HINT_KEYS_WIDTH := 162
const HINT_ICON_SIZE := 36
## Icon tiles in POWER_UPS_TEX.
const KICK_ICON := 3
const REMOTE_ICON := 6
const PIERCE_ICON := 7
const THROW_GLOVE_ICON := 8
const BOMB_PASS_ICON := 9
const FAST_FUSE_ICON := 10
const SKULL_ICON := 11
const CURSE_LABELS := {
	"reverse": "Reverse",
	"slow": "Slow",
	"no_bomb": "No bomb",
	"auto_bomb": "Auto-bomb",
}
const CURSE_TOOLTIPS := {
	"reverse": "Curse (Reverse): movement directions are inverted — touch another player to pass it",
	"slow": "Curse (Slow): movement steps take longer — touch another player to pass it",
	"no_bomb": "Curse (No bomb): you cannot place bombs — touch another player to pass it",
	"auto_bomb": "Curse (Auto-bomb): bombs drop automatically on open floor — touch another player to pass it",
}
const CURSE_LABEL_COLOR := Color("ef9597")
## What each power-up icon in the HUD does, shown when you hover it (#246, #318, #319, #320).
const POWER_UP_TOOLTIPS := {
	"bombs": "Bombs: how many you can have out at once",
	"range": "Range: how far your blasts reach",
	"speed": "Speed: you move faster",
	"kick": "Kick: walk into a bomb to slide it. The last player to kick it into motion gets credit for its hits.",
	"shield": "Shield: the next hit costs no heart",
	"remote": "Remote: press E to set off all your bombs",
	"pierce": "Pierce: your blasts go through crates",
	"throwGlove": "Throw Glove: press F to lob a bomb over walls",
	"bombPass": "Bomb Pass: walk right through bombs",
	"fastFuse": "Fast Fuse: your bombs detonate in 1.2s",
}
## Shown on the Kick icon while Bomb Pass is also held, since Bomb Pass takes precedence (#318).
const KICK_OVERRIDDEN_TOOLTIP := "Kick: overridden by Bomb Pass (you walk through bombs instead)"
## Extra rows in the controls hint while you hold these power-ups (#246, #318, #319, #320), in this order.
const POWER_UP_HINT_ROWS := [
	{"key": "kick", "icon": KICK_ICON, "action": "Walk into a bomb: kick it"},
	{"key": "remote", "cap": "E", "action": "Set off your bombs"},
	{"key": "pierce", "icon": PIERCE_ICON, "action": "Blasts go through crates"},
	{"key": "throwGlove", "cap": "F", "action": "Throw a bomb"},
	{"key": "bombPass", "icon": BOMB_PASS_ICON, "action": "Walk through bombs"},
	{"key": "fastFuse", "icon": FAST_FUSE_ICON, "action": "Bombs detonate in 1.2s"},
]

## Prominent pickup callout scene for Remote Detonator (#432), instantiated here so hud.tscn stays untouched.
const REMOTE_PROMPT_SCENE := preload("res://match/hud/remote_prompt.tscn")
const SKILL_BUTTON_SCENE := preload("res://match/hud/skill_button.tscn")

## match_start.matchDurationMs and match_start.finalStageAtMs, or -1 when match_start had none.
var _match_duration_ms := -1
var _final_stage_at_ms := -1
var _in_final_stage := false
var _last_alive := -1
var _last_total := -1
var _last_timer_text := ""
var _notice_tween: Tween
var _start_tween: Tween
var _remote_prompt: RemotePrompt
## Your class skill and its cooldown (#430), in its own scene so hud.tscn stays as it is.
var _skill_button: SkillButton
## The start countdown number on screen, or 0 when none is.
var _start_seconds := 0
## The controls hint rows for power-ups you hold, by key in POWER_UP_HINT_ROWS.
var _power_up_hint_rows := {}
var _combat_stats: CombatStatsView
var _banner_tween: Tween
var _streak := 0
var _banner_names := PackedStringArray()
var _last_knockout_msec := -STREAK_WINDOW_MSEC
## The controls hint's place in hud.tscn, which fits the three rows it starts with. It grows from there.
var _hint_offset_top := 0.0
var _hint_offset_right := 0.0

@onready var _hearts: Hearts = $Hearts
@onready var _timer: Label = $Timer
@onready var _final_stage: Label = $FinalStage
@onready var _start_countdown: Label = $StartCountdown
@onready var _player_count: Label = %PlayerCount
@onready var _power_ups: HBoxContainer = $PowerUps
@onready var _feedback: VBoxContainer = $Feedback
@onready var _banner: VBoxContainer = $KnockoutBanner
@onready var _banner_title: Label = %Title
@onready var _banner_name: Label = %Names
@onready var _controls_hint: PanelContainer = $ControlsHint
@onready var _hint_rows: VBoxContainer = %Rows


func _ready() -> void:
	# Sharing a row with the alive count leaves the space below for the hit notices.
	_combat_stats = CombatStatsView.new(true)
	$MatchCounters.add_child(_combat_stats)
	$MatchCounters.move_child(_combat_stats, 0)
	_hint_offset_top = _controls_hint.offset_top
	_hint_offset_right = _controls_hint.offset_right
	# hud.tscn shows the alive count, so the editor shows it. In a match it waits for the roster.
	_player_count.hide()
	_remote_prompt = REMOTE_PROMPT_SCENE.instantiate() as RemotePrompt
	add_child(_remote_prompt)
	_skill_button = SKILL_BUTTON_SCENE.instantiate() as SkillButton
	add_child(_skill_button)


## Shows the skill button for your class (#430), or hides it ("" or a character that is not a class).
func set_player_class(player_class: String) -> void:
	if _skill_button != null:
		_skill_button.set_player_class(player_class)


## Your skill as the latest snapshot has it (#430).
func set_skill(skill: Dictionary) -> void:
	if _skill_button != null:
		_skill_button.set_skill(skill)


func flash_skill() -> void:
	if _skill_button != null:
		_skill_button.flash()


func skill_button() -> SkillButton:
	return _skill_button


## Shows a clear HUD callout telling the player that E sets off Remote Detonator bombs (#432).
func show_remote_pickup_hint() -> void:
	if _remote_prompt != null:
		_remote_prompt.show_prompt()


func hide_remote_pickup_hint() -> void:
	if _remote_prompt != null:
		_remote_prompt.hide_prompt()


func remote_prompt_visible() -> bool:
	return _remote_prompt != null and _remote_prompt.visible


func remote_prompt_text() -> String:
	return _remote_prompt.prompt_text() if _remote_prompt != null else ""


## A row of the controls hint, as the rows in hud.tscn: keycaps, or a power-up icon when icon is set, then what they do.
func _add_hint_row(caps: PackedStringArray, key_width: int, action: String, icon := -1) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	_hint_rows.add_child(row)
	var keys_box := HBoxContainer.new()
	keys_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	keys_box.custom_minimum_size.x = HINT_KEYS_WIDTH
	keys_box.add_theme_constant_override("separation", 6)
	row.add_child(keys_box)
	if icon >= 0:
		keys_box.add_child(_power_up_icon(icon, HINT_ICON_SIZE))
	for cap: String in caps:
		var keycap := _label(cap, &"HudKeyCap")
		keycap.custom_minimum_size.x = key_width
		keycap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		keys_box.add_child(keycap)
	row.add_child(_label(action, &"HudKeyAction"))
	return row


func _label(text: String, type: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = type
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func set_player_count(alive: int, total: int) -> void:
	if alive == _last_alive and total == _last_total:
		return
	_last_alive = alive
	_last_total = total
	_player_count.text = "Alive %d / %d" % [alive, total]
	_player_count.visible = total > 0


func set_combat_stats(stats: Dictionary, animate := true) -> void:
	_combat_stats.show_totals(stats, animate)


func set_controls_visible(active: bool) -> void:
	_controls_hint.visible = active
	if _skill_button != null:
		_skill_button.set_active(active)
	if not active:
		hide_remote_pickup_hint()


## The panels at the edges of the screen, which the squad markers keep clear of (match.gd).
func screen_panels() -> Array[Control]:
	return [_hearts, _power_ups, _timer, $MatchCounters, _feedback, _controls_hint, _skill_button]


## Resets the HUD for a new match. Pass -1 for a time match_start does not give: without matchDurationMs the timer
## counts up from 0:00, and without finalStageAtMs no notice shows.
func start(match_duration_ms: int, final_stage_at_ms: int) -> void:
	_match_duration_ms = match_duration_ms
	_final_stage_at_ms = final_stage_at_ms
	_in_final_stage = false
	if _notice_tween != null:
		_notice_tween.kill()
	_final_stage.hide()
	hide_start_countdown()
	hide_remote_pickup_hint()
	_timer.theme_type_variation = &"HudTimer"
	_last_alive = -1
	_last_total = -1
	_last_timer_text = _format_time(0)
	_timer.text = _last_timer_text
	_warm_notice_font()
	_hearts.show()
	_hearts.reset()
	clear_combat_feedback()
	_streak = 0
	_banner_names.clear()
	_last_knockout_msec = -STREAK_WINDOW_MSEC
	set_power_ups({})
	_controls_hint.show()
	_player_count.hide()
	# Hidden, and the next match's first totals don't bump.
	_combat_stats.show_totals({})


## Populate the dynamic font atlas while the match transition still covers the HUD.
func _warm_notice_font() -> void:
	_warm_glyphs(_final_stage, _final_stage.theme_type_variation, _final_stage.text)
	_warm_glyphs(_timer, &"HudTimerFinal", "0123456789:")
	if _final_stage_at_ms < 0 or DisplayServer.get_name() == "headless":
		return
	# Submit the notice atlas to the GPU once. Fully transparent items may be culled.
	_final_stage.modulate.a = 0.004
	_final_stage.show()
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		return
	await get_tree().process_frame
	# A resume may have started the actual notice during warmup.
	if not _in_final_stage:
		_final_stage.hide()
		_final_stage.modulate.a = 1.0


func _warm_glyphs(label: Label, variation: StringName, characters: String) -> void:
	var server := TextServerManager.get_primary_interface()
	var font := label.get_theme_font("font", variation)
	var size_px := label.get_theme_font_size("font_size", variation)
	var outline := label.get_theme_constant("outline_size", variation)
	var faces := font.get_rids()
	for i in characters.length():
		for rid in faces:
			var glyph := server.font_get_glyph_index(rid, size_px, characters.unicode_at(i), 0)
			if glyph > 0:
				server.font_render_glyph(rid, Vector2i(size_px, 0), glyph)
				if outline > 0:
					server.font_render_glyph(rid, Vector2i(size_px, outline), glyph)
				break


## Your power-ups and optional active curse (#322) from the latest snapshot.
## Shows how many bombs you may have out, your blast range and speed, action items, and any active Mischief Skull curse.
func set_power_ups(power_ups: Dictionary, curse: Dictionary = {}) -> void:
	# Take the old icons out now, not at the end of the frame, so old and new never show together.
	for child in _power_ups.get_children():
		_power_ups.remove_child(child)
		child.queue_free()
	var curse_type := str(curse.get("type", ""))
	var curse_remaining_ms := int(curse.get("remainingMs", 0))
	var has_curse := CURSE_LABELS.has(curse_type) and curse_remaining_ms > 0
	_power_ups.visible = not power_ups.is_empty() or has_curse
	_set_power_up_hints(power_ups)
	if not power_ups.is_empty():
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
			_add_power_up(REMOTE_ICON, "E", "remote", "", true)
		else:
			hide_remote_pickup_hint()
		if power_ups.get("pierce", false):
			_add_power_up(PIERCE_ICON, "", "pierce")
		if power_ups.get("throwGlove", false):
			_add_power_up(THROW_GLOVE_ICON, "F", "throwGlove", "", true)
		if has_bomb_pass:
			_add_power_up(BOMB_PASS_ICON, "", "bombPass")
		if power_ups.get("fastFuse", false):
			_add_power_up(FAST_FUSE_ICON, "", "fastFuse")
	else:
		hide_remote_pickup_hint()
	if has_curse:
		_add_curse_badge(curse_type, curse_remaining_ms)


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
	_controls_hint.offset_right = maxf(_hint_offset_right, _controls_hint.offset_left + fit.x)
	_controls_hint.offset_top = minf(_hint_offset_top, _controls_hint.offset_bottom - fit.y)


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


func _add_power_up(kind: int, text: String, key: String, tooltip_override := "", is_keycap := false) -> void:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 4 if is_keycap else 2)
	var icon := _power_up_icon(kind, POWER_UP_ICON_SIZE)
	# Hovering the icon says what it does (#246).
	icon.tooltip_text = tooltip_override if not tooltip_override.is_empty() else POWER_UP_TOOLTIPS[key]
	icon.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(icon)
	if not text.is_empty():
		var badge := _label(text, &"HudKeyCap" if is_keycap else &"HudValue")
		if is_keycap:
			badge.custom_minimum_size.x = 34
			badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(badge)
	_power_ups.add_child(row)


func _add_curse_badge(curse_type: String, remaining_ms: int) -> void:
	var row := HBoxContainer.new()
	row.name = "CurseBadge"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 4)
	var icon := _power_up_icon(SKULL_ICON, POWER_UP_ICON_SIZE)
	icon.tooltip_text = CURSE_TOOLTIPS[curse_type]
	icon.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(icon)
	var seconds := ceili(float(remaining_ms) / 1000.0)
	var label := _label("%s %ds" % [CURSE_LABELS[curse_type], seconds], &"HudValue")
	label.add_theme_color_override("font_color", CURSE_LABEL_COLOR)
	row.add_child(label)
	_power_ups.add_child(row)


## Shows a notice such as "You hit Name" in the top-right corner (#238). Several in a row stack instead of hiding
## each other; past FEEDBACK_MAX the oldest goes.
func show_feedback(text: String) -> void:
	while _feedback.get_child_count() >= FEEDBACK_MAX:
		var oldest := _feedback.get_child(0)
		_feedback.remove_child(oldest)
		oldest.queue_free()
	var label := _label(text, &"HudNotice")
	label.size_flags_horizontal = Control.SIZE_SHRINK_END
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_feedback.add_child(label)
	# A label that can trim its text asks for no width, so give it the width of its text and its box, up to the
	# width of the column.
	var font_size := label.get_theme_font_size("font_size")
	var text_width := label.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var box_width := label.get_theme_stylebox("normal").get_minimum_size().x
	label.custom_minimum_size.x = minf(ceilf(text_width + box_width) + 2.0, FEEDBACK_WIDTH)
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


## The texts of the notices on screen, oldest first, for the checks.
func feedback_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	for label in _feedback.get_children():
		texts.append((label as Label).text)
	return texts


func clear_combat_feedback() -> void:
	if _banner_tween != null:
		_banner_tween.kill()
	_banner.hide()
	clear_feedback()


func clear_feedback() -> void:
	for child in _feedback.get_children():
		_feedback.remove_child(child)
		child.queue_free()


## Your hearts from the latest snapshot. Losing or gaining one makes it flash.
func set_hearts(hearts: int, animate := true) -> void:
	_hearts.visible = hearts >= 0
	if _hearts.visible:
		_hearts.hearts = hearts
		if not animate:
			_hearts.stop_flash()


## The snapshot's elapsedMs: the timer shows the time left, or the time since the start when match_start gave no
## matchDurationMs. Returns true only when this update starts showing the final-stage notice.
func set_elapsed(elapsed_ms: int) -> bool:
	var timer_text := _format_time(elapsed_ms)
	if timer_text != _last_timer_text:
		_last_timer_text = timer_text
		_timer.text = timer_text
	if _final_stage_at_ms < 0 or _in_final_stage or elapsed_ms < _final_stage_at_ms:
		return false
	_in_final_stage = true
	_timer.theme_type_variation = &"HudTimerFinal"
	# A client that comes in late, for example after a resume, shows only what is left of the notice.
	var notice_left := FINAL_STAGE_NOTICE_TIME - (elapsed_ms - _final_stage_at_ms) / 1000.0
	if notice_left <= 0.0:
		_final_stage.hide()
		return false
	_show_final_stage_notice(notice_left)
	return true


## The whole seconds left before the match starts, rounded up, as match.gd counts down match_start.startCountdownMs.
## Shows 3, 2 and 1 as each comes, and nothing while more than START_COUNTDOWN_SHOWN are left. Returns true only when
## this call pops in a new number, for its beep.
func set_start_countdown(seconds_left: int) -> bool:
	if seconds_left == _start_seconds:
		return false
	if seconds_left < 1 or seconds_left > START_COUNTDOWN_SHOWN:
		hide_start_countdown()
		return false
	_start_seconds = seconds_left
	_pop_start_countdown(str(seconds_left), &"StartCountdownText")
	return true


## The match has started: GO! pops in, then grows and fades out.
func show_start_go() -> void:
	_start_seconds = 0
	_pop_start_countdown("GO!", &"StartCountdownGo")
	_start_tween.tween_interval(START_GO_TIME - START_POP_TIME - START_GO_FADE_TIME)
	_start_tween.tween_property(_start_countdown, "modulate:a", 0.0, START_GO_FADE_TIME)
	_start_tween.parallel().tween_property(_start_countdown, "scale", Vector2.ONE * START_GO_END_SCALE, START_GO_FADE_TIME)
	_start_tween.tween_callback(_start_countdown.hide)


## The start countdown's text on screen, or "" when it is hidden. For the checks.
func start_countdown_text() -> String:
	return _start_countdown.text if _start_countdown.visible else ""


func _pop_start_countdown(text: String, type: StringName) -> void:
	if _start_tween != null:
		_start_tween.kill()
	_start_countdown.text = text
	_start_countdown.theme_type_variation = type
	_start_countdown.pivot_offset = _start_countdown.size / 2.0
	_start_countdown.scale = Vector2.ONE * START_POP_SCALE
	_start_countdown.modulate.a = 1.0
	_start_countdown.show()
	_start_tween = create_tween()
	_start_tween.tween_property(_start_countdown, "scale", Vector2.ONE, START_POP_TIME) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Takes the start countdown off the screen at once, GO! included.
func hide_start_countdown() -> void:
	if _start_tween != null:
		_start_tween.kill()
	_start_seconds = 0
	_start_countdown.hide()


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
