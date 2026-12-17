## The island map (#121): its art, its walls and the names of its areas.
## The server names it in match_start.map.name. MapView draws it, and MapOverlay shows the area names.

const NAME := "island"
const GROUND := preload("res://assets/map/island/ground.png")
## The upper parts of trees, columns and so on, again. They go over the players who walk behind them.
const OVERHANG := preload("res://assets/map/island/overhang.png")
const TILES := preload("res://assets/map/island/map_tiles.png")
const Rows = preload("res://match/map/island_rows.gd")

## Half the width of the octagon in the middle, in tiles. The same as ARENA in tools/sprites/make_island.gd.
const ARENA := 18.5
const ARENA_NAME := "Compass Arena"
## Clockwise from the top, an eighth of a turn each.
const AREA_NAMES: Array[String] = [
	"Snowfield", "Volcano", "Desert", "Mushroom Grove", "Swamp", "Bamboo Forest", "Autumn Woods", "Ruins",
]


static func size() -> Vector2i:
	return Vector2i(Rows.ROWS[0].length(), Rows.ROWS.size())


## What GROUND shows on this tile: "#" for anything solid, "." for open ground.
static func drawn_tile(tile: Vector2i) -> String:
	return Rows.ROWS[tile.y][tile.x]


static func area_index(tile: Vector2i) -> int:
	var offset := Vector2(tile) - (Vector2(size()) - Vector2.ONE) / 2.0
	var across := maxf(absf(offset.x), absf(offset.y))
	if maxf(across, (absf(offset.x) + absf(offset.y)) / sqrt(2.0)) < ARENA:
		return AREA_NAMES.size()
	return posmod(roundi((offset.angle() + PI / 2.0) / (PI / 4.0)), AREA_NAMES.size())


static func area_name(tile: Vector2i) -> String:
	var idx := area_index(tile)
	return ARENA_NAME if idx == AREA_NAMES.size() else AREA_NAMES[idx]
