shader_type spatial;
// Sol d'une carte : jusqu'a neuf revetements (herbe, gravier, asphalte...) meles selon deux images de
// poids ecrites par tools/build_map.py, projetes a plat dans le repere du monde ; la roche prend les
// versants raides quand la carte en a.

uniform sampler2D control0 : filter_linear, repeat_disable, hint_default_transparent;
uniform sampler2D control1 : filter_linear, repeat_disable, hint_default_transparent;
uniform sampler2D albedo_tex[9] : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex[9] : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec4 tint[9] : source_color;
uniform float scale[9];
uniform int layer_count = 1;
uniform vec4 area = vec4(0.0, 0.0, 0.0, 0.0);       // coin des images de poids (x, z), 1 / taille
uniform int rock_layer = -1;                          // revetement des versants raides (-1 : aucun)
uniform float rock_from = 0.55;
uniform float rock_to = 0.8;
uniform float roughness_value = 0.95;
uniform float wetness = 0.0;

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	TANGENT = normalize(vec3(1.0, 0.0, 0.0) - NORMAL * NORMAL.x);
	BINORMAL = normalize(cross(TANGENT, NORMAL));
}

void fragment() {
	float w[9];
	w[0] = 0.0;
	w[1] = 0.0; w[2] = 0.0; w[3] = 0.0; w[4] = 0.0; w[5] = 0.0; w[6] = 0.0; w[7] = 0.0; w[8] = 0.0;
	if (area.z > 0.0) {
		vec2 cuv = (wpos.xz - area.xy) * area.zw;
		vec4 c0 = texture(control0, cuv);
		vec4 c1 = texture(control1, cuv);
		w[1] = c0.r; w[2] = c0.g; w[3] = c0.b; w[4] = c0.a;
		w[5] = c1.r; w[6] = c1.g; w[7] = c1.b; w[8] = c1.a;
	}
	float others = w[1] + w[2] + w[3] + w[4] + w[5] + w[6] + w[7] + w[8];
	w[0] = max(0.0, 1.0 - others);
	float steep = 0.0;
	if (rock_layer >= 0) {
		steep = smoothstep(rock_from, rock_to, 1.0 - wnormal.y);
	}
	vec2 uv = wpos.xz;
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec3 color = vec3(0.0);
	vec3 bump = vec3(0.0);
	float total = 0.0;
	for (int i = 0; i < layer_count; i++) {
		float weight = w[i] * (1.0 - steep);
		if (weight > 0.004) {
			float sc = scale[i];
			color += weight * textureGrad(albedo_tex[i], uv * sc, dx * sc, dy * sc).rgb * tint[i].rgb;
			bump += weight * textureGrad(normal_tex[i], uv * sc, dx * sc, dy * sc).rgb;
			total += weight;
		}
	}
	if (steep > 0.004) {
		// Versant : la roche est projetee de cote, sur le plan le plus en face.
		float sc = scale[rock_layer];
		vec2 side = abs(wnormal.x) > abs(wnormal.z) ? wpos.zy : wpos.xy;
		color += steep * texture(albedo_tex[rock_layer], side * sc).rgb * tint[rock_layer].rgb;
		bump += steep * vec3(0.5, 0.5, 1.0);
		total += steep;
	}
	total = max(total, 0.001);
	ALBEDO = color / total * COLOR.rgb * (1.0 - 0.25 * wetness);
	NORMAL_MAP = bump / total;
	ROUGHNESS = mix(roughness_value, 0.25, wetness);
	SPECULAR = mix(0.3, 0.6, wetness);
}
