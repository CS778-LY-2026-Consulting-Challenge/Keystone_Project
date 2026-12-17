@tool
extends CanvasLayer
## The transition between screens, and the loading screen while the next one gets ready.
##
## main.gd calls begin() when the screen is about to change and finish() once the new screen is ready.
## It may swap the screens straight after begin(): begin() first freezes the current picture, and the
## cover runs over that picture, so the game logic never waits for the animation. The cover holds until
## finish(), then the reveal shows the new screen. If the cover holds longer than `loading_delay`, the
## loading screen shows: drifting power-up icons and a card with your character running, what the game
## is waiting for, a running bar and a tip, and Cancel while connecting.
##
## From the start of the cover to the end of the reveal, clicks and keys stop at the transition, and
## input_released says when they reach the screens again.
##
## Each transition picks one effect, and its cover and reveal are two halves of the same shader, so they
## always match. Each shader freezes a web page for about 0.1 s the first time it is drawn, so warm_up()
## draws them all while the web loading page is still up.
##
## In the editor the scene shows the loading screen, as a player sees it during a long wait.

## The player pressed Cancel or Esc while a cancellable wait (connecting) was on screen.
signal cancel_requested
## warm_up() has drawn every shader once.
signal warmed_up
## The reveal has ended: clicks and keys reach the screens again.
signal input_released

enum State { IDLE, COVERING, COVERED, REVEALING }

const UiArt = preload("res://screens/ui/ui_art.gd")
## The effects in use. More wait in sandbox/huiyugao26/screen_transitions/reserve/.
const SHADERS: Array[Shader] = [
	preload("res://main/transition/pixel_dither.gdshader"),
	preload("res://main/transition/bomb_iris.gdshader"),
]
## A sweep goes one of these ways, picked anew for each transition.
const DIRECTIONS: Array[Vector2] = [
	Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
	Vector2(0.7071, 0.7071), Vector2(-0.7071, 0.7071), Vector2(0.7071, -0.7071), Vector2(-0.7071, -0.7071),
]
## Shown on the loading card, one at random each time. They follow shared/game-rules.md.
const TIPS: Array[String] = [
	"Walk into a bomb with Kick to send it sliding.",
	"With Remote, press E to set off all your bombs at once.",
	"A Shield takes the next blast for you.",
	"Pierce bombs blast through every breakable wall they reach.",
	"Leaving an ice tile makes your next step faster.",
	"Mud and quicksand slow your next step.",
	"In cover, rivals far away cannot see you.",
	"A healing tile gives back one heart, then recharges for 20 seconds.",
	"Most breakable walls hide an item. Bomb them early.",
	"Knocked out? Come back as a ghost and help your squad.",
]
## A click this recent sets where a transition starts, such as the bomb iris closing on the button.
const CLICK_MEMORY_MSEC := 1000
const DOTS_SECONDS := 0.3
const CARD_POP_SECONDS := 0.25

@export var cover_seconds := 0.55
@export var reveal_seconds := 0.55
## The loading screen shows only once the screen has been covered this long, so a quick swap never
## flashes it.
@export var loading_delay := 0.25

var state := State.IDLE

var _material: ShaderMaterial
var _tween: Tween
var _loading_tween: Tween
var _finish_when_covered := false
## Set by begin(): a screen change has taken over the cover the game opened with.
var _taken_over := false
var _covered_at_msec := -1
var _loading_text := "Loading"
var _cancellable := false
var _warming_up := false
var _warm_index := 0
var _anim_time := 0.0
var _last_click := Vector2(-1, -1)
var _last_click_msec := -CLICK_MEMORY_MSEC
var _rng := RandomNumberGenerator.new()
## Holds the frozen picture while the cover closes, from _freeze() to _on_covered().
var _freeze_viewport: SubViewport

@onready var _frozen: TextureRect = $Frozen
@onready var _cover: ColorRect = $Cover
@onready var _loading: Control = $Loading
@onready var _pattern: ColorRect = $Loading/Pattern
@onready var _card: Control = $Loading/Center/Card
@onready var _runner: AnimatedSprite2D = $Loading/Center/Card/Rows/Top/Runner/Body
@onready var _message: Label = $Loading/Center/Card/Rows/Top/Message
@onready var _bar: ColorRect = $Loading/Center/Card/Rows/Bar
@onready var _tip: Label = $Loading/Center/Card/Rows/Tip/TipText
@onready var _cancel_row: Control = $Loading/Center/Card/Rows/Actions
@onready var _cancel_button: Button = $Loading/Center/Card/Rows/Actions/Cancel


func _ready() -> void:
	_material = _cover.material as ShaderMaterial
	_apply_palette()
	_cover.resized.connect(_apply_sizes)
	_pattern.resized.connect(_apply_sizes)
	_bar.resized.connect(_apply_sizes)
	_apply_sizes()
	if Engine.is_editor_hint():
		UiArt.palette.changed.connect(_apply_palette)
		_material.set_shader_parameter("progress", 1.0)
		return
	_cancel_button.pressed.connect(_cancel)
	# The game opens covered: main.gd reveals the first screen once warm_up() is done.
	_frozen.hide()
	_loading.hide()
	_cancel_row.hide()
	_set_shader(0)
	_material.set_shader_parameter("revealing", false)
	_set_progress(1.0)
	# The cover takes the clicks whenever it shows, the reveal included.
	_cover.mouse_filter = Control.MOUSE_FILTER_STOP
	_cover.show()
	state = State.COVERED
	_covered_at_msec = Time.get_ticks_msec()


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or state != State.COVERED or _warming_up:
		return
	if not _loading.visible and Time.get_ticks_msec() - _covered_at_msec >= loading_delay * 1000.0:
		_show_loading()
	if _loading.visible:
		_anim_time += delta
		_message.text = _loading_text + ".".repeat(int(_anim_time / DOTS_SECONDS) % 4)


func _input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event is InputEventMouseButton:
		if event.pressed:
			_last_click = get_viewport().get_mouse_position()
			_last_click_msec = Time.get_ticks_msec()
		return
	if state == State.IDLE:
		return
	# Until the reveal ends, keys belong to the transition, not to the screens underneath: the reveal
	# starts fully covered. The cover already stops the mouse. main.gd keeps this node last, so it hears
	# keys before the match view does.
	if event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion \
			or event is InputEventAction:
		get_viewport().set_input_as_handled()
		if _cancellable and event.is_action_pressed("ui_cancel"):
			_cancel()


## Starts covering the screen, if it is not covered already. `message` says what the game is waiting for,
## `character` runs on the loading card, and `cancellable` adds Cancel to it. The caller may change the
## screens as soon as this returns. Until finish(), the cover holds.
func begin(message := "Loading", character := "", cancellable := false) -> void:
	_loading_text = message
	_message.text = message
	_cancellable = cancellable
	_cancel_row.visible = cancellable
	_finish_when_covered = false
	_taken_over = true
	_set_runner(character)
	match state:
		State.IDLE:
			_start_cover()
		State.REVEALING:
			# The next change came before the reveal ended: cover at once rather than run backwards.
			_kill_tween()
			_material.set_shader_parameter("revealing", false)
			_set_progress(1.0)
			_on_covered()


## Reveals the new screen once the cover is complete, and not before warm_up() is done. Safe to call at
## any time.
func finish() -> void:
	match state:
		State.COVERING:
			_finish_when_covered = true
		State.COVERED:
			if _warming_up:
				_finish_when_covered = true
			else:
				_reveal()


## Reveals the screen the game opened on, unless a screen change has taken over the cover since, such as
## connecting: that change reveals its own screen when it is ready.
func finish_opening() -> void:
	if not _taken_over:
		finish()


## Draws every shader once, so they are compiled before a transition needs them: compiling stops the
## whole page for a moment. main.gd runs this while the game opens covered, under the web loading page.
## Emits warmed_up when done. Each shader stays bound until a frame has been drawn with it.
func warm_up() -> void:
	_warming_up = true
	_warm_index = 0
	_set_shader(0)
	_loading.modulate.a = 0.02
	_loading.show()
	_drawn_signal().connect(_on_warm_frame_drawn)


func _on_warm_frame_drawn() -> void:
	_warm_index += 1
	if _warm_index < SHADERS.size():
		_set_shader(_warm_index)
		return
	_drawn_signal().disconnect(_on_warm_frame_drawn)
	_loading.hide()
	_loading.modulate.a = 1.0
	_warming_up = false
	_covered_at_msec = Time.get_ticks_msec()
	if _finish_when_covered and state == State.COVERED:
		_reveal()
	warmed_up.emit()


## Emitted after each frame is drawn. Headless runs (the checks) draw nothing, so they count frames.
func _drawn_signal() -> Signal:
	return get_tree().process_frame if DisplayServer.get_name() == "headless" else RenderingServer.frame_post_draw


func _start_cover() -> void:
	_freeze()
	_set_shader(_rng.randi_range(0, SHADERS.size() - 1))
	_material.set_shader_parameter("direction", DIRECTIONS[_rng.randi_range(0, DIRECTIONS.size() - 1)])
	_material.set_shader_parameter("seed", _rng.randf() * 100.0)
	var recent := Time.get_ticks_msec() - _last_click_msec < CLICK_MEMORY_MSEC
	_material.set_shader_parameter("origin", _last_click if recent else _cover.size * 0.5)
	_material.set_shader_parameter("revealing", false)
	_set_progress(0.0)
	_cover.show()
	state = State.COVERING
	_kill_tween()
	_tween = create_tween()
	_tween.tween_method(_set_progress, 0.0, 1.0, cover_seconds)
	_tween.finished.connect(_on_covered)


func _on_covered() -> void:
	state = State.COVERED
	_covered_at_msec = Time.get_ticks_msec()
	_frozen.hide()
	_frozen.texture = null
	_free_frozen_picture()
	if _finish_when_covered:
		_reveal()


func _reveal() -> void:
	state = State.REVEALING
	_finish_when_covered = false
	_cancellable = false
	_runner.stop()
	_kill_loading_tween()
	_card.scale = Vector2.ONE
	_loading.hide()
	_material.set_shader_parameter("origin", _cover.size * 0.5)
	_material.set_shader_parameter("revealing", true)
	_set_progress(0.0)
	_kill_tween()
	_tween = create_tween()
	_tween.tween_method(_set_progress, 0.0, 1.0, reveal_seconds)
	_tween.finished.connect(_on_revealed)


func _on_revealed() -> void:
	state = State.IDLE
	_cover.hide()
	input_released.emit()


## Copies what is on screen now into Frozen, so the screens can change under the cover while it closes.
## Headless runs (the checks) have nothing to copy and cover the live screen instead.
##
## The copy stays on the GPU (#429). A SubViewport that updates once draws the screen's texture into its own: Godot
## draws a SubViewport before the window, so it copies the last frame shown, the old screen, even when the screens
## change straight after begin(). get_image() read the screen back to the CPU instead, which stalls the page for a
## frame while the GPU catches up, and then sent it back to the GPU as a new texture.
func _freeze() -> void:
	if DisplayServer.get_name() == "headless":
		return
	# The picture holds the game's area only, without the bars a window of another shape adds.
	var viewport := get_viewport()
	var screen := viewport.get_texture()
	if screen == null:
		return
	# The texture's pixel size. Its get_size() is not that on a high-DPI Mac: it gave half.
	var size := Vector2i((viewport.get_visible_rect().size * viewport.get_stretch_transform().get_scale()).round())
	if size.x <= 0 or size.y <= 0:
		return
	_free_frozen_picture()
	_freeze_viewport = SubViewport.new()
	_freeze_viewport.name = "FrozenPicture"
	_freeze_viewport.size = size
	_freeze_viewport.disable_3d = true
	_freeze_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var copy := TextureRect.new()
	copy.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	copy.texture = screen
	copy.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	copy.size = Vector2(size)
	_freeze_viewport.add_child(copy)
	add_child(_freeze_viewport)
	_frozen.texture = _freeze_viewport.get_texture()
	_frozen.show()


## Frees the frozen picture's SubViewport, and with it the screen-sized texture it holds.
func _free_frozen_picture() -> void:
	if _freeze_viewport != null:
		_freeze_viewport.queue_free()
		_freeze_viewport = null


func _show_loading() -> void:
	_anim_time = 0.0
	_tip.text = TIPS[_rng.randi_range(0, TIPS.size() - 1)]
	_loading.modulate.a = 0.0
	_loading.show()
	_runner.play(&"walk_right")
	_card.pivot_offset = _card.size * 0.5
	_card.scale = Vector2(0.85, 0.85)
	_kill_loading_tween()
	_loading_tween = create_tween().set_parallel()
	_loading_tween.tween_property(_loading, "modulate:a", 1.0, 0.15)
	_loading_tween.tween_property(_card, "scale", Vector2.ONE, CARD_POP_SECONDS) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _cancel() -> void:
	if _cancellable:
		_cancellable = false
		cancel_requested.emit()


func _set_runner(character: String) -> void:
	var frames := UiArt.character_frames(character)
	if frames != null:
		_runner.sprite_frames = frames


func _set_shader(index: int) -> void:
	_material.shader = SHADERS[index]


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func _kill_loading_tween() -> void:
	if _loading_tween != null and _loading_tween.is_valid():
		_loading_tween.kill()
	_loading_tween = null


func _apply_palette() -> void:
	var palette := UiArt.palette
	for color_name: String in ["ink", "panel", "panel_light", "panel_dark", "yellow", "yellow_dark", "orange"]:
		_material.set_shader_parameter(color_name, palette.get(color_name))
	var pattern := _pattern.material as ShaderMaterial
	pattern.set_shader_parameter("background", palette.ink)
	pattern.set_shader_parameter("shade", palette.panel_dark)
	pattern.set_shader_parameter("light", palette.panel)
	var bar := _bar.material as ShaderMaterial
	bar.set_shader_parameter("off", palette.inset)
	bar.set_shader_parameter("head", palette.yellow)
	bar.set_shader_parameter("trail", palette.orange)
	bar.set_shader_parameter("ember", palette.orange_dark)


func _apply_sizes() -> void:
	_material.set_shader_parameter("rect_size", _cover.size)
	(_pattern.material as ShaderMaterial).set_shader_parameter("rect_size", _pattern.size)
	(_bar.material as ShaderMaterial).set_shader_parameter("rect_size", _bar.size)


func _set_progress(value: float) -> void:
	_material.set_shader_parameter("progress", value)
