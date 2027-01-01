class_name WorldView
extends Node3D
## Affichage du monde simule : soldats, vehicules, projectiles, sacs de munitions et effets de tir.
## Ne lit que l'etat du World : la meme vue sert a l'hote et aux clients. Les sons : view/game_audio.gd.

const TRACER_SPEED := 340.0
const TRACER_LENGTH := 5.0
# Armes montees des vehicules (BattleOfDuty, render/WorldRenderer.cpp) : pivot au repere du vehicule
# (x a droite, -z devant), colonne qui le porte, debattement, bouche et poignees de beche au repere
# des armes (canon +X, haut +Y, droite +Z).
const JEEP_GUN_LIFT := 0.35                              # pivot au-dessus du support du pick-up (noeud gun_mount)
const JEEP_GUN_PIVOT := Vector3(0.0, 1.77 + JEEP_GUN_LIFT, 1.38)
const HELI_GUN_PIVOT := Vector3(0.98, 1.5, -0.1)         # porte droite, colonne plantee au bord du plancher
const HELI_GUN_POST := 0.74
const GUN_POST_HEIGHT := 0.92                            # hauteur de gun_mount.glb
const GUN_PITCH_MIN := -0.35
const GUN_PITCH_MAX := 0.6
const MOUNTED_MG_MUZZLE := Vector3(1.09, 0.035, 0.0)
const MINIGUN_MUZZLE := Vector3(0.79, 0.03, 0.0)
const MINIGUN_BARRELS := Vector3(0.15, 0.03, 0.0)
const MOUNTED_MG_GRIP := Vector3(-0.315, 0.02, 0.075)    # poignee droite ; la gauche en z oppose
const MINIGUN_GRIP := Vector3(-0.285, 0.02, 0.075)
const SPADE_GRIP_WRIST := Vector3(-0.07, 0.0, 0.0)       # poignet derriere la poignee qu'il tient
const GUN_AXES := Basis(Vector3(0, 0, -1), Vector3(0, 1, 0), Vector3(1, 0, 0))      # repere des armes -> noeud (canon vers -Z)
# Motoneige (snowmobile.glb, longue de 2,974 m) : ramenee a la longueur de sa boite (3 m) ; poignee
# droite du guidon (noeud grip_r, la gauche en x oppose) et poignet qui la tient, au repere du vehicule.
const SNOWMOBILE_SCALE := 3.0 / 2.974
const SNOWMOBILE_GRIP := Vector3(0.36, 1.0, -0.42)
const SNOWMOBILE_GRIP_WRIST := Vector3(-0.02, 0.03, 0.08)
const SNOWMOBILE_PAINT := Color(0.84, 0.855, 0.84)       # blanc d'hiver, a peine teinte du camp

var world: World
var game: Match
var soldiers: Array[SoldierView] = []
var vehicles: Array[Node3D] = []
var _vehicle_parts: Array[Dictionary] = []
var _projectiles: Array[Node3D] = []
var _packs: Array[Node3D] = []
var _shot_seen: Array[int] = []
var _serial_seen: Array[int] = []
var _tracers: Array[Dictionary] = []
var _tracer_mesh: BoxMesh
var _tracer_material: StandardMaterial3D
var _flashes: Array[Dictionary] = []
static var _soft: GradientTexture2D
var _puffs: Array[CPUParticles3D] = []
var _next_puff := 0
var _blasts: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _now := 0.0


func setup(p_world: World, p_game: Match) -> void:
	world = p_world
	game = p_game


func _ready() -> void:
	for i in Defs.MAX_PLAYERS:
		var s := SoldierView.new()
		s.world = world
		s.view = self
		s.pid = i
		s.visible = false
		add_child(s)
		soldiers.append(s)
		_shot_seen.append(0)
		_serial_seen.append(-1)
	for i in Defs.MAX_VEHICLES:
		vehicles.append(null)
		_vehicle_parts.append({})
	# Telepherique : cables, volants des gares et tetes des pylones (les cabines sont des vehicules).
	if world.map and Cableway.exists(world.map.cableway):
		add_child(CablewayView.build_line(world.map.cableway))
	_tracer_mesh = BoxMesh.new()
	_tracer_mesh.size = Vector3(0.035, 0.035, 1.0)
	_tracer_material = _glow_material(Color(1.0, 0.85, 0.45), 3.0)
	for i in 24:
		var p := CPUParticles3D.new()
		p.emitting = false
		p.one_shot = true
		p.explosiveness = 0.95
		p.amount = 10
		p.lifetime = 0.6
		p.mesh = _puff_mesh()
		p.direction = Vector3.UP
		p.spread = 50.0
		p.initial_velocity_min = 0.8
		p.initial_velocity_max = 2.6
		p.gravity = Vector3(0, -3.0, 0)
		p.scale_amount_min = 0.5
		p.scale_amount_max = 1.3
		p.scale_amount_curve = _fade_curve()
		add_child(p)
		_puffs.append(p)
	world.event_pushed.connect(_on_event)


static func _glow_material(color: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


## Tache ronde aux bords fondus : fumee, poussiere, eclair de bouche.
static func _soft_texture() -> Texture2D:
	if _soft == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.45, Color(1, 1, 1, 0.7))
		_soft = GradientTexture2D.new()
		_soft.gradient = g
		_soft.fill = GradientTexture2D.FILL_RADIAL
		_soft.fill_from = Vector2(0.5, 0.5)
		_soft.fill_to = Vector2(1.0, 0.5)
		_soft.width = 64
		_soft.height = 64
	return _soft


func _puff_mesh() -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(0.22, 0.22)
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1, 1, 1, 0.75)
	m.albedo_texture = _soft_texture()
	q.size = Vector2(0.34, 0.34)
	q.material = m
	return q


func _fade_curve() -> Curve:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.5))
	c.add_point(Vector2(0.3, 1.0))
	c.add_point(Vector2(1.0, 0.0))
	return c


func _process(dt: float) -> void:
	_now += dt
	var local := game.me()
	var first_person: bool = game.local.first_person if game.local else true
	var team_mode := Defs.is_team_mode(world.settings["mode"])
	var camera := get_viewport().get_camera_3d()
	for p in world.players:
		var s := soldiers[p.id]
		var is_local := local != null and p.id == local.id
		var ally := team_mode and local != null and p.team == local.team and not is_local and camera != null \
			and camera.global_position.distance_squared_to(p.view_pos) < 50.0 * 50.0
		s.update(p, _now, dt, is_local and first_person, ally)
		if not p.active:
			_serial_seen[p.id] = -1
			continue
		if _serial_seen[p.id] != p.serial:      # nouveau venu : ses compteurs ne sont pas des tirs
			_serial_seen[p.id] = p.serial
			_shot_seen[p.id] = p.shot_counter
		if p.shot_counter != _shot_seen[p.id]:
			var shots := mini((p.shot_counter - _shot_seen[p.id]) & 0xFF, 3)
			_shot_seen[p.id] = p.shot_counter
			if p.alive:
				_show_shots(p, shots, is_local and first_person)
	_update_vehicles(dt)
	_update_projectiles()
	_update_packs()
	_update_effects(dt)


# ---------------------------------------------------------------------------
# Tirs
# ---------------------------------------------------------------------------

## Arme montee du vehicule (noeud qui suit la visee du tireur), ou null.
func gun_node(vehicle: int) -> Node3D:
	if vehicle < 0 or vehicle >= _vehicle_parts.size() or not _vehicle_parts[vehicle].has("gun"):
		return null
	return _vehicle_parts[vehicle]["gun"]


## Assiette d'un vehicule : cap, puis nez vers le bas pour un tangage positif ; le roulis suit le
## relief (jeep) ou incline l'appareil du cote ou il glisse (helicoptere).
static func vehicle_basis(v: VehicleState) -> Basis:
	var heli := v.type == Defs.V_HELICOPTER
	return Basis(Vector3.UP, v.view_yaw) * Basis(Vector3.RIGHT, -v.tilt_pitch) * Basis(Vector3.BACK, -v.tilt_roll if heli else v.tilt_roll)


## Visee de l'arme montee (lacet, tangage borne) : celle du tireur, ou l'axe du vehicule.
func mounted_gun_aim(v: VehicleState) -> Vector2:
	var gunner := v.occupants[1]
	if gunner >= 0 and world.players[gunner].active and world.players[gunner].alive:
		return Vector2(world.players[gunner].yaw, clampf(world.players[gunner].pitch, GUN_PITCH_MIN, GUN_PITCH_MAX))
	return Vector2(v.view_yaw, 0.0)


## Repere de l'arme montee dans le monde (canon vers -Z) : son pivot suit l'assiette du vehicule,
## elle-meme reste d'aplomb et pointe ou vise le tireur.
func mounted_gun_frame(v: VehicleState) -> Transform3D:
	var aim := mounted_gun_aim(v)
	var pivot := v.view_pos + vehicle_basis(v) * (HELI_GUN_PIVOT if v.type == Defs.V_HELICOPTER else JEEP_GUN_PIVOT)
	return Transform3D(Basis(Vector3.UP, aim.x) * Basis(Vector3.RIGHT, aim.y), pivot)


## Poignets du tireur de la jeep (droit, gauche), juste derriere les poignees de beche de la
## mitrailleuse ; vide pour tout autre joueur (le mitrailleur de porte reste a genoux, bras libres).
func mounted_gun_wrists(p: PlayerState) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if not p.alive or not p.in_vehicle():
		return out
	# Pilote de la motoneige : poignets juste derriere les poignees du guidon.
	var sled := world.vehicles[p.vehicle]
	if sled.type == Defs.V_SNOWMOBILE and p.seat == 0:
		var body := Transform3D(vehicle_basis(sled), sled.view_pos)
		out.append(body * (SNOWMOBILE_GRIP * SNOWMOBILE_SCALE + SNOWMOBILE_GRIP_WRIST))
		out.append(body * (SNOWMOBILE_GRIP * SNOWMOBILE_SCALE * Vector3(-1, 1, 1) + SNOWMOBILE_GRIP_WRIST * Vector3(-1, 1, 1)))
		return out
	if world.equipped_weapon(p) != Defs.W_JEEP_GUN:
		return out
	var frame := mounted_gun_frame(world.vehicles[p.vehicle]) * Transform3D(GUN_AXES, Vector3.ZERO)
	out.append(frame * (MOUNTED_MG_GRIP + SPADE_GRIP_WRIST))
	out.append(frame * (Vector3(MOUNTED_MG_GRIP.x, MOUNTED_MG_GRIP.y, -MOUNTED_MG_GRIP.z) + SPADE_GRIP_WRIST))
	return out


## Rotation des canons du minigun du vehicule (radians).
func barrel_spin(vehicle: int) -> float:
	if vehicle < 0 or vehicle >= _vehicle_parts.size():
		return 0.0
	return float(_vehicle_parts[vehicle].get("barrel_spin", 0.0))


## Bouche de l'arme du joueur : vue subjective, arme du vehicule ou arme tenue par le soldat.
func muzzle_of(p: PlayerState, local_first_person: bool) -> Vector3:
	if local_first_person and game.local:
		return game.local.muzzle_world()
	if p.in_vehicle() and world.equipped_weapon(p) >= Defs.W_JEEP_GUN:
		var v := world.vehicles[p.vehicle]
		return mounted_gun_frame(v) * (GUN_AXES * (MINIGUN_MUZZLE if v.type == Defs.V_HELICOPTER else MOUNTED_MG_MUZZLE))
	return soldiers[p.id].muzzle_world


func _show_shots(p: PlayerState, shots: int, local_first_person: bool) -> void:
	var weapon := world.equipped_weapon(p)
	var def := Defs.weapon(weapon)
	var muzzle := muzzle_of(p, local_first_person)
	var eye := p.view_pos + Vector3(0, p.height() - Defs.EYE_BELOW_TOP, 0)
	# En vue subjective l'eclair est a 60 cm de l'oeil : plus petit, et le traceur part plus loin.
	_flash(muzzle, float(Defs.MUZZLE_FLASH.get(weapon, 1.0)) * ((0.22 if p.in_vehicle() else 0.4) if local_first_person else 1.0))
	if int(def["fire_mode"]) != Defs.FIRE_HITSCAN:
		return
	# Le trajet affiche est recalcule ici (la dispersion exacte n'est pas transmise) : meme cone.
	var spread := deg_to_rad(world.current_spread(p) * 0.5)
	for i in shots * int(def["pellets"]):
		var dir := Defs.forward(p.yaw, p.pitch)
		dir = (dir + Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) * tan(spread) * 0.6).normalized()
		var tr := world.trace(eye, dir, def["range"], p.id, p.vehicle)
		var end: Vector3 = tr["point"]
		_tracer(muzzle + (end - muzzle).normalized() * 3.5 if local_first_person and muzzle.distance_to(end) > 6.0 else muzzle, end)
		if tr["hit"]:
			_impact(tr)


func _tracer(from: Vector3, to: Vector3) -> void:
	var length := from.distance_to(to)
	if length < 2.0:
		return
	var node := MeshInstance3D.new()
	node.mesh = _tracer_mesh
	node.material_override = _tracer_material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_tracers.append({"node": node, "from": from, "dir": (to - from) / length, "length": length, "travel": 0.0})


func _flash(pos: Vector3, size: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.8, 0.45)
	light.light_energy = 2.5 * size
	light.omni_range = 5.0 * size
	light.shadow_enabled = false
	add_child(light)
	light.global_position = pos
	var quad := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.4, 0.4) * size
	quad.mesh = mesh
	var m := _glow_material(Color(1.0, 0.82, 0.5), 5.0)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = _soft_texture()
	m.emission_texture = _soft_texture()
	quad.material_override = m
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	light.add_child(quad)
	_flashes.append({"node": light, "time": 0.06})


func _puff(pos: Vector3, normal: Vector3, color: Color, amount: int, speed: float) -> void:
	var p := _puffs[_next_puff]
	_next_puff = (_next_puff + 1) % _puffs.size()
	p.global_position = pos
	p.direction = normal
	p.color = color
	p.amount = amount
	p.initial_velocity_max = speed
	p.restart()
	p.emitting = true


func _impact(tr: Dictionary) -> void:
	var pos: Vector3 = tr["point"]
	var normal: Vector3 = tr["normal"]
	if int(tr["player"]) >= 0:
		_puff(pos, normal, Color(0.55, 0.05, 0.04, 0.9), 8, 2.0)
	elif int(tr["vehicle"]) >= 0:
		_puff(pos, normal, Color(1.0, 0.8, 0.4, 1.0), 6, 4.0)
	else:
		var ground := normal.y > 0.7
		_puff(pos, normal, Color(0.5, 0.45, 0.36, 0.8) if ground else Color(0.7, 0.7, 0.68, 0.8), 9, 2.6)


func _blast(pos: Vector3, radius: float) -> void:
	var ball := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	ball.mesh = mesh
	var m := _glow_material(Color(1.0, 0.62, 0.22), 6.0)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ball.material_override = m
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ball)
	ball.global_position = pos
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.7, 0.35)
	light.light_energy = 8.0
	light.omni_range = radius * 2.5
	ball.add_child(light)
	_blasts.append({"node": ball, "material": m, "light": light, "time": 0.0, "radius": radius})
	for i in 3:
		_puff(pos + Vector3(_rng.randf_range(-1, 1), 0.3, _rng.randf_range(-1, 1)) * radius * 0.15, Vector3.UP, Color(0.16, 0.15, 0.14, 0.9), 16, 5.0)


func _update_effects(dt: float) -> void:
	var i := _tracers.size() - 1
	while i >= 0:
		var t := _tracers[i]
		t["travel"] += TRACER_SPEED * dt
		var node: MeshInstance3D = t["node"]
		var head := minf(t["travel"], t["length"])
		var tail := maxf(0.0, t["travel"] - TRACER_LENGTH)
		if tail >= t["length"]:
			node.queue_free()
			_tracers.remove_at(i)
		else:
			var dir: Vector3 = t["dir"]
			var mid: Vector3 = t["from"] + dir * ((head + tail) * 0.5)
			var up := Vector3.UP if absf(dir.y) < 0.98 else Vector3.RIGHT
			node.global_transform = Transform3D(Basis.looking_at(dir, up).scaled(Vector3(1, 1, maxf(0.1, head - tail))), mid)
		i -= 1
	i = _flashes.size() - 1
	while i >= 0:
		_flashes[i]["time"] -= dt
		if _flashes[i]["time"] <= 0.0:
			_flashes[i]["node"].queue_free()
			_flashes.remove_at(i)
		i -= 1
	i = _blasts.size() - 1
	while i >= 0:
		var b := _blasts[i]
		b["time"] += dt
		var k: float = b["time"] / 0.45
		if k >= 1.0:
			b["node"].queue_free()
			_blasts.remove_at(i)
		else:
			var node: MeshInstance3D = b["node"]
			node.scale = Vector3.ONE * lerpf(0.6, float(b["radius"]) * 0.9, 1.0 - (1.0 - k) * (1.0 - k))
			(b["material"] as StandardMaterial3D).albedo_color.a = 1.0 - k
			(b["light"] as OmniLight3D).light_energy = 8.0 * (1.0 - k)
		i -= 1


func _on_event(e: Dictionary) -> void:
	match int(e["type"]):
		Defs.EV_EXPLOSION:
			_blast(e["pos"], e["value"])


# ---------------------------------------------------------------------------
# Vehicules
# ---------------------------------------------------------------------------

func _build_vehicle(index: int, v: VehicleState) -> void:
	var root := Node3D.new()
	root.name = "Vehicle%d" % index
	add_child(root)
	# Les modeles de vehicules sont au repere de BattleOfDuty (avant en +Z) : un miroir en z les
	# met au repere de Godot (avant en -Z), conducteur a gauche comme dans le jeu d'origine.
	var body := Node3D.new()
	body.scale = Vector3(1, 1, -1)
	root.add_child(body)
	var parts := {"root": root, "body": body, "type": v.type, "spin": 0.0}
	if v.type == Defs.V_JEEP:
		var model: Node3D = SoldierView.scene("pickup").instantiate()
		body.add_child(model)
		var wheels := []
		for wheel_name: String in ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]:
			var mount := model.get_node_or_null(wheel_name) as Node3D
			if mount:
				var steer := Node3D.new()
				mount.add_child(steer)
				var wheel: Node3D = SoldierView.scene("pickup_wheel").instantiate()
				steer.add_child(wheel)
				wheels.append({"steer": steer, "wheel": wheel, "front": wheel_name.begins_with("wheel_f")})
		parts["wheels"] = wheels
		# Mitrailleuse lourde sur colonne, devant le tireur de la plate-forme arriere.
		_build_mounted_gun(root, parts, "mounted_mg", JEEP_GUN_PIVOT, JEEP_GUN_LIFT / GUN_POST_HEIGHT)
	elif v.type == Defs.V_SNOWMOBILE:
		# Capot peint (blanc d'hiver a peine teinte du camp), chassis et chenille sombres.
		body.scale = Vector3(SNOWMOBILE_SCALE, SNOWMOBILE_SCALE, -SNOWMOBILE_SCALE)
		body.add_child(SoldierView.scene("snowmobile").instantiate())
		var paint := SNOWMOBILE_PAINT.lerp(Defs.TEAM_COLORS[v.team], 0.12) if v.team != Defs.Team.NONE else SNOWMOBILE_PAINT
		_tint(body, paint, paint * 0.55)
		vehicles[index] = root
		_vehicle_parts[index] = parts
		return
	elif v.type == Defs.V_CABLE_CAR:
		# Cabine du telepherique : faite de primitives, suspendue a son chariot (view/cableway_view.gd).
		var cabin := CablewayView.build_cabin(float(world.map.cableway.get("hang", 5.6)), world.map.winter)
		root.add_child(cabin)
		parts["carriage"] = cabin.get_node("Carriage")
		vehicles[index] = root
		_vehicle_parts[index] = parts
		return
	else:
		var model: Node3D = SoldierView.scene("helicopter").instantiate()
		body.add_child(model)
		for rotor_name: String in ["rotor_main", "rotor_tail"]:
			var mount := model.get_node_or_null(rotor_name) as Node3D
			var packed := SoldierView.scene(rotor_name)
			if mount and packed:
				mount.add_child(packed.instantiate())
				parts[rotor_name] = mount
		# Minigun de porte sur une colonne plantee au bord du plancher, devant le tireur a genoux.
		_build_mounted_gun(root, parts, "minigun", HELI_GUN_PIVOT, HELI_GUN_POST)
	# Couleur d'equipe sur la carrosserie
	_tint(body, Defs.TEAM_COLORS[v.team].lerp(Color(0.3, 0.33, 0.28), 0.72) if v.team != Defs.Team.NONE else Color(0.3, 0.33, 0.28))
	vehicles[index] = root
	_vehicle_parts[index] = parts


## Arme montee : une colonne qui ne suit que le lacet de la visee, l'arme qui suit aussi son tangage.
func _build_mounted_gun(root: Node3D, parts: Dictionary, file: String, pivot: Vector3, post_scale: float) -> void:
	var mount := Node3D.new()
	mount.position = pivot
	root.add_child(mount)
	var post := SoldierView.scene("gun_mount")
	if post:
		var column: Node3D = post.instantiate()
		column.basis = GUN_AXES
		column.scale = Vector3(1.0, post_scale, 1.0)
		mount.add_child(column)
	var gun := Node3D.new()
	gun.position = pivot
	root.add_child(gun)
	var model: Node3D = SoldierView.scene(file).instantiate()
	model.basis = GUN_AXES      # canon du fichier (+X) vers l'avant (-Z)
	gun.add_child(model)
	parts["mount"] = mount
	parts["gun"] = gun
	var barrels := SoldierView.scene("minigun_barrels") if file == "minigun" else null
	if barrels:
		var spinner := Node3D.new()
		spinner.position = MINIGUN_BARRELS
		model.add_child(spinner)
		spinner.add_child(barrels.instantiate())
		parts["barrels"] = spinner
		parts["barrel_speed"] = 0.0
		parts["barrel_spin"] = 0.0


## Peint la carrosserie (matiere VehiclePaint) ; `lower` (alpha > 0) : le bas de caisse (VehicleLower).
func _tint(node: Node, color: Color, lower := Color(0, 0, 0, 0)) -> void:
	var mesh := node as MeshInstance3D
	if mesh and mesh.mesh:
		for i in mesh.mesh.get_surface_count():
			var m := mesh.mesh.surface_get_material(i) as StandardMaterial3D
			var low := m != null and m.resource_name == "VehicleLower" and lower.a > 0.0
			if m and (m.resource_name == "VehiclePaint" or low):
				var copy := m.duplicate() as StandardMaterial3D
				copy.albedo_color = Color(lower.r, lower.g, lower.b) if low else color
				mesh.set_surface_override_material(i, copy)
	for child in node.get_children():
		_tint(child, color, lower)


func _update_vehicles(dt: float) -> void:
	for i in Defs.MAX_VEHICLES:
		var v := world.vehicles[i]
		var node := vehicles[i]
		if not v.active:
			if node:
				node.queue_free()
				vehicles[i] = null
				_vehicle_parts[i] = {}
			continue
		if node == null or int(_vehicle_parts[i]["type"]) != v.type:
			if node:
				node.queue_free()
			_build_vehicle(i, v)
			node = vehicles[i]
		var parts := _vehicle_parts[i]
		var heli := v.type == Defs.V_HELICOPTER
		node.position = v.view_pos
		node.basis = vehicle_basis(v)
		if heli:
			parts["spin"] = float(parts["spin"]) + v.rotor * 24.0 * dt
			if parts.has("rotor_main"):
				(parts["rotor_main"] as Node3D).rotation.y = parts["spin"]
			if parts.has("rotor_tail"):
				(parts["rotor_tail"] as Node3D).rotation.x = float(parts["spin"]) * 2.3
		elif v.type == Defs.V_CABLE_CAR:
			# Le chariot s'incline comme le cable (nez vers le haut en montant vers la gare haute).
			(parts["carriage"] as Node3D).basis = Basis(Vector3.RIGHT, atan(Cableway.slope(world.map.cableway, v.view_pos)))
		elif v.type == Defs.V_SNOWMOBILE:
			pass      # ni roues ni rotor
		else:
			var speed := v.vel.dot(Defs.flat_forward(v.view_yaw))
			parts["spin"] = float(parts["spin"]) + speed / 0.452 * dt
			for w: Dictionary in parts["wheels"]:
				if w["front"]:
					(w["steer"] as Node3D).rotation.y = v.steer * 0.5      # dans le repere en miroir : +y = a droite
				(w["wheel"] as Node3D).rotation.x = parts["spin"]
		# Arme montee : elle suit la visee du tireur, ou reste dans l'axe du vehicule. Le tireur
		# local en vue subjective voit a la place celle de sa vue (LocalPlayer).
		if parts.has("gun"):
			var gun: Node3D = parts["gun"]
			var mount: Node3D = parts["mount"]
			var gunner := v.occupants[1]
			var me := game.me()
			var shown := not (me != null and me.alive and gunner == me.id and game.local != null and game.local.first_person)
			gun.visible = shown
			mount.visible = shown
			gun.global_transform = mounted_gun_frame(v)
			mount.global_basis = Basis(Vector3.UP, mounted_gun_aim(v).x)
			# Minigun : les canons prennent de la vitesse pendant le tir, puis ralentissent.
			if parts.has("barrels"):
				var firing := gunner >= 0 and soldiers[gunner].kick() > 0.0
				parts["barrel_speed"] = move_toward(float(parts["barrel_speed"]), 45.0 if firing else 0.0, (150.0 if firing else 25.0) * dt)
				parts["barrel_spin"] = fmod(float(parts["barrel_spin"]) + float(parts["barrel_speed"]) * dt, TAU)
				(parts["barrels"] as Node3D).rotation.x = parts["barrel_spin"]


# ---------------------------------------------------------------------------
# Projectiles, sacs de munitions
# ---------------------------------------------------------------------------

func _update_projectiles() -> void:
	var age := Time.get_ticks_usec() / 1000000.0 - world.snapshot_time
	var lead := (Engine.get_physics_interpolation_fraction() - 1.0) * Defs.TICK_DT if world.authoritative else clampf(age, 0.0, 0.1)
	var used := 0
	for pr in world.projectiles:
		if not pr["active"]:
			continue
		if used >= _projectiles.size():
			var holder := Node3D.new()
			add_child(holder)
			_projectiles.append(holder)
		var node := _projectiles[used]
		used += 1
		var type := int(pr["type"])
		if node.get_meta("type", -1) != type:
			for child in node.get_children():
				child.queue_free()
			var model: Node3D = SoldierView.scene("rocket" if type == 0 else "grenade").instantiate()
			if type == 0:
				model.rotation.y = PI * 0.5
			node.add_child(model)
			node.set_meta("type", type)
		node.visible = true
		var vel: Vector3 = pr["vel"]
		node.position = (pr["pos"] as Vector3) + vel * lead
		if type == 0 and vel.length_squared() > 1.0:
			var dir := vel.normalized()
			node.basis = Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.98 else Vector3.RIGHT)
	for i in range(used, _projectiles.size()):
		_projectiles[i].visible = false


func _update_packs() -> void:
	var used := 0
	for a in world.ammo_packs:
		if not a["active"]:
			continue
		if used >= _packs.size():
			var node := Node3D.new()
			var packed := SoldierView.scene("lmg7_magazine")
			if packed:
				for k in 3:
					var m: Node3D = packed.instantiate()
					m.position = Vector3(0.12 * (k - 1), 0.05, 0.05 * (k % 2))
					m.rotation = Vector3(PI * 0.5, 0.7 * k, 0.0)
					m.scale = Vector3.ONE * 1.6
					node.add_child(m)
			add_child(node)
			_packs.append(node)
		_packs[used].visible = true
		_packs[used].position = a["pos"]
		used += 1
	for i in range(used, _packs.size()):
		_packs[i].visible = false
