extends Node
## Essais des modes de jeu (`--modetest[=nom]`) : capture du drapeau, assaut, survie, et les trois missions.
## Les regles sont verifiees une a une (un humain simule tient Utiliser, porte les documents, donne des
## ordres), puis des bots jouent seuls en accelere et l'on regarde jusqu'ou ils vont.

const SPEEDUP := 8

var only := ""
var failures := 0
var checks := 0
var world: World
var map_root: Node3D
var map: MapData
var events: Array = []


func _ready() -> void:
	Engine.physics_ticks_per_second = 60 * SPEEDUP
	Engine.time_scale = SPEEDUP
	Engine.max_physics_steps_per_frame = 64
	var tests := {"ctf": _test_ctf, "assault": _test_assault, "survival": _test_survival, "rules": _test_mission_rules,
		"reach": _test_reach,
		"harbor": _test_raid.bind(Defs.MAP_HARBOR), "summit": _test_raid.bind(Defs.MAP_SUMMIT), "valley": _test_valley}
	for key: String in tests:
		if only != "" and only != key:
			continue
		var start := Time.get_ticks_msec()
		var before := failures
		print("== ", key)
		await (tests[key] as Callable).call()
		await _close()
		print("[%s] %s (%d ms)" % ["OK" if failures == before else "ECHEC", key, Time.get_ticks_msec() - start])
	print("Modes : %d verifications, %d echecs" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)


func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("   ECHEC : ", text)


func steps(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func seconds(t: float) -> void:
	await steps(roundi(t * 60.0))


func _physics_process(_delta: float) -> void:
	if world:
		world.step(1.0 / 60.0)


func _open(map_index: int, mode: int, changes := {}) -> void:
	var entry: Dictionary = Defs.MAPS[map_index]
	map_root = (load(entry["scene"]) as PackedScene).instantiate()
	add_child(map_root)
	map = MapData.from_scene(map_root)
	await steps(3)
	var s := Defs.default_settings()
	s["mode"] = mode
	s["map"] = map_index
	Defs.mode_defaults(s)
	s["map"] = map_index
	s["bot_skill"] = Defs.SKILL_HARDENED
	for key: String in changes:
		s[key] = changes[key]
	events.clear()
	var w := World.new()
	add_child(w)
	w.event_pushed.connect(func(e: Dictionary) -> void:
		if int(e["type"]) == Defs.EV_KILL:
			e["victim_team"] = w.players[int(e["b"])].team
		events.append(e))
	w.setup(s, map, true, 4242)
	w.nav_map = map_root.nav_map
	w.vehicle_nav_map = map_root.vehicle_nav_map
	# Le serveur de navigation prend les maillages en compte entre deux images : on attend qu'il reponde.
	var a: Vector3 = map.spawns[0]["pos"] if map.spawns.size() > 1 else Vector3.ZERO
	var b: Vector3 = map.spawns[1]["pos"] if map.spawns.size() > 1 else Vector3.ZERO
	if map.has_mission():
		a = map.mission["fob"]
		b = map.mission["lz"]
	a.y = w.floor_below(a.x, a.z, a.y + 0.5)
	b.y = w.floor_below(b.x, b.z, b.y + 0.5)
	var wait_start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - wait_start < 20000:
		if not w.find_path(a, b, false).is_empty():
			break
		await get_tree().process_frame
	world = w


func _close() -> void:
	if world:
		var w := world
		world = null
		w.queue_free()
	if map_root:
		map_root.queue_free()
		map_root = null
	await steps(3)


func _count(type: int) -> int:
	var n := 0
	for e: Dictionary in events:
		if int(e["type"]) == type:
			n += 1
	return n


## Un humain simule : il apparait, et l'essai le place et lui fait tenir des boutons.
func _human(name := "Essai") -> PlayerState:
	var profile := Defs.default_profile()
	profile["name"] = name
	var id := world.add_player(profile, false)
	world.select_class(id, 0)
	return world.players[id]


func _put(p: PlayerState, at: Vector3, buttons := 0, yaw := 0.0) -> void:
	at.y = world.floor_below(at.x, at.z, at.y + 0.5)
	p.pos = at
	p.prev_pos = at
	p.vel = Vector3.ZERO
	world._movers[p.id].global_position = at
	world._movers[p.id].velocity = Vector3.ZERO
	p.spawn_hold = 0.0
	p.spawn_protection = 30.0
	world.set_command(p.id, 0.0, 0.0, yaw, 0.0, buttons)


func _team_summary() -> String:
	return "Rouges %d · Bleus %d" % [world.team_scores[Defs.Team.RED], world.team_scores[Defs.Team.BLUE]]


# ---------------------------------------------------------------------------

func _test_ctf() -> void:
	await _open(0, Defs.MODE_CTF, {"players_per_team": 6, "bot_count": 12, "time_limit": 0, "score_limit": 0, "vehicles": false})
	await seconds(1.0)
	check(world.count_players(Defs.Team.RED, true, false) == 6 and world.count_players(Defs.Team.BLUE, true, false) == 6, "six bots par camp")
	check(world.flags[Defs.Team.RED]["at_home"] and world.flags[Defs.Team.BLUE]["at_home"], "drapeaux a la base au depart")
	# Regles : un Bleu sur le drapeau Rouge le prend ; rentre a sa base, il marque.
	var h := _human()
	await seconds(0.3)
	var other := Defs.Team.RED if h.team == Defs.Team.BLUE else Defs.Team.BLUE
	_put(h, world.flags[other]["home"])
	await steps(3)
	check(int(world.flags[other]["carrier"]) == h.id, "le drapeau adverse est pris en marchant dessus")
	_put(h, world.flags[h.team]["home"])
	await steps(3)
	check(world.team_scores[h.team] == 1 and world.flags[other]["at_home"], "capture en rentrant a sa base (%s)" % _team_summary())
	check(h.score >= 350, "points du porteur (%d)" % h.score)
	# Porteur abattu : le drapeau tombe, puis revient seul.
	_put(h, world.flags[other]["home"])
	await steps(3)
	var mid: Vector3 = (world.flags[other]["home"] + world.flags[h.team]["home"]) * 0.5 + Vector3(0, 0, 30)
	_put(h, mid)
	await steps(2)
	world.kill_player(h.id, -1, Defs.W_NONE, false)
	await steps(2)
	check(int(world.flags[other]["carrier"]) < 0 and not world.flags[other]["at_home"], "drapeau a terre quand le porteur tombe")
	world.remove_player(h.id)
	# Les bots jouent seuls trois minutes.
	var taken_before := _count(Defs.EV_FLAG_TAKEN)
	await seconds(180.0)
	var taken := _count(Defs.EV_FLAG_TAKEN) - taken_before
	print("   bots seuls, 3 min : %d prises de drapeau, %d captures, %d retours (%s)" % [taken, _count(Defs.EV_FLAG_CAPTURED) - 1,
		_count(Defs.EV_FLAG_RETURNED), _team_summary()])
	check(taken > 0, "les bots prennent le drapeau")


func _test_assault() -> void:
	await _open(1, Defs.MODE_ASSAULT, {"players_per_team": 6, "bot_count": 12, "time_limit": 300, "vehicles": false})
	await seconds(1.0)
	check(world.checkpoints.size() >= 2, "points de passage de la carte (%d)" % world.checkpoints.size())
	if world.checkpoints.is_empty():
		return
	# Regle : un attaquant seul dans la zone la prend en `assault_hold` secondes ; il reapparait ensuite au front.
	var h := _human()
	await seconds(0.3)
	check(h.team == Defs.ASSAULT_ATTACKERS, "l'humain attaque (Bleus)")
	var cp: Vector3 = world.checkpoints[0]["pos"]
	var time_before := world.time_remaining
	for i in 11 * 60:
		if world.active_checkpoint > 0:
			break
		_put(h, cp)
		await steps(1)
	check(world.active_checkpoint == 1 and world.checkpoints[0]["captured"], "premier point pris en le tenant 10 s")
	check(world.time_remaining > time_before + 60.0, "temps bonus a la prise")
	var sp := world.mode.choose_spawn(h)
	check(Defs.dist_xz(sp["pos"], cp) <= 8.5, "les attaquants reapparaissent au point pris")
	world.remove_player(h.id)
	await seconds(240.0)
	print("   bots seuls : %d points pris sur %d, fin de partie %s" % [world.active_checkpoint, world.checkpoints.size(),
		("gagnee par les %s" % ("Bleus" if world.winner_team == Defs.Team.BLUE else "Rouges")) if world.ended else "pas encore"])
	check(world.ended or world.active_checkpoint >= 1, "la partie avance")


func _test_survival() -> void:
	await _open(0, Defs.MODE_SURVIVAL, {"players_per_team": 6, "bot_count": 6, "survival_waves": 3, "vehicles": false})
	await seconds(1.0)
	check(world.count_players(Defs.Team.BLUE, true, false) == 6 and world.count_players(Defs.Team.RED, true, false) == 0,
		"six defenseurs, pas encore d'ennemi")
	check(world.wave == 0 and world.intermission > 0.0, "pause avant la premiere vague")
	await seconds(9.0)
	check(world.wave == 1 and world.count_players(Defs.Team.RED, true, false) == 3, "premiere vague : trois ennemis (%d)" % world.count_players(Defs.Team.RED, true, false))
	var t := 0.0
	while t < 420.0 and not world.ended:
		await seconds(5.0)
		t += 5.0
	print("   vague %d, %d vagues repoussees, fin : %s (%d s)" % [world.wave, _count(Defs.EV_WAVE_CLEARED),
		("victoire des %s" % ("defenseurs" if world.winner_team == Defs.Team.BLUE else "vagues")) if world.ended else "non", int(t) + 10])
	check(_count(Defs.EV_WAVE_CLEARED) >= 1, "au moins une vague repoussee")
	check(world.ended, "la partie se termine")


## Regles des missions, verifiees a la main sur les Quais : cibles, documents, ordres, nuit, noyade.
func _test_mission_rules() -> void:
	await _open(Defs.MAP_HARBOR, Defs.MODE_MISSION, {"players_per_team": 4, "bot_count": 3})
	var ms := world.mission
	check(ms.active() and ms.scenario == MissionState.SCENARIO_HARBOR, "mission des Quais active")
	check(ms.targets.size() == 7, "sept cibles (courant, manifeste, trois portes, deux charges) : %d" % ms.targets.size())
	check(ms.status(MissionState.POWER) == MissionState.ACTIVE and ms.status(MissionState.LOOKOUT) == MissionState.ACTIVE
		and ms.status(MissionState.CARGO) == MissionState.LOCKED, "deux objectifs ouverts au depart")
	var h := _human()
	world.squad_leader = h.id
	await seconds(0.5)
	check(h.alive and h.team == Defs.MISSION_SQUAD, "l'humain est dans l'escouade")
	check(h.w_id[1] == Defs.W_SAP9SD, "pistolet a silencieux pour le raid")
	var fob: Vector3 = map.mission["fob"]
	check(Defs.dist_xz(h.pos, fob) < 8.0, "apparition au point de depart (%.1f m)" % Defs.dist_xz(h.pos, fob))
	var reds := world.count_players(Defs.Team.RED, true, false)
	check(reds >= 12, "garnison en place (%d gardes)" % reds)
	check(world.count_players(Defs.Team.BLUE, true, false) == 3, "trois bots dans l'escouade")
	check(ms.leader == h.id and ms.order == MissionState.ORDER_FOLLOW and ms.hold_fire, "chef : suivez-moi, ne tirez pas")
	check(not ms.alarm, "pas d'alerte au depart")
	# Ordres
	var bot: PlayerState
	for p in world.players:
		if p.active and p.is_bot and p.team == Defs.MISSION_SQUAD and p.alive:
			bot = p
			break
	check(bot != null, "un bot de l'escouade est la")
	if bot:
		var o := world.mode.bot_objective(bot)
		check(o.unaware and o.no_chase, "en file derriere le chef, sans tirer")
		check(world.order_squad(h.id, MissionState.ORDER_HOLD, Vector3.ZERO, -1), "ordre « tenez la position » accepte")
		o = world.mode.bot_objective(bot)
		check(Defs.dist_xz(o.position, bot.pos) < 0.5, "il tient la ou il est")
		check(world.order_squad(h.id, MissionState.ORDER_MOVE, fob + Vector3(-10, 0, 6), -1), "ordre « allez la » accepte")
		o = world.mode.bot_objective(bot)
		check(Defs.dist_xz(o.position, fob + Vector3(-10, 0, 6)) < 2.5, "il va au point montre")
		check(not world.order_squad(h.id, MissionState.ORDER_ELIMINATE, Vector3.ZERO, bot.id), "« eliminez » refuse sur un allie")
		check(not world.order_squad(bot.id, MissionState.ORDER_HOLD, Vector3.ZERO, -1), "seul le chef commande")
		check(world.set_squad_hold_fire(h.id, false) and not ms.hold_fire, "tir libre")
		world.set_squad_hold_fire(h.id, true)
		world.order_squad(h.id, MissionState.ORDER_HOLD, Vector3.ZERO, -1)
	check(_count(Defs.EV_SQUAD_ORDER) >= 3, "les ordres sont annonces")
	# Nuit : un garde ne voit pas un homme dans l'ombre a 30 m, il le voit sous un projecteur.
	check(map.night and not map.lights.is_empty(), "carte de nuit, avec ses lumieres (%d)" % map.lights.size())
	var lit := Vector3.ZERO
	var best := 0.0
	var dark := Vector3.ZERO
	var darkest := 1e9
	for x in range(-60, 61, 6):
		for z in range(-50, 51, 6):
			var at := Vector3(x, 0.0, z)
			at.y = world.floor_below(at.x, at.z, 3.0) + 1.1
			if map.under_water(at) or at.y > 3.0:
				continue
			var l := world.light_at(at)
			if l > best:
				best = l
				lit = at
			if l < darkest:
				darkest = l
				dark = at
	print("   lumiere : %.2f au plus clair %s, %.3f au plus sombre %s" % [best, lit, darkest, dark])
	check(best > Defs.STEALTH_SPOT_LIGHT * 2.0, "un endroit eclaire sur le quai")
	check(darkest < Defs.STEALTH_SPOT_LIGHT, "un endroit dans l'ombre")
	check(world.night_vision_available(h), "lunettes de vision nocturne disponibles")
	world.set_command(h.id, 0, 0, 0, 0, Defs.BTN_NIGHT_VISION)
	await steps(2)
	check(h.night_vision, "elles se baissent")
	world.set_command(h.id, 0, 0, 0, 0, 0)
	# Courant : tenir Utiliser 6 s au transformateur.
	var power: Vector3 = ms.targets[RaidMission.POWER_TARGET]["pos"]
	_put(h, power + Vector3(0.6, 0, 0), Defs.BTN_USE)
	check(world.mission_target_near(h) == RaidMission.POWER_TARGET, "la cible est a portee de main")
	for i in 7 * 60:
		if ms.status(MissionState.POWER) == MissionState.DONE:
			break
		_put(h, power + Vector3(0.6, 0, 0), Defs.BTN_USE)
		await steps(1)
	check(ms.status(MissionState.POWER) == MissionState.DONE, "courant coupe en tenant Utiliser")
	check(world.port_power_cut(), "les lumieres du reseau sont eteintes")
	check(h.score >= 300, "300 points a qui remplit l'objectif")
	check(not ms.alarm, "couper le courant ne donne pas l'alerte")
	# Guetteur abattu : l'objectif suivant s'ouvre.
	for p in world.players:
		if p.active and p.team == Defs.Team.RED and (world.mode as RaidMission).unit[p.id] == RaidMission.LOOKOUT_UNIT:
			world.kill_player(p.id, h.id, Defs.W_SAP9SD, true)
	await steps(3)
	check(ms.status(MissionState.LOOKOUT) == MissionState.DONE and ms.status(MissionState.CARGO) == MissionState.ACTIVE, "guetteur abattu : la cargaison s'ouvre")
	# Cargaison : on fouille les portes jusqu'a celle des armes.
	for k in range(RaidMission.CARGO_FIRST, RaidMission.ENGINE_TARGET):
		if ms.status(MissionState.CARGO) == MissionState.DONE:
			break
		var door: Vector3 = ms.targets[k]["pos"]
		for i in 5 * 60:
			if ms.targets[k]["done"]:
				break
			_put(h, door, Defs.BTN_USE)
			await steps(1)
	check(ms.status(MissionState.CARGO) == MissionState.DONE and ms.status(MissionState.SABOTAGE) == MissionState.ACTIVE, "conteneur d'armes trouve")
	# Sabotage : deux charges, compte a rebours, explosion.
	for k in [RaidMission.ENGINE_TARGET, RaidMission.ARMS_TARGET]:
		var at: Vector3 = ms.targets[k]["pos"]
		for i in 9 * 60:
			if ms.targets[k]["done"]:
				break
			_put(h, at, Defs.BTN_USE)
			await steps(1)
	await steps(3)
	check(ms.detonation > 0.0, "charges posees : compte a rebours (%.1f s)" % ms.detonation)
	check(_count(Defs.EV_CHARGE_PLANTED) == 2, "deux charges annoncees")
	_put(h, map.mission["shelter"])
	for i in 16 * 60:
		if ms.status(MissionState.SABOTAGE) == MissionState.DONE:
			break
		_put(h, map.mission["shelter"])
		await steps(1)
	check(ms.status(MissionState.SABOTAGE) == MissionState.DONE and ms.alarm, "explosion : sabotage fait, alerte donnee")
	check(not ms.hold_fire, "a l'alerte, l'escouade passe au tir libre")
	# Manifeste : on le prend, on tombe (il reste au sol), on le reprend, on le rapporte.
	var manifest: Vector3 = ms.targets[RaidMission.MANIFEST_TARGET]["pos"]
	for i in 4 * 60:
		if ms.intel == MissionState.INTEL_CARRIED:
			break
		_put(h, manifest, Defs.BTN_USE)
		await steps(1)
	check(ms.intel == MissionState.INTEL_CARRIED and ms.intel_carrier == h.id, "manifeste pris")
	world.kill_player(h.id, -1, Defs.W_NONE, false)
	await steps(2)
	check(ms.intel == MissionState.INTEL_DROPPED, "porteur tombe : le manifeste reste au sol")
	for i in 8 * 60:
		if h.alive:
			break
		await steps(1)
	check(h.alive, "l'humain reapparait")
	check(Defs.dist_xz(h.pos, map.mission["rally"][MissionState.SABOTAGE]) < 8.0, "au ralliement du dernier objectif rempli")
	_put(h, ms.intel_pos)
	await steps(3)
	check(ms.intel == MissionState.INTEL_CARRIED, "manifeste repris en marchant dessus")
	_put(h, map.mission["intel_drop"])
	await steps(3)
	check(ms.status(MissionState.MANIFEST) == MissionState.DONE and ms.status(MissionState.RAID_EXTRACTION) == MissionState.ACTIVE, "manifeste livre")
	# Extraction : tenir la zone 90 s, trois vagues.
	var lz: Vector3 = map.mission["lz"]
	for i in 95 * 60:
		if world.ended:
			break
		_put(h, lz)
		h.health = Defs.MAX_HEALTH
		await steps(1)
	check(world.ended and world.winner_team == Defs.MISSION_SQUAD, "zone tenue 90 s : mission accomplie")
	check(ms.wave == 3, "trois vagues (%d)" % ms.wave)
	check(ms.completed() == 6 and world.team_scores[Defs.MISSION_SQUAD] == 6, "six objectifs remplis")
	# Replication : l'etat passe par un dictionnaire.
	var copy := MissionState.new()
	copy.from_dict(bytes_to_var(var_to_bytes(world.mode_state()))["ms"])
	check(copy.completed() == 6 and copy.alarm and copy.targets.size() == 7 and copy.wave == 3, "l'etat de mission se replique")
	# Noyade
	world.restart()
	await seconds(1.0)
	check(not world.mission.alarm and world.mission.completed() == 0, "nouvelle manche : mission remise a zero")
	for i in 6 * 60:
		if h.alive:
			break
		await steps(1)
	var water: Dictionary = map.water[0]
	var wet := Vector3((water["min"].x + water["max"].x) * 0.5, float(water["level"]) + 1.0, (water["min"].y + water["max"].y) * 0.5)
	h.pos = wet
	world._movers[h.id].global_position = wet
	h.spawn_protection = 0.0
	for i in 5 * 60:
		if not h.alive:
			break
		await steps(1)
	var drowned := false
	for e: Dictionary in events:
		if int(e["type"]) == Defs.EV_KILL and int(e["b"]) == h.id and int(e["value"]) == Defs.KILL_DROWN:
			drowned = true
	check(drowned, "on se noie en tombant a l'eau")


func _objectives_line() -> String:
	var ms := world.mission
	var parts := []
	for i in MissionState.OBJECTIVE_COUNT:
		var st: Dictionary = ms.objectives[i]
		parts.append("%s %s" % [ms.objective_name(i), ["—", "%d %%" % roundi(float(st["progress"]) * 100.0), "fait"][int(st["status"])]])
	return " | ".join(parts)


## Les bots jouent le raid seuls (pas de chef : ils remplissent la mission d'eux-memes).
func _test_raid(map_index: int) -> void:
	await _open(map_index, Defs.MODE_MISSION, {"players_per_team": 6, "bot_count": 6})
	var ms := world.mission
	check(ms.active(), "mission active")
	await seconds(2.0)
	var reds := world.count_players(Defs.Team.RED, true, false)
	check(world.count_players(Defs.Team.BLUE, true, false) == 6, "six bots dans l'escouade")
	check(reds >= 15, "garnison en place (%d gardes)" % reds)
	var grounded := 0
	var total := 0
	for p in world.players:
		if p.active and p.alive:
			total += 1
			if p.on_ground or p.on_ladder:
				grounded += 1
	check(grounded >= total - 1, "tout le monde a les pieds sur terre (%d sur %d)" % [grounded, total])
	check(not ms.alarm, "pas d'alerte dans les deux premieres secondes")
	var t := 2.0
	var alarm_at := -1.0
	while t < 900.0 and not world.ended:
		await seconds(5.0)
		t += 5.0
		if ms.alarm and alarm_at < 0.0:
			alarm_at = t
		if OS.has_environment("MODETEST_TRACE") and int(t) % 30 < 5:
			for p in world.players:
				if p.active and p.team == Defs.MISSION_SQUAD:
					var o := world.mode.bot_objective(p)
					print("   t=%d bot %d %s pos %s -> %s kind %d r %.1f interact %s quiet %s unaware %s veh %d vie %d" % [int(t), p.id,
						"vivant" if p.alive else "mort", p.pos.snapped(Vector3.ONE * 0.1), o.position.snapped(Vector3.ONE * 0.1), o.kind, o.radius,
						o.interact, o.quiet, o.unaware, p.vehicle, p.health])
	print("   %s" % _objectives_line())
	print("   %d s simulees, alerte a %s, fin : %s ; pertes Bleus %d, Rouges %d" % [int(t), ("%d s" % int(alarm_at)) if alarm_at >= 0.0 else "jamais",
		("victoire des %s" % ("Bleus" if world.winner_team == Defs.Team.BLUE else "Rouges")) if world.ended else "non",
		_deaths(Defs.Team.BLUE), _deaths(Defs.Team.RED)])
	check(ms.completed() >= 2, "les bots remplissent au moins deux objectifs seuls (%d)" % ms.completed())


func _deaths(team: int) -> int:
	var n := 0
	for e: Dictionary in events:
		if int(e["type"]) == Defs.EV_KILL and int(e.get("victim_team", -1)) == team:
			n += 1
	return n


func _test_valley() -> void:
	await _open(Defs.MAP_VALLEY, Defs.MODE_MISSION, {"players_per_team": 6, "bot_count": 6})
	var ms := world.mission
	check(ms.active() and ms.scenario == MissionState.SCENARIO_VALLEY, "mission du Val de Corre active")
	check(ms.targets.size() == 5, "cinq cibles (relais, documents, trois cuves) : %d" % ms.targets.size())
	check(ms.convoy >= 0, "jeep du convoi presente")
	await seconds(2.0)
	check(world.count_players(Defs.Team.BLUE, true, false) == 6, "six bots dans l'escouade")
	check(world.count_players(Defs.Team.RED, true, false) == 0, "garnisons lointaines encore en reserve (%d ennemis)" % world.count_players(Defs.Team.RED, true, false))
	# Regles : relais, documents, pont, convoi, depot, extraction, avec un humain que l'essai deplace.
	var h := _human()
	await seconds(0.5)
	check(Defs.dist_xz(h.pos, map.mission["fob"]) < 12.0, "apparition a la base avancee")
	check(h.w_id[1] == Defs.W_SAP9, "pistolet ordinaire au Val")
	var relay: Vector3 = ms.targets[0]["pos"]
	for i in 7 * 60:
		if ms.status(MissionState.RELAY) == MissionState.DONE:
			break
		_put(h, relay, Defs.BTN_USE)
		h.health = Defs.MAX_HEALTH
		await steps(1)
	check(ms.status(MissionState.RELAY) == MissionState.DONE, "relais saute (charge de 6 s)")
	check(world.count_players(Defs.Team.RED, true, false) > 0, "la garnison du relais est apparue a l'approche (%d)" % world.count_players(Defs.Team.RED, true, false))
	var intel: Vector3 = ms.targets[1]["pos"]
	for i in 4 * 60:
		if ms.intel == MissionState.INTEL_CARRIED:
			break
		_put(h, intel, Defs.BTN_USE)
		h.health = Defs.MAX_HEALTH
		await steps(1)
	check(ms.intel == MissionState.INTEL_CARRIED, "documents pris dans la maison")
	_put(h, map.mission["intel_drop"])
	await steps(3)
	check(ms.status(MissionState.INTEL) == MissionState.DONE and ms.status(MissionState.BRIDGE) == MissionState.ACTIVE, "documents rapportes : le pont s'ouvre")
	# Pont : tenir 90 s sans ennemi dans la zone (les ennemis qui s'y presentent sont ecartes par l'essai).
	var hold: Vector3 = map.mission["bridge_hold"]
	for i in 100 * 60:
		if ms.status(MissionState.BRIDGE) == MissionState.DONE:
			break
		_put(h, hold)
		h.health = Defs.MAX_HEALTH
		for q in world.players:
			if q.active and q.alive and q.team == Defs.Team.RED and Defs.dist_xz(q.pos, hold) < float(map.mission["bridge_radius"]):
				world.kill_player(q.id, h.id, Defs.W_LMG, false)
		await steps(1)
	check(ms.status(MissionState.BRIDGE) == MissionState.DONE, "tete de pont tenue 90 s")
	check(_count(Defs.EV_REINFORCEMENTS) >= 1, "contre-attaque annoncee")
	# Convoi : la jeep du genie est conduite au depot.
	check(ms.status(MissionState.CONVOY) == MissionState.ACTIVE, "le convoi s'ouvre")
	var convoy := world.vehicles[ms.convoy]
	var start := convoy.pos
	var t := 0.0
	while t < 600.0 and ms.status(MissionState.CONVOY) != MissionState.DONE:
		_put(h, convoy.pos + Defs.flat_right(convoy.yaw) * 6.0)
		h.health = Defs.MAX_HEALTH
		await seconds(1.0)
		t += 1.0
	print("   convoi : %.0f m parcourus en %d s (reste %.0f m), conducteur %s" % [Defs.dist_xz(start, convoy.pos), int(t),
		Defs.dist_xz(convoy.pos, map.mission["convoy_end"]), "bot" if convoy.occupants[0] >= 0 else "personne"])
	check(ms.status(MissionState.CONVOY) == MissionState.DONE, "un bot conduit le convoi jusqu'au depot")
	if ms.status(MissionState.CONVOY) != MissionState.DONE:
		world.place_vehicle(ms.convoy, map.mission["convoy_end"] + Vector3(0, world.ground_height(map.mission["convoy_end"].x, map.mission["convoy_end"].z), 0), 0.0)
		await steps(3)
	# Depot : trois charges, puis l'explosion.
	check(ms.status(MissionState.DEPOT) == MissionState.ACTIVE, "le depot s'ouvre")
	for k in range(ValleyMission.DEPOT_TARGETS_FIRST, ms.targets.size()):
		var at: Vector3 = ms.targets[k]["pos"]
		for i in 9 * 60:
			if ms.targets[k]["done"]:
				break
			_put(h, at, Defs.BTN_USE)
			h.health = Defs.MAX_HEALTH
			await steps(1)
	await steps(3)
	check(ms.detonation > 0.0, "trois charges posees : compte a rebours")
	for i in 11 * 60:
		if ms.status(MissionState.DEPOT) == MissionState.DONE:
			break
		_put(h, map.mission["rally"][MissionState.CONVOY])
		h.health = Defs.MAX_HEALTH
		await steps(1)
	check(ms.status(MissionState.DEPOT) == MissionState.DONE, "le depot saute")
	# Extraction : deux vagues a repousser.
	var lz: Vector3 = map.mission["lz"]
	t = 0.0
	while t < 240.0 and not world.ended:
		_put(h, lz)
		h.health = Defs.MAX_HEALTH
		if ms.wave > 0 and t > 20.0:
			for q in world.players:
				if q.active and q.alive and q.team == Defs.Team.RED and (world.mode as ValleyMission).unit[q.id] == ValleyMission.WAVE_UNIT:
					world.kill_player(q.id, h.id, Defs.W_LMG, false)
		await seconds(0.5)
		t += 0.5
	check(ms.wave == 2, "deux vagues (%d)" % ms.wave)
	check(world.ended and world.winner_team == Defs.MISSION_SQUAD, "mission accomplie")
	print("   %s" % _objectives_line())


## Chaque point de mission est-il joignable a pied depuis le point de depart ?
func _test_reach() -> void:
	for map_index in [Defs.MAP_HARBOR, Defs.MAP_SUMMIT, Defs.MAP_VALLEY]:
		await _open(map_index, Defs.MODE_MISSION, {"players_per_team": 1, "bot_count": 0, "fill_bots": false})
		var L := map.mission
		var from: Vector3 = L["fob"]
		from.y = world.floor_below(from.x, from.z, from.y + 0.5)
		var points := {"depot des documents": L["intel_drop"], "extraction": L["lz"]}
		for i in (L["intel_candidates"] as Array).size():
			points["documents %d" % i] = L["intel_candidates"][i]
		for i in (L["rally"] as Array).size():
			if i > 0:
				points["ralliement %d" % i] = L["rally"][i]
		if int(L["scenario"]) == MissionState.SCENARIO_VALLEY:
			points["relais"] = L["relay_target"]
			points["tete de pont"] = L["bridge_hold"]
			points["arrivee du convoi"] = L["convoy_end"]
			for i in (L["depot_tanks"] as Array).size():
				points["cuve %d" % i] = L["depot_tanks"][i]
			for s in (L["sites"] as Array).size():
				var site: Dictionary = L["sites"][s]
				for i in (site["posts"] as Array).size():
					points["site %d poste %d" % [s, i]] = site["posts"][i]
				for i in (site["lookouts"] as Array).size():
					points["site %d guetteur %d" % [s, i]] = site["lookouts"][i]
				for i in (site["spawns"] as Array).size():
					points["site %d apparition %d" % [s, i]] = site["spawns"][i]
			for i in (L["wave_spawns"] as Array).size():
				points["vague %d" % i] = L["wave_spawns"][i]
			for i in (L["counter_spawns"] as Array).size():
				points["contre-attaque %d" % i] = L["counter_spawns"][i]
		else:
			points["courant"] = L["power_target"]
			points["guetteur"] = L["lookout"]
			points["moteur"] = L["engine_target"]
			points["abri"] = L["shelter"]
			for i in (L["cargo_doors"] as Array).size():
				points["porte %d" % i] = L["cargo_doors"][i]
			for i in (L["posts"] as Array).size():
				points["poste %d" % i] = L["posts"][i]["pos"]
			for i in (L["reserve"] as Array).size():
				points["reserve %d" % i] = L["reserve"][i]["pos"]
			for i in (L["wave_spawns"] as Array).size():
				points["vague %d" % i] = L["wave_spawns"][i]
			for k in (L["rounds"] as Array).size():
				for i in (L["rounds"][k] as Array).size():
					points["ronde %d point %d" % [k, i]] = L["rounds"][k][i]
		var bad := 0
		for key: String in points:
			var to: Vector3 = points[key]
			to.y = world.floor_below(to.x, to.z, to.y + 0.5)
			var path := world.find_path(from, to, false)
			var ok := not path.is_empty()
			var end := path[path.size() - 1] if ok else Vector3.ZERO
			ok = ok and Defs.dist_xz(end, to) < 2.0 and absf(end.y - to.y) < 1.5
			if not ok:
				bad += 1
				print("   %s : %s %s injoignable (chemin jusqu'a %s)" % [Defs.MAPS[map_index]["name"], key, to, end])
		check(bad == 0, "%s : %d points de mission sur %d injoignables" % [Defs.MAPS[map_index]["name"], bad, points.size()])
		await _close()
