class_name TutorialPanel
extends Control
## First-time interactive tutorial (~1 minute, skippable) tied into Keystone Island's backstory (#432).
## Covers moving, bombs, kicking bombs, power-ups (with Remote Detonator's E key), the shrinking zone
## and ghosts. Laid out in tutorial_panel.tscn using the shared menu style (ui_theme.tres).

signal finished(skipped: bool)

const TutorialArenaScript = preload("res://screens/start/tutorial_arena.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")

const FADE_IN := 0.18
const FADE_OUT := 0.14
const AUTO_ADVANCE_SECONDS := 1.05

const CHAPTERS: Array[Dictionary] = [
	{
		"title": "1. Arrive on Keystone Island",
		"story": "33 squads land on sinking Keystone Island to claim the Compass Arena at its centre.",
		"objective": "Walk across the shore to the golden beacon.",
		"keys": ["W A S D", "Arrows"],
		"key_hint": "Move smoothly through the lanes",
	},
	{
		"title": "2. Blast Open Supply Crates",
		"story": "Ancient crates hide relics — bombs explode in a cross after 2 seconds.",
		"objective": "Press Space beside a crate to drop a bomb, then dodge the red preview.",
		"keys": ["Space"],
		"key_hint": "Drop a bomb on your tile",
	},
	{
		"title": "3. Kick Bombs Across Lanes",
		"story": "With Kick boots, walk straight into a resting bomb to slide it into rivals.",
		"objective": "Pick up the Kick boots, then walk right into the bomb to kick it at the rival.",
		"keys": ["W A S D"],
		"key_hint": "Walk into a bomb to kick it",
	},
	{
		"title": "4. Power-Ups & Remote Detonator",
		"story": "Crates hold Bombs, Range, Speed, Shield, and rare Remote Detonators you trigger on demand.",
		"objective": "Grab Remote, drop a bomb (Space), step clear, and press E to blow it up.",
		"keys": ["Space", "E"],
		"key_hint": "Space drops a bomb · E detonates Remote bombs",
	},
	{
		"title": "5. Outrun the Shrinking Zone",
		"story": "As the volcano stirs, flashing cracked coast collapses into the sea after 5 seconds.",
		"objective": "Run into the green Compass Arena in the centre before the coast falls.",
		"keys": ["W A S D"],
		"key_hint": "Leave flashing tiles before they fall",
	},
	{
		"title": "6. Haunt Rivals as a Ghost",
		"story": "When ghost play is enabled, knocked-out players return as Ghosts until 1:00 left to kick and drop bombs.",
		"objective": "As a Ghost, move near the rival and drop a bomb with Space (or kick it).",
		"keys": ["W A S D", "Space"],
		"key_hint": "80% speed · Space drops a ghost bomb",
	},
]

@onready var card: PanelContainer = %Card
@onready var step_badge: Label = %StepBadge
@onready var title_label: Label = %Title
@onready var skip_button: Button = %SkipButton
@onready var story_label: Label = %StoryText
@onready var arena: TutorialArena = %TutorialArena
@onready var objective_label: Label = %ObjectiveText
@onready var status_label: Label = %StatusText
@onready var key_cap_1: Label = %KeyCap1
@onready var key_cap_2: Label = %KeyCap2
@onready var key_hint_label: Label = %KeyHint
@onready var back_button: Button = %BackButton
@onready var next_button: Button = %NextButton
@onready var step_pills: HBoxContainer = %StepPills

var _step := 0
var _step_base_labels: PackedStringArray = PackedStringArray()
var _completed_steps: Dictionary[int, bool] = {}
var _check_icon_green: ImageTexture
var _check_icon_ink: ImageTexture
var _closing := false
var _tween: Tween
var _advance_tween: Tween
var _finish_label := "Enter the Island"
var _auto_advance := true


func _ready() -> void:
	skip_button.pressed.connect(skip)
	back_button.pressed.connect(previous_step)
	next_button.pressed.connect(next_step)
	for i in step_pills.get_child_count():
		var pill := step_pills.get_child(i) as Button
		if pill != null:
			_step_base_labels.append(pill.text)
			pill.pressed.connect(go_to_step.bind(i))
	arena.step_completed.connect(_on_arena_step_completed)
	arena.status_changed.connect(_on_arena_status_changed)
	_apply_chapter(0)


func is_open() -> bool:
	return visible and not _closing


func current_step() -> int:
	return _step


func step_count() -> int:
	return CHAPTERS.size()


func open(character := "", finish_button_text := "Enter the Island") -> void:
	_finish_label = finish_button_text if not finish_button_text.is_empty() else "Enter the Island"
	_completed_steps.clear()
	_closing = false
	_cancel_advance()
	if _tween != null:
		_tween.kill()
	arena.set_character(character)
	show()
	modulate.a = 0.0
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2.ONE * 0.94
	_apply_chapter(0)
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0, FADE_IN)
	_tween.tween_property(card, "scale", Vector2.ONE, 0.24)
	# Keep keyboard focus off buttons so Space always places bombs in the playable arena.
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null:
		focused.release_focus()


func dismiss() -> void:
	_cancel_advance()
	if _tween != null:
		_tween.kill()
	_closing = false
	arena.clear_input()
	modulate.a = 1.0
	hide()


func skip() -> void:
	_finish(true)


func complete() -> void:
	_finish(false)


func next_step() -> void:
	if not is_open():
		return
	_cancel_advance()
	if _step + 1 >= CHAPTERS.size():
		complete()
	else:
		_apply_chapter(_step + 1)


func previous_step() -> void:
	if not is_open() or _step <= 0:
		return
	_cancel_advance()
	_apply_chapter(_step - 1)


func go_to_step(index: int) -> void:
	if not is_open():
		return
	_cancel_advance()
	_apply_chapter(clampi(index, 0, CHAPTERS.size() - 1))


func _input(event: InputEvent) -> void:
	if not is_open() or not is_visible_in_tree():
		return
	var key := event as InputEventKey
	if key == null:
		return
	if key.pressed and not key.echo and (key.is_action("ui_cancel") or key.physical_keycode == KEY_ESCAPE or key.keycode == KEY_ESCAPE):
		get_viewport().set_input_as_handled()
		skip()
		return
	if key.pressed and not key.echo and (key.physical_keycode == KEY_ENTER or key.keycode == KEY_ENTER or key.physical_keycode == KEY_KP_ENTER):
		get_viewport().set_input_as_handled()
		next_step()
		return
	if arena.handle_key_event(key):
		get_viewport().set_input_as_handled()


func _apply_chapter(index: int) -> void:
	_step = clampi(index, 0, CHAPTERS.size() - 1)
	var chapter: Dictionary = CHAPTERS[_step]
	step_badge.text = "STEP %d / %d" % [_step + 1, CHAPTERS.size()]
	title_label.text = chapter.title
	story_label.text = chapter.story
	objective_label.text = chapter.objective
	var keys: Array = chapter.keys
	key_cap_1.text = keys[0]
	key_cap_1.visible = true
	if keys.size() > 1:
		key_cap_2.text = keys[1]
		key_cap_2.visible = true
	else:
		key_cap_2.visible = false
	key_hint_label.text = chapter.key_hint
	back_button.visible = _step > 0
	var is_last := _step == CHAPTERS.size() - 1
	next_button.text = _finish_label if is_last else "Next Step"
	_on_arena_status_changed("")
	_refresh_step_pills()
	arena.start_step(_step)
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null:
		focused.release_focus()


func _refresh_step_pills() -> void:
	if _check_icon_green == null:
		_check_icon_green = _make_check_icon(UiArt.palette.green)
		_check_icon_ink = _make_check_icon(UiArt.palette.ink)
	for i in step_pills.get_child_count():
		var pill := step_pills.get_child(i) as Button
		if pill == null:
			continue
		var base_label := _step_base_labels[i] if i < _step_base_labels.size() else pill.text
		var done := _completed_steps.has(i)
		pill.text = base_label
		pill.icon = (_check_icon_ink if i == _step else _check_icon_green) if done else null
		pill.set_pressed_no_signal(i == _step)
		if done and i != _step:
			pill.add_theme_color_override("font_color", UiArt.palette.green)
			pill.add_theme_color_override("font_hover_color", UiArt.palette.green)
			pill.add_theme_color_override("font_focus_color", UiArt.palette.green)
		else:
			pill.remove_theme_color_override("font_color")
			pill.remove_theme_color_override("font_hover_color")
			pill.remove_theme_color_override("font_focus_color")


## Builds a crisp pixel check icon from UiArt.ICONS["check"] so completed tabs need no Unicode glyph on Web.
static func _make_check_icon(color: Color, scale := 2) -> ImageTexture:
	var rows: Array = UiArt.ICONS["check"]
	var w := (rows[0] as String).length()
	var h := rows.size()
	var img := Image.create(w * scale, h * scale, false, Image.FORMAT_RGBA8)
	for y in h:
		var row_str: String = rows[y]
		for x in w:
			if row_str[x] != ".":
				img.fill_rect(Rect2i(x * scale, y * scale, scale, scale), color)
	return ImageTexture.create_from_image(img)


func _on_arena_status_changed(message: String) -> void:
	status_label.text = message
	status_label.visible = not message.is_empty()


func _on_arena_step_completed(completed_step: int) -> void:
	_completed_steps[completed_step] = true
	_refresh_step_pills()
	if completed_step == CHAPTERS.size() - 1:
		_on_arena_status_changed("Training complete! Click \"%s\" or press Enter." % _finish_label)
		return
	_on_arena_status_changed("Step complete! Moving to the next lesson…")
	if _auto_advance and is_open():
		_cancel_advance()
		_advance_tween = create_tween()
		_advance_tween.tween_interval(AUTO_ADVANCE_SECONDS)
		_advance_tween.tween_callback(func() -> void:
			if is_open() and _step == completed_step:
				_apply_chapter(completed_step + 1))


func _cancel_advance() -> void:
	if _advance_tween != null and _advance_tween.is_valid():
		_advance_tween.kill()
	_advance_tween = null


func _finish(skipped: bool) -> void:
	if not is_open():
		return
	_closing = true
	_cancel_advance()
	arena.clear_input()
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT)
	_tween.tween_callback(func() -> void:
		_closing = false
		hide())
	finished.emit(skipped)
