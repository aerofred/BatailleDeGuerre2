class_name MapData
extends RefCounted
## Ce que la simulation sait d'une carte : limites, apparitions, vehicules, echelles, caisses de
## munitions. Les donnees sont des metadonnees de la racine de la scene, ecrites par l'outil qui
## fabrique la carte (tools/build_*.py) ; murs, sols et relief sont des collisions de la scene.

var name := ""
var bounds_min := Vector3(-100, 0, -100)
var bounds_max := Vector3(100, 120, 100)
var spawns: Array = []          # {pos, yaw, team}
var vehicle_spawns: Array = []  # {type, pos, yaw, team}
var flag_bases: Array = []      # par equipe
var checkpoints: Array = []
var ladders: Array = []         # {min, max, normal} : volume adosse a un support, `normal` en sort
var ammo_crates: Array = []     # {min, max}
var night := false
var winter := false
var view_distance := 1500.0
var flank_north := 0.0          # couloirs de contournement (capture du drapeau), en z
var flank_south := 0.0
var water: Array = []           # {min: Vector2, max: Vector2, level} : on s'y noie
var lights: Array = []          # {pos, color: Vector3, radius, grid, on, zone_min, zone_max (interieur)}
var road_nodes := PackedVector3Array()
var road_links := PackedInt32Array()      # paires d'indices
var mission: Dictionary = {}    # disposition de la mission (voir tools/build_map.py) ; vide : aucune
var cableway: Dictionary = {}
var _road_neighbours: Array = []


static func from_scene(root: Node) -> MapData:
	var m := MapData.new()
	m.name = root.get_meta("map_name", root.name)
	m.bounds_min = root.get_meta("bounds_min", m.bounds_min)
	m.bounds_max = root.get_meta("bounds_max", m.bounds_max)
	m.spawns = root.get_meta("spawns", [])
	m.vehicle_spawns = root.get_meta("vehicle_spawns", [])
	m.flag_bases = root.get_meta("flag_bases", [])
	m.checkpoints = root.get_meta("checkpoints", [])
	m.ladders = root.get_meta("ladders", [])
	m.ammo_crates = root.get_meta("ammo_crates", [])
	m.night = root.get_meta("night", false)
	m.winter = root.get_meta("winter", false)
	m.view_distance = root.get_meta("view_distance", 1500.0)
	m.flank_north = root.get_meta("flank_north", 0.0)
	m.flank_south = root.get_meta("flank_south", 0.0)
	m.water = root.get_meta("water", [])
	m.lights = root.get_meta("lights", [])
	m.road_nodes = root.get_meta("road_nodes", PackedVector3Array())
	m.road_links = root.get_meta("road_links", PackedInt32Array())
	m.mission = root.get_meta("mission", {})
	m.cableway = root.get_meta("cableway", {})
	return m


func has_mission() -> bool:
	return not mission.is_empty() and not (mission.get("intel_candidates", []) as Array).is_empty()


## Niveau de l'eau au-dessus de (x, z), ou -1e9 s'il n'y en a pas.
func water_level(x: float, z: float) -> float:
	for w: Dictionary in water:
		var lo: Vector2 = w["min"]
		var hi: Vector2 = w["max"]
		if x >= lo.x and x <= hi.x and z >= lo.y and z <= hi.y:
			return w["level"]
	return -1e9


## Des pieds en `feet` sont-ils sous l'eau (noyade) ?
func under_water(feet: Vector3) -> bool:
	return feet.y < water_level(feet.x, feet.z)


# --- Reseau routier (grandes cartes : les jeeps des bots le suivent) ---------------

func _neighbours() -> Array:
	if _road_neighbours.is_empty() and not road_nodes.is_empty():
		_road_neighbours.resize(road_nodes.size())
		for i in road_nodes.size():
			_road_neighbours[i] = PackedInt32Array()
		for k in range(0, road_links.size() - 1, 2):
			var a := road_links[k]
			var b := road_links[k + 1]
			if a < 0 or b < 0 or a >= road_nodes.size() or b >= road_nodes.size():
				continue
			if not (_road_neighbours[a] as PackedInt32Array).has(b):
				_road_neighbours[a].append(b)
			if not (_road_neighbours[b] as PackedInt32Array).has(a):
				_road_neighbours[b].append(a)
	return _road_neighbours


func nearest_road_node(p: Vector3) -> int:
	var best := -1
	var best_d := 1e18
	for i in road_nodes.size():
		var d := Vector2(road_nodes[i].x - p.x, road_nodes[i].z - p.z).length_squared()
		if d < best_d:
			best_d = d
			best = i
	return best


## Plus court chemin sur les routes (indices des points), vide si les deux points ne sont pas relies.
func road_path(from: int, to: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if from < 0 or to < 0:
		return out
	var near := _neighbours()
	var dist := PackedFloat32Array()
	dist.resize(road_nodes.size())
	dist.fill(1e18)
	var prev := PackedInt32Array()
	prev.resize(road_nodes.size())
	prev.fill(-1)
	var done := PackedByteArray()
	done.resize(road_nodes.size())
	dist[from] = 0.0
	var open: Array[int] = [from]
	while not open.is_empty():
		var best_k := 0
		for k in range(1, open.size()):
			if dist[open[k]] < dist[open[best_k]]:
				best_k = k
		var a: int = open[best_k]
		open.remove_at(best_k)
		if done[a] != 0:
			continue
		done[a] = 1
		if a == to:
			break
		for b: int in near[a]:
			var d := dist[a] + road_nodes[a].distance_to(road_nodes[b])
			if d < dist[b]:
				dist[b] = d
				prev[b] = a
				open.append(b)
	if dist[to] >= 1e17:
		return out
	var at := to
	while at >= 0:
		out.append(at)
		at = prev[at]
	out.reverse()
	return out


func contains(p: Vector3) -> bool:
	return p.x >= bounds_min.x and p.x <= bounds_max.x and p.y >= bounds_min.y and p.y <= bounds_max.y \
		and p.z >= bounds_min.z and p.z <= bounds_max.z


## Echelle dont le volume touche la boite d'un fantassin aux pieds en `feet`, ou {}.
func ladder_at(feet: Vector3, height: float) -> Dictionary:
	var half := Defs.PLAYER_HALF_WIDTH
	for ladder: Dictionary in ladders:
		var lo: Vector3 = ladder["min"]
		var hi: Vector3 = ladder["max"]
		if feet.x + half > lo.x and feet.x - half < hi.x and feet.z + half > lo.z and feet.z - half < hi.z \
				and feet.y + height > lo.y and feet.y < hi.y:
			return ladder
	return {}


## Le fantassin est-il contre une caisse de munitions ?
func touching_crate(feet: Vector3, height: float) -> bool:
	var reach := Defs.PLAYER_HALF_WIDTH + Defs.AMMO_CRATE_REACH
	for crate: Dictionary in ammo_crates:
		var lo: Vector3 = crate["min"]
		var hi: Vector3 = crate["max"]
		if feet.x + reach > lo.x and feet.x - reach < hi.x and feet.z + reach > lo.z and feet.z - reach < hi.z \
				and feet.y + height > lo.y and feet.y - 0.1 < hi.y:
			return true
	return false
