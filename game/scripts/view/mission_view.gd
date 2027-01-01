class_name MissionView
extends Node3D
## Objectifs dessines dans le monde : drapeaux (capture du drapeau), zones des points de passage (assaut),
## et pour les missions : piquets des cibles, charges posees, mallette des documents, fanion du
## ralliement, anneaux des zones a tenir, mat du relais, feux du sabotage, vedette ou helicoptere de
## l'extraction. Tout est lu dans l'etat replique du World : hote et clients voient la meme chose.
## (Port de WorldRenderer::drawObjectives et drawMission de BattleOfDuty.)

const YELLOW := Color(0.90, 0.78, 0.24)
const GREY := Color(0.35, 0.35, 0.35)
const GREEN := Color(0.47, 0.77, 0.47)
const MAST_HEIGHT := 30.0
const MAST_SPREAD := 0.75

var world: World
var map: MapData
var map_root: Node3D
var _time := 0.0
var _materials := {}
var _flags := {}                  # equipe -> {base, flag}
var _checkpoints: Array = []      # {ring, beacon, state}
var _targets: Array = []          # par cible : {post, charge, lamp, light, ring, fire, fire_light, wreck}
var _target_count := -1
var _case: Node3D
var _case_light: OmniLight3D
var _drop: Node3D
var _bridge_ring: Dictionary
var _lz_ring: Dictionary
var _mast: Node3D
var _mast_toppled := false
var _mast_lamp: Node3D
var _craft: Node3D                # vedette (Quais) ou helicoptere (Pic) de l'extraction
var _craft_rotors: Array = []
var _grid_lights: Node3D
var _power_cut := false


func setup(p_world: World, p_map_root: Node3D) -> void:
	world = p_world
	map = world.map
	map_root = p_map_root


func _ready() -> void:
	_grid_lights = map_root.get_node_or_null("GridLights") as Node3D


# --- Briques --------------------------------------------------------------------------

func _material(color: Color, glow := false, metal := false) -> StandardMaterial3D:
	var key := "%s%s%s" % [color.to_html(), glow, metal]
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.45 if metal else 0.85
		m.metallic = 0.6 if metal else 0.0
		if glow:
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = 3.0
		_materials[key] = m
	return _materials[key]


## Boite donnee comme dans BattleOfDuty : centre et demi-dimensions.
func _box(parent: Node3D, center: Vector3, half: Vector3, color: Color, glow := false, metal := false) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = half * 2.0
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _material(color, glow, metal)
	node.position = center
	if glow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node


func _light(parent: Node3D, at: Vector3, radius: float, color: Color, energy: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = at
	light.omni_range = radius
	light.light_color = color
	light.light_energy = energy
	light.shadow_enabled = false
	parent.add_child(light)
	return light


func _team_color(team: int) -> Color:
	return UiKit.RED if team == Defs.Team.RED else UiKit.BLUE


## Teinte les surfaces « Team » d'un modele de BattleOfDuty (drapeau, socle, balise).
func _tint_team(node: Node, color: Color) -> void:
	var mesh := node as MeshInstance3D
	if mesh and mesh.mesh:
		for i in mesh.mesh.get_surface_count():
			var m := mesh.mesh.surface_get_material(i) as StandardMaterial3D
			if m and m.resource_name == "Team":
				var copy := m.duplicate() as StandardMaterial3D
				copy.albedo_color = color
				copy.albedo_texture = null
				mesh.set_surface_override_material(i, copy)
	for child in node.get_children():
		_tint_team(child, color)


## Anneau au sol (zone a tenir) : des segments, remplis selon la progression.
func _ring(center: Vector3, radius: float, segments: int, base: Color, fill: Color) -> Dictionary:
	var root := Node3D.new()
	add_child(root)
	var segs: Array[MeshInstance3D] = []
	for i in segments:
		var a := TAU * i / segments
		var p := center + Vector3(cos(a) * radius, 0.0, sin(a) * radius)
		p.y = world.floor_below(p.x, p.z, center.y + 1.0)
		var seg := _box(root, p + Vector3(0, 0.08, 0), Vector3(0.15, 0.08, minf(0.9, PI * radius / segments * 0.8)), base)
		seg.rotation.y = -a
		seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		segs.append(seg)
	return {"root": root, "segs": segs, "filled": 0, "base": base, "fill": fill}


func _fill_ring(ring: Dictionary, progress: float, base: Variant = null) -> void:
	if ring.is_empty():
		return
	var segs: Array[MeshInstance3D] = ring["segs"]
	var filled := int(segs.size() * clampf(progress, 0.0, 1.0))
	if base != null and base != ring["base"]:
		ring["base"] = base
		ring["filled"] = -1
	if filled == int(ring["filled"]):
		return
	ring["filled"] = filled
	for i in segs.size():
		segs[i].material_override = _material(ring["fill"] if i < filled else ring["base"])


func _free(node: Node) -> void:
	if node and is_instance_valid(node):
		node.queue_free()


# --- Mise a jour ------------------------------------------------------------------------

func _process(dt: float) -> void:
	_time += dt
	var mode := int(world.settings["mode"])
	if mode == Defs.MODE_CTF:
		_update_flags()
	elif mode == Defs.MODE_ASSAULT:
		_update_checkpoints()
	elif mode == Defs.MODE_MISSION and world.mission.active():
		_update_mission()
	# Quais : le courant coupe, les lampes du reseau s'eteignent.
	var cut := world.port_power_cut()
	if cut != _power_cut:
		_power_cut = cut
		if _grid_lights:
			_grid_lights.visible = not cut


func _update_flags() -> void:
	for team: int in [Defs.Team.RED, Defs.Team.BLUE]:
		var f: Dictionary = world.flags[team]
		if f.is_empty():
			continue
		if not _flags.has(team):
			var entry := {}
			var color := _team_color(team)
			var base_scene := SoldierView.scene("flag_base")
			var flag_scene := SoldierView.scene("flag")
			if base_scene and flag_scene:
				var base: Node3D = base_scene.instantiate()
				add_child(base)
				_tint_team(base, color)
				var flag: Node3D = flag_scene.instantiate()
				add_child(flag)
				_tint_team(flag, color)
				var anim := flag.find_child("AnimationPlayer", true, false) as AnimationPlayer
				if anim and anim.has_animation("Wave"):
					anim.get_animation("Wave").loop_mode = Animation.LOOP_LINEAR
					anim.play("Wave")
					anim.seek(0.0 if team == Defs.Team.RED else 0.7)
				entry = {"base": base, "flag": flag}
			else:
				var base := Node3D.new()
				add_child(base)
				_box(base, Vector3(0, 0.05, 0), Vector3(2.0, 0.05, 2.0), color.darkened(0.4))
				var flag := Node3D.new()
				add_child(flag)
				_box(flag, Vector3(0, 1.25, 0), Vector3(0.04, 1.25, 0.04), Color(0.78, 0.78, 0.78), false, true)
				_box(flag, Vector3(0.45, 2.2, 0), Vector3(0.45, 0.28, 0.02), color)
				entry = {"base": base, "flag": flag}
			_flags[team] = entry
		(_flags[team]["base"] as Node3D).position = f["home"]
		var pos: Vector3 = f["pos"]
		var carrier := int(f["carrier"])
		if carrier >= 0 and world.players[carrier].active:
			var c := world.players[carrier]
			pos = c.view_pos + Vector3(0, 0.4, 0) - Defs.flat_forward(c.yaw) * 0.3      # dans le dos du porteur
		(_flags[team]["flag"] as Node3D).position = pos


func _update_checkpoints() -> void:
	if _checkpoints.size() != world.checkpoints.size():
		for entry: Dictionary in _checkpoints:
			_free(entry["ring"]["root"])
			_free(entry["beacon"])
		_checkpoints.clear()
		for cp: Dictionary in world.checkpoints:
			var ring := _ring(cp["pos"], float(cp["radius"]), 20, GREY, UiKit.BLUE)
			var beacon: Node3D
			var scene := SoldierView.scene("checkpoint")
			if scene:
				beacon = scene.instantiate()
			else:
				beacon = Node3D.new()
				_box(beacon, Vector3(0, 4.0, 0), Vector3(0.12, 4.0, 0.12), YELLOW)
			beacon.position = cp["pos"]
			add_child(beacon)
			_checkpoints.append({"ring": ring, "beacon": beacon, "state": -1})
	var hold := maxf(1.0, float(world.settings.get("assault_hold", 10)))
	for i in _checkpoints.size():
		var cp: Dictionary = world.checkpoints[i]
		var entry: Dictionary = _checkpoints[i]
		var active := i == world.active_checkpoint
		var state := 2 if cp["captured"] else (1 if active else 0)
		var base: Color = [Color(0.55, 0.55, 0.55), YELLOW, UiKit.BLUE][state]
		_fill_ring(entry["ring"], float(cp["progress"]) / hold if active else 0.0, base)
		if state != int(entry["state"]):
			entry["state"] = state
			_tint_team(entry["beacon"], base)


func _build_targets(ms: MissionState) -> void:
	for entry: Dictionary in _targets:
		for key: String in entry:
			if entry[key] is Node:
				_free(entry[key])
			elif entry[key] is Dictionary and not (entry[key] as Dictionary).is_empty():
				_free(entry[key]["root"])
	_targets.clear()
	_target_count = ms.targets.size()
	var raid := ms.is_raid()
	for t: Dictionary in ms.targets:
		var pos: Vector3 = t["pos"]
		# Piquet balise, jaune et noir, et son panneau.
		var post := Node3D.new()
		post.position = pos
		add_child(post)
		for k in 4:
			_box(post, Vector3(0, 0.15 + 0.3 * k, 0), Vector3(0.04, 0.15, 0.04), Color(0.12, 0.12, 0.12) if k % 2 else YELLOW)
		_box(post, Vector3(0, 1.25, 0), Vector3(0.18, 0.12, 0.02), YELLOW)
		# Charge posee : contre la paroi de la cuve (Val) ; sac au sol (raids). Voyant rouge clignotant.
		var charge := Node3D.new()
		charge.position = pos + (Vector3(0, 0.15, 0) if raid else Vector3(0.75, 1.0, 0))
		add_child(charge)
		_box(charge, Vector3.ZERO, Vector3(0.1, 0.14, 0.2), Color(0.27, 0.29, 0.24))
		var lamp := _box(charge, Vector3(-0.11, 0.08, 0), Vector3(0.02, 0.03, 0.03), Color(1.0, 0.16, 0.12), true)
		var light := _light(charge, Vector3(-0.2, 0, 0), 3.0, Color(1.0, 0.15, 0.08), 1.5)
		_targets.append({"post": post, "charge": charge, "lamp": lamp, "light": light, "ring": _ring(pos, 1.2, 14, GREY, YELLOW),
			"fire": null, "wreck": null})


func _update_mission() -> void:
	var ms := world.mission
	var L := map.mission
	var raid := ms.is_raid()
	var carry := ms.carry_objective()
	var blink := fmod(_time, 0.8) < 0.4
	if _target_count != ms.targets.size():
		_build_targets(ms)
	for i in _targets.size():
		var t: Dictionary = ms.targets[i]
		var entry: Dictionary = _targets[i]
		var objective := int(t["objective"])
		var shown := objective != carry and objective < MissionState.OBJECTIVE_COUNT and ms.status(objective) == MissionState.ACTIVE
		if raid and bool(t["done"]) and objective == MissionState.CARGO:
			shown = false      # conteneur inspecte, vide
		var done := bool(t["done"])
		(entry["post"] as Node3D).visible = shown and not done
		(entry["charge"] as Node3D).visible = shown and done
		(entry["lamp"] as Node3D).visible = blink
		(entry["light"] as Node3D).visible = blink
		var ring: Dictionary = entry["ring"]
		(ring["root"] as Node3D).visible = shown and not done and float(t["progress"]) > 0.0
		_fill_ring(ring, float(t["progress"]))
		# Apres l'explosion : feux du sabotage (raids) ; carcasse noircie des cuves et feux (Val).
		var burning := ms.status(objective) == MissionState.DONE and objective == (MissionState.SABOTAGE if raid else MissionState.DEPOT)
		if burning and entry["fire"] == null:
			var pos: Vector3 = t["pos"]
			var fire := Node3D.new()
			add_child(fire)
			if raid:
				fire.position = pos + Vector3(0, 0.4, 0)
				_box(fire, Vector3.ZERO, Vector3(0.6, 0.4, 0.6), Color(1.0, 0.59, 0.2), true)
				_light(fire, Vector3(0, 1.1, 0), 9.0, Color(1.0, 0.5, 0.17), 3.0)
			else:
				var c := pos + Vector3(4.8, 0, 0)
				var wreck := MeshInstance3D.new()
				var cyl := CylinderMesh.new()
				cyl.top_radius = 4.14
				cyl.bottom_radius = 4.14
				cyl.height = 6.17
				cyl.radial_segments = 24
				wreck.mesh = cyl
				wreck.material_override = _material(Color(0.13, 0.125, 0.12), false, true)
				wreck.position = c + Vector3(0, 3.03, 0)
				add_child(wreck)
				entry["wreck"] = wreck
				fire.position = c + Vector3(0, 6.4, 0)
				_box(fire, Vector3.ZERO, Vector3(1.4, 0.4, 1.4), Color(1.0, 0.59, 0.2), true)
				_light(fire, Vector3(0, -1.4, 0), 14.0, Color(1.0, 0.5, 0.17), 4.0)
			entry["fire"] = fire
		elif not burning and entry["fire"] != null:
			_free(entry["fire"])
			_free(entry["wreck"])
			entry["fire"] = null
			entry["wreck"] = null
		if entry["fire"] != null:
			var flicker := 0.8 + 0.2 * sin(_time * 13.0 + float(t["pos"].x))
			(entry["fire"] as Node3D).scale = Vector3(flicker, 1.0, flicker)

	# Documents : une mallette au sol (a l'etage, ou la ou le porteur est tombe) ; fanion du ralliement.
	var carrying := ms.status(carry) == MissionState.ACTIVE
	if _case == null:
		_case = Node3D.new()
		_case.rotation.y = -0.6
		add_child(_case)
		_box(_case, Vector3(0, 0.17, 0), Vector3(0.23, 0.17, 0.06), Color(0.19, 0.16, 0.13))
		_box(_case, Vector3(0, 0.37, 0), Vector3(0.07, 0.03, 0.02), Color(0.12, 0.12, 0.12), false, true)
		_case_light = _light(_case, Vector3(0, 0.6, 0), 3.0, Color(1.0, 0.88, 0.4), 1.2)
		_drop = Node3D.new()
		add_child(_drop)
		_box(_drop, Vector3(0, 1.5, 0), Vector3(0.05, 1.5, 0.05), Color(0.78, 0.78, 0.78), false, true)
		_box(_drop, Vector3(0.45, 2.6, 0), Vector3(0.45, 0.3, 0.02), UiKit.BLUE)
	_case.visible = carrying and ms.intel != MissionState.INTEL_CARRIED
	_case.position = ms.intel_pos
	_case_light.visible = blink
	_drop.visible = carrying
	var drop: Vector3 = L["intel_drop"]
	_drop.position = Vector3(drop.x, world.floor_below(drop.x, drop.z, drop.y + 1.0), drop.z)

	# Zones a tenir : tete de pont (Val), extraction.
	if not raid:
		if _bridge_ring.is_empty():
			_bridge_ring = _ring(L["bridge_hold"], float(L["bridge_radius"]), 28, YELLOW, UiKit.BLUE)
		(_bridge_ring["root"] as Node3D).visible = ms.status(MissionState.BRIDGE) == MissionState.ACTIVE
		_fill_ring(_bridge_ring, float(ms.objectives[MissionState.BRIDGE]["progress"]))
	if _lz_ring.is_empty():
		_lz_ring = _ring(L["lz"], float(L["lz_radius"]), 28, GREEN, UiKit.BLUE)
	var extraction := ms.status(MissionState.EXTRACTION)
	var waited := float(ms.objectives[MissionState.EXTRACTION]["progress"])
	(_lz_ring["root"] as Node3D).visible = extraction == MissionState.ACTIVE
	_fill_ring(_lz_ring, waited)

	# Val et Pic : le mat du relais (objectif 0), abattu une fois sabote.
	if ms.scenario != MissionState.SCENARIO_HARBOR:
		var toppled := ms.status(MissionState.RELAY) == MissionState.DONE
		if _mast == null or toppled != _mast_toppled:
			_free(_mast)
			_mast_toppled = toppled
			_mast = _build_mast(L["relay_target"] + Vector3(2.3, 1.2, 0.0), toppled)
		if _mast_lamp:
			_mast_lamp.visible = not toppled and fmod(_time, 1.6) < 0.8

	# L'extraction arrive pendant le dernier tiers de l'attente : vedette le long du quai (Quais),
	# helicoptere sur la terrasse du chalet (Pic).
	var coming := raid and (extraction == MissionState.DONE or (extraction == MissionState.ACTIVE and waited > 0.65))
	if not coming:
		if _craft:
			_free(_craft)
			_craft = null
			_craft_rotors.clear()
		return
	var arrive := 1.0 if extraction == MissionState.DONE else smoothstep(0.0, 1.0, clampf((waited - 0.65) / 0.33, 0.0, 1.0))
	var lz: Vector3 = L["lz"]
	if ms.scenario == MissionState.SCENARIO_HARBOR:
		if _craft == null:
			_craft = _build_boat()
		var level := -2.5 if map.water.is_empty() else float(map.water[0]["level"])
		var berth := Vector3(lz.x, level, -33.6)
		var offing := Vector3(lz.x + 70.0, level, -75.0)
		var heading := lerpf(-2.3, -PI * 0.5, smoothstep(0.0, 1.0, clampf(arrive * 1.4 - 0.4, 0.0, 1.0)))      # proue a l'ouest
		_craft.position = offing.lerp(berth, arrive) + Vector3(0, 0.04 * sin(_time * 1.7), 0)
		_craft.rotation.y = -heading
	else:
		if _craft == null:
			_craft = _build_helicopter()
		var hover := lz + Vector3(10.0, 2.5, 0.0)
		var approach := lz + Vector3(-160.0, 70.0, -40.0)
		_craft.position = approach.lerp(hover, arrive) + Vector3(0, 0.3 * sin(_time * 1.3), 0)
		_craft.rotation = Vector3(0.18 * (1.0 - arrive), -lerpf(2.2, PI * 0.5, arrive), 0.0)
		for k in _craft_rotors.size():
			var rotor: Node3D = _craft_rotors[k]
			if k == 0:
				rotor.rotation.y = _time * 25.0
			else:
				rotor.rotation.x = _time * 40.0


func _build_mast(base: Vector3, toppled: bool) -> Node3D:
	var mast := Node3D.new()
	add_child(mast)
	mast.position = Vector3(base.x, world.ground_height(base.x, base.z), base.z)
	if toppled:
		mast.position.y += 0.5
		mast.rotation = Vector3(PI * 0.47, -0.4, 0.0)
	var white := Color(0.89, 0.89, 0.88)
	var red := Color(0.77, 0.2, 0.17)
	var steel := Color(0.47, 0.49, 0.51)
	var feet: Array[Vector3] = []
	for leg in 3:
		var a := TAU * leg / 3.0
		feet.append(Vector3(cos(a) * MAST_SPREAD, 0.0, sin(a) * MAST_SPREAD))
		for band in 6:
			_box(mast, feet[leg] + Vector3(0, MAST_HEIGHT * band / 6.0 + MAST_HEIGHT / 12.0, 0), Vector3(0.05, MAST_HEIGHT / 12.0, 0.05),
				white if band % 2 else red, false, true)
	if not toppled:      # entretoises
		var y := 1.0
		while y < MAST_HEIGHT:
			for leg in 3:
				var p0 := feet[leg] + Vector3(0, y, 0)
				var p1 := feet[(leg + 1) % 3] + Vector3(0, y, 0)
				var d := p1 - p0
				var brace := _box(mast, (p0 + p1) * 0.5, Vector3(0.025, 0.025, d.length() * 0.5), steel, false, true)
				brace.rotation.y = atan2(d.x, d.z)
			y += 1.6
	for y: float in [22.0, 26.0]:      # paraboles
		_box(mast, Vector3(0.0, y, 1.1), Vector3(0.55, 0.55, 0.12), white, false, true)
	_box(mast, Vector3(0.0, MAST_HEIGHT + 2.0, 0.0), Vector3(0.04, 2.0, 0.04), steel, false, true)      # antenne
	_mast_lamp = null
	if not toppled:
		_mast_lamp = Node3D.new()
		_mast_lamp.position = Vector3(0, MAST_HEIGHT + 4.1, 0)
		mast.add_child(_mast_lamp)
		_box(_mast_lamp, Vector3.ZERO, Vector3(0.12, 0.12, 0.12), Color(1.0, 0.24, 0.16), true)
		_light(_mast_lamp, Vector3.ZERO, 8.0, Color(1.0, 0.12, 0.08), 2.5)
	return mast


## Vedette de l'extraction des Quais (proue vers -Z).
func _build_boat() -> Node3D:
	var boat := Node3D.new()
	add_child(boat)
	var hull := Color(0.18, 0.2, 0.23)
	_box(boat, Vector3(0, 0.35, 0), Vector3(1.5, 0.75, 4.2), hull, false, true)               # coque
	_box(boat, Vector3(0, 0.45, -5.0), Vector3(1.0, 0.65, 0.8), hull, false, true)            # avant, plus etroit
	_box(boat, Vector3(0, 1.12, -0.4), Vector3(1.42, 0.03, 4.6), Color(0.31, 0.31, 0.3))      # pont
	_box(boat, Vector3(0, 1.95, -0.6), Vector3(1.05, 0.8, 1.4), Color(0.77, 0.78, 0.76), false, true)      # timonerie
	_box(boat, Vector3(0, 2.25, -2.02), Vector3(0.95, 0.35, 0.02), Color(0.16, 0.21, 0.25))   # pare-brise
	_box(boat, Vector3(0, 3.2, -0.2), Vector3(0.05, 0.5, 0.05), Color(0.47, 0.49, 0.5), false, true)       # mat
	_box(boat, Vector3(0, 3.78, -0.2), Vector3(0.08, 0.08, 0.08), Color(1.0, 0.98, 0.92), true)            # feu de mat
	_box(boat, Vector3(-1.06, 2.0, -1.4), Vector3(0.05, 0.06, 0.05), Color(1.0, 0.2, 0.16), true)          # feux de cote
	_box(boat, Vector3(1.06, 2.0, -1.4), Vector3(0.05, 0.06, 0.05), Color(0.24, 1.0, 0.43), true)
	_light(boat, Vector3(0, 3.0, -2.5), 18.0, Color(1.0, 0.96, 0.87), 3.0)                    # projecteur
	return boat


func _build_helicopter() -> Node3D:
	var heli := Node3D.new()
	add_child(heli)
	var scene := SoldierView.scene("helicopter")
	if scene:
		var model: Node3D = scene.instantiate()
		heli.add_child(model)
		for rotor_name: String in ["rotor_main", "rotor_tail"]:
			var mount := model.get_node_or_null(rotor_name) as Node3D
			var packed := SoldierView.scene(rotor_name)
			if mount and packed:
				mount.add_child(packed.instantiate())
				_craft_rotors.append(mount)
	_light(heli, Vector3(0, -0.5, 0), 14.0, Color(1.0, 1.0, 0.92), 2.6)      # projecteur
	return heli
