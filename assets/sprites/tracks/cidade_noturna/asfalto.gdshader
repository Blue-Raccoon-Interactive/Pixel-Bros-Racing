shader_type canvas_item;

// O desenho original combina pista, zebras e faixa central na mesma textura.
// A faixa é estreita, enquanto o branco das zebras forma blocos largos.
void fragment() {
	vec4 texel = COLOR;
	vec2 dx = vec2(TEXTURE_PIXEL_SIZE.x * 3.0, 0.0);
	vec2 dy = vec2(0.0, TEXTURE_PIXEL_SIZE.y * 3.0);
	vec4 left = texture(TEXTURE, UV - dx);
	vec4 right = texture(TEXTURE, UV + dx);
	vec4 up = texture(TEXTURE, UV - dy);
	vec4 down = texture(TEXTURE, UV + dy);
	float edge = min(min(left.a, right.a), min(up.a, down.a));
	vec3 asphalt = vec3(0.205, 0.248, 0.372) + clamp((texel.g - 0.436) * 1.25, -0.08, 0.04);
	if (texel.r > 0.65) {
		float width = min(min(left.r, right.r), min(up.r, down.r));
		if (texel.g < 0.42) {
			asphalt = vec3(0.88, 0.19, 0.34);
		} else if (width > 0.85) {
			asphalt = vec3(0.73, 0.80, 0.91);
		} else {
			asphalt = vec3(0.235, 0.285, 0.41);
		}
	} else if (edge < 0.5) {
		asphalt = vec3(0.47, 0.67, 0.82);
	}
	COLOR = vec4(asphalt, texel.a);
}
