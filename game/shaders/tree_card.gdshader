shader_type spatial;
// Silhouette lointaine d'un arbre : le portrait du modele (tools/tree_cards.py) sur trois plans croises.
// L'eclairage est celui d'un fut rond : la normale part de l'axe du tronc vers le bord du plan et penche
// vers le haut, la meme des deux cotes, pour que l'arbre ne noircisse pas vu de dos.
render_mode cull_disabled, depth_draw_opaque;

uniform sampler2D card : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);

varying vec3 round_normal;
varying float shade;

void vertex() {
	vec3 side = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 0.0)).xyz;
	float reach = length(side);
	vec3 out_dir = reach > 0.0001 ? side / reach : vec3(0.0);
	round_normal = normalize(out_dir * 0.9 + vec3(0.0, 0.75, 0.0));
	// Un arbre n'a pas la teinte du voisin.
	vec2 origin = MODEL_MATRIX[3].xz;
	shade = 0.86 + 0.28 * fract(sin(dot(origin, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec4 texel = texture(card, UV);
	ALBEDO = texel.rgb * tint * shade;
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.32;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(card, 0));
	NORMAL = normalize((VIEW_MATRIX * vec4(round_normal, 0.0)).xyz);
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}
