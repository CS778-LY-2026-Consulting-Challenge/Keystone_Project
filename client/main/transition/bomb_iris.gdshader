// Screen transition: an iris in the shape of a bomb, a round hole with a fuse cap, closes on `origin`
// (such as the button the player pressed), with a spark fizzing on the fuse. Revealing, the bomb-shaped
// hole opens from the middle of the new screen. Edges step in whole art pixels.
shader_type canvas_item;

#include "res://main/transition/transition_common.gdshaderinc"

void fragment() {
	vec2 p = UV * rect_size;
	vec2 art = floor(p / art_pixel) + 0.5;
	vec2 centre = floor(origin / art_pixel) + 0.5;
	vec2 cells = rect_size / art_pixel;
	float farthest = length(max(centre, cells - centre)) + 8.0;
	float t = revealing ? 1.0 - progress : progress;
	float eased = t * t * (3.0 - 2.0 * t);
	float radius = floor((1.0 - eased) * farthest);

	vec2 rel = art - centre;
	bool in_body = length(rel) < radius;
	// The fuse cap: a square up and to the right of the body, as on the logo's bomb.
	float cap = max(1.0, floor(radius * 0.28));
	vec2 cap_at = floor(vec2(0.62, -0.62) * radius);
	vec2 from_cap = abs(rel - cap_at);
	bool in_cap = radius > 2.0 && max(from_cap.x, from_cap.y) < cap;
	// A plus-shaped spark at the tip of the fuse, flickering between yellow and orange.
	vec2 spark_at = cap_at + vec2(cap + 1.0, -cap - 1.0);
	vec2 from_spark = abs(rel - spark_at);
	float arm = max(1.0, floor(radius * 0.08));
	bool in_spark = radius > 6.0 && min(from_spark.x, from_spark.y) < 1.0 && max(from_spark.x, from_spark.y) <= arm;

	vec4 color = ink;
	if (in_body || in_cap) {
		color = vec4(0.0);
	} else if (in_spark) {
		color = mod(floor(TIME * 12.0), 2.0) == 0.0 ? yellow : orange;
	} else if (radius > 0.0 && length(rel) < radius + 1.0) {
		color = panel_light;
	}
	COLOR = color;
}
