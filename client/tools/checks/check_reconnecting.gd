## Checks the match notice for stalls (#114) and resyncs (#148), including snapshots applied by the match view, and
## that the quiet start countdown is not taken for a stall. Also checks playtest samples (#415).
## Uses an ephemeral loopback WebSocket for packet ordering. No game server needed.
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


class SampleConnection:
	extends "res://network/connection.gd"

	var sent: Array[Dictionary] = []
	var writable := true

	func send(message: Dictionary) -> bool:
		if writable:
			sent.append(message)
		return writable


func _initialize() -> void:
	_check_samples()
	_check_overloaded_reconnect()
	_check_frame_peaks()
	await _check_batches()
	var connection: Node = root.get_node("Connection")
	connection.set_process(false) # The checks call _update_match_stalled() themselves.
	connection.match_stalled_changed.connect(func(stalled: bool) -> void: _reports.append(stalled))
	var main: Node = load(MAIN_SCENE_PATH).instantiate()
	root.add_child(main)
	await process_frame
	var notice: CanvasLayer = main.get_node("Reconnecting")
	var limit: int = connection.STALL_NOTICE_MSEC
	# A simulated past message must be later than the default quiet deadline (zero).
	while Time.get_ticks_msec() <= limit + 100:
		await process_frame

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
	await process_frame # Let the returning start screen finish its deferred intro setup.
	main.free()
	if _failures == 0:
		print("All %d reconnecting and sampling checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_batches() -> void:
	var listener := TCPServer.new()
	if listener.listen(0, "127.0.0.1") != OK:
		_check(false, "batch: listen on loopback")
		return
	var connection := SampleConnection.new()
	var client := WebSocketPeer.new()
	var peer := WebSocketPeer.new()
	connection._socket = client
	client.connect_to_url("ws://127.0.0.1:%d/ws" % listener.get_local_port())
	var deadline := Time.get_ticks_msec() + 3000
	while client.get_ready_state() != WebSocketPeer.STATE_OPEN and Time.get_ticks_msec() < deadline:
		client.poll()
		if listener.is_connection_available():
			peer.accept_stream(listener.take_connection())
		peer.poll()
		await process_frame
	listener.stop()
	if client.get_ready_state() != WebSocketPeer.STATE_OPEN:
		_check(false, "batch: open loopback socket")
		connection.free()
		return
	var start := {"type": "match_start", "v": 0, "matchId": "first", "tick": 0,
		"map": {"width": 5, "height": 5}, "resumeToken": "test", "clientSamples": true,
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Player"}]}
	connection._on_match_start(start)
	connection._last_applied_tick = 0
	var events := []
	var batches := []
	var receive := func(batch: Array[Dictionary]) -> void:
		batches.append(batch)
		events.append("batch")
	connection.snapshots_received.connect(receive)
	connection.message_received.connect(func(message: Dictionary) -> void: events.append(message.type))
	for tick in range(1, 7):
		if tick in [1, 4]:
			peer.send_text(JSON.stringify({"v": 0, "type": "combat_stats", "matchId": "first",
				"tick": tick, "kills": 0, "damage": tick}))
		peer.put_packet(_encode_delta_packet(tick, tick - 1))
	peer.put_packet(_encode_delta_packet(6, 5))
	await _drain_when_ready(connection, peer, 9)
	_check(events == ["batch"] and batches[0].size() == 6, "batch: six advancing snapshots delivered once")
	if batches.size() == 1 and batches[0].size() == 6:
		for i in 6:
			var snapshot: Dictionary = batches[0][i]
			_check(snapshot.tick == i + 1 and snapshot.combatStats.damage == (1 if i < 3 else 4),
				"batch: ordered tick with its own combat totals")
	_check(connection._last_socket_msec >= 0 and connection._received_snapshots == 6,
		"batch: binary read timestamps count only advancing ticks")
	var json := '{"v":0,"type":"snapshot","matchId":"%s","tick":%d,"ackSeq":0,"elapsedMs":50,"players":[]}'
	peer.send_text(json % ["first", 7])
	start.matchId = "second"
	peer.send_text(JSON.stringify(start))
	peer.send_text(json % ["second", 1])
	await _drain_when_ready(connection, peer, 3)
	_check(events == ["batch", "batch", "match_start", "batch"]
		and batches[1][0].matchId == "first" and batches[2][0].matchId == "second",
		"batch: flush before match_start and deliver the new match separately")
	connection.snapshots_received.disconnect(receive)
	events.clear()
	connection.message_received.connect(func(_message: Dictionary) -> void: OS.delay_msec(20), CONNECT_ONE_SHOT)
	connection._on_match_start(start) # Clear the previous drain's timing baseline.
	peer.send_text(json % ["second", 2])
	peer.put_packet(_encode_delta_packet(3, 0))
	connection._last_applied_tick = 0
	await _drain_when_ready(connection, peer, 2)
	_check(events == ["snapshot", "snapshot"], "batch: individual JSON and binary delivery without a listener")
	_check(connection._max_socket_gap == 0 and connection._max_snapshot_gap >= 20,
		"samples: a slow individual listener cannot inflate the gap between packets already read")
	peer.close(-1)
	client.close(-1)
	connection.free()


func _drain_when_ready(connection: SampleConnection, peer: WebSocketPeer, count: int) -> void:
	var deadline := Time.get_ticks_msec() + 3000
	while connection._socket.get_available_packet_count() < count and Time.get_ticks_msec() < deadline:
		peer.poll()
		connection._socket.poll()
		await process_frame
	_check(connection._socket.get_available_packet_count() == count, "batch: all packets queued before drain")
	connection._drain_socket_packets()


func _check_frame_peaks() -> void:
	var connection := SampleConnection.new()
	var start := {"matchId": "peaks", "map": {"width": 5, "height": 5}, "clientSamples": true,
		"resumeToken": "test", "roster": [{"playerId": 1, "squadId": 1}], "startCountdownMs": 4000}
	connection._on_match_start(start)
	connection._fps_ready_msec = 100
	var go_at := connection._quiet_until_msec
	# Countdown frames (including initial map/shader load) must not pollute frame peaks.
	for now in [100, 150, go_at - 1]:
		connection._sample_frame(now)
	_check(connection._max_frame_msec == 0 and connection._last_frame_msec == -1,
		"samples: countdown frames are excluded from frame peaks")
	for now in [go_at, go_at + 16, go_at + 90, go_at + 100]:
		connection._sample_frame(now)
	_check(connection._max_frame_msec == 74, "samples: longest frame after countdown and warm-up")

	# Simulate one drain with a sample_pong arriving mid-frame between snapshots.
	connection._last_applied_tick = 0
	connection._draining_packets = true
	connection._frame_snapshots = 0
	connection._pending_sample_pong = {}
	connection._pending_sample_ping = -1
	connection._handle_text('{"v":0,"type":"snapshot","matchId":"peaks","tick":1,"ackSeq":0,"elapsedMs":50,"players":[]}')
	connection._handle_binary(_encode_delta_packet(2, 0))
	connection._handle_text('{"v":0,"type":"sample_pong","matchId":"peaks","sentMs":%d}' % go_at)
	for tick in [2, 1, 3, 4, 5]:
		connection._handle_binary(_encode_delta_packet(tick, 0))
	connection._draining_packets = false
	_check(not connection._pending_sample_pong.is_empty(), "samples: mid-drain pong waits for the full frame")
	connection._report_sample(connection._pending_sample_pong, connection._pending_sample_ping)
	connection._pending_sample_pong = {}
	connection._pending_sample_ping = -1
	var report: Dictionary = connection.sent.back()
	_check(report.type == "client_sample" and report.get("maxFrameMs") == 74
		and report.get("maxSnapshotsPerFrame") == 5,
		"samples: mid-drain pong still reports the full 5 advancing snapshots in one frame")
	_check(connection._max_frame_msec == 0 and connection._frame_snapshots == 0
		and connection._max_snapshots_per_frame == 0, "samples: report clears both peaks and the partial frame")

	for tick in range(6, 11):
		connection._drain_socket_packets() # Start a new frame, then supply its packet by hand.
		connection._handle_binary(_encode_delta_packet(tick, 0))
	_check(connection._received_snapshots == 5 and connection._max_snapshots_per_frame == 1,
		"samples: five separate frames each received one snapshot")
	connection._sample_frame(go_at + 61000)
	connection._max_snapshots_per_frame = 60001
	connection._max_socket_gap = 60001
	connection._report_sample({"matchId": "peaks", "sentMs": go_at + 61000})
	report = connection.sent.back()
	_check(report.get("maxFrameMs") == 60000 and report.get("maxSnapshotsPerFrame") == 60000
		and report.get("maxSocketGapMs") == 60000,
		"samples: peaks respect the protocol limit")

	connection._sample_frame(go_at + 61050)
	connection._attach_match_state({"tick": 11})
	connection._resume_deadline_msec = Time.get_ticks_msec() + 1000
	connection._on_match_start(start)
	connection._sample_frame(connection._quiet_until_msec + 100)
	_check(connection._max_frame_msec == 0 and connection._max_snapshots_per_frame == 0
		and connection._frame_snapshots == 0, "samples: resumed match excludes the disconnect and earlier peaks")
	connection.free()


func _check_samples() -> void:
	var connection := SampleConnection.new()
	var agents := {
		"Chrome/1 Safari/1 Edg/1": "edge", "Chrome/1 Safari/1 OPR/1": "opera",
		"FxiOS/1 Safari/1": "firefox", "CriOS/1 Safari/1": "chrome",
		"Version/1 Safari/1": "safari", "Unknown/1": "other",
	}
	for agent: String in agents:
		_check(SampleConnection._browser_family(agent) == agents[agent], "browser family: " + agent)

	var start := {"matchId": "one", "tick": 0, "map": {"width": 5, "height": 5}, "clientSamples": true}
	connection._on_match_start(start)
	connection._attach_match_state({"tick": 0}, 10)
	connection._last_snapshot_msec -= 4000
	connection._attach_match_state({"tick": 1}, 4010)
	_check(connection._max_snapshot_gap == 0 and connection._max_socket_gap == 0, "samples: countdown pause excluded")
	connection._last_snapshot_msec -= 120
	connection._attach_match_state({"tick": 4}, 4060)
	connection._attach_match_state({"tick": 4})
	connection._attach_match_state({"tick": 3})
	_check(connection._received_snapshots == 3 and connection._skipped_ticks == 2
		and connection._max_snapshot_gap >= 120, "samples: count advancing ticks and gaps once")

	connection._sample_sent_msec = 1
	connection._report_sample({"matchId": "old", "sentMs": 1})
	connection._report_sample({"matchId": "one", "sentMs": 2})
	_check(connection.sent.is_empty() and connection._received_snapshots == 3, "samples: ignore stale pongs")
	var pong := '{"v":0,"type":"sample_pong","matchId":"one","sentMs":1}'
	connection._handle_text(pong)
	connection._handle_text(pong)
	var sample := connection.sent[0]
	var display := SampleConnection._sample_display()
	_check(sample.maxSocketGapMs == 50 and sample.dpr == display.dpr
		and sample.canvasWidth == display.canvasWidth and sample.canvasHeight == display.canvasHeight,
		"samples: pre-decode socket gap and display metrics included")
	_check(SampleConnection._display_metrics(17.0, Vector2i(0, 40000)) ==
		{"dpr": 16.0, "canvasWidth": 1, "canvasHeight": 32768}
		and SampleConnection._display_metrics(0.1, Vector2i.ONE).dpr == 0.25
		and SampleConnection._display_metrics(1.236, Vector2i.ONE).dpr == 1.24,
		"samples: display bounds and DPR rounding")
	_check(connection.sent.size() == 1 and connection.sent[0].sentMs == 1
		and connection.sent[0].skippedTicks == 2 and connection.sent[0].snapshots == 3,
		"samples: one matching report with the measured counters")
	_check(connection._received_snapshots == 0 and connection._skipped_ticks == 0
		and connection._max_snapshot_gap == 0 and connection._max_socket_gap == 0, "samples: a sent report clears window totals")

	connection._attach_match_state({"tick": 6})
	connection._sample_sent_msec = 1
	connection.writable = false
	connection._handle_text(pong)
	_check(connection._skipped_ticks == 1 and connection._received_snapshots == 1,
		"samples: keep the baseline across reports and retain counters on failed send")
	connection.writable = true
	connection._sample_sent_msec = 1
	connection._fps_ready_msec = 0
	connection._fps_min = 48
	connection._low_fps_msec = 120
	connection._last_frame_msec = 0
	connection._max_frame_msec = 80
	connection._set_page_visible(false)
	_check(connection._last_socket_msec == -1, "samples: hiding clears the read baseline")
	_check(connection._max_frame_msec == 80 and connection._frame_snapshots == 0,
		"samples: hiding keeps earlier visible frame peak and clears only partial frame count")
	connection._attach_match_state({"tick": 100})
	var returned_at := Time.get_ticks_msec()
	connection._set_page_visible(true)
	connection._handle_text(pong)
	connection._attach_match_state({"tick": 200})
	_check(connection.sent.size() == 1 and connection._received_snapshots == 2
		and connection._skipped_ticks == 1, "samples: tab return excludes hidden time and stale replies")
	# An overdue ping would report the FPS reading that still includes the hidden interval.
	connection._sample_frame(returned_at)
	connection._sample_frame(returned_at + 2099)
	_check(connection.sent.size() == 1 and connection._last_frame_msec == -1
		and connection._fps_min == 48 and connection._low_fps_msec == 120
		and connection._max_frame_msec == 80,
		"samples: tab return delays FPS and overdue pings without discarding earlier measurements")
	var ready_at := connection._fps_ready_msec
	connection._sample_frame(ready_at)
	_check(connection._max_frame_msec == 80, "samples: hidden time does not inflate the frame peak")
	_check(connection.sent.size() == 2 and connection.sent[1].type == "sample_ping"
		and connection._last_frame_msec == ready_at and connection._low_fps_msec == 120,
		"samples: the first fresh frame resumes reporting without counting the pause")
	connection._sample_frame(ready_at + 17)
	_check(connection._max_frame_msec == 80, "samples: shorter fresh frame keeps the earlier 80 ms peak")
	connection._sample_frame(ready_at + 117)
	_check(connection._max_frame_msec == 100, "samples: longer fresh frame updates the peak")
	connection._on_match_start({"matchId": "two", "map": start.map})
	connection._attach_match_state({"tick": 1})
	_check(not connection._client_samples and connection._received_snapshots == 0
		and connection._last_sample_tick == -1 and connection._skipped_ticks == 0
		and connection._last_socket_msec == -1 and connection._max_socket_gap == 0,
		"samples: a new match clears state and requires opt-in")
	connection.free()


## Overloaded connections close with 4002 (#445): the client must automatically reconnect, unlike 1008.
func _check_overloaded_reconnect() -> void:
	var connection := SampleConnection.new()
	connection._in_room = true
	connection._in_match = true
	connection._joined_on_socket = true
	connection._resume_token = "00000000-0000-4000-8000-000000000002"
	connection.status = connection.Status.ONLINE
	connection._on_closed(connection.OVERLOADED_CLOSE_CODE)
	_check(connection._in_match and connection._resume_deadline_msec > 0 and connection._retry_at_msec >= 0
		and connection.stop_reason == connection.StopReason.NONE,
		"overloaded (4002) in match: schedules automatic resume_match reconnect")

	connection._on_closed(1008)
	_check(not connection._in_match and connection.status == connection.Status.OFFLINE
		and connection.stop_reason == connection.StopReason.REFUSED,
		"policy close (1008) in match: stops with REFUSED and does not reconnect")

	connection._in_room = true
	connection._in_match = false
	connection._joined_on_socket = true
	connection.stop_reason = connection.StopReason.NONE
	connection.status = connection.Status.ONLINE
	connection._on_closed(connection.OVERLOADED_CLOSE_CODE)
	_check(connection.status == connection.Status.RECONNECTING and connection._retry_at_msec >= 0
		and connection.stop_reason == connection.StopReason.NONE,
		"overloaded (4002) in lobby: enters RECONNECTING and schedules rejoin")
	connection.free()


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
