## Builds every sprite in assets/ (#118, #119, #121, #145) from the Ninja Adventure art in ninja/.
## Each sprite is 16 px art, uses only the shared palette (see palette()), and is scaled up 6 times
## with no smoothing so it fits the 96 px TileSet. The 16 px versions are written next to this script.
## Run from the repo root:
##   godot --headless --script client/tools/sprites/make_sprites.gd
## Then check the result with check_sprites.gd.
extends SceneTree

## Our one colour on top of the Ninja Adventure palette: the outline agreed in #117 (ArtStyle.MARKER_OUTLINE_COLOR).
const OUTLINE := Color("1b1826")
## Alternate floor shade for the checker pattern, taken from the palette. It keeps the floor's hue.
const FLOOR_ALT := Color("ffbc75")
## Crack colours, taken from the palette.
const CRACK_LIGHT := Color("d3865f")
const CRACK_DEEP := Color("965340")
## The TileSet uses 96 px tiles, so 16 px art is scaled up 6 times with no smoothing.
const SCALE := 6
const TILE := 16
## Ninja Adventure character sheets have the facings as columns in the order down, up, left, right.
## The game wants down, left, right, up (the order match/player/*_frames.tres read them in), so these are the source columns in that order.
const CHARACTER_COLUMNS: Array[int] = [0, 2, 3, 1]
## The first rows of a Ninja Adventure character sheet are its walk cycle. Row 0 is also the standing pose.
const WALK_FRAMES := 4
## Characters used for the players. Players keep their sprite colours; the ring shows the side (#117).
## They stay as the sprites for a player whose roster entry has no known character (older servers).
const LOCAL_CHARACTER := "NinjaGreen"
const REMOTE_CHARACTER := "NinjaBlue"
## The characters (#236): every Ninja Adventure character whose sheet has the usual 4x7 layout, except Spirit,
## which looks like a ghost. Each is ninja/<Name>.png, written as characters/<name>.png, with <Name> in snake_case,
## for example ninja_blue_2. Since #378 players pick a class instead (CLASSES); the characters still walk on the
## menu island and show for a name the client knows from an older server.
const CHARACTERS: Array[String] = [
	"Boy", "CamouflageGreen", "CamouflageRed", "CaveLion", "CaveLion2", "Cavegirl", "Cavegirl2", "Caveman",
	"Caveman2", "DemonGreen", "DemonRed", "EggBoy", "EggGirl", "Eskimo", "FighterRed", "FighterWhite", "Flam",
	"GladiatorBlue", "GoldStatue", "GreenPig", "Hunter", "Inspector", "Knight", "KnightGold", "Lion", "LionBoy",
	"LionOrange", "LionYellow", "ManGreen", "MaskFrog", "MaskGoldRacoon", "MaskRacoon", "Master", "Monk",
	"Monk2", "Monkey", "MonkeyBoxerBlue", "MonkeyBoxerRed", "NinjaBlue", "NinjaBlue2", "NinjaBomb", "NinjaDark",
	"NinjaEskimo", "NinjaFire", "NinjaGray", "NinjaGreen", "NinjaLeaf", "NinjaMageBlack", "NinjaMageOrange",
	"NinjaMasked", "NinjaRed", "NinjaRed2", "NinjaThunder", "NinjaWater", "NinjaYellow", "Noble", "OldMan",
	"OldMan2", "OldMan3", "Pig", "Princess", "RedGladiator", "RedNinja3", "RobotCamouflage", "RobotGreen",
	"RobotGrey", "Samurai", "SamuraiBlue", "Shaman", "ShamanLion", "Skeleton", "SkeletonDemon", "SorcererBlack",
	"SorcererOrange", "Statue", "Sultan", "Sultan2", "Tengu", "Tengu2", "Vampire", "Village6", "Villager",
	"Villager2", "Villager3", "Villager4", "Villager5", "Villager6", "Woman",
]
## The five classes (#377, #378), after proposal 2 on #377, drawn to match the Ninja Adventure characters: each has
## the body and walk cycle of CLASS_BODY, recoloured with "body" (keys are the sheet's colours, values the class's),
## under a head drawn here as 16 x CLASS_HEAD_ROWS letters of CLASS_COLOURS (. for clear): a front, a side (facing
## left) and a back. _class_sheet() mirrors the side for the right and moves the head down with the body as it walks.
## Nugget is drawn to match the other four. A class sheet is written to characters/<class>.png like the characters
## above. The order is the order players see, before the characters.
const CLASS_BODY := "Villager"
const CLASS_HEAD_ROWS := 12
const CLASS_COLOURS := {"B": "79b8ce", "C": "fce2ca", "D": "543c52", "F": "e46d3a", "G": "abc2bc", "H": "965340", "K": "1b1826", "O": "d78b4a", "P": "a5608b", "R": "e0394c", "S": "ef914f", "W": "f2eaf1", "Y": "f1c471", "b": "4a5270", "c": "eecf9b", "l": "b8dce5", "o": "ff9554", "p": "d3a2c0", "r": "d14b34", "s": "f2ad7d", "t": "2d697b", "w": "ffffff", "y": "ffe18d"}
const CLASS_ART := {
	"hothead": {
		"body": {"548789": "8f3e56", "79b8ce": "543c52", "4e484a": "543c52", "ef914f": "e0394c", "d14b34": "8f3e56", "2e3939": "3b3643"},
		"front": [
			".....K....K.....",
			"....KoK..KoK.K..",
			"...KooK.KyoKKoK.",
			"..KoyoKKoyyoKoK.",
			".KFoyyooyyyyoFK.",
			".KFFoyyyyyyoFFK.",
			".KrFFoooooooFrK.",
			".KrRRFFFFFFRRrK.",
			".KrRKKRRRRKKRrK.",
			".KrRRKRRRRKRRrK.",
			".KrrRRRKKRRRrrK.",
			"..KrrrrrrrrrrK..",
		],
		"side": [
			"......K...K.....",
			".....KoK.KoK.K..",
			"....KyoKKooKKoK.",
			"...KoyyoKoyooK..",
			"..KFoyyyyyyyoFK.",
			".KFFoyyyyyyoFFK.",
			".KFFFooooooFFrK.",
			".KRRRFFFFFFFrrK.",
			".KRKKRRRFFrrrrK.",
			".KRRKRRRRrrrrrK.",
			".KRRRRRRrrrrrK..",
			"..KKRRrrrrrrK...",
		],
		"back": [
			".....K....K.....",
			"....KoK..KoK.K..",
			"...KooK.KooKKoK.",
			"..KooFKKoooFKoK.",
			".KFooooooooooFK.",
			".KFFooooooooFFK.",
			".KrFFFooooFFFrK.",
			".KrFFFFFFFFFFrK.",
			".KrrFFFFFFFFrrK.",
			".KrrrFFFFFFrrrK.",
			".KrrrrrrrrrrrrK.",
			"..KrrrrrrrrrrK..",
		],
	},
	"nugget": {
		"body": {"548789": "f1c471", "79b8ce": "ffe18d", "4e484a": "e46d3a", "ef914f": "f1c471", "d14b34": "d78b4a", "2e3939": "d78b4a"},
		"front": [
			"......K..K......",
			".....KRKKRK.....",
			"....KKRRRRKK....",
			"..KKyyyyyyyyKK..",
			".KYyyyyyyyyyyYK.",
			".KYyyyyyyyyyyYK.",
			".KYYyyyyyyyyYYK.",
			".KYYyKyyyyKyYYK.",
			".KYYyKyFFyKyYYK.",
			".KOYYyyFFyyYYOK.",
			".KOOYYyRRyYYOOK.",
			"..KOOYYRRYYOOK..",
		],
		"side": [
			"......K.K.......",
			".....KRKRK......",
			"....KKRRRKK.....",
			"...KyyyyyyyKK...",
			"..KyyyyyyyyyYK..",
			".KyyyyyyyyyyYK..",
			".KyyKyyyyyyYYK..",
			"KFFKyyyyyyyYYK..",
			"KFFKyyyyyyYYOK..",
			".KRKyyyyyYYYOK..",
			".KRKYyyyYYYOOK..",
			"..KKOYYYYOOOK...",
		],
		"back": [
			"......K..K......",
			".....KRKKRK.....",
			"....KKRRRRKK....",
			"..KKyyyyyyyyKK..",
			".KYyyyyyyyyyyYK.",
			".KYyyyyyyyyyyYK.",
			".KYYyyyyyyyyYYK.",
			".KYYYyyyyyyYYYK.",
			".KOYYYyyyyYYYOK.",
			".KOYYYYYYYYYYOK.",
			".KOOYYYYYYYYOOK.",
			"..KOOOYYYYOOOK..",
		],
	},
	"pot": {
		"body": {"548789": "4a5270", "4e484a": "2d697b", "d14b34": "4a5270", "2e3939": "3b3643"},
		"front": [
			"................",
			"...KKKKKKKKKK...",
			"..KlwBBBBBBBtK..",
			"..KlBBBBBBBBtK..",
			"KKKBBBBBBBBBtKKK",
			"KBKBBBBBBBBBtKBK",
			"KKKbbbbbbbbbbKKK",
			".KllllllllllllK.",
			".KbbbbbbbbbbbbK.",
			"..KssKssssKssK..",
			"..KSsKssssKsSK..",
			"...KSSssssSSK...",
		],
		"side": [
			"................",
			"....KKKKKKKKK...",
			"...KlwBBBBBBtK..",
			"...KlBBBBBBBtK..",
			"...KBBBBBBBBtKKK",
			"...KBBBBBBBBtKBK",
			"...KbbbbbbbbbKKK",
			".KllllllllllllK.",
			".KbbbbbbbbbbbbK.",
			".KsKsssssSSSK...",
			".KssssssSSSSK...",
			"..KKsssSSSSK....",
		],
		"back": [
			"................",
			"...KKKKKKKKKK...",
			"..KlBBBBBBBBtK..",
			"..KlBBBBBBBBtK..",
			"KKKBBBBBBBBBtKKK",
			"KBKBBBBBBBBBtKBK",
			"KKKbbbbbbbbbbKKK",
			".KllllllllllllK.",
			".KbbbbbbbbbbbbK.",
			"..KHHHHHHHHHHK..",
			"..KHHHHHHHHHHK..",
			"...KHHHHHHHHK...",
		],
	},
	"mushy": {
		"body": {"548789": "a5608b", "79b8ce": "d3a2c0", "4e484a": "543c52", "ef914f": "fce2ca", "d14b34": "8f3e56", "2e3939": "543c52"},
		"front": [
			"....KKKKKKKK....",
			"..KKPPPpWPPPKK..",
			".KPPWWPPPPPWPPK.",
			"KPPPWWPPPPPPPPPK",
			"KPPPPPPPWWPPWWPK",
			"KDPPPPPPWWPPPPDK",
			"KDDPPPPPPPPPPDDK",
			".KKKKKKKKKKKKKK.",
			"..KCCCCCCCCCCK..",
			"..KCCKCCCCKCCK..",
			"..KCCKCCCCKCCK..",
			"...KccCCCCccK...",
		],
		"side": [
			"....KKKKKKKK....",
			"..KKPPPWWPPPKK..",
			".KPPPPPWWPPPPPK.",
			"KPWWPPPPPPPPWWPK",
			"KPWWPPPPPPPPWWPK",
			"KDPPPPPWWPPPPDDK",
			"KDDPPPPPPPPPDDDK",
			".KKKKKKKKKKKKKK.",
			"..KCCCCCCCcccK..",
			"..KCKCCCCcccK...",
			"..KCKCCCCcccK...",
			"...KCCCCcccK....",
		],
		"back": [
			"....KKKKKKKK....",
			"..KKPPPPPWWPKK..",
			".KPPWWPPPWWPPPK.",
			"KPPPWWPPPPPPPPPK",
			"KPPPPPPPPPPWWPPK",
			"KDPWPPPPWPPWWPDK",
			"KDDPPPPPPPPPPDDK",
			".KKKKKKKKKKKKKK.",
			"..KccccccccccK..",
			"..KccccccccccK..",
			"..KccccccccccK..",
			"...KccccccccK...",
		],
	},
	"magnet": {
		"body": {"548789": "abc2bc", "79b8ce": "8d977f", "4e484a": "5f7160", "ef914f": "f2eaf1", "d14b34": "8d977f", "2e3939": "5f7160"},
		"front": [
			"..KKKK....KKKK..",
			"..KWWK.yy.KWWK..",
			"..KRRK.y..KRRK..",
			"..KRRKKKKKKRRK..",
			"..KRRRRRRRRRRK..",
			"...KKrrrrrrKK...",
			".KKKKKKKKKKKKKK.",
			".KWWWWWWWWWWWGK.",
			".KWWWKWWWWKWWGK.",
			".KWWWKWWWWKWWGK.",
			".KGWWWWKKWWWGGK.",
			"..KKGGGGGGGGKK..",
		],
		"side": [
			".....KKKK.......",
			".....KWWK.y.....",
			".....KRRK..y....",
			".....KRRK.......",
			"....KRRRRK......",
			"....KrrrrK......",
			".KKKKKKKKKKKKKK.",
			".KWWWWWWWWWWGGK.",
			".KWKWWWWWWWWGGK.",
			".KWKWWWWWWWGGGK.",
			".KWWWWWWWWWGGGK.",
			"..KKGGGGGGGGKK..",
		],
		"back": [
			"..KKKK....KKKK..",
			"..KWWK.yy.KWWK..",
			"..KRRK.y..KRRK..",
			"..KRRKKKKKKRRK..",
			"..KRRRRRRRRRRK..",
			"...KKrrrrrrKK...",
			".KKKKKKKKKKKKKK.",
			".KWWWWWWWWWWWGK.",
			".KWWWWWWWWWWWGK.",
			".KWWGGGGGGWWWGK.",
			".KGWWWWWWWWWGGK.",
			"..KKGGGGGGGGKK..",
		],
	},
}
## Pot's Lid down (#430): the pot a hiding Pot sits under, in CLASS_COLOURS like Pot's own head. Two frames: the lid
## down, then the lid rattling up with steam; skill_effect.gd plays them in turn.
const POT_LID: Array[Array] = [
	[
		"................",
		"................",
		"................",
		".......KK.......",
		"......KlwK......",
		"....KKKKKKKK....",
		"...KlwBBBBBtK...",
		"..KKKKKKKKKKKK..",
		"..KllllllllltK..",
		"KKKlBBBBBBBBtKKK",
		"KBKlBBBBBBBBtKBK",
		"KKKbBBBBBBBBtKKK",
		"..KbbBBBBBBttK..",
		"..KbbbbbbbbttK..",
		"...KbbbbbbbtK...",
		"....KKKKKKKK....",
	],
	[
		"................",
		".W............W.",
		"W.W....KK....W.W",
		".W....KlwK....W.",
		"....KKKKKKKK....",
		"...KlwBBBBBtK...",
		"..KKKKKKKKKKKK..",
		".W............W.",
		"..KllllllllltK..",
		"KKKlBBBBBBBBtKKK",
		"KBKlBBBBBBBBtKBK",
		"KKKbBBBBBBBBtKKK",
		"..KbbBBBBBBttK..",
		"..KbbbbbbbbttK..",
		"...KbbbbbbbtK...",
		"....KKKKKKKK....",
	],
]

## Read by server/src/roster.js: the names the server accepts and picks from, the classes first, then the characters.
const CHARACTERS_JSON := "../../../server/src/characters.json"
## Where the 12x13 bomb sits in its tile, and where its fuse ends.
const BOMB_AT := Vector2i(2, 3)
const BOMB_FUSE_TIP := Vector2i(12, 3)
## Frames of ninja/Spark.png on the fuse: small, then big. Their middle pixel is SPARK_CENTRE.
const BOMB_SPARKS: Array[int] = [0, 2]
const SPARK_CENTRE := Vector2i(4, 4)
## Spark blues to fire colours, and the bomb's greens to reds for its last second. All are in the palette.
const SPARK_COLOURS := {"79b8ce": "ff9554", "abc2bc": "ffe18d"}
const BOMB_URGENT := {"141b1b": "1b1826", "5f7160": "d14b34", "4e484a": "8f3e56", "abc2bc": "ffe18d"}
## Frames of ninja/Explosion.png (40 px each) for the stages of a blast.
const EXPLOSION_FRAMES: Array[int] = [2, 3, 4, 5]
const BLAST_EDGE := Color("e46d3a")
## How many pixels the edge of a blast tile moves in, for each pixel along it.
const BLAST_WAVE: Array[int] = [1, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 1, 1, 0, 0, 1]
## Power-up icons (#145, #318, #319, #320, #322, #432), in the order of their map tiles b, r, s, k, p, h, d, x, t, w, f, c:
## extra bomb, longer blast, speed, kick, shield, heal, the rare remote, pierce, throw glove and bomb pass (with a crisp
## dark outline inside a rainbow halo), fast fuse, and the cursed Mischief Skull (with a purple aura and glowing crimson eyes).
## Each icon uses a distinct silhouette and colour family so players can tell them apart at a glance on every biome.
## In each picture "." is clear and "o" is the outline; the other letters are colours from the palette.
const POWER_UP_PLUS: Array[String] = [
	"..ooo..",
	"..oGo..",
	"oooLooo",
	"oGLGLGo",
	"oooGooo",
	"..oGo..",
	"..ooo..",
]
const POWER_UP_HEART_PLUS: Array[String] = [
	"..ooo..",
	"..owo..",
	"ooowooo",
	"owwwwwo",
	"ooowooo",
	"..owo..",
	"..ooo..",
]
## Speed (#432): emerald-and-lime winged sneaker with white wing and gold speed streaks,
## distinct in both shape and colour from Shield (blue) and Bomb Pass (cyan).
const POWER_UP_SPEED: Array[String] = [
	"................",
	"..oooo..........",
	".owwwwo.........",
	".owaawwo........",
	"..oowwwwooooo...",
	"....oowwoGGGGo..",
	".ooo.oooGLGGGo..",
	".oggo..oGLGGGo..",
	"..oo..oGGGGGGoo.",
	"......oGGGGGLGGo",
	".ooo.oGEEGGGGGGO",
	".oggooGEEEEEEEGO",
	"..oo.owwwwwwwwwo",
	".....oooooooooo.",
	"................",
	"................",
]
## Kick (#432): a leather boot kicking right into a bomb with a bright impact flash.
const POWER_UP_KICK: Array[String] = [
	"................",
	"...........oo...",
	"..oooo....oFgo..",
	"..oKKo.....oo...",
	"..oKKo....oFo...",
	"..oKto...ooooo..",
	"..oKKo..oSwSSSo.",
	"..oKKooogSwSSSSo",
	"..oKKKooogSSSSBo",
	"..oKKKKKogSSBBBo",
	"..otttttto.oBBBo",
	"...oooooo...ooo.",
	"................",
	"................",
	"................",
	"................",
]
const POWER_UP_SHIELD: Array[String] = [
	"................",
	"....oooooooooooo",
	"...olllllllllllo",
	".ooolllllllllllo",
	"ollwwwllllwwwllo",
	"ollwwwwwwwllwllo",
	"ollwwwwwwllwwllo",
	".ollwwwwllwwllo.",
	".ollwwwllwwwllo.",
	".ollwwllwwlwllo.",
	"..ollwlwwlwllo..",
	"..olllwwlwlllo..",
	"...olllwwlllo...",
	"....ollllllo....",
	".....oolloo.....",
	".......oo.......",
]
const POWER_UP_HEART: Array[String] = [
	"..oooo..oooo..",
	".oRRRRoORRRRo.",
	"oPPRRRRRRRRRRo",
	"oPPRRRRRRRRRRo",
	"oRRRRRRRRRRRRo",
	"oRRRRRRRRRRRRo",
	".oRRRRRRRRRRo.",
	"..oRRRRRRRDo..",
	"...oRRRRRDo...",
	"....oRRRDo....",
	".....oRDo.....",
	"......oo......",
]
## The rare remote detonator (#432): handheld trigger with a big red button and glowing signal antenna.
const POWER_UP_REMOTE: Array[String] = [
	"................",
	".........ooo....",
	"........ogggo...",
	".........ooo....",
	"..........o.....",
	"...oooooooooo...",
	"..omwmmmmmmmmo..",
	"..ommoooooommo..",
	"..ommoPRRRommo..",
	"..ommoRRRRommo..",
	"..ommoRRDRommo..",
	"..ommoooooommo..",
	"..ommmmmmmmmmo..",
	"...oooooooooo...",
	"................",
	"................",
]
## The rare pierce: a bright spear-arrow blasting cleanly through a wooden crate.
const POWER_UP_CRATE: Array[String] = [
	"................",
	"................",
	"....oooooooo....",
	"....oCCCCCCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCddddCo....",
	"....oCCCCCCo....",
	"....oooooooo....",
	"................",
	"................",
]
const POWER_UP_ARROW: Array[String] = [
	"................",
	"................",
	"................",
	"................",
	"...........oo...",
	"...........oRo..",
	".oooooooooooRRo.",
	".owwwwwwwwwwRRRo",
	".owwwwwwwwwwRRRo",
	".oooooooooooRRo.",
	"...........oRo..",
	"...........oo...",
	"................",
	"................",
	"................",
	"................",
]
## The rare throw glove (#319): a crimson and gold glove with an upward aqua toss arrow.
const POWER_UP_THROW: Array[String] = [
	"................",
	"........oo......",
	".......oqqo.....",
	"......oqqqqo....",
	".......oqqo.....",
	"..oooo.oqqo.....",
	".oPPRo.oooo.....",
	".oPRRooooooo....",
	".oPRRoPRRRRPo...",
	".oPRRRRRRRRPo...",
	".oRRRRRRRRRRo...",
	"..oRRRRRRRRo....",
	"..oooooooooo....",
	"..oggggggggo....",
	"...oooooooo.....",
	"................",
]
## The rare bomb pass (#318, #432): a dark bomb with a bright cyan arrow arching right over/through it.
const POWER_UP_BOMB_PASS: Array[String] = [
	"................",
	".....oooooo.....",
	"...ooqqqqqqoo...",
	"..oqqqqccqqqqo..",
	".oqqo.oooo.oqqoo",
	".oqo.oSwSSSoqqqo",
	"..o.oSwSSSSooqqo",
	"....oSSccSSo.oo.",
	"....oScqqcSo....",
	"....oScqqcSo....",
	"....oSBccBBo....",
	".....oBBBBo.....",
	"......oooo......",
	"................",
	"................",
	"................",
]
## Fast fuse (#320): a bold yellow-white lightning bolt stamped on the urgent red bomb's fuse.
const POWER_UP_BOLT: Array[String] = [
	"...oooo.",
	"..owggo.",
	".owggo..",
	"owggoooo",
	"ogwggggo",
	"ooooggo.",
	"...oggo.",
	"..ogFo..",
	"..oFo...",
	"..oo....",
]
## The Mischief Skull (#322): bone skull with glowing crimson eyes and a purple aura.
const POWER_UP_SKULL: Array[String] = [
	"................",
	"....vvvvvvvv....",
	"..vvoooooooovv..",
	".vvoawwwwwwaovv.",
	".vowwwwwwwwwwov.",
	".vowooowwooowov.",
	".vowoRowwoRowov.",
	".vowooowwooowov.",
	".voawwwoowwwaov.",
	"..voawwoowwaov..",
	"..vowwwwwwwwov..",
	"...vowowwowov...",
	"...voaoaaoaov...",
	"...voooooooov...",
	"....vvvvvvvv....",
	"................",
]
## The outer halo of a rare icon cycles through these palette colours while keeping the dark outline intact.
const RAINBOW: Array[String] = ["e0394c", "ff9554", "ffe18d", "74a334", "71ddee", "a5608b"]
const POWER_UP_COLOURS := {
	"o": "1b1826", "O": "1b1826", "w": "ffffff", "b": "2d697b", "l": "79b8ce", "c": "71ddee", "q": "8feff1",
	"y": "f1c471", "s": "b8dce5", "r": "e66a3a", "p": "ff8b62", "f": "e46d3a", "F": "ff9554",
	"g": "ffe18d", "h": "fce2ca", "m": "4a5270", "R": "e0394c", "P": "ef9597", "D": "8f3e56",
	"C": "9c6546", "d": "ef914f", "K": "d78b4a", "t": "965340", "S": "5f7160", "B": "4e484a",
	"G": "74a334", "L": "adbc3a", "E": "56864c", "a": "abc2bc", "v": "a5608b",
}

var _here := ""
var _palette: Array[Color] = []


func _init() -> void:
	_here = ProjectSettings.globalize_path(get_script().resource_path).get_base_dir()
	_palette = palette(_here)
	var assets := _here.path_join("../../assets").simplify_path()

	var floor := _tile("Floor", 1, 1)
	var floor_alt := _recolour(floor, FLOOR_ALT)
	var solid_wall := _border(_tile("Relief", 2, 3))
	var breakable_wall := _over(floor, _darkest_to_outline(_tile("Element", 0, 0)))
	_save(_strip([floor, floor_alt, solid_wall, breakable_wall]), "map_tiles.png", assets.path_join("map"))

	var crack := _over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_LIGHT))
	var deep_crack := _over(_over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_DEEP)), _recolour(_tile("FloorDetail", 6, 0), CRACK_DEEP))
	# A hole on its own: the left end and the right end of a one-tile-high hole, joined in the middle.
	var hole := _tile("Hole", 0, 3)
	hole.blit_rect(_tile("Hole", 3, 3), Rect2i(TILE / 2, 0, TILE / 2, TILE), Vector2i(TILE / 2, 0))
	_save(_strip([crack, deep_crack, _over(floor, hole)]), "collapse_stages.png", assets.path_join("map"))

	_save(_bomb(), "bomb.png", assets.path_join("bomb"))
	_save(_explosion(), "explosion.png", assets.path_join("bomb"))
	DirAccess.make_dir_recursive_absolute(assets.path_join("power_ups"))
	_save(_power_ups(), "power_ups.png", assets.path_join("power_ups"))

	_save(_character(LOCAL_CHARACTER), "player_local.png", assets.path_join("player"))
	_save(_character(REMOTE_CHARACTER), "player_remote.png", assets.path_join("player"))
	DirAccess.make_dir_recursive_absolute(_here.path_join("characters"))
	DirAccess.make_dir_recursive_absolute(assets.path_join("player/characters"))
	var names: Array[String] = []
	for player_class: String in CLASS_ART:
		names.append(player_class)
		_save(_class_sheet(CLASS_ART[player_class]), "characters/%s.png" % player_class, assets.path_join("player"))
	for source: String in CHARACTERS:
		names.append(character_name(source))
		_save(_darkest_to_outline(_character(source)), "characters/%s.png" % character_name(source), assets.path_join("player"))
	var pot_frames: Array[Image] = []
	for rows: Array in POT_LID:
		pot_frames.append(_class_picture(rows))
	_save(_strip(pot_frames), "pot_lid.png", assets.path_join("player"))
	var json := FileAccess.open(_here.path_join(CHARACTERS_JSON).simplify_path(), FileAccess.WRITE)
	json.store_string(JSON.stringify(names, "  ") + "\n")
	print("saved characters.json")
	quit()


## The roster name of a character sheet: NinjaBlue2 -> ninja_blue_2.
static func character_name(source: String) -> String:
	var out := ""
	for i in source.length():
		var c := source[i]
		var starts_word := i > 0 and (c != c.to_lower() or (c.is_valid_int() and not source[i - 1].is_valid_int()))
		out += ("_" if starts_word else "") + c.to_lower()
	return out


## The shared palette: every colour in ninja/Palette.png, plus OUTLINE.
static func palette(tools_dir: String) -> Array[Color]:
	var img := Image.load_from_file(tools_dir.path_join("ninja/Palette.png"))
	img.convert(Image.FORMAT_RGBA8)
	var colours: Array[Color] = [OUTLINE]
	for y in img.get_height():
		for x in img.get_width():
			var p := img.get_pixel(x, y)
			if p.a > 0 and not colours.has(Color(p, 1.0)):
				colours.append(Color(p, 1.0))
	return colours


func _tile(sheet: String, col: int, row: int) -> Image:
	var img := Image.load_from_file(_here.path_join("ninja/Tileset%s.png" % sheet))
	img.convert(Image.FORMAT_RGBA8)
	return img.get_region(Rect2i(col * TILE, row * TILE, TILE, TILE))


## The walk cycle of a Ninja Adventure character: one row per walk frame, one column per facing
## in the game's order. Row 0 is the standing pose. player.gd reads the sheet as 4 columns by WALK_FRAMES rows.
func _character(character: String) -> Image:
	var sheet := Image.load_from_file(_here.path_join("ninja/%s.png" % character))
	sheet.convert(Image.FORMAT_RGBA8)
	var out := Image.create(TILE * CHARACTER_COLUMNS.size(), TILE * WALK_FRAMES, false, Image.FORMAT_RGBA8)
	for row in WALK_FRAMES:
		for i in CHARACTER_COLUMNS.size():
			out.blit_rect(sheet, Rect2i(CHARACTER_COLUMNS[i] * TILE, row * TILE, TILE, TILE), Vector2i(i * TILE, row * TILE))
	return out


## A class's walk sheet, in the layout of _character(): a column for each facing (down, left, right, up) and a row for
## each walk frame. The body comes from CLASS_BODY; the head replaces everything above it, one row lower in the frames
## where the body bobs down.
func _class_sheet(art: Dictionary) -> Image:
	var out := _darkest_to_outline(_swap(_character(CLASS_BODY), art.body))
	var mirrored: Array[String] = []
	for row: String in art.side:
		mirrored.append(_mirror(row))
	var heads: Array = [art.front, art.side, mirrored, art.back]
	for i in heads.size():
		var standing_top := _top_row(out, i, 0)
		for frame in WALK_FRAMES:
			var dy := _top_row(out, i, frame) - standing_top
			var at := Vector2i(i * TILE, frame * TILE)
			out.fill_rect(Rect2i(at, Vector2i(TILE, CLASS_HEAD_ROWS + dy)), Color.TRANSPARENT)
			for y in CLASS_HEAD_ROWS:
				for x in TILE:
					var key: String = heads[i][y][x]
					if key != ".":
						out.set_pixel(at.x + x, at.y + y + dy, Color(CLASS_COLOURS[key]))
	return out


## A 16 x 16 picture of CLASS_COLOURS letters (. for clear).
func _class_picture(rows: Array) -> Image:
	var img := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in TILE:
			var key: String = rows[y][x]
			if key != ".":
				img.set_pixel(x, y, Color(CLASS_COLOURS[key]))
	return img


## The first row with a pixel in the tile at column col, row row of a sheet.
func _top_row(sheet: Image, col: int, row: int) -> int:
	for y in TILE:
		for x in TILE:
			if sheet.get_pixel(col * TILE + x, row * TILE + y).a > 0:
				return y
	return 0


func _mirror(row: String) -> String:
	var out := ""
	for i in range(row.length() - 1, -1, -1):
		out += row[i]
	return out


## The bomb sheet: 4 frames, calm with a small spark, calm with a big spark, then the same two with a red body.
func _bomb() -> Image:
	var source := _source("Bomb")
	var calm := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	calm.blit_rect(source, Rect2i(Vector2i.ZERO, source.get_size()), BOMB_AT)
	var urgent := _swap(calm, BOMB_URGENT)
	var frames: Array[Image] = []
	for body: Image in [calm, urgent]:
		for spark: int in BOMB_SPARKS:
			frames.append(_with_spark(body, spark))
	return _strip(frames)


func _with_spark(body: Image, frame: int) -> Image:
	var spark := _swap(_source("Spark").get_region(Rect2i(frame * 10, 0, 10, 8)), SPARK_COLOURS)
	var out: Image = body.duplicate()
	out.blend_rect(spark, Rect2i(0, 0, 10, 8), BOMB_FUSE_TIP - SPARK_CENTRE)
	return out


## The explosion sheet. Each row is one stage of the Ninja Adventure explosion, from white-hot to embers.
## Each column is one 4-bit mask of the neighbours that are also in the blast (1 up, 2 right, 4 down, 8 left),
## so the blast joins up inside and has a wavy outlined edge where it ends. Every tile fills its whole map tile,
## so players can read which tiles were hit.
func _explosion() -> Image:
	var source := _source("Explosion")
	var out := Image.create(TILE * 16, TILE * EXPLOSION_FRAMES.size(), false, Image.FORMAT_RGBA8)
	for row in EXPLOSION_FRAMES.size():
		for mask in 16:
			# Start each column at a different pixel, so neighbouring tiles don't repeat.
			var from := Vector2i(EXPLOSION_FRAMES[row] * 40 + 9 + mask % 5, 12 + mask % 4)
			var tile := source.get_region(Rect2i(from, Vector2i(TILE, TILE)))
			_shape_blast(tile, mask)
			out.blit_rect(tile, Rect2i(0, 0, TILE, TILE), Vector2i(mask * TILE, row * TILE))
	return out


## The power-up sheet (#145): one 16 px icon per kind, in the order of POWER_UP_* above.
func _power_ups() -> Image:
	var bomb := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	var source := _source("Bomb")
	bomb.blit_rect(source, Rect2i(Vector2i.ZERO, source.get_size()), Vector2i(0, TILE - source.get_height()))
	_draw(bomb, POWER_UP_PLUS, Vector2i(TILE - POWER_UP_PLUS[0].length(), 0))
	var heal := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	_draw(heal, POWER_UP_HEART, Vector2i(0, TILE - POWER_UP_HEART.size()))
	_draw(heal, POWER_UP_HEART_PLUS, Vector2i(TILE - POWER_UP_HEART_PLUS[0].length(), 0))
	var pierce := _picture(POWER_UP_CRATE)
	_draw(pierce, POWER_UP_ARROW, Vector2i.ZERO)
	var fast_fuse := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	var red_bomb := _swap(source, BOMB_URGENT)
	fast_fuse.blit_rect(red_bomb, Rect2i(Vector2i.ZERO, red_bomb.get_size()), Vector2i(0, TILE - red_bomb.get_height()))
	_draw(fast_fuse, POWER_UP_BOLT, Vector2i(TILE - POWER_UP_BOLT[0].length(), 0))
	return _strip([bomb, _blast_icon(), _picture(POWER_UP_SPEED), _picture(POWER_UP_KICK), _picture(POWER_UP_SHIELD), heal,
		_rainbow_edge(_picture(POWER_UP_REMOTE)), _rainbow_edge(pierce), _rainbow_edge(_picture(POWER_UP_THROW)),
		_rainbow_edge(_picture(POWER_UP_BOMB_PASS)), fast_fuse, _picture(POWER_UP_SKULL)])


## Adds a 1 px rainbow halo around a rare icon while preserving its dark outline for sharp contrast on every biome (#432).
func _rainbow_edge(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			if img.get_pixel(x, y).a > 0.0:
				continue
			for d: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n := Vector2i(x, y) + d
				if n.x >= 0 and n.y >= 0 and n.x < TILE and n.y < TILE and img.get_pixel(n.x, n.y).a > 0.0:
					out.set_pixel(x, y, Color(RAINBOW[((x + y) / 2) % RAINBOW.size()]))
					break
	return out


## The longer-blast icon: a cross of fire with pointed tips, outlined, white-hot in the middle.
func _blast_icon() -> Image:
	var inside := func(x: int, y: int) -> bool:
		if x < 0 or y < 0 or x >= TILE or y >= TILE:
			return false
		var upright := absf(x - 7.5) < mini(3, mini(y + 1, TILE - y))
		var across := absf(y - 7.5) < mini(3, mini(x + 1, TILE - x))
		return upright or across
	var img := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in TILE:
		for x in TILE:
			if not inside.call(x, y):
				continue
			# How far the pixel is from the edge of the cross: 0 is the outline.
			var depth := 2
			for d: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				if not inside.call(x + d.x, y + d.y):
					depth = 0
				elif depth > 1 and not inside.call(x + 2 * d.x, y + 2 * d.y):
					depth = 1
			var key: String = "h" if x in [7, 8] and y in [7, 8] else ["o", "f", "g"][depth]
			img.set_pixel(x, y, Color(POWER_UP_COLOURS[key]))
	return img


func _picture(rows: Array[String]) -> Image:
	var img := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	_draw(img, rows, Vector2i.ZERO)
	return img


## Draws a picture of POWER_UP_COLOURS letters onto img, with its top left corner at at.
func _draw(img: Image, rows: Array[String], at: Vector2i) -> void:
	for y in rows.size():
		for x in rows[y].length():
			var key := rows[y][x]
			if key != ".":
				img.set_pixel(at.x + x, at.y + y, Color(POWER_UP_COLOURS[key]))


## Cuts the wavy edge on the sides with no neighbour, and outlines it.
func _shape_blast(tile: Image, mask: int) -> void:
	var inside := func(x: int, y: int) -> bool:
		var up := y - BLAST_WAVE[x] if not mask & 1 else TILE
		var right := TILE - 1 - x - BLAST_WAVE[y] if not mask & 2 else TILE
		var down := TILE - 1 - y - BLAST_WAVE[x] if not mask & 4 else TILE
		var left := x - BLAST_WAVE[y] if not mask & 8 else TILE
		return mini(mini(up, down), mini(left, right)) >= 0 and mini(up, down) + mini(left, right) >= 3
	for y in TILE:
		for x in TILE:
			if not inside.call(x, y):
				tile.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			for d: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
				var n := Vector2i(x, y) + d
				var in_tile := Rect2i(0, 0, TILE, TILE).has_point(n)
				var joined: bool = not in_tile and bool(mask & (1 << [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT].find(d)))
				if not joined and (not in_tile or not inside.call(n.x, n.y)):
					tile.set_pixel(x, y, BLAST_EDGE)
					break


func _source(file_name: String) -> Image:
	var img := Image.load_from_file(_here.path_join("ninja/%s.png" % file_name))
	img.convert(Image.FORMAT_RGBA8)
	return img


## Replaces exact colours. Keys and values are hex codes without the #.
func _swap(img: Image, colours: Dictionary) -> Image:
	var out: Image = img.duplicate()
	for y in out.get_height():
		for x in out.get_width():
			var p := out.get_pixel(x, y)
			if p.a > 0 and colours.has(p.to_html(false)):
				out.set_pixel(x, y, Color(colours[p.to_html(false)]))
	return out


func _over(base: Image, top: Image) -> Image:
	var out: Image = base.duplicate()
	out.blend_rect(top, Rect2i(0, 0, TILE, TILE), Vector2i.ZERO)
	return out


func _recolour(img: Image, to: Color) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			var p := out.get_pixel(x, y)
			if p.a > 0:
				out.set_pixel(x, y, Color(to, p.a))
	return out


func _border(img: Image) -> Image:
	var out: Image = img.duplicate()
	for i in TILE:
		out.set_pixel(i, 0, OUTLINE)
		out.set_pixel(i, TILE - 1, OUTLINE)
		out.set_pixel(0, i, OUTLINE)
		out.set_pixel(TILE - 1, i, OUTLINE)
	return out


## Recolours the darkest pixels, the outline of Ninja Adventure art, to our OUTLINE.
func _darkest_to_outline(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in out.get_height():
		for x in out.get_width():
			var p := out.get_pixel(x, y)
			if p.a > 0 and p.get_luminance() < 0.2:
				out.set_pixel(x, y, Color(OUTLINE, p.a))
	return out


## Moves every pixel to the nearest palette colour and makes it fully opaque or fully clear,
## so the few source colours that are not in Palette.png also fit the palette.
func _to_palette(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in out.get_height():
		for x in out.get_width():
			var p := out.get_pixel(x, y)
			if p.a < 0.5:
				out.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				out.set_pixel(x, y, _nearest(p))
	return out


func _nearest(c: Color) -> Color:
	var best := _palette[0]
	var best_distance := INF
	for p in _palette:
		var d := Vector3(c.r - p.r, c.g - p.g, c.b - p.b).length_squared()
		if d < best_distance:
			best_distance = d
			best = p
	return best


func _strip(tiles: Array[Image]) -> Image:
	var img := Image.create(TILE * tiles.size(), TILE, false, Image.FORMAT_RGBA8)
	for i in tiles.size():
		img.blit_rect(tiles[i], Rect2i(0, 0, TILE, TILE), Vector2i(i * TILE, 0))
	return img


func _save(img: Image, file_name: String, assets_dir: String) -> void:
	var small := _to_palette(img)
	small.save_png(_here.path_join(file_name))
	var big: Image = small.duplicate()
	big.resize(small.get_width() * SCALE, small.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	big.save_png(assets_dir.path_join(file_name))
	print("saved ", file_name)
