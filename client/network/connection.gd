extends Node
## The connection to the game server (#96). Runs as the autoload `Connection`.
##
## Call create_room() or join_room() when the player enters the lobby. That opens
## the WebSocket and sends the request. If the connection drops in the lobby, this
## script reconnects and joins the same room again. A drop during a match ends the
## connection, because protocol v0 has no way back into a running match yet.
##
## Valid server messages arrive through message_received as Dictionaries.

## Emitted when status changes. When it becomes OFFLINE, stop_reason says why.
signal status_changed(new_status: Status)
## Emitted for recognized server messages after field validation and integer decoding.
signal message_received(message: Dictionary)

enum Status {
	OFFLINE, ## Not connected and not trying to connect.
	CONNECTING, ## Opening the connection and waiting for `joined`.
	ONLINE, ## In a room.
	RECONNECTING, ## Lost the connection in the lobby and trying to get back into the room.
}

enum StopReason {
	NONE,
	LEFT, ## leave() was called.
	JOIN_FAILED, ## The server refused create_room or join_room. error_code says why.
	REJOIN_FAILED, ## Reconnected, but could not get back into the room. error_code says why.
	LOST_IN_MATCH, ## The connection dropped during a match.
	REFUSED, ## The server closed the connection with 1007, 1008 or 1009.
	FATAL_ERROR, ## The server sent a fatal error or an unsupported protocol version.
}

const LIVE_URL := "wss://cs778.gaoharry.com/ws"
const PROTOCOL_VERSION := 0
const ProtocolV0 := preload("res://network/protocol_v0.gd")
## A full 99-player snapshot uses about 8 KiB. Leave room for queued snapshots on the web.
const INBOUND_BUFFER_BYTES := 512 * 1024
## Protocol v0: after these close codes the client waits for the player to try again.
const NO_RETRY_CLOSE_CODES := [1007, 1008, 1009]
## Reconnect delays are 1, 2, 4 and 8 seconds, then 10 seconds, each varied by ±25%.
const RETRY_BASE_SEC := 1.0
const RETRY_MAX_SEC := 10.0
## Each attempt must get `joined` within this time. Otherwise the client closes it and tries again.
const ATTEMPT_TIMEOUT_MSEC := 10000
## The server sends 20 snapshots a second during a match, so this much silence means the connection is dead.
const MATCH_SILENCE_LIMIT_MSEC := 10000

## Set with the command-line argument `--server-url=ws://localhost:3000/ws`.
var server_url := LIVE_URL
var status := Status.OFFLINE
var stop_reason := StopReason.NONE
## The `code` of the error that stopped the connection, for example "ROOM_NOT_FOUND".
var error_code := ""
## From the latest `joined`. It changes when the client rejoins after a reconnect.
var player_id := 0
var invite_code := ""
var invite_url := ""

var _socket: WebSocketPeer
var _socket_opened_msec := 0
var _request_sent := false
var _joined_on_socket := false
var _create_new_room := false
var _display_name := ""
var _in_room := false
var _room_id := ""
var _match_id := ""
var _match_size := Vector2i.ZERO
var _next_request_id := 1
var _pending_request_id := 0
var _input_seq := 0
var _retry_count := 0
var _retry_at_msec := -1
var _last_message_msec := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	server_url = _server_url_from_command_line()


## Reads the invite from a web link. Native builds can still use the code field.
static func invite_code_from_page() -> String:
	if not OS.has_feature("web"):
		return ""
	var location := JavaScriptBridge.get_interface("location")
	if location == null:
		return ""
	var query := str(location.search).trim_prefix("?")
	for param in query.split("&", false):
		var pair := param.split("=", true, 1)
		if pair.size() == 2 and pair[0] == "invite":
			var code := pair[1].replace("+", " ").uri_decode().strip_edges()
			if RegEx.create_from_string("^[A-Za-z0-9]{6}\\z").search(code) != null:
				return code.to_upper()
			return ""
	return ""


## Opens the connection and creates a room. The reply arrives as `joined` or `error`.
func create_room(display_name: String) -> void:
	_start(display_name, "", true)


## Opens the connection and joins the room with this invite code.
func join_room(code: String, display_name: String) -> void:
	_start(display_name, code, false)


## Closes the connection and stops reconnecting.
func leave() -> void:
	if status != Status.OFFLINE:
		_stop(StopReason.LEFT)


## Sends one message and adds `v`. Returns false if the connection is not open.
func send(message: Dictionary) -> bool:
	if _socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var data := message.duplicate()
	data["v"] = PROTOCOL_VERSION
	return _socket.send_text(JSON.stringify(data)) == OK


## Sends an `input` message with the next `seq`. `seq` starts at 1 on each connection.
func send_input(move: String, place_bomb: bool) -> bool:
	if _socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	_input_seq += 1
	return send({"type": "input", "seq": _input_seq, "move": move, "placeBomb": place_bomb})


func _process(_delta: float) -> void:
	if _retry_at_msec >= 0 and Time.get_ticks_msec() >= _retry_at_msec:
		_open_socket()
	if _socket == null:
		return

	var socket := _socket
	socket.poll()
	# Read packets in every state: an error and the close after it can arrive in the same poll.
	# The web build keeps those packets after the close. The desktop build drops them (Godot 4.7).
	while _socket == socket and socket.get_available_packet_count() > 0:
		var packet := socket.get_packet()
		if socket.was_string_packet():
			_handle_text(packet.get_string_from_utf8())
		else:
			push_warning("Connection: ignored a binary message.")
	if _socket != socket:
		return # A message stopped or replaced the connection.

	var state := socket.get_ready_state()
	var now := Time.get_ticks_msec()
	if state == WebSocketPeer.STATE_CLOSED:
		_socket = null
		_on_closed(socket.get_close_code())
	elif not _joined_on_socket and now - _socket_opened_msec > ATTEMPT_TIMEOUT_MSEC:
		# No `joined` yet: the server or the network is not answering.
		_close_socket()
		_on_closed(-1)
	elif state == WebSocketPeer.STATE_OPEN:
		if not _request_sent:
			_send_room_request()
		elif not _match_id.is_empty() and now - _last_message_msec > MATCH_SILENCE_LIMIT_MSEC:
			_stop(StopReason.LOST_IN_MATCH)


func _start(display_name: String, code: String, create_new_room: bool) -> void:
	if status == Status.ONLINE or status == Status.RECONNECTING:
		push_error("Connection: already in a room. Call leave() first.")
		return
	_close_socket()
	_display_name = display_name
	invite_code = code
	invite_url = ""
	_create_new_room = create_new_room
	player_id = 0
	error_code = ""
	stop_reason = StopReason.NONE
	_in_room = false
	_room_id = ""
	_match_id = ""
	_retry_count = 0
	_set_status(Status.CONNECTING)
	_open_socket()


func _open_socket() -> void:
	_retry_at_msec = -1
	_request_sent = false
	_joined_on_socket = false
	_pending_request_id = 0
	_input_seq = 0
	_socket = WebSocketPeer.new()
	_socket.inbound_buffer_size = INBOUND_BUFFER_BYTES
	_socket_opened_msec = Time.get_ticks_msec()
	var err := _socket.connect_to_url(server_url)
	if err != OK:
		push_warning("Connection: could not open %s (error %d)." % [server_url, err])
		_socket = null
		_schedule_retry()


## Creates a room or joins one. After the first `joined` it always joins, so a reconnect goes back to the same room.
func _send_room_request() -> void:
	_request_sent = true
	_pending_request_id = _next_request_id
	_next_request_id += 1
	var message := {"requestId": _pending_request_id, "displayName": _display_name}
	if _create_new_room:
		message["type"] = "create_room"
	else:
		message["type"] = "join_room"
		message["inviteCode"] = invite_code
	send(message)


func _handle_text(text: String) -> void:
	var message: Variant = JSON.parse_string(text)
	if not (message is Dictionary):
		push_warning("Connection: ignored a message that is not a JSON object.")
		return
	var version: Variant = message.get("v")
	if not ProtocolV0.is_safe_int(version):
		push_warning("Connection: ignored a message without a valid `v`.")
		return
	if version != PROTOCOL_VERSION:
		push_error("Connection: the server uses protocol version %s. This build needs %d." % [version, PROTOCOL_VERSION])
		error_code = "UNSUPPORTED_VERSION"
		_stop(StopReason.FATAL_ERROR)
		return

	if not ProtocolV0.decode_fields(message, _match_size):
		return
	var type: String = message.type
	match type:
		"joined":
			if not _is_reply_to_request(message):
				return
			_on_joined(message)
		"lobby_state":
			if not _joined_on_socket or message.roomId != _room_id or not _match_id.is_empty():
				return
		"match_start":
			if not _joined_on_socket or not _match_id.is_empty():
				return
			if not message.roster.any(func(player: Dictionary) -> bool: return player.playerId == player_id):
				return
			_match_id = message.matchId
			_match_size = Vector2i(message.map.width, message.map.height)
		"snapshot":
			if message.matchId != _match_id:
				return
	_last_message_msec = Time.get_ticks_msec()
	message_received.emit(message)
	if type == "error":
		_on_error(message)


func _on_joined(message: Dictionary) -> void:
	_pending_request_id = 0
	player_id = message.playerId
	_room_id = message.roomId
	invite_code = message.inviteCode
	invite_url = _invite_link(message.inviteUrl)
	_joined_on_socket = true
	_create_new_room = false
	_in_room = true
	_retry_count = 0
	_set_status(Status.ONLINE)


func _invite_link(fallback: String) -> String:
	if not OS.has_feature("web") or invite_code.is_empty():
		return fallback
	var location := JavaScriptBridge.get_interface("location")
	if location == null or str(location.protocol) not in ["http:", "https:"]:
		return fallback
	var url: JavaScriptObject = JavaScriptBridge.create_object("URL", str(location.href))
	if url == null:
		return fallback
	url.searchParams.set("invite", invite_code)
	url.hash = ""
	return str(url.href)


func _on_error(message: Dictionary) -> void:
	if message.get("fatal") == true:
		error_code = str(message.get("code", ""))
		_stop(StopReason.FATAL_ERROR)
	elif _is_reply_to_request(message):
		error_code = str(message.get("code", ""))
		_stop(StopReason.REJOIN_FAILED if status == Status.RECONNECTING else StopReason.JOIN_FAILED)


func _is_reply_to_request(message: Dictionary) -> bool:
	return _pending_request_id > 0 and message.get("requestId", 0) == _pending_request_id


func _on_closed(code: int) -> void:
	if code in NO_RETRY_CLOSE_CODES:
		_stop(StopReason.REFUSED)
	elif not _match_id.is_empty():
		_stop(StopReason.LOST_IN_MATCH)
	else:
		if _in_room:
			_set_status(Status.RECONNECTING)
		_schedule_retry()


func _schedule_retry() -> void:
	var delay := minf(RETRY_BASE_SEC * pow(2.0, _retry_count), RETRY_MAX_SEC)
	# Spread out clients that dropped together, for example when the server restarts.
	delay *= randf_range(0.75, 1.25)
	_retry_count += 1
	_retry_at_msec = Time.get_ticks_msec() + int(delay * 1000.0)


func _stop(reason: StopReason) -> void:
	_close_socket()
	_retry_at_msec = -1
	_in_room = false
	_room_id = ""
	_match_id = ""
	stop_reason = reason
	_set_status(Status.OFFLINE)


func _close_socket() -> void:
	if _socket != null:
		_socket.close()
		_socket = null


func _set_status(new_status: Status) -> void:
	if status == new_status:
		return
	status = new_status
	status_changed.emit(new_status)


func _server_url_from_command_line() -> String:
	for arg in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		var url := arg.trim_prefix("--server-url=")
		if arg.begins_with("--server-url=") and not url.is_empty():
			return url
	return LIVE_URL
