class_name Weather
extends Node3D
## Neige qui tombe (Pic Sentinelle) et bruine (Quais de Manhattan), reprises de BattleOfDuty
## (WorldRenderer::drawSnowfall, drawDrizzle) : un volume de flocons ou de gouttes autour de la camera.
## Chaque grain a une place fixe dans un pave qui se repete ; le shader le fait tomber et le replie
## autour de la camera : rien a simuler, et la densite ne depend pas de la vitesse du joueur.
## Sous un toit il ne tombe rien : une image des dessus (un rayon par maille, relevee en quelques
## images au debut de la partie) dit a quelle hauteur s'arrete la chute.

const SNOW_REACH := 15.0          # m : au-dela, les flocons ne sont plus dessines
const RAIN_REACH := 13.0
const SNOW_PER_M3 := 6.0 / 27.0   # BattleOfDuty : 6 flocons par maille de 3 m (qualite haute)
const RAIN_PER_M3 := 10.0 / 64.0  # 10 gouttes par maille de 4 m
const QUALITY_SHARE: Array[float] = [0.4, 0.7, 1.0, 1.0]
const ROOF_RAYS_PER_FRAME := 16000
const NO_ROOF := -10000.0

const SHADER_HEAD := """
uniform vec3 box = vec3(30.0, 18.0, 30.0);
uniform vec3 wind = vec3(0.7, 0.0, 0.25);
uniform vec2 fall = vec2(0.8, 1.4);
uniform float sway = 0.25;
uniform float reach = 15.0;
uniform float nearest = 0.5;
uniform vec2 fade_range = vec2(5.0, 1.5);   // fondu au loin, fondu au plus pres (m)
uniform float streak = 0.0;                 // 0 : flocon rond ; sinon longueur du trait (m)
uniform float size_min = 0.018;
uniform float size_far = 0.0016;            // taille au moins egale a distance x ceci
uniform float strength = 1.0;
uniform vec3 tint : source_color = vec3(1.0);
uniform sampler2D roofs : filter_nearest, repeat_disable;
uniform vec4 roof_rect = vec4(0.0, 0.0, 1.0, 1.0);   // x0, z0, 1/largeur, 1/profondeur
varying float fade;

void vertex() {
	vec4 rnd = COLOR;
	float speed = mix(fall.x, fall.y, rnd.x);
	vec3 p = VERTEX * box;
	p.y -= speed * TIME;
	p.xz += wind.xz * TIME;
	float turn = rnd.y * TAU + TIME * 1.7;
	p.x += sway * sin(turn);
	p.z += sway * cos(turn * 0.8);
	vec3 cam = CAMERA_POSITION_WORLD;
	p = cam + mod(p - cam + box * 0.5, box) - box * 0.5;
	vec3 d = p - cam;
	float dist = length(d);
	fade = clamp((reach - dist) / fade_range.x, 0.0, 1.0) * clamp((dist - nearest) / fade_range.y, 0.0, 1.0) * strength;
	float top = textureLod(roofs, (p.xz - roof_rect.xy) * roof_rect.zw, 0.0).r;
	if (p.y < top) {
		fade = 0.0;
	}
	vec3 to_cam = normalize(cam - p);
	if (fade <= 0.0) {
		p = cam - vec3(0.0, 5000.0, 0.0);      // quad replie sur un point, hors de vue
	} else if (streak > 0.0) {
		vec3 dir = normalize(vec3(wind.x, -speed, wind.z));
		vec3 side = normalize(cross(dir, to_cam));
		float width = max(size_min, dist * size_far);
		p += side * UV.x * width * 0.5 - dir * (UV.y * 0.5 + 0.5) * streak;
	} else {
		float radius = max(size_min * mix(0.6, 1.4, rnd.z), dist * size_far);
		p += (INV_VIEW_MATRIX[0].xyz * UV.x + INV_VIEW_MATRIX[1].xyz * UV.y) * radius;
	}
	VERTEX = p;
	NORMAL = to_cam;
}
"""

## Flocons : blancs, doux, eclaires par rien (ils se voient de jour comme dans l'ombre).
const SNOW_SHADER := "shader_type spatial;\nrender_mode unshaded, blend_mix, depth_draw_never, cull_disabled, world_vertex_coords, shadows_disabled;\n" + SHADER_HEAD + """
void fragment() {
	ALBEDO = tint;
	ALPHA = fade * smoothstep(1.0, 0.3, length(UV));
}
"""

## Gouttes : traits fins, presque invisibles dans le noir ; c'est la lumiere des lampes qui les montre.
const RAIN_SHADER := "shader_type spatial;\nrender_mode blend_add, depth_draw_never, cull_disabled, world_vertex_coords, shadows_disabled, specular_disabled, ambient_light_disabled;\n" + SHADER_HEAD + """
uniform float base_glow = 0.02;
uniform float light_gain = 0.25;

void fragment() {
	ALBEDO = tint;
	EMISSION = tint * base_glow;
	ALPHA = fade * (1.0 - abs(UV.x));
}

void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * light_gain;
}
"""

var world: World
var _materials: Array[ShaderMaterial] = []
var _roof_image: Image
var _roof_texture: ImageTexture
var _roof_row := 0
var _roof_cell := 1.0
var _roof_origin := Vector2.ZERO


func setup(p_world: World, map_root: Node3D) -> void:
	world = p_world
	var snow := float(map_root.get_meta("snowfall", 0.0))
	var rain := float(map_root.get_meta("drizzle", 0.0))
	if (snow <= 0.0 and rain <= 0.0) or DisplayServer.get_name() == "headless":
		set_process(false)
		return
	var share: float = QUALITY_SHARE[clampi(int(Game.options["quality"]), 0, 3)]
	_start_roofs()
	if snow > 0.0:
		var box := Vector3(2.0 * SNOW_REACH, 1.2 * SNOW_REACH, 2.0 * SNOW_REACH)
		_add_layer(SNOW_SHADER, int(box.x * box.y * box.z * SNOW_PER_M3 * share), {
			"box": box, "wind": Vector3(0.7, 0.0, 0.25), "fall": Vector2(0.8, 1.4), "sway": 0.25, "reach": SNOW_REACH, "nearest": 0.5,
			"fade_range": Vector2(5.0, 1.5), "streak": 0.0, "size_min": 0.018, "size_far": 0.0016, "strength": 0.84 * snow,
			"tint": Color(1.0, 1.0, 1.0)})
	if rain > 0.0:
		var box := Vector3.ONE * (2.0 * RAIN_REACH)
		_add_layer(RAIN_SHADER, int(box.x * box.y * box.z * RAIN_PER_M3 * share), {
			"box": box, "wind": Vector3(0.9, 0.0, 0.35), "fall": Vector2(5.5 * 0.85, 5.5 * 1.15), "sway": 0.0, "reach": RAIN_REACH, "nearest": 0.7,
			"fade_range": Vector2(4.0, 0.6), "streak": 0.16, "size_min": 0.003, "size_far": 0.0011, "strength": rain,
			"tint": Color(0.62, 0.66, 0.72)})


## Un maillage de `count` quads : la position du sommet est la place du grain dans le pave (0..1), UV
## le coin du quad (-1..1), la couleur quatre tirages (vitesse, phase, taille).
func _add_layer(code: String, count: int, params: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20241
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	const CORNERS: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for n in count:
		var seed_pos := Vector3(rng.randf(), rng.randf(), rng.randf())
		var draw := Color(rng.randf(), rng.randf(), rng.randf(), rng.randf())
		for corner in CORNERS:
			verts.append(seed_pos)
			uvs.append(corner)
			colors.append(draw)
		var i := n * 4
		indices.append_array(PackedInt32Array([i, i + 1, i + 2, i, i + 2, i + 3]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3.ONE * -20000.0, Vector3.ONE * 40000.0)      # le shader place les grains : jamais ecarte
	var shader := Shader.new()
	shader.code = code
	var material := ShaderMaterial.new()
	material.shader = shader
	for key: String in params:
		material.set_shader_parameter(key, params[key])
	material.set_shader_parameter("roofs", _roof_texture)
	material.set_shader_parameter("roof_rect", Vector4(_roof_origin.x, _roof_origin.y,
		1.0 / (_roof_image.get_width() * _roof_cell), 1.0 / (_roof_image.get_height() * _roof_cell)))
	material.render_priority = 2
	_materials.append(material)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(node)


## L'image des dessus couvre la carte, a 0,5 m par maille si elle tient en 512 points de cote (1 m ou plus sinon).
func _start_roofs() -> void:
	var b0 := world.map.bounds_min
	var b1 := world.map.bounds_max
	var span := maxf(b1.x - b0.x, b1.z - b0.z)
	_roof_cell = maxf(0.5, ceilf(span / 512.0 * 2.0) * 0.5)
	_roof_origin = Vector2(b0.x, b0.z)
	var w := maxi(1, ceili((b1.x - b0.x) / _roof_cell))
	var h := maxi(1, ceili((b1.z - b0.z) / _roof_cell))
	_roof_image = Image.create(w, h, false, Image.FORMAT_RF)
	_roof_image.fill(Color(NO_ROOF, 0.0, 0.0))
	_roof_texture = ImageTexture.create_from_image(_roof_image)
	_roof_row = 0


func _process(_dt: float) -> void:
	if _roof_image == null or _roof_row >= _roof_image.get_height():
		set_process(false)
		return
	var w := _roof_image.get_width()
	var rows := maxi(1, ROOF_RAYS_PER_FRAME / w)
	var top := world.map.bounds_max.y + 200.0
	for _n in rows:
		if _roof_row >= _roof_image.get_height():
			break
		var z := _roof_origin.y + (_roof_row + 0.5) * _roof_cell
		for i in w:
			var x := _roof_origin.x + (i + 0.5) * _roof_cell
			var hit := world.ray(Vector3(x, top, z), Vector3(x, -50.0, z), Defs.L_SOLID)
			if not hit.is_empty():
				_roof_image.set_pixel(i, _roof_row, Color(float(hit["position"].y) - 0.05, 0.0, 0.0))
		_roof_row += 1
	_roof_texture.update(_roof_image)
