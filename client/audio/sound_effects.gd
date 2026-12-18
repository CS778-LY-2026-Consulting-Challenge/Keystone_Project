extends Node
## Plays open-source bomb and danger warning sound effects (#143), the power-up, heal, hit and knockout sounds, a
## sound for each class skill (#430), the start countdown's beeps and the lobby and match music. Remembers the volume and mute between visits. The volume
## control in Settings and in the match menu (screens/ui/volume_control.tscn) changes them, and M mutes and unmutes on
## every screen.
##
## Runs as the autoload `SoundEffects` so any match or screen script can play
## audio without modifying another owner's scene. Uses a fixed pool of
## AudioStreamPlayer nodes with per-sound cooldowns so simultaneous chain
## explosions or tile warnings overlap cleanly without clipping in Web builds.

signal muted_changed(is_muted: bool)
## The volume as set_volume() takes it, from 0 to 1.
signal volume_changed(volume: float)

enum Sound {
	BOMB_PLACE,
	BOMB_EXPLODE,
	WARNING,
	POWER_UP,
	HEAL,
	HIT,
	KNOCKOUT,
	COUNTDOWN_BEEP,
	COUNTDOWN_GO,
	COLLAPSE_RUMBLE,
	COLLAPSE_CRACK,
	COLLAPSE_TICK,
	COLLAPSE_FALL,
	COLLAPSE_SAFE,
	SKILL_SELF_DESTRUCT,
	SKILL_HEAD_THROW,
	SKILL_LID_DOWN,
	SKILL_PARASITE,
	SKILL_CATCH,
}

const POOL_SIZE := 8
const MIN_VOLUME_DB := -60.0
const MAX_VOLUME_DB := 0.0
const SFX_BUS_NAME := &"SFX"
const MUSIC_BUS_NAME := &"Music"
## The lobby track plays on the home and lobby screens. In a match the match track plays until the final stage, when
## the last collapse is under way, and then the final-stage track.
enum Music {
	MATCH,
	FINAL_STAGE,
	LOBBY,
}
const _MUSIC_PATHS: Dictionary[Music, String] = {
	Music.MATCH: "res://assets/music/match.ogg",
	Music.FINAL_STAGE: "res://assets/music/final_stage.ogg",
	Music.LOBBY: "res://assets/music/lobby.ogg",
}
## The music sits under the sound effects so bombs stay easy to hear. The tracks are trimmed to the loudness of the
## final-stage track: the match track is about 4 dB louder and the lobby track about 2 dB quieter.
const MUSIC_VOLUME_DB := -14.0
const _MUSIC_TRIM_DB: Dictionary[Music, float] = {
	Music.MATCH: -4.0,
	Music.FINAL_STAGE: 0.0,
	Music.LOBBY: 2.0,
}
## Where the volume and mute are kept (IndexedDB in the web build).
const SETTINGS_PATH := "user://audio.cfg"
const MUSIC_FADE_SECONDS := 1.5
## How long the match track takes to fade out before the final-stage track starts.
const MUSIC_SWITCH_SECONDS := 0.8
const _LIMITER_CEILING_DB := -0.5
const _LIMITER_THRESHOLD_DB := -1.0

const _STREAM_PATHS: Dictionary[Sound, String] = {
	Sound.BOMB_PLACE: "res://assets/sounds/bomb_place.ogg",
	Sound.BOMB_EXPLODE: "res://assets/sounds/bomb_explode.ogg",
	Sound.WARNING: "res://assets/sounds/warning.ogg",
	Sound.POWER_UP: "res://assets/sounds/power_up.wav",
	Sound.HEAL: "res://assets/sounds/heal.wav",
	Sound.HIT: "res://assets/sounds/hit.wav",
	Sound.KNOCKOUT: "res://assets/sounds/knockout.wav",
	Sound.COUNTDOWN_BEEP: "res://assets/sounds/countdown_beep.wav",
	Sound.COUNTDOWN_GO: "res://assets/sounds/countdown_go.wav",
	Sound.COLLAPSE_RUMBLE: "res://assets/sounds/collapse_rumble.wav",
	Sound.COLLAPSE_CRACK: "res://assets/sounds/collapse_crack.wav",
	Sound.COLLAPSE_TICK: "res://assets/sounds/collapse_tick.wav",
	Sound.COLLAPSE_FALL: "res://assets/sounds/collapse_fall.wav",
	Sound.COLLAPSE_SAFE: "res://assets/sounds/collapse_safe.wav",
	Sound.SKILL_SELF_DESTRUCT: "res://assets/sounds/skill_self_destruct.wav",
	Sound.SKILL_HEAD_THROW: "res://assets/sounds/skill_head_throw.wav",
	Sound.SKILL_LID_DOWN: "res://assets/sounds/skill_lid_down.wav",
	Sound.SKILL_PARASITE: "res://assets/sounds/skill_parasite.wav",
	Sound.SKILL_CATCH: "res://assets/sounds/skill_catch.wav",
}

## The sound for each class skill (#430), by the state the skill puts its player in.
const SKILL_SOUNDS: Dictionary[String, Sound] = {
	"armed": Sound.SKILL_SELF_DESTRUCT,
	"flying": Sound.SKILL_HEAD_THROW,
	"hidden": Sound.SKILL_LID_DOWN,
	"riding": Sound.SKILL_PARASITE,
	"holding": Sound.SKILL_CATCH,
}

const _BASE_VOLUME_DB: Dictionary[Sound, float] = {
	Sound.BOMB_PLACE: -4.0,
	Sound.BOMB_EXPLODE: -2.0,
	Sound.WARNING: -3.0,
	Sound.POWER_UP: -6.0,
	Sound.HEAL: -6.0,
	Sound.HIT: -3.0,
	Sound.KNOCKOUT: -4.0,
	# Plain tones carry further than the other sounds at the same level.
	Sound.COUNTDOWN_BEEP: -9.0,
	Sound.COUNTDOWN_GO: -7.0,
	Sound.COLLAPSE_RUMBLE: -4.0,
	Sound.COLLAPSE_CRACK: -7.0,
	Sound.COLLAPSE_TICK: -8.0,
	Sound.COLLAPSE_FALL: -3.5,
	Sound.COLLAPSE_SAFE: -9.0,
	Sound.SKILL_SELF_DESTRUCT: -6.0,
	Sound.SKILL_HEAD_THROW: -6.0,
	Sound.SKILL_LID_DOWN: -7.0,
	Sound.SKILL_PARASITE: -5.0,
	Sound.SKILL_CATCH: -6.0,
}

## Minimum time between two plays of the same sound so bursts in a 99-player
## match do not stack identical waveforms on the same frame.
const _MIN_INTERVAL_MSEC: Dictionary[Sound, int] = {
	Sound.BOMB_PLACE: 60,
	Sound.BOMB_EXPLODE: 80,
	Sound.WARNING: 250,
	Sound.POWER_UP: 100,
	Sound.HEAL: 100,
	Sound.HIT: 100,
	Sound.KNOCKOUT: 150,
	Sound.COUNTDOWN_BEEP: 300,
	Sound.COUNTDOWN_GO: 300,
	Sound.COLLAPSE_RUMBLE: 400,
	Sound.COLLAPSE_CRACK: 180,
	Sound.COLLAPSE_TICK: 250,
	Sound.COLLAPSE_FALL: 250,
	Sound.COLLAPSE_SAFE: 250,
	Sound.SKILL_SELF_DESTRUCT: 120,
	Sound.SKILL_HEAD_THROW: 120,
	Sound.SKILL_LID_DOWN: 120,
	Sound.SKILL_PARASITE: 120,
	Sound.SKILL_CATCH: 120,
}

var _streams: Dictionary[Sound, AudioStream] = {}
var _players: Array[AudioStreamPlayer] = []
var _player_sounds: Array[Sound] = []
var _player_volume_offset_db: Array[float] = []
var _player_started_msec: Array[int] = []
var _last_played_msec: Dictionary[Sound, int] = {}
var _muted := false
var _volume_db := 0.0
var _music: AudioStreamPlayer
## A second music player that holds the final-stage track started and paused while the match track plays (#446).
## Starting an Ogg Vorbis stream sets up its decoder, which can stall a web page for a few frames: doing that when the
## match track starts means the final stage only unpauses this player and swaps it with _music.
var _music_spare: AudioStreamPlayer
## The track waiting in _music_spare, or -1 for none.
var _spare_track := -1
var _music_tween: Tween
var _music_streams: Dictionary[Music, AudioStream] = {}
var _music_track := Music.MATCH
## True from _start_music() until the music is stopped. While muted the player is paused, and Godot then reports
## playing as false, so this flag, not playing, says whether there is music to pause, resume or stop.
var _music_active := false
## Headless runs play no music, because a stream still playing at quit is reported as a leak. Checks that test the
## music turn this on and stop the music before they quit.
var music_in_headless := false


func _ready() -> void:
	_ensure_sfx_bus()
	_ensure_streams()
	_ensure_pool()
	# Checks run headless: they start from the defaults and keep no settings.
	if DisplayServer.get_name() != "headless":
		_load_settings()


## M mutes and unmutes on every screen, unless something took the key first, such as a name being typed.
func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	# Leave Cmd+M, Ctrl+M and the like to the system.
	if key == null or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	if key.pressed and not key.echo and key.keycode == KEY_M:
		toggle_mute()
		get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	stop_all()
	stop_music(false)
	_prime_spare(-1)
	if _music != null:
		_music.stream = null
	if _music_spare != null:
		_music_spare.stream = null
	_music_streams.clear()
	for player in _players:
		player.stream = null
	_streams.clear()


func play_bomb_place() -> bool:
	return play(Sound.BOMB_PLACE)


func play_bomb_explode() -> bool:
	return play(Sound.BOMB_EXPLODE)


func play_warning() -> bool:
	return play(Sound.WARNING)


func play_power_up() -> bool:
	return play(Sound.POWER_UP)


func play_heal() -> bool:
	return play(Sound.HEAL)


func play_hit() -> bool:
	return play(Sound.HIT)


## Only for a player your own bomb knocks out: match.gd plays nothing for knockouts between other players.
func play_knockout() -> bool:
	return play(Sound.KNOCKOUT)


## 3, 2 and 1 of the start countdown, one beep each.
func play_countdown_beep() -> bool:
	return play(Sound.COUNTDOWN_BEEP)


## GO! at the end of the start countdown: the same tone an octave higher, held longer.
func play_countdown_go() -> bool:
	return play(Sound.COUNTDOWN_GO)


## Low earth rumble when a collapse warning begins, attenuated by distance to the danger band.
func play_collapse_rumble(attenuation_db := 0.0) -> bool:
	return play(Sound.COLLAPSE_RUMBLE, attenuation_db)


## Rock fracture snap as cracks spread across collapsing tiles.
func play_collapse_crack(attenuation_db := 0.0, pitch_scale := 1.0) -> bool:
	return play(Sound.COLLAPSE_CRACK, attenuation_db, pitch_scale)


## Escalating retro pip for the final 3, 2, 1 seconds before a collapse wave drops.
func play_collapse_tick(seconds_left: int, attenuation_db := 0.0) -> bool:
	var pitch := 1.0
	if seconds_left <= 1:
		pitch = 1.42
	elif seconds_left == 2:
		pitch = 1.18
	return play(Sound.COLLAPSE_TICK, attenuation_db, pitch)


## Short crumbling rock sound when tiles drop into the void.
func play_collapse_fall(attenuation_db := 0.0) -> bool:
	return play(Sound.COLLAPSE_FALL, attenuation_db)


## Subtle ascending confirmation chime when stepping from collapsing ground onto safe ground.
func play_collapse_safe() -> bool:
	return play(Sound.COLLAPSE_SAFE)


## A class skill starting (#430): state is the skill state it puts the player in, as in shared/skill-rules.md. A
## rival's is quieter by attenuation_db. Unknown states play nothing.
func play_skill(state: String, attenuation_db := 0.0) -> bool:
	if not SKILL_SOUNDS.has(state):
		return false
	return play(SKILL_SOUNDS[state], attenuation_db)


## Starts the lobby track, looping, unless it is already playing. Fades out the match music first.
func play_lobby_music() -> void:
	if _is_music_active() and _music_track == Music.LOBBY and _music_tween == null:
		return
	_switch_music(Music.LOBBY)


## Fades out the match or final-stage track. Leaves the lobby track playing.
func stop_match_music() -> void:
	if _music_track != Music.LOBBY:
		stop_music()


## Fades out the lobby track, then starts the match track from the beginning, looping. While muted it starts when sound is turned back on.
## Headless runs (checks, the server preview) play no music: a stream still playing at quit is reported as a leak.
func play_music() -> void:
	_switch_music(Music.MATCH)


## Fades the match track out and starts the final-stage track, looping. Does nothing if it is already playing.
func play_final_stage_music() -> void:
	if _is_music_active() and _music_track == Music.FINAL_STAGE and _music_tween == null:
		return
	_switch_music(Music.FINAL_STAGE)


## Fades out what is playing, then starts track. Starts it at once when nothing is playing,
## and when muted: there is nothing to hear fade.
func _switch_music(track: Music) -> void:
	if not _is_music_active() or _music_tween != null or _muted or not is_inside_tree():
		_start_music(track)
		return
	# The new track counts as current from now, so stop_match_music() during the fade leaves the lobby track alone.
	_music_track = track
	_music_tween = create_tween()
	_music_tween.tween_property(_music, "volume_db", MIN_VOLUME_DB, MUSIC_SWITCH_SECONDS)
	_music_tween.tween_callback(_start_music.bind(track))


func current_music() -> Music:
	return _music_track


func _start_music(track: Music) -> void:
	if not is_inside_tree() or (DisplayServer.get_name() == "headless" and not music_in_headless):
		return
	_ensure_music()
	var stream: AudioStream = _music_streams.get(track)
	if stream == null:
		return
	_kill_music_tween()
	_music_track = track
	if _spare_track == track and _music_spare.has_stream_playback():
		# Already started and paused: swap the players and unpause it (or keep it paused while muted).
		_swap_music_players()
		_music.volume_db = _music_volume_db()
		_music.stream_paused = _muted
	else:
		_music.stream = stream
		_music.volume_db = _music_volume_db()
		# play() clears stream_paused, so pause after it: muted music must stay silent.
		_music.play()
		_music.stream_paused = _muted
	_music_active = true
	# The final-stage track follows the match track, so have it ready.
	_prime_spare(Music.FINAL_STAGE if track == Music.MATCH else -1)


## Starts track, silent and paused, on the spare player, or with -1 stops the spare.
func _prime_spare(track: int) -> void:
	if _music_spare == null or track == _spare_track:
		return
	_music_spare.stop()
	_music_spare.stream_paused = false
	_spare_track = -1
	var stream: AudioStream = _music_streams.get(track) if track >= 0 else null
	if stream == null:
		return
	_music_spare.stream = stream
	_music_spare.volume_db = MIN_VOLUME_DB
	_music_spare.play()
	_music_spare.stream_paused = true
	_spare_track = track


## Makes the spare player the music player. The checks find the playing one by its name, MusicPlayer.
func _swap_music_players() -> void:
	var old := _music
	old.stop()
	old.stream_paused = false
	old.name = "MusicPlayerOld"
	_music = _music_spare
	_music.name = "MusicPlayer"
	_music_spare = old
	_music_spare.name = "MusicPlayerSpare"
	_spare_track = -1


## Fades the match music out, or stops it at once when fade is false.
## Muted music stops at once: there is nothing to hear fade.
func stop_music(fade := true) -> void:
	if not _is_music_active():
		return
	_kill_music_tween()
	if not fade or _muted or not is_inside_tree():
		_stop_music_now()
		return
	_music_tween = create_tween()
	_music_tween.tween_property(_music, "volume_db", MIN_VOLUME_DB, MUSIC_FADE_SECONDS)
	_music_tween.tween_callback(_stop_music_now)


func is_music_playing() -> bool:
	return _is_music_active() and _music.playing and not _music.stream_paused


func _is_music_active() -> bool:
	return _music != null and _music_active


## Stops the music so that unmuting later does not resume it.
func _stop_music_now() -> void:
	_music_tween = null
	_music_active = false
	if _music == null:
		return
	_music.stop()
	_music.stream_paused = false
	_prime_spare(-1)


## Plays a registered sound effect. Returns true if playback started, or false
## if muted, not in the scene tree, throttled by the per-sound cooldown, or
## missing a stream.
func play(sound: Sound, volume_offset_db := 0.0, pitch_scale := 1.0) -> bool:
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
	player.pitch_scale = clampf(pitch_scale, 0.5, 2.0)
	player.volume_db = _effective_volume_db(sound, volume_offset_db)
	player.play()
	_player_sounds[index] = sound
	_player_volume_offset_db[index] = volume_offset_db
	_player_started_msec[index] = now_msec
	_last_played_msec[sound] = now_msec
	return true


func set_muted(muted: bool) -> void:
	if _muted == muted:
		return
	_muted = muted
	if _muted:
		stop_all()
	if _is_music_active():
		_music.stream_paused = _muted
	_save_settings()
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
			_players[i].volume_db = _effective_volume_db(_player_sounds[i], _player_volume_offset_db[i])
	if _is_music_active() and _music_tween == null:
		_music.volume_db = _music_volume_db()


func get_volume_db() -> float:
	return _volume_db


## The volume as the slider shows it: 0 is silent and 1 is full volume.
func get_volume() -> float:
	return 0.0 if _volume_db <= MIN_VOLUME_DB else db_to_linear(_volume_db)


func set_volume(linear: float) -> void:
	set_volume_db(MIN_VOLUME_DB if linear <= 0.0 else linear_to_db(clampf(linear, 0.0, 1.0)))
	_save_settings()
	volume_changed.emit(get_volume())


func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		return
	set_volume_db(float(config.get_value("audio", "volume_db", 0.0)))
	_muted = bool(config.get_value("audio", "muted", false))


func _save_settings() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var config := ConfigFile.new()
	config.set_value("audio", "volume_db", _volume_db)
	config.set_value("audio", "muted", _muted)
	config.save(SETTINGS_PATH)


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
		_player_volume_offset_db.append(0.0)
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


func _effective_volume_db(sound: Sound, volume_offset_db := 0.0) -> float:
	return clampf(_volume_db + float(_BASE_VOLUME_DB.get(sound, 0.0)) + volume_offset_db, MIN_VOLUME_DB, MAX_VOLUME_DB)


func _ensure_music() -> void:
	if _music != null:
		return
	if AudioServer.get_bus_index(MUSIC_BUS_NAME) == -1:
		var bus_index := AudioServer.bus_count
		AudioServer.add_bus(bus_index)
		AudioServer.set_bus_name(bus_index, MUSIC_BUS_NAME)
		AudioServer.set_bus_send(bus_index, &"Master")
	_music = AudioStreamPlayer.new()
	_music.name = "MusicPlayer"
	_music.bus = MUSIC_BUS_NAME
	_music.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(_music)
	_music_spare = AudioStreamPlayer.new()
	_music_spare.name = "MusicPlayerSpare"
	_music_spare.bus = MUSIC_BUS_NAME
	_music_spare.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(_music_spare)
	for track: Music in _MUSIC_PATHS:
		var stream := load(_MUSIC_PATHS[track]) as AudioStreamOggVorbis
		if stream == null:
			push_error("SoundEffects: failed to load music at %s." % _MUSIC_PATHS[track])
			continue
		stream.loop = true
		_music_streams[track] = stream


func _kill_music_tween() -> void:
	if _music_tween != null:
		_music_tween.kill()
		_music_tween = null


func _music_volume_db() -> float:
	return clampf(_volume_db + MUSIC_VOLUME_DB + float(_MUSIC_TRIM_DB.get(_music_track, 0.0)), MIN_VOLUME_DB, MAX_VOLUME_DB)
