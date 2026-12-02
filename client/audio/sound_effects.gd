extends Node
## Plays open-source bomb and danger warning sound effects (#143).
##
## Runs as the autoload `SoundEffects` so any match or screen script can play
## audio without modifying another owner's scene. Uses a fixed pool of
## AudioStreamPlayer nodes with per-sound cooldowns so simultaneous chain
## explosions or tile warnings overlap cleanly without clipping in Web builds.

signal muted_changed(is_muted: bool)

enum Sound {
	BOMB_PLACE,
	BOMB_EXPLODE,
	WARNING,
}

const POOL_SIZE := 8
const MIN_VOLUME_DB := -60.0
const MAX_VOLUME_DB := 0.0
const SFX_BUS_NAME := &"SFX"
const _LIMITER_CEILING_DB := -0.5
const _LIMITER_THRESHOLD_DB := -1.0

const _STREAM_PATHS: Dictionary[Sound, String] = {
	Sound.BOMB_PLACE: "res://assets/sounds/bomb_place.ogg",
	Sound.BOMB_EXPLODE: "res://assets/sounds/bomb_explode.ogg",
	Sound.WARNING: "res://assets/sounds/warning.ogg",
}

const _BASE_VOLUME_DB: Dictionary[Sound, float] = {
	Sound.BOMB_PLACE: -4.0,
	Sound.BOMB_EXPLODE: -2.0,
	Sound.WARNING: -3.0,
}

## Minimum time between two plays of the same sound so bursts in a 99-player
## match do not stack identical waveforms on the same frame.
const _MIN_INTERVAL_MSEC: Dictionary[Sound, int] = {
	Sound.BOMB_PLACE: 60,
	Sound.BOMB_EXPLODE: 80,
	Sound.WARNING: 250,
}

var _streams: Dictionary[Sound, AudioStream] = {}
var _players: Array[AudioStreamPlayer] = []
var _player_sounds: Array[Sound] = []
var _player_started_msec: Array[int] = []
var _last_played_msec: Dictionary[Sound, int] = {}
var _muted := false
var _volume_db := 0.0


func _ready() -> void:
	_ensure_sfx_bus()
	_ensure_streams()
	_ensure_pool()


func _exit_tree() -> void:
	stop_all()
	for player in _players:
		player.stream = null
	_streams.clear()


func play_bomb_place() -> bool:
	return play(Sound.BOMB_PLACE)


func play_bomb_explode() -> bool:
	return play(Sound.BOMB_EXPLODE)


func play_warning() -> bool:
	return play(Sound.WARNING)


## Plays a registered sound effect. Returns true if playback started, or false
## if muted, not in the scene tree, throttled by the per-sound cooldown, or
## missing a stream.
func play(sound: Sound) -> bool:
	if _muted or not is_inside_tree():
		return false

	_ensure_streams()
	var stream: AudioStream = _streams.get(sound)
	if stream == null:
		push_error("SoundEffects: missing AudioStream for sound %d." % sound)
		return false

	_ensure_pool()
	var now_msec := Time.get_ticks_msec()
	var min_interval := int(_MIN_INTERVAL_MSEC.get(sound, 0))
	if _last_played_msec.has(sound) and now_msec - _last_played_msec[sound] < min_interval:
		return false

	var index := _pick_player_index()
	var player := _players[index]
	player.stop()
	player.stream = stream
	player.volume_db = _effective_volume_db(sound)
	player.play()
	_player_sounds[index] = sound
	_player_started_msec[index] = now_msec
	_last_played_msec[sound] = now_msec
	return true


func set_muted(muted: bool) -> void:
	if _muted == muted:
		return
	_muted = muted
	if _muted:
		stop_all()
	muted_changed.emit(_muted)


func is_muted() -> bool:
	return _muted


func toggle_mute() -> bool:
	set_muted(not _muted)
	return _muted


func set_volume_db(db: float) -> void:
	if not is_finite(db):
		push_error("SoundEffects: volume_db must be finite.")
		return
	_volume_db = clampf(db, MIN_VOLUME_DB, MAX_VOLUME_DB)
	for i in _players.size():
		if _players[i].playing:
			_players[i].volume_db = _effective_volume_db(_player_sounds[i])


func get_volume_db() -> float:
	return _volume_db


func stop_all() -> void:
	for i in _players.size():
		_players[i].stop()
		_player_started_msec[i] = 0
	_last_played_msec.clear()


func active_player_count() -> int:
	var count := 0
	for player in _players:
		if player.playing:
			count += 1
	return count


func _ensure_streams() -> void:
	if not _streams.is_empty():
		return
	for sound: Sound in _STREAM_PATHS:
		var path := _STREAM_PATHS[sound]
		var stream := load(path) as AudioStream
		if stream == null:
			push_error("SoundEffects: failed to load audio stream at %s." % path)
			continue
		_streams[sound] = stream


func _ensure_sfx_bus() -> void:
	var bus_index := AudioServer.get_bus_index(SFX_BUS_NAME)
	if bus_index == -1:
		bus_index = AudioServer.bus_count
		AudioServer.add_bus(bus_index)
		AudioServer.set_bus_name(bus_index, SFX_BUS_NAME)
		AudioServer.set_bus_send(bus_index, &"Master")

	for effect_index in AudioServer.get_bus_effect_count(bus_index):
		if AudioServer.get_bus_effect(bus_index, effect_index) is AudioEffectLimiter:
			return

	var limiter := AudioEffectLimiter.new()
	limiter.ceiling_db = _LIMITER_CEILING_DB
	limiter.threshold_db = _LIMITER_THRESHOLD_DB
	AudioServer.add_bus_effect(bus_index, limiter)


func _ensure_pool() -> void:
	if not _players.is_empty():
		return
	_ensure_sfx_bus()
	for i in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer_%d" % i
		player.bus = SFX_BUS_NAME
		# Web exports default to Sample playback, which bypasses audio bus effects.
		player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
		add_child(player)
		_players.append(player)
		_player_sounds.append(Sound.BOMB_PLACE)
		_player_started_msec.append(0)


func _pick_player_index() -> int:
	for i in _players.size():
		if not _players[i].playing:
			return i

	# Reuse the oldest active player when the pool is full.
	var oldest_index := 0
	var oldest_msec := _player_started_msec[0]
	for i in range(1, _players.size()):
		if _player_started_msec[i] < oldest_msec:
			oldest_msec = _player_started_msec[i]
			oldest_index = i
	return oldest_index


func _effective_volume_db(sound: Sound) -> float:
	return clampf(_volume_db + float(_BASE_VOLUME_DB.get(sound, 0.0)), MIN_VOLUME_DB, MAX_VOLUME_DB)
