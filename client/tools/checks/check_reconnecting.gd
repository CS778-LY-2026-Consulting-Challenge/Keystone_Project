## Checks the reconnecting notice (#114): Connection reports a stall when a match goes quiet, and main.tscn shows the
## notice, with its Wi-Fi sign lighting up arc by arc, until messages come back. It needs no server: it sets
## Connection's match state by hand.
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

	main.free()
	if _failures == 0:
		print("All %d reconnecting notice checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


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


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: %s" % what)
