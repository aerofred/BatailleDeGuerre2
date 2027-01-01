extends Node3D
## Essais automatiques de la simulation, sans affichage :
##   godot --headless --path game -- --selftest            (tous)
##   godot --headless --path game -- --selftest=ladder     (un seul)
## Chaque essai cree un monde neuf sur le Terrain d'essai et le fait vivre en accelere.

const SPEEDUP := 20

var only := ""
var map_root: Node3D
var map: MapData
var world: World
var failures := 0
var checks := 0


func _ready() -> void:
	Engine.physics_ticks_per_second = 60 * SPEEDUP
	Engine.time_scale = SPEEDUP
	Engine.max_physics_steps_per_frame = 64
	map_root = (load("res://scenes/maps/proving.tscn") as PackedScene).instantiate()
	add_child(map_root)
	map = MapData.from_scene(map_root)
	await steps(3)
	var tests := {"map": test_map, "move": test_move, "fall": test_fall, "ladder": test_ladder, "step": test_step,
		"weapons": test_weapons, "grenade": test_grenade, "knife": test_knife, "vehicles": test_vehicles,
		"snapshot": test_snapshot, "ffa": test_ffa, "tdm": test_tdm, "crew": test_crew,
		"snowmobile": test_snowmobile, "cableway": test_cableway, "bridge": test_bridge}
	for test_name: String in tests:
		if only != "" and only != test_name:
			continue
		var before := failures
		var start := Time.get_ticks_msec()
		await tests[test_name].call()
		print("[%s] %s (%d ms)" % ["OK" if failures == before else "ECHEC", test_name, Time.get_ticks_msec() - start])
		_drop_world()
		await steps(1)
	print("Essais : %d verifications, %d echecs" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("   ECHEC : ", what)


func near(value: float, wanted: float, tolerance: float, what: String) -> void:
	check(absf(value - wanted) <= tolerance, "%s : %.3f (attendu %.3f ± %.3f)" % [what, value, wanted, tolerance])


## Fait avancer le monde de `n` pas.
func steps(n: int) -> void:
	for i in n:
		await get_tree().physics_frame
		if world:
			world.step(Defs.TICK_DT)


func seconds(t: float) -> void:
	await steps(int(round(t * 60.0)))


func _drop_world() -> void:
	if world:
		world.queue_free()
		world = null


func new_world(overrides := {}) -> void:
	_drop_world()
	var s := Defs.default_settings()
	s["mode"] = Defs.MODE_FFA
	s["fill_bots"] = false
	s["vehicles"] = false
	s["players_per_team"] = 16
	s["respawn_delay"] = 1
	s.merge(overrides, true)
	world = World.new()
	add_child(world)
	world.setup(s, map, true, 12345)
	world.nav_map = map_root.nav_map
	world.vehicle_nav_map = map_root.vehicle_nav_map


## Ajoute un humain et le pose, immobile, en `pos` (repere Godot).
func human(pos: Vector3, yaw := 0.0, class_index := 0, team := -1) -> PlayerState:
	var id := world.add_player({"name": "Essai%d" % world.active_count()}, false, team)
	world.select_class(id, class_index)
	await steps(2)
	var p := world.players[id]
	place(p, pos, yaw)
	p.spawn_protection = 0.0
	p.equip_timer = 0.0
	return p


func place(p: PlayerState, pos: Vector3, yaw: float) -> void:
	p.pos = pos
	p.prev_pos = pos
	p.vel = Vector3.ZERO
	p.yaw = yaw
	world._movers[p.id].global_position = pos
	world.set_command(p.id, 0.0, 0.0, yaw, 0.0, 0)


func cmd(p: PlayerState, forward: float, right: float, buttons: int, yaw := NAN, pitch := 0.0, slot := -1) -> void:
	world.set_command(p.id, forward, right, p.cmd_yaw if is_nan(yaw) else yaw, pitch, buttons, slot)


# ---------------------------------------------------------------------------

func test_map() -> void:
	new_world()
	check(map.spawns.size() == 18, "18 points d'apparition (%d)" % map.spawns.size())
	check(map.vehicle_spawns.size() == 4, "4 vehicules")
	check(map.ladders.size() == 6, "6 echelles")
	near(world.floor_below(0.0, 25.0, 50.0), 7.0, 0.01, "toit du batiment central")
	near(world.floor_below(70.0, 0.0, 50.0), 12.0, 0.01, "sommet de la tour")
	near(world.ground_height(56.0, -66.0), 4.5, 0.15, "colline (56, 66 au plan)")
	near(world.ground_height(0.0, 0.0), 0.0, 0.001, "carrefour plat")
	check(not world.line_of_sight(Vector3(20, 1, 0), Vector3(40, 1, 0)), "le mur coupe la vue")
	check(world.line_of_sight(Vector3(0, 1, 0), Vector3(20, 1, 0)), "vue degagee sur la route")
	await steps(3)
	var path := world.find_path(Vector3(-105, 0, 50), Vector3(105, 0, -50), false)
	check(path.size() >= 2, "chemin a pied d'une base a l'autre (%d points)" % path.size())
	var roof := world.find_path(Vector3(20, 0, 25), Vector3(0, 7, 25), false)
	check(roof.size() >= 2 and roof[roof.size() - 1].y > 6.0, "chemin vers le toit par l'echelle")
	var drive := world.find_path(Vector3(-95, 0, 45), Vector3(95, 0, -45), true)
	check(drive.size() >= 2, "itineraire en jeep (%d points)" % drive.size())


func test_move() -> void:
	new_world()
	var p: PlayerState = await human(Vector3(-110, 0, 10), -PI / 2)      # regarde vers +X
	await seconds(0.5)
	check(p.on_ground, "pose au sol")
	var x0 := p.pos.x
	cmd(p, 1.0, 0.0, 0)
	await seconds(2.0)
	var walk := Defs.WALK_SPEED * 0.92      # LMG-7
	near(Vector2(p.vel.x, p.vel.z).length(), walk, 0.05, "vitesse de marche")
	near(p.pos.x - x0, walk * 2.0 - walk * walk / (2.0 * Defs.GROUND_ACCEL), 0.25, "distance parcourue en 2 s")
	cmd(p, 1.0, 0.0, Defs.BTN_SPRINT)
	await seconds(1.0)
	near(p.vel.length(), Defs.SPRINT_SPEED * 0.92, 0.05, "vitesse de course")
	check(p.sprinting, "etat de course")
	cmd(p, 1.0, 0.0, Defs.BTN_CROUCH)
	await seconds(1.0)
	near(p.vel.length(), Defs.CROUCH_SPEED * 0.92, 0.05, "vitesse accroupi")
	near(p.height(), Defs.CROUCH_HEIGHT, 0.001, "hauteur accroupi")
	cmd(p, 1.0, 0.0, Defs.BTN_AIM)
	await seconds(1.0)
	near(p.vel.length(), walk * Defs.AIM_SPEED_FACTOR, 0.05, "vitesse en visee")
	near(p.aim_progress, 1.0, 0.001, "mise en joue terminee")
	# Saut : hauteur v² / 2g
	cmd(p, 0.0, 0.0, 0)
	await seconds(0.5)
	var y0 := p.pos.y
	cmd(p, 0.0, 0.0, Defs.BTN_JUMP)
	var apex := 0.0
	for i in 50:
		await steps(1)
		apex = maxf(apex, p.pos.y - y0)
	near(apex, Defs.JUMP_SPEED * Defs.JUMP_SPEED / (2.0 * Defs.GRAVITY), 0.12, "hauteur du saut")
	check(p.on_ground, "retombe au sol")
	near(p.health, 100.0, 0.01, "un saut ne blesse pas")
	# Un mur arrete le soldat.
	place(p, Vector3(27.0, 0, 0), PI / 2)      # regarde vers -X... le mur est en x = 30 : on lui tourne le dos
	cmd(p, -1.0, 0.0, 0)
	await seconds(1.5)
	check(p.pos.x < 29.0 - Defs.PLAYER_HALF_WIDTH + 0.05, "arrete par le mur (x = %.2f)" % p.pos.x)
	# Colline : on la gravit.
	place(p, Vector3(40, 0, -60), 0.0)
	await seconds(0.3)
	var target := Vector3(56, 0, -66)
	cmd(p, 1.0, 0.0, 0, Defs.yaw_of(target - p.pos))
	await seconds(4.0)
	check(p.pos.y > 3.0, "gravit la colline (y = %.2f)" % p.pos.y)
	# Limites du terrain
	place(p, Vector3(-118, 0, 70), PI / 2)
	cmd(p, 1.0, 0.0, Defs.BTN_SPRINT)
	await seconds(2.0)
	check(p.pos.x >= map.bounds_min.x, "reste dans les limites (x = %.2f)" % p.pos.x)


func test_fall() -> void:
	new_world()
	var p: PlayerState = await human(Vector3(-60, 3.0, 0), 0.0)
	await seconds(1.5)
	near(p.health, 100.0, 0.01, "chute de 3 m sans degats")
	place(p, Vector3(-60, 7.0, 0), 0.0)
	p.on_ground = false
	await seconds(2.0)
	near(p.health, 100.0 - (7.0 - 4.0) / 6.0 * 100.0, 4.0, "chute de 7 m")
	check(p.alive, "survit a 7 m")
	await seconds(5.0)
	near(p.health, 100.0, 0.5, "la vie revient apres 4 s")
	place(p, Vector3(-60, 11.0, 0), 0.0)
	p.on_ground = false
	await seconds(1.5)
	check(not p.alive, "chute de 11 m mortelle")
	check(p.deaths == 1, "la chute compte comme une mort")


func test_ladder() -> void:
	new_world()
	# Echelle du batiment central : pied en (7, 0, -25) au plan, soit z = 25 sous Godot ; normale +X.
	var p: PlayerState = await human(Vector3(9.0, 0, 25), PI / 2)      # regarde vers -X, vers le mur
	await seconds(0.3)
	cmd(p, 1.0, 0.0, 0)
	var climbed := false
	for i in 12 * 60:
		await steps(1)
		climbed = climbed or p.on_ladder
		if p.on_ground and p.pos.y > 6.9:
			break
	await steps(12)      # quelques pas de plus : il quitte le bord du palier
	check(climbed, "s'accroche a l'echelle")
	near(p.pos.y, 7.0, 0.05, "arrive sur le toit")
	check(p.on_ground and not p.on_ladder, "debout sur le toit")
	check(p.pos.x < 7.0, "a pris pied sur le palier (x = %.2f)" % p.pos.x)
	near(p.health, 100.0, 0.01, "pas de degats a l'echelle")
	# Descente : on recule vers le vide, l'echelle retient.
	cmd(p, 0.0, 0.0, 0)
	await seconds(0.3)
	place(p, Vector3(6.6, 7.0, 25), PI / 2)
	cmd(p, -1.0, 0.0, 0)
	var used := false
	for i in 15 * 60:
		await steps(1)
		used = used or p.on_ladder
		if p.on_ground and p.pos.y < 0.1:
			break
	check(used, "descend par l'echelle")
	near(p.pos.y, 0.0, 0.05, "revenu au sol")
	near(p.health, 100.0, 0.01, "descente sans degats")
	# Saut depuis l'echelle
	place(p, Vector3(7.4, 3.0, 25), PI / 2)
	p.on_ground = false
	cmd(p, 1.0, 0.0, 0)
	await seconds(0.5)
	check(p.on_ladder, "accroche en l'air")
	cmd(p, 1.0, 0.0, Defs.BTN_JUMP)
	await steps(3)
	check(not p.on_ladder and p.vel.x > 2.0, "se lache d'un saut")


func test_step() -> void:
	new_world()
	for spec: Array in [[0.5, true], [0.7, false]]:
		var box := StaticBody3D.new()
		box.collision_layer = Defs.L_SOLID
		var shape := CollisionShape3D.new()
		shape.shape = BoxShape3D.new()
		(shape.shape as BoxShape3D).size = Vector3(8, spec[0], 3)
		box.add_child(shape)
		add_child(box)
		box.global_position = Vector3(-98, spec[0] * 0.5, 10)
		await steps(2)
		var p: PlayerState = await human(Vector3(-105, 0, 10), -PI / 2)
		cmd(p, 1.0, 0.0, 0)
		await seconds(1.5)
		if spec[1]:
			near(p.pos.y, spec[0], 0.03, "monte une marche de %.1f m" % spec[0])
		else:
			check(p.pos.y < 0.05 and p.pos.x < -102.0 - Defs.PLAYER_HALF_WIDTH + 0.05, "bute sur %.1f m (x = %.2f, y = %.2f)" % [spec[0], p.pos.x, p.pos.y])
		world.remove_player(p.id)
		box.queue_free()
		await steps(2)


func test_weapons() -> void:
	new_world()
	var a: PlayerState = await human(Vector3(-110, 0, 10), -PI / 2, 0)     # LMG-7, regarde +X
	var b: PlayerState = await human(Vector3(-90, 0, 10), PI / 2, 0)
	await seconds(0.5)
	a.equip_timer = 0.0
	var eye := a.eye_pos()
	var chest := b.chest_pos() - eye
	check(world.trace(eye, chest.normalized(), 100.0, a.id)["player"] == b.id, "le rayon touche le soldat")
	check(int(world.trace(eye, (b.head_center() - eye).normalized(), 100.0, a.id)["zone"]) == Defs.ZONE_HEAD, "zone : tete")
	check(int(world.trace(eye, (b.pos + Vector3(0, 0.3, 0) - eye).normalized(), 100.0, a.id)["zone"]) == Defs.ZONE_LIMB, "zone : jambes")
	# Un tir vise (dispersion 0,35°) a 20 m : 24 points, gilet d'assaut.
	cmd(a, 0.0, 0.0, Defs.BTN_AIM, a.yaw, Defs.pitch_of(chest))
	await seconds(0.4)
	cmd(a, 0.0, 0.0, Defs.BTN_AIM | Defs.BTN_FIRE, a.yaw, Defs.pitch_of(chest))
	await steps(2)
	check(a.w_mag[0] == 39, "une balle partie (%d)" % a.w_mag[0])
	near(b.health, 100.0 - 24.0, 0.01, "degats de la LMG-7 au torse")
	check(a.hit_counter == 1 and b.damage_counter == 1, "compteurs de touche")
	# Cadence : 750 coups par minute = 12,5 par seconde.
	b.health = 10000.0
	await seconds(1.0)
	near(float(39 - a.w_mag[0]), 12.5, 1.01, "cadence de tir sur 1 s")
	cmd(a, 0.0, 0.0, Defs.BTN_RELOAD, a.yaw, 0.0)
	await steps(2)
	check(a.reload_timer > 2.0, "rechargement lance")
	cmd(a, 0.0, 0.0, 0)
	await seconds(2.7)
	check(a.w_mag[0] == 40 and a.w_res[0] < 200, "chargeur plein, reserve entamee (%d / %d)" % [a.w_mag[0], a.w_res[0]])
	# Tir a la tete : x1,6.
	b.health = 100.0
	b.time_since_damage = 0.0
	var head := b.head_center() - a.eye_pos()
	cmd(a, 0.0, 0.0, Defs.BTN_AIM, a.yaw, Defs.pitch_of(head))
	await seconds(0.4)
	cmd(a, 0.0, 0.0, Defs.BTN_AIM | Defs.BTN_FIRE, a.yaw, Defs.pitch_of(head))
	await steps(1)
	cmd(a, 0.0, 0.0, Defs.BTN_AIM, a.yaw, Defs.pitch_of(head))
	await steps(2)
	near(b.health, 100.0 - 24.0 * 1.6, 0.8, "tir a la tete")
	# Pistolet : semi-automatique, une balle par pression.
	cmd(a, 0.0, 0.0, 0, a.yaw, 0.0, 1)
	await seconds(0.6)
	check(a.slot == 1, "pistolet en main")
	cmd(a, 0.0, 0.0, Defs.BTN_FIRE, a.yaw, 0.0, 1)
	await seconds(0.5)
	check(a.w_mag[1] == 6, "semi-automatique : une seule balle (%d)" % a.w_mag[1])
	# Mort : 100 points pour le tireur, sac de munitions au sol, reapparition.
	b.health = 5.0
	cmd(a, 0.0, 0.0, 0, a.yaw, 0.0, 1)
	await steps(2)
	cmd(a, 0.0, 0.0, Defs.BTN_FIRE, a.yaw, Defs.pitch_of(chest), 1)
	await steps(3)
	check(not b.alive and a.kills == 1 and a.score == 100 and b.deaths == 1, "elimination comptee")
	var packs := 0
	for pack in world.ammo_packs:
		packs += 1 if pack["active"] else 0
	check(packs == 1, "sac de munitions lache")
	cmd(a, 0.0, 0.0, 0)
	await seconds(1.5)
	check(b.alive and b.spawn_protection > 0.0, "reapparition protegee")
	# Sac ramasse : un chargeur de plus.
	var reserve := a.w_res[0]
	cmd(a, 1.0, 0.0, 0, -PI / 2)
	await seconds(5.0)
	check(a.w_res[0] == mini(200, reserve + 40), "sac ramasse (%d -> %d)" % [reserve, a.w_res[0]])


func test_grenade() -> void:
	new_world()
	var a: PlayerState = await human(Vector3(-110, 0, 10), -PI / 2, 0)
	var b: PlayerState = await human(Vector3(-98, 0, 10), PI / 2, 0)
	await seconds(0.5)
	var exploded := [0]
	world.event_pushed.connect(func(e: Dictionary) -> void:
		if int(e["type"]) == Defs.EV_EXPLOSION:
			exploded[0] += 1)
	cmd(a, 0.0, 0.0, Defs.BTN_GRENADE, a.yaw, 0.1)
	await steps(2)
	check(a.grenades == 2, "grenade lancee")
	cmd(a, 0.0, 0.0, 0)
	await seconds(2.8)
	check(exploded[0] == 0, "pas d'explosion avant 3 s")
	await seconds(0.5)
	check(exploded[0] == 1, "explosion a 3 s")
	check(b.health < 100.0, "la grenade blesse (%.0f)" % b.health)
	# Roquette : explosion a l'impact, degats de zone.
	world.remove_player(a.id)
	var c: PlayerState = await human(Vector3(-110, 0, 30), -PI / 2, 0)
	c.w_id[0] = Defs.W_ROCKET
	c.w_mag[0] = 1
	var d: PlayerState = await human(Vector3(-85, 0, 30), PI / 2, 0)
	await seconds(0.5)
	cmd(c, 0.0, 0.0, Defs.BTN_AIM, c.yaw, -0.04)
	await seconds(0.4)
	cmd(c, 0.0, 0.0, Defs.BTN_AIM | Defs.BTN_FIRE, c.yaw, -0.04)
	await seconds(1.5)
	check(exploded[0] == 2, "la roquette explose")
	check(d.deaths == 1 and c.kills == 1, "roquette mortelle")


func test_knife() -> void:
	new_world()
	var a: PlayerState = await human(Vector3(-110, 0, 10), -PI / 2, 0)
	var b: PlayerState = await human(Vector3(-108.4, 0, 10), -PI / 2, 0)
	await seconds(0.4)
	cmd(a, 0.0, 0.0, Defs.BTN_MELEE)
	await steps(2)
	check(not b.alive and a.kills == 1, "couteau mortel a portee")
	cmd(a, 0.0, 0.0, 0)


func test_vehicles() -> void:
	new_world({"vehicles": true})
	await steps(2)
	check(world.vehicles[0].active and world.vehicles[0].type == Defs.V_JEEP, "jeep en place")
	check(world.vehicles[2].active and world.vehicles[2].type == Defs.V_HELICOPTER, "helicoptere en place")
	var jeep := world.vehicles[0]      # (-95, 45) sous Godot, cap +X
	var p: PlayerState = await human(jeep.pos + Vector3(0, 0, 2.5), -PI / 2, 0)
	await seconds(0.3)
	check(world.usable_vehicle_near(p) == 0, "jeep a portee")
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	check(p.vehicle == 0 and p.seat == 0, "au volant")
	var x0 := jeep.pos.x
	cmd(p, 1.0, 0.0, 0)
	await seconds(3.0)
	var speed := jeep.vel.length()
	check(speed > 15.0 and jeep.pos.x - x0 > 20.0, "la jeep roule (%.1f m/s, %.1f m)" % [speed, jeep.pos.x - x0])
	cmd(p, 1.0, 1.0, 0)
	var yaw0 := jeep.yaw
	await seconds(1.0)
	check(wrapf(jeep.yaw - yaw0, -PI, PI) < -0.5, "braque a droite")
	cmd(p, -1.0, 0.0, 0)
	await seconds(2.5)
	cmd(p, 0.0, 0.0, 0)
	await seconds(1.0)
	cmd(p, 0.0, 0.0, Defs.BTN_SWITCH_SEAT)
	await steps(2)
	check(p.seat == 1, "passe a la mitrailleuse")
	var mag := jeep.gun_magazine
	cmd(p, 0.0, 0.0, Defs.BTN_FIRE)
	await seconds(0.5)
	check(jeep.gun_magazine < mag, "la mitrailleuse tire")
	cmd(p, 0.0, 0.0, 0)
	await steps(2)
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	check(p.vehicle < 0 and not world.blocked(p.pos, Defs.STAND_HEIGHT), "descend a cote de la jeep")
	await seconds(0.5)
	check(p.on_ground, "pied a terre")
	# Mur : la jeep s'arrete et s'abime.
	cmd(p, 0.0, 0.0, 0)
	jeep.pos = Vector3(22, 0, 0)
	jeep.yaw = -PI / 2
	jeep.vel = Defs.flat_forward(jeep.yaw) * 24.0
	var health := jeep.health
	await seconds(1.5)
	check(jeep.pos.x < 29.0 - 2.0 and jeep.health < health, "le mur arrete la jeep (x = %.1f, vie %.0f)" % [jeep.pos.x, jeep.health])
	# Helicoptere
	var heli := world.vehicles[2]
	place(p, heli.pos + Vector3(0, 0, 3.0), -PI / 2)
	await seconds(0.3)
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	check(p.vehicle == 2 and p.seat == 0, "aux commandes de l'helicoptere")
	cmd(p, 0.0, 0.0, Defs.BTN_JUMP, heli.yaw)
	await seconds(6.0)
	check(heli.pos.y > 15.0 and heli.rotor > 0.99, "decolle (%.1f m)" % heli.pos.y)
	cmd(p, 1.0, 0.0, 0, heli.yaw)
	await seconds(4.0)
	check(Vector2(heli.vel.x, heli.vel.z).length() > 20.0, "avance (%.1f m/s)" % heli.vel.length())
	# Le pilote saute : chute mortelle pour lui, l'appareil descend en autorotation.
	var altitude := heli.pos.y
	cmd(p, 0.0, 0.0, Defs.BTN_USE, heli.yaw)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	await seconds(4.0)
	check(p.deaths == 1, "saut de %.0f m mortel" % altitude)
	check(heli.pos.y < altitude, "autorotation")
	# Destruction : explosion, reapparition apres le delai.
	world.damage_vehicle(0, 10000.0, -1)
	check(not world.vehicles[0].active, "jeep detruite")
	await seconds(31.0)
	check(world.vehicles[0].active, "jeep reapparue apres 30 s")


## Un instantane encode puis decode reproduit l'etat (replique d'un client).
func test_snapshot() -> void:
	new_world({"vehicles": true, "fill_bots": true, "bot_count": 32, "mode": Defs.MODE_TDM, "players_per_team": 16})
	await seconds(12.0)
	var parts := Snapshot.encode(world)
	var replica := World.new()
	add_child(replica)
	replica.setup(world.settings, map, false, 1)
	replica.apply_roster(world.roster_entries())
	for bytes in parts:
		Snapshot.decode(replica, bytes, 1.0)
	var same := true
	for i in Defs.MAX_PLAYERS:
		var a := world.players[i]
		var b := replica.players[i]
		if a.active != b.active:
			same = false
		if not a.active:
			continue
		if a.name != b.name or a.team != b.team or a.alive != b.alive or a.pos.distance_to(b.pos) > 0.01 or a.vehicle != b.vehicle \
				or a.kills != b.kills or a.w_mag[0] != b.w_mag[0] or a.w_id[0] != b.w_id[0] or absf(a.yaw - b.yaw) > 0.001 \
				or a.class_index != b.class_index or a.crouching != b.crouching or absf(ceilf(a.health) - b.health) > 0.01:
			same = false
	check(same, "joueurs identiques apres decodage")
	for i in Defs.MAX_VEHICLES:
		var a := world.vehicles[i]
		var b := replica.vehicles[i]
		check(a.active == b.active and (not a.active or (a.pos.distance_to(b.pos) < 0.01 and a.type == b.type and a.occupants == b.occupants)),
			"vehicule %d identique" % i)
	check(replica.team_scores == world.team_scores and replica.tick == world.tick, "scores et horloge")
	var largest := 0
	for bytes in parts:
		largest = maxi(largest, bytes.size())
	print("   instantane : %d paquets, %d octets au plus, pour %d joueurs" % [parts.size(), largest, world.active_count()])
	check(parts.size() == 2 and largest < 1392, "chaque paquet tient dans un datagramme (1392 octets)")
	replica.queue_free()


func _match_report(duration: float) -> Dictionary:
	var start := {}
	for p in world.players:
		if p.active:
			start[p.id] = p.pos
	var travelled := {}
	var last := start.duplicate()
	var shots := 0
	var shot_seen := {}
	var usec := 0
	for i in int(duration * 60.0):
		await get_tree().physics_frame
		var t0 := Time.get_ticks_usec()
		world.step(Defs.TICK_DT)
		usec += Time.get_ticks_usec() - t0
		if world.ended:
			break
		if i % 30 == 0:
			for p in world.players:
				if p.active and p.alive and last.has(p.id):
					var d: float = p.pos.distance_to(last[p.id])
					if d < 30.0:
						travelled[p.id] = float(travelled.get(p.id, 0.0)) + d
				if p.active:
					last[p.id] = p.pos
					if shot_seen.get(p.id, 0) != p.shot_counter:
						shots += 1
						shot_seen[p.id] = p.shot_counter
	var kills := 0
	var deaths := 0
	var idle := 0
	for p in world.players:
		if p.active:
			kills += p.kills
			deaths += p.deaths
			if float(travelled.get(p.id, 0.0)) < 15.0:
				idle += 1
	return {"kills": kills, "deaths": deaths, "idle": idle, "ms_per_step": usec / 1000.0 / maxf(1.0, world.tick)}


func test_ffa() -> void:
	new_world({"mode": Defs.MODE_FFA, "fill_bots": true, "bot_count": 10, "players_per_team": 10, "respawn_delay": 4, "score_limit": 0})
	var r: Dictionary = await _match_report(120.0)
	print("   chacun pour soi, 10 bots, 120 s : %d eliminations, %d bots peu mobiles, %.2f ms par pas" % [r["kills"], r["idle"], r["ms_per_step"]])
	check(r["kills"] >= 5, "les bots se trouvent et s'eliminent")
	check(r["idle"] <= 1, "les bots se deplacent")
	check(world.active_count() == 10, "10 bots en jeu")


func test_tdm() -> void:
	new_world({"mode": Defs.MODE_TDM, "fill_bots": true, "bot_count": 12, "players_per_team": 6, "respawn_delay": 4, "vehicles": true})
	check(world.count_players(Defs.Team.RED, true, false) == 6 and world.count_players(Defs.Team.BLUE, true, false) == 6, "6 contre 6")
	var r: Dictionary = await _match_report(150.0)
	print("   match par equipe, 12 bots, 150 s : Rouges %d, Bleus %d, %.2f ms par pas" % [world.team_scores[1], world.team_scores[2], r["ms_per_step"]])
	check(world.team_scores[1] + world.team_scores[2] >= 5, "les equipes marquent")
	check(world.team_scores[1] + world.team_scores[2] == r["kills"], "score = eliminations")
	check(r["idle"] <= 1, "les bots se deplacent")
	# Limite de score : la manche se termine et designe le vainqueur.
	world.settings["score_limit"] = world.team_scores[1] + world.team_scores[2] + 3
	world.mode.settings = world.settings
	for i in 240 * 60:
		await steps(1)
		if world.ended:
			break
	check(world.ended and world.winner_team != 0, "fin de manche a la limite de score")
	world.restart()
	await seconds(2.0)
	check(not world.ended and world.team_scores[1] == 0 and world.count_alive(Defs.Team.RED) > 0, "nouvelle manche")


## Un humain au volant de la jeep : les bots allies montent, un bot a la mitrailleuse.
func test_crew() -> void:
	new_world({"mode": Defs.MODE_TDM, "fill_bots": true, "bot_count": 7, "players_per_team": 4, "vehicles": true})
	var jeep := world.vehicles[1]      # jeep des Bleus
	var p: PlayerState = await human(jeep.pos + Vector3(0, 0, 2.5), PI / 2, 0, Defs.Team.BLUE)
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	check(p.vehicle == 1, "l'humain est dans la jeep")
	var aboard := 0
	for i in 20 * 60:
		await steps(1)
		aboard = 0
		for o in jeep.occupants:
			if o >= 0 and world.players[o].is_bot:
				aboard += 1
		if aboard >= 2:
			break
	check(aboard >= 1, "des bots allies montent a bord (%d)" % aboard)
	# L'humain laisse le volant : un bot le prend et conduit.
	cmd(p, 0.0, 0.0, Defs.BTN_SWITCH_SEAT)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	var start := jeep.pos
	var moved := 0.0
	for i in 25 * 60:
		await steps(1)
		moved = maxf(moved, jeep.pos.distance_to(start))
		if not jeep.active or not p.alive:
			break
	check(jeep.occupants[0] < 0 or world.players[jeep.occupants[0]].is_bot or moved > 20.0, "un bot prend le volant")
	check(moved > 20.0, "le bot conduit vers le combat (%.0f m)" % moved)


# ---------------------------------------------------------------------------
# Essais sur d'autres cartes que le Terrain d'essai
# ---------------------------------------------------------------------------

## Change la carte des essais (sans maillage de navigation : ces essais n'en ont pas besoin). Chaque
## essai qui s'en sert remet le Terrain d'essai en place avant de finir.
func use_map(key: String) -> void:
	_drop_world()
	if str(map_root.get_meta("selftest_key", "proving")) == key:
		return
	remove_child(map_root)
	map_root.queue_free()
	await steps(2)
	for entry: Dictionary in Defs.MAPS:
		if entry["key"] == key:
			map_root = (load(entry["scene"]) as PackedScene).instantiate()
	map_root.set_meta("selftest_key", key)
	if key != "proving":
		map_root.set_meta("skip_nav", true)
	add_child(map_root)
	map = MapData.from_scene(map_root)
	await steps(3)


## Conduit un vehicule au sol le long de points de passage : cap sur le suivant, ralentit dans les
## virages. Renvoie {reached, top_speed, min_pitch, time}.
func _drive_along(p: PlayerState, v: VehicleState, points: PackedVector3Array, first: int, last: int, timeout: float) -> Dictionary:
	var target := first
	var out := {"reached": false, "top_speed": 0.0, "min_pitch": 0.0, "time": 0.0, "node": first}
	for i in int(timeout * 60.0):
		var to := points[target] - v.pos
		to.y = 0.0
		if to.length() < 7.0:
			target += 1
			out["node"] = target
			if target > last:
				out["reached"] = true
				break
			continue
		var err := wrapf(Defs.yaw_of(to) - v.yaw, -PI, PI)      # > 0 : le point est a gauche
		var speed := v.vel.dot(Defs.flat_forward(v.yaw))
		var wanted := 26.0 if absf(err) < 0.2 else (14.0 if absf(err) < 0.5 else 7.0)
		cmd(p, 1.0 if speed < wanted else (-1.0 if speed > wanted + 4.0 else 0.0), clampf(-err * 2.5, -1.0, 1.0), 0)
		await steps(1)
		out["top_speed"] = maxf(out["top_speed"], v.vel.length())
		out["min_pitch"] = minf(out["min_pitch"], v.tilt_pitch)
		out["time"] = (i + 1) / 60.0
		if not v.active:
			break
	cmd(p, 0.0, 0.0, 0)
	return out


## Pic Sentinelle : la motoneige. On monte a deux, elle roule, gravit la piste enneigee, s'arrete.
func test_snowmobile() -> void:
	await use_map("summit")
	new_world({"vehicles": true})
	await steps(2)
	var sled := world.vehicles[0]
	var count := 0
	for v in world.vehicles:
		if v.active and v.type == Defs.V_SNOWMOBILE:
			count += 1
	check(count == 6, "six motoneiges sur la carte (%d)" % count)
	check(sled.active and sled.type == Defs.V_SNOWMOBILE, "motoneige en place")
	near(sled.health, 320.0, 0.01, "sante de la motoneige")
	near(sled.pos.y, world.ground_height(sled.pos.x, sled.pos.z), 0.05, "posee sur la neige")
	# On monte : le pilote au guidon, le passager derriere lui.
	var p: PlayerState = await human(sled.pos + Defs.rotate_y(Vector3(-1.7, 0, 0), sled.yaw), sled.yaw)
	await seconds(0.3)
	check(world.usable_vehicle_near(p) == 0, "motoneige a portee")
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	check(p.vehicle == 0 and p.seat == 0, "au guidon")
	check(world.body_pose(p) == Defs.POSE_SEATED, "pilote assis")
	var q: PlayerState = await human(sled.pos + Defs.rotate_y(Vector3(1.7, 0, 0.5), sled.yaw), sled.yaw)
	await seconds(0.3)
	cmd(q, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(q, 0.0, 0.0, 0)
	check(q.vehicle == 0 and q.seat == 1, "passager derriere le pilote")
	near(q.pos.distance_to(sled.pos + Defs.rotate_y(Vector3(0.0, 0.64, 0.72), sled.yaw)), 0.0, 0.01, "passager sur la selle")
	var mag := q.w_mag[0]
	cmd(q, 0.0, 0.0, Defs.BTN_FIRE, sled.yaw + PI / 2)      # sur le cote : le pilote est devant lui
	await seconds(0.5)
	cmd(q, 0.0, 0.0, 0)
	check(q.w_mag[0] < mag, "le passager tire avec son arme (%d -> %d)" % [mag, q.w_mag[0]])
	check(p.alive and p.vehicle == 0 and p.health >= 100.0, "le pilote reste au guidon")
	check(sled.free_seat() < 0 and world.usable_vehicle_near(p) != 0, "deux places, toutes prises")
	# Sur le plat : elle accelere, puis s'arrete toute seule quand on lache les gaz.
	var road := map.road_nodes
	check(road.size() >= 27, "piste du plan (%d points)" % road.size())
	if road.size() < 27:
		await use_map("proving")
		return
	sled.pos = Vector3(road[0].x, world.floor_below(road[0].x, road[0].z, road[0].y + 3.0), road[0].z)
	sled.yaw = Defs.yaw_of(road[1] - road[0])
	sled.vel = Vector3.ZERO
	var start := sled.pos
	cmd(p, 1.0, 0.0, 0)
	await seconds(1.0)
	var speed := sled.vel.length()
	near(speed, 11.0, 0.6, "acceleration de 11 m/s2")
	check(sled.pos.distance_to(start) > 4.0, "la motoneige roule (%.1f m en 1 s)" % sled.pos.distance_to(start))
	cmd(p, 0.0, 0.0, 0)
	await seconds(4.0)
	check(sled.vel.length() < 0.3, "s'arrete quand on lache les gaz (%.2f m/s)" % sled.vel.length())
	# Braquage : a droite, le cap diminue ; elle se couche dans le virage plus que la jeep.
	cmd(p, 1.0, 1.0, 0)
	var yaw0 := sled.yaw
	var lean := 0.0
	for i in 45:
		await steps(1)
		lean = maxf(lean, absf(sled.tilt_roll))
	check(wrapf(sled.yaw - yaw0, -PI, PI) < -0.4, "braque a droite")
	check(lean > 0.1 and lean < 0.45, "se couche dans le virage (%.2f rad)" % lean)
	cmd(p, 0.0, 0.0, 0)
	await seconds(2.0)
	# La piste enneigee, du chalet au sommet : elle la gravit.
	sled.pos = Vector3(road[0].x, world.floor_below(road[0].x, road[0].z, road[0].y + 3.0), road[0].z)
	sled.yaw = Defs.yaw_of(road[1] - road[0])
	sled.vel = Vector3.ZERO
	sled.steer = 0.0
	var climb: Dictionary = await _drive_along(p, sled, road, 1, 8, 40.0)
	check(climb["reached"], "suit la piste jusqu'au 9e point (arrivee au point %d)" % climb["node"])
	check(sled.pos.y > 10.0, "monte la pente de neige (y = %.1f m en %.1f s)" % [sled.pos.y, climb["time"]])
	check(climb["top_speed"] > 20.0 and climb["top_speed"] <= 27.01, "vitesse de pointe %.1f m/s (27 au plus)" % climb["top_speed"])
	check(climb["min_pitch"] < -0.05, "nez en l'air dans la montee (%.2f rad)" % climb["min_pitch"])
	near(sled.health, 320.0, 0.01, "sans accrochage")
	# Freinage dans la pente, puis arret.
	for i in 180:
		var forward_speed := sled.vel.dot(Defs.flat_forward(sled.yaw))
		if forward_speed < 0.5:
			break
		cmd(p, -1.0, 0.0, 0)
		await steps(1)
	cmd(p, 0.0, 0.0, 0)
	await seconds(1.0)
	check(sled.vel.length() < 1.0, "freine et s'arrete dans la pente (%.2f m/s)" % sled.vel.length())
	# Suite de la piste, lacets compris, jusqu'au plateau du sommet.
	var summit: Dictionary = await _drive_along(p, sled, road, 9, road.size() - 1, 120.0)
	check(summit["reached"] and sled.pos.y > 85.0, "atteint le sommet par la piste (point %d, y = %.1f m, %.0f s)" % [summit["node"], sled.pos.y, summit["time"]])
	print("   motoneige : sommet en %.0f s, vie %.0f" % [float(climb["time"]) + float(summit["time"]), sled.health])
	for i in 180:
		if sled.vel.dot(Defs.flat_forward(sled.yaw)) < 0.5:
			break
		cmd(p, -1.0, 0.0, 0)
		await steps(1)
	cmd(p, 0.0, 0.0, 0)
	await seconds(0.5)
	# On descend : le pilote a gauche, le passager ou il y a de la place.
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	cmd(q, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	cmd(q, 0.0, 0.0, 0)
	check(p.vehicle < 0 and q.vehicle < 0, "les deux descendent")
	check(not world.blocked(p.pos, Defs.STAND_HEIGHT) and not world.blocked(q.pos, Defs.STAND_HEIGHT), "a cote de la motoneige")
	await seconds(0.6)
	check(p.on_ground and q.on_ground and p.alive and q.alive, "pied a terre")
	check(sled.occupants[0] < 0 and sled.occupants[1] < 0, "selle libre")
	# Detruite, elle reparait apres 25 s.
	if sled.active:
		world.damage_vehicle(0, 10000.0, -1)
	check(not world.vehicles[0].active, "motoneige detruite")
	await seconds(25.5)
	check(world.vehicles[0].active and world.vehicles[0].type == Defs.V_SNOWMOBILE, "reparait apres 25 s")
	await use_map("proving")


## Pic Sentinelle : le telepherique. Deux cabines en va-et-vient ; un passager monte en bas arrive en haut.
func test_cableway() -> void:
	await use_map("summit")
	new_world()      # sans vehicules : les cabines font partie du decor
	var line: Dictionary = map.cableway
	check(Cableway.exists(line), "la carte a un telepherique")
	if not Cableway.exists(line):
		await use_map("proving")
		return
	near(Cableway.length(line), 278.4958, 0.01, "longueur de la ligne (plan)")
	near(Cableway.trip_time(line), 39.663, 0.01, "duree d'un aller (plan)")
	var low := world.vehicles[6]
	var high := world.vehicles[7]
	check(low.active and low.type == Defs.V_CABLE_CAR and high.active and high.type == Defs.V_CABLE_CAR, "deux cabines")
	check(not world.vehicles[0].active, "sans vehicules : pas de motoneige, mais les cabines")
	check(world.cabin_of(low) == 0 and world.cabin_of(high) == 1, "cabine 0 en bas, cabine 1 en haut")
	var low_dock: Vector3 = map.vehicle_spawns[6]["pos"]
	var high_dock: Vector3 = map.vehicle_spawns[7]["pos"]
	for k in 2:
		var pose := Cableway.cabin_pose(line, k, 0.0)
		near((pose["pos"] as Vector3).distance_to(map.vehicle_spawns[6 + k]["pos"]), 0.0, 0.02, "cabine %d a sa place du plan" % k)
		near(pose["yaw"], map.vehicle_spawns[6 + k]["yaw"], 0.001, "cap de la cabine %d" % k)
		check(pose["docked"] and int(pose["station"]) == k, "cabine %d a quai au depart" % k)
	await steps(2)
	check(low.vel.length() < 0.001 and low.pos.distance_to(low_dock) < 0.02, "a l'arret en gare basse")
	# Le quai, a l'exterieur de la ligne, est au ras du plancher de la cabine.
	var side := -Cableway.cabin_side(0) * (low.half().x + 0.8)
	var quay := low.pos + Defs.rotate_y(Vector3(side, 0, 0), low.yaw)
	quay.y = world.floor_below(quay.x, quay.z, low.pos.y + 1.5)
	near(quay.y, low.pos.y + 0.12, 0.02, "quai au ras du plancher de la cabine")
	var p: PlayerState = await human(quay, low.yaw)
	await seconds(0.3)
	check(p.on_ground and absf(p.pos.y - quay.y) < 0.03, "debout sur le quai (y = %.2f)" % p.pos.y)
	check(world.usable_vehicle_near(p) == 6, "cabine a portee depuis le quai")
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	await steps(2)
	check(p.vehicle == 6, "monte en cabine")
	check(not p.crouching and world.body_pose(p) == Defs.POSE_STANDING, "debout dans la cabine")
	near(p.pos.y, low.pos.y + 0.12, 0.001, "pieds sur le plancher")
	cmd(p, 0.0, 0.0, Defs.BTN_CROUCH)
	await steps(2)
	check(p.crouching and world.body_pose(p) == Defs.POSE_CROUCHING, "s'accroupit derriere les panneaux")
	check(p.head_center().y < low.pos.y + 2.0 * low.half().y, "accroupi, la tete est sous le haut de la caisse")
	cmd(p, 0.0, 0.0, 0)
	await steps(2)
	var mag := p.w_mag[0]
	cmd(p, 0.0, 0.0, Defs.BTN_AIM | Defs.BTN_FIRE, low.yaw, 0.3)
	await seconds(0.5)
	check(p.w_mag[0] < mag and p.aiming, "vise et tire par les baies avec son arme")
	cmd(p, 0.0, 0.0, 0, low.yaw)
	# Depart apres 12 s d'arret : on ne monte plus.
	while world.cable_clock() < Cableway.CABIN_DWELL - 0.1:
		await steps(1)
	check(low.vel.length() < 0.001, "encore a quai a %.1f s" % world.cable_clock())
	await seconds(1.0)
	check(low.vel.length() > 0.3 and high.vel.length() > 0.3, "les deux cabines partent apres 12 s (%.2f m/s)" % low.vel.length())
	var axis: Vector3 = (line["heads"][3] as Vector3) - (line["heads"][0] as Vector3)
	check(low.vel.dot(axis) > 0.0 and high.vel.dot(axis) < 0.0, "l'une part vers le haut, l'autre vers le bas")
	var late: PlayerState = await human(quay, low.yaw)
	await seconds(0.2)
	check(Defs.dist_xz(late.pos, low.pos) < 3.4 and world.usable_vehicle_near(late) < 0, "on ne monte pas dans une cabine en marche")
	world.remove_player(late.id)
	# En ligne : vitesse de croisiere, croisement a mi-parcours, le passager suit, rien ne touche le relief.
	var trip := Cableway.trip_time(line)
	var top_speed := 0.0
	var clearance := 1e9
	while world.cable_clock() < Cableway.CABIN_DWELL + trip * 0.5:
		await steps(1)
		top_speed = maxf(top_speed, low.vel.length())
		for cabin: VehicleState in [low, high]:
			clearance = minf(clearance, cabin.pos.y - world.ground_height(cabin.pos.x, cabin.pos.z))
	# 9 m/s le long de la corde des portees : un peu plus ou un peu moins sur le cable, qui pend.
	near(top_speed, Cableway.CABIN_SPEED, 0.4, "vitesse de croisiere")
	near(Defs.dist_xz(low.pos, high.pos), 2.0 * float(line["side"]), 0.2, "croisement a mi-ligne, d'un cable a l'autre")
	near(low.pos.y, high.pos.y, 0.2, "a la meme hauteur au croisement")
	check(p.vehicle == 6 and p.alive and p.pos.distance_to(low.seat_pos(p.seat, p.yaw)) < 0.01, "le passager suit la cabine (y = %.1f)" % p.pos.y)
	check(p.vel.distance_to(low.vel) < 0.001 and low.vel.length() > 8.5, "le passager a la vitesse de la cabine (%.2f m/s)" % p.vel.length())
	# Arrivee a l'autre gare.
	var arrive := Cableway.CABIN_DWELL + trip
	while world.cable_clock() < arrive + 0.3:
		await steps(1)
		for cabin: VehicleState in [low, high]:
			clearance = minf(clearance, cabin.pos.y - world.ground_height(cabin.pos.x, cabin.pos.z))
	check(clearance > 0.3, "les cabines passent au-dessus du relief (garde au sol mini %.2f m)" % clearance)
	check(low.vel.length() < 0.001 and high.vel.length() < 0.001, "les deux cabines a l'arret apres %.1f s de trajet" % trip)
	near(low.pos.y, high_dock.y, 0.03, "cabine 0 au niveau du quai de la gare haute")
	near(Defs.dist_xz(low.pos, high_dock), 2.0 * float(line["side"]), 0.05, "a cote de la place de l'autre cabine")
	near(high.pos.y, low_dock.y, 0.03, "cabine 1 au niveau du quai de la gare basse")
	check(p.vehicle == 6 and p.alive and p.health >= 100.0, "le passager monte en bas arrive en haut")
	near(p.pos.y, high_dock.y + 0.12, 0.01, "a la hauteur de la gare haute")
	cmd(p, 0.0, 0.0, Defs.BTN_USE, low.yaw)
	await steps(2)
	cmd(p, 0.0, 0.0, 0, low.yaw)
	check(p.vehicle < 0, "descend de la cabine")
	var off_line := absf(Defs.flat_right(Defs.yaw_of(axis)).dot(p.pos - (line["heads"][0] as Vector3)))
	check(off_line > float(line["side"]) + low.half().x, "du cote du quai, a l'exterieur de la ligne (%.2f m de l'axe)" % off_line)
	await seconds(0.6)
	check(p.on_ground and p.alive and p.health >= 100.0, "debout, indemne")
	near(p.pos.y, high_dock.y + 0.12, 0.05, "sur le quai de la gare haute")
	# La cabine attend 12 s, puis repart ; un cycle plus tard, tout le monde est revenu a sa place.
	while world.cable_clock() < arrive + Cableway.CABIN_DWELL - 0.2:
		await steps(1)
	check(low.vel.length() < 0.001, "attend 12 s en gare haute")
	await seconds(1.5)
	check(low.vel.length() > 0.3 and low.vel.dot(axis) < 0.0 and high.vel.dot(axis) > 0.0, "repart dans l'autre sens")
	var cycle := Cableway.cycle_time(line)
	while world.cable_clock() < cycle + 0.3:
		await steps(1)
	near(low.pos.distance_to(low_dock), 0.0, 0.02, "cabine 0 revenue en gare basse apres un cycle (%.1f s)" % cycle)
	near(high.pos.distance_to(high_dock), 0.0, 0.02, "cabine 1 revenue en gare haute")
	# La caisse basse cache, les baies laissent voir.
	var right := Defs.flat_right(low.yaw)
	check(world.cabin_hides(low.pos + right * 4.0 + Vector3(0, 0.7, 0), low.pos - right * 4.0 + Vector3(0, 0.7, 0)), "la caisse basse cache ce qui est derriere")
	check(not world.cabin_hides(low.pos + right * 4.0 + Vector3(0, 1.9, 0), low.pos - right * 4.0 + Vector3(0, 1.9, 0)), "les baies laissent voir")
	# Replique d'un client : type et position des cabines.
	while world.cable_clock() < cycle + Cableway.CABIN_DWELL + 5.0:
		await steps(1)
	var replica := World.new()
	add_child(replica)
	replica.setup(world.settings, map, false, 1)
	for bytes in Snapshot.encode(world):
		Snapshot.decode(replica, bytes, 1.0)
	for k in [6, 7]:
		var a := world.vehicles[k]
		var b := replica.vehicles[k]
		check(b.active and b.type == Defs.V_CABLE_CAR and a.pos.distance_to(b.pos) < 0.01 and a.vel.distance_to(b.vel) < 0.01 and absf(a.yaw - b.yaw) < 0.001,
			"cabine %d repliquee (%s)" % [k - 6, b.pos.snapped(Vector3.ONE * 0.01)])
	replica.queue_free()
	# Detruite en ligne, une cabine reparait a quai : elle attend l'arret de son horaire.
	world.damage_vehicle(6, 10000.0, -1)
	check(not world.vehicles[6].active, "cabine detruite en ligne")
	var destroyed := world.cable_clock()
	var back := -1.0
	for i in 120 * 60:
		await steps(1)
		if world.vehicles[6].active:
			back = world.cable_clock()
			break
	check(back - destroyed >= 30.0, "reparait au plus tot apres 30 s (%.1f s)" % (back - destroyed))
	check(back > 0.0 and world.vehicles[6].vel.length() < 0.001 and Cableway.cabin_pose(line, 0, back)["docked"], "reparait a quai, a l'arret")
	await use_map("proving")


## Val de Corre : une jeep traverse le pont (tablier de x = -106 a -54, z = 0) dans les deux sens.
func test_bridge() -> void:
	await use_map("valley")
	new_world({"vehicles": true})
	await steps(2)
	var index := -1
	for i in Defs.MAX_VEHICLES:
		var v := world.vehicles[i]
		if v.active and v.type == Defs.V_JEEP and Defs.dist_xz(v.pos, Vector3(-124, 0, -8)) < 4.0:
			index = i
	check(index >= 0, "une jeep attend pres du pont")
	if index < 0:
		await use_map("proving")
		return
	var jeep := world.vehicles[index]
	var p: PlayerState = await human(jeep.pos + Defs.rotate_y(Vector3(-2.0, 0, 0), jeep.yaw), jeep.yaw)
	await seconds(0.3)
	cmd(p, 0.0, 0.0, Defs.BTN_USE)
	await steps(2)
	cmd(p, 0.0, 0.0, 0)
	check(p.vehicle == index and p.seat == 0, "au volant")
	near(world.floor_below(-80.0, 0.0, 3.0), 0.0, 0.02, "tablier du pont au niveau de la route")
	check(world.ground_height(-80.0, 0.0) < -5.0, "la gorge est sous le pont (%.1f m)" % world.ground_height(-80.0, 0.0))
	# Aller (vers +x) puis retour, a fond ; puis au pas.
	for run: Array in [[-122.0, -PI / 2, 1.0, 1.0, "aller"], [-38.0, PI / 2, -1.0, 1.0, "retour"], [-112.0, -PI / 2, 1.0, 0.25, "au pas"]]:
		var dir: float = run[2]
		jeep.pos = Vector3(run[0], world.floor_below(run[0], 0.0, 3.0), 0.0)
		jeep.yaw = run[1]
		jeep.vel = Vector3.ZERO
		jeep.steer = 0.0
		var lowest := 1e9
		var over_river := NAN
		var tilt := 0.0
		for i in 40 * 60:
			# Au pas : les gaz par a-coups, autour de 4 m/s.
			var slow: bool = run[3] < 1.0 and jeep.vel.length() > 4.0
			cmd(p, 0.0 if slow else 1.0, 0.0, 0, jeep.yaw)
			await steps(1)
			lowest = minf(lowest, jeep.pos.y)
			tilt = maxf(tilt, maxf(absf(jeep.tilt_pitch), absf(jeep.tilt_roll)))
			if absf(jeep.pos.x + 80.0) < 0.5:
				over_river = jeep.pos.y
			if (jeep.pos.x + 80.0) * dir > 38.0 or not jeep.active:
				break
		check(jeep.active and (jeep.pos.x + 80.0) * dir > 38.0, "%s : la jeep traverse le pont (x = %.1f)" % [run[4], jeep.pos.x])
		near(over_river, 0.0, 0.05, "%s : sur le tablier au-dessus de la riviere" % run[4])
		check(lowest > -0.3, "%s : ne tombe pas dans la gorge (y mini %.2f)" % [run[4], lowest])
		check(tilt < 0.12, "%s : reste a plat (assiette maxi %.2f rad)" % [run[4], tilt])
		near(jeep.pos.z, 0.0, 0.5, "%s : reste dans l'axe" % run[4])
		near(jeep.health, 600.0, 0.01, "%s : sans degats" % run[4])
		cmd(p, 0.0, 0.0, 0, jeep.yaw)
	check(p.alive and p.vehicle == index, "le conducteur est toujours au volant")
	await use_map("proving")
