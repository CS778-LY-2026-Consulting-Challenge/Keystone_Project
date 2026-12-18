extends Node
## The connection to the game server (#96). Runs as the autoload `Connection`.
##
## Call create_room() or join_room() when the player enters the lobby. That opens
## the WebSocket and sends the request. If the connection drops in the lobby, this
## script rejoins the room and asks for the player's last squad. Binary matches can
## resume with their server-issued token.
##
## Decoded server messages arrive through message_received as Dictionaries.

## Emitted when status changes. When it becomes OFFLINE, stop_reason says why.
signal status_changed(new_status: Status)
## Emitted whenever the server accepts create_room, join_room, find_match or play_again and enters a lobby.
signal room_joined
## Emitted whenever a validated `queue_status` arrives for the active `find_match` request (#373).
signal queue_status_changed(queue_status: Dictionary)
## Carries control messages and, when no batch listener is connected, individual snapshots.
signal message_received(message: Dictionary)
## In tick order, once per socket drain or before changing match or connection.
signal snapshots_received(snapshots: Array[Dictionary])
signal match_input_suspended
## Emitted with true when no message has arrived for STALL_NOTICE_MSEC during an active match, and with false
## when one arrives again or the match ends or is left. The screen shows a reconnecting notice in between (#114).
signal match_stalled_changed(stalled: bool)
## Emitted while the visible match waits for a full-map snapshot after focus or reconnect (#148).
signal match_resyncing_changed(resyncing: bool)

enum Status {
	OFFLINE, ## Not connected and not trying to connect.
	CONNECTING, ## Opening the connection and waiting for `joined`.
	QUEUEING, ## Waiting in the matchmaking queue for a match (#373).
	ONLINE, ## In a room.
	RECONNECTING, ## Lost the connection in the lobby and trying to get back into the room.
}

enum StopReason {
	NONE,
	LEFT, ## leave() or cancel_matchmaking() was called.
	JOIN_FAILED, ## The server refused create_room, join_room or find_match. error_code says why.
	REJOIN_FAILED, ## Reconnected, but could not get back into the room. error_code says why.
	MATCHMAKING_LOST, ## The connection dropped or timed out while searching for a match.
	LOST_IN_MATCH, ## The connection dropped during a match.
	REFUSED, ## The server closed the connection with 1007, 1008 or 1009.
	FATAL_ERROR, ## The server sent a fatal error or an unsupported protocol version.
}

const LIVE_URL := "wss://cs778.gaoharry.com/ws"
const PLAYTEST_ROOM := "playtest"
const PROTOCOL_VERSION := 0
const ProtocolV0 := preload("res://network/protocol_v0.gd")
const SnapshotCodec := preload("res://network/snapshot_codec.gd")
## Opts into binary free-movement snapshots (version 8 or version 9 with freeMove bit, #363).
const REQUEST_FREE_MOVEMENT := true
const ACK_INTERVAL_MSEC := 150
const SYNC_INTERVAL_MSEC := 750
const RESUME_WINDOW_MSEC := 30000
const MATCH_REPLACED_CLOSE_CODE := 4000
const MATCH_LEFT_CLOSE_CODE := 4001
## Sent by the server when the outgoing send buffer overflows (#445). Not in NO_RETRY_CLOSE_CODES, so the client reconnects.
const OVERLOADED_CLOSE_CODE := 4002
const LEAVE_CLOSE_TIMEOUT_MSEC := 1000
## While a web tab is hidden, room updates can queue ahead of match_start. Keep room for
## a full 99-player join burst, the countdown and the first snapshots until frames resume.
const INBOUND_BUFFER_BYTES := 4 * 1024 * 1024
## Protocol v0: after these close codes the client waits for the player to try again.
const NO_RETRY_CLOSE_CODES := [1007, 1008, 1009]
## Reconnect delays are 1, 2, 4 and 8 seconds, then 10 seconds, each varied by ±25%.
const RETRY_BASE_SEC := 1.0
const RETRY_MAX_SEC := 10.0
## Each attempt must get `joined` (or the first `queue_status`) within this time. Otherwise the client closes it.
const ATTEMPT_TIMEOUT_MSEC := 10000
## While queued, the server sends `queue_status` each second as the timer ticks. This much silence means the connection died.
const QUEUE_SILENCE_LIMIT_MSEC := 10000
## The server sends 20 snapshots a second during a match, so this much silence means the connection is dead.
const MATCH_SILENCE_LIMIT_MSEC := 10000
## This much silence during a match shows the reconnecting notice. Snapshots normally arrive every 50 ms.
const STALL_NOTICE_MSEC := 1000
## A fast recovery can arrive in the same frame as the notice would first draw.
const RESYNC_NOTICE_MIN_MSEC := 250

## Set with the command-line argument `--server-url=ws://localhost:3000/ws`.
var server_url := LIVE_URL
var status := Status.OFFLINE
var stop_reason := StopReason.NONE
## The `code` of the error that stopped the connection, for example "ROOM_NOT_FOUND".
var error_code := ""
## From the latest `joined`. It changes when the client rejoins after a reconnect.
var player_id := 0
## The player's squad from the latest `joined` or `lobby_state`. A rejoin asks for this squad again.
var squad_id := 0
var invite_code := ""
var invite_url := ""
## True while joining, waiting in, or playing in the shared playtest room (#417).
var is_playtest := false
## What match_stalled_changed last reported.
var match_stalled := false
var match_resyncing := false
## Latest validated `queue_status` while searching for a match (#373).
var queue_status: Dictionary = {}

var _socket: WebSocketPeer
var _socket_opened_msec := 0
var _request_sent := false
var _joined_on_socket := false
var _create_new_room := false
var _join_playtest := false
var _finding_match := false
var _in_queue := false
var _cancel_matchmaking_pending := false
var _cancel_sent_msec := 0
var _display_name := ""
## The character picked on the start screen, or "" for a random one each match (#236).
var _character := ""
var _in_room := false
var _in_match := false
var _match_finished := false
var _next_request_id := 1
var _pending_request_id := 0
var _play_again_pending := false
var _play_again_sent_msec := 0
var _input_seq := 0
var _retry_count := 0
var _retry_at_msec := -1
var _last_message_msec := 0
## Until this time the match is in its start countdown (match_start.startCountdownMs), when the server sends no
## snapshots. The stall notice and the silence checks count from here. Each match_start sets it.
var _quiet_until_msec := 0
var _match_id := ""
var _client_samples := false
var _sample_sent_msec := -1
var _next_sample_msec := 0
var _fps_min := 1000
var _fps_ready_msec := -1
var _low_fps_msec := 0
var _max_frame_msec := 0
var _frame_snapshots := 0
var _max_snapshots_per_frame := 0
var _draining_packets := false
var _drained_snapshots: Array[Dictionary] = []
var _queued_full_map := false
var _pending_sample_pong: Dictionary = {}
var _pending_sample_ping := -1
var _last_frame_msec := -1
var _last_snapshot_msec := -1
var _last_sample_tick := -1
var _max_snapshot_gap := 0
var _last_socket_msec := -1
var _max_socket_gap := 0
var _skipped_ticks := 0
var _received_snapshots := 0
var _match_map_size := Vector2i.ZERO
var _last_json_snapshot_tick := -1
var _match_roster: Array[Dictionary] = []
var _ghost_controls := false
var _ghost_state_tick := -1
var _ghost_states: Dictionary = {}
## Binary version 9 (#366) leaves out what the client already has: SnapshotCodec.keep_aoi_entities() keeps it here
## between snapshots. Reset for each match and connection.
var _aoi_kept: Dictionary = {}
## The local player's squad in the current match, for the version 9 squadmates.
var _match_squad_id := 0
## The player the spectator view follows, sent to the server for version 9 snapshots (#366). 0 for none.
var _watched_player_id := 0
## Latest personal totals from a validated combat_stats message for this match.
## Start and resume both reset this cache so the next snapshot uses the server's baseline.
var _combat_stats_tick := -1
var _combat_stats: Dictionary = {}
var _spectator_stats_tick := -1
var _spectator_stats: Dictionary = {}
var _tick_rate_hz := 20
var _resume_token := ""
var _resume_deadline_msec := 0
var _last_applied_tick := -1
var _last_ack_tick := -1
var _last_ack_msec := 0
var _last_sync_msec := -SYNC_INTERVAL_MSEC
var _waiting_for_full_map := false
var _resync_notice_until_msec := 0
var _page_visible := true
var _visibility_callback: JavaScriptObject


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	server_url = _server_url_from_command_line()
	if OS.has_feature("web"):
		var document := JavaScriptBridge.get_interface("document")
		if document != null:
			_page_visible = not bool(document.hidden)
			_visibility_callback = JavaScriptBridge.create_callback(_on_visibility_changed)
			document.addEventListener("visibilitychange", _visibility_callback)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and not OS.has_feature("web"):
		_resync_after_focus()


func _on_visibility_changed(_args: Array) -> void:
	var document := JavaScriptBridge.get_interface("document")
	_set_page_visible(not bool(document.hidden))


func _set_page_visible(visible: bool) -> void:
	_page_visible = visible
	_sample_sent_msec = -1
	_pending_sample_pong = {}
	_pending_sample_ping = -1
	_frame_snapshots = 0
	_last_frame_msec = -1
	_last_snapshot_msec = -1
	_last_socket_msec = -1
	_last_sample_tick = -1
	if _page_visible:
		# The first Godot FPS update can include the hidden interval. Allow a
		# second update before sampling frames or sending an overdue ping.
		_fps_ready_msec = Time.get_ticks_msec() + 2100
		_resync_after_focus()
	elif _in_match:
		match_input_suspended.emit()
	_update_match_resyncing()
	_update_match_stalled()


func _resync_after_focus() -> void:
	if not _in_match or not _joined_on_socket:
		return
	if not _match_finished and not _resume_token.is_empty():
		_drain_socket_packets(true)
	if not _in_match or not _joined_on_socket:
		return
	_last_message_msec = Time.get_ticks_msec()
	_update_match_stalled()
	if not _match_finished and not _resume_token.is_empty():
		_set_waiting_for_full_map(true)
		_request_snapshot(true, true)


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


## Parses a fixed room query parameter (such as `?room=playtest`).
static func parse_room_from_query(query: String) -> String:
	for param in query.trim_prefix("?").split("&", false):
		var pair := param.split("=", true, 1)
		if pair.size() == 2 and pair[0] == "room":
			var slug := pair[1].replace("+", " ").uri_decode().strip_edges().to_lower()
			return PLAYTEST_ROOM if slug == PLAYTEST_ROOM else ""
	return ""


## True when a page query string selects the fixed playtest link (`?room=playtest`, #417).
static func is_playtest_query(query: String) -> bool:
	return parse_room_from_query(query) == PLAYTEST_ROOM


## Reads a fixed room slug (such as `?room=playtest`) from a web link or `--room=` launch argument.
static func room_from_page() -> String:
	if OS.has_feature("web"):
		var location := JavaScriptBridge.get_interface("location")
		if location != null:
			return parse_room_from_query(str(location.search))
		return ""
	for arg in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if arg.begins_with("--room="):
			var slug := arg.trim_prefix("--room=").strip_edges().to_lower()
			return PLAYTEST_ROOM if slug == PLAYTEST_ROOM else ""
	return ""


## Opens the connection and creates a room. The reply arrives as `joined` or `error`.
## `character` is the look picked on the start screen; "" lets the server pick one at random.
func create_room(display_name: String, character := "") -> void:
	_start(display_name, "", true, character, false, false)


## Opens the connection and joins the room with this invite code.
func join_room(code: String, display_name: String, character := "") -> void:
	_start(display_name, code, false, character, false, false)


## Opens the connection and joins the solo matchmaking queue (#373).
func find_match(display_name: String, character := "") -> void:
	_start(display_name, "", false, character, false, true)


## Cancels an active matchmaking queue search cleanly, or closes the connection if not yet queued.
func cancel_matchmaking() -> void:
	if not _finding_match or status != Status.QUEUEING:
		leave()
		return
	if _cancel_matchmaking_pending:
		return
	if _socket != null and _socket.get_ready_state() == WebSocketPeer.STATE_OPEN and _request_sent:
		_cancel_matchmaking_pending = true
		_cancel_sent_msec = Time.get_ticks_msec()
		if send({"type": "cancel_matchmaking"}):
			return
		_cancel_matchmaking_pending = false
		_cancel_sent_msec = 0
	_stop(StopReason.LEFT)


## Opens the connection and joins or creates the shared playtest lobby (#417).
func join_playtest(display_name: String, character := "") -> void:
	_start(display_name, "", false, character, true, false)


## Closes the connection and stops reconnecting.
func leave() -> void:
	if status != Status.OFFLINE:
		_stop(StopReason.LEFT)

## Leave the match and move into a new play-again lobby on the same connection (#147).
## Falls back to opening a new room if the socket is already closed (e.g. on a finished results screen).
func play_again() -> void:
	if not _in_match or _play_again_pending:
		return
	match_input_suspended.emit()
	if _socket != null and _socket.get_ready_state() == WebSocketPeer.STATE_OPEN and _joined_on_socket:
		_pending_request_id = _next_request_id
		_next_request_id += 1
		_play_again_pending = true
		_play_again_sent_msec = Time.get_ticks_msec()
		if send({"type": "play_again", "requestId": _pending_request_id}):
			return
		_play_again_pending = false
		_pending_request_id = 0
		_play_again_sent_msec = 0
	_play_again_fallback()


func _play_again_fallback() -> void:
	var was_playtest := is_playtest
	leave()
	if was_playtest:
		join_playtest(_display_name, _character)
	else:
		create_room(_display_name, _character)


## Sends one message and adds `v`. Returns false if the connection is not open.
func send(message: Dictionary) -> bool:
	if _socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var data := message.duplicate()
	data["v"] = PROTOCOL_VERSION
	return _socket.send_text(JSON.stringify(data)) == OK


## Sends an `input` message with the next `seq`. `seq` starts at 1 on each connection. Optional fields (`detonate`,
## `throwBomb`, `move2`, `tick`, `skill`) are only included when set, so grid-mode messages and older servers stay
## unchanged.
func send_input(
		move: String, place_bomb: bool, detonate := false, throw_bomb := false,
		move2 := "", tick := -1, skill := false
) -> bool:
	if _socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	_input_seq += 1
	return send(ProtocolV0.build_input(_input_seq, move, place_bomb, detonate, throw_bomb, move2, tick, skill))


func get_input_seq() -> int:
	return _input_seq


func get_tick_rate_hz() -> int:
	return _tick_rate_hz


## Tells the server which player the spectator view follows, so version 9 snapshots carry what is near them (#366).
## Call it whenever the view switches. It sends only changes, and sends the player again after a resume. Until the
## first call, and once the player is knocked out, the server follows the first living squadmate, or else the first
## living player, by ID: the spectator view's default. 0 sends nothing.
func watch_player(target_player_id: int) -> void:
	if target_player_id == _watched_player_id:
		return
	_watched_player_id = target_player_id
	if target_player_id > 0 and _in_match:
		send({"type": "spectate_target", "targetPlayerId": target_player_id})


func _process(_delta: float) -> void:
	if _fps_ready_msec < 0:
		_fps_ready_msec = Time.get_ticks_msec() + 1100
	_update_match_resyncing()
	_update_match_stalled()
	if _resume_deadline_msec > 0 and Time.get_ticks_msec() >= _resume_deadline_msec:
		_stop(StopReason.LOST_IN_MATCH)
		return
	if _retry_at_msec >= 0 and Time.get_ticks_msec() >= _retry_at_msec:
		_open_socket()
	if _socket == null:
		return

	var socket := _socket
	if not _drain_socket_packets():
		return # A message stopped or replaced the connection.

	var state := socket.get_ready_state()
	var now := Time.get_ticks_msec()
	if state == WebSocketPeer.STATE_CLOSED:
		_socket = null
		_on_closed(socket.get_close_code())
	elif _finding_match and _cancel_matchmaking_pending and now - _cancel_sent_msec >= LEAVE_CLOSE_TIMEOUT_MSEC:
		_stop(StopReason.LEFT)
	elif not _joined_on_socket and _finding_match and _in_queue:
		if now - _last_message_msec > QUEUE_SILENCE_LIMIT_MSEC:
			_close_socket()
			_on_closed(-1)
	elif not _joined_on_socket and now - _socket_opened_msec > ATTEMPT_TIMEOUT_MSEC:
		# No `joined` (or first `queue_status`) yet: the server or the network is not answering.
		_close_socket()
		_on_closed(-1)
	elif state == WebSocketPeer.STATE_OPEN:
		if not _request_sent:
			_send_room_request()
		elif _play_again_pending and now - _play_again_sent_msec > ATTEMPT_TIMEOUT_MSEC:
			_play_again_pending = false
			_pending_request_id = 0
			_play_again_sent_msec = 0
			_play_again_fallback()
		elif _in_match and not _match_finished and _joined_on_socket and _page_visible:
			_sample_frame(now)
			if _silence_msec(now) > MATCH_SILENCE_LIMIT_MSEC:
				_close_socket()
				_on_closed(-1)
			elif not _resume_token.is_empty():
				if _silence_msec(now) > SYNC_INTERVAL_MSEC:
					_request_snapshot(false)
				if now - _last_ack_msec >= ACK_INTERVAL_MSEC:
					_ack_snapshot()


func _sample_frame(now: int) -> void:
	if not _client_samples or now < _fps_ready_msec or now < _quiet_until_msec:
		return
	var fps := clampi(roundi(Engine.get_frames_per_second()), 0, 1000)
	_fps_min = mini(_fps_min, fps)
	if _last_frame_msec >= 0:
		var frame_ms := maxi(0, now - _last_frame_msec)
		_max_frame_msec = maxi(_max_frame_msec, frame_ms)
		if fps < 30:
			_low_fps_msec += frame_ms
	_last_frame_msec = now
	if now >= _next_sample_msec:
		_next_sample_msec = now + 5000
		_sample_sent_msec = now
		send({"type": "sample_ping", "matchId": _match_id, "sentMs": now})


## Reduce the user agent locally. Only a fixed family label leaves the client.
static func _browser_family(agent: String) -> String:
	if "Edg/" in agent or "EdgA/" in agent or "EdgiOS/" in agent:
		return "edge"
	if "OPR/" in agent:
		return "opera"
	if "Firefox/" in agent or "FxiOS/" in agent:
		return "firefox"
	if "Chrome/" in agent or "CriOS/" in agent:
		return "chrome"
	if "Safari/" in agent:
		return "safari"
	return "other"


static func _display_metrics(scale: float, pixels: Vector2i) -> Dictionary:
	return {
		"dpr": roundf(clampf(scale, 0.25, 16.0) * 100.0) / 100.0,
		"canvasWidth": clampi(pixels.x, 1, 32768),
		"canvasHeight": clampi(pixels.y, 1, 32768),
	}


static func _sample_display() -> Dictionary:
	var scale := 1.0
	var pixels := DisplayServer.window_get_size()
	if OS.has_feature("web"):
		var window := JavaScriptBridge.get_interface("window")
		if window != null:
			var render_scale := 1.0
			if window.devicePixelRatio != null:
				render_scale = float(window.devicePixelRatio)
			if window.keystoneScreenPixelRatio != null:
				scale = float(window.keystoneScreenPixelRatio)
			else:
				scale = render_scale
			pixels = Vector2i(roundi(window.innerWidth * render_scale), roundi(window.innerHeight * render_scale))
		var document := JavaScriptBridge.get_interface("document")
		if document != null:
			var canvas: Variant = document.querySelector("canvas")
			if canvas != null:
				pixels = Vector2i(int(canvas.width), int(canvas.height))
	else:
		scale = DisplayServer.screen_get_scale()
	return _display_metrics(scale if scale > 0 else 1.0, pixels)


func _report_sample(message: Dictionary, measured_ping: int = -1) -> void:
	if not _client_samples or not _in_match or _match_finished or not _page_visible:
		return
	if message.matchId != _match_id or message.sentMs != _sample_sent_msec:
		return
	var sent_ms := _sample_sent_msec
	_sample_sent_msec = -1
	var ping := measured_ping if measured_ping >= 0 else maxi(0, Time.get_ticks_msec() - sent_ms)
	var size := DisplayServer.screen_get_size()
	var browser := "native"
	if OS.has_feature("web"):
		browser = _browser_family(str(JavaScriptBridge.get_interface("navigator").userAgent))
		var screen := JavaScriptBridge.get_interface("screen")
		size = Vector2i(int(screen.width), int(screen.height))
	var sample := {"type": "client_sample", "matchId": _match_id, "sentMs": sent_ms, "pingMs": mini(ping, 60000),
		"minFps": _fps_min, "lowFpsMs": mini(_low_fps_msec, 60000),
		"maxFrameMs": mini(_max_frame_msec, 60000),
		"maxSnapshotsPerFrame": mini(_max_snapshots_per_frame, 60000),
		"maxSocketGapMs": mini(_max_socket_gap, 60000),
		"maxSnapshotGapMs": mini(_max_snapshot_gap, 60000), "skippedTicks": mini(_skipped_ticks, 60000),
		"snapshots": mini(_received_snapshots, 60000),
		"fps": clampi(roundi(Engine.get_frames_per_second()), 0, 1000), "browser": browser,
		"width": clampi(size.x, 1, 32768), "height": clampi(size.y, 1, 32768)}
	sample.merge(_sample_display())
	if send(sample):
		_reset_sample_window()


func _reset_sample_window() -> void:
	_fps_min = 1000
	_low_fps_msec = 0
	_max_frame_msec = 0
	_frame_snapshots = 0
	_max_snapshots_per_frame = 0
	_max_snapshot_gap = 0
	_max_socket_gap = 0
	_skipped_ticks = 0
	_received_snapshots = 0


func _drain_socket_packets(drop_binary: bool = false) -> bool:
	_frame_snapshots = 0
	_pending_sample_pong = {}
	_pending_sample_ping = -1
	if _socket == null:
		return false
	var socket := _socket
	socket.poll()
	# All packets in this poll are already available. A slow synchronous listener
	# for the first one must not make the next one look late.
	var read_now := Time.get_ticks_msec()
	_draining_packets = true
	# Read packets in every state: an error and the close after it can arrive in the same poll.
	# The web build keeps those packets after the close. The desktop build drops them (Godot 4.7).
	while _socket == socket and socket.get_available_packet_count() > 0:
		var packet := socket.get_packet()
		if socket.was_string_packet():
			_handle_text(packet.get_string_from_utf8(), read_now)
		elif not drop_binary:
			_handle_binary(packet, read_now)
	_draining_packets = false
	_flush_snapshots()
	var still_same_socket := _socket == socket
	if still_same_socket and not _pending_sample_pong.is_empty():
		var pong := _pending_sample_pong
		var ping := _pending_sample_ping
		_pending_sample_pong = {}
		_pending_sample_ping = -1
		_report_sample(pong, ping)
	return still_same_socket


func _flush_snapshots() -> void:
	if _drained_snapshots.is_empty():
		return
	var batch := _drained_snapshots
	_drained_snapshots = []
	_queued_full_map = false
	snapshots_received.emit(batch)


func _deliver_snapshot(snapshot: Dictionary) -> void:
	if not snapshots_received.has_connections():
		message_received.emit(snapshot)
		return
	_drained_snapshots.append(snapshot)
	_queued_full_map = _queued_full_map or snapshot.has("fullTiles")
	if not _draining_packets:
		_flush_snapshots()


func _handle_binary(packet: PackedByteArray, read_now: int = Time.get_ticks_msec()) -> void:
	if _resume_token.is_empty() or not _page_visible:
		return
	var snapshot := SnapshotCodec.decode(packet, _match_roster, _match_map_size, _tick_rate_hz)
	if snapshot.is_empty():
		return
	# A retained squadmate record must never stand in for the recipient on the wire.
	if snapshot.get("aoi") == true and player_id > 0:
		var found_recipient := false
		for player: Dictionary in snapshot.players:
			if int(player.playerId) == player_id:
				found_recipient = true
				break
		if not found_recipient:
			return
	# A batch listener applies the earlier maps in order, after the drain.
	var needs_full_map := _waiting_for_full_map and not _queued_full_map
	var available_tick := _last_applied_tick
	if snapshots_received.has_connections():
		if not _drained_snapshots.is_empty():
			available_tick = int(_drained_snapshots.back().tick)
		var recovery: bool = needs_full_map and snapshot.has("fullTiles") and snapshot.tick == available_tick
		if snapshot.tick <= available_tick and not recovery:
			return
	if not snapshot.has("fullTiles") and (needs_full_map or int(snapshot.mapBaseTick) > available_tick):
		_request_snapshot(false, true)
		return
	_last_message_msec = Time.get_ticks_msec()
	snapshot["matchId"] = _match_id
	snapshot["elapsedMs"] = floori(int(snapshot.tick) * 1000.0 / _tick_rate_hz)
	_attach_match_state(snapshot, read_now)
	# Version 9 (#366): add back the knocked-out players, squadmates and explosions this client already has.
	SnapshotCodec.keep_aoi_entities(_aoi_kept, snapshot, _match_squad_id, snapshot.get("ghostStates", {}))
	if snapshot.has("result"):
		_match_finished = true
	_deliver_snapshot(snapshot)


## Called by the match screen after both the map and players have been applied.
func snapshot_applied(tick: int, full_map: bool, has_tile_changes: bool) -> void:
	_last_applied_tick = maxi(_last_applied_tick, tick)
	if full_map or has_tile_changes:
		_ack_snapshot()
	if _match_finished:
		_cancel_match_resync()
	elif _waiting_for_full_map and full_map:
		_waiting_for_full_map = false
		_update_match_stalled()
		_update_match_resyncing()


func _ack_snapshot() -> void:
	if _page_visible and _last_applied_tick > _last_ack_tick:
		if send({"type": "snapshot_ack", "tick": _last_applied_tick}):
			_last_ack_tick = _last_applied_tick
			_last_ack_msec = Time.get_ticks_msec()


func _request_snapshot(immediate: bool = true, full_map: bool = false) -> void:
	if not _in_match or _match_finished or not _joined_on_socket or _resume_token.is_empty() or not _page_visible:
		return
	var now := Time.get_ticks_msec()
	if not immediate and now - _last_sync_msec < SYNC_INTERVAL_MSEC:
		return
	# Ask for a full map while resyncing so buffered deltas from before focus or reconnect cannot pass for a catch-up.
	var applied := -1 if full_map or _waiting_for_full_map else _last_applied_tick
	if send({"type": "snapshot_sync", "tick": applied}):
		_last_sync_msec = now


func _start(display_name: String, code: String, create_new_room: bool, character: String, join_playtest_room := false, finding_match := false) -> void:
	if status == Status.ONLINE or status == Status.RECONNECTING or status == Status.QUEUEING:
		push_error("Connection: already in a room or queue. Call leave() or cancel_matchmaking() first.")
		return
	_close_socket()
	_display_name = display_name
	_character = character
	invite_code = code
	invite_url = ""
	is_playtest = join_playtest_room
	_create_new_room = create_new_room
	_join_playtest = join_playtest_room
	_finding_match = finding_match
	_in_queue = false
	_cancel_matchmaking_pending = false
	_cancel_sent_msec = 0
	queue_status = {}
	player_id = 0
	squad_id = 0
	error_code = ""
	stop_reason = StopReason.NONE
	_in_room = false
	_in_match = false
	_match_finished = false
	_play_again_pending = false
	_play_again_sent_msec = 0
	_match_map_size = Vector2i.ZERO
	_last_json_snapshot_tick = -1
	_resume_token = ""
	_resume_deadline_msec = 0
	_retry_count = 0
	_set_status(Status.QUEUEING if finding_match else Status.CONNECTING)
	_open_socket()


func _open_socket() -> void:
	_flush_snapshots()
	_retry_at_msec = -1
	_request_sent = false
	_joined_on_socket = false
	_pending_request_id = 0
	_input_seq = 0
	_last_ack_tick = -1
	_last_ack_msec = 0
	_last_sync_msec = -SYNC_INTERVAL_MSEC
	_socket = WebSocketPeer.new()
	_socket.inbound_buffer_size = INBOUND_BUFFER_BYTES
	_socket_opened_msec = Time.get_ticks_msec()
	var url := _build_socket_url(server_url)
	var err := _socket.connect_to_url(url)
	if err != OK:
		push_warning("Connection: could not open %s (error %d)." % [server_url, err])
		_socket = null
		if _finding_match:
			_stop(StopReason.LEFT if _cancel_matchmaking_pending else StopReason.MATCHMAKING_LOST)
		else:
			_schedule_retry()


static func _build_socket_url(base_url: String, request_free_move := REQUEST_FREE_MOVEMENT) -> String:
	var url := base_url
	if not url.contains("snapshot="):
		var snapshot_query := "snapshot=binary-v2&squadRank=1&standings=1&collapseShape=1&symmetricFinal=1&powerUps=1&heal=1&bombPass=1&fastFuse=1&curses=1&aoi=1&skills=1"
		if request_free_move:
			snapshot_query += "&freeMove=1"
		url += ("&" if url.contains("?") else "?") + snapshot_query
	if not url.contains("ghosts="):
		url += ("&" if url.contains("?") else "?") + "ghosts=1"
	if not url.contains("ghostCooldown5s="):
		url += ("&" if url.contains("?") else "?") + "ghostCooldown5s=1"
	if not url.contains("ghostDeadline="):
		url += ("&" if url.contains("?") else "?") + "ghostDeadline=1"
	# After the first ghost_state, the server sends only the entries that changed (#366).
	if not url.contains("ghostDelta="):
		url += ("&" if url.contains("?") else "?") + "ghostDelta=1"
	# bomb_hits messages report hits on other players credited to you (#238).
	if not url.contains("hits="):
		url += ("&" if url.contains("?") else "?") + "hits=1"
	if not url.contains("spectatorStats="):
		url += ("&" if url.contains("?") else "?") + "spectatorStats=1"
	if not url.contains("combatStats="):
		url += ("&" if url.contains("?") else "?") + "combatStats=1"
	# The match shows a 3, 2, 1 countdown while the server holds tick 0 (match_start.startCountdownMs).
	if not url.contains("startCountdown="):
		url += ("&" if url.contains("?") else "?") + "startCountdown=1"
	return url


## Creates a room, joins one, or enters the matchmaking queue. After the first `joined` it always joins,
## so a reconnect goes back to the same room, in the same squad if it still has a free seat.
func _send_room_request() -> void:
	_request_sent = true
	if _in_match and not _resume_token.is_empty():
		send({"type": "resume_match", "token": _resume_token})
		return
	_pending_request_id = _next_request_id
	_next_request_id += 1
	var message := {"requestId": _pending_request_id, "displayName": _display_name}
	if not _character.is_empty():
		message["character"] = _character
	if _finding_match:
		message["type"] = "find_match"
	elif _join_playtest:
		message["type"] = "join_playtest"
		if squad_id > 0:
			message["squadId"] = squad_id
	elif _create_new_room:
		message["type"] = "create_room"
	else:
		message["type"] = "join_room"
		message["inviteCode"] = invite_code
		if squad_id > 0:
			message["squadId"] = squad_id
	send(message)


func _handle_text(text: String, read_now: int = Time.get_ticks_msec()) -> void:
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

	if not ProtocolV0.decode_fields(message, _match_map_size):
		return
	message.v = PROTOCOL_VERSION
	var type: String = message.type
	if type in ["match_start", "error", "joined", "lobby_state"]:
		var socket := _socket
		_flush_snapshots()
		if socket != _socket:
			return
	if type == "queue_status":
		if _finding_match and not _cancel_matchmaking_pending and _is_reply_to_request(message):
			_last_message_msec = Time.get_ticks_msec()
			_in_queue = true
			queue_status = message.duplicate()
			queue_status_changed.emit(queue_status)
			message_received.emit(message)
		return
	if type == "matchmaking_cancelled":
		if _finding_match and _is_reply_to_request(message):
			_last_message_msec = Time.get_ticks_msec()
			message_received.emit(message)
			_stop(StopReason.LEFT)
		return
	if type == "joined" and _finding_match and _cancel_matchmaking_pending:
		# A match formed while cancel_matchmaking was in flight: leave the seat and finish cancelling.
		_stop(StopReason.LEFT)
		return
	if type == "sample_pong":
		if _draining_packets:
			if _client_samples and _in_match and not _match_finished and _page_visible \
					and message.matchId == _match_id and message.sentMs == _sample_sent_msec:
				_pending_sample_pong = message
				_pending_sample_ping = maxi(0, Time.get_ticks_msec() - _sample_sent_msec)
		else:
			_report_sample(message)
		return
	if type == "ghost_state":
		if _in_match and _ghost_controls and message.matchId == _match_id and message.tick >= _ghost_state_tick:
			# With ghostDelta=1, a message with delta: true has only the players that changed (#366). Copy rather than
			# change the dictionary that snapshots already delivered refer to.
			var states: Dictionary = _ghost_states.duplicate() if message.get("delta") == true else {}
			for state: Dictionary in message.players:
				states[state.playerId] = state
			_ghost_states = states
			_ghost_state_tick = message.tick
		return
	if type == "bomb_hits" or type == "skill_hit":
		# Feedback only (#238, #430): dropped outside this match and while the page is hidden, and it doesn't count as
		# traffic for the stall check, which waits for snapshots.
		if _in_match and message.matchId == _match_id and _page_visible:
			message_received.emit(message)
		return
	if type == "combat_stats":
		if _in_match and message.matchId == _match_id and message.tick >= _combat_stats_tick:
			_combat_stats_tick = message.tick
			_combat_stats = {"kills": message.kills, "damage": message.damage}
			for field: String in ["kickedBombs", "targets", "sources"]:
				if message.has(field):
					_combat_stats[field] = message[field]
		return
	if type == "spectator_stats":
		if _in_match and message.matchId == _match_id and message.tick >= _spectator_stats_tick:
			var totals := {}
			for entry: Dictionary in message.players:
				totals[entry.playerId] = {"kills": entry.kills, "damage": entry.damage}
			_spectator_stats = totals
			_spectator_stats_tick = message.tick
		return
	if type == "snapshot":
		if not _in_match or message.matchId != _match_id or message.tick <= _last_json_snapshot_tick:
			return
		if not _drained_snapshots.is_empty() and message.tick <= _drained_snapshots.back().tick:
			return
		_last_json_snapshot_tick = message.tick
		_attach_match_state(message, read_now)
	_last_message_msec = Time.get_ticks_msec()
	if type == "joined":
		_on_joined(message)
	elif type == "lobby_state" and _joined_on_socket:
		squad_id = int(message.squadId)
	elif type == "match_start":
		_on_match_start(message)
	elif _in_match and type == "snapshot" and message.get("result") is Dictionary:
		_match_finished = true
	if type == "snapshot":
		_deliver_snapshot(message)
		return
	message_received.emit(message)
	if type == "error":
		_on_error(message)


func _on_joined(message: Dictionary) -> void:
	if not _is_reply_to_request(message):
		return
	_pending_request_id = 0
	_play_again_pending = false
	_play_again_sent_msec = 0
	_finding_match = false
	_in_queue = false
	_cancel_matchmaking_pending = false
	_cancel_sent_msec = 0
	queue_status = {}
	player_id = int(message.get("playerId", 0))
	squad_id = int(message.get("squadId", 0))
	_tick_rate_hz = maxi(1, int(message.get("tickRateHz", 20)))
	is_playtest = message.get("playtest") == true
	_join_playtest = is_playtest
	invite_code = str(message.get("inviteCode", invite_code))
	invite_url = _invite_link(str(message.get("inviteUrl", "")))
	_joined_on_socket = true
	_create_new_room = false
	_in_room = true
	_in_match = false
	_match_finished = false
	_match_id = ""
	_match_map_size = Vector2i.ZERO
	_last_json_snapshot_tick = -1
	_match_roster.clear()
	_ghost_controls = false
	_ghost_state_tick = -1
	_ghost_states = {}
	_aoi_kept = {}
	_match_squad_id = 0
	_watched_player_id = 0
	_combat_stats_tick = -1
	_combat_stats = {}
	_spectator_stats_tick = -1
	_spectator_stats = {}
	_resume_token = ""
	_resume_deadline_msec = 0
	_last_applied_tick = -1
	_last_ack_tick = -1
	_last_ack_msec = 0
	_last_sync_msec = -SYNC_INTERVAL_MSEC
	_input_seq = 0
	_retry_count = 0
	_cancel_match_resync()
	_update_match_stalled()
	_set_status(Status.ONLINE)
	room_joined.emit()


func _on_match_start(message: Dictionary) -> void:
	_play_again_pending = false
	_play_again_sent_msec = 0
	var match_id := str(message.get("matchId", ""))
	var resuming := _in_match and match_id == _match_id and _resume_deadline_msec > 0
	if not _in_match or match_id != _match_id:
		_match_finished = false
		_cancel_match_resync()
		_last_applied_tick = -1
		_last_ack_tick = -1
		_last_json_snapshot_tick = -1
		_watched_player_id = 0
	else:
		match_input_suspended.emit()
	_match_id = match_id
	_client_samples = message.get("clientSamples") == true
	_sample_sent_msec = -1
	_pending_sample_pong = {}
	_pending_sample_ping = -1
	_next_sample_msec = 0
	_reset_sample_window()
	_last_frame_msec = -1
	_last_snapshot_msec = -1
	_last_socket_msec = -1
	_last_sample_tick = -1
	_in_match = true
	_resume_token = str(message.get("resumeToken", ""))
	_resume_deadline_msec = 0
	_joined_on_socket = true
	_retry_count = 0
	_ghost_controls = message.get("ghostControls") == true
	_ghost_state_tick = -1
	_ghost_states = {}
	# The first version 9 snapshot after match_start has the full entity state.
	_aoi_kept = {}
	_match_squad_id = 0
	_combat_stats_tick = -1
	_combat_stats = {}
	_spectator_stats_tick = -1
	_spectator_stats = {}
	_match_roster.clear()
	_match_map_size = Vector2i(message.map.width, message.map.height)
	_last_message_msec = Time.get_ticks_msec()
	var start_countdown_ms := int(message.get("startCountdownMs", 0))
	_quiet_until_msec = _last_message_msec + start_countdown_ms if start_countdown_ms > 0 else 0
	_update_match_stalled()
	if _resume_token.is_empty():
		return
	if resuming and not _match_finished:
		_set_waiting_for_full_map(true)
	for member: Dictionary in message.roster:
		_match_roster.append({"playerId": member.playerId, "squadId": member.squadId})
		if int(member.playerId) == player_id:
			_match_squad_id = int(member.squadId)
	# A resumed connection starts without the watched player: send it again.
	if _watched_player_id > 0:
		send({"type": "spectate_target", "targetPlayerId": _watched_player_id})


func _attach_match_state(snapshot: Dictionary, read_now: int = Time.get_ticks_msec()) -> void:
	if _client_samples and _page_visible and snapshot.tick > _last_sample_tick:
		var now := Time.get_ticks_msec()
		# Ignore the intentional pause between spawn and GO.
		if _last_sample_tick > 0:
			_max_socket_gap = maxi(_max_socket_gap, read_now - _last_socket_msec)
			_max_snapshot_gap = maxi(_max_snapshot_gap, now - _last_snapshot_msec)
			_skipped_ticks += int(snapshot.tick) - _last_sample_tick - 1
		_last_sample_tick = int(snapshot.tick)
		_last_socket_msec = read_now
		_last_snapshot_msec = now
		_received_snapshots += 1
		_frame_snapshots += 1
		_max_snapshots_per_frame = maxi(_max_snapshots_per_frame, _frame_snapshots)
	snapshot.erase("ghostStates") # This is a client-side field, filled only from validated ghost_state messages.
	if _ghost_controls and _ghost_state_tick >= 0 and _ghost_state_tick <= snapshot.tick:
		snapshot["ghostStates"] = _ghost_states
	snapshot.erase("combatStats")
	# The server sends totals before the snapshot they belong to. Keep that
	# baseline for later snapshots that arrive without a new stats message.
	if _combat_stats_tick >= 0 and _combat_stats_tick <= snapshot.tick:
		snapshot["combatStats"] = _combat_stats
	snapshot.erase("spectatorStats")
	if _spectator_stats_tick >= 0 and _spectator_stats_tick <= snapshot.tick:
		snapshot["spectatorStats"] = _spectator_stats


func _invite_link(fallback: String) -> String:
	if not OS.has_feature("web") or (not is_playtest and invite_code.is_empty()):
		return fallback
	var location := JavaScriptBridge.get_interface("location")
	if location == null or str(location.protocol) not in ["http:", "https:"]:
		return fallback
	var url: JavaScriptObject = JavaScriptBridge.create_object("URL", str(location.href))
	if url == null:
		return fallback
	if is_playtest:
		url.searchParams.delete("invite")
		url.searchParams.set("room", PLAYTEST_ROOM)
	else:
		url.searchParams.delete("room")
		url.searchParams.set("invite", invite_code)
	url.hash = ""
	return str(url.href)


func _on_error(message: Dictionary) -> void:
	if message.get("fatal") == true:
		error_code = str(message.get("code", ""))
		_stop(StopReason.FATAL_ERROR)
	elif _finding_match and _cancel_matchmaking_pending:
		# e.g. INVALID_ACTION if a match formed just before cancel_matchmaking reached the server.
		_stop(StopReason.LEFT)
	elif _finding_match and not _in_queue and message.get("code") == "INVALID_MESSAGE" and not message.has("requestId"):
		# Older server without matchmaking omits requestId on INVALID_MESSAGE for find_match (#369).
		error_code = str(message.get("code", ""))
		_stop(StopReason.JOIN_FAILED)
	elif _play_again_pending and message.get("code") == "INVALID_MESSAGE":
		# Older server without play_again support: fall back to a fresh room (or playtest lobby).
		_play_again_pending = false
		_pending_request_id = 0
		_play_again_sent_msec = 0
		_play_again_fallback()
	elif _play_again_pending and _is_reply_to_request(message):
		_play_again_pending = false
		_pending_request_id = 0
		_play_again_sent_msec = 0
		if message.get("code") == "ROOM_FULL":
			error_code = "ROOM_FULL"
			_stop(StopReason.JOIN_FAILED)
	elif _in_match and message.get("code") == "MATCH_RESUME_EXPIRED":
		_stop(StopReason.LOST_IN_MATCH)
	elif _is_reply_to_request(message) or (
		not _in_room and _join_playtest and not message.has("requestId") and message.get("code") == "INVALID_MESSAGE"
	):
		error_code = str(message.get("code", ""))
		_stop(StopReason.REJOIN_FAILED if status == Status.RECONNECTING else StopReason.JOIN_FAILED)


func _is_reply_to_request(message: Dictionary) -> bool:
	var request_id: Variant = message.get("requestId")
	return _pending_request_id > 0 and (request_id is int or request_id is float) and int(request_id) == _pending_request_id


func _on_closed(code: int) -> void:
	if _play_again_pending:
		var was_playtest := is_playtest
		_play_again_pending = false
		_pending_request_id = 0
		_play_again_sent_msec = 0
		if code in NO_RETRY_CLOSE_CODES:
			_stop(StopReason.REFUSED)
		else:
			_stop(StopReason.LEFT)
			if was_playtest:
				join_playtest(_display_name, _character)
			else:
				create_room(_display_name, _character)
		return
	if _match_finished:
		_retry_at_msec = -1
		_resume_deadline_msec = 0
		return
	if _finding_match:
		if _cancel_matchmaking_pending:
			_stop(StopReason.LEFT)
		elif code in NO_RETRY_CLOSE_CODES:
			_stop(StopReason.REFUSED)
		else:
			_stop(StopReason.MATCHMAKING_LOST)
		return
	if code in NO_RETRY_CLOSE_CODES:
		_stop(StopReason.REFUSED)
	elif _in_match:
		_joined_on_socket = false
		_cancel_match_resync()
		match_input_suspended.emit()
		if _resume_token.is_empty() or code == MATCH_REPLACED_CLOSE_CODE:
			_stop(StopReason.LOST_IN_MATCH)
		elif _resume_deadline_msec == 0:
			var now := Time.get_ticks_msec()
			_resume_deadline_msec = now + RESUME_WINDOW_MSEC
			_retry_at_msec = now
		else:
			_schedule_retry()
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
	_flush_snapshots()
	if reason == StopReason.LEFT and _in_match and _socket != null and _socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		var leaving_socket := _socket
		_socket = null
		leaving_socket.close(MATCH_LEFT_CLOSE_CODE)
		_finish_leave(leaving_socket)
	else:
		_close_socket()
	_retry_at_msec = -1
	_pending_request_id = 0
	_in_room = false
	_in_match = false
	_match_finished = false
	_play_again_pending = false
	_play_again_sent_msec = 0
	_finding_match = false
	_in_queue = false
	_cancel_matchmaking_pending = false
	_cancel_sent_msec = 0
	queue_status = {}
	_match_map_size = Vector2i.ZERO
	_last_json_snapshot_tick = -1
	_aoi_kept = {}
	_watched_player_id = 0
	_resume_token = ""
	_resume_deadline_msec = 0
	stop_reason = reason
	_cancel_match_resync()
	_update_match_stalled()
	_set_status(Status.OFFLINE)


func _set_waiting_for_full_map(waiting: bool) -> void:
	_waiting_for_full_map = waiting
	_update_match_resyncing()


func _cancel_match_resync() -> void:
	_resync_notice_until_msec = 0
	_set_waiting_for_full_map(false)


func _update_match_resyncing() -> void:
	var now := Time.get_ticks_msec()
	var resyncing := _page_visible and (_waiting_for_full_map or now < _resync_notice_until_msec)
	if resyncing != match_resyncing:
		match_resyncing = resyncing
		_resync_notice_until_msec = now + RESYNC_NOTICE_MIN_MSEC if resyncing else 0
		match_resyncing_changed.emit(resyncing)


## How long the match has been quiet, in ms: since the last message, or since the start countdown ended.
func _silence_msec(now: int) -> int:
	return now - maxi(_last_message_msec, _quiet_until_msec)


func _update_match_stalled() -> void:
	# Finished matches stop sending snapshots, and hidden pages ignore them.
	var stalled := (
		_in_match and not _match_finished and _page_visible
		and _silence_msec(Time.get_ticks_msec()) > STALL_NOTICE_MSEC
	)
	if stalled != match_stalled:
		match_stalled = stalled
		match_stalled_changed.emit(stalled)


func _close_socket() -> void:
	_flush_snapshots()
	if _socket != null:
		_socket.close()
		_socket = null


## Keep the old socket alive for the voluntary close, even if Play again opens another socket.
func _finish_leave(socket: WebSocketPeer) -> void:
	var deadline := Time.get_ticks_msec() + LEAVE_CLOSE_TIMEOUT_MSEC
	while socket.get_ready_state() != WebSocketPeer.STATE_CLOSED and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		socket.poll()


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
