extends Node
## Reads keyboard input during a match and sends it to the server (#98).
##
## Added as a child of MatchView from match.gd. Call start() when the match
## begins and stop() when it ends. The node is freed automatically when
## MatchView is freed.
##
## Multi-key priority: the last pressed key that is still held wins. Each
## physical key is tracked on its own (_held_keys), so W and ↑ both count as
## "up" but keep their own place in the press order.
## Heartbeat: resends the held direction every second so the server does not
## clear it (the server times out after 2 seconds of no new accepted input).
## Free movement (#363): each input also carries move2, the newest held key on
## the other axis, and the tick the prediction files it under (set_free_movement()).

const HEARTBEAT_SEC := 1.0
const ACTIONS: Array[String] = ["move_up", "move_down", "move_left", "move_right"]
## Sets off all your bombs when you have the remote power-up (#145). A physical key, so project.godot keeps its input map.
const DETONATE_KEY := KEY_E
## Lobs a bomb when you have the throw glove power-up (#319). A physical key, so project.godot keeps its input map.
const THROW_BOMB_KEY := KEY_F
## Uses your class skill (#430). A physical key, so project.godot keeps its input map.
const SKILL_KEY := KEY_Q

## True while your class skill holds you still (#430): in the pot, riding, or while your head flies. The keys stay held
## but send "none", so the prediction stands still with the server; letting go of the skill sends them again.
var _frozen := false

## Held direction keys: physical keycode -> direction, oldest press first.
## Dictionaries keep insertion order, so the last entry is the newest press.
var _held_keys: Dictionary[int, String] = {}
var _in_match := false
var _pending_start := false
var _sample_held_on_start := true
## Set by hold(): start() waits for release() before it reads the keys.
var _held_back := false
var _heartbeat: Timer
## Set by set_free_movement(): free movement is on, and the Callable gives each input's tick.
var _free_movement := false
var _file_tick: Callable = Callable()

## Emitted with each input sent to the server. Checks listen to it.
signal input_sent(move: String, place_bomb: bool, detonate: bool, throw_bomb: bool)
## Emitted with each input's direction and sequence number, for movement prediction (local_predictor.gd). seq is 0
## when the input could not be sent.
signal move_input_changed(move: String, seq: int)
## Free movement only (#363): emitted with every input sent, heartbeats too. tick is the tick sent with it, or -1 when
## none was (the heartbeat, used on the server's next tick), and seq is 0 when the input could not be sent.
signal free_input_sent(move: String, move2: String, place_bomb: bool, seq: int, tick: int)
## Emitted when Q sends a class skill press (#430).
signal skill_sent


func _ready() -> void:
	_heartbeat = Timer.new()
	_heartbeat.wait_time = HEARTBEAT_SEC
	_heartbeat.one_shot = false
	_heartbeat.timeout.connect(_on_heartbeat)
	add_child(_heartbeat)
	Connection.match_input_suspended.connect(_clear_held_input)


## Turns free movement on or off for the match (#363). file_tick(move, move2) returns the tick to send with an input,
## or -1 to leave it out. Call before start().
func set_free_movement(enabled: bool, file_tick: Callable = Callable()) -> void:
	_free_movement = enabled
	_file_tick = file_tick if enabled else Callable()


## Call once the match_start message has been processed. Defers key sampling
## to the next idle frame so the join screen has already lost focus.
func start(sample_held: bool = true) -> void:
	_held_keys.clear()
	# A ghost return can supersede a pending match start in the same frame.
	# Use the latest request so the ghost never inherits held lobby keys.
	_sample_held_on_start = sample_held
	if _pending_start:
		return
	_pending_start = true
	_start_input.call_deferred()


## Freezes or frees your movement for your class skill (#430).
func set_frozen(frozen: bool) -> void:
	if frozen == _frozen:
		return
	_frozen = frozen
	if _in_match:
		_send_current(false)


func is_frozen() -> bool:
	return _frozen


## Call before start() while something over the match takes the keys, such as the screen transition
## (main.gd). start() then waits for release() to read the held keys, so a key let go in between, which
## this handler never hears, does not stay held.
func hold() -> void:
	_held_back = true


## Ends hold(), and runs a start() that waited for it.
func release() -> void:
	if not _held_back:
		return
	_held_back = false
	if _pending_start:
		_start_input()


## Stops accepting input and cancels the heartbeat. Call when the match ends
## but MatchView has not been freed yet (e.g. a results screen is shown).
## Also cancels a start() whose deferred sampling has not run yet.
func stop() -> void:
	_pending_start = false
	_in_match = false
	_held_keys.clear()
	_heartbeat.stop()


## Temporarily stops accepting input and sends "none" so the server halts
## movement immediately (e.g. while an in-match menu is open). Call start() to resume.
func suspend() -> void:
	_clear_held_input()
	stop()


## Reads already-held direction keys and sends the initial input to the server.
## Runs one idle frame after start(), after the join screen is hidden, or at
## release() if held back then.
## Sets _in_match here (not in start()) to avoid a race where keys pressed
## between start() and this callback corrupt the press order.
func _start_input() -> void:
	if not _pending_start or _held_back:
		return
	_pending_start = false
	var window := get_window()
	# Leaving or replacing the match can detach the handler before this callback runs.
	if window == null or is_queued_for_deletion():
		return
	_in_match = true
	# On desktop, skip sampling if the window lost focus (keys may be stale).
	# On web, has_focus() always returns true (Godot does not track page focus
	# in its Input state), so a key held when focus left during the lobby may
	# still read as pressed here. That is rare and pressing the key again fixes
	# it, so this is acceptable for now.
	if _sample_held_on_start and window.has_focus():
		for action in ACTIONS:
			var dir := _action_to_move(action)
			for event in InputMap.action_get_events(action):
				var key := event as InputEventKey
				if key != null and Input.is_physical_key_pressed(key.physical_keycode):
					_held_keys[key.physical_keycode] = dir
	_send_current(false)


func _unhandled_input(event: InputEvent) -> void:
	if not _in_match:
		return
	var key := event as InputEventKey
	if key == null or key.echo:
		return
	# Ignore key presses with modifiers (Ctrl+W, Cmd+A, Alt+arrows, etc.).
	# Always handle releases, so a direction released while a modifier is
	# held does not stay stuck.
	if key.pressed and (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
		return

	var changed := false

	for action in ACTIONS:
		if key.is_action(action):
			var code := key.physical_keycode
			if key.pressed:
				# Re-insert so this key becomes the newest press.
				_held_keys.erase(code)
				_held_keys[code] = _action_to_move(action)
				changed = true
			elif _held_keys.erase(code):
				changed = true

	var bomb_pressed := key.pressed and key.is_action("place_bomb")
	var detonate_pressed := key.pressed and key.physical_keycode == DETONATE_KEY
	var throw_pressed := key.pressed and key.physical_keycode == THROW_BOMB_KEY
	var skill_pressed := key.pressed and not key.echo and key.physical_keycode == SKILL_KEY
	if changed or bomb_pressed or detonate_pressed or throw_pressed or skill_pressed:
		_send_current(bomb_pressed, detonate_pressed, throw_pressed, skill_pressed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_clear_held_input()


func _clear_held_input() -> void:
	if _in_match:
		_held_keys.clear()
		_send_current(false)


func _on_heartbeat() -> void:
	if _in_match:
		var move := _current_move()
		var seq := _dispatch_input(move, false, false, false, true)
		move_input_changed.emit(move, seq)


## Sends the current direction and starts or stops the heartbeat to match.
func _send_current(place_bomb: bool, detonate := false, throw_bomb := false, skill := false) -> void:
	var move := _current_move()
	var seq := _dispatch_input(move, place_bomb, detonate, throw_bomb, false, skill)
	if skill and seq > 0:
		skill_sent.emit()
	input_sent.emit(move, place_bomb, detonate, throw_bomb)
	move_input_changed.emit(move, seq)
	if _held_keys.is_empty():
		_heartbeat.stop()
	else:
		_heartbeat.start()


## Sends one input. Returns its sequence number, or 0 if it could not be sent. With free movement the input carries
## move2 and, except for the heartbeat, the tick the prediction files it under. The heartbeat goes without one: it
## changes nothing, and the tick the server uses it in measures the lead.
func _dispatch_input(
		move: String, place_bomb: bool, detonate: bool, throw_bomb: bool, heartbeat := false, skill := false
) -> int:
	if not _free_movement:
		var sent := Connection.send_input(move, place_bomb, detonate, throw_bomb, "", -1, skill)
		return Connection.get_input_seq() if sent else 0
	var move2 := _current_move2()
	var tick := -1
	if not heartbeat and _file_tick.is_valid():
		tick = int(_file_tick.call(move, move2))
	var sent := Connection.send_input(move, place_bomb, detonate, throw_bomb, move2, tick, skill)
	var seq := Connection.get_input_seq() if sent else 0
	free_input_sent.emit(move, move2, place_bomb, seq, tick)
	return seq


## The newest held key that is still held: Last-Key-Wins.
func _current_move() -> String:
	if _held_keys.is_empty() or _frozen:
		return "none"
	return _held_keys.values().back()


## The newest held key on the other axis from _current_move(), or "none".
func _current_move2() -> String:
	if _frozen:
		return "none"
	var move := _current_move()
	var keys := _held_keys.values()
	for i in range(keys.size() - 1, -1, -1):
		var other: String = keys[i]
		if _is_vertical(other) != _is_vertical(move):
			return other
	return "none"


static func _is_vertical(move: String) -> bool:
	return move == "up" or move == "down"


static func _action_to_move(action: String) -> String:
	match action:
		"move_up": return "up"
		"move_down": return "down"
		"move_left": return "left"
		"move_right": return "right"
	return "none"
