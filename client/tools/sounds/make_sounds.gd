## Builds the start countdown sounds in assets/sounds/ from plain tones, so they need no recording or sample pack:
## countdown_beep.wav for 3, 2 and 1, and countdown_go.wav for GO!, an octave higher and longer. Each tone is a soft
## square wave: its odd harmonics, each quieter than a true square's, and none above HARMONIC_LIMIT_HZ, so it sounds
## like an old game console without hurting. The output is the same on every run.
## Run from the repo root:
##   godot --headless --path client --script res://tools/sounds/make_sounds.gd
## Then import the new files once (godot --headless --path client --import) and commit them with their .import files.
extends SceneTree

const RATE := 44100
const BEEP_PATH := "res://assets/sounds/countdown_beep.wav"
const GO_PATH := "res://assets/sounds/countdown_go.wav"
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
	var failed := false
	for entry: Array in [[BEEP_PATH, beep], [GO_PATH, go]]:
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
