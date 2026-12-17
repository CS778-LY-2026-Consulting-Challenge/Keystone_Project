## Builds biome-matched pixel-art indestructible pillar tiles for the island map at runtime.
## Extends Island.TILES (cols 0..3) with cols 4..12: one distinct 16x16 pillar per biome + Compass Arena.

const Island = preload("res://match/map/island.gd")

const BIOME_COL_START := 4
const BIOME_COUNT := 9  # 8 outer biomes (0..7) + Compass Arena (8)
const PIXEL_SIZE := 16
const INK := Color("1b1826")

## Palette per area in Island.area_index() order:
## [cap_hi, cap_mid, face_hi, face_mid, face_dark, base_dark, accent]
const PALETTES: Array[Array] = [
	# 0: Snowfield - frosted glacial stone with crisp snow cap
	[Color("f4fafd"), Color("c8e2f0"), Color("86b3cc"), Color("5c8aa8"), Color("3e6582"), Color("284259"), Color("e2f6ff")],
	# 1: Volcano - dark basalt obsidian with glowing ember fissure
	[Color("694c5b"), Color("4a3240"), Color("3d2938"), Color("2b1d29"), Color("201521"), Color("18101a"), Color("f59831")],
	# 2: Desert - sunlit carved sandstone temple block
	[Color("fae3a5"), Color("e6bd6a"), Color("cf934c"), Color("b07238"), Color("855029"), Color("5c351e"), Color("ffeec2")],
	# 3: Mushroom Grove - violet fungal-moss crystal stone
	[Color("d4a3f5"), Color("aa6ed4"), Color("7344a3"), Color("563080"), Color("3e2161"), Color("291445"), Color("f2d6ff")],
	# 4: Swamp - damp teal-moss bog monolith
	[Color("7bd4b2"), Color("4da88c"), Color("356b66"), Color("265252"), Color("1c3b3d"), Color("13282b"), Color("a5ebd0")],
	# 5: Bamboo Forest - weathered jade garden stone with mossy top
	[Color("90d463"), Color("63a845"), Color("5d755e"), Color("455948"), Color("324236"), Color("222e27"), Color("b5eb86")],
	# 6: Autumn Woods - cool forest granite dusted with golden/crimson leaves
	[Color("b5a79e"), Color("8f817a"), Color("786b66"), Color("5e524f"), Color("453b3a"), Color("2e2627"), Color("f2a83b")],
	# 7: Ruins - ancient chiseled limestone masonry with moss seams
	[Color("d6dcc9"), Color("b4bdab"), Color("8b9684"), Color("6d7869"), Color("515c51"), Color("363e38"), Color("82b346")],
	# 8: Compass Arena - regal sandstone-trimmed slate arena monolith
	[Color("efe0c2"), Color("ccb38a"), Color("6e7d91"), Color("505e70"), Color("3a4554"), Color("252d38"), Color("f7ecd2")],
]

static func pillar_atlas_coords(tile: Vector2i) -> Vector2i:
	return Vector2i(BIOME_COL_START + clampi(Island.area_index(tile), 0, BIOME_COUNT - 1), 0)


static func build_texture() -> ImageTexture:
	var base := Island.TILES.get_image()
	base.convert(Image.FORMAT_RGBA8)
	var tile_w := base.get_width() / 4
	var tile_h := base.get_height()
	var total_cols := BIOME_COL_START + BIOME_COUNT
	var sheet := Image.create(tile_w * total_cols, tile_h, false, Image.FORMAT_RGBA8)
	sheet.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
	for biome in range(BIOME_COUNT):
		var icon := _draw_biome_pillar(biome)
		icon.resize(tile_w, tile_h, Image.INTERPOLATE_NEAREST)
		sheet.blit_rect(icon, Rect2i(0, 0, tile_w, tile_h), Vector2i((BIOME_COL_START + biome) * tile_w, 0))
	return ImageTexture.create_from_image(sheet)


static func configure_tile_set(default_tile_set: TileSet, source_id: int, texture: Texture2D = null) -> TileSet:
	var tile_set := default_tile_set.duplicate(true) as TileSet
	var source := tile_set.get_source(source_id) as TileSetAtlasSource
	source.texture = texture if texture != null else build_texture()
	for biome in range(BIOME_COUNT):
		var coords := Vector2i(BIOME_COL_START + biome, 0)
		if not source.has_tile(coords):
			source.create_tile(coords)
	return tile_set


static func _draw_biome_pillar(biome: int) -> Image:
	var pal: Array = PALETTES[biome]
	var cap_hi: Color = pal[0]
	var cap_mid: Color = pal[1]
	var face_hi: Color = pal[2]
	var face_mid: Color = pal[3]
	var face_dark: Color = pal[4]
	var base_dark: Color = pal[5]
	var accent: Color = pal[6]

	var img := Image.create(PIXEL_SIZE, PIXEL_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(INK)

	# Inner bevelled stone block (x: 1..14, y: 1..14), crisp 1px INK frame on all edges.
	img.fill_rect(Rect2i(1, 1, 14, 14), face_mid)
	# Top crown (rows 1..4)
	img.fill_rect(Rect2i(1, 1, 14, 2), cap_hi)
	img.fill_rect(Rect2i(1, 3, 14, 2), cap_mid)
	# Subtle side lighting on stone face (left highlight, right shade)
	img.fill_rect(Rect2i(1, 5, 2, 7), face_hi)
	img.fill_rect(Rect2i(13, 5, 2, 7), face_dark)
	# Bottom heavy pedestal shadow (rows 12..14)
	img.fill_rect(Rect2i(1, 12, 14, 2), face_dark)
	img.fill_rect(Rect2i(1, 14, 14, 1), base_dark)
	# Corner notches for pixel-art stone silhouette
	img.set_pixel(1, 1, cap_mid)
	img.set_pixel(14, 1, cap_mid)
	img.set_pixel(1, 13, base_dark)
	img.set_pixel(14, 13, base_dark)

	match biome:
		0:  # Snowfield: draped snow eaves + glacial crystal highlight
			for x in [2, 3, 4, 8, 9, 10, 12, 13]:
				img.set_pixel(x, 5, cap_mid)
			for x in [3, 9]:
				img.set_pixel(x, 6, cap_mid)
			img.set_pixel(4, 8, accent)
			img.set_pixel(5, 7, accent)
			img.set_pixel(10, 9, accent)
			img.set_pixel(11, 8, accent)
			img.fill_rect(Rect2i(5, 10, 5, 1), face_dark)
		1:  # Volcano: jagged basalt cracks + warm glowing lava fissure
			img.fill_rect(Rect2i(3, 5, 10, 1), face_dark)
			for p in [Vector2i(4, 7), Vector2i(5, 8), Vector2i(6, 8), Vector2i(7, 9), Vector2i(8, 9), Vector2i(9, 10), Vector2i(10, 10), Vector2i(11, 9)]:
				img.set_pixelv(p, accent)
			for p in [Vector2i(6, 8), Vector2i(8, 9), Vector2i(9, 10)]:
				img.set_pixelv(p, Color("f7d560"))
			img.set_pixel(3, 10, base_dark)
			img.set_pixel(12, 7, base_dark)
		2:  # Desert: horizontal sandstone strata + carved temple band
			img.fill_rect(Rect2i(2, 6, 12, 1), face_dark)
			img.fill_rect(Rect2i(2, 10, 12, 1), face_dark)
			for x in [3, 6, 9, 12]:
				img.set_pixel(x, 8, face_dark)
			img.fill_rect(Rect2i(3, 2, 10, 1), accent)
			img.set_pixel(7, 5, face_dark)
			img.set_pixel(8, 11, face_dark)
		3:  # Mushroom Grove: violet cap spots + hanging fungal moss
			for p in [Vector2i(3, 2), Vector2i(4, 2), Vector2i(10, 2), Vector2i(7, 3), Vector2i(12, 3)]:
				img.set_pixelv(p, accent)
			for x in [2, 5, 6, 11, 12]:
				img.set_pixel(x, 5, cap_mid)
			img.set_pixel(6, 6, cap_mid)
			img.set_pixel(11, 6, cap_mid)
			img.set_pixel(4, 9, accent)
			img.set_pixel(9, 8, cap_hi)
		4:  # Swamp: dripping teal bog-moss + damp stone crevices
			for x in [2, 3, 6, 7, 8, 12, 13]:
				img.set_pixel(x, 5, cap_mid)
			for x in [3, 7, 12]:
				img.set_pixel(x, 6, cap_mid)
			img.set_pixel(7, 7, cap_mid)
			img.set_pixel(4, 2, accent)
			img.set_pixel(10, 2, accent)
			img.fill_rect(Rect2i(4, 9, 4, 1), base_dark)
			img.fill_rect(Rect2i(9, 10, 3, 1), base_dark)
		5:  # Bamboo Forest: mossy top + carved garden stone block joint
			for x in [2, 3, 9, 10, 11]:
				img.set_pixel(x, 5, cap_mid)
			img.set_pixel(3, 2, accent)
			img.set_pixel(4, 2, accent)
			img.set_pixel(11, 2, accent)
			img.fill_rect(Rect2i(2, 8, 12, 1), face_dark)
			img.fill_rect(Rect2i(7, 5, 1, 3), face_dark)
			img.fill_rect(Rect2i(4, 9, 1, 3), face_dark)
			img.fill_rect(Rect2i(11, 9, 1, 3), face_dark)
		6:  # Autumn Woods: weathered granite + amber & crimson fallen leaves
			img.fill_rect(Rect2i(2, 8, 12, 1), face_dark)
			img.fill_rect(Rect2i(8, 5, 1, 3), face_dark)
			img.fill_rect(Rect2i(5, 9, 1, 3), face_dark)
			for p in [Vector2i(2, 2), Vector2i(3, 2), Vector2i(3, 3), Vector2i(10, 2), Vector2i(11, 3), Vector2i(12, 2)]:
				img.set_pixelv(p, accent)
			for p in [Vector2i(4, 3), Vector2i(11, 2), Vector2i(6, 5), Vector2i(12, 5)]:
				img.set_pixelv(p, Color("d94a38"))
		7:  # Ruins: ancient chiseled limestone masonry + creeping ruin moss
			img.fill_rect(Rect2i(2, 7, 12, 1), face_dark)
			img.fill_rect(Rect2i(2, 10, 12, 1), face_dark)
			img.fill_rect(Rect2i(6, 4, 1, 3), face_dark)
			img.fill_rect(Rect2i(10, 7, 1, 3), face_dark)
			img.fill_rect(Rect2i(4, 10, 1, 2), face_dark)
			for p in [Vector2i(2, 4), Vector2i(3, 4), Vector2i(3, 5), Vector2i(9, 7), Vector2i(10, 6), Vector2i(11, 7)]:
				img.set_pixelv(p, accent)
		8:  # Compass Arena: sandstone crown + chiseled slate monolith emblem
			img.fill_rect(Rect2i(2, 2, 12, 1), accent)
			img.fill_rect(Rect2i(2, 5, 12, 1), base_dark)
			img.fill_rect(Rect2i(4, 7, 8, 4), face_dark)
			img.fill_rect(Rect2i(5, 8, 6, 2), face_hi)
			img.set_pixel(7, 8, cap_mid)
			img.set_pixel(8, 8, cap_mid)
			img.set_pixel(7, 9, cap_mid)
			img.set_pixel(8, 9, cap_mid)

	return img
