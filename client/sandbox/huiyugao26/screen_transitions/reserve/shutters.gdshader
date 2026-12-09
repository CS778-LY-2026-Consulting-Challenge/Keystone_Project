// Screen transition: two chunky doors slam shut from opposite sides, left and right or top and bottom
// (from `direction`), and bounce a little as they meet. Each door has a striped face and a yellow
// edge, so the closed doors show a yellow seam. Revealing, the doors hold for a moment, then fly open.
shader_type canvas_item;

#include "res://main/transition/transition_common.gdshaderinc"

void fragment() {
	vec2 p = UV * rect_size;
	vec2 art = floor(p / art_pixel);
	bool from_top = abs(direction.y) > abs(direction.x);
	float along = from_top ? p.y : p.x;
	float span = from_top ? rect_size.y : rect_size.x;

	// How far each door has closed, 0 open to 1 shut.
	float shut;
	if (revealing) {
		float opening = clamp((progress - 0.12) / 0.88, 0.0, 1.0);
		shut = 1.0 - opening * opening;
	} else if (progress < 0.8) {
		float closing = progress / 0.8;
		shut = closing * closing;
	} else {
		shut = 1.0 - 0.05 * sin((progress - 0.8) / 0.2 * PI);
	}
	float edge = floor(shut * span * 0.5 / art_pixel) * art_pixel;
	// Distance from the side the door comes from.
	float depth = min(along, span - along);
	float behind = (edge - depth) / art_pixel;

	vec4 color = vec4(0.0);
	if (behind > 0.0) {
		if (behind <= 1.0) {
			color = ink;
		} else if (behind <= 3.0) {
			color = yellow;
		} else if (behind <= 4.0) {
			color = yellow_dark;
		} else if (behind <= 5.0) {
			color = ink;
		} else {
			bool stripe = mod(floor((art.x + art.y) / 6.0), 2.0) == 0.0;
			color = stripe ? panel : panel_dark;
		}
	}
	COLOR = color;
}
