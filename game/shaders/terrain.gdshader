shader_type spatial;
// Sol d'une carte : jusqu'a neuf revetements (herbe, gravier, asphalte...) meles selon deux images de
// poids ecrites par tools/build_map.py, projetes a plat dans le repere du monde a leur taille reelle ;
// la roche prend les versants raides quand la carte en a.
//
// Ce qui evite l'effet de papier peint : au loin chaque revetement est relu a une echelle cinq fois plus
// grande, une photographie "vue d'avion" de plusieurs dizaines de metres fait varier la teinte de l'herbe,
// de la terre et de la neige (plaques rases, zones plus vertes), de grandes taches jaunissent l'herbe, et la
// limite entre deux revetements suit un bruit au lieu d'un degrade. Sous la pluie, des flaques se forment
// dans les creux.

uniform sampler2D control0 : filter_linear, repeat_disable, hint_default_transparent;
uniform sampler2D control1 : filter_linear, repeat_disable, hint_default_transparent;
uniform sampler2D albedo_tex[9] : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex[9] : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D macro_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic, hint_default_white;
uniform float macro_scale = 0.011;
uniform vec3 macro_mean = vec3(1.0);                 // moyenne lineaire de la vue d'avion
uniform float macro_mix[9];                         // part de la vue d'avion dans la teinte du revetement
uniform vec4 tint[9] : source_color;
uniform float scale[9];
uniform float rough[9];
uniform float dry[9];                               // part de la teinte "seche" dans les grandes taches (herbe)
uniform int layer_count = 1;
uniform vec4 area = vec4(0.0, 0.0, 0.0, 0.0);       // coin des images de poids (x, z), 1 / taille
uniform int rock_layer = -1;                          // revetement des versants raides (-1 : aucun)
uniform float rock_from = 0.55;
uniform float rock_to = 0.8;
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
	float big = texture(noise_tex, wpos.xz * 0.021).r;
	float mid = texture(noise_tex, wpos.xz * 0.13 + 0.37).g;
	float fine = texture(noise_tex, wpos.xz * 0.9).b;
	float w[9];
	w[0] = 0.0;
	w[1] = 0.0; w[2] = 0.0; w[3] = 0.0; w[4] = 0.0; w[5] = 0.0; w[6] = 0.0; w[7] = 0.0; w[8] = 0.0;
	if (area.z > 0.0) {
		vec2 cuv = (wpos.xz - area.xy) * area.zw;
		vec4 c0 = texture(control0, cuv);
		vec4 c1 = texture(control1, cuv);
		// La limite suit le grain : un poids moyen bascule d'un cote ou de l'autre selon le bruit.
		float edge = (mid - 0.5) * 0.45 + (fine - 0.5) * 0.25;
		c0 = smoothstep(vec4(0.32), vec4(0.68), c0 + edge * smoothstep(0.1, 0.3, c0) * smoothstep(0.9, 0.7, c0));
		c1 = smoothstep(vec4(0.32), vec4(0.68), c1 + edge * smoothstep(0.1, 0.3, c1) * smoothstep(0.9, 0.7, c1));
		w[1] = c0.r; w[2] = c0.g; w[3] = c0.b; w[4] = c0.a;
		w[5] = c1.r; w[6] = c1.g; w[7] = c1.b; w[8] = c1.a;
	}
	float others = w[1] + w[2] + w[3] + w[4] + w[5] + w[6] + w[7] + w[8];
	w[0] = max(0.0, 1.0 - others);
	float steep = 0.0;
	if (rock_layer >= 0) {
		steep = smoothstep(rock_from, rock_to, 1.0 - wnormal.y + (mid - 0.5) * 0.06);
	}
	vec2 uv = wpos.xz;
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	float dist = length(VERTEX);
	float far = smoothstep(14.0, 70.0, dist);
	vec3 color = vec3(0.0);
	vec2 bump = vec2(0.0);
	float roughness = 0.0;
	float dryness = 0.0;
	float aerial = 0.0;
	float total = 0.0;
	for (int i = 0; i < layer_count; i++) {
		float weight = w[i] * (1.0 - steep);
		if (weight > 0.004) {
			float sc = scale[i];
			vec3 near_c = textureGrad(albedo_tex[i], uv * sc, dx * sc, dy * sc).rgb;
			vec2 near_n = textureGrad(normal_tex[i], uv * sc, dx * sc, dy * sc).rg;
			if (far > 0.01) {
				float fs = sc * 0.19;
				vec2 fuv = uv.yx * fs + 0.31;
				near_c = mix(near_c, textureGrad(albedo_tex[i], fuv, dx.yx * fs, dy.yx * fs).rgb, far * 0.85);
				near_n = mix(near_n, vec2(0.5), far * 0.6);
			}
			color += weight * near_c * tint[i].rgb;
			bump += weight * near_n;
			roughness += weight * rough[i];
			dryness += weight * dry[i];
			aerial += weight * macro_mix[i];
			total += weight;
		}
	}
	if (steep > 0.004) {
		// Versant : la roche est projetee de cote, sur le plan le plus en face.
		float sc = scale[rock_layer];
		vec2 side = abs(wnormal.x) > abs(wnormal.z) ? wpos.zy : wpos.xy;
		color += steep * texture(albedo_tex[rock_layer], side * sc).rgb * tint[rock_layer].rgb;
		bump += steep * texture(normal_tex[rock_layer], side * sc).rg;
		roughness += steep * rough[rock_layer];
		total += steep;
	}
	total = max(total, 0.001);
	color /= total;
	bump /= total;
	roughness /= total;
	dryness /= total;
	aerial /= total;
	// Vue d'avion : sa couleur, rapportee a sa moyenne, module la teinte (deux echelles pour ne pas se repeter).
	if (aerial > 0.01) {
		vec3 m = texture(macro_tex, wpos.xz * macro_scale).rgb * 0.6 + texture(macro_tex, wpos.zx * macro_scale * 0.23 + 0.41).rgb * 0.4;
		color *= mix(vec3(1.0), clamp(m / max(macro_mean, vec3(0.01)), 0.35, 2.4), aerial);
	}
	// Grandes taches : plus clair, plus sombre ; l'herbe jaunit par endroits.
	color *= 1.0 + (big - 0.5) * 0.3 + (mid - 0.5) * 0.2;
	float parched = dryness * smoothstep(0.42, 0.8, big * 0.7 + mid * 0.4);
	color = mix(color, color * vec3(1.45, 1.12, 0.7), parched);
	// Pluie : le sol fonce, et l'eau tient dans les creux du terrain plat.
	float puddle = 0.0;
	if (wetness > 0.0) {
		puddle = wetness * smoothstep(0.52, 0.64, big * 0.45 + mid * 0.65) * smoothstep(0.96, 0.995, wnormal.y);
		color *= 1.0 - 0.3 * wetness;
		color = mix(color, color * 0.55, puddle);
		roughness = mix(mix(roughness, roughness * 0.55, wetness), 0.03, puddle);
		bump = mix(bump, vec2(0.5), puddle);
	}
	ALBEDO = color * COLOR.rgb;
	NORMAL_MAP = vec3(bump, 1.0);
	ROUGHNESS = roughness;
	SPECULAR = mix(0.35, 0.7, max(wetness * 0.5, puddle));
}
