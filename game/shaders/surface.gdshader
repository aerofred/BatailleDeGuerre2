shader_type spatial;
// Surface d'un volume du decor (mur, toit, bloc, poteau). La matiere photographique est projetee dans le
// repere du monde a sa taille reelle, puis vieillie : grandes variations de teinte (la repetition ne se
// voit plus), salissure au pied des murs, coulures sous les rives, aretes adoucies et usees, neige sur ce
// qui regarde le ciel, luisance sous la pluie.
//
// Chaque volume est une instance d'un MultiMesh ; tools/build_map.py lui donne, dans sa donnee libre,
// la hauteur du sol a son pied (x), celle du haut de l'ouvrage auquel il appartient (y), un hasard (z),
// et 1 en w (0 : volume isole, ni pied ni rive connus). Sa couleur teinte la matiere.

uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D arm_tex : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D snow_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform float tiling = 0.5;              // repetitions par metre
uniform float relief = 1.0;              // force de la carte de relief
uniform float metal = 1.0;               // part du canal metal de la matiere
uniform float rough_add = 0.0;
uniform float macro = 0.3;               // variations de teinte a grande echelle
uniform float grime = 0.5;               // salissure du pied
uniform float streaks = 0.4;             // coulures sous la rive
uniform float edge_wear = 0.0;           // usure des aretes (volumes isoles)
uniform float bevel = 0.0;               // arrondi apparent des aretes, en metres
uniform vec3 grime_color : source_color = vec3(0.15, 0.125, 0.1);
uniform float moss = 0.0;                // verdissement du pied et des faces au nord
uniform float snow = 0.0;                // neige sur ce qui regarde le ciel
uniform float wet = 0.0;                 // pluie
uniform float neutral = 0.0;             // 1 : la matiere perd sa couleur et prend celle de la teinte (bois peint)
uniform bool top_turn = false;           // dessus tourne d'un quart de tour (rangs de tuiles, ondes de tole)
uniform bool is_box = true;

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 lpos;
varying vec3 lsize;
varying vec4 custom;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	lpos = VERTEX;
	lsize = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	custom = INSTANCE_CUSTOM;
}

vec2 bump(sampler2D tex, vec2 uv, vec2 dx, vec2 dy) {
	return textureGrad(tex, uv, dx, dy).rg * 2.0 - 1.0;
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 bw = pow(abs(n), vec3(8.0));
	bw /= bw.x + bw.y + bw.z;
	// Trois projections ; l'image garde son haut en haut sur les murs.
	vec2 ux = vec2(wpos.z, -wpos.y) * tiling;
	vec2 uy = (top_turn ? vec2(wpos.z, wpos.x) : vec2(wpos.x, wpos.z)) * tiling;
	vec2 uz = vec2(wpos.x, -wpos.y) * tiling;
	vec2 uxdx = dFdx(ux), uxdy = dFdy(ux), uydx = dFdx(uy), uydy = dFdy(uy), uzdx = dFdx(uz), uzdy = dFdy(uz);
	vec3 color = vec3(0.0);
	vec3 arm = vec3(0.0);
	vec3 push = vec3(0.0);                 // ecart de la normale, dans le repere du monde
	if (bw.x > 0.01) {
		color += bw.x * textureGrad(albedo_tex, ux, uxdx, uxdy).rgb;
		arm += bw.x * textureGrad(arm_tex, ux, uxdx, uxdy).rgb;
		vec2 b = bump(normal_tex, ux, uxdx, uxdy);
		push += bw.x * vec3(0.0, b.y, b.x);
	}
	if (bw.y > 0.01) {
		color += bw.y * textureGrad(albedo_tex, uy, uydx, uydy).rgb;
		arm += bw.y * textureGrad(arm_tex, uy, uydx, uydy).rgb;
		vec2 b = bump(normal_tex, uy, uydx, uydy);
		push += bw.y * (top_turn ? vec3(-b.y, 0.0, b.x) : vec3(b.x, 0.0, -b.y));
	}
	if (bw.z > 0.01) {
		color += bw.z * textureGrad(albedo_tex, uz, uzdx, uzdy).rgb;
		arm += bw.z * textureGrad(arm_tex, uz, uzdx, uzdy).rgb;
		vec2 b = bump(normal_tex, uz, uzdx, uzdy);
		push += bw.z * vec3(b.x, b.y, 0.0);
	}
	color = mix(color, vec3(dot(color, vec3(0.3, 0.59, 0.11)) * 1.9), neutral);
	color *= tint * COLOR.rgb;
	float rough = clamp(arm.g + rough_add, 0.04, 1.0);
	float occlusion = arm.r;
	float metallic = arm.b * metal;

	// Bruits : grandes taches (30 m), moyennes (5 m), grain (0,8 m), le long de la face dominante.
	vec2 flat_uv = abs(n.y) > 0.6 ? wpos.xz : (abs(n.x) > abs(n.z) ? wpos.zy : wpos.xy);
	float skew = dot(wpos, vec3(0.013, 0.021, 0.017));
	float big = texture(noise_tex, flat_uv * 0.033 + skew).r;
	float mid = texture(noise_tex, flat_uv * 0.19 - skew).g;
	float fine = texture(noise_tex, flat_uv * 1.27).b;
	float shade = 1.0 + macro * ((big - 0.5) * 0.9 + (mid - 0.5) * 0.55);
	color *= shade;
	color = mix(color, vec3(dot(color, vec3(0.3, 0.59, 0.11))), macro * 0.35 * (mid - 0.35));

	float wall = 1.0 - smoothstep(0.35, 0.7, abs(n.y));        // 1 sur une face verticale
	float known = custom.w;
	float above = wpos.y - custom.x;                            // hauteur au-dessus du sol
	float below = custom.y - wpos.y;                            // distance sous la rive
	// Pied des murs : eclaboussures, terre, humidite qui remonte.
	float foot = known * wall * (1.0 - smoothstep(0.0, 0.55 + 0.7 * mid, above + (fine - 0.5) * 0.25));
	foot = foot * foot * grime;
	// Coulures : des bandes etroites qui descendent de la rive, plus longues par endroits.
	float lane = texture(noise_tex, vec2(flat_uv.x * 0.083, 0.37 + custom.z)).a;
	float run = texture(noise_tex, vec2(flat_uv.x * 0.61, flat_uv.y * 0.027)).g;
	float drip = known * wall * smoothstep(0.6, 0.95, lane * 0.62 + run * 0.5)
			* (1.0 - smoothstep(0.0, 0.6 + 3.2 * lane * lane, below)) * streaks;
	// Sous la rive, une bande plus sale d'ou partent les coulures.
	drip = max(drip, known * wall * (1.0 - smoothstep(0.0, 0.12 + 0.25 * mid, below)) * streaks * 0.55);
	float dirt = clamp(foot + drip, 0.0, 1.0);
	color = mix(color, color * grime_color * 2.2, dirt * 0.75);
	rough = mix(rough, 0.95, dirt * 0.6);
	// Verdissement : pied des murs et faces tournees au nord (z positif dans Godot = sud du plan d'origine).
	float green = moss * known * wall * smoothstep(0.45, 0.75, mid * 0.6 + big * 0.5)
			* (1.0 - smoothstep(0.0, 1.6, above)) * (0.6 + 0.4 * clamp(-n.z, 0.0, 1.0));
	color = mix(color, vec3(0.16, 0.2, 0.09) * (0.6 + 0.8 * fine), green * 0.8);

	// Aretes d'un volume isole : arrondi apparent, peinture ou matiere partie.
	if (is_box && (bevel > 0.0 || edge_wear > 0.0)) {
		vec3 d = (0.5 - abs(lpos)) * lsize;                     // distance a chaque paire de faces, en metres
		// La face courante est celle ou d est nul : on prend la plus petite des deux autres distances.
		float dmin = min(min(d.x > 0.0005 ? d.x : 1e3, d.y > 0.0005 ? d.y : 1e3), d.z > 0.0005 ? d.z : 1e3);
		if (bevel > 0.0) {
			// La normale bascule vers la face voisine a l'approche de l'arete.
			vec3 side = vec3(0.0);
			if (d.x < bevel && d.x > 0.0005) side.x = sign(lpos.x) * (1.0 - d.x / bevel);
			if (d.y < bevel && d.y > 0.0005) side.y = sign(lpos.y) * (1.0 - d.y / bevel);
			if (d.z < bevel && d.z > 0.0005) side.z = sign(lpos.z) * (1.0 - d.z / bevel);
			push += side * side * sign(side) * 0.9;
		}
		float worn = edge_wear * (1.0 - smoothstep(0.0, 0.05 + 0.09 * fine, dmin)) * smoothstep(0.25, 0.6, mid + fine * 0.5);
		color = mix(color, color * 1.25 + vec3(0.05), worn * 0.7);
		rough = mix(rough, min(rough + 0.15, 1.0), worn);
		metallic *= 1.0 - worn * 0.5;
	}

	vec3 wn = normalize(n + push * relief);

	// Neige : ce qui regarde le ciel en est couvert, elle s'accroche au grain et s'amasse au pied.
	if (snow > 0.0) {
		float up = smoothstep(0.45, 0.8, wn.y + (mid - 0.5) * 0.3);
		float drift = known * wall * (1.0 - smoothstep(0.0, 0.18 + 0.35 * big, above)) * 0.9;
		float frost = wall * 0.14 * smoothstep(0.35, 0.9, mid) * smoothstep(0.3, 0.8, big);
		float cover = clamp(max(up, max(drift, frost)) * snow, 0.0, 1.0);
		vec3 white = texture(snow_tex, wpos.xz * 0.5).rgb * vec3(1.55, 1.57, 1.62);
		color = mix(color, white, cover);
		rough = mix(rough, 0.82, cover);
		metallic *= 1.0 - cover;
		wn = normalize(mix(wn, n, cover * 0.7));
		occlusion = mix(occlusion, 1.0, cover);
	}
	// Pluie : tout s'assombrit et luit, surtout ce qui regarde le ciel.
	if (wet > 0.0) {
		float soaked = wet * (0.55 + 0.45 * clamp(wn.y, 0.0, 1.0));
		color *= 1.0 - 0.3 * soaked;
		rough = mix(rough, rough * 0.35, soaked);
	}

	ALBEDO = color;
	ROUGHNESS = rough;
	METALLIC = metallic;
	AO = occlusion;
	AO_LIGHT_AFFECT = 0.35;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
