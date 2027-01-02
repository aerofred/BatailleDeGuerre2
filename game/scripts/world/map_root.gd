extends Node3D
## Racine d'une carte. La scene (ecrite par tools/build_map.py) porte les collisions des blocs, l'habillage
## et ce que lit la simulation ; ce script ajoute au chargement ce qui vient du fichier de relief
## (<carte>.bin) : collision et maillage du sol, abords, forets, riviere, et les maillages de navigation
## des bots (a pied et en jeep), cuits d'avance par `--bake-nav` ou calcules ici s'ils manquent.

const TERRAIN_CHUNK := 48            # noeuds du relief par troncon de maillage
const TREE_CHUNK := 48.0             # cote d'un bosquet (m) : un MultiMesh chacun
const TREE_NEAR := 55.0              # au-dela, les arbres sont des portraits sur plans croises
const FAR_CHUNK := 240.0
const TREE_MODELS := [
	# modele, hauteur du modele (1 : echelle directe), finesse, portrait lointain, hauteur du portrait,
	# teinte du feuillage (lineaire ; la meme que TEINTES de tools/tree_cards.py, qui l'applique aux portraits)
	["res://assets/models/nature/pine_tree.glb", 5.0, 1.0, "pine", 5.0, Vector3(0.45, 0.6, 0.26)],       # pin
	["res://assets/models/bod/tree_orchard_a.glb", 1.0, 1.0, "orchard_a", 3.605, Vector3.ONE],           # fruitiers
	["res://assets/models/bod/tree_orchard_b.glb", 1.0, 1.0, "orchard_b", 3.702, Vector3.ONE],
	["", 1.0, 1.0, "cedar", 1.0, Vector3.ONE],                                       # foret des collines : portrait seul
	["res://assets/models/nature/cedar_tree.glb", 12.0, 1.0, "cedar", 12.0, Vector3(0.7, 1.0, 0.6)],     # arbre d'un bosquet
	["res://assets/models/nature/pine_tree.glb", 5.0, 0.42, "pine", 5.0, Vector3(0.45, 0.6, 0.26)],      # peuplier : un pin etroit
]
const TREE_CARDS := "res://assets/models/nature/cards/%s.png"

var nav_map: RID
var vehicle_nav_map: RID
var cell := 2.0
var grid_x := 0
var grid_z := 0
var heights := PackedFloat32Array()
var bounds_min := Vector3(-100, 0, -100)
var bounds_max := Vector3(100, 0, 100)

var _regions: Array[RID] = []
var _headless := DisplayServer.get_name() == "headless"
var _info := {}
var _bin := PackedByteArray()


func _ready() -> void:
	bounds_min = get_meta("bounds_min", bounds_min)
	bounds_max = get_meta("bounds_max", bounds_max)
	_info = get_meta("terrain", {})
	if not _info.is_empty():
		_bin = FileAccess.get_file_as_bytes(_info["file"])
		_build_terrain_collision()
	if not _headless and not _info.is_empty():
		var material := _terrain_material(false)
		_build_terrain_mesh(material)
		_build_outskirts(_terrain_material(true))
		_build_trees()
		_build_river()
	if not get_meta("skip_nav", false):
		_build_navigation()
	_bin = PackedByteArray()


func _exit_tree() -> void:
	for region in _regions:
		NavigationServer3D.free_rid(region)
	_regions.clear()
	if vehicle_nav_map.is_valid():
		NavigationServer3D.free_rid(vehicle_nav_map)


# ---------------------------------------------------------------------------
# Relief
# ---------------------------------------------------------------------------

func _build_terrain_collision() -> void:
	cell = _info["cell"]
	grid_x = _info["nx"]
	grid_z = _info["nz"]
	heights = _bin.slice(0, grid_x * grid_z * 4).to_float32_array()
	var shape := HeightMapShape3D.new()
	shape.map_width = grid_x
	shape.map_depth = grid_z
	shape.map_data = heights
	var node := get_node("Terrain/Shape") as CollisionShape3D
	node.shape = shape
	# La carte de hauteurs a une maille d'un metre : on l'etire a celle du relief.
	node.position = Vector3((bounds_min.x + bounds_max.x) * 0.5, 0.0, (bounds_min.z + bounds_max.z) * 0.5)
	node.scale = Vector3(cell, 1.0, cell)


## Hauteur du relief (interpolee entre ses noeuds).
func height_at(x: float, z: float) -> float:
	if heights.is_empty():
		return 0.0
	var fx := clampf((x - bounds_min.x) / cell, 0.0, grid_x - 1.001)
	var fz := clampf((z - bounds_min.z) / cell, 0.0, grid_z - 1.001)
	var ix := int(fx)
	var iz := int(fz)
	var a := lerpf(heights[ix + iz * grid_x], heights[ix + 1 + iz * grid_x], fx - ix)
	var b := lerpf(heights[ix + (iz + 1) * grid_x], heights[ix + 1 + (iz + 1) * grid_x], fx - ix)
	return lerpf(a, b, fz - iz)


func _terrain_material(outer: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/terrain.gdshader")
	var layers: Array = [_info["outer"]] if outer else (_info["layers"] as Array).duplicate()
	var rock = _info.get("rock")
	var rock_index := -1
	if rock != null:
		for i in layers.size():
			if layers[i]["type"] == rock["type"]:
				rock_index = i
		if rock_index < 0 and layers.size() < 9:
			rock_index = layers.size()
			layers.append(rock)
	var albedo := []
	var normal := []
	var tints := PackedColorArray()
	var scales := PackedFloat32Array()
	var roughs := PackedFloat32Array()
	var dries := PackedFloat32Array()
	var macros := PackedFloat32Array()
	for layer: Dictionary in layers:
		albedo.append(layer["albedo"])
		normal.append(layer["normal"])
		tints.append(layer["tint"])
		scales.append(layer["scale"])
		roughs.append(layer.get("rough", 0.95))
		dries.append(layer.get("dry", 0.0))
		macros.append(layer.get("macro", 0.0))
	while albedo.size() < 9:
		albedo.append(albedo[0])
		normal.append(normal[0])
		tints.append(Color.WHITE)
		scales.append(0.2)
		roughs.append(0.95)
		dries.append(0.0)
		macros.append(0.0)
	mat.set_shader_parameter("albedo_tex", albedo)
	mat.set_shader_parameter("normal_tex", normal)
	mat.set_shader_parameter("noise_tex", preload("res://assets/fx/noise.png"))
	mat.set_shader_parameter("tint", tints)
	mat.set_shader_parameter("scale", scales)
	mat.set_shader_parameter("rough", roughs)
	mat.set_shader_parameter("dry", dries)
	mat.set_shader_parameter("macro_mix", macros)
	if _info.has("macro"):
		mat.set_shader_parameter("macro_tex", _info["macro"])
		mat.set_shader_parameter("macro_scale", _info["macro_scale"])
		var mean: Color = _info["macro_mean"]
		mat.set_shader_parameter("macro_mean", Vector3(mean.r, mean.g, mean.b))
	mat.set_shader_parameter("layer_count", layers.size())
	mat.set_shader_parameter("rock_layer", rock_index)
	var rock_slope := float(_info.get("rock_slope", 0.0))
	if rock_slope > 0.0:
		# Roche des que la pente depasse `rock_slope` (hauteur sur distance), comme dans la carte d'origine.
		var limit := 1.0 - 1.0 / sqrt(1.0 + rock_slope * rock_slope)
		mat.set_shader_parameter("rock_from", limit - 0.05)
		mat.set_shader_parameter("rock_to", limit + 0.06)
	mat.set_shader_parameter("wetness", float(_info.get("wet", 0.0)))
	if not outer:
		var control: Array = _info["control"]
		mat.set_shader_parameter("control0", control[0])
		if control.size() > 1:
			mat.set_shader_parameter("control1", control[1])
		mat.set_shader_parameter("area", Vector4(bounds_min.x, bounds_min.z, 1.0 / (bounds_max.x - bounds_min.x), 1.0 / (bounds_max.z - bounds_min.z)))
	return mat


func _grid_mesh(x0: int, z0: int, x1: int, z1: int) -> ArrayMesh:
	var w := x1 - x0 + 1
	var d := z1 - z0 + 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	verts.resize(w * d)
	normals.resize(w * d)
	var k := 0
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var i := x + z * grid_x
			verts[k] = Vector3(bounds_min.x + x * cell, heights[i], bounds_min.z + z * cell)
			var hl := heights[maxi(x - 1, 0) + z * grid_x]
			var hr := heights[mini(x + 1, grid_x - 1) + z * grid_x]
			var hu := heights[x + maxi(z - 1, 0) * grid_x]
			var hd := heights[x + mini(z + 1, grid_z - 1) * grid_x]
			normals[k] = Vector3(hl - hr, 2.0 * cell, hu - hd).normalized()
			k += 1
	var indices := PackedInt32Array()
	indices.resize((w - 1) * (d - 1) * 6)
	k = 0
	for z in d - 1:
		for x in w - 1:
			var i := x + z * w
			indices[k] = i
			indices[k + 1] = i + 1
			indices[k + 2] = i + w
			indices[k + 3] = i + 1
			indices[k + 4] = i + w + 1
			indices[k + 5] = i + w
			k += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Le sol visible : memes hauteurs que la collision, par troncons (seuls ceux en vue sont dessines).
func _build_terrain_mesh(material: Material) -> void:
	var holder := Node3D.new()
	holder.name = "TerrainMesh"
	add_child(holder)
	var z := 0
	while z < grid_z - 1:
		var x := 0
		while x < grid_x - 1:
			var node := MeshInstance3D.new()
			node.mesh = _grid_mesh(x, z, mini(x + TERRAIN_CHUNK, grid_x - 1), mini(z + TERRAIN_CHUNK, grid_z - 1))
			node.material_override = material
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if grid_x > 400 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(node)
			x += TERRAIN_CHUNK
		z += TERRAIN_CHUNK


## Abords : un maillage lache au-dela des limites, raccorde au sol de la carte sur son bord.
func _build_outskirts(material: Material) -> void:
	var ox: int = _info["ox"]
	var oz: int = _info["oz"]
	var ocell: float = _info["outer_cell"]
	var margin: float = _info["margin"]
	var data := _bin.slice(grid_x * grid_z * 4, grid_x * grid_z * 4 + ox * oz * 4).to_float32_array()
	var origin := Vector3(bounds_min.x - margin, 0.0, bounds_min.z - margin)
	var verts := PackedVector3Array()
	verts.resize(ox * oz)
	var inside := PackedByteArray()
	inside.resize(ox * oz)
	for z in oz:
		for x in ox:
			var p := Vector3(origin.x + x * ocell, data[x + z * ox], origin.z + z * ocell)
			if p.x > bounds_min.x and p.x < bounds_max.x and p.z > bounds_min.z and p.z < bounds_max.z:
				# Noeud dans la carte : ramene sur la limite la plus proche, a la hauteur du sol de la carte.
				inside[x + z * ox] = 1
				var dx := minf(p.x - bounds_min.x, bounds_max.x - p.x)
				var dz := minf(p.z - bounds_min.z, bounds_max.z - p.z)
				if dx < dz:
					p.x = bounds_min.x if p.x - bounds_min.x < bounds_max.x - p.x else bounds_max.x
				else:
					p.z = bounds_min.z if p.z - bounds_min.z < bounds_max.z - p.z else bounds_max.z
				p.y = height_at(p.x, p.z)
			elif p.x >= bounds_min.x and p.x <= bounds_max.x and p.z >= bounds_min.z and p.z <= bounds_max.z:
				p.y = height_at(p.x, p.z)
			verts[x + z * ox] = p
	var normals := PackedVector3Array()
	normals.resize(ox * oz)
	for z in oz:
		for x in ox:
			var l := verts[maxi(x - 1, 0) + z * ox]
			var r := verts[mini(x + 1, ox - 1) + z * ox]
			var u := verts[x + maxi(z - 1, 0) * ox]
			var d := verts[x + mini(z + 1, oz - 1) * ox]
			var n := (d - u).cross(r - l)
			normals[x + z * ox] = n.normalized() if n.length_squared() > 1e-8 else Vector3.UP
	var indices := PackedInt32Array()
	for z in oz - 1:
		for x in ox - 1:
			var i := x + z * ox
			if inside[i] and inside[i + 1] and inside[i + ox] and inside[i + ox + 1]:
				continue
			indices.append_array(PackedInt32Array([i, i + 1, i + ox, i + 1, i + ox + 1, i + ox]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = "Outskirts"
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	# Au-dela des abords : un plan de la couleur du lointain.
	var far := MeshInstance3D.new()
	far.name = "FarGround"
	var plane := PlaneMesh.new()
	plane.size = Vector2(12000, 12000)
	far.mesh = plane
	var flat := StandardMaterial3D.new()
	var tint: Color = _info["outer"]["tint"]
	flat.albedo_color = Color(0.16, 0.2, 0.12) * tint if not get_meta("winter", false) else Color(0.8, 0.82, 0.86)
	if get_meta("night", false):
		flat.albedo_color = Color(0.02, 0.022, 0.025)
	flat.roughness = 1.0
	far.material_override = flat
	far.position.y = minf(bounds_min.y, 0.0) - 12.0
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(far)


# ---------------------------------------------------------------------------
# Forets
# ---------------------------------------------------------------------------

## Trois plans croises de hauteur 1 et de largeur `aspect`, pied a l'origine : le support d'un portrait d'arbre.
func _card_mesh(aspect: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 3:
		var angle := PI * i / 3.0
		var half := Vector3(cos(angle), 0.0, sin(angle)) * aspect * 0.5
		var corners := [[-half, Vector2(0, 1)], [half, Vector2(1, 1)], [half + Vector3.UP, Vector2(1, 0)], [-half + Vector3.UP, Vector2(0, 0)]]
		for index: int in [0, 2, 1, 0, 3, 2]:
			st.set_uv(corners[index][1])
			st.set_normal(Vector3.UP)
			st.add_vertex(corners[index][0])
	return st.commit()


## Materiau d'un arbre proche : les textures du modele, le feuillage reteinte, la neige en hiver.
func _tree_material(source: BaseMaterial3D, tint: Vector3, winter: bool) -> Material:
	if source == null:
		return null
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/tree.gdshader")
	material.set_shader_parameter("albedo_tex", source.albedo_texture)
	material.set_shader_parameter("normal_tex", source.normal_texture)
	material.set_shader_parameter("orm_tex", source.roughness_texture)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("snow", 0.8 if winter else 0.0)
	return material


## Materiau du portrait d'un arbre (enneige en hiver, s'il existe) et rapport largeur / hauteur de l'image.
func _card_material(card: String, winter: bool) -> Array:
	var path := TREE_CARDS % card
	if winter and ResourceLoader.exists(TREE_CARDS % (card + "_snow")):
		path = TREE_CARDS % (card + "_snow")
	var texture: Texture2D = load(path)
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/tree_card.gdshader")
	material.set_shader_parameter("card", texture)
	return [material, float(texture.get_width()) / texture.get_height()]


func _find_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node
	for child in node.get_children():
		var found := _find_mesh(child)
		if found:
			return found
	return null


## Les arbres du fichier de relief : six nombres chacun (genre, x, y, z, lacet, taille), reunis par genre
## et par bosquet ; de pres le modele, de loin son portrait sur trois plans croises.
func _build_trees() -> void:
	var count: int = _info["tree_count"]
	var far_count: int = _info["far_count"]
	if count + far_count == 0:
		return
	var offset: int = _info["tree_offset"]
	var data := _bin.slice(offset, offset + (count + far_count) * 24).to_float32_array()
	var winter: bool = get_meta("winter", false)
	var meshes := []
	var materials := []
	var cards := {}                  # portrait -> [materiau, maillage]
	for entry: Array in TREE_MODELS:
		var mesh: Mesh = null
		var material: Material = null
		if entry[0] != "":
			var inst := (load(entry[0]) as PackedScene).instantiate()
			var source := _find_mesh(inst)
			if source:
				mesh = source.mesh
				material = _tree_material(source.get_active_material(0) as BaseMaterial3D, entry[5], winter)
			inst.free()
		meshes.append(mesh)
		materials.append(material)
		if not cards.has(entry[3]):
			var made := _card_material(entry[3], winter)
			cards[entry[3]] = [made[0], _card_mesh(made[1])]
	# (genre, bosquet) -> transformations
	var groups := {}
	for i in count + far_count:
		var kind := int(data[i * 6])
		var pos := Vector3(data[i * 6 + 1], data[i * 6 + 2], data[i * 6 + 3])
		var size := data[i * 6 + 5]
		var chunk := FAR_CHUNK if kind == 3 else TREE_CHUNK
		var key := Vector3i(kind, floori(pos.x / chunk), floori(pos.z / chunk))
		if not groups.has(key):
			groups[key] = []
		groups[key].append([pos, data[i * 6 + 4], size])
	var holder := Node3D.new()
	holder.name = "Trees"
	add_child(holder)
	for key: Vector3i in groups:
		var kind := key.x
		var items: Array = groups[key]
		var chunk := FAR_CHUNK if kind == 3 else TREE_CHUNK
		var center := Vector3((key.y + 0.5) * chunk, 0.0, (key.z + 0.5) * chunk)
		center.y = items[0][0].y
		var model_height: float = TREE_MODELS[kind][1]
		var slim: float = TREE_MODELS[kind][2]
		var orchard := kind == 1 or kind == 2
		var near := MultiMesh.new()
		var far := MultiMesh.new()
		for mm: MultiMesh in [near, far]:
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.instance_count = items.size()
		near.mesh = meshes[kind]
		var card: Array = cards[TREE_MODELS[kind][3]]
		far.mesh = card[1]
		for i in items.size():
			var pos: Vector3 = items[i][0] - center
			var yaw: float = items[i][1]
			var size: float = items[i][2]
			var s := size if orchard else size / model_height
			near.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s * slim, s, s * slim)), pos - Vector3(0, 0.15, 0)))
			var h: float = s * TREE_MODELS[kind][4]
			far.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(h * slim, h, h * slim)), pos - Vector3(0, 0.15, 0)))
		if meshes[kind] != null:
			var node := MultiMeshInstance3D.new()
			node.multimesh = near
			node.position = center
			node.material_override = materials[kind]
			node.visibility_range_end = TREE_NEAR + chunk * 0.7
			node.visibility_range_end_margin = 6.0
			holder.add_child(node)
		var far_node := MultiMeshInstance3D.new()
		far_node.multimesh = far
		far_node.position = center
		far_node.material_override = card[0]
		far_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if kind == 3 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if meshes[kind] != null:
			far_node.visibility_range_begin = TREE_NEAR + chunk * 0.7
			far_node.visibility_range_begin_margin = 6.0
		holder.add_child(far_node)


func _build_river() -> void:
	if not has_meta("river_mesh"):
		return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, get_meta("river_mesh"))
	var node := MeshInstance3D.new()
	node.name = "River"
	node.mesh = mesh
	node.material_override = get_meta("water_material")
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


# ---------------------------------------------------------------------------
# Navigation des bots
# ---------------------------------------------------------------------------

func nav_path(vehicle: bool) -> String:
	return "%s_nav_%s.res" % [scene_file_path.get_basename(), "v" if vehicle else "s"]


func soldier_cell() -> float:
	return 0.25 if bounds_max.x - bounds_min.x > 600.0 else 0.125


func _nav_settings(vehicle: bool) -> NavigationMesh:
	var nm := NavigationMesh.new()
	nm.cell_size = 0.5 if vehicle else soldier_cell()
	nm.cell_height = 0.25
	# Grandes cartes (maille de 25 cm) : un rayon de 0,3 m fermerait les portes et les escaliers de 1,2 m des maisons
	# (deux mailles rognees de chaque cote) ; 0,25 m n'en rogne qu'une.
	nm.agent_radius = 1.5 if vehicle else (0.25 if soldier_cell() > 0.2 else 0.3)
	nm.agent_height = 1.75
	nm.agent_max_climb = 0.5
	nm.agent_max_slope = 30.0 if vehicle else 42.0
	nm.region_min_size = 6.0
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.geometry_collision_mask = Defs.L_SOLID | Defs.L_TERRAIN
	nm.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	nm.geometry_source_group_name = &"nav_source"
	return nm


## Cuit le maillage de navigation par dalles (la memoire reste bornee sur les grandes cartes) : chaque dalle
## deborde sur ses voisines le temps du calcul, de sorte que leurs bords se rejoignent.
func bake_navigation(vehicle: bool) -> NavTiles:
	var settings := _nav_settings(vehicle)
	var source := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(settings, source, self)
	var cs := settings.cell_size
	var tile := cs * (256 if vehicle else 384)
	var border := cs * ceilf((settings.agent_radius + cs * 3.0) / cs)
	var out := NavTiles.new()
	var y0 := bounds_min.y - 12.0
	var height := 140.0
	var z := bounds_min.z
	while z < bounds_max.z:
		var x := bounds_min.x
		while x < bounds_max.x:
			var nm := _nav_settings(vehicle)
			nm.border_size = border
			nm.filter_baking_aabb = AABB(Vector3(-border, 0.0, -border), Vector3(tile + 2.0 * border, height, tile + 2.0 * border))
			nm.filter_baking_aabb_offset = Vector3(x, y0, z)
			NavigationServer3D.bake_from_source_geometry_data(nm, source)
			if nm.get_polygon_count() > 0:
				out.meshes.append(nm)
			x += tile
		z += tile
	return out


func _load_or_bake(vehicle: bool) -> NavTiles:
	var path := nav_path(vehicle)
	if ResourceLoader.exists(path):
		return load(path)
	return bake_navigation(vehicle)


func _add_regions(map_rid: RID, tiles: NavTiles) -> void:
	for mesh in tiles.meshes:
		var region := NavigationServer3D.region_create()
		# Pris en compte tout de suite (et non en tache de fond) : les bots s'en servent des le premier pas.
		NavigationServer3D.region_set_use_async_iterations(region, false)
		NavigationServer3D.region_set_map(region, map_rid)
		NavigationServer3D.region_set_navigation_mesh(region, mesh)
		_regions.append(region)


func _build_navigation() -> void:
	var start := Time.get_ticks_msec()
	# A pied : la carte de navigation du monde, avec un lien par echelle (pied <-> palier).
	nav_map = get_world_3d().navigation_map
	NavigationServer3D.map_set_cell_size(nav_map, soldier_cell())
	NavigationServer3D.map_set_cell_height(nav_map, 0.25)
	NavigationServer3D.map_set_edge_connection_margin(nav_map, 0.45)
	var soldiers := _load_or_bake(false)
	_add_regions(nav_map, soldiers)
	for ladder: Dictionary in get_meta("ladders", []):
		var normal: Vector3 = ladder["normal"]
		var center: Vector3 = (ladder["min"] + ladder["max"]) * 0.5
		var half: Vector3 = (ladder["max"] - ladder["min"]) * 0.5
		var depth := absf(normal.x) * half.x + absf(normal.z) * half.z
		var wall := center - normal * depth      # point du support, a mi-largeur de l'echelle
		var link := NavigationLink3D.new()
		link.name = "LadderLink%d" % get_child_count()
		link.start_position = Vector3(wall.x, ladder["min"].y, wall.z) + normal * 0.4
		link.end_position = Vector3(wall.x, ladder["max"].y, wall.z) - normal * 0.9
		link.bidirectional = true
		add_child(link)
	# En jeep : une carte a part, plus large que la caisse, sans toits ni echelles.
	vehicle_nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(vehicle_nav_map, 0.5)
	NavigationServer3D.map_set_cell_height(vehicle_nav_map, 0.25)
	NavigationServer3D.map_set_edge_connection_margin(vehicle_nav_map, 0.8)
	NavigationServer3D.map_set_active(vehicle_nav_map, true)
	var vehicles := _load_or_bake(true)
	_add_regions(vehicle_nav_map, vehicles)
	NavigationServer3D.map_force_update(nav_map)
	NavigationServer3D.map_force_update(vehicle_nav_map)
	print("Navigation : %d polygones a pied, %d en jeep, %d ms" % [soldiers.polygon_count(), vehicles.polygon_count(),
		Time.get_ticks_msec() - start])
