// Screen transition: ink pours in 16 px columns, each starting at its own moment and speeding up as it
// falls, from the side `direction` points away from. A lit pixel leads each column. Revealing, the ink
// keeps falling the same way and drops off the screen.
shader_type canvas_item;

#include "res://main/transition/transition_common.gdshaderinc"

const float COLUMN = 16.0;
// The latest a column starts, as a share of the run.
const float LATEST_START = 0.35;

void fragment() {
	vec2 p = UV * rect_size;
	// Turn the screen so the ink always falls along +y here.
	vec2 q;
	vec2 size;
	if (abs(direction.y) >= abs(direction.x)) {
		q = direction.y >= 0.0 ? p : vec2(p.x, rect_size.y - p.y);
		size = rect_size;
	} else {
		q = direction.x >= 0.0 ? p.yx : vec2(p.y, rect_size.x - p.x);
		size = rect_size.yx;
	}
	float column = floor(q.x / COLUMN);
	float start = hash(vec2(column, seed)) * LATEST_START;
	float local = clamp((progress - start) / (1.0 - LATEST_START), 0.0, 1.0);
	float fallen = floor(local * local * (size.y + COLUMN) / art_pixel) * art_pixel;
	bool moving = local > 0.0 && local < 1.0;

	vec4 color = vec4(0.0);
	if (revealing) {
		// The top of the ink falls away.
		if (local <= 0.0 || q.y >= fallen + art_pixel) {
			color = ink;
		} else if (q.y >= fallen && moving) {
			color = panel_light;
		}
	} else {
		// The ink pours down from the top.
		if (q.y < fallen - art_pixel) {
			color = ink;
		} else if (q.y < fallen && moving) {
			color = panel_light;
		}
	}
	COLOR = color;
}
