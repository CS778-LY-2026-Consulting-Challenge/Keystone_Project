## Checks the menu style in screens/ui: every colour in the theme comes from the palette, every pixel box
## names palette colours, a palette change reaches the theme, and a half-typed `colors` entry does not
## break it. It needs no server.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_menu_style.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const UiTheme = preload("res://screens/ui/ui_theme.gd")
const UiPalette = preload("res://screens/ui/ui_palette.gd")
const PixelBox = preload("res://screens/ui/pixel_box.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")

var _theme: UiTheme = load("res://screens/ui/ui_theme.tres")
var _palette: UiPalette = load("res://screens/ui/ui_palette.tres")
var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_colors_come_from_palette()
	_check_boxes_name_palette_colors()
	_check_palette_change_reaches_theme()
	_check_half_typed_entry()
	if _failures == 0:
		print("All %d menu style checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_colors_come_from_palette() -> void:
	var names := _palette.names()
	var colors: Dictionary = _theme.colors
	var unknown: Array[String] = []
	for key: String in colors:
		var item := key.split("/")
		var value: PackedStringArray = String(colors[key]).split(" ")
		if item.size() != 2 or not _theme.has_color(item[1], item[0]) or not names.has(value[0]):
			unknown.append(key)
	_check(unknown.is_empty(), "theme: every colors entry names a theme colour and a palette colour %s" % [unknown])
	# Fully clear colours, such as the hidden invite field's, need no palette colour.
	var unlisted: Array[String] = []
	for type in _theme.get_color_type_list():
		for item in _theme.get_color_list(type):
			var key := "%s/%s" % [type, item]
			if _theme.get_color(item, type).a > 0.0 and not colors.has(key):
				unlisted.append(key)
	_check(unlisted.is_empty(), "theme: every visible text colour is listed in colors %s" % [unlisted])
	_check(UiArt.palette == _palette and PixelBox.PALETTE == _palette, "palette: code and boxes read the same palette")


func _check_boxes_name_palette_colors() -> void:
	var names := _palette.names()
	var wrong: Array[String] = []
	for type in _theme.get_stylebox_type_list():
		for item in _theme.get_stylebox_list(type):
			var box := _theme.get_stylebox(item, type)
			if box is PixelBox:
				var pixel_box := box as PixelBox
				for color_name in [pixel_box.fill, pixel_box.edge, pixel_box.outline, pixel_box.tint]:
					if not color_name.is_empty() and not names.has(color_name):
						wrong.append("%s/%s: %s" % [type, item, color_name])
	_check(wrong.is_empty(), "theme: every pixel box names palette colours %s" % [wrong])


## The editor recolours the theme when the palette changes; here the check does what that signal does.
func _check_palette_change_reaches_theme() -> void:
	var before := _palette.yellow_light
	_palette.yellow_light = Color("4dd6ff")
	_theme._recolor()
	_check(_theme.get_color("font_color", "Tagline") == Color("4dd6ff"), "theme: a palette change reaches the text colours")
	_check(_theme.get_color("selection_color", "NameEdit") == Color(_palette.yellow, 0.35),
		"theme: a see-through colour keeps its alpha")
	_palette.yellow_light = before
	_theme._recolor()
	_check(_theme.get_color("font_color", "Tagline") == before, "theme: changing the colour back restores it")


func _check_half_typed_entry() -> void:
	var colors: Dictionary[String, String] = _theme.colors.duplicate()
	var broken: Dictionary[String, String] = colors.duplicate()
	broken[""] = "yellow"
	broken["Label/font_color"] = "text "
	_theme.colors = broken
	_check(not _theme.is_blocking_signals(), "theme: a half-typed entry does not leave the theme silent")
	_check(_theme.get_color("font_color", "Label").a == 1.0, "theme: a trailing space does not make text clear")
	_theme.colors = colors


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: %s" % label)
