shader_type spatial;
// Arbre vu de pres : les textures du modele, un feuillage reteinte (les portraits lointains recoivent la meme
// teinte dans tools/tree_cards.py) et, en hiver, de la neige sur ce qui regarde le ciel.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap;
uniform vec3 tint = vec3(1.0);          // lineaire, applique au feuillage seulement
uniform float snow = 0.0;

varying vec3 world_normal;
varying vec3 world_pos;

void vertex() {
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 color = texture(albedo_tex, UV).rgb;
	float leaf = 1.0 - smoothstep(0.02, 0.09, color.r - color.g);       // l'ecorce est plus rouge que verte
	color *= mix(vec3(1.0), tint, leaf);
	vec3 orm = texture(orm_tex, UV).rgb;
	float patchy = 0.75 + 0.25 * sin(world_pos.x * 3.1 + world_pos.z * 2.3) * sin(world_pos.y * 4.7 + world_pos.x * 1.9);
	float cover = snow * smoothstep(0.1, 0.6, world_normal.y) * patchy;
	ALBEDO = mix(color, vec3(0.86, 0.89, 0.95), cover);
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 1.0 - cover * 0.7;
	AO = orm.r;
	ROUGHNESS = mix(orm.g, 0.55, cover);
	SPECULAR = 0.25;
}
