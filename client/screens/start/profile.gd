## The player's display name and character: random ones the first time the game opens, then whatever
## they last chose. They are kept in user://profile.cfg (IndexedDB in the web build).

const MAX_LENGTH := 24
const SECTION := "player"
const KEY := "display_name"
const CHARACTER_KEY := "character"
const TUTORIAL_KEY := "tutorial_seen"

const ADJECTIVES: Array[String] = [
	"Brave", "Swift", "Sneaky", "Lucky", "Fuzzy", "Mighty", "Jolly", "Rusty", "Zippy", "Bold",
	"Clever", "Dizzy", "Fiery", "Frosty", "Grumpy", "Happy", "Hasty", "Sleepy", "Spicy", "Sunny",
	"Tiny", "Wild", "Witty", "Cosmic", "Shiny", "Bouncy", "Crafty", "Plucky", "Breezy", "Cheeky",
]
const NOUNS: Array[String] = [
	"Otter", "Badger", "Fox", "Panda", "Gecko", "Falcon", "Walrus", "Llama", "Koala", "Moose",
	"Penguin", "Raccoon", "Tiger", "Yak", "Bomber", "Fuse", "Spark", "Ninja", "Comet", "Pebble",
	"Mango", "Pickle", "Noodle", "Muffin", "Turtle", "Ferret", "Puffin", "Lynx", "Wombat", "Rocket",
]

## Checks change it so they do not touch the real profile.
static var path := "user://profile.cfg"

static var _control_chars := RegEx.create_from_string("[\\x{0000}-\\x{001f}\\x{007f}-\\x{009f}]")


## An adjective, a noun and two digits, such as BraveOtter42. Never longer than MAX_LENGTH.
static func random_name(rng: RandomNumberGenerator) -> String:
	return "%s%s%02d" % [
		ADJECTIVES[rng.randi_range(0, ADJECTIVES.size() - 1)],
		NOUNS[rng.randi_range(0, NOUNS.size() - 1)],
		rng.randi_range(10, 99),
	]


## The rules the server checks (Protocol v0): 1 to 24 characters after trimming, no control characters.
static func is_valid(display_name: String) -> bool:
	var trimmed := display_name.strip_edges()
	return not trimmed.is_empty() and trimmed.length() <= MAX_LENGTH and _control_chars.search(trimmed) == null


## Drops control characters, for example from pasted text.
static func clean(display_name: String) -> String:
	return _control_chars.sub(display_name, "", true)


## The saved name, or a new random one, which is saved straight away so the next visit keeps it.
static func load_name(rng: RandomNumberGenerator) -> String:
	var config := ConfigFile.new()
	if config.load(path) == OK:
		var saved: Variant = config.get_value(SECTION, KEY, "")
		if saved is String and is_valid(saved):
			return (saved as String).strip_edges()
	var display_name := random_name(rng)
	save_name(display_name)
	return display_name


static func save_name(display_name: String) -> void:
	var config := ConfigFile.new()
	config.load(path)
	config.set_value(SECTION, KEY, display_name.strip_edges())
	config.save(path)


## The saved character if it is one of `characters`, or a random one of them, saved straight away.
static func load_character(rng: RandomNumberGenerator, characters: Array[String]) -> String:
	if characters.is_empty():
		return ""
	var config := ConfigFile.new()
	if config.load(path) == OK:
		var saved: Variant = config.get_value(SECTION, CHARACTER_KEY, "")
		if saved is String and characters.has(saved):
			return saved
	var character := characters[rng.randi_range(0, characters.size() - 1)]
	save_character(character)
	return character


static func save_character(character: String) -> void:
	var config := ConfigFile.new()
	config.load(path)
	config.set_value(SECTION, CHARACTER_KEY, character)
	config.save(path)


## True once the player has completed or skipped the first-time tutorial (#432).
static func is_tutorial_seen() -> bool:
	var config := ConfigFile.new()
	if config.load(path) == OK:
		return bool(config.get_value(SECTION, TUTORIAL_KEY, false))
	return false


static func mark_tutorial_seen(seen := true) -> void:
	var config := ConfigFile.new()
	config.load(path)
	config.set_value(SECTION, TUTORIAL_KEY, seen)
	config.save(path)
