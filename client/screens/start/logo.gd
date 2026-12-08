@tool
extends Control
## The game's name in chunky pixel letters, with a lit bomb for the O. The letters bob in a slow wave,
## and drop in one by one when play_intro() is called. The editor shows it at rest.

const WORD := "KEYSTONE"
const GLYPHS: Dictionary[String, Array] = {
	"K": ["##..##", "##.##.", "####..", "###...", "####..", "##.##.", "##..##"],
	"E": ["######", "##....", "##....", "#####.", "##....", "##....", "######"],
	"Y": ["##..##", "##..##", ".####.", "..##..", "..##..", "..##..", "..##.."],
	"S": [".#####", "##....", "##....", ".####.", "....##", "....##", "#####."],
	"T": ["######", "..##..", "..##..", "..##..", "..##..", "..##..", "..##.."],
	"N": ["##..##", "###.##", "######", "##.###", "##..##", "##..##", "##..##"],
}
const COLUMNS := 6
const ROWS := 7
const GAP := 1
## Top to bottom, one colour for each row of a letter.
const FACE_COLORS: Array[Color] = [
	Color("fff3b0"), Color("ffe57a"), Color("ffd84a"), Color("ffc23d"), Color("fba535"), Color("f28a33"), Color("e46d3a"),
]
const SIDE_COLOR := Color("9c3a1d")
const INK := Color("1b1826")
const BOMB_BODY := Color("3b3560")
const BOMB_SHADE := Color("29243f")
const BOMB_SHINE := Color("8f8ab8")
const FUSE := Color("c9a06a")
const SPARK_COLORS: Array[Color] = [Color("fff8d8"), Color("ffd84a"), Color("e46d3a")]
## In half-cells.
const BOMB_RADIUS := 6

static var _letter_runs: Dictionary[String, Array] = {}
static var _bomb: Array[Vector3i] = []

## Screen pixels per cell of a letter.
@export var cell := 14.0:
	set(value):
		cell = value
		_update_size()

var _time := 0.0
var _intro := -1.0


func _ready() -> void:
	_update_size()
	set_process(not Engine.is_editor_hint())


func play_intro() -> void:
	_intro = 0.0


func _process(delta: float) -> void:
	_time += delta
	if _intro >= 0.0:
		_intro += delta
		if _intro > 2.0:
			_intro = -1.0
	queue_redraw()


func _update_size() -> void:
	custom_minimum_size = Vector2(
		(WORD.length() * (COLUMNS + GAP) - GAP) * cell + _outline() * 2.0,
		ROWS * cell + _depth() + _outline() * 2.0 + cell)


func _outline() -> float:
	return roundf(cell * 0.35)


func _depth() -> float:
	return roundf(cell * 0.75)


## Where letter `index` sits and how much of it shows, as it drops in and bobs.
func _letter_offset(index: int) -> Array:
	var bob := roundf(sin(_time * 2.2 - index * 0.55) * cell * 0.22)
	if _intro < 0.0:
		return [Vector2(0, bob), 1.0]
	var t := clampf((_intro - index * 0.07) / 0.45, 0.0, 1.0)
	var drop := 1.0 - _ease_out_back(t)
	return [Vector2(0, bob - drop * cell * 5.0), clampf(t * 3.0, 0.0, 1.0)]


static func _ease_out_back(t: float) -> float:
	const C := 1.70158
	return 1.0 + (C + 1.0) * pow(t - 1.0, 3.0) + C * pow(t - 1.0, 2.0)


func _draw() -> void:
	var origin := Vector2(_outline(), _outline() + cell)
	var letters: Array = []
	for index in WORD.length():
		var placement := _letter_offset(index)
		var at: Vector2 = origin + Vector2(index * (COLUMNS + GAP) * cell, 0) + placement[0]
		letters.append([WORD[index], at.round(), placement[1]])
	# Each pass covers every letter, so an outline never draws over the letter next to it.
	for letter: Array in letters:
		if letter[0] != "O":
			_draw_letter(letter[0], letter[1], letter[2], 0)
	for letter: Array in letters:
		if letter[0] != "O":
			_draw_letter(letter[0], letter[1], letter[2], 1)
	for letter: Array in letters:
		if letter[0] != "O":
			_draw_letter(letter[0], letter[1], letter[2], 2)
		else:
			_draw_bomb(letter[1], letter[2])


func _draw_letter(letter: String, at: Vector2, alpha: float, layer: int) -> void:
	var outline := _outline()
	var depth := _depth()
	for run: Vector3i in _runs(letter, false):
		# x is the row, y the first column and z the number of cells side by side.
		var rect := Rect2(at + Vector2(run.y, run.x) * cell, Vector2(run.z, 1) * cell)
		match layer:
			0:
				draw_rect(Rect2(rect.position + Vector2(cell * 0.4, depth + cell * 0.5), rect.size), Color(INK, 0.35 * alpha))
				draw_rect(Rect2(rect.position - Vector2.ONE * outline, rect.size + Vector2(outline * 2.0, outline * 2.0 + depth)), Color(INK, alpha))
			1:
				draw_rect(Rect2(rect.position + Vector2(0, depth), rect.size), Color(SIDE_COLOR, alpha))
			2:
				draw_rect(rect, Color(FACE_COLORS[run.x], alpha))
	if layer == 2:
		for run: Vector3i in _runs(letter, true):
			draw_rect(Rect2(at + Vector2(run.y, run.x) * cell, Vector2(run.z * cell, roundf(cell * 0.2))), Color(1, 1, 1, 0.45 * alpha))


## The cells of a letter as runs side by side in a row, so each run is one rectangle. With `tops`, only
## the cells with nothing above them, which get a shine.
static func _runs(letter: String, tops: bool) -> Array[Vector3i]:
	var key := letter + ("^" if tops else "")
	if _letter_runs.has(key):
		return _letter_runs[key]
	var rows: Array = GLYPHS[letter]
	var runs: Array[Vector3i] = []
	for y in ROWS:
		var x := 0
		while x < COLUMNS:
			if not _lit(rows, x, y, tops):
				x += 1
				continue
			var first := x
			while x < COLUMNS and _lit(rows, x, y, tops):
				x += 1
			runs.append(Vector3i(y, first, x - first))
	_letter_runs[key] = runs
	return runs


static func _lit(rows: Array, x: int, y: int, tops: bool) -> bool:
	return String(rows[y])[x] == "#" and (not tops or y == 0 or String(rows[y - 1])[x] != "#")


## The bomb's body, one run per row from -BOMB_RADIUS to BOMB_RADIUS - 1: [first, last, last lit].
## Cells up to "last lit" face the light; the rest are in shade.
static func _bomb_rows() -> Array[Vector3i]:
	if not _bomb.is_empty():
		return _bomb
	for y in range(-BOMB_RADIUS, BOMB_RADIUS):
		var cells: Array[int] = []
		var lit := -BOMB_RADIUS - 1
		for x in range(-BOMB_RADIUS, BOMB_RADIUS):
			if Vector2(x + 0.5, y + 0.5).length() <= BOMB_RADIUS - 0.05:
				cells.append(x)
				if Vector2(x + 0.5, y + 0.5).dot(Vector2(-0.7, -0.7)) > -2.0:
					lit = x
		if not cells.is_empty():
			_bomb.append(Vector3i(cells[0], cells[-1], mini(lit, cells[-1])))
		else:
			_bomb.append(Vector3i(1, 0, 0))
	return _bomb


## The O: a round bomb with a lit fuse, drawn at half a letter cell per pixel.
func _draw_bomb(at: Vector2, alpha: float) -> void:
	var sub := cell / 2.0
	var center := at + Vector2(COLUMNS * cell / 2.0, ROWS * cell - BOMB_RADIUS * sub)
	var beat := fmod(_time, 1.0)
	var swell := 1.0 + 0.06 * maxf(0.0, 1.0 - beat * 4.0)
	draw_set_transform(center, 0.0, Vector2.ONE * swell)
	var outline := _outline()
	var depth := _depth()
	var cap := Rect2(Vector2(-1, -BOMB_RADIUS - 1) * sub, Vector2(2, 2) * sub)
	var rows := _bomb_rows()
	var spans: Array[Rect2] = []
	var lit_spans: Array[Rect2] = []
	for i in rows.size():
		var row := rows[i]
		if row.x > row.y:
			continue
		var y := i - BOMB_RADIUS
		spans.append(Rect2(Vector2(row.x, y) * sub, Vector2(row.y - row.x + 1, 1) * sub))
		if row.z >= row.x:
			lit_spans.append(Rect2(Vector2(row.x, y) * sub, Vector2(row.z - row.x + 1, 1) * sub))
	for span in spans:
		draw_rect(Rect2(span.position + Vector2(cell * 0.4, depth + cell * 0.5), span.size), Color(INK, 0.35 * alpha))
		draw_rect(Rect2(span.position - Vector2.ONE * outline, span.size + Vector2(outline * 2.0, outline * 2.0 + depth)), Color(INK, alpha))
	draw_rect(cap.grow(outline), Color(INK, alpha))
	for span in spans:
		draw_rect(Rect2(span.position + Vector2(0, depth), span.size), Color("17142a", alpha))
	for span in spans:
		draw_rect(span, Color(BOMB_SHADE, alpha))
	for span in lit_spans:
		draw_rect(span, Color(BOMB_BODY, alpha))
	for c: Vector2i in [Vector2i(-4, -3), Vector2i(-3, -4), Vector2i(-4, -2), Vector2i(-2, -4), Vector2i(-3, -3)]:
		draw_rect(Rect2(Vector2(c) * sub, Vector2.ONE * sub), Color(BOMB_SHINE, alpha))
	draw_rect(Rect2(Vector2(-3, -3) * sub, Vector2.ONE * sub), Color(1, 1, 1, 0.85 * alpha))
	draw_rect(cap, Color("6b6790", alpha))
	draw_set_transform(Vector2.ZERO)
	# The fuse and its spark do not swell with the bomb.
	var fuse_cells: Array[Vector2i] = [Vector2i(0, -BOMB_RADIUS - 2), Vector2i(1, -BOMB_RADIUS - 3), Vector2i(2, -BOMB_RADIUS - 3)]
	for c in fuse_cells:
		draw_rect(Rect2(center + Vector2(c) * sub, Vector2.ONE * sub).grow(outline * 0.6), Color(INK, alpha))
	for c in fuse_cells:
		draw_rect(Rect2(center + Vector2(c) * sub, Vector2.ONE * sub), Color(FUSE, alpha))
	_draw_spark(center + Vector2(3.5, -BOMB_RADIUS - 3.5) * sub, sub, alpha)


func _draw_spark(at: Vector2, sub: float, alpha: float) -> void:
	var frame := int(_time * 14.0) % 3
	var size := sub * (1.6 if frame == 1 else 1.1)
	var color := SPARK_COLORS[frame]
	draw_rect(Rect2(at - Vector2(size * 0.5, size * 1.5), Vector2(size, size * 3.0)), Color(color, alpha))
	draw_rect(Rect2(at - Vector2(size * 1.5, size * 0.5), Vector2(size * 3.0, size)), Color(color, alpha))
	draw_rect(Rect2(at - Vector2.ONE * size * 0.5, Vector2.ONE * size), Color(1, 1, 1, alpha))
	# A few embers fly up and out, each on its own clock.
	for i in 4:
		var life := fmod(_time * 1.6 + i * 0.27, 1.0)
		var angle := -PI / 2.0 + (i - 1.5) * 0.55
		var spot := at + Vector2.from_angle(angle) * (sub * 1.5 + life * sub * 5.0) + Vector2(0, life * life * sub * 3.0)
		var ember := roundf(sub * 0.6 * (1.0 - life) + 2.0)
		draw_rect(Rect2(spot.round(), Vector2.ONE * ember), Color(SPARK_COLORS[i % 3], alpha * (1.0 - life)))
