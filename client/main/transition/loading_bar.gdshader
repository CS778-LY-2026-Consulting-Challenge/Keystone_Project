// The loading card's bar: a row of blocks with a lit one running along it, trailing orange as it cools,
// over and over. It says "still working" without claiming to know how long is left.
shader_type canvas_item;

uniform vec2 rect_size = vec2(376.0, 20.0);
uniform float blocks = 12.0;
uniform float gap = 8.0;
// Blocks per second.
uniform float speed = 14.0;
uniform vec4 off : source_color = vec4(0.169, 0.149, 0.267, 1.0);
uniform vec4 head : source_color = vec4(1.0, 0.847, 0.290, 1.0);
uniform vec4 trail : source_color = vec4(0.894, 0.427, 0.227, 1.0);
uniform vec4 ember : source_color = vec4(0.612, 0.227, 0.114, 1.0);

void fragment() {
	vec2 p = UV * rect_size;
	float pitch = (rect_size.x + gap) / blocks;
	float index = floor(p.x / pitch);
	if (p.x - index * pitch >= pitch - gap) {
		COLOR = vec4(0.0);
	} else {
		// The lit block runs a little past the end before it starts again, so the trail can leave.
		float lit = mod(floor(TIME * speed), blocks + 4.0);
		float behind = lit - index;
		vec4 color = off;
		if (behind == 0.0) {
			color = head;
		} else if (behind > 0.0 && behind <= 2.0) {
			color = trail;
		} else if (behind > 2.0 && behind <= 4.0) {
			color = ember;
		}
		COLOR = color;
	}
}
