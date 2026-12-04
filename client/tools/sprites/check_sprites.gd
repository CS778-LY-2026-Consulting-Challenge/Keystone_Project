## Checks that every file in assets/ has a filled-in row in the asset register, assets/README.md (#120), and that every PNG
## follows the sprite rules (#119):
## - it is 16 px art scaled up 6 times: whole 96 px tiles, and each 6x6 block is one pixel of the art
## - every pixel is fully clear or a fully opaque colour from the shared palette (make_sprites.gd palette())
## Run from the repo root:
##   godot --headless --script client/tools/sprites/check_sprites.gd
## It prints each problem and exits with code 1 if there are any.
extends SceneTree

## The island's ground and overhang (#121) are pictures of the whole map, so they stay at 16 px per tile and the game
## scales them up. Its biomes also use colours outside the palette. They are checked by eye.
const SKIPPED: Array[String] = ["map/island/ground.png", "map/island/overhang.png"]
const MakeSprites = preload("make_sprites.gd")


func _init() -> void:
	var here := ProjectSettings.globalize_path(get_script().resource_path).get_base_dir()
	var assets := here.path_join("../../assets").simplify_path()
	var palette := {}
	for c in MakeSprites.palette(here):
		palette[c.to_html(false)] = true

	var files := _pngs(assets)
	var problems := 0
	for path in files:
		var found := _check(path, palette)
		for p in found:
			printerr("%s: %s" % [path.trim_prefix(assets + "/"), p])
		problems += found.size()
	var rows := _register_rows(assets)
	for name in _registered(assets):
		if not rows.has(name):
			printerr("%s: not in the asset register, assets/README.md. Add a row with its source, licence and changes." % name)
			problems += 1
		elif not rows[name].is_empty():
			printerr("%s: its row in assets/README.md has no %s." % [name, " or ".join(rows[name])])
			problems += 1
	if problems == 0:
		print("All %d files are in the asset register. All %d sprites are 16 px art scaled 6 times and use only the %d palette colours." % [_registered(assets).size(), files.size(), palette.size()])
	quit(1 if problems > 0 else 0)


## The rows of the register's asset table, the first table in assets/README.md: each file's path in the first
## column, such as `map/map_tiles.png`, mapped to the names of its empty columns.
func _register_rows(assets: String) -> Dictionary:
	var rows := {}
	var header: PackedStringArray = []
	for line in FileAccess.get_file_as_string(assets.path_join("README.md")).split("\n"):
		line = line.strip_edges()
		if not line.begins_with("|"):
			if not header.is_empty():
				break  # The end of the first table.
			continue
		var cells := _cells(line)
		if header.is_empty():
			header = cells
		elif cells[0].begins_with("`") and cells[0].ends_with("`"):
			var empty: Array[String] = []
			for i in range(1, header.size()):
				if i >= cells.size() or cells[i].is_empty():
					empty.append(header[i])
			rows[cells[0].trim_prefix("`").trim_suffix("`")] = empty
	return rows


## The cells of one table row, trimmed, without the empty strings before the first and after the last "|".
func _cells(line: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for cell in line.trim_prefix("|").trim_suffix("|").split("|"):
		out.append(cell.strip_edges())
	return out


## The files in assets/ that need a row: all but the register itself and Godot's .import files.
func _registered(assets: String) -> Array[String]:
	var out: Array[String] = []
	for path in _files(assets):
		var name := path.trim_prefix(assets + "/")
		if name != "README.md" and name.get_extension() != "import":
			out.append(name)
	return out


func _files(dir: String) -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_files(dir.path_join(d)))
	return out


func _pngs(dir: String) -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() == "png" and not SKIPPED.any(func(s: String) -> bool: return dir.path_join(f).ends_with(s)):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_pngs(dir.path_join(d)))
	return out


func _check(path: String, palette: Dictionary) -> Array[String]:
	var tile := MakeSprites.TILE * MakeSprites.SCALE
	var scale := MakeSprites.SCALE
	var img := Image.load_from_file(path)
	if img == null:
		return ["cannot be read"]
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	if w % tile != 0 or h % tile != 0:
		return ["is %dx%d, not whole %d px tiles" % [w, h, tile]]

	var problems: Array[String] = []
	var off_palette := {}
	var blurred := 0
	var see_through := 0
	for by in h / scale:
		for bx in w / scale:
			var c := img.get_pixel(bx * scale, by * scale)
			for y in scale:
				for x in scale:
					if img.get_pixel(bx * scale + x, by * scale + y) != c:
						blurred += 1
			if c.a8 != 0 and c.a8 != 255:
				see_through += 1
			elif c.a8 == 255 and not palette.has(c.to_html(false)):
				off_palette[c.to_html(false)] = true
	if blurred > 0:
		problems.append("%d pixels differ from their 6x6 block: scale 16 px art with no smoothing" % blurred)
	if see_through > 0:
		problems.append("%d art pixels are partly transparent" % see_through)
	if not off_palette.is_empty():
		problems.append("colours not in the palette: #%s" % ", #".join(off_palette.keys()))
	return problems
