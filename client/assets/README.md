# Asset register

Every file in `assets/` is listed here with where it came from, whether we may use it, and what we changed (#120). [`check_sprites.gd`](../tools/sprites/check_sprites.gd) fails if a file in `assets/` is missing from the table below or its row has an empty cell, so add a full row in the same PR as the file.

| File | Source | Licence | Changes | AI-generated |
|---|---|---|---|---|
| `map/map_tiles.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, solid wall from `TilesetRelief.png`, crate from `TilesetElement.png` (#118) | CC0 1.0 | Cut to single 16 px tiles. Floor (alternate shade) recoloured to the palette's `#FFBC75` for the checker pattern. Solid wall given a 1 px `#1B1826` outline on all sides. Crate outline recoloured to `#1B1826` and placed on the floor tile. Two wall colours not in the pack's palette moved to the nearest palette colour (#119). Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/collapse_stages.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: floor from `TilesetFloor.png`, cracks from `TilesetFloorDetail.png`, hole from `TilesetHole.png` (#118) | CC0 1.0 | Cracks recoloured to two browns from the palette (`#D3865F` light, `#965340` deep) and placed on the floor tile. The deep crack combines two crack details. The hole joins the left half of one hole piece to the right half of another, so it stands on its own, and sits on the floor tile. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `map/island/ground.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: trees, rocks, ruins, palms, ponds, ice, crystals and bamboo from `TilesetNature.png`, `TilesetDesert.png`, `TilesetVillageAbandoned.png` and `TilesetWater.png` (#121) | CC0 1.0 | Put together by [`make_island.gd`](../tools/sprites/make_island.gd), some recoloured or outlined. The same script draws the ground, compass, bridges, special ground, cacti, big mushrooms, volcanoes and reeds. | No |
| `map/island/overhang.png` | `map/island/ground.png` (#121) | CC0 1.0 | The parts of its objects that players walk behind, on a clear background. | No |
| `map/island/map_tiles.png` | `map/map_tiles.png` (#121) | CC0 1.0 | The floor around the crate is cleared. | No |
| `player/player_local.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaGreen/SpriteSheet.png` (#119) | CC0 1.0 | The 4 walk frames (first 4 rows), with the facing columns reordered to down, left, right, up. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/player_remote.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/NinjaBlue/SpriteSheet.png` (#119) | CC0 1.0 | Same as `player_local.png`. | No |
| `player/characters/boy.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Actor/Character/Boy/SpriteSheet.png` (#236) | CC0 1.0 | The 4 walk frames (first 4 rows), with the facing columns reordered to down, left, right, up. Dark outline recoloured to `#1B1826`. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `player/characters/camouflage_green.png` | Same pack: `Actor/Character/CamouflageGreen/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/camouflage_red.png` | Same pack: `Actor/Character/CamouflageRed/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/cave_lion.png` | Same pack: `Actor/Character/CaveLion/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/cave_lion_2.png` | Same pack: `Actor/Character/CaveLion2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/cavegirl.png` | Same pack: `Actor/Character/Cavegirl/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/cavegirl_2.png` | Same pack: `Actor/Character/Cavegirl2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/caveman.png` | Same pack: `Actor/Character/Caveman/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/caveman_2.png` | Same pack: `Actor/Character/Caveman2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/demon_green.png` | Same pack: `Actor/Character/DemonGreen/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/demon_red.png` | Same pack: `Actor/Character/DemonRed/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/egg_boy.png` | Same pack: `Actor/Character/EggBoy/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/egg_girl.png` | Same pack: `Actor/Character/EggGirl/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/eskimo.png` | Same pack: `Actor/Character/Eskimo/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/fighter_red.png` | Same pack: `Actor/Character/FighterRed/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/fighter_white.png` | Same pack: `Actor/Character/FighterWhite/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/flam.png` | Same pack: `Actor/Character/Flam/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/gladiator_blue.png` | Same pack: `Actor/Character/GladiatorBlue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/gold_statue.png` | Same pack: `Actor/Character/GoldStatue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/green_pig.png` | Same pack: `Actor/Character/GreenPig/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/hunter.png` | Same pack: `Actor/Character/Hunter/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/inspector.png` | Same pack: `Actor/Character/Inspector/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/knight.png` | Same pack: `Actor/Character/Knight/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/knight_gold.png` | Same pack: `Actor/Character/KnightGold/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/lion.png` | Same pack: `Actor/Character/Lion/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/lion_boy.png` | Same pack: `Actor/Character/LionBoy/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/lion_orange.png` | Same pack: `Actor/Character/LionOrange/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/lion_yellow.png` | Same pack: `Actor/Character/LionYellow/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/man_green.png` | Same pack: `Actor/Character/ManGreen/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/mask_frog.png` | Same pack: `Actor/Character/MaskFrog/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/mask_gold_racoon.png` | Same pack: `Actor/Character/MaskGoldRacoon/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/mask_racoon.png` | Same pack: `Actor/Character/MaskRacoon/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/master.png` | Same pack: `Actor/Character/Master/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/monk.png` | Same pack: `Actor/Character/Monk/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/monk_2.png` | Same pack: `Actor/Character/Monk2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/monkey.png` | Same pack: `Actor/Character/Monkey/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/monkey_boxer_blue.png` | Same pack: `Actor/Character/MonkeyBoxerBlue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/monkey_boxer_red.png` | Same pack: `Actor/Character/MonkeyBoxerRed/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_blue.png` | Same pack: `Actor/Character/NinjaBlue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_blue_2.png` | Same pack: `Actor/Character/NinjaBlue2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_bomb.png` | Same pack: `Actor/Character/NinjaBomb/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_dark.png` | Same pack: `Actor/Character/NinjaDark/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_eskimo.png` | Same pack: `Actor/Character/NinjaEskimo/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_fire.png` | Same pack: `Actor/Character/NinjaFire/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_gray.png` | Same pack: `Actor/Character/NinjaGray/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_green.png` | Same pack: `Actor/Character/NinjaGreen/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_leaf.png` | Same pack: `Actor/Character/NinjaLeaf/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_mage_black.png` | Same pack: `Actor/Character/NinjaMageBlack/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_mage_orange.png` | Same pack: `Actor/Character/NinjaMageOrange/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_masked.png` | Same pack: `Actor/Character/NinjaMasked/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_red.png` | Same pack: `Actor/Character/NinjaRed/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_red_2.png` | Same pack: `Actor/Character/NinjaRed2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_thunder.png` | Same pack: `Actor/Character/NinjaThunder/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_water.png` | Same pack: `Actor/Character/NinjaWater/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/ninja_yellow.png` | Same pack: `Actor/Character/NinjaYellow/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/noble.png` | Same pack: `Actor/Character/Noble/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/old_man.png` | Same pack: `Actor/Character/OldMan/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/old_man_2.png` | Same pack: `Actor/Character/OldMan2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/old_man_3.png` | Same pack: `Actor/Character/OldMan3/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/pig.png` | Same pack: `Actor/Character/Pig/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/princess.png` | Same pack: `Actor/Character/Princess/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/red_gladiator.png` | Same pack: `Actor/Character/RedGladiator/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/red_ninja_3.png` | Same pack: `Actor/Character/RedNinja3/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/robot_camouflage.png` | Same pack: `Actor/Character/RobotCamouflage/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/robot_green.png` | Same pack: `Actor/Character/RobotGreen/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/robot_grey.png` | Same pack: `Actor/Character/RobotGrey/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/samurai.png` | Same pack: `Actor/Character/Samurai/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/samurai_blue.png` | Same pack: `Actor/Character/SamuraiBlue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/shaman.png` | Same pack: `Actor/Character/Shaman/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/shaman_lion.png` | Same pack: `Actor/Character/ShamanLion/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/skeleton.png` | Same pack: `Actor/Character/Skeleton/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/skeleton_demon.png` | Same pack: `Actor/Character/SkeletonDemon/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/sorcerer_black.png` | Same pack: `Actor/Character/SorcererBlack/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/sorcerer_orange.png` | Same pack: `Actor/Character/SorcererOrange/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/statue.png` | Same pack: `Actor/Character/Statue/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/sultan.png` | Same pack: `Actor/Character/Sultan/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/sultan_2.png` | Same pack: `Actor/Character/Sultan2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/tengu.png` | Same pack: `Actor/Character/Tengu/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/tengu_2.png` | Same pack: `Actor/Character/Tengu2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/vampire.png` | Same pack: `Actor/Character/Vampire/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/village_6.png` | Same pack: `Actor/Character/Village6/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager.png` | Same pack: `Actor/Character/Villager/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager_2.png` | Same pack: `Actor/Character/Villager2/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager_3.png` | Same pack: `Actor/Character/Villager3/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager_4.png` | Same pack: `Actor/Character/Villager4/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager_5.png` | Same pack: `Actor/Character/Villager5/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/villager_6.png` | Same pack: `Actor/Character/Villager6/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `player/characters/woman.png` | Same pack: `Actor/Character/Woman/SpriteSheet.png` (#236) | CC0 1.0 | Same as `player/characters/boy.png`. | No |
| `bomb/bomb.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: bomb from `Items/Projectile/Bomb.png`, fuse spark from `FX/Particle/Spark.png` (#121) | CC0 1.0 | Bomb placed in a 16 px tile. Spark recoloured from blue to fire colours and placed on the fuse, small and big. Two more frames with the body recoloured red for the last second. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `bomb/explosion.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `FX/Elemental/Explosion/SpriteSheet.png` (#121) | CC0 1.0 | 16 px tiles cut from the middle of 4 of its frames. Wavy edge with a 1 px `#E46D3A` outline added on the sides where the blast ends, one version for each mix of neighbouring blast tiles. Colours not in the pack's palette moved to the nearest palette colour. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `power_ups/power_ups.png` | Drawn in [`make_sprites.gd`](../tools/sprites/make_sprites.gd) after icons in [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: bomb from `Items/Projectile/Bomb.png`, boot from `Ui/Skill Icon/Items & Weapon/Boot.png`, glove after `Ui/Skill Icon/Job & Action/Punch.png`, shield after `Ui/Skill Icon/Spell/DefenseUpgrade.png`, heart after `Ui/Receptacle/IconHeart.png` (#145, #318, #319, #320, #322) | CC0 1.0 | Twelve icons. The bomb is the pack's 12×13 bomb as it is. The other five common icons are redrawn at 16 px in palette colours, because the pack's skill icons are 24 px: the boot recoloured blue, a white glove with black lines, a light blue shield with white stripes, the heart, and a cross of fire drawn in code. The bomb and the heart have a white plus. The rare remote (a box with a red button), pierce (an arrow through a crate), throw glove (a red and gold throwing glove with an upward lob arrow) and bomb pass boots (a golden winged boot) are drawn in code, with a rainbow outer edge in palette colours. Fast fuse recolours the pack's bomb to the urgent red palette with a golden lightning bolt drawn in code (#320). The twelfth icon is the Mischief Skull (#322), drawn in code as a bone-white skull with glowing crimson eyes and a purple aura in palette colours. Scaled up 6 times with no smoothing to fit the 96 px grid. | No |
| `sprites/bonihe/player.png` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by Pixel-Boy and AAA: `Actor/Character/NinjaMasked/SpriteSheet.png` (#122) | CC0 1.0 | Cropped four walk rows and reordered the facings to down, left, right, up. Recoloured the mask ivory and coral, the clothing slate and teal, and the outline `#1B1826`. | No |
| `sprites/bonihe/ghost.png` | Same pack: `Actor/Monster/Spirit/SpriteSheet.png` (#122) | CC0 1.0 | Reordered the facing columns to match the player sheet, removed the horizontal marker under each frame and recoloured the ghost pale lavender with the shared outline. | No |
| `sprites/bonihe/bomb.png` | Same pack: `Items/Projectile/Bomb.png` (#122) | CC0 1.0 | Centred the 12×13 original in a 16×16 frame and recoloured the shell slate blue, with a gold fuse and the shared outline. | No |
| `sprites/bonihe/explosion.png` | Same pack: `FX/Elemental/Flam/SpriteSheet.png` (#122) | CC0 1.0 | Reduced eight 25×30 frames to 14×14 with nearest-neighbour sampling and centred them in 16×16 cells. Recoloured the flame and added a burgundy outline. Frames play left to right on each affected tile. | No |
| `sprites/bonihe/heart.png` | Same pack: `Ui/Receptacle/Heart.png` (#122) | CC0 1.0 | Took the full and empty frames in that order. Recoloured the full heart pink and coral and gave the empty heart a muted rose rim. Both use the shared outline. | No |
| `sounds/bomb_place.ogg` | `plop_01.ogg` from [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx) by rubberduck (OpenGameArt, 2018-06-29), recorded by the author | CC0 1.0 | Renamed to `bomb_place.ogg`. | No |
| `sounds/bomb_explode.ogg` | `explosion_02.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `bomb_explode.ogg`. | No |
| `sounds/warning.ogg` | `beep_01.ogg` from [50 CC0 Sci-Fi SFX](https://opengameart.org/content/50-cc0-sci-fi-sfx) by rubberduck (OpenGameArt, 2018-07-17) | CC0 1.0 | Renamed to `warning.ogg`. | No |
| `sounds/power_up.wav` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Sounds/Bonus/PowerUp1.wav` (#145) | CC0 1.0 | Renamed to `power_up.wav`. | No |
| `sounds/heal.wav` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Sounds/Magic & Skill/Heal.wav` (#145, #144) | CC0 1.0 | Renamed to `heal.wav`. | No |
| `sounds/hit.wav` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Sounds/Hit & Impact/Hit1.wav` (#145) | CC0 1.0 | Renamed to `hit.wav`. | No |
| `sounds/knockout.wav` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Jingles/Success1.wav` (#238) | CC0 1.0 | Renamed to `knockout.wav`. | No |
| `sounds/countdown_beep.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from a plain tone, A5 (880 Hz), with no recording or sample: the beep for 3, 2 and 1 of the start countdown | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/countdown_go.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from plain tones, A6 (1760 Hz) over A5, with no recording or sample: GO! at the end of the start countdown | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/collapse_rumble.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from low-frequency sine waves and filtered deterministic noise: low earth rumble when a collapse warning starts | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/collapse_crack.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from band-passed deterministic noise and a short knock tone: rock fracture snap while collapse cracks spread | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/collapse_tick.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from a soft square-harmonic tone (E5, 660 Hz): urgent countdown pip for the final 3 seconds before collapse | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/collapse_fall.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from a downward rumble and cascading filtered deterministic noise: short falling rock sound when tiles drop | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `sounds/collapse_safe.wav` | Made by [`make_sounds.gd`](../tools/sounds/make_sounds.gd) from two soft tones (E5 to B5): subtle confirmation chime when stepping from collapsing ground onto safe ground | Ours, made for this project | None. Change the script and run it again to change the sound. | No |
| `music/match.ogg` | `OGG/SpriteSprint_Loop.ogg` from [SUPER 16-BIT SOUNDS](https://dylanntaylor.itch.io/super-16bit-sounds) by Dylann Taylor | CC0 1.0 | Renamed to `match.ogg`. Loops in the game until the final stage. | No |
| `music/lobby.ogg` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Musics/31 - Sunny.ogg` | CC0 1.0 | Renamed to `lobby.ogg`. Loops on the home and lobby screens. | No |
| `music/final_stage.ogg` | [Ninja Adventure](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy: `Audio/Musics/24 - Final Area.ogg` | CC0 1.0 | Renamed to `final_stage.ogg`. Loops in the game from the final stage. | No |

The #118 and #119 map and player sheets, the #236 characters and the #145 power-ups are built by [`tools/sprites/make_sprites.gd`](../tools/sprites/make_sprites.gd). Their source art is kept beside that script. The #122 sheets in `sprites/bonihe/` use the source files listed above. Their pixels were cropped, recoloured and scaled from the CC0 pack.

**Player sprites are a stand-in:** `player_local.png` and `player_remote.png` are Ninja Adventure characters cut and reordered, not our own art. They will be replaced by the player sprite from #122, which changes an open-source asset or is drawn from scratch. Since #236 they only show for a player whose roster entry has no character the client knows, for example from an older server.

**Shared size and palette (#119):** every PNG here is 16 px art scaled up 6 times and uses only the Ninja Adventure palette plus `#1B1826`, except `map/island/ground.png` and `overhang.png`: they are pictures of the whole map at 16 px per tile, with colours outside the palette. [`tools/sprites/check_sprites.gd`](../tools/sprites/check_sprites.gd) checks this.

## From Godot, not in `assets/`

The game also shows art that comes with Godot 4.7 itself. It is not in this folder, so it is listed here.

| What | Where it shows | Source | Licence | What the licence asks |
|---|---|---|---|---|
| Open Sans SemiBold | Every text in the game that has no font of its own: names, timer, countdowns, buttons | Godot's default theme font, `thirdparty/fonts/OpenSans_SemiBold.woff2`, by The Open Sans Project Authors | [SIL OFL 1.1](https://openfontlicense.org/open-font-license-official-text/) | Every copy we ship must carry the copyright notice, "Copyright 2020 The Open Sans Project Authors", and the OFL 1.1 text. Godot's MIT licence does not cover it. |
| Godot logo, web icons | The browser tab icon (`index.icon.png`, 128 px) and the Apple touch icon (`index.apple-touch-icon.png`, 180 px) of the web build, because the project sets no `application/config/icon` | Godot's `editor/icons/DefaultProjectIcon.svg`, from the Godot logo by Andrea Calabró | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | A credit: "Godot Engine logo by Andrea Calabró, CC BY 4.0". Or replace it with our own icon. |
| Godot logo, boot splash | The picture on the game canvas while the engine starts, because the project sets no `application/boot_splash/image` | Godot's `main/splash.png`, from the same logo | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | The same credit, or our own splash. |

**Where the notices are (#222):** Deploy web writes `licences.txt` next to the web build, such as https://cs778.gaoharry.com/dev/licences.txt, with [`tools/web/write_licences.gd`](../tools/web/write_licences.gd). It holds the logo credit, the Open Sans copyright notice and the OFL 1.1 text, and Godot's other notices. The loading page credits the logo at the bottom and links to the file.

## Drawn in code

These have no file: the HUD hearts and timer, bomb countdowns and blast previews, squad rings, the arrow above your player, overlap badges, the minimap, the collapse warning's border and wall cracks, the reconnecting icon, the menus' panels and the map frame. They are shapes and text drawn by our scripts.

## How we know nothing is AI-generated

- Every image above is cut from the Ninja Adventure pack. `make_sprites.gd` and `make_island.gd` only move, recolour and outline its pixels, and `make_island.gd` also draws simple shapes such as the ground and bridges. The #122 sheets in `sprites/bonihe/` were cropped, recoloured and scaled from the same pack. The pack's [itch.io page](https://pixel-boy.itch.io/ninja-adventure-asset-pack) says "No generative AI was used". Pixel-Boy and AAA made it with Aseprite.
- The bomb and warning sounds come from two packs that rubberduck uploaded in 2018, before AI sound generators were in common use. The first says it was recorded with a phone; for the second, rubberduck writes that they created the sounds.
- The power-up, heal, hit and knockout sounds and the final-stage and lobby music are from the Ninja Adventure pack, under the same "No generative AI was used" note.
- The match music is from Dylann Taylor's SUPER 16-BIT SOUNDS. Its page and README say no AI is used in the music, and the itch.io page carries the "No generative AI was used" tag. Credit is not required; the author suggests "Music by Dylann Taylor". The README asks that the original files not be shared as standalone downloads or repackaged as an asset collection, so link to the author's page instead of passing the file on.
- The git history shows who added each file and from which source: `git log --follow client/assets/<file>`.
- The countdown and collapse sounds are synthesized sample by sample in `make_sounds.gd` from plain tones and deterministic filtered noise.
- AI coding assistants helped write scripts such as `make_sprites.gd` and `make_sounds.gd`. No image, sound or text generation model made any asset.
