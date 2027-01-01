extends Node
## Essais des cartes (`--maptest[=nom]`) : pour chacune, le relief (collision = hauteurs du plan), les
## apparitions (au sol, libres), les chemins des bots entre les bases, vers les drapeaux, les points de
## passage et le haut des echelles, puis une minute de match de bots.

const SPEEDUP := 8

var only := ""
var failures := 0
var checks := 0
var world: World
var map_root: Node3D
var map: MapData


func _ready() -> void:
	Engine.physics_ticks_per_second = 60 * SPEEDUP
	Engine.time_scale = SPEEDUP
	Engine.max_physics_steps_per_frame = 64
	for i in Defs.MAPS.size():
		if only != "" and only != Defs.MAPS[i]["key"]:
			continue
		await _test_map(i)
	print("Cartes : %d verifications, %d echecs" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)


func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("  ECHEC  ", text)


func steps(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _physics_process(_delta: float) -> void:
	if world:
		world.step(1.0 / 60.0)


func _reaches(from: Vector3, to: Vector3, vehicle: bool, tolerance := 3.0) -> bool:
	var path := world.find_path(from, to, vehicle)
	if path.is_empty():
		return false
	var end := path[path.size() - 1]
	return Vector2(end.x - to.x, end.z - to.z).length() < tolerance and absf(end.y - to.y) < 2.0


func _test_map(index: int) -> void:
	var entry: Dictionary = Defs.MAPS[index]
	var start := Time.get_ticks_msec()
	map_root = (load(entry["scene"]) as PackedScene).instantiate()
	add_child(map_root)
	map = MapData.from_scene(map_root)
	await steps(3)
	var s := Defs.default_settings()
	s["map"] = index
	s["mode"] = Defs.MODE_TDM
	s["fill_bots"] = false
	s["bot_count"] = 0
	s["time_limit"] = 0
	world = World.new()
	add_child(world)
	world.setup(s, map, true, 777)
	world.nav_map = map_root.nav_map
	world.vehicle_nav_map = map_root.vehicle_nav_map
	await steps(3)
	var load_ms := Time.get_ticks_msec() - start
	# Le serveur de navigation prend les maillages en compte entre deux images : on attend qu'il reponde.
	var wait_start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - wait_start < 15000:
		if map.spawns.size() < 2 or not world.find_path(map.spawns[0]["pos"], map.spawns[1]["pos"], false).is_empty():
			break
		await get_tree().process_frame
	print("== %s (%d ms de chargement)" % [entry["name"], load_ms])

	# Relief : la collision suit les hauteurs du plan.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var worst := 0.0
	for i in 300:
		var x := rng.randf_range(map.bounds_min.x + 1.0, map.bounds_max.x - 1.0)
		var z := rng.randf_range(map.bounds_min.z + 1.0, map.bounds_max.z - 1.0)
		worst = maxf(worst, absf(world.ground_height(x, z) - map_root.height_at(x, z)))
	check(worst < 0.12, "relief : ecart de %.2f m entre la collision et le plan" % worst)

	# Apparitions : au sol et libres.
	var bad := 0
	for sp: Dictionary in map.spawns:
		var pos: Vector3 = sp["pos"]
		var floor_y := world.floor_below(pos.x, pos.z, pos.y + 1.5)
		if absf(floor_y - pos.y) > 1.0 or world.blocked(Vector3(pos.x, floor_y, pos.z), Defs.STAND_HEIGHT):
			bad += 1
			print("    apparition ", pos, " sol ", floor_y)
	check(bad == 0, "%d apparitions sur %d hors sol ou encombrees" % [bad, map.spawns.size()])
	check(map.spawns.size() >= 6, "apparitions : %d" % map.spawns.size())

	# Chemins : d'une base a l'autre, aux drapeaux, aux points de passage, en haut des echelles.
	var red: Vector3 = Vector3.ZERO
	var blue: Vector3 = Vector3.ZERO
	for sp: Dictionary in map.spawns:
		if sp["team"] == Defs.Team.RED and red == Vector3.ZERO:
			red = sp["pos"]
		if sp["team"] == Defs.Team.BLUE and blue == Vector3.ZERO:
			blue = sp["pos"]
	if red == Vector3.ZERO:          # carte de mission : un seul camp, on va de la base au bout de la carte
		red = blue
		blue = map.flag_bases[1] if map.flag_bases.size() > 1 else blue
	check(_reaches(red, blue, false), "chemin a pied d'une base a l'autre")
	var unreachable := 0
	for sp: Dictionary in map.spawns:
		if not _reaches(red, sp["pos"], false):
			unreachable += 1
			print("    apparition injoignable ", sp["pos"])
	check(unreachable == 0, "%d apparitions injoignables a pied" % unreachable)
	for i in range(1, map.flag_bases.size()):
		check(_reaches(red, map.flag_bases[i], false), "chemin vers le drapeau %d %s" % [i, map.flag_bases[i]])
	for cp: Vector3 in map.checkpoints:
		check(_reaches(red, cp, false), "chemin vers le point de passage %s" % cp)
	var tops := 0
	for ladder: Dictionary in map.ladders:
		var normal: Vector3 = ladder["normal"]
		var center: Vector3 = (ladder["min"] + ladder["max"]) * 0.5
		var top := Vector3(center.x, ladder["max"].y, center.z) - normal * 1.3
		if _reaches(red, top, false, 2.5):
			tops += 1
		else:
			print("    echelle sans chemin vers son palier ", top)
	check(tops == map.ladders.size(), "echelles : %d paliers joignables sur %d" % [tops, map.ladders.size()])
	var jeeps := 0
	var jeep_ok := 0
	for v: Dictionary in map.vehicle_spawns:
		if int(v["type"]) == Defs.V_JEEP:
			jeeps += 1
			var target: Vector3 = blue if v["team"] != Defs.Team.BLUE else red
			if _reaches(v["pos"], target, true, 14.0):
				jeep_ok += 1
			else:
				print("    jeep sans route ", v["pos"], " -> ", target)
	check(jeep_ok == jeeps, "jeeps : %d sur %d ont une route vers la base d'en face" % [jeep_ok, jeeps])

	# Une minute de match de bots : ils bougent, se battent, ne tombent pas hors de la carte.
	if entry["versus"]:
		world.settings["fill_bots"] = true
		world.settings["bot_count"] = 12
		world.settings["bot_skill"] = Defs.SKILL_HARDENED
		var travelled := 0.0
		var last := {}
		for second in 60:
			await steps(60)
			for p in world.players:
				if p.active and p.alive:
					if last.has(p.id):
						travelled += Vector2(p.pos.x - last[p.id].x, p.pos.z - last[p.id].z).length()
					last[p.id] = p.pos
				else:
					last.erase(p.id)
		var kills := 0
		var falls := 0
		for p in world.players:
			if p.active:
				kills += p.kills
		for e in world.events:
			if e["type"] == Defs.EV_KILL and e.get("cause", 0) == Defs.KILL_FALL:
				falls += 1
		print("    match : %.0f m parcourus par bot, %d eliminations, %d chutes mortelles" % [travelled / 12.0, kills, falls])
		check(travelled / 12.0 > 60.0, "les bots se deplacent (%.0f m en une minute)" % (travelled / 12.0))
		check(kills > 0, "les bots se battent")
	world.queue_free()
	world = null
	map_root.queue_free()
	await steps(3)
