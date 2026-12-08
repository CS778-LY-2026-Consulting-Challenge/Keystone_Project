## Saves a picture of a scene at the game's size, 1920×1080, so you can look at a screen without opening
## the editor. With --editor it shows what the editor shows when it opens the scene: only @tool scripts
## run, so anything another script builds in code is missing. Use it to check that a screen is laid out
## in its scene (see "Working with Godot" in client/README.md).
## Run from the repo root, without --headless, because it needs to draw:
##   godot --path client --script res://tools/preview/screenshot.gd -- res://screens/start/start.tscn start.png --editor
## Leave out --editor to see the scene running, as F6 shows it. --frames=N waits N frames first (30 by
## default), for example to let an intro finish. A running scene runs its scripts as F6 does, so it can
## read and write the same files under user://, such as the start screen's saved name.
extends SceneTree

const SIZE := Vector2i(1920, 1080)


func _initialize() -> void:
	var paths: Array[String] = []
	var editor_view := false
	var frames := 30
	for arg in OS.get_cmdline_user_args():
		if arg == "--editor":
			editor_view = true
		elif arg.begins_with("--frames="):
			frames = int(arg.get_slice("=", 1))
		else:
			paths.append(arg)
	if paths.size() != 2:
		printerr("Usage: -- <res://scene.tscn> <picture.png> [--editor] [--frames=N]")
		quit(2)
		return
	var packed := load(paths[0]) as PackedScene
	if packed == null:
		printerr("Not a scene: %s" % paths[0])
		quit(2)
		return
	var viewport := SubViewport.new()
	viewport.size = SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(_build(packed.get_state()) if editor_view else packed.instantiate())
	for i in frames:
		await process_frame
	await RenderingServer.frame_post_draw
	var error := viewport.get_texture().get_image().save_png(paths[1])
	print("Saved %s: %s" % [paths[1], error_string(error)])
	quit(0 if error == OK else 1)


## Builds the scene node by node, as the editor does: every property from the scene is set, but a
## script is kept only if it is a @tool script, so the other scripts never run.
func _build(state: SceneState) -> Node:
	var built: Node = null
	for i in state.get_node_count():
		var node: Node
		var instance := state.get_node_instance(i)
		if instance != null:
			node = _build(instance.get_state())
		elif state.get_node_type(i) != &"":
			node = ClassDB.instantiate(state.get_node_type(i))
		else:
			# A node of an instanced scene that this scene changes.
			node = built.get_node(state.get_node_path(i))
		var values := {}
		for p in state.get_node_property_count(i):
			values[state.get_node_property_name(i, p)] = state.get_node_property_value(i, p)
		var script: Script = values.get("script")
		values.erase("script")
		if script != null and script.is_tool():
			node.set_script(script)
		for key: String in values:
			node.set(key, values[key])
		if i == 0:
			built = node
			continue
		node.name = state.get_node_name(i)
		if node.get_parent() == null:
			built.get_node(state.get_node_path(i, true)).add_child(node)
	return built
