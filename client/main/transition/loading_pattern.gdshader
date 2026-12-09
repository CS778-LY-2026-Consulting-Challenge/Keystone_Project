// The loading screen's background: the game's power-up icons (assets/power_ups/power_ups.png) in a grid
// with every other row offset by half a cell, each cell holding a random icon, all drifting the same
// way. The icons are drawn in two palette shades on ink, so the loading card in front stays easy to read.
// The drift moves a whole screen pixel at a time, as the project snaps 2D to pixels, so it stays smooth.
shader_type canvas_item;

uniform vec2 rect_size = vec2(1920.0, 1080.0);
uniform sampler2D icons : source_color, filter_nearest;
uniform float icon_count = 11.0;
// Pixels of each icon in the sheet, across and down.
uniform float icon_art = 16.0;
uniform float art_pixel = 4.0;
uniform float cell = 128.0;
// Pixels per second.
uniform vec2 scroll = vec2(-60.0, -30.0);
uniform vec4 background : source_color = vec4(0.106, 0.094, 0.149, 1.0);
uniform vec4 shade : source_color = vec4(0.169, 0.149, 0.267, 1.0);
uniform vec4 light : source_color = vec4(0.227, 0.204, 0.349, 1.0);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec2 p = UV * rect_size;
	vec2 q = p - floor(TIME * scroll);
	float row = floor(q.y / cell);
	q.x += mod(row, 2.0) * cell * 0.5;
	vec2 at = vec2(floor(q.x / cell), row);
	vec2 art = floor((q - at * cell - (cell - icon_art * art_pixel) * 0.5) / art_pixel);
	float icon = floor(hash(at) * icon_count);

	vec4 color = background;
	if (art.x >= 0.0 && art.y >= 0.0 && art.x < icon_art && art.y < icon_art) {
		vec2 uv = vec2((icon * icon_art + art.x + 0.5) / (icon_count * icon_art), (art.y + 0.5) / icon_art);
		vec4 texel = texture(icons, uv);
		if (texel.a > 0.5) {
			float brightness = dot(texel.rgb, vec3(0.299, 0.587, 0.114));
			color = brightness > 0.45 ? light : shade;
		}
	}
	COLOR = color;
}
