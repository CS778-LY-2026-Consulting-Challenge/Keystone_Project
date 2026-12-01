extends Node
## Switches between the screens. For the walking skeleton (#70) it shows a
## temporary join screen, then the match view once the match starts.

const MATCH_SCENE := preload("res://match/match.tscn")
const TempJoinScreen := preload("res://main/temp_join_screen.gd")

var _join_screen: CanvasLayer
var _match_view: MatchView


func _ready() -> void:
	_join_screen = TempJoinScreen.new()
	add_child(_join_screen)
	Connection.message_received.connect(_on_message_received)
	Connection.status_changed.connect(_on_status_changed)


# Until #103 checks the server's messages, the walking skeleton trusts them as they arrive.
func _on_message_received(message: Dictionary) -> void:
	match message.get("type"):
		"joined":
			# The walking skeleton has nothing to load, so the player is ready straight away.
			Connection.send({"type": "client_ready", "ready": true})
		"match_start":
			_show_match(message)
		"snapshot":
			if _match_view != null:
				_match_view.apply_snapshot(message)


func _on_status_changed(status: Connection.Status) -> void:
	if status == Connection.Status.OFFLINE:
		_close_match()


func _show_match(match_start: Dictionary) -> void:
	_close_match()
	_match_view = MATCH_SCENE.instantiate()
	add_child(_match_view)
	_match_view.start_match(match_start, Connection.player_id)
	_join_screen.hide()


func _close_match() -> void:
	if _match_view != null:
		_match_view.queue_free()
		_match_view = null
	_join_screen.show()
