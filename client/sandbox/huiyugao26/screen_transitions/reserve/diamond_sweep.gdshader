// Screen transition: a grid of 64 px cells, each with a diamond that grows in whole art pixels. The
// diamonds start one after another along `direction`, so a wave of them sweeps the screen, each with a
// yellow rim while it grows. Revealing, the diamonds shrink away in the same order.
shader_type canvas_item;

#include "res://main/transition/transition_common.gdshaderinc"

const float CELL = 64.0;
// The share of the run over which cells start. The rest is how long one diamond takes.
const float SPREAD = 0.65;

void fragment() {
	vec2 p = UV * rect_size;
	vec2 cell = floor(p / CELL);
	float order = sweep_at((cell + 0.5) * CELL / rect_size);
	float local = clamp((progress - order * SPREAD) / (1.0 - SPREAD), 0.0, 1.0);
	float size = revealing ? 1.0 - local : local;

	// Distance from the cell's middle in art pixels, counted as a diamond: 1 to 15 on a 16-pixel cell.
	float half_cell = CELL / art_pixel * 0.5;
	vec2 offset = abs(floor((p - cell * CELL) / art_pixel) + 0.5 - half_cell);
	float distance_out = offset.x + offset.y;
	float radius = floor(size * (half_cell * 2.0 + 1.0));

	vec4 color = vec4(0.0);
	if (distance_out < radius) {
		color = ink;
	} else if (local > 0.0 && local < 1.0 && distance_out < radius + 1.0) {
		color = yellow;
	}
	COLOR = color;
}
