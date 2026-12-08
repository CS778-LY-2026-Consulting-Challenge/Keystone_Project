extends "res://screens/start/modal_window.gd"
## The player guide is available before connecting to a room. Keep the examples and
## numbers here in sync with shared/game-rules.md when the default rules change.

const ActionButton = preload("res://screens/start/action_button.gd")
const MapView = preload("res://match/map/map.gd")

const CARD_SIZE := Vector2(1376, 872)
const SCROLL_STEP := 72
const RESULTS := [
	["What counts as a survivor", "A squad is alive as long as at least one member has a heart. Bot squadmates count. Ghosts and spectators have no hearts. Kills and damage are personal stats and do not decide squad rank."],
	["Last squad standing", "The game settles knockouts that happen at the same instant together. If only one squad has a living member afterward, it wins immediately. One survivor on one heart is enough."],
	["When the timer runs out", "The default match limit is 5 minutes. If two or more squads survive to the deadline, they share first place and the result is a draw. For example, squads with one and three hearts both place first. The best eliminated squad places third."],
	["How eliminated squads are ranked", "Surviving squads come first. Of the eliminated squads, the one that lasted longer places higher. If two squads go out at the same instant, the one that had more total hearts just before that instant places higher. Equal hearts share the rank. The next place skips the tied spots, as in 1, 1, 3."],
	["If the last squads fall together", "The same elimination rule applies. If collapse takes both final squads at once, a squad with three hearts just before collapse beats one with two. If both had three, they share first and draw."],
]
const PICKUPS := [
	["Find them inside breakable walls", "At the start, each breakable wall has an 80% chance to hide one power-up. Bomb the wall to reveal its item, if any. Remote and Pierce are rare. Together, they make up about one in 14 hidden items."],
	["Walk over an exposed item", "A living player collects it automatically. Most items are used up even if you already have the maximum. A player with all three hearts leaves Heal on the floor. A bot with one Speed upgrade leaves additional Speed items for others."],
	["Pick it up before it disappears", "A later explosion burns exposed items in its blast. Items just revealed by a blast survive all blasts at that instant. A collapsing tile removes any item on it, including a hidden one. Exposed items sit on normal floor, so bombs and players can still move there."],
	["Ghosts keep their earlier upgrades", "Ghosts keep upgrades collected while alive, including Kick and Remote. Picking up new items or using healing tiles requires a living player."],
]
const ITEMS := [
	["b", "Bomb", "Adds one active bomb slot, from one at the start to a maximum of four. After a bomb explodes, that slot opens again."],
	["r", "Range", "Adds one tile of blast reach in each of the four directions. Reach starts at one tile and caps at four. Your own tile is also in the blast."],
	["s", "Speed", "Shortens the time it takes to move one tile. Humans can gain two speed upgrades. Bots can gain one."],
	["k", "Kick", "Walk toward a bomb to slide it away. You stay on your tile. The bomb stops before a living player, another bomb, a wall or a gap. It slides through ghosts. The fuse keeps ticking and a blast can still set it off."],
	["p", "Shield", "Absorbs the next damaging blast and gives one second of blast protection. You can hold one shield at a time. Collapse can still knock you out."],
	["h", "Heal", "Restores one heart, up to three. If you already have three, the item stays on the ground."],
	["d", "Remote (rare)", "Press E to detonate all the bombs you placed that are still active. Those bombs still explode when their fuses run out or a blast hits them."],
	["x", "Pierce (rare)", "Bombs placed after picking it up blast through breakable walls and break every one they reach. Solid walls and gaps still stop the blast. A bomb already on the ground keeps its original settings."],
]
const GHOSTS := [
	["After you are knocked out",
		"When ghost play is enabled, choose Become a ghost, Spectate, Play again, or Leave match. "
		+ "If ghosts are unavailable, you can spectate, play again, or leave. "
		+ "A ghost can help its squad with bombs. Only players with hearts keep the squad alive."],
	["Move and place bombs",
		"Move with WASD or the arrow keys at 80% of your living speed. Walls and holes still block you. "
		+ "Explosions cannot hurt you. Press Space to plant a bomb. It explodes after 2 seconds and can damage enemies, break walls, and set off other bombs."],
	["Ghost bomb cooldown", "Ghost bombs have a 5-second cooldown by default. Rooms with older clients use at least 10 seconds."],
	["Spectate and return",
		"Open Show players to watch any living player, including opponents and bots. "
		+ "Squadmates have green names. The rival who knocked you out is marked red while still alive. "
		+ "Possessing means following someone with the camera. Return as a ghost lands you beside them if there is an open floor tile without a bomb."],
	["If your connection drops",
		"Reconnect within ten seconds while you still have hearts to keep playing as a living player. "
		+ "If you are knocked out while disconnected and rejoin within thirty seconds, the game can bring you back as a ghost while ghost play is open."],
	["When the final warning begins",
		"On the default island, the final warning begins 2 minutes 55 seconds after the start, five seconds before the last tiles fall. "
		+ "Ghosts immediately vanish from the arena and minimap. You switch to spectating and cannot return as a ghost. "
		+ "Bombs already placed still follow the normal bomb rules."],
]
const BOTS := [
	["How bots fill the match", "Bots fill empty places in human squads and form their own squads for the remaining seats, up to 99 total players. The server picks 5 to 10 Advanced bots, then randomly splits the rest between Beginner and Regular. Bot difficulty is fixed for that match."],
	["Beginner", "Wanders and drops bombs at random intervals, including on empty tiles. Picks up items along its path. Its movement does not plan ahead for explosions."],
	["Regular", "Drops bombs near enemies or breakable walls. Looks for an escape up to two steps away when a nearby blast or collapse is about a quarter of a second away. Picks up items along its path."],
	["Advanced", "Plans around chain reactions and warned collapse tiles. Looks for a safe exit before bombing an enemy or breakable wall. Seeks useful items up to five safe steps away."],
	["Shared rules", "Bots count as living squad members while they have hearts. A knocked-out bot stops playing. All difficulties can gain one Speed upgrade."],
]

var tabs: TabContainer
var close_button: Button


func _init() -> void:
	super(34.0)
	card.custom_minimum_size = CARD_SIZE
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 18)
	card.add_child(column)

	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "How to Play"
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.add_theme_font_override("font", StartArt.font(1.0, 2))
	title.add_theme_font_size_override("font_size", 50)
	header.add_child(title)
	close_button = ActionButton.make_icon("close", "Close (Esc)", 56.0, 4.0)
	close_button.name = "Close"
	close_button.pressed.connect(close)
	header.add_child(close_button)

	tabs = TabContainer.new()
	tabs.name = "Topics"
	tabs.size_flags_vertical = SIZE_EXPAND_FILL
	tabs.add_theme_font_size_override("font_size", 30)
	tabs.add_theme_color_override("font_selected_color", StartArt.YELLOW_LIGHT)
	tabs.add_theme_color_override("font_unselected_color", StartArt.TEXT)
	column.add_child(tabs)
	_add_topic("Winning & ranking", RESULTS)
	_add_topic("Finding items", PICKUPS)
	_add_topic("Item effects", ITEMS, true)
	_add_topic("Ghosts & spectating", GHOSTS)
	_add_topic("Bot difficulty", BOTS)

	var shortcuts := Label.new()
	shortcuts.text = "A / D   Switch topic     W / S   Scroll     Esc   Close"
	shortcuts.add_theme_font_size_override("font_size", 21)
	shortcuts.add_theme_color_override("font_color", StartArt.MUTED)
	column.add_child(shortcuts)


func open() -> void:
	tabs.current_tab = 0
	var page := tabs.get_tab_control(0) as ScrollContainer
	page.scroll_vertical = 0
	_pop_in()
	tabs.get_tab_bar().grab_focus()


func _add_topic(topic: String, entries: Array, show_icons := false) -> void:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	tabs.set_tab_title(tabs.get_tab_count() - 1, topic)
	var margins := MarginContainer.new()
	margins.size_flags_horizontal = SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		margins.add_theme_constant_override("margin_" + side, 24)
	scroll.add_child(margins)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 24)
	margins.add_child(stack)
	for entry: Array in entries:
		if show_icons:
			_add_entry(stack, entry[1], entry[2], entry[0])
		else:
			_add_entry(stack, entry[0], entry[1])


func _add_entry(stack: VBoxContainer, title: String, text: String, tile := "") -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	stack.add_child(row)
	if not tile.is_empty():
		var icon := TextureRect.new()
		var atlas := AtlasTexture.new()
		atlas.atlas = MapView.POWER_UPS_TEX
		var width := float(atlas.atlas.get_width()) / MapView.POWER_UP_TILES.length()
		atlas.region = Rect2(MapView.POWER_UP_TILES.find(tile) * width, 0, width, atlas.atlas.get_height())
		icon.texture = atlas
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = Vector2(58, 58)
		icon.size_flags_vertical = SIZE_SHRINK_BEGIN
		row.add_child(icon)
	var copy := VBoxContainer.new()
	copy.size_flags_horizontal = SIZE_EXPAND_FILL
	copy.add_theme_constant_override("separation", 6)
	row.add_child(copy)
	var heading := Label.new()
	heading.text = title
	heading.add_theme_color_override("font_color", StartArt.YELLOW_LIGHT)
	heading.add_theme_font_override("font", StartArt.font(0.9))
	heading.add_theme_font_size_override("font_size", 31)
	copy.add_child(heading)
	var body := Label.new()
	body.text = text
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_constant_override("line_spacing", 5)
	copy.add_child(body)


func _unhandled_input(event: InputEvent) -> void:
	super(event)
	if not is_open() or not is_visible_in_tree():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	var page := tabs.get_tab_control(tabs.current_tab) as ScrollContainer
	if key.is_action("move_up") or key.is_action("move_down"):
		page.scroll_vertical += -SCROLL_STEP if key.is_action("move_up") else SCROLL_STEP
	elif key.is_action("move_left") or key.is_action("move_right"):
		var direction := -1 if key.is_action("move_left") else 1
		tabs.current_tab = clampi(tabs.current_tab + direction, 0, tabs.get_tab_count() - 1)
		tabs.get_tab_bar().grab_focus()
	else:
		return
	get_viewport().set_input_as_handled()
