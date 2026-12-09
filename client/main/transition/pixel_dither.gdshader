// Screen transition: an ordered dither sweeps across the screen in whole art pixels, as old pixel games
// faded. Each transition sweeps a new way (`direction`). Covering, ink fills in through the dither
// pattern, with a lit pixel where each one lands. Revealing, the same sweep carries on and clears the ink.
shader_type canvas_item;

#include "res://main/transition/transition_common.gdshaderinc"

// How wide the dithered part of the sweep is, as a share of the screen.
const float SOFTNESS = 0.45;
const float BAYER[16] = float[16](
	0.0, 8.0, 2.0, 10.0,
	12.0, 4.0, 14.0, 6.0,
	3.0, 11.0, 1.0, 9.0,
	15.0, 7.0, 13.0, 5.0);

void fragment() {
	vec2 p = UV * rect_size;
	vec2 art = floor(p / art_pixel);
	int index = int(mod(art.y, 4.0)) * 4 + int(mod(art.x, 4.0));
	float threshold = (BAYER[index] + 0.5) / 16.0;
	float sweep = sweep_at(art * art_pixel / rect_size);
	float local = clamp((progress * (1.0 + SOFTNESS) - sweep) / SOFTNESS, 0.0, 1.0);
	bool on = local > threshold;
	bool fresh = on && local < 1.0 && local < threshold + 0.08;

	vec4 color;
	if (revealing) {
		color = on ? vec4(0.0) : ink;
	} else {
		color = on ? (fresh ? panel_light : ink) : vec4(0.0);
	}
	COLOR = color;
}
