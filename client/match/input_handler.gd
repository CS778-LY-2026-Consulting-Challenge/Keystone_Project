extends Node
## Reads keyboard input during a match and sends it to the server (#98).
##
## Added as a child of MatchView from match.gd. Call start() when the match
## begins; the node is freed automatically when MatchView is freed.
##
## Multi-key priority: last-pressed-wins using an ordered stack (_dir_stack).
## Heartbeat: resends the held direction every second so the server does not
## clear it (the server times out after 2 seconds of no new accepted input).

const HEARTBEAT_SEC := 1.0
const ACTIONS: Array[String] = ["move_up", "move_down", "move_left", "move_right"]

var _dir_stack: Array[String] = []
var _in_match := false
var _heartbeat: Timer


func _ready() -> void:
	_heartbeat = Timer.new()
	_heartbeat.wait_time = HEARTBEAT_SEC
	_heartbeat.one_shot = false
	_heartbeat.timeout.connect(_on_heartbeat)
	add_child(_heartbeat)


## Call once the match_start message has been processed. Sends the current held
## direction immediately (or "none" if nothing is held / window is unfocused).
func start() -> void:
	_dir_stack.clear()
	_in_match = true
	Connection.send_input("none", false)


func _unhandled_input(event: InputEvent) -> void:
	if not _in_match:
		return
	if not (event is InputEventKey) or event.echo:
		return

	var changed := false

	for action in ACTIONS:
		if event.is_action(action):
			var dir := _action_to_move(action)
			if event.pressed:
				if dir not in _dir_stack:
					_dir_stack.append(dir)
					changed = true
			else:
				if dir in _dir_stack:
					_dir_stack.erase(dir)
					changed = true

	var bomb_pressed := false
	if event.is_action("place_bomb") and event.pressed:
		bomb_pressed = true
		changed = true

	if changed:
		Connection.send_input(_current_move(), bomb_pressed)
		if _dir_stack.is_empty():
			_heartbeat.stop()
		else:
			_heartbeat.start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and _in_match:
		_dir_stack.clear()
		_heartbeat.stop()
		Connection.send_input("none", false)


func _on_heartbeat() -> void:
	if _in_match:
		Connection.send_input(_current_move(), false)


func _current_move() -> String:
	if _dir_stack.is_empty():
		return "none"
	return _dir_stack.back()


static func _action_to_move(action: String) -> String:
	match action:
		"move_up": return "up"
		"move_down": return "down"
		"move_left": return "left"
		"move_right": return "right"
	return "none"
