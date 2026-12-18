extends SceneTree
## Draws the 100x100 island map with a centre arena and 8 biomes (#121).
## Run from the repo root: godot --headless --script client/tools/sprites/make_island.gd
## Writes everything the server and the client need, so they always match:
## - server/src/maps/island.txt (Protocol v0 tile characters) and island_terrain.txt (see TERRAIN)
## - client/assets/map/island/ground.png (the map without crates, 16 px per tile), overhang.png (the parts of it
##   that players walk behind) and map_tiles.png
## - client/match/map/island_rows.gd (the walls that ground.png shows)
## - client/sandbox/xiln630/island/island_full.png (the map with crates, to look at)
## The same seed always gives the same map.

const SIZE := 100
const T := 16
const CENTER := Vector2(49.5, 49.5)
const SEED := 121
const ARENA := 18.5  # Half the width of the centre octagon, in tiles. The half puts its straight sides on tile centres.
const SERVER_OUT := "server/src/maps/"
const ASSETS_OUT := "client/assets/map/island/"
const PICTURE_OUT := "client/sandbox/xiln630/island/"
const ART := "client/tools/sprites/"
const INK := Color("1b1826")
const VOID := Color("101a3c")
const CYAN := Color("74dff0")

## Blue barriers and locked gates between the biomes. Off for now. Turning them on changes only the
## tiles on and next to them.
const BARRIERS := false
const ROAD_RADIUS := 31.0  # The ring road, in tiles from the centre.
const ROAD_HALF := 1.2
const CRATE_SHARE := 0.7  # Of the open tiles away from roads and gates.
const EMPTY_SHARE := 0.2  # A tile of an object with less art than this is floor.
## Special ground. Only healing ("h", #144) has server rules. The rest is a proposal and plays as plain floor.
const TERRAIN := {"i": "ice", "m": "mud", "q": "quicksand", "v": "vent", "g": "cover", "h": "healing"}
## Healing tiles: one in the centre and one in each biome, this many tiles out. The client draws them.
const HEAL_RADIUS := 24.0

enum { N, NE, E, SE, S, SW, W, NW, MID }
const SAND := Color("ecc7a4")
## Ground, darker detail and cliff colour of each biome, in the order of the enum.
const GROUND := [
	[Color("eef4f8"), Color("c3d7e3"), Color("8da9bd")],
	[Color("a8404a"), Color("7f2d3f"), Color("4d2233")],
	[Color("f0cb72"), Color("d3a44f"), Color("9a6a3f")],
	[Color("8d4fb8"), Color("6d3a98"), Color("4a2a6b")],
	[Color("3f9d85"), Color("2c7b6c"), Color("23544f")],
	[Color("4b9440"), Color("33722f"), Color("2c4f2b")],
	[Color("ee8a3c"), Color("cc6526"), Color("85402a")],
	[Color("8fae3c"), Color("6f8c30"), Color("535f36")],
	[SAND, Color("d9ac86"), Color("8f6350")],
]

var _out: Image
var _sheets := {}
var _land := PackedByteArray()
var _zone := PackedByteArray()
var _tiles := PackedStringArray()
var _keep := PackedByteArray()  # 1: no big object. 2: nothing at all (locked-zone barriers & their perimeter lanes).
var _zone_role := PackedInt32Array()
var _zone_inner := PackedByteArray()
var _zone_deep := PackedByteArray()
var _zone_barrier := PackedByteArray()
var _terrain := PackedStringArray()
var _crates: Array[Vector2i] = []
## How many rows of an object stand on the ground, counted from the bottom. Objects not in here are solid all over.
var _solid_rows: Dictionary[Image, int] = {}
var _overhang: Image  # The rows above those, which the client draws over players.
var _overhang_rects: Array[Rect2i] = []  # Where they are, in tiles, one for each object.
var _props: Array = []  # [image, pixel position], drawn from top to bottom.
var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()


func _init() -> void:
	_rng.seed = SEED
	_noise.seed = SEED
	_noise.frequency = 0.05
	for sheet in ["Nature", "Desert", "VillageAbandoned", "Water"]:
		_sheets[sheet] = _load(ART + "ninja/Tileset%s.png" % sheet)
	_sheets["Map"] = _load(ART + "map_tiles.png")
	_out = Image.create(SIZE * T, SIZE * T, false, Image.FORMAT_RGBA8)
	_out.fill(VOID)
	_overhang = Image.create(SIZE * T, SIZE * T, false, Image.FORMAT_RGBA8)
	for array in [_land, _zone, _keep, _zone_inner, _zone_deep, _zone_barrier]:
		array.resize(SIZE * SIZE)
	_zone_role.resize(SIZE * SIZE)
	_tiles.resize(SIZE * SIZE)
	_terrain.resize(SIZE * SIZE)
	_terrain.fill(".")
	_shape_island()
	_draw_ground()
	_draw_compass()
	_place_barriers()
	_place_objects()
	_place_pillars()
	_place_terrain()
	_place_crates()
	_place_healing()
	_props.sort_custom(func(a, b): return a[1].y + a[0].get_height() < b[1].y + b[0].get_height())
	for prop in _props:
		_out.blend_rect(prop[0], Rect2i(Vector2i.ZERO, prop[0].get_size()), prop[1])
	if BARRIERS:
		_draw_barriers()
	var ok := _check()
	for folder in [SERVER_OUT, ASSETS_OUT, PICTURE_OUT]:
		DirAccess.make_dir_recursive_absolute(folder)
	_out.save_png(ASSETS_OUT + "ground.png")
	_overhang.save_png(ASSETS_OUT + "overhang.png")
	_save_tiles()
	var crate := _without_floor(_cut("Map", 3, 0))
	for cell in _crates:
		_out.blend_rect(crate, Rect2i(0, 0, T, T), cell * T)
	_out.save_png(PICTURE_OUT + "island_full.png")
	_save_rows(SERVER_OUT + "island.txt", _tiles)
	_save_rows(SERVER_OUT + "island_terrain.txt", _terrain)
	_save_walls()
	quit(0 if ok else 1)


## The four tiles of assets/map/map_tiles.png, with nothing around the crate so it stands on any ground.
func _save_tiles() -> void:
	var strip: Image = _sheets["Map"].duplicate()
	strip.blit_rect(_without_floor(_cut("Map", 3, 0)), Rect2i(0, 0, T, T), Vector2i(3 * T, 0))
	strip.resize(strip.get_width() * 6, strip.get_height() * 6, Image.INTERPOLATE_NEAREST)
	strip.save_png(ASSETS_OUT + "map_tiles.png")


func _save_rows(path: String, tiles: PackedStringArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	for y in SIZE:
		file.store_line("".join(tiles.slice(y * SIZE, (y + 1) * SIZE)))
	file.close()


func _save_walls() -> void:
	var file := FileAccess.open("client/match/map/island_rows.gd", FileAccess.WRITE)
	file.store_line("## The walls that assets/map/island/ground.png shows. Written by tools/sprites/make_island.gd: do not edit.")
	file.store_line("const ROWS: Array[String] = [")
	for y in SIZE:
		file.store_line("\t\"%s\"," % "".join(_tiles.slice(y * SIZE, (y + 1) * SIZE)).replace("+", "."))
	file.store_line("]")
	file.store_line("## The parts of overhang.png, in tiles, one for each object.")
	file.store_line("const OVERHANGS: Array[Rect2i] = [")
	for rect in _overhang_rects:
		file.store_line("\tRect2i(%d, %d, %d, %d)," % [rect.position.x, rect.position.y, rect.size.x, rect.size.y])
	file.store_line("]")
	file.close()


func _load(path: String) -> Image:
	var image := Image.load_from_file(path)
	image.convert(Image.FORMAT_RGBA8)
	return image


# ---- Shape -------------------------------------------------------------------------------------

func _index(cell: Vector2i) -> int:
	return cell.y * SIZE + cell.x


func _sector(offset: Vector2) -> int:
	return posmod(roundi((offset.angle() + PI / 2) / (PI / 4)), 8)


func _octagon(offset: Vector2) -> float:
	return maxf(maxf(absf(offset.x), absf(offset.y)), (absf(offset.x) + absf(offset.y)) / sqrt(2.0))


func _shape_island() -> void:
	for y in SIZE:
		for x in SIZE:
			var offset := Vector2(x, y) - CENTER
			var edge := 46.0 + _noise.get_noise_2d(offset.normalized().x * 90, offset.normalized().y * 90) * 6.0
			var i := _index(Vector2i(x, y))
			var inside := offset.length() < edge and x > 0 and y > 0 and x < SIZE - 1 and y < SIZE - 1
			_land[i] = 1 if inside else 0
			_zone[i] = MID if _octagon(offset) < ARENA else _sector(offset)
	for step in 3:
		_smooth_coast()
	for i in SIZE * SIZE:
		_tiles[i] = "." if _land[i] else "#"


## Cuts off spikes and fills notches one tile wide.
func _smooth_coast() -> void:
	var before := _land.duplicate()
	for y in range(1, SIZE - 1):
		for x in range(1, SIZE - 1):
			var count := 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					count += before[_index(Vector2i(x + dx, y + dy))]
			_land[_index(Vector2i(x, y))] = 1 if count >= 5 else 0


func _is_land(cell: Vector2i) -> bool:
	return Rect2i(0, 0, SIZE, SIZE).has_point(cell) and _land[_index(cell)] == 1


# ---- Ground ------------------------------------------------------------------------------------

## The biome whose ground shows here. Edges are ragged, and sand reaches out of the arena.
func _ground_at(point: Vector2) -> int:
	var offset := point - CENTER
	var ragged := _noise.get_noise_2d(point.x * 5, point.y * 5) * 9.0
	if _octagon(offset) + ragged < ARENA + 4.0:
		return MID
	var side := _noise.get_noise_2d(point.x * 4 + 500, point.y * 4) * 5.0
	return _sector(offset + offset.normalized().orthogonal() * side)


## A ring road through the gates between the biomes, and a road from each biome into the arena.
func _is_road(point: Vector2, half := ROAD_HALF) -> bool:
	var offset := point - CENTER
	if _octagon(offset) < ARENA:
		return false
	var along := Vector2.from_angle(_sector(offset) * PI / 4 - PI / 2)
	var on_spoke := absf(offset.cross(along)) < half and offset.length() < ROAD_RADIUS
	return absf(offset.length() - ROAD_RADIUS) < half or on_spoke


func _draw_ground() -> void:
	const B := 4  # Pixels per ground block.
	for y in SIZE:
		for x in SIZE:
			var cell := Vector2i(x, y)
			if not _is_land(cell):
				continue
			for by in T / B:
				for bx in T / B:
					var point := Vector2(x, y) - Vector2(0.5, 0.5) + Vector2(bx + 0.5, by + 0.5) * B / T
					var color: Color = GROUND[_ground_at(point)][0]
					if _is_road(point, ROAD_HALF + 0.3 + _noise.get_noise_2d(point.x * 9, point.y * 9)):
						color = SAND.lerp(color, 0.25)
					if (x + y) % 2:
						color = color.darkened(0.035)
					_out.fill_rect(Rect2i(x * T + bx * B, y * T + by * B, B, B), color)
			_draw_tuft(cell)
	for y in SIZE:
		for x in SIZE:
			var cell := Vector2i(x, y)
			if _is_land(cell):
				_draw_edge(cell)


## Small marks in the ground, so big open areas are not flat.
func _draw_tuft(cell: Vector2i) -> void:
	if _rng.randf() > 0.16:
		return
	var color: Color = GROUND[_ground_at(cell)][1]
	var at := cell * T + Vector2i(_rng.randi_range(2, 8), _rng.randi_range(3, 10))
	for mark in [Vector2i(0, 1), Vector2i(1, 2), Vector2i(3, 0), Vector2i(3, 1), Vector2i(5, 2), Vector2i(6, 1)]:
		_out.set_pixelv(at + mark, color)


func _draw_edge(cell: Vector2i) -> void:
	var colors: Array = GROUND[_ground_at(cell)]
	var at := cell * T
	if not _is_land(cell + Vector2i.UP):
		_out.fill_rect(Rect2i(at, Vector2i(T, 2)), colors[0].lightened(0.35))
	if not _is_land(cell + Vector2i.LEFT):
		_out.fill_rect(Rect2i(at, Vector2i(2, T)), colors[1])
	if not _is_land(cell + Vector2i.RIGHT):
		_out.fill_rect(Rect2i(at + Vector2i(T - 2, 0), Vector2i(2, T)), colors[1])
	if not _is_land(cell + Vector2i.DOWN):
		_out.fill_rect(Rect2i(at + Vector2i(0, T - 2), Vector2i(T, 2)), colors[1])
		if cell.y + 1 < SIZE:
			_out.fill_rect(Rect2i(at + Vector2i(0, T), Vector2i(T, 11)), colors[2])
			_out.fill_rect(Rect2i(at + Vector2i(0, T + 9), Vector2i(T, 2)), colors[2].darkened(0.35))
			for i in 3:
				_out.fill_rect(Rect2i(at + Vector2i(_rng.randi_range(0, 13), T + i * 3), Vector2i(3, 1)), colors[2].lightened(0.2))


func _draw_compass() -> void:
	var gold := Color("d99a2b")
	var light := Color("f2c14e")
	for y in range(-160, 160, 2):
		for x in range(-160, 160, 2):
			var point := Vector2(x + 1, y + 1)
			var length := point.length()
			var angle := fposmod(point.angle(), PI / 4)
			var ring := absf(length - 128) < 4 and minf(angle, PI / 4 - angle) > 0.06
			var ray := _in_ray(point, 112, 15) or _in_ray(point.rotated(PI / 4), 72, 10)
			var dot := absf(absf(point.x) - 148) + absf(point.y) < 9 or absf(absf(point.y) - 148) + absf(point.x) < 9
			if ring or ray or dot:
				var color := light if ray and (point.x > 0) == (point.y > 0) else gold
				_out.fill_rect(Rect2i(SIZE * T / 2 + x, SIZE * T / 2 + y, 2, 2), color)


func _in_ray(point: Vector2, length: float, width: float) -> bool:
	var along := maxf(absf(point.x), absf(point.y))
	return minf(absf(point.x), absf(point.y)) < width * (1.0 - along / length)


# ---- Locked-zone reservations (aligned with server/src/zones.js 9-sector 3-ring layout) --------

var _lines: Array = []  # Kept for optional BARRIERS debug drawing.
var _barrier_cells: Array[Vector2i] = []
var _gates: Array = []


func _place_barriers() -> void:
	# Mirror server/src/zones.js exact 9-sector + 3-ring + center geometry so environmental props,
	# pillars and crates leave wide, smooth Bomberman highways beside every locked-zone barrier.
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			var ox := x - CENTER.x
			var oy := y - CENTER.y
			var dx := absf(ox)
			var dy := absf(oy)
			if maxf(dx, dy) < 12.0 and dx + dy < 17.0:
				_zone_role[i] = 0
			else:
				_zone_role[i] = 1 + int(floor(fposmod(atan2(ox, -oy) * 9.0 / TAU + 9.5 + 343.0 / 360.0, 9.0)))
			var dist := Vector2(ox, oy).length()
			_zone_inner[i] = 1 if (_zone_role[i] > 0 and dist < 33.25) else 0
			_zone_deep[i] = 1 if (_zone_role[i] > 0 and dist < 24.25) else 0

	var radial_or_center := PackedByteArray()
	radial_or_center.resize(SIZE * SIZE)
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			if _zone_role[i] == 0 or not _land[i]:
				continue
			var r := _zone_role[i]
			var has_center := false
			var has_higher := false
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var nx: int = x + side.x
				var ny: int = y + side.y
				if nx < 0 or ny < 0 or nx >= SIZE or ny >= SIZE:
					continue
				var nr := _zone_role[ny * SIZE + nx]
				if nr == 0:
					has_center = true
				elif nr > r:
					has_higher = true
			if has_center or has_higher:
				radial_or_center[i] = 1
				_zone_barrier[i] = 1

	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			if _zone_role[i] == 0 or not _land[i] or radial_or_center[i]:
				continue
			var touches_inner := false
			var touches_deep := false
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var nx: int = x + side.x
				var ny: int = y + side.y
				if nx < 0 or ny < 0 or nx >= SIZE or ny >= SIZE:
					continue
				var ni := ny * SIZE + nx
				if _zone_inner[ni]:
					touches_inner = true
				if _zone_deep[ni]:
					touches_deep = true
			if (not _zone_inner[i] and touches_inner) or (not _zone_deep[i] and touches_deep):
				_zone_barrier[i] = 1

	# Reserve clear Bomberman lanes along every locked-zone barrier, coastline margin and biome road.
	for y in SIZE:
		for x in SIZE:
			var cell := Vector2i(x, y)
			var i := y * SIZE + x
			if not _land[i]:
				continue
			if _is_road(Vector2(x, y)):
				_reserve(cell, 1)
			var coast := false
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if not _is_land(cell + Vector2i(dx, dy)):
						coast = true
			if coast:
				_reserve(cell, 1)
			if _zone_barrier[i]:
				_reserve(cell, 2)
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						_reserve(cell + Vector2i(dx, dy), 2)
				for dy in range(-2, 3):
					for dx in range(-2, 3):
						_reserve(cell + Vector2i(dx, dy), 1)


func _reserve(cell: Vector2i, level := 1) -> void:
	if Rect2i(0, 0, SIZE, SIZE).has_point(cell):
		_keep[_index(cell)] = maxi(_keep[_index(cell)], level)


## One tile for every step along the longer axis. Players can't slip through: they never move diagonally.
func _cells_on(from: Vector2, to: Vector2) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var steps := ceili(maxf(absf(to.x - from.x), absf(to.y - from.y)))
	for i in steps + 1:
		var cell := Vector2i(from.lerp(to, float(i) / steps).round())
		if cells.is_empty() or cells[-1] != cell:
			cells.append(cell)
	return cells


func _draw_barriers() -> void:
	for i in _lines.size():
		var gate: Array = _gates[i]
		for cell in _cells_on(_lines[i][0], _lines[i][1]):
			if _is_land(cell) and _tiles[_index(cell)] == "#":
				_blend(Rect2i(cell * T, Vector2i(T, T)), Color(CYAN, 0.3))
		_draw_dashes(_lines[i][0], _lines[i][1], gate)
		_draw_dashes(gate[0], gate[2], [], 1)
		for post in [gate[0], gate[2]]:
			var at: Vector2i = post * T
			_out.fill_rect(Rect2i(at + Vector2i(2, -6), Vector2i(12, 21)), INK)
			_out.fill_rect(Rect2i(at + Vector2i(3, -5), Vector2i(10, 4)), Color("eef4f8"))
			_out.fill_rect(Rect2i(at + Vector2i(3, -1), Vector2i(10, 3)), CYAN)
			_out.fill_rect(Rect2i(at + Vector2i(3, 2), Vector2i(10, 12)), Color("5d6675"))
			_out.fill_rect(Rect2i(at + Vector2i(3, 2), Vector2i(3, 12)), Color("8a94a3"))
		var lock: Vector2i = gate[1] * T + Vector2i(2, 0)
		_out.fill_rect(Rect2i(lock + Vector2i(2, 0), Vector2i(8, 8)), INK)
		_out.fill_rect(Rect2i(lock + Vector2i(3, 1), Vector2i(6, 6)), Color("f2c14e"))
		_out.fill_rect(Rect2i(lock + Vector2i(5, 3), Vector2i(2, 4)), INK)
		_out.fill_rect(Rect2i(lock + Vector2i(0, 5), Vector2i(12, 10)), INK)
		_out.fill_rect(Rect2i(lock + Vector2i(1, 6), Vector2i(10, 8)), Color("f2c14e"))
		_out.fill_rect(Rect2i(lock + Vector2i(1, 12), Vector2i(10, 2)), Color("d99a2b"))
		_out.fill_rect(Rect2i(lock + Vector2i(5, 8), Vector2i(2, 4)), INK)


func _draw_dashes(from: Vector2, to: Vector2, gate: Array, always := 0) -> void:
	var length := from.distance_to(to) * T
	for step in int(length):
		var point := from.lerp(to, step / length)
		var dashed := always == 1 or step % 18 < 11
		if not dashed or not _is_land(Vector2i(point.round())):
			continue
		if gate and point.distance_to(gate[1]) < Vector2(gate[0]).distance_to(gate[1]):
			continue
		var at := Vector2i(point * T) + Vector2i(T / 2, T / 2)
		_blend(Rect2i(at - Vector2i(3, 3), Vector2i(6, 6)), Color(CYAN, 0.12))
		_out.fill_rect(Rect2i(at - Vector2i(1, 1), Vector2i(3, 3)), Color("e6fbff") if always == 0 else CYAN)


func _blend(rect: Rect2i, color: Color) -> void:
	var patch := Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8)
	patch.fill(color)
	_out.blend_rect(patch, Rect2i(Vector2i.ZERO, rect.size), rect.position)


# ---- Objects -----------------------------------------------------------------------------------

func _cut(sheet: String, x: int, y: int, w := 1, h := 1) -> Image:
	return _sheets[sheet].get_region(Rect2i(x * T, y * T, w * T, h * T))


## Moves the pixels whose hue (0-1) is inside the range onto ramp, dark to light.
func _tint(image: Image, from: float, to: float, ramp: Array, min_saturation := 0.12) -> Image:
	var result: Image = image.duplicate()
	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)
			if color.a < 0.5 or color.s < min_saturation or color.v < 0.2 or color.h < from or color.h > to:
				continue
			var level := clampi(int((color.get_luminance() - 0.2) / 0.55 * ramp.size()), 0, ramp.size() - 1)
			result.set_pixel(x, y, ramp[level])
	return result


func _place_objects() -> void:
	var green := [0.13, 0.5]
	var tree := _cut("Nature", 0, 0, 2, 2)
	var big_tree := _cut("Nature", 3, 18, 3, 3)
	var red := [Color("7c2236"), Color("b3303f"), Color("d94a45"), Color("ee6c55")]
	var amber := [Color("a3541f"), Color("d67a22"), Color("f0a030"), Color("f7c04d")]
	var grey := [_cut("Nature", 15, 14, 2, 2), _cut("Nature", 16, 8, 2, 2), _cut("Nature", 18, 9), _cut("Nature", 17, 17)]
	var brown := [_cut("Nature", 15, 10, 2, 2), _cut("Nature", 13, 8, 2, 2), _cut("Nature", 17, 13)]

	_scatter(N, 6, [_stands(_cut("Nature", 8, 5, 4, 3), 2), _stands(_cut("Nature", 10, 0, 2, 2)), _stands(_cut("Nature", 8, 0, 2, 2)),
		_stands(_cut("Nature", 4, 5, 4, 3), 2), _cut("Nature", 2, 12, 2, 2)])

	var lava := _pool(0.45, 0.65, [Color("d9541e"), Color("f08a24"), Color("f7b032")], NE)
	_pools(NE, 3, lava)
	_scatter(NE, 5, [_stands(_volcano(), 2), _dark(_cut("Nature", 15, 14, 2, 2)), _stands(_volcano(), 2), _stands(_dark(_cut("Nature", 21, 14, 2, 3)), 2)])

	_scatter(E, 2, [_stands(_cut("Desert", 0, 0, 3, 3), 2), _stands(_cut("Desert", 0, 9, 2, 3), 2)])
	_scatter(E, 9, [_stands(_cactus()), _stands(_cut("Desert", 10, 10, 2, 2)), _stands(_cactus()), _stands(_cut("Desert", 12, 10, 2, 2)), brown[0]])

	_scatter(SE, 8, [_stands(_mushroom(48)), _stands(_mushroom(32)), _cut("Nature", 7, 16, 2, 2)])

	_pools(S, 3, _pool(0.13, 0.4, [], S))
	_scatter(S, 7, [_stands(_reeds()), _stands(_reeds()), _stands(_cut("Nature", 0, 12, 2, 2)), _stands(_reeds()), _cut("Nature", 4, 0, 2, 2)])

	_scatter(SW, 11, [_stands(_bamboo(1)), _stands(_bamboo(3)), _stands(_bamboo(1)), _stands(_bamboo(2))])

	_scatter(W, 8, [_stands(_tint(big_tree, green[0], green[1], red)), _stands(_cut("Nature", 9, 18, 3, 3)),
		_stands(_tint(tree, green[0], green[1], amber)), _stands(_tint(tree, green[0], green[1], red))])

	_scatter(NW, 7, [_ruin(8, 0, 3, 3, 2), _ruin(2, 3, 1, 3, 1), _ruin(11, 0, 3, 3, 2), _ruin(3, 3, 1, 2, 1), _ruin(14, 0, 3, 5, 2),
		_ruin(9, 5, 2, 2, 2), grey[0]])


## Marks an object that stands up: only its bottom rows are solid, and players walk behind the rest.
func _stands(image: Image, rows := 1) -> Image:
	_solid_rows[image] = rows
	return image


## The ruins have no outline at the bottom and the colours of the grass, so their edge becomes an ink outline.
func _ruin(x: int, y: int, w: int, h: int, rows: int) -> Image:
	var image := _cut("VillageAbandoned", x, y, w, h)
	var result: Image = image.duplicate()
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	for py in image.get_height():
		for px in image.get_width():
			if image.get_pixel(px, py).a < 0.5:
				continue
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var next: Vector2i = Vector2i(px, py) + side
				if not bounds.has_point(next) or image.get_pixelv(next).a < 0.5:
					result.set_pixel(px, py, INK)
	return _stands(result, rows)


## Organic Poisson-disc 1x1 biome props across all tile parities (no visible even/even grid!).
## Keeping dx^2 + dy^2 >= 5 forbids orthogonal/diagonal contact AND 2-tile straight-line alignment,
## creating natural knight's-move cover clusters with smooth movement lanes in every direction.
func _place_pillars() -> void:
	# Stamp the 37 irregular final-arena cover walls from island_final_layout.json directly into
	# ground.png, island.txt and island_rows.gd so server collision and client art always match.
	var final_layout: Variant = JSON.parse_string(FileAccess.get_file_as_string(SERVER_OUT + "island_final_layout.json"))
	assert(final_layout is Dictionary, "Expected valid JSON in island_final_layout.json")
	var ox := int(final_layout.origin[0])
	var oy := int(final_layout.origin[1])
	for group in final_layout.wallGroups:
		for pt in group:
			var cell := Vector2i(ox + int(pt[0]), oy + int(pt[1]))
			_add_pillar(cell)

	var candidates: Array[Vector2i] = []
	for y in range(2, SIZE - 2):
		for x in range(2, SIZE - 2):
			var cell := Vector2i(x, y)
			var idx := _index(cell)
			if _tiles[idx] != "." or _keep[idx] >= 2:
				continue
			if _zone[idx] == MID and Vector2(cell).distance_to(CENTER) < 10.5:
				continue
			candidates.append(cell)

	# Deterministic Fisher-Yates shuffle so placement is completely free of scanline/grid bias.
	for j in range(candidates.size() - 1, 0, -1):
		var k := _rng.randi_range(0, j)
		var tmp := candidates[j]
		candidates[j] = candidates[k]
		candidates[k] = tmp

	for cell in candidates:
		if not _is_clear_around(cell):
			continue
		if not _is_clear_poisson(cell):
			continue
		var cluster := _noise.get_noise_2d(cell.x * 6.0 + 310.0, cell.y * 6.0 - 240.0)
		if _rng.randf() > clampf(0.55 + cluster * 0.45, 0.22, 0.85):
			continue
		_add_pillar(cell)


## True when no other solid tile lies within Euclidean squared distance < 5 (dx^2 + dy^2 <= 4),
## preventing both contact and 2-tile straight row/column alignment.
func _is_clear_poisson(cell: Vector2i) -> bool:
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			if dx * dx + dy * dy > 4:
				continue
			var n := cell + Vector2i(dx, dy)
			if not Rect2i(0, 0, SIZE, SIZE).has_point(n) or _tiles[_index(n)] == "#":
				return false
	return true


func _add_pillar(cell: Vector2i) -> void:
	var rock := _cut("Nature", 18, 9)
	var boulder := _cut("Nature", 17, 17)
	var moss_rock := _cut("Nature", 18, 17)
	var green := [0.13, 0.5]
	var snow_boulder := _tint(boulder, 0.0, 1.0, [Color("6d869c"), Color("9ab5c9"), Color("cde0ec"), Color("eef4f8")], 0.0)
	var mush_boulder := _tint(boulder, 0.0, 1.0, [Color("4a2a6b"), Color("6d3a98"), Color("9962c2"), Color("c692e5")], 0.0)
	var swamp_boulder := _tint(boulder, 0.0, 1.0, [Color("23544f"), Color("2c7b6c"), Color("4ea88e"), Color("82c9ad")], 0.0)
	var bamboo_rock := _tint(rock, 0.0, 1.0, [Color("2c4f2b"), Color("3b7334"), Color("5ca048"), Color("92c46b")], 0.0)
	var autumn_boulder := _tint(boulder, 0.0, 1.0, [Color("6b3220"), Color("9e4b26"), Color("cf6e32"), Color("f09c4d")], 0.0)
	var autumn_stump := _tint(_cut("Nature", 4, 8), green[0], green[1], [Color("85402a"), Color("cc6526"), Color("ee8a3c"), Color("f7c04d")])
	var ruins_boulder := _tint(boulder, 0.0, 1.0, [Color("4a5734"), Color("6c7a4e"), Color("93a371"), Color("bcc99b")], 0.0)
	var ruins_moss := _tint(moss_rock, 0.0, 1.0, [Color("4a5734"), Color("6c7a4e"), Color("93a371"), Color("bcc99b")], 0.0)
	var sand_boulder := _tint(boulder, 0.0, 1.0, [Color("7a5239"), Color("a87754"), Color("d4a478"), Color("f0cfa8")], 0.0)
	var sand_rock := _tint(rock, 0.0, 1.0, [Color("7a5239"), Color("a87754"), Color("d4a478"), Color("f0cfa8")], 0.0)
	var kinds := [
		[_cut("Nature", 1, 16), _cut("Nature", 4, 12), snow_boulder],                  # N Snowfield
		[_dark(boulder), _dark(moss_rock), _dark(rock)],                               # NE Volcano
		[_cut("Nature", 15, 9), _cut("Nature", 17, 13), _cut("Nature", 18, 13)],       # E Desert
		[_mushroom(16), mush_boulder, _mushroom(16)],                                  # SE Mushroom Grove
		[_cut("Nature", 8, 12), _cut("Nature", 7, 12), swamp_boulder],                 # S Swamp
		[_cut("Nature", 4, 8), _cut("Nature", 10, 8), bamboo_rock],                    # SW Bamboo Forest
		[autumn_stump, autumn_boulder, _cut("Nature", 15, 9)],                         # W Autumn Woods
		[ruins_boulder, ruins_moss, _cut("Nature", 8, 12)],                            # NW Ruins
		[sand_rock, sand_boulder, sand_rock],                                          # MID Compass Arena
	]
	_tiles[_index(cell)] = "#"
	var biome := _ground_at(Vector2(cell))
	var sprite: Image = kinds[biome][_rng.randi() % 3]
	if Rect2i(44, 44, 12, 12).has_point(cell):
		var offset := (Vector2(cell) - CENTER).abs()
		sprite = sand_boulder if maxf(offset.x, offset.y) < 2 else sand_rock
	_props.append([sprite, cell * T])


## Takes the barriers and gates out again, and fills the gap like the ground around it.
func _open_barriers(crates: Dictionary) -> void:
	for cell in _barrier_cells:
		_tiles[_index(cell)] = "."
	for cell in _barrier_cells:
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var near := cell + Vector2i(dx, dy)
				if near.x % 2 == 0 and near.y % 2 == 0 and _is_land(near) and _keep[_index(near)] != 2 and not crates.has(near) and _is_clear_around(near, ".+"):
					_add_pillar(near)
	for cell in _barrier_cells:
		if _tiles[_index(cell)] == "." and _keep[_index(cell)] != 2 and _can_hold_crate(_index(cell)) and _rng.randf() < CRATE_SHARE:
			_tiles[_index(cell)] = "+"
			crates[cell] = true


func _is_clear_around(cell: Vector2i, open := ".") -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if not open.contains(_tiles[_index(cell + Vector2i(dx, dy))]):
				return false
	return true


## Vents look like a rock or a hole, so no crate stands on one: the power-up a crate may hide (#145) would then
## look stuck on it. Other special ground is flat and can hold crates.
func _can_hold_crate(i: int) -> bool:
	return _terrain[i] != "v"


## Patches of special ground. Crates can stand on them, except vents and cover bushes.
func _place_terrain() -> void:
	const KINDS := ["i", "v", "q", "m", "m", "g", "g", ".", "."]
	var vent_candidates: Array[Vector2i] = []
	for i in SIZE * SIZE:
		var kind: String = KINDS[_zone[i]]
		if _tiles[i] != "." or kind == ".":
			continue
		var cell := Vector2i(i % SIZE, i / SIZE)
		if kind == "v":
			if _zone_barrier[i] == 0:
				vent_candidates.append(cell)
		elif _keep[i] < 2 and _noise.get_noise_2d(cell.x * 2.4 + 900, cell.y * 2.4 - 300) > 0.16:
			_terrain[i] = kind
	# Place exactly 16 well-spaced volcanic vents in the Volcano biome away from locked barriers.
	for j in range(vent_candidates.size() - 1, 0, -1):
		var k := _rng.randi_range(0, j)
		var tmp := vent_candidates[j]
		vent_candidates[j] = vent_candidates[k]
		vent_candidates[k] = tmp
	var placed_vents := 0
	for cell in vent_candidates:
		if placed_vents >= 16:
			break
		if _is_clear_of_vents(cell):
			_terrain[_index(cell)] = "v"
			placed_vents += 1
	for i in SIZE * SIZE:
		if _terrain[i] != ".":
			_draw_terrain(Vector2i(i % SIZE, i / SIZE))


func _is_clear_of_vents(cell: Vector2i) -> bool:
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			if _terrain[_index(cell + Vector2i(dx, dy))] == "v":
				return false
	return true


func _draw_terrain(cell: Vector2i) -> void:
	var kind := _terrain[_index(cell)]
	var at := cell * T
	if kind == "v":
		for y in T:
			for x in T:
				var length := Vector2(x - 7.5, y - 7.5).length()
				if length < 6.5:
					var color := INK if length > 5.5 else (Color("4b2d40") if length > 4.0 else (Color("f08a24") if length > 2.0 else Color("f7d560")))
					_out.set_pixelv(at + Vector2i(x, y), color)
		return
	var colors: Array = {
		"i": [Color("a9dcec"), Color("e2f6fb"), Color("7fc0d8")],
		"q": [Color("c99a4e"), Color("b07f3c"), Color("a37235")],
		"m": [Color("5a4a3c"), Color("75614d"), Color("44372f")],
		"g": [Color("2f6e2e"), Color("6cae45"), Color("24552a")],
	}[kind]
	if kind == "g" and _zone[_index(cell)] == W:
		colors = [Color("b5482a"), Color("f0b04a"), Color("8a3322")]
	if kind == "m" and _zone[_index(cell)] == SE:
		colors = [Color("54306f"), Color("7446a0"), Color("41245a")]
	_out.fill_rect(Rect2i(at, Vector2i(T, T)), colors[0])
	match kind:
		"i":
			for i in 7:
				_out.set_pixelv(at + Vector2i(3 + i, 10 - i), colors[1])
				_out.set_pixelv(at + Vector2i(4 + i, 10 - i), colors[1])
			for i in 3:
				_out.set_pixelv(at + Vector2i(10 + i, 12 - i), colors[1])
		"q":
			for y in T:
				for x in T:
					if int(Vector2(x - 7.5, y - 7.5).length()) % 4 == 2:
						_out.set_pixelv(at + Vector2i(x, y), colors[1])
		"m":
			for spot in [Vector2i(3, 4), Vector2i(9, 9), Vector2i(4, 12), Vector2i(11, 3)]:
				_out.fill_rect(Rect2i(at + spot, Vector2i(3, 1)), colors[1])
				_out.fill_rect(Rect2i(at + spot + Vector2i(0, 1), Vector2i(2, 1)), colors[2])
		"g":
			for spot in [Vector2i(2, 2), Vector2i(7, 1), Vector2i(12, 3), Vector2i(4, 7), Vector2i(10, 8), Vector2i(2, 12), Vector2i(7, 12), Vector2i(13, 12)]:
				_out.fill_rect(Rect2i(at + spot, Vector2i(1, 3)), colors[1])
				_out.fill_rect(Rect2i(at + spot + Vector2i(1, 1), Vector2i(1, 2)), colors[2])
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if _terrain[_index(cell + side)] == kind:
			continue
		var corner := Vector2i(0 if side.x < 1 else T - 1, 0 if side.y < 1 else T - 1)
		_out.fill_rect(Rect2i(at + corner, Vector2i(T, 1) if side.y else Vector2i(1, T)), colors[2])


## Healing tiles go on the open tile nearest each spot: plain ground, open on all four sides and not behind
## an object, so players can see them. They use no random numbers, so the rest of the map stays the same.
func _place_healing() -> void:
	var spots: Array[Vector2] = [CENTER]
	for sector in 8:
		spots.append(CENTER + Vector2.UP.rotated(sector * PI / 4) * HEAL_RADIUS)
	for spot in spots:
		var best := Vector2i(-1, -1)
		for i in SIZE * SIZE:
			var cell := Vector2i(i % SIZE, i / SIZE)
			if not _can_heal_at(cell):
				continue
			if best.x < 0 or Vector2(cell).distance_squared_to(spot) < Vector2(best).distance_squared_to(spot):
				best = cell
		if best.x >= 0:
			_terrain[_index(best)] = "h"


func _can_heal_at(cell: Vector2i) -> bool:
	var idx := _index(cell)
	if _tiles[idx] != "." or _terrain[idx] != "." or _keep[idx] >= 2:
		return false
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var ni := _index(cell + side)
		if _tiles[ni] != "." or _terrain[ni] == "h":
			return false
	for rect in _overhang_rects:
		if rect.grow(1).has_point(cell):
			return false
	return true


## Classic Bomberman breakable crate lattice: inter-pillar bridges first, sparse highway junctions,
## no 2x2 crate blobs, and completely open orthogonal perimeter lanes along every locked-zone barrier.
func _is_ortho_barrier(cell: Vector2i) -> bool:
	if _zone_barrier[_index(cell)] != 0:
		return true
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = cell + side
		if Rect2i(0, 0, SIZE, SIZE).has_point(n) and _zone_barrier[_index(n)] != 0:
			return true
	return false


func _place_crates() -> void:
	var crates := {}
	var cells: Array[Vector2i] = []
	for y in range(1, SIZE - 1):
		for x in range(1, SIZE - 1):
			var i := y * SIZE + x
			var cell := Vector2i(x, y)
			if _tiles[i] != "." or _is_ortho_barrier(cell) or not _can_hold_crate(i) or _terrain[i] == "g":
				continue
			if _zone[i] == MID and Vector2(cell).distance_to(CENTER) < 8.5:
				continue
			cells.append(cell)

	# Shuffle candidate cells so crates form organic Bomberman pockets without row/column bias.
	for j in range(cells.size() - 1, 0, -1):
		var k := _rng.randi_range(0, j)
		var tmp := cells[j]
		cells[j] = cells[k]
		cells[k] = tmp

	for cell in cells:
		var i := _index(cell)
		var near_cover := false
		for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			if _tiles[_index(cell + side)] == "#":
				near_cover = true
				break
		var prob := 0.0
		if _zone_role[i] == 0:
			prob = 0.46 if near_cover else 0.30
		elif _zone_deep[i]:
			prob = 0.56 if near_cover else 0.38
		elif _zone_inner[i]:
			prob = 0.70 if near_cover else 0.52
		else:
			prob = 0.84 if near_cover else 0.66
		if _rng.randf() >= prob:
			continue
		if _makes_2x2_crate(cell):
			continue
		var h_run := int(_tiles[_index(cell + Vector2i.LEFT)] == "+") + int(_tiles[_index(cell + Vector2i.RIGHT)] == "+")
		var v_run := int(_tiles[_index(cell + Vector2i.UP)] == "+") + int(_tiles[_index(cell + Vector2i.DOWN)] == "+")
		if h_run == 2 and v_run == 2:
			continue
		_tiles[i] = "+"
		crates[cell] = true

	var golden_caches: Array[Vector2i] = [
		Vector2i(49, 42), Vector2i(57, 49), Vector2i(50, 57), Vector2i(42, 50),
		Vector2i(57, 22), Vector2i(44, 30), Vector2i(72, 67), Vector2i(68, 59), Vector2i(23, 60), Vector2i(30, 54),
	]
	for cell in golden_caches:
		var idx := _index(cell)
		if _tiles[idx] == ".":
			_tiles[idx] = "+"
		crates.erase(cell)

	_open_behind_objects()
	var changed := true
	while changed:
		changed = false
		for i in SIZE * SIZE:
			var cell := Vector2i(i % SIZE, i / SIZE)
			while _tiles[i] == "." and _zone_barrier[i] == 0 and not _can_escape(cell):
				var next := _crate_near(cell, crates)
				if next == Vector2i.ZERO:
					break
				crates.erase(next)
				_tiles[_index(next)] = "."
				changed = true
	for cell in golden_caches:
		if _tiles[_index(cell)] == "+":
			crates[cell] = true
	for cell: Vector2i in crates:
		_crates.append(cell)


func _makes_2x2_crate(cell: Vector2i) -> bool:
	for dy in range(-1, 1):
		for dx in range(-1, 1):
			var cnt := 0
			for oy in 2:
				for ox in 2:
					var c := Vector2i(cell.x + dx + ox, cell.y + dy + oy)
					if c == cell or _tiles[_index(c)] == "+":
						cnt += 1
			if cnt == 4:
				return true
	return false


## Objects are placed as solid rectangles. This opens the tiles where nothing touches the ground: the upper
## rows of standing objects, where players walk behind them, and tiles that the art leaves almost empty,
## such as beside the stem of a big mushroom.
func _open_behind_objects() -> void:
	for prop in _props:
		var image: Image = prop[0]
		var behind: int = image.get_height() / T - _solid_rows.get(image, image.get_height() / T)
		if behind > 0:
			_overhang_rects.append(Rect2i(prop[1] / T, Vector2i(image.get_width() / T, behind)))
		for y in image.get_height() / T:
			for x in image.get_width() / T:
				var part := Rect2i(x * T, y * T, T, T)
				var cell: Vector2i = prop[1] / T + Vector2i(x, y)
				if y < behind:
					_overhang.blit_rect(image, part, cell * T)
				if y < behind or _is_almost_empty(image.get_region(part)):
					_tiles[_index(cell)] = "."


func _is_almost_empty(tile: Image) -> bool:
	var filled := 0
	for i in T * T:
		filled += int(tile.get_pixel(i % T, i / T).a > 0.5)
	return filled < T * T * EMPTY_SHARE


## Whether a player who puts a bomb on this tile can walk to one its blast (one tile each way) misses,
## even while locked-zone barriers are closed.
func _can_escape(bomb: Vector2i) -> bool:
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var first: Vector2i = bomb + side
		var fi := _index(first)
		if _tiles[fi] != "." or _zone_barrier[fi] != 0:
			continue
		for turn in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var second: Vector2i = first + turn
			if second != bomb and _tiles[_index(second)] == "." and _zone_barrier[_index(second)] == 0:
				return true
	return false


## A crate next to this tile, or next to an open tile beside it. Vector2i.ZERO if there is none.
func _crate_near(cell: Vector2i, crates: Dictionary) -> Vector2i:
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if _tiles[_index(cell + side)] == ".":
			for turn in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				if crates.has(cell + side + turn):
					return cell + side + turn
	for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if crates.has(cell + side):
			return cell + side
	return Vector2i.ZERO


## Places count objects of one biome, taking the kinds in turn. Every object keeps one free tile
## around it, so nobody can be walled in.
func _scatter(zone: int, count: int, kinds: Array) -> Vector2i:
	var last := Vector2i.ZERO
	for n in count:
		var image: Image = kinds[n % kinds.size()]
		var size := Vector2i(image.get_width() / T, image.get_height() / T)
		for attempt in 400:
			var at := Vector2i(_rng.randi_range(1, SIZE / 2 - 1), _rng.randi_range(1, SIZE / 2 - 1)) * 2  # In line with the pillars.
			if _fits(at, size, zone):
				_put(at, size, "#")
				_props.append([image, at * T])
				last = at
				break
	return last


func _fits(at: Vector2i, size: Vector2i, zone: int) -> bool:
	# Keep a 2-tile open clearance around every environmental landmark so corridors never pinch.
	for y in range(at.y - 2, at.y + size.y + 2):
		for x in range(at.x - 2, at.x + size.x + 2):
			var cell := Vector2i(x, y)
			if not _is_land(cell) or _tiles[_index(cell)] != "." or _zone_barrier[_index(cell)] != 0:
				return false
			if Rect2i(at, size).has_point(cell) and (_keep[_index(cell)] > 0 or _zone[_index(cell)] != zone):
				return false
	return true


func _put(at: Vector2i, size: Vector2i, tile: String) -> void:
	for y in size.y:
		for x in size.x:
			_tiles[_index(at + Vector2i(x, y))] = tile


## The 3x3 pond of the water tileset, with its grass in the colours of the biome.
func _pool(from: float, to: float, ramp: Array, zone: int) -> Image:
	var pond := _tint(_cut("Water", 0, 6, 3, 3), 0.13, 0.4, [GROUND[zone][1], GROUND[zone][1], GROUND[zone][0]])
	if ramp.is_empty():
		return pond
	var lava := _tint(pond, from, to, ramp)
	for y in lava.get_height():
		for x in lava.get_width():
			if lava.get_pixel(x, y).s < 0.12:  # The white rim of the water.
				lava.set_pixel(x, y, Color("f7d560"))
	return lava


func _pools(zone: int, count: int, pond: Image) -> void:
	for n in count:
		var size := Vector2i(3, 3)
		var bridge := -1
		var image := Image.create(size.x * T, size.y * T, false, Image.FORMAT_RGBA8)
		for y in size.y:
			for x in size.x:
				var part := Vector2i(0 if x == 0 else (2 if x == size.x - 1 else 1), 0 if y == 0 else (2 if y == size.y - 1 else 1))
				image.blit_rect(pond, Rect2i(part * T, Vector2i(T, T)), Vector2i(x, y) * T)
				if zone == S and part == Vector2i(1, 1) and _rng.randf() < 0.5:
					image.blit_rect(_cut("Water", 11, 3), Rect2i(0, 0, T, T), Vector2i(x, y) * T)
				if zone == NE and part == Vector2i(1, 1):
					for i in 3:  # Crust floating on the lava.
						var crust := Vector2i(_rng.randi_range(4, 8), _rng.randi_range(4, 10))
						image.fill_rect(Rect2i(Vector2i(x, y) * T + crust, Vector2i(_rng.randi_range(2, 5), 2)), Color("d9541e"))
		if bridge >= 0:
			for y in size.y:
				var planks := Rect2i(bridge * T, y * T, T, T)
				image.fill_rect(planks, INK)
				for i in 4:
					image.fill_rect(Rect2i(planks.position + Vector2i(1, i * 4), Vector2i(T - 2, 3)), Color("c98548") if zone == S else Color("8a8f9c"))
					image.fill_rect(Rect2i(planks.position + Vector2i(1, i * 4), Vector2i(T - 2, 1)), Color("e8ab68") if zone == S else Color("b3b8c4"))
		var at := _scatter(zone, 1, [image])
		if bridge >= 0 and at != Vector2i.ZERO:
			for y in size.y:
				_tiles[_index(at + Vector2i(bridge, y))] = "."
				_reserve(at + Vector2i(bridge, y), 2)


func _dark(image: Image) -> Image:
	return _tint(image, 0.0, 1.0, [Color("33202f"), Color("4b2d40"), Color("654055"), Color("86586c")], 0.0)


## Clears everything outside the ink outline, so the crate stands on any ground.
func _without_floor(image: Image) -> Image:
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	var queue := [Vector2i.ZERO, Vector2i(T - 1, 0), Vector2i(0, T - 1), Vector2i(T - 1, T - 1)]
	var floor_color := image.get_pixel(0, 0)
	while queue:
		var pixel: Vector2i = queue.pop_back()
		if not bounds.has_point(pixel) or image.get_pixelv(pixel) != floor_color:
			continue
		image.set_pixelv(pixel, Color.TRANSPARENT)
		for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			queue.append(pixel + side)
	return image


func _bamboo(stems: int) -> Image:
	var image := Image.create(stems * T, 3 * T, false, Image.FORMAT_RGBA8)
	for i in stems:
		image.blend_rect(_cut("Nature", 11, 8, 1, 3), Rect2i(0, 0, T, 3 * T), Vector2i(i * T, 0))
	return image


# The pack has no cactus, big mushroom, volcano or reeds, so these are drawn here.

func _canvas(width: int, height: int) -> Image:
	return Image.create(width, height, false, Image.FORMAT_RGBA8)


## Adds a one-pixel ink outline inside the canvas.
func _outline(image: Image) -> Image:
	var result: Image = image.duplicate()
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a > 0:
				continue
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var next: Vector2i = Vector2i(x, y) + side
				if bounds.has_point(next) and image.get_pixelv(next).a > 0:
					result.set_pixel(x, y, INK)
	return result


func _cactus() -> Image:
	var image := _canvas(16, 32)
	var dark := Color("2f7436")
	var mid := Color("4b9440")
	var light := Color("86b84a")
	for part in [Rect2i(5, 6, 6, 25), Rect2i(1, 12, 3, 8), Rect2i(1, 18, 5, 3), Rect2i(12, 9, 3, 9), Rect2i(10, 16, 5, 3)]:
		image.fill_rect(part, mid)
		image.fill_rect(Rect2i(part.position, Vector2i(1, part.size.y)), light)
		image.fill_rect(Rect2i(part.end.x - 1, part.position.y, 1, part.size.y), dark)
	for y in range(9, 30, 4):
		image.set_pixel(8, y, light)
	image.fill_rect(Rect2i(6, 2, 4, 4), Color("ee7fb5"))
	image.fill_rect(Rect2i(7, 3, 2, 2), Color("fbd3e4"))
	return _outline(image)


func _mushroom(size: int) -> Image:
	var image := _canvas(size, size)
	var middle := size / 2.0
	var cap := size * 0.58
	var unit := maxi(1, size / 16)
	for y in range(1, size - 1):
		for x in range(1, size - 1):
			var dx := (x + 0.5 - middle) / (middle - 1)
			var dy := (y + 0.5 - cap) / (cap - 1)
			if y < cap and dx * dx + dy * dy < 1.0:
				var color := Color("e05fc4")
				if dy > -0.28:
					color = Color("b23fa4")
				elif dx < -0.1 and dy < -0.55:
					color = Color("f291dc")
				image.set_pixel(x, y, color)
			elif y >= cap and absf(dx) < 0.36:
				image.set_pixel(x, y, Color("f6ead9") if dx < 0.12 else Color("cdb6bd"))
	for spot in [Vector2(0.27, 0.3), Vector2(0.55, 0.16), Vector2(0.74, 0.34), Vector2(0.46, 0.42)]:
		image.fill_rect(Rect2i(Vector2i(spot * size), Vector2i(2 * unit, 2 * unit) if size > 16 else Vector2i(2, 2)), Color("fbe9f7"))
	return _outline(image)


func _volcano() -> Image:
	var image := _canvas(64, 48)
	for y in range(4, 47):
		var half := 10.0 + (y - 4) * 0.46 + (y / 5 % 2) * 1.5
		for x in range(1, 63):
			var dx := x + 0.5 - 32
			if absf(dx) > half:
				continue
			var color := Color("654055") if dx < -half * 0.35 else (Color("33202f") if dx > half * 0.45 else Color("4b2d40"))
			if y < 10 and absf(dx) < half - 3:
				color = Color("f7b032") if y < 8 else Color("f08a24")
			elif absf(dx + 5) < 2.5 and y < 30 or absf(dx - 5) < 2 and y < 22 or absf(dx) < 1.5 and y < 38:
				color = Color("f08a24") if (x + y) % 5 else Color("f7b032")
			image.set_pixel(x, y, color)
	return _outline(image)


func _reeds() -> Image:
	var image := _canvas(16, 32)
	const LEAF_TOPS := [13, 9, 11, 7, 10, 6, 9, 5, 8, 10, 6, 9, 7, 12]
	for x in LEAF_TOPS.size():
		var color: Color = [Color("5f9a35"), Color("3d7a30"), Color("86b84a")][x % 3]
		image.fill_rect(Rect2i(x + 1, LEAF_TOPS[x], 1, 31 - LEAF_TOPS[x]), color)
	image.fill_rect(Rect2i(1, 26, 14, 5), Color("3d7a30"))
	for stem in [Vector2i(2, 6), Vector2i(7, 1), Vector2i(11, 4)]:
		image.fill_rect(Rect2i(stem.x, stem.y, 3, 9), Color("c9692e"))
		image.fill_rect(Rect2i(stem.x, stem.y, 1, 9), Color("ee9a4d"))
	return _outline(image)


# ---- Check -------------------------------------------------------------------------------------

## With the gates and crates gone, everything must be one area. No open tile may trap a player with
## their own bomb, and the server needs 99 spawn tiles.
func _check() -> bool:
	var counts := {}
	var land := 0
	var trapped := 0
	var spawns := 0
	for i in SIZE * SIZE:
		counts[_tiles[i]] = counts.get(_tiles[i], 0) + 1
		land += _land[i]
		if _tiles[i] != ".":
			continue
		var cell := Vector2i(i % SIZE, i / SIZE)
		var beside := 0
		for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			beside += int(_tiles[_index(cell + side)] == ".")
		spawns += int(beside >= 2)
		if _zone_barrier[i] == 0:
			trapped += int(not _can_escape(cell))
	var terrain := {}
	for kind: String in TERRAIN:
		terrain[TERRAIN[kind]] = _terrain.count(kind)
	var areas := _areas(".+")
	print("Land: %d. Tiles: %s. Special ground: %s" % [land, counts, terrain])
	print("Spawn tiles: %d. Tiles with no way out of a bomb: %d. Areas with the gates and crates gone: %s" % [spawns, trapped, areas])
	if areas.size() != 1 or trapped or spawns < 99:
		push_error("The map has a closed-off area, a trap or too few spawn tiles.")
		return false
	return true


func _areas(open: String) -> Array[int]:
	var seen := PackedByteArray()
	seen.resize(SIZE * SIZE)
	var sizes: Array[int] = []
	for start in SIZE * SIZE:
		if seen[start] or not open.contains(_tiles[start]):
			continue
		var queue := [Vector2i(start % SIZE, start / SIZE)]
		seen[start] = 1
		var count := 0
		while queue:
			var cell: Vector2i = queue.pop_back()
			count += 1
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var next: Vector2i = cell + side
				if _is_land(next) and not seen[_index(next)] and open.contains(_tiles[_index(next)]):
					seen[_index(next)] = 1
					queue.append(next)
		sizes.append(count)
	return sizes
