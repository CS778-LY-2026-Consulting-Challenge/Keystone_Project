## Builds the start countdown and staged collapse warning sounds in assets/sounds/ from synthesized waveforms, so
## they need no recording or sample pack:
## - countdown_beep.wav / countdown_go.wav: 3, 2, 1 and GO! of the start countdown
## - collapse_rumble.wav: low earth rumble when a collapse warning begins
## - collapse_crack.wav: crisp rock fracture snap as cracks spread
## - collapse_tick.wav: urgent retro arcade countdown pip for the final 3-2-1 seconds
## - collapse_fall.wav: short crumbling rock cascade when tiles drop
## - collapse_safe.wav: subtle ascending chime when stepping from danger onto safe ground
## - skill_*.wav: one for each class skill (#430): Hothead's fuse hiss, Nugget's head launch, Pot's lid clang,
##   Mushy's squishy hop and Magnet's magnetic pull
## Each sound is deterministic (identical on every run).
## Run from the repo root:
##   godot --headless --path client --script res://tools/sounds/make_sounds.gd
## Then import the new files once (godot --headless --path client --import) and commit them with their .import files.
extends SceneTree

const RATE := 44100
const BEEP_PATH := "res://assets/sounds/countdown_beep.wav"
const GO_PATH := "res://assets/sounds/countdown_go.wav"
const COLLAPSE_RUMBLE_PATH := "res://assets/sounds/collapse_rumble.wav"
const COLLAPSE_CRACK_PATH := "res://assets/sounds/collapse_crack.wav"
const COLLAPSE_TICK_PATH := "res://assets/sounds/collapse_tick.wav"
const COLLAPSE_FALL_PATH := "res://assets/sounds/collapse_fall.wav"
const COLLAPSE_SAFE_PATH := "res://assets/sounds/collapse_safe.wav"
const SKILL_SELF_DESTRUCT_PATH := "res://assets/sounds/skill_self_destruct.wav"
const SKILL_HEAD_THROW_PATH := "res://assets/sounds/skill_head_throw.wav"
const SKILL_LID_DOWN_PATH := "res://assets/sounds/skill_lid_down.wav"
const SKILL_PARASITE_PATH := "res://assets/sounds/skill_parasite.wav"
const SKILL_CATCH_PATH := "res://assets/sounds/skill_catch.wav"
## A5 for the beeps and A6 for GO!.
const BEEP_HZ := 880.0
const GO_HZ := 1760.0
## Harmonics above this are left out: they only add hiss.
const HARMONIC_LIMIT_HZ := 9000.0
## Harmonic n is 1 / n^HARMONIC_FALLOFF as loud as the first. A true square wave has 1.
const HARMONIC_FALLOFF := 1.4
## The loudest sample, as a share of full scale (about -4.4 dBFS). SoundEffects sets the playing volume.
const PEAK := 0.6
## Every sound starts over ATTACK_SECONDS and ends with a fade of FADE_SECONDS, so it never clicks.
const ATTACK_SECONDS := 0.004
const FADE_SECONDS := 0.01


func _initialize() -> void:
	var beep := _tone(0.16, BEEP_HZ, 0.04, 0.05)
	# GO! rings longer, with the beep's note under it and a little vibrato once it has started.
	var go := _mix(_tone(0.6, GO_HZ, 0.18, 0.16, 6.0, 0.004), _tone(0.6, BEEP_HZ, 0.18, 0.16), 0.35)
	var collapse_rumble := _build_collapse_rumble()
	var collapse_crack := _build_collapse_crack()
	var collapse_tick := _build_collapse_tick()
	var collapse_fall := _build_collapse_fall()
	var collapse_safe := _build_collapse_safe()
	var failed := false
	for entry: Array in [
		[BEEP_PATH, beep],
		[GO_PATH, go],
		[COLLAPSE_RUMBLE_PATH, collapse_rumble],
		[COLLAPSE_CRACK_PATH, collapse_crack],
		[COLLAPSE_TICK_PATH, collapse_tick],
		[COLLAPSE_FALL_PATH, collapse_fall],
		[COLLAPSE_SAFE_PATH, collapse_safe],
		[SKILL_SELF_DESTRUCT_PATH, _build_skill_self_destruct()],
		[SKILL_HEAD_THROW_PATH, _build_skill_head_throw()],
		[SKILL_LID_DOWN_PATH, _build_skill_lid_down()],
		[SKILL_PARASITE_PATH, _build_skill_parasite()],
		[SKILL_CATCH_PATH, _build_skill_catch()],
	]:
		var error := _save(entry[0], entry[1])
		if error != OK:
			printerr("Could not write %s (error %d)." % [entry[0], error])
			failed = true
		else:
			print("Wrote %s (%.2f s)." % [entry[0], (entry[1] as PackedFloat32Array).size() / float(RATE)])
	quit(1 if failed else 0)


## One note: a quick attack, full volume for hold seconds, then an exponential decay with time constant decay
## seconds, and a fade over the last FADE_SECONDS. Vibrato of depth (a share of the pitch) at vibrato_hz starts after
## the hold.
func _tone(seconds: float, hz: float, hold: float, decay: float, vibrato_hz := 0.0, depth := 0.0) -> PackedFloat32Array:
	var samples := PackedFloat32Array()
	samples.resize(int(seconds * RATE))
	var phase := 0.0
	for i in samples.size():
		var t := float(i) / RATE
		var pitch := hz
		if depth > 0.0 and t > hold:
			pitch *= 1.0 + depth * sin(TAU * vibrato_hz * (t - hold))
		phase = fmod(phase + TAU * pitch / RATE, TAU)
		var wave := 0.0
		var n := 1
		while n * hz <= HARMONIC_LIMIT_HZ:
			wave += sin(n * phase) / pow(n, HARMONIC_FALLOFF)
			n += 2
		var envelope := minf(1.0, t / ATTACK_SECONDS)
		if t > ATTACK_SECONDS + hold:
			envelope *= exp(-(t - ATTACK_SECONDS - hold) / decay)
		envelope *= clampf((seconds - t) / FADE_SECONDS, 0.0, 1.0)
		samples[i] = wave * envelope
	return samples


## a with b added at the given share of its volume. Both are the same length.
func _mix(a: PackedFloat32Array, b: PackedFloat32Array, share: float) -> PackedFloat32Array:
	var mixed := a.duplicate()
	for i in mixed.size():
		mixed[i] += b[i] * share
	return mixed


## Scales the samples so the loudest is PEAK and writes them as 16-bit mono WAV.
func _save(path: String, samples: PackedFloat32Array) -> Error:
	var loudest := 0.0
	for sample in samples:
		loudest = maxf(loudest, absf(sample))
	if loudest <= 0.0:
		loudest = 1.0
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(round(samples[i] / loudest * PEAK * 32767.0)))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = data
	return stream.save_to_wav(ProjectSettings.globalize_path(path))


## Deterministic pseudo-random noise in [-1.0, 1.0] for rock cracks and rumbles.
func _noise(seed_value: int, count: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out := PackedFloat32Array()
	out.resize(count)
	for i in count:
		out[i] = rng.randf_range(-1.0, 1.0)
	return out


## Low earth rumble when a collapse warning begins (~0.52 s).
func _build_collapse_rumble() -> PackedFloat32Array:
	var seconds := 0.52
	var count := int(seconds * RATE)
	var raw := _noise(43701, count)
	var out := PackedFloat32Array()
	out.resize(count)
	var lp := 0.0
	var lp2 := 0.0
	var phase1 := 0.0
	var phase2 := 0.0
	for i in count:
		var t := float(i) / RATE
		# Two-pole low-pass on noise for deep earth texture.
		lp += 0.025 * (raw[i] - lp)
		lp2 += 0.018 * (lp - lp2)
		var f1 := lerpf(82.0, 52.0, t / seconds)
		var f2 := lerpf(123.0, 74.0, t / seconds)
		phase1 = fmod(phase1 + TAU * f1 / RATE, TAU)
		phase2 = fmod(phase2 + TAU * f2 / RATE, TAU)
		var tremor := 0.72 + 0.28 * sin(TAU * 11.0 * t)
		var sub := sin(phase1) * 0.55 + sin(phase2) * 0.25 + lp2 * 3.8
		var env := minf(1.0, t / 0.045) * exp(-maxf(0.0, t - 0.14) / 0.18)
		env *= clampf((seconds - t) / 0.03, 0.0, 1.0)
		out[i] = sub * tremor * env
	return out


## Crisp rock fracture snap as cracks spread (~0.18 s).
func _build_collapse_crack() -> PackedFloat32Array:
	var seconds := 0.18
	var count := int(seconds * RATE)
	var raw := _noise(43702, count)
	var out := PackedFloat32Array()
	out.resize(count)
	var lp := 0.0
	var hp := 0.0
	var prev := 0.0
	var phase := 0.0
	for i in count:
		var t := float(i) / RATE
		# Band-pass grit for crisp stone fracture.
		hp = 0.88 * (hp + raw[i] - prev)
		prev = raw[i]
		lp += 0.22 * (hp - lp)
		var snap1 := exp(-t / 0.016)
		var snap2 := exp(-maxf(0.0, t - 0.048) / 0.022) if t >= 0.048 else 0.0
		var freq := lerpf(360.0, 150.0, minf(1.0, t / 0.09))
		phase = fmod(phase + TAU * freq / RATE, TAU)
		var knock := sin(phase) * exp(-t / 0.025) * 0.42
		var env := minf(1.0, t / 0.002) * clampf((seconds - t) / 0.015, 0.0, 1.0)
		out[i] = (lp * (snap1 * 1.1 + snap2 * 0.75) + knock) * env
	return out


## Crisp retro arcade pip for the final 3-2-1 collapse countdown (~0.11 s, pitch-shifted per second).
func _build_collapse_tick() -> PackedFloat32Array:
	var seconds := 0.11
	var count := int(seconds * RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase := 0.0
	var hz := 660.0
	for i in count:
		var t := float(i) / RATE
		phase = fmod(phase + TAU * hz / RATE, TAU)
		var wave := sin(phase) + sin(3.0 * phase) / 4.2 + sin(5.0 * phase) / 10.0
		var env := minf(1.0, t / 0.003) * exp(-maxf(0.0, t - 0.025) / 0.032)
		env *= clampf((seconds - t) / 0.008, 0.0, 1.0)
		out[i] = wave * env
	return out


## Short cascading stone crumble when collapsing tiles drop (~0.46 s).
func _build_collapse_fall() -> PackedFloat32Array:
	var seconds := 0.46
	var count := int(seconds * RATE)
	var raw := _noise(43704, count)
	var out := PackedFloat32Array()
	out.resize(count)
	var lp_low := 0.0
	var lp_mid := 0.0
	var phase := 0.0
	for i in count:
		var t := float(i) / RATE
		lp_low += 0.035 * (raw[i] - lp_low)
		lp_mid += 0.16 * (raw[i] - lp_mid)
		var grit := lp_mid - lp_low
		var thud_hz := lerpf(135.0, 44.0, minf(1.0, t / 0.28))
		phase = fmod(phase + TAU * thud_hz / RATE, TAU)
		var cascade := 0.55 + 0.45 * absf(sin(TAU * 13.5 * t))
		var pebbles := grit * cascade * exp(-maxf(0.0, t - 0.03) / 0.17)
		var thud := (sin(phase) * 0.5 + lp_low * 3.0) * exp(-t / 0.19)
		var env := minf(1.0, t / 0.006) * clampf((seconds - t) / 0.035, 0.0, 1.0)
		out[i] = (thud + pebbles * 1.15) * env
	return out


## Subtle two-note ascending chime when stepping from collapsing ground onto safe ground (~0.18 s).
func _build_collapse_safe() -> PackedFloat32Array:
	var seconds := 0.18
	var count := int(seconds * RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase1 := 0.0
	var phase2 := 0.0
	for i in count:
		var t := float(i) / RATE
		# Quick soft E5 (659.25 Hz) -> B5 (987.77 Hz) confirmation chime.
		phase1 = fmod(phase1 + TAU * 659.25 / RATE, TAU)
		phase2 = fmod(phase2 + TAU * 987.77 / RATE, TAU)
		var n1 := (sin(phase1) + 0.18 * sin(3.0 * phase1)) * minf(1.0, t / 0.004) * exp(-t / 0.048)
		var t2 := t - 0.055
		var n2 := 0.0
		if t2 >= 0.0:
			n2 = (sin(phase2) + 0.16 * sin(3.0 * phase2)) * minf(1.0, t2 / 0.004) * exp(-t2 / 0.065)
		var tail := clampf((seconds - t) / 0.015, 0.0, 1.0)
		out[i] = (n1 * 0.72 + n2 * 0.9) * tail
	return out


## Hothead's Self-destruct (#430): a fuse hissing louder while a warning beep speeds up and climbs (~0.5 s), the
## length of the default delay before the blast.
func _build_skill_self_destruct() -> PackedFloat32Array:
	var seconds := 0.5
	var count := int(seconds * RATE)
	var raw := _noise(43801, count)
	var out := PackedFloat32Array()
	out.resize(count)
	var hp := 0.0
	var prev := 0.0
	var phase := 0.0
	var beat := 0.0
	for i in count:
		var t := float(i) / RATE
		var share := t / seconds
		# High-passed noise for the fuse's hiss, swelling towards the blast.
		hp = 0.93 * (hp + raw[i] - prev)
		prev = raw[i]
		var hiss := hp * lerpf(0.25, 0.8, share)
		# Beeps from 7 to 22 a second, rising from 700 to 1300 Hz.
		beat += lerpf(7.0, 22.0, share) / RATE
		var gate := 1.0 if fmod(beat, 1.0) < 0.45 else 0.0
		phase = fmod(phase + TAU * lerpf(700.0, 1300.0, share) / RATE, TAU)
		var beep := (sin(phase) + sin(3.0 * phase) / 5.0) * gate * 0.55
		var env := minf(1.0, t / 0.01) * clampf((seconds - t) / 0.02, 0.0, 1.0)
		out[i] = (hiss + beep) * env
	return out


## Nugget's Head throw (#430): a springy boing that sweeps up as the head takes off, with a whoosh (~0.38 s).
func _build_skill_head_throw() -> PackedFloat32Array:
	var seconds := 0.38
	var count := int(seconds * RATE)
	var raw := _noise(43802, count)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase := 0.0
	var lp := 0.0
	for i in count:
		var t := float(i) / RATE
		var share := t / seconds
		# Up from 220 to 990 Hz, wobbling like a spring.
		var hz := lerpf(220.0, 990.0, pow(share, 0.6)) * (1.0 + 0.06 * sin(TAU * 28.0 * t))
		phase = fmod(phase + TAU * hz / RATE, TAU)
		var boing := (sin(phase) + sin(2.0 * phase) * 0.3) * exp(-t / 0.2)
		lp += lerpf(0.05, 0.3, share) * (raw[i] - lp)
		var whoosh := lp * sin(PI * share) * 0.6
		var env := minf(1.0, t / 0.005) * clampf((seconds - t) / 0.03, 0.0, 1.0)
		out[i] = (boing + whoosh) * env
	return out


## Pot's Lid down (#430): a metal lid clanging onto a pot, from partials that are not harmonics, like struck metal,
## then a short rattle (~0.55 s).
func _build_skill_lid_down() -> PackedFloat32Array:
	var seconds := 0.55
	var count := int(seconds * RATE)
	var raw := _noise(43803, count)
	var partials := [[523.0, 1.0, 0.22], [1307.0, 0.6, 0.14], [2213.0, 0.4, 0.09], [3089.0, 0.25, 0.06]]
	var out := PackedFloat32Array()
	out.resize(count)
	var hp := 0.0
	var prev := 0.0
	for i in count:
		var t := float(i) / RATE
		var ring := 0.0
		# The clang, and a softer second one as the lid settles.
		for hit_at: float in [0.0, 0.16]:
			var since := t - hit_at
			if since < 0.0:
				continue
			var loud := 1.0 if hit_at == 0.0 else 0.4
			for partial: Array in partials:
				ring += sin(TAU * partial[0] * since) * partial[1] * exp(-since / partial[2]) * loud
		hp = 0.8 * (hp + raw[i] - prev)
		prev = raw[i]
		var strike := hp * exp(-t / 0.008) * 0.8
		var env := minf(1.0, t / 0.001) * clampf((seconds - t) / 0.04, 0.0, 1.0)
		out[i] = (ring * 0.5 + strike) * env
	return out


## Mushy's Parasite (#430): a squishy hop up onto a head, a falling blob of pitch with a soft pop at the top (~0.3 s).
func _build_skill_parasite() -> PackedFloat32Array:
	var seconds := 0.3
	var count := int(seconds * RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase := 0.0
	var pop_phase := 0.0
	for i in count:
		var t := float(i) / RATE
		# Up from 260 to 620 Hz, then down to 330, with a wobble that sounds wet.
		var hz := lerpf(260.0, 620.0, minf(1.0, t / 0.09)) if t < 0.09 else lerpf(620.0, 330.0, minf(1.0, (t - 0.09) / 0.2))
		hz *= 1.0 + 0.08 * sin(TAU * 35.0 * t)
		phase = fmod(phase + TAU * hz / RATE, TAU)
		var blob := (sin(phase) + sin(2.0 * phase) * 0.25) * exp(-maxf(0.0, t - 0.05) / 0.12)
		var pop := 0.0
		if t >= 0.08:
			pop_phase = fmod(pop_phase + TAU * 1500.0 / RATE, TAU)
			pop = sin(pop_phase) * exp(-(t - 0.08) / 0.012) * 0.5
		var env := minf(1.0, t / 0.006) * clampf((seconds - t) / 0.03, 0.0, 1.0)
		out[i] = (blob + pop) * env
	return out


## Magnet's Catch (#430): a humming magnetic pull that rises and buzzes, ending in a click as the bombs stick (~0.45 s).
func _build_skill_catch() -> PackedFloat32Array:
	var seconds := 0.45
	var count := int(seconds * RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase := 0.0
	var phase2 := 0.0
	for i in count:
		var t := float(i) / RATE
		var share := t / seconds
		var hz := lerpf(110.0, 330.0, pow(share, 1.5))
		phase = fmod(phase + TAU * hz / RATE, TAU)
		phase2 = fmod(phase2 + TAU * hz * 2.01 / RATE, TAU)
		# A buzz: odd harmonics of the hum, beating with a voice slightly sharp of the octave.
		var buzz := sin(phase) + sin(3.0 * phase) / 3.0 + sin(5.0 * phase) / 5.0 + sin(phase2) * 0.4
		var tremolo := 0.7 + 0.3 * sin(TAU * lerpf(12.0, 30.0, share) * t)
		var hum := buzz * tremolo * minf(1.0, t / 0.08) * clampf((0.4 - t) / 0.05, 0.0, 1.0)
		var click := 0.0
		if t >= 0.38:
			click = sin(TAU * 2400.0 * (t - 0.38)) * exp(-(t - 0.38) / 0.01)
		var env := clampf((seconds - t) / 0.02, 0.0, 1.0)
		out[i] = (hum * 0.6 + click) * env
	return out
