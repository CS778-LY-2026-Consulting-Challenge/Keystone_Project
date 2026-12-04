## Writes licences.txt, the licence notices that go next to the web build (#222). The build ships Godot and the
## third-party code and art inside it, such as the Open Sans font (OFL 1.1) and the Godot logo (CC BY 4.0), and their
## licences ask for these notices. Godot lists them itself, so the file matches the Godot that runs this script.
## deploy-web.yml runs it after each export. To try it, from the repo root:
##   godot --headless --path client --script res://tools/web/write_licences.gd -- ../build/web/licences.txt
## A relative path starts from client/. It exits with code 1 if it cannot write the file.
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Give the output path after --, such as: -- ../build/web/licences.txt")
		quit(1)
		return
	var path := args[0] if args[0].is_absolute_path() else ProjectSettings.globalize_path("res://").path_join(args[0])
	path = path.simplify_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		printerr("Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())])
		quit(1)
		return
	# A byte order mark, so browsers read the file as UTF-8 even when the server doesn't say so ("Calabró").
	file.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]))
	file.store_string(text())
	file.close()
	print("Wrote %s" % path)
	quit()


## The whole notice: the art credits first, as players are most likely to look for them, then Godot's licence, every
## component Godot lists with its copyright holders, and the full text of each licence they name.
static func text() -> String:
	var info := Engine.get_version_info()
	var out := PackedStringArray()
	out.append("Keystone - licence notices")
	out.append("")
	out.append("Our own art and sounds are listed with their sources and licences in client/assets/README.md:")
	out.append("https://github.com/CS778-LY-2026-Consulting-Challenge/Keystone_Project/blob/main/client/assets/README.md")
	out.append("")
	out.append("The game runs on Godot Engine %s (https://godotengine.org), which also brings these:" % info.string)
	out.append("- Godot Engine logo by Andrea Calabró, CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).")
	out.append("  It is the page icon and the picture shown while the game starts.")
	out.append("- Open Sans font, Copyright 2020 The Open Sans Project Authors, SIL Open Font License 1.1.")
	out.append("  It is the font of every text in the game. The licence text is under OFL-1.1 below.")
	out.append("")
	out.append(_rule("Godot Engine"))
	out.append(Engine.get_license_text())
	out.append(_rule("Third-party components in Godot Engine"))
	for component in Engine.get_copyright_info():
		for part in component.parts:
			out.append(component.name)
			for holder in part.copyright:
				out.append("  Copyright %s" % holder)
			out.append("  License: %s" % part.license)
			out.append("")
	var licences := Engine.get_license_info()
	for name in licences:
		out.append(_rule("License: %s" % name))
		out.append(licences[name])
	return "\n".join(out) + "\n"


static func _rule(title: String) -> String:
	return "\n%s\n%s\n" % [title, "=".repeat(title.length())]
