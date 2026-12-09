// What every screen transition shader shares. screen_transition.gd sets each uniform: the colours come
// from the menu palette (ui_palette.tres), so a transition always matches the menus.

uniform vec2 rect_size = vec2(1920.0, 1080.0);
// Runs 0 → 1 while covering the screen, then 0 → 1 again while revealing the next one.
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform bool revealing = false;
// Where the transition starts, in canvas pixels, such as the button the player pressed.
uniform vec2 origin = vec2(960.0, 540.0);
// Which way a sweep runs, length 1. screen_transition.gd picks a new one for each transition.
uniform vec2 direction = vec2(1.0, 0.0);
// A new random number for each transition, for effects that shuffle something.
uniform float seed = 0.0;
// One pixel of the 16 px art, as the menus and the match show it.
uniform float art_pixel = 4.0;

uniform vec4 ink : source_color = vec4(0.106, 0.094, 0.149, 1.0);
uniform vec4 panel : source_color = vec4(0.169, 0.149, 0.267, 1.0);
uniform vec4 panel_light : source_color = vec4(0.227, 0.204, 0.349, 1.0);
uniform vec4 panel_dark : source_color = vec4(0.090, 0.078, 0.165, 1.0);
uniform vec4 yellow : source_color = vec4(1.0, 0.847, 0.290, 1.0);
uniform vec4 yellow_dark : source_color = vec4(0.788, 0.471, 0.118, 1.0);
uniform vec4 orange : source_color = vec4(0.894, 0.427, 0.227, 1.0);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// How far along the sweep a point is: 0 on the side it starts from, 1 on the far side. `uv` is 0..1
// across the screen.
float sweep_at(vec2 uv) {
	float low = min(0.0, direction.x) + min(0.0, direction.y);
	float high = max(0.0, direction.x) + max(0.0, direction.y);
	return (dot(uv, direction) - low) / (high - low);
}
