## Checks the match HUD (#106): hearts, the timer, the final stage notice and its warning sound (#204).
## It needs no server: it feeds match_start and snapshots straight to match.tscn, and match_start through
## the JSON checks in network/protocol_v0.gd (#103).
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_hud.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const HudView = preload("res://match/hud/hud.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
## Loaded when the checks start, not preloaded: match.gd uses the Connection autoload, which does not exist yet
## while Godot compiles this script.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(8, 6)
const YOU := 1
const MATCH_DURATION_MS := 30000
const FINAL_STAGE_AT_MS := 20000

class WarningSoundSpy extends Node:
	var plays := 0

	func play_warning() -> void:
		plays += 1


var _checks := 0
var _failures := 0


func _initialize() -> void:
	root.get_node("SoundEffects").set_muted(true)
	_check_json_match_start()
	await _check_hearts()
	await _check_player_count_and_controls()
	await _check_combat_stats()
	await _check_countdown_and_final_stage()
	await _check_without_timer_fields()
	await _check_late_arrival()
	await _check_warning_sound()
	if _failures == 0:
		print("All %d HUD checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


## The timer fields pass ProtocolV0's checks as integers, and a bad value rejects match_start as any bad field does.
func _check_json_match_start() -> void:
	var message := _json_match_start({"matchDurationMs": MATCH_DURATION_MS, "finalStageAtMs": FINAL_STAGE_AT_MS})
	_check(ProtocolV0.decode_fields(message, Vector2i.ZERO), "JSON match_start with timer fields: valid")
	_check(message.matchDurationMs is int and message.finalStageAtMs is int, "JSON match_start: timer fields are ints")
	_check(ProtocolV0.decode_fields(_json_match_start({}), Vector2i.ZERO), "JSON match_start without them: valid")
	_check(not ProtocolV0.decode_fields(_json_match_start({"matchDurationMs": 0}), Vector2i.ZERO),
		"JSON match_start: matchDurationMs 0 rejected")
	_check(not ProtocolV0.decode_fields(_json_match_start({"finalStageAtMs": 1.5}), Vector2i.ZERO),
		"JSON match_start: fractional finalStageAtMs rejected")


func _check_hearts() -> void:
	var view := await _start_match("hearts", {})
	var hearts: Control = _hud(view)._hearts
	_apply(view, "hearts", 1, [_player(YOU, 3), _player(2, 1)])
	_check(hearts.hearts == 3, "hearts: yours, not another player's")
	_check(not hearts.is_processing(), "hearts: nothing flashes at the start")

	_apply(view, "hearts", 2, [_player(YOU, 2), _player(2, 1)])
	_check(hearts.hearts == 2, "hearts: one lost")
	_check(hearts.is_processing() and hearts._is_flash_on(2), "hearts: the lost one flashes")
	_check(not hearts._is_flash_on(1), "hearts: the others do not flash")
	hearts._process(hearts.LOSS_FLASH_STEP * 1.5)
	_check(not hearts._is_flash_on(2), "hearts: the flash goes off between steps")
	hearts._process(hearts.LOSS_FLASH_TIME)
	_check(not hearts.is_processing() and not hearts._is_flash_on(2), "hearts: the flash ends")

	_apply(view, "hearts", 3, [_player(YOU, 0), _player(2, 1)])
	_check(hearts.hearts == 0, "hearts: none when knocked out")
	_check(hearts._is_flash_on(0) and hearts._is_flash_on(1), "hearts: both lost at once flash")

	# A server without combat sends no hp: 3 hearts.
	var no_hp := _player(YOU, 3)
	no_hp.erase("hp")
	_apply(view, "hearts", 4, [no_hp])
	_check(hearts.hearts == 3, "hearts: no hp counts as 3")
	view.free()


func _check_player_count_and_controls() -> void:
	var view := await _start_match("counts", {})
	var hud := _hud(view)
	_check(hud._player_count.text == "Alive 2 / 2", "players: starts from the roster")
	_check(hud._controls_hint.visible, "controls: visible while playing")
	var hint_box: StyleBox = hud._controls_hint.get_theme_stylebox("panel")
	_check(hint_box.get("see_through") == true and hint_box.get("opacity") < 1.0,
		"controls: the hint lets the map show through")
	_apply(view, "counts", 1, [_player(YOU, 3), _player(2, 0)])
	_check(hud._player_count.text == "Alive 1 / 2", "players: knockout reduces alive count, not total")
	_check(hud._controls_hint.visible, "controls: another player's knockout keeps your hints")
	view.apply_snapshot({"matchId": "counts", "tick": 0, "players": [_player(YOU, 3), _player(2, 3)]})
	_check(hud._player_count.text == "Alive 1 / 2", "players: stale snapshot cannot restore alive count")
	_apply(view, "counts", 2, [_player(YOU, 0), _player(2, 0)])
	_check(hud._player_count.text == "Alive 0 / 2", "players: zero survivors")
	_check(not hud._controls_hint.visible, "controls: hidden when knocked out")
	_restart(view, "counts-2", {})
	_check(hud._player_count.text == "Alive 2 / 2" and hud._controls_hint.visible, "new match: count and hints reset")
	var legacy_player := _player(YOU, 3)
	legacy_player.erase("hp")
	_apply(view, "counts-2", 1, [legacy_player, _player(2, 3)],
		{"result": {"winnerSquadId": 1, "reason": "time_limit"}})
	_check(hud._player_count.text == "Alive 2 / 2", "players: missing hp counts as alive")
	_check(not hud._controls_hint.visible, "controls: hidden when match ends with survivors")
	view.free()


func _check_combat_stats() -> void:
	var view := await _start_match("stats", {})
	var hud := _hud(view)
	var live: Control = hud._combat_stats
	_check(not live.visible, "combat stats: hidden until the server supplies totals")
	_apply(view, "stats", 1, [_player(YOU, 3), _player(2, 3)], {"combatStats": {"kills": 0, "damage": 0}})
	_check(live.visible and live._kills_value.text == "0" and live._damage_value.text == "0",
		"combat stats: both counters show their initial zero")
	_apply(view, "stats", 2, [_player(YOU, 0), _player(2, 3)], {"combatStats": {"kills": 1, "damage": 2}})
	view._results.get_node("%Spectate").button_pressed = true
	_check(live.visible and live._kills_value.text == "1" and live._damage_value.text == "2",
		"combat stats: spectating shows your own totals")
	_apply(view, "stats", 3, [_player(YOU, 0), _player(2, 3)], {
		"result": {"winnerSquadId": 2, "reason": "last_squad"},
		"squadRank": 2,
		"combatStats": {"kills": 2, "damage": 3},
	})
	var results: Control = view._results._screen
	_check(results.is_visible_in_tree() and results.get_node("%KillsValue").text == "2" and results.get_node("%DamageValue").text == "3",
		"combat stats: results include changes from the final tick")
	_restart(view, "stats-2", {})
	_check(not live.visible and not results.is_visible_in_tree(), "combat stats: reset when a new match starts")
	view.free()


func _check_countdown_and_final_stage() -> void:
	var view := await _start_match("final", {"matchDurationMs": MATCH_DURATION_MS, "finalStageAtMs": FINAL_STAGE_AT_MS})
	var hud := _hud(view)
	var timer: Label = hud._timer
	var notice: Label = hud._final_stage
	_check(timer.text == "0:30", "countdown: the full time before the first snapshot")
	_apply(view, "final", 1, [_player(YOU, 3)])
	_check(timer.text == "0:30", "countdown: rounds up, so 29.95 s left shows 0:30")
	_apply(view, "final", 21, [_player(YOU, 3)])
	_check(timer.text == "0:29", "countdown: 28.95 s left shows 0:29")

	_apply(view, "final", _tick_at(FINAL_STAGE_AT_MS) - 1, [_player(YOU, 3)])
	_check(not notice.visible and _timer_color(timer) == UiArt.palette.text, "final stage: nothing before it starts")
	_apply(view, "final", _tick_at(FINAL_STAGE_AT_MS), [_player(YOU, 3)])
	_check(notice.visible, "final stage: the notice shows when it starts")
	_check(timer.text == "0:10" and _timer_color(timer) == UiArt.palette.red, "final stage: the timer turns red")
	hud._notice_tween.custom_step(HudView.FINAL_STAGE_NOTICE_TIME - 0.1)
	_check(notice.visible, "final stage: the notice stays for FINAL_STAGE_NOTICE_TIME")
	hud._notice_tween.custom_step(0.2)
	_check(not notice.visible, "final stage: the notice goes after FINAL_STAGE_NOTICE_TIME")

	_apply(view, "final", _tick_at(MATCH_DURATION_MS + 1000), [_player(YOU, 3)])
	_check(timer.text == "0:00", "countdown: stays at 0:00 once time is up")

	# A new match starts the HUD again.
	_restart(view, "final-2", {"matchDurationMs": MATCH_DURATION_MS})
	_check(timer.text == "0:30" and _timer_color(timer) == UiArt.palette.text, "new match: timer reset")
	_check(not notice.visible and hud._hearts.hearts == 3, "new match: no notice, 3 hearts")
	view.free()


## A server without #107 sends no timer fields: the timer counts up and no notice shows.
func _check_without_timer_fields() -> void:
	var view := await _start_match("plain", {})
	var hud := _hud(view)
	_check(hud._timer.text == "0:00", "no timer fields: starts at 0:00")
	_apply(view, "plain", 1300, [_player(YOU, 3)])
	_check(hud._timer.text == "1:05", "no timer fields: counts up")
	_check(not hud._final_stage.visible and _timer_color(hud._timer) == UiArt.palette.text,
		"no timer fields: no final stage")
	view.free()


## A client that arrives after the final stage started, for example after a resume, shows only what is left of
## the notice, and the red timer.
func _check_late_arrival() -> void:
	var fields := {"matchDurationMs": MATCH_DURATION_MS, "finalStageAtMs": FINAL_STAGE_AT_MS}
	var view := await _start_match("late", fields)
	var hud := _hud(view)
	_apply(view, "late", _tick_at(FINAL_STAGE_AT_MS + 1000), [_player(YOU, 3)])
	_check(hud._final_stage.visible, "late by 1 s: the notice shows")
	_restart(view, "late-2", fields)
	_apply(view, "late-2", _tick_at(FINAL_STAGE_AT_MS + 8000), [_player(YOU, 3)])
	_check(not hud._final_stage.visible, "late by 8 s: no notice")
	_check(_timer_color(hud._timer) == UiArt.palette.red, "late by 8 s: the timer is red")
	view.free()


func _check_warning_sound() -> void:
	var fields := {"matchDurationMs": MATCH_DURATION_MS, "finalStageAtMs": FINAL_STAGE_AT_MS}
	var view := await _start_match("warning-sound", fields)
	var sound_effects := root.get_node("SoundEffects")
	sound_effects.name = "RealSoundEffects"
	var spy := WarningSoundSpy.new()
	spy.name = "SoundEffects"
	root.add_child(spy)
	var players := [_player(YOU, 3)]
	var start_tick := _tick_at(FINAL_STAGE_AT_MS)
	_apply(view, "warning-sound", start_tick - 1, players)
	_check(spy.plays == 0, "warning sound: quiet before the final stage")
	_apply(view, "warning-sound", start_tick, players)
	_check(spy.plays == 1 and _hud(view)._final_stage.visible, "warning sound: plays with the final-stage notice alone")
	var plays := spy.plays
	_apply(view, "warning-sound", start_tick + 1, players)
	_check(spy.plays == plays, "warning sound: the next snapshot does not replay the notice")

	_restart(view, "warning-overlap", fields)
	spy.plays = 0
	_apply(view, "warning-overlap", 1, players, {"collapseWarning": {"currentInset": 0, "nextInset": 1}})
	_check(spy.plays == 1, "warning sound: still plays for a collapse warning on its own")
	var final_wave := {"collapseWarning": {"currentInset": 1, "nextInset": 2}}
	spy.plays = 0
	_apply(view, "warning-overlap", start_tick, players, final_wave)
	_check(spy.plays == 1, "warning sound: simultaneous final-stage and collapse cues play once")
	_apply(view, "warning-overlap", start_tick + 1, players, final_wave)
	_check(spy.plays == 1, "warning sound: the same wave does not replay on another tick")

	_restart(view, "warning-late", fields)
	spy.plays = 0
	_apply(view, "warning-late", _tick_at(FINAL_STAGE_AT_MS + 1000), players)
	_check(spy.plays == 1 and _hud(view)._final_stage.visible, "warning sound: plays when a late snapshot still shows the notice")

	_restart(view, "warning-expired", fields)
	spy.plays = 0
	_apply(view, "warning-expired", _tick_at(FINAL_STAGE_AT_MS + 8000), players)
	_check(spy.plays == 0, "warning sound: no cue when the final-stage notice has expired")

	_restart(view, "warning-finished", fields)
	_apply(view, "warning-finished", start_tick, players, {"result": {"winnerSquadId": 1, "reason": "last_squad"}})
	_check(spy.plays == 0, "warning sound: no cue on the result snapshot")

	spy.free()
	sound_effects.name = "SoundEffects"
	view.free()


func _start_match(match_id: String, fields: Dictionary) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	_restart(view, match_id, fields)
	return view


func _restart(view: Node2D, match_id: String, fields: Dictionary) -> void:
	var match_start := {"matchId": match_id, "tick": 0, "map": {
		"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y),
	}, "roster": [
		{"playerId": YOU, "squadId": 1, "displayName": "you"},
		{"playerId": 2, "squadId": 2, "displayName": "rival"},
	]}
	match_start.merge(fields)
	view.start_match(match_start, YOU)


func _apply(view: Node2D, match_id: String, tick: int, players: Array, fields: Dictionary = {}) -> void:
	var snapshot := {"matchId": match_id, "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50, "players": players,
		"bombs": [], "explosions": [], "tileChanges": []}
	snapshot.merge(fields)
	_check(view.apply_snapshot(snapshot), "snapshot %d applied" % tick)


## The snapshot tick at a time in ms: 50 ms per tick at 20 Hz.
func _tick_at(ms: int) -> int:
	return floori(ms / 50.0)


func _player(id: int, hp: int) -> Dictionary:
	var player := {"playerId": id, "squadId": id, "x": id, "y": 1, "facing": "down", "hp": hp, "invulnerableUntilMs": 0}
	if hp == 0:
		player["knockout"] = {"cause": "bomb", "tick": 0, "bombId": 1, "ownerPlayerId": 2, "ownerSquadId": 2}
	return player


## A match_start as Godot reads it from JSON, where every number is a float, with extra fields added.
func _json_match_start(fields: Dictionary) -> Dictionary:
	var message := {"v": 0, "type": "match_start", "matchId": "json", "tick": 0,
		"map": {"width": 3, "height": 1, "tiles": "..."},
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}]}
	message.merge(fields)
	return JSON.parse_string(JSON.stringify(message))


func _hud(view: Node2D) -> HudView:
	return view._hud


func _timer_color(timer: Label) -> Color:
	return timer.get_theme_color("font_color")


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
