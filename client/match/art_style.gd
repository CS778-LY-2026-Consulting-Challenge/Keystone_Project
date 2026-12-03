## Art style values agreed in #117. Scripts read them from here, so change a value here rather than in a scene.
extends RefCounted

## Tile size of the source art and the TileSet, in pixels. Ninja Adventure, our art base, uses 16 px tiles.
const TILE_SIZE := 16
## Whole-number zoom for 16 px art: one tile shows as TILE_SIZE * CAMERA_ZOOM = 64 px at 1920x1080.
## Only whole numbers keep pixels even. It is a camera value, so playtests can move it to 3 or 5 without new art.
const CAMERA_ZOOM := 4
## Size of one tile on screen at 1920x1080. The match camera zooms so the current TileSet shows at this size,
## so the 96 px placeholder tiles already show at the final size until the 16 px art replaces them.
const SCREEN_TILE_SIZE := TILE_SIZE * CAMERA_ZOOM

## Which side a player is on, as seen by the local player.
enum Side { SELF, SQUAD, OTHER_SQUAD }

## Ring under the feet. Players keep their own sprite colours; only the ring shows the side.
## There are 33 squads, too many to tell apart by colour, so every other squad shares one colour.
const SELF_COLOR := Color("ffd84a")
const SQUAD_COLOR := Color("2e9bff")
const OTHER_SQUAD_COLOR := Color("f0426b")
## Ghosts never share a squad colour: they have no ring, a pale tint and lower opacity (ghosts arrive with #112).
const GHOST_TINT := Color("e9e4ff")
const GHOST_OPACITY := 0.65
## Dark outline around rings and the arrow over your own head. The ring colours are close in brightness
## to the floor tiles, so the outline is what keeps them readable.
const MARKER_OUTLINE_COLOR := Color("1b1826")


static func side_color(side: int) -> Color:
	match side:
		Side.SELF:
			return SELF_COLOR
		Side.SQUAD:
			return SQUAD_COLOR
		_:
			return OTHER_SQUAD_COLOR


## Readable lighter tint of the side colour for player name labels over dark outlines.
static func side_name_color(side: int) -> Color:
	return side_color(side).lerp(Color.WHITE, 0.4)
