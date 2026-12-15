## Checks Find Match matchmaking on the client (#373): ProtocolV0 validation for `queue_status` and
## `matchmaking_cancelled`, Connection's queueing state machine (request/cancel, timeouts, drops without
## silent re-queue, older-server INVALID_MESSAGE fallback, match found -> joined), and Main's integration
## with the start screen, queue card and lobby transition. It needs no server.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_matchmaking.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const MAIN_SCENE_PATH := "res://main/main.tscn"
const FAST_SECONDS := 0.05
const WAIT_SECONDS := 3.0

var _checks := 0
var _failures := 0


class MockConnection:
	extends "res://network/connection.gd"

	var sent: Array[Dictionary] = []
	var open_calls := 0
	var simulate_open_error := false
	var socket_open := true

	func _open_socket() -> void:
		open_calls += 1
		_retry_at_msec = -1
		_request_sent = false
		_joined_on_socket = false
		_pending_request_id = 0
		_socket_opened_msec = Time.get_ticks_msec()
		if simulate_open_error:
			if _finding_match:
				_stop(StopReason.LEFT if _cancel_matchmaking_pending else StopReason.MATCHMAKING_LOST)
			else:
				_schedule_retry()

	func send(message: Dictionary) -> bool:
		if not socket_open:
			return false
		var data := message.duplicate()
		data["v"] = PROTOCOL_VERSION
		sent.append(data)
		return true

	func cancel_matchmaking() -> void:
		if not _finding_match or status != Status.QUEUEING:
			leave()
			return
		if _cancel_matchmaking_pending:
			return
		if socket_open and _request_sent:
			_cancel_matchmaking_pending = true
			_cancel_sent_msec = Time.get_ticks_msec()
			if send({"type": "cancel_matchmaking"}):
				return
			_cancel_matchmaking_pending = false
			_cancel_sent_msec = 0
		_stop(StopReason.LEFT)


func _initialize() -> void:
	_check_protocol()
	_check_connection()
	await _check_main()
	if _failures == 0:
		print("All %d matchmaking checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol() -> void:
	var valid_status := {
		"v": 0, "type": "queue_status", "requestId": 1.0,
		"queuedCount": 4.0, "targetCount": 99.0, "remainingMs": 12000.0, "maxWaitMs": 15000.0,
	}
	_check(ProtocolV0.decode_fields(valid_status, Vector2i.ZERO)
		and valid_status.requestId is int and valid_status.queuedCount == 4
		and valid_status.targetCount == 99 and valid_status.remainingMs == 12000
		and valid_status.maxWaitMs == 15000,
		"protocol: valid queue_status decodes and converts integer fields")
	var zero_remaining := {
		"v": 0, "type": "queue_status", "requestId": 2,
		"queuedCount": 99, "targetCount": 99, "remainingMs": 0, "maxWaitMs": 15000,
	}
	_check(ProtocolV0.decode_fields(zero_remaining, Vector2i.ZERO),
		"protocol: queue_status allows remainingMs = 0 and queuedCount = targetCount")
	for bad: Dictionary in [
		{"v": 0, "type": "queue_status", "requestId": 0, "queuedCount": 1, "targetCount": 99, "remainingMs": 1000, "maxWaitMs": 15000},
		{"v": 0, "type": "queue_status", "requestId": 1, "queuedCount": 0, "targetCount": 99, "remainingMs": 1000, "maxWaitMs": 15000},
		{"v": 0, "type": "queue_status", "requestId": 1, "queuedCount": 100, "targetCount": 99, "remainingMs": 1000, "maxWaitMs": 15000},
		{"v": 0, "type": "queue_status", "requestId": 1, "queuedCount": 1, "targetCount": 99, "remainingMs": -1, "maxWaitMs": 15000},
		{"v": 0, "type": "queue_status", "requestId": 1, "queuedCount": 1, "targetCount": 99, "remainingMs": 1000, "maxWaitMs": 0},
		{"v": 0, "type": "queue_status", "requestId": 1, "queuedCount": 1.5, "targetCount": 99, "remainingMs": 1000, "maxWaitMs": 15000},
	]:
		_check(not ProtocolV0.decode_fields(bad, Vector2i.ZERO),
			"protocol: malformed queue_status is rejected (%s)" % [bad])

	var valid_cancel := {"v": 0, "type": "matchmaking_cancelled", "requestId": 3.0}
	_check(ProtocolV0.decode_fields(valid_cancel, Vector2i.ZERO) and valid_cancel.requestId is int and valid_cancel.requestId == 3,
		"protocol: valid matchmaking_cancelled decodes")
	_check(not ProtocolV0.decode_fields({"v": 0, "type": "matchmaking_cancelled", "requestId": 0}, Vector2i.ZERO),
		"protocol: matchmaking_cancelled with requestId 0 is rejected")
	_check(not ProtocolV0.decode_fields({"v": 0, "type": "matchmaking_cancelled"}, Vector2i.ZERO),
		"protocol: matchmaking_cancelled without requestId is rejected")


func _check_connection() -> void:
	var conn := MockConnection.new()
	var statuses: Array = []
	var queue_updates: Array = []
	var joined_count := [0]
	conn.status_changed.connect(func(s: int) -> void: statuses.append(s))
	conn.queue_status_changed.connect(func(q: Dictionary) -> void: queue_updates.append(q))
	conn.room_joined.connect(func() -> void: joined_count[0] += 1)

	# 1. Start find_match -> sends find_match with displayName & character, handles queue_status & cancel.
	conn.find_match("Boni", "knight")
	_check(conn.status == conn.Status.QUEUEING and conn._finding_match, "connection: find_match enters QUEUEING")
	conn._send_room_request()
	_check(conn.sent.size() == 1 and conn.sent[0].type == "find_match"
		and conn.sent[0].displayName == "Boni" and conn.sent[0].character == "knight"
		and conn.sent[0].requestId == 1,
		"connection: sends find_match with requestId, displayName and character")

	# Wrong requestId is ignored.
	conn._handle_text('{"v":0,"type":"queue_status","requestId":999,"queuedCount":2,"targetCount":99,"remainingMs":10000,"maxWaitMs":15000}')
	_check(queue_updates.is_empty() and not conn._in_queue, "connection: ignores queue_status for another requestId")

	# Valid queue_status updates state and emits queue_status_changed.
	conn._handle_text('{"v":0,"type":"queue_status","requestId":1,"queuedCount":4,"targetCount":99,"remainingMs":12000,"maxWaitMs":15000}')
	_check(conn._in_queue and queue_updates.size() == 1 and conn.queue_status.queuedCount == 4
		and conn.queue_status.remainingMs == 12000,
		"connection: accepts matching queue_status and emits queue_status_changed")

	# Cancel sends cancel_matchmaking, ignores subsequent queue_status, and stops cleanly on matchmaking_cancelled.
	conn.cancel_matchmaking()
	_check(conn.sent.size() == 2 and conn.sent[1].type == "cancel_matchmaking" and conn._cancel_matchmaking_pending,
		"connection: cancel_matchmaking sends cancel_matchmaking while queued")
	conn._handle_text('{"v":0,"type":"queue_status","requestId":1,"queuedCount":5,"targetCount":99,"remainingMs":11000,"maxWaitMs":15000}')
	_check(queue_updates.size() == 1, "connection: ignores queue_status while cancelling")
	conn._handle_text('{"v":0,"type":"matchmaking_cancelled","requestId":1}')
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.LEFT
		and not conn._finding_match and conn.queue_status.is_empty(),
		"connection: matchmaking_cancelled returns cleanly to OFFLINE with StopReason.LEFT")

	# 2. Cancel before socket sent find_match stops immediately without sending cancel_matchmaking.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn.cancel_matchmaking()
	_check(conn.sent.is_empty() and conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.LEFT,
		"connection: cancel before find_match is sent stops immediately")

	# 3. Late joined while cancelling is ignored and completes cancel instead of entering lobby.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn._send_room_request()
	var req_id: int = conn.sent[0].requestId
	conn.cancel_matchmaking()
	conn._handle_text('{"v":0,"type":"joined","requestId":%d,"roomId":"r1","inviteCode":"AB12CD","inviteUrl":"https://example.com/?invite=AB12CD","playerId":1,"squadId":1,"tickRateHz":20}' % req_id)
	_check(joined_count[0] == 0 and conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.LEFT,
		"connection: late joined while cancelling is ignored and finishes cancelling")

	# 4. Non-fatal INVALID_ACTION while cancelling completes cancel cleanly.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn._send_room_request()
	conn.cancel_matchmaking()
	conn._handle_text('{"v":0,"type":"error","code":"INVALID_ACTION","message":"not queued","fatal":false}')
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.LEFT,
		"connection: INVALID_ACTION while cancelling finishes cancel cleanly")

	# 5. Disconnect while queued returns MATCHMAKING_LOST with no silent auto-retry.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn._send_room_request()
	req_id = conn.sent[0].requestId
	conn._handle_text('{"v":0,"type":"queue_status","requestId":%d,"queuedCount":2,"targetCount":99,"remainingMs":14000,"maxWaitMs":15000}' % req_id)
	conn._on_closed(-1)
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.MATCHMAKING_LOST
		and conn._retry_at_msec == -1,
		"connection: drop while queued stops with MATCHMAKING_LOST and does not auto-retry")

	# 6. Close codes 1007, 1008, 1009 while queued stop with REFUSED and do not retry.
	for code: int in [1007, 1008, 1009]:
		conn.find_match("Boni", "knight")
		conn._on_closed(code)
		_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.REFUSED
			and conn._retry_at_msec == -1,
			"connection: close code %d while queued stops with REFUSED" % code)

	# 7. Socket open failure while finding a match stops with MATCHMAKING_LOST and does not retry.
	conn.simulate_open_error = true
	conn.find_match("Boni", "knight")
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.MATCHMAKING_LOST
		and conn._retry_at_msec == -1,
		"connection: socket open error during find_match stops with MATCHMAKING_LOST")
	conn.simulate_open_error = false

	# 8. Older server returning unmatched INVALID_MESSAGE stops with JOIN_FAILED + INVALID_MESSAGE.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn._send_room_request()
	conn._handle_text('{"v":0,"type":"error","code":"INVALID_MESSAGE","message":"Unknown type","fatal":false}')
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.JOIN_FAILED
		and conn.error_code == "INVALID_MESSAGE",
		"connection: unmatched INVALID_MESSAGE from older server stops with JOIN_FAILED")

	# 9. INVALID_NAME echoing requestId stops with JOIN_FAILED + INVALID_NAME.
	conn.sent.clear()
	conn.find_match(" ", "knight")
	conn._send_room_request()
	req_id = conn.sent[0].requestId
	conn._handle_text('{"v":0,"type":"error","code":"INVALID_NAME","message":"Bad name","fatal":false,"requestId":%d}' % req_id)
	_check(conn.status == conn.Status.OFFLINE and conn.stop_reason == conn.StopReason.JOIN_FAILED
		and conn.error_code == "INVALID_NAME",
		"connection: INVALID_NAME for find_match stops with JOIN_FAILED")

	# 10. Direct joined (e.g. roomCapacity-th player) or joined after queue_status enters ONLINE lobby.
	conn.sent.clear()
	conn.find_match("Boni", "knight")
	conn._send_room_request()
	req_id = conn.sent[0].requestId
	conn._handle_text('{"v":0,"type":"joined","requestId":%d,"roomId":"mm-1","inviteCode":"MM1234","inviteUrl":"https://example.com/?invite=MM1234","playerId":7,"squadId":3,"tickRateHz":20}' % req_id)
	_check(conn.status == conn.Status.ONLINE and joined_count[0] == 1 and conn.player_id == 7
		and conn.squad_id == 3 and conn.invite_code == "MM1234" and not conn._finding_match
		and not conn._create_new_room and conn._in_room,
		"connection: joined from find_match enters ONLINE lobby ready for normal reconnect")
	conn.free()


func _check_main() -> void:
	var connection: Node = root.get_node("Connection")
	connection.set_process(false)
	var statuses: Dictionary = connection.Status
	var reasons: Dictionary = connection.StopReason
	var main: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	var transition: CanvasLayer = main._transition
	var t_states: Dictionary = transition.State
	transition.cover_seconds = FAST_SECONDS
	transition.reveal_seconds = FAST_SECONDS
	_check(await _wait_until(func() -> bool: return transition.state == t_states.IDLE),
		"main: start screen finishes opening")

	# Queueing stays on the start screen without covering with the loading transition.
	main._finding_match_request = true
	connection._set_status(statuses.QUEUEING)
	_check(transition.state == t_states.IDLE and main._home.visible and main._home.queue_panel.is_open(),
		"main: QUEUEING opens the queue card on the start screen without covering it")
	connection.queue_status_changed.emit({
		"requestId": 1, "queuedCount": 6, "targetCount": 99, "remainingMs": 9500, "maxWaitMs": 15000,
	})
	_check(main._home.queue_panel.players_value.text == "6 / 99"
		and main._home.queue_panel.wait_value.text == "10s",
		"main: queue_status_changed updates the queue card live")

	# Cancelling returns to the start screen cleanly without running a screen wipe.
	connection._stop(reasons.LEFT)
	await create_timer(0.25).timeout
	_check(transition.state == t_states.IDLE and main._home.visible and not main._home.queue_panel.visible
		and not main._home.status_banner.visible,
		"main: cancelling returns cleanly to the start screen with no error or wipe")

	# Drop while queueing shows a retryable error banner without wiping the screen.
	main._finding_match_request = true
	connection._set_status(statuses.QUEUEING)
	connection._stop(reasons.MATCHMAKING_LOST)
	await create_timer(0.25).timeout
	_check(transition.state == t_states.IDLE and main._home.status_banner.visible
		and main._home.status_banner.label.text == "Connection lost while finding a match. Try again.",
		"main: MATCHMAKING_LOST shows retryable error on the start screen")

	# Older server returning INVALID_MESSAGE shows fallback guidance and keeps Create/Join usable.
	main._finding_match_request = true
	connection._set_status(statuses.QUEUEING)
	connection.error_code = "INVALID_MESSAGE"
	connection._stop(reasons.JOIN_FAILED)
	await create_timer(0.25).timeout
	_check(main._home.status_banner.visible
		and main._home.status_banner.label.text == "Matchmaking is not available on this server. Use Create Room or Join Room instead."
		and not main._home.create_button.disabled and not main._home.join_button.disabled,
		"main: older server INVALID_MESSAGE reports unavailability and keeps Create/Join usable")

	# Match found transitions into the lobby.
	main._finding_match_request = true
	connection._set_status(statuses.QUEUEING)
	connection.invite_code = "MM5678"
	connection.invite_url = "https://example.com/?invite=MM5678"
	connection.player_id = 1
	connection._set_status(statuses.ONLINE)
	connection.room_joined.emit()
	_check(main._lobby.visible and not main._home.visible and not main._home.queue_panel.visible,
		"main: match found hides the queue card and opens the lobby")
	_check(await _wait_until(func() -> bool: return transition.state == t_states.IDLE),
		"main: lobby transition reveals cleanly")

	connection._stop(reasons.LEFT)
	_check(await _wait_until(func() -> bool: return transition.state == t_states.IDLE),
		"main: leaving the lobby returns to start screen")
	main.free()
	await process_frame


func _wait_until(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + int(WAIT_SECONDS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: %s" % description)
