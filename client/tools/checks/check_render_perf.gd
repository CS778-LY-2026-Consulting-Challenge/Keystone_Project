## Checks that bombs, explosions, healing springs and volcanic vents redraw only when what they show changes, not
## every frame (#429). It needs no server and no renderer: it steps each animation at 60 frames a second by hand and
## counts the draw signals.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_render_perf.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const HealingTiles = preload("res://match/map/healing_tiles.gd")
const VolcanicVents = preload("res://match/map/volcanic_vents.gd")
const BOMB_SCENE_PATH := "res://match/bomb/bomb.tscn"
const EXPLOSION_SCENE_PATH := "res://match/bomb/explosion.tscn"
const FRAME := 1.0 / 60.0
const SECOND := 60

var _checks := 0
var _failures := 0
## Draw signals seen since the last _reset(), by layer.
var _draws: Dictionary[String, int] = {}


func _initialize() -> void:
	await process_frame
	await _check_bomb()
	await _check_explosion()
	await _check_healing()
	await _check_vents()
	if _failures == 0:
		print("All %d render perf checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_bomb() -> void:
	_draws.clear()
	var bomb: Node2D = (load(BOMB_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(bomb)
	var cells := _cross(Vector2i(5, 5), 3)
	bomb.configure(Vector2i(5, 5), 1900.0, 2000.0, cells, 16.0, 4.0)
	bomb.set_process(false)
	var body: Node2D = bomb.get_node("Body")
	_count(bomb, "fill")
	_count(bomb.get_node("BlastPreview"), "outlines")
	_count(body, "body")
	_count(bomb.get_node("CountdownOverlay"), "badge")
	await process_frame
	_check(_draws.fill == 1 and _draws.outlines == 1 and _draws.body == 1 and _draws.badge == 1,
		"bomb: configure() draws each layer once")

	# 1.6 s of fuse, from 1.9 s down to 0.3 s: it turns orange, then red. A snapshot every third frame.
	_reset()
	var scales := {}
	var alphas := {}
	for i in 96:
		bomb._process(FRAME)
		if i % 3 == 0:
			bomb.update_state(bomb.get_fuse_remaining_ms(), cells, 2000.0)
		scales[snappedf(body.scale.x, 0.001)] = true
		alphas[snappedf(bomb.self_modulate.a, 0.001)] = true
		await process_frame
	print("bomb, 96 frames: ", _draws)
	_check(_draws.fill == 0, "bomb: the blast fill does not redraw while the cells stay the same")
	_check(_draws.outlines == 1, "bomb: the blast outlines redraw once, when the bomb turns urgent")
	_check(_draws.body <= 12, "bomb: the body redraws only when its spark flips (%d)" % _draws.body)
	_check(_draws.badge <= 45, "bomb: the badge redraws only when the bar loses a pixel (%d)" % _draws.badge)
	_check(scales.size() > 20, "bomb: the heartbeat still animates, through Body's scale")
	_check(alphas.size() > 10, "bomb: the urgent fill still pulses, through self_modulate")

	_reset()
	var wider := _cross(Vector2i(5, 5), 4)
	bomb.update_state(bomb.get_fuse_remaining_ms(), wider, 2000.0)
	await process_frame
	_check(_draws.fill == 1 and _draws.outlines == 1, "bomb: new blast cells redraw the fill and outlines")
	_check(bomb.get_blast_cells() == wider, "bomb: and keeps them")

	# A thrown bomb draws its shadow every frame while airborne, then once more without it.
	bomb.animate_move(Vector2(0, 48), 3)
	_reset()
	var airborne := 0
	while bomb.is_moving():
		bomb._process(FRAME)
		airborne += int(bomb._has_shadow())
		await process_frame
	bomb._process(FRAME)
	await process_frame
	_check(airborne > 5 and _draws.body >= airborne and not bomb._drawn_shadow,
		"bomb: the throw shadow follows the lob, then goes (%d frames airborne, %d draws)" % [airborne, _draws.body])
	bomb.free()


func _check_explosion() -> void:
	_draws.clear()
	var explosion: Node2D = (load(EXPLOSION_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(explosion)
	var cells := _cross(Vector2i(5, 5), 2)
	explosion.configure(Vector2i(5, 5), cells, 16.0, 600.0, 600.0)
	explosion.set_process(false)
	_count(explosion, "explosion")
	await process_frame
	_check(_draws.explosion == 1, "explosion: configure() draws it once")
	_check(explosion._masks.size() == cells.size() and explosion._masks[0] == 15,
		"explosion: neighbour masks are worked out once, with the centre joined on all four sides")

	_reset()
	var alphas := {}
	for i in 40:
		explosion._process(FRAME)
		if i % 3 == 0:
			explosion.update_state(Vector2i(5, 5), cells, explosion._remaining_ms, 600.0)
		alphas[snappedf(explosion.self_modulate.a, 0.001)] = true
		await process_frame
	print("explosion, 40 frames: ", _draws)
	_check(_draws.explosion <= 4, "explosion: redraws only when it moves to the next stage (%d)" % _draws.explosion)
	_check(alphas.size() > 5, "explosion: the fade still animates, through self_modulate")
	explosion.free()


func _check_healing() -> void:
	_draws.clear()
	var healing: Node2D = HealingTiles.new()
	root.add_child(healing)
	var open := {Vector2i(4, 0): true}
	healing.cell_size = Vector2(16, 16)
	healing.cell_origin = func(cell: Vector2i) -> Vector2: return Vector2(cell) * 16.0
	healing.is_open = func(cell: Vector2i) -> bool: return open.get(cell, true)
	healing.set_cooldown_ms(10000)
	var cells: Array[Vector2i] = [Vector2i(0, 0), Vector2i(2, 0), Vector2i(4, 0)]
	healing.set_cells(cells)
	healing.set_process(false)
	var cooldowns := [{"x": 2, "y": 0, "remainingMs": 6000}]
	healing.show_cooldowns(cooldowns)
	_count(healing, "healing")
	await process_frame
	_reset()
	for i in SECOND:
		healing._process(FRAME)
		if i % 3 == 0:
			healing.show_cooldowns(cooldowns)
		await process_frame
	print("healing springs, 60 frames: ", _draws, ", textures: ", healing._looks.size())
	_check(_draws.healing <= 15, "healing: redraws only when a heart bobs or a glint moves (%d)" % _draws.healing)
	_check(healing._looks.size() <= 12, "healing: a few looks, each painted once (%d)" % healing._looks.size())

	_reset()
	open[Vector2i(4, 0)] = false
	healing.show_cooldowns(cooldowns)
	await process_frame
	_check(_draws.healing == 1 and healing._open_cells == [Vector2i(0, 0), Vector2i(2, 0)],
		"healing: a spring that collapses goes at the next snapshot")
	healing.free()


func _check_vents() -> void:
	_draws.clear()
	var vents: Node2D = VolcanicVents.new()
	root.add_child(vents)
	vents.cell_size = Vector2(16, 16)
	vents.cell_origin = func(cell: Vector2i) -> Vector2: return Vector2(cell) * 16.0
	var open := {Vector2i(2, 0): true}
	vents.is_open = func(cell: Vector2i) -> bool: return open.get(cell, true)
	var cells: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)]
	vents.set_cells(cells)
	_count(vents, "craters")
	_count(vents.get_node("WarningBorder"), "border")
	_count(vents.get_node("Heat"), "heat")
	await process_frame
	_check(_draws.craters == 1, "vents: the craters are drawn once")

	_reset()
	for i in SECOND:
		if i % 3 == 0:
			vents.show_elapsed(3000 + i * 17)
		await process_frame
	_check(not vents.is_processing() and _draws.craters + _draws.border + _draws.heat == 0,
		"vents: nothing runs or redraws while calm")

	for phase: Array in [["warning", 8500], ["erupting", 10500]]:
		vents.show_elapsed(phase[1])
		vents.set_process(false)
		await process_frame
		_reset()
		for i in SECOND:
			vents._process(FRAME)
			if i % 3 == 0:
				vents.show_elapsed(phase[1] + i * 17)
				vents.set_process(false)
			await process_frame
		print("vents %s, 60 frames: " % phase[0], _draws)
		_check(vents.current_phase() == phase[0] and _draws.craters == 0,
			"vents %s: the craters do not redraw" % phase[0])
		_check(_draws.border <= 12 and _draws.heat <= 12,
			"vents %s: the border and heat redraw only when they change (%d, %d)" % [phase[0], _draws.border, _draws.heat])

	_reset()
	open[Vector2i(2, 0)] = false
	vents.show_elapsed(10600)
	await process_frame
	_check(_draws.craters == 1 and vents._open_cells == [Vector2i(0, 0), Vector2i(1, 0)],
		"vents: a vent that collapses goes at the next snapshot")
	vents.show_elapsed(12500)
	await process_frame
	_check(vents.current_phase() == "calm" and not vents.is_processing(), "vents: calm again stops processing")
	vents.free()


func _cross(centre: Vector2i, reach: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = [centre]
	for direction in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
		for step in range(1, reach + 1):
			cells.append(centre + direction * step)
	return cells


func _count(item: CanvasItem, layer: String) -> void:
	_draws[layer] = 0
	item.draw.connect(func() -> void: _draws[layer] += 1)


func _reset() -> void:
	for layer in _draws:
		_draws[layer] = 0


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
