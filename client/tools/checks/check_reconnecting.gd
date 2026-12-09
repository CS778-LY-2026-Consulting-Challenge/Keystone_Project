## Checks the match notice for stalls (#114) and resyncs (#148), including snapshots applied by the match view, and
## that the quiet start countdown is not taken for a stall.
## It needs no server: it sets Connection's match state by hand.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_reconnecting.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

## Loaded when the checks start, not preloaded: main.gd uses the Connection autoload, which does not exist yet
## while Godot compiles this script.
const MAIN_SCENE_PATH := "res://main/main.tscn"

var _checks := 0
var _failures := 0
var _reports := []


func _initialize() -> void:
	var connection: Node = root.get_node("Connection")
	connection.set_process(false) # The checks call _update_match_stalled() themselves.
	connection.match_stalled_changed.connect(func(stalled: bool) -> void: _reports.append(stalled))
	var main: Node = load(MAIN_SCENE_PATH).instantiate()
	root.add_child(main)
	await process_frame
	var notice: CanvasLayer = main.get_node("Reconnecting")
	var limit: int = connection.STALL_NOTICE_MSEC

	connection._in_match = false
	connection._last_message_msec = Time.get_ticks_msec() - limit * 5
	connection._update_match_stalled()
	_check(_reports.is_empty() and not notice.visible, "lobby: no notice, however long since the last message")

	connection._in_match = true
	connection._last_message_msec = Time.get_ticks_msec()
	connection._update_match_stalled()
	_check(_reports.is_empty() and not notice.visible, "match: no notice while messages arrive")

	connection._last_message_msec = Time.get_ticks_msec() - limit - 100
	connection._update_match_stalled()
	_check(_reports == [true] and connection.match_stalled, "match: stall reported after STALL_NOTICE_MSEC")
	_check(notice.visible, "match: notice shows")
	connection._update_match_stalled()
	_check(_reports == [true], "match: a stall is reported once")
	_check_animation(notice)

	connection._last_message_msec = Time.get_ticks_msec()
	connection._update_match_stalled()
	_check(_reports == [true, false] and not notice.visible, "match: notice hides when a message arrives")

	connection._last_message_msec = Time.get_ticks_msec() - limit - 100
	connection._page_visible = false
	connection._update_match_stalled()
	_check(_reports == [true, false] and not notice.visible, "hidden page: no notice, as it ignores snapshots")
	connection._page_visible = true
	connection._update_match_stalled()
	_check(_reports == [true, false, true] and notice.visible, "page shown again with no messages: notice shows")

	connection._stop(connection.StopReason.LOST_IN_MATCH)
	_check(_reports == [true, false, true, false] and not notice.visible, "match left: notice hides")

	_reports.clear()
	connection._in_match = true
	connection._update_match_stalled()
	_check(_reports == [true] and notice.visible, "active match: notice still shows after a stall")

	connection._match_finished = true
	connection._last_message_msec = Time.get_ticks_msec()
	connection._update_match_stalled()
	_check(_reports == [true, false] and not notice.visible, "match finished: the result clears the notice")

	connection._last_message_msec = Time.get_ticks_msec() - limit * 5
	connection._update_match_stalled()
	_check(_reports == [true, false] and not notice.visible, "match finished: no stall while waiting at the result")

	_check_start_countdown(connection, notice)
	_check_resync(connection, main, notice)
	main.free()
	if _failures == 0:
		print("All %d reconnecting notice checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


## The server sends no snapshots during the start countdown (match_start.startCountdownMs), so the stall notice counts
## from its end.
func _check_start_countdown(connection: Node, notice: CanvasLayer) -> void:
	_reports.clear()
	connection._in_match = false
	connection._match_finished = false
	connection._on_match_start({"type": "match_start", "matchId": "countdown", "tick": 0,
		"map": {"width": 5, "height": 5}, "roster": [], "startCountdownMs": 4000})
	connection._last_message_msec = Time.get_ticks_msec() - 3000
	connection._update_match_stalled()
	_check(_reports.is_empty() and not notice.visible, "start countdown: no stall notice while it runs")
	connection._quiet_until_msec = Time.get_ticks_msec() - connection.STALL_NOTICE_MSEC - 100
	connection._update_match_stalled()
	_check(_reports == [true] and notice.visible, "start countdown: the stall notice counts from its end")
	connection._last_message_msec = Time.get_ticks_msec()
	connection._update_match_stalled()
	_check(_reports == [true, false] and not notice.visible, "start countdown: the first snapshot after it clears it")
	connection._on_match_start({"type": "match_start", "matchId": "no-countdown", "tick": 0,
		"map": {"width": 5, "height": 5}, "roster": []})
	_check(connection._quiet_until_msec == 0, "no startCountdownMs: no quiet time")
	connection._in_match = false
	connection._update_match_stalled()
	_reports.clear()


func _check_resync(connection: Node, main: Node, notice: CanvasLayer) -> void:
	var start := {
		"type": "match_start", "matchId": "resync", "tick": 1,
		"map": {"width": 5, "height": 5}, "resumeToken": "test-token",
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Player"}],
	}
	var snapshot := {
		"type": "snapshot", "matchId": "resync", "tick": 1, "mapBaseTick": 1, "ackSeq": 0,
		"players": [{"playerId": 1, "squadId": 1, "x": 2, "y": 2, "facing": "down"}],
		"fullTiles": ".".repeat(25),
	}
	connection.player_id = 1
	connection._on_match_start(start)
	main._on_message_received(start)
	main._on_message_received(snapshot)
	_check(connection._last_applied_tick == 1 and not notice.visible, "initial full map: no resync notice")

	connection._set_page_visible(false)
	connection._set_page_visible(true)
	_check(notice.visible and notice._label.text == "Resyncing", "tab return: shows Resyncing")
	connection._last_message_msec = Time.get_ticks_msec()
	connection._resync_notice_until_msec = 0
	connection._update_match_resyncing()
	_check(notice.visible, "tab return: network traffic alone cannot clear the notice")
	connection._handle_binary(_encode_delta_packet(2, 1))
	_check(connection._last_applied_tick == 1 and notice.visible, "tab return: buffered binary delta is ignored and cannot clear the notice")
	var delta := snapshot.duplicate()
	delta.erase("fullTiles")
	delta["tick"] = 2
	main._on_message_received(delta)
	_check(notice.visible, "tab return: a delta snapshot cannot clear the notice before the full map")
	connection._last_message_msec = Time.get_ticks_msec() - connection.STALL_NOTICE_MSEC - 100
	connection._update_match_stalled()
	_check(notice.visible and notice._label.text == notice.TEXT, "tab return stall: connection-lost text takes priority over Resyncing")
	connection._last_message_msec = Time.get_ticks_msec()
	snapshot["tick"] = 2
	main._on_message_received(snapshot)
	connection._resync_notice_until_msec = 0
	connection._update_match_resyncing()
	_check(connection._last_applied_tick == 2 and not notice.visible, "tab return: an applied full map clears the notice")

	connection._last_message_msec = Time.get_ticks_msec() - connection.STALL_NOTICE_MSEC - 100
	connection._update_match_stalled()
	_check(notice.visible and notice._label.text == notice.TEXT, "reconnect: connection-lost notice shows while stalled")
	connection._on_closed(-1)
	connection._on_match_start(start)
	main._on_message_received(start)
	_check(notice.visible and notice._label.text == "Resyncing", "reconnect: match_start switches to Resyncing")
	delta["tick"] = 3
	main._on_message_received(delta)
	connection._resync_notice_until_msec = 0
	connection._update_match_resyncing()
	_check(notice.visible, "reconnect: a delta cannot clear the notice while waiting for the full map")
	connection._set_page_visible(false)
	_check(not notice.visible, "hidden tab: hides the recovery notice")
	connection._set_page_visible(true)
	_check(notice.visible, "reconnect: returning to the tab still waits for the full map")
	snapshot["tick"] = 3
	main._on_message_received(snapshot)
	_check(notice.visible, "fast recovery: the notice has time to draw after applying the full map")
	connection._resync_notice_until_msec = 0
	connection._update_match_resyncing()
	_check(not notice.visible, "reconnect: same-tick full map clears the notice")

	connection._set_page_visible(false)
	connection._set_page_visible(true)
	connection._stop(connection.StopReason.LOST_IN_MATCH)
	_check(not notice.visible, "failed recovery: leaving the match clears the notice")

	connection._on_match_start(start)
	connection._set_page_visible(false)
	connection._set_page_visible(true)
	_check(notice.visible, "play again: notice is visible before entering a new lobby")
	connection._pending_request_id = 1
	connection._on_joined({"requestId": 1})
	_check(not notice.visible, "play again: joining the lobby clears the notice")


## The arcs light up one by one, then start again from the dot alone. Showing the notice again restarts it.
func _check_animation(notice: CanvasLayer) -> void:
	# A little over one step each time, so adding up floats cannot land just short of the next step.
	var step: float = notice.STEP_TIME + 0.01
	var seen := [notice.lit_arcs()]
	for i in range(notice.ARC_COUNT + 1):
		notice._process(step)
		seen.append(notice.lit_arcs())
	_check(seen == [0, 1, 2, 3, 0], "animation: arcs light up one by one, then start again (got %s)" % [seen])
	_check(notice.is_processing(), "animation: runs while the notice shows")
	notice._process(step * 1.5)
	notice.hide()
	_check(not notice.is_processing(), "animation: stops when the notice hides")
	notice.show()
	_check(notice.lit_arcs() == 0, "animation: starts again from the dot when the notice shows again")


## Minimal binary v1 delta snapshot matching the 1-player roster in _check_resync().
func _encode_delta_packet(tick: int, base_tick: int) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(35)
	packet[0] = 1
	packet.encode_u32(1, tick)
	packet.encode_u64(5, 0)
	packet[13] = 1
	packet[14] = 0
	packet.encode_u16(15, 2)
	packet.encode_u16(17, 2)
	packet[19] = 1
	packet[20] = 0
	packet.encode_u32(21, base_tick)
	packet.encode_u32(25, 0)
	return packet


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: %s" % what)
