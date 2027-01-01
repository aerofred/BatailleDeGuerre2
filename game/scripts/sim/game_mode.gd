class_name GameMode
extends RefCounted
## Regles d'un mode de jeu. Le World appelle ces fonctions ; chaque mode n'en redefinit que ce qui
## le distingue. Cette classe de base est le chacun pour soi.

var world: World
var settings: Dictionary


static func create(p_world: World) -> GameMode:
	var m: GameMode
	match int(p_world.settings["mode"]):
		Defs.MODE_TDM:
			m = TeamDeathmatch.new()
		Defs.MODE_CTF:
			m = CaptureTheFlag.new()
		Defs.MODE_ASSAULT:
			m = Assault.new()
		Defs.MODE_SURVIVAL:
			m = Survival.new()
		Defs.MODE_MISSION:
			if not p_world.map.has_mission():
				m = TeamDeathmatch.new()
			elif int(p_world.map.mission["scenario"]) == MissionState.SCENARIO_VALLEY:
				m = ValleyMission.new()
			else:
				m = RaidMission.new()
		_:
			m = GameMode.new()
	m.world = p_world
	m.settings = p_world.settings
	return m


func start() -> void:
	update_bot_population()


func tick(_dt: float) -> void:
	pass


func is_team_mode() -> bool:
	return false


## Equipe d'un nouvel arrivant.
func choose_team(_is_bot: bool) -> int:
	return Defs.Team.NONE


func can_respawn(_p: PlayerState) -> bool:
	return true


## Point d'apparition : le plus loin possible de l'ennemi le plus proche, avec une part de hasard.
func choose_spawn(p: PlayerState) -> Dictionary:
	var best := {}
	var best_score := -1e9
	for sp: Dictionary in world.map.spawns:
		# En equipe, on apparait dans sa base ; en chacun pour soi, partout.
		if is_team_mode() and int(sp["team"]) != p.team:
			continue
		var nearest := 80.0
		for q in world.players:
			if q.active and q.alive and world.are_enemies(p.id, q.id):
				nearest = minf(nearest, q.pos.distance_to(sp["pos"]))
		var score := nearest + world.rng.randf_range(0.0, 15.0)
		if score > best_score:
			best_score = score
			best = sp
	if best.is_empty() and not world.map.spawns.is_empty():
		best = world.map.spawns[0]
	return best


func on_kill(killer: int, victim: int) -> void:
	if killer < 0 or killer == victim:
		return
	var limit := int(settings["score_limit"])
	if limit > 0 and world.players[killer].kills >= limit:
		world.end_match(Defs.Team.NONE, killer)


func on_player_removed(_id: int) -> void:
	pass


## Position de l'ennemi le plus proche de `p`, ou null.
func nearest_enemy_pos(p: PlayerState) -> Variant:
	var best: Variant = null
	var best_dist := 1e18
	for q in world.players:
		if not q.active or not q.alive or not world.are_enemies(p.id, q.id):
			continue
		var d := p.pos.distance_squared_to(q.pos)
		if d < best_dist:
			best_dist = d
			best = q.pos
	return best


## Consigne d'un bot. Par defaut : chercher le combat, vers l'ennemi le plus proche.
func bot_objective(p: PlayerState) -> BotObjective:
	var enemy: Variant = nearest_enemy_pos(p)
	return BotObjective.hunt(enemy if enemy != null else Vector3.ZERO)


## Ordres du chef de l'escouade (mission) ; faux : pas d'escouade a commander.
func squad_order(_by: int, _order: int, _point: Vector3, _target: int) -> bool:
	return false


func squad_hold_fire(_by: int, _hold: bool) -> bool:
	return false


func _event(type: int, actor: int, team: int, pos: Vector3, value := 0, b := -1) -> void:
	world.push_event({"type": type, "a": actor, "b": b, "team": team, "pos": pos, "value": value})


## Ajuste les bots d'un camp a `wanted` ; on retire de preference un bot mort, pour ne pas faire disparaitre
## quelqu'un en plein combat.
func _balance_team_bots(team: int, wanted: int) -> void:
	var bots := world.count_players(team, true, false)
	while bots < wanted:
		if world.add_bot(team, settings["bot_skill"]) == Defs.NO_PLAYER:
			break
		bots += 1
	while bots > wanted:
		var pick := -1
		for p in world.players:
			if p.active and p.is_bot and p.team == team and (pick < 0 or (not p.alive and world.players[pick].alive)):
				pick = p.id
		if pick < 0:
			break
		world.remove_player(pick)
		bots -= 1


## Bots allies d'un camp unique d'humains (survie, mission) : ils completent l'escouade.
func _fill_squad(team: int) -> void:
	var humans := world.count_players(team, false, true)
	var free := maxi(0, int(settings["players_per_team"]) - humans)
	_balance_team_bots(team, mini(free, int(settings["bot_count"])) if settings["fill_bots"] else 0)


func on_time_up() -> void:
	var best := -1
	for p in world.players:
		if p.active and (best < 0 or p.kills > world.players[best].kills):
			best = p.id
	world.end_match(Defs.Team.NONE, best)


## Ajuste le nombre de bots : ils completent les places laissees par les humains.
func update_bot_population() -> void:
	var capacity := Defs.max_players(settings)
	var humans := world.human_count()
	var wanted := 0
	if settings["fill_bots"]:
		wanted = clampi(int(settings["bot_count"]), 0, maxi(0, capacity - humans))
	_balance_bots(wanted)


## Libere une place pour un humain qui arrive : un bot s'en va.
func make_room() -> void:
	_remove_one_bot(Defs.Team.NONE)


func _balance_bots(wanted: int) -> void:
	var bots := world.count_players(Defs.Team.NONE, true, false)
	while bots < wanted:
		if world.add_bot(Defs.Team.NONE, settings["bot_skill"]) == Defs.NO_PLAYER:
			break
		bots += 1
	while bots > wanted:
		_remove_one_bot(Defs.Team.NONE)
		bots -= 1


func _remove_one_bot(team: int) -> void:
	var pick := -1
	for p in world.players:
		if p.active and p.is_bot and p.team == team and (pick < 0 or p.score < world.players[pick].score):
			pick = p.id
	if pick >= 0:
		world.remove_player(pick)


## Match a mort par equipe : chaque elimination rapporte un point a son camp.
class TeamDeathmatch extends GameMode:
	func is_team_mode() -> bool:
		return true

	## Les humains s'equilibrent entre eux (le premier est Bleu) ; les bots comblent.
	func choose_team(is_bot: bool) -> int:
		var red := world.count_players(Defs.Team.RED, is_bot, not is_bot)
		var blue := world.count_players(Defs.Team.BLUE, is_bot, not is_bot)
		if is_bot:
			red = world.count_players(Defs.Team.RED, true, true)
			blue = world.count_players(Defs.Team.BLUE, true, true)
		return Defs.Team.BLUE if blue <= red else Defs.Team.RED

	func on_kill(killer: int, victim: int) -> void:
		if killer < 0 or killer == victim or not world.are_enemies(killer, victim):
			return
		var team := world.players[killer].team
		world.team_scores[team] += 1
		var limit := int(settings["score_limit"])
		if limit > 0 and world.team_scores[team] >= limit:
			world.end_match(team)

	func on_time_up() -> void:
		var red := world.team_scores[Defs.Team.RED]
		var blue := world.team_scores[Defs.Team.BLUE]
		world.end_match(Defs.Team.NONE if red == blue else (Defs.Team.RED if red > blue else Defs.Team.BLUE))

	func make_room() -> void:
		var red := world.count_players(Defs.Team.RED, true, false)
		var blue := world.count_players(Defs.Team.BLUE, true, false)
		_remove_one_bot(Defs.Team.RED if red >= blue else Defs.Team.BLUE)

	func update_bot_population() -> void:
		var per_team := int(settings["players_per_team"])
		var wanted_total := int(settings["bot_count"]) if settings["fill_bots"] else 0
		# Les bots se repartissent pour egaliser les effectifs, dans la limite des places de chaque camp.
		var humans := [0, world.count_players(Defs.Team.RED, false, true), world.count_players(Defs.Team.BLUE, false, true)]
		var wanted := [0, 0, 0]
		for i in wanted_total:
			var red_total: int = humans[1] + wanted[1]
			var blue_total: int = humans[2] + wanted[2]
			var team := Defs.Team.RED if red_total <= blue_total else Defs.Team.BLUE
			if humans[team] + wanted[team] >= per_team:
				team = Defs.Team.BLUE if team == Defs.Team.RED else Defs.Team.RED
				if humans[team] + wanted[team] >= per_team:
					break
			wanted[team] += 1
		for team in [Defs.Team.RED, Defs.Team.BLUE]:
			var bots := world.count_players(team, true, false)
			while bots < wanted[team]:
				if world.add_bot(team, settings["bot_skill"]) == Defs.NO_PLAYER:
					break
				bots += 1
			while bots > wanted[team]:
				_remove_one_bot(team)
				bots -= 1


## Capture du drapeau : ramener le drapeau ennemi a sa base, ou le sien doit etre.
class CaptureTheFlag extends TeamDeathmatch:
	func start() -> void:
		for t in [Defs.Team.RED, Defs.Team.BLUE]:
			var home: Vector3 = world.map.flag_bases[t] if t < world.map.flag_bases.size() else Vector3.ZERO
			world.flags[t] = {"home": home, "pos": home, "carrier": -1, "at_home": true, "return_timer": 0.0}
		super.start()

	func on_kill(_killer: int, victim: int) -> void:
		_drop_flags_of(victim)

	func on_player_removed(id: int) -> void:
		_drop_flags_of(id)

	func tick(dt: float) -> void:
		for t in [Defs.Team.RED, Defs.Team.BLUE]:
			var f: Dictionary = world.flags[t]
			if int(f["carrier"]) >= 0:
				var c := world.players[int(f["carrier"])]
				if not c.active or not c.alive:
					_drop(f, t, f["pos"])
					continue
				f["pos"] = c.pos
				var own: Dictionary = world.flags[c.team]
				if own["at_home"] and Defs.dist_xz(c.pos, own["home"]) < 3.0:
					_capture(f, t, c)
					if world.ended:
						return
				continue
			if not f["at_home"]:
				f["return_timer"] = float(f["return_timer"]) - dt
				if float(f["return_timer"]) <= 0.0:
					_reset(f)
					_event(Defs.EV_FLAG_RETURNED, -1, t, f["home"])
			for p in world.players:
				if not p.active or not p.alive or p.pos.distance_to(f["pos"]) > 2.0:
					continue
				if p.team == t:
					if not f["at_home"]:
						_reset(f)
						p.score += 100
						_event(Defs.EV_FLAG_RETURNED, p.id, t, f["home"])
				else:
					f["carrier"] = p.id
					f["at_home"] = false
					p.score += 50
					_event(Defs.EV_FLAG_TAKEN, p.id, t, f["pos"])
					break

	func bot_objective(p: PlayerState) -> BotObjective:
		var other := Defs.Team.BLUE if p.team == Defs.Team.RED else Defs.Team.RED
		var own: Dictionary = world.flags[p.team]
		var enemy: Dictionary = world.flags[other]
		var o := BotObjective.go(Vector3.ZERO, 1.0)
		if int(enemy["carrier"]) == p.id:
			o.position = own["home"]      # ramener le drapeau
			o.urgent = true
		elif int(own["carrier"]) >= 0:
			o.kind = BotObjective.HUNT
			o.position = world.players[int(own["carrier"])].pos      # abattre le porteur
		elif not own["at_home"]:
			o.position = own["pos"]       # recuperer notre drapeau tombe
			o.urgent = true
		elif _is_flag_guard(p):
			o = BotObjective.defend(own["home"], 10.0, enemy["home"])
		elif int(enemy["carrier"]) >= 0:
			o.position = world.players[int(enemy["carrier"])].pos      # escorter
			o.radius = 6.0
		else:
			o.position = enemy["pos"]
			o.urgent = true
			# Contournement : avant la mi-terrain, les attaquants passent par un couloir lateral (un sur
			# quatre par l'autre cote) au lieu de tous se heurter au centre.
			var home: Vector3 = own["home"]
			var side := 1.0 if home.x < 0.0 else -1.0      # sens de progression
			if p.pos.x * side < -10.0:
				var north := (p.team == Defs.Team.RED) != (p.id % 4 == 3)
				var z := world.map.flank_north if north else world.map.flank_south
				o.position = Vector3(0.0, world.ground_height(0.0, z), z)
				o.radius = 6.0
		return o

	## Un joueur sur quatre (au moins un par equipe) garde le drapeau ; les autres attaquent.
	func _is_flag_guard(p: PlayerState) -> bool:
		var rank := 0
		var size := 0
		for q in world.players:
			if not q.active or q.team != p.team:
				continue
			size += 1
			if q.id < p.id:
				rank += 1
		return rank < maxi(1, size / 4)

	func _reset(f: Dictionary) -> void:
		f["carrier"] = -1
		f["at_home"] = true
		f["pos"] = f["home"]
		f["return_timer"] = 0.0

	func _drop(f: Dictionary, t: int, where: Vector3) -> void:
		var carrier := int(f["carrier"])
		f["carrier"] = -1
		f["pos"] = Vector3(where.x, world.floor_below(where.x, where.z, where.y + 0.1), where.z)      # au sol ou a l'etage
		f["return_timer"] = 20.0
		_event(Defs.EV_FLAG_DROPPED, carrier, t, f["pos"])

	func _drop_flags_of(id: int) -> void:
		for t in [Defs.Team.RED, Defs.Team.BLUE]:
			var f: Dictionary = world.flags[t]
			if int(f["carrier"]) == id:
				_drop(f, t, world.players[id].pos)

	func _capture(f: Dictionary, flag_team: int, carrier: PlayerState) -> void:
		_reset(f)
		world.team_scores[carrier.team] += 1
		carrier.score += 300
		_event(Defs.EV_FLAG_CAPTURED, carrier.id, flag_team, carrier.pos)
		var limit := int(settings["score_limit"])
		if limit > 0 and world.team_scores[carrier.team] >= limit:
			world.end_match(carrier.team)


## Assaut : les Bleus attaquent une suite de checkpoints, les Rouges defendent.
class Assault extends TeamDeathmatch:
	func start() -> void:
		world.checkpoints.clear()
		for cp: Vector3 in world.map.checkpoints:
			world.checkpoints.append({"pos": cp, "radius": 8.0, "progress": 0.0, "captured": false})
		world.active_checkpoint = 0
		super.start()

	func on_kill(_killer: int, _victim: int) -> void:
		pass

	func tick(dt: float) -> void:
		var cps := world.checkpoints
		if world.active_checkpoint >= cps.size():
			return
		var cp: Dictionary = cps[world.active_checkpoint]
		var center: Vector3 = cp["pos"]
		var attacker_in_zone := false
		for p in world.players:
			if p.active and p.alive and p.team == Defs.ASSAULT_ATTACKERS and Defs.dist_xz(p.pos, center) <= float(cp["radius"]) \
					and p.pos.y - center.y <= 6.0:
				attacker_in_zone = true
				break
		# Il suffit qu'un attaquant reste dans la zone sans interruption. Les defenseurs ne bloquent pas la
		# prise : ils doivent l'eliminer ou le chasser. Sans attaquant, le compteur repart de zero.
		cp["progress"] = float(cp["progress"]) + dt if attacker_in_zone else 0.0
		var hold := float(settings["assault_hold"])
		if float(cp["progress"]) >= hold:
			cp["progress"] = hold
			cp["captured"] = true
			world.team_scores[Defs.ASSAULT_ATTACKERS] += 1
			_event(Defs.EV_CHECKPOINT_CAPTURED, -1, Defs.ASSAULT_ATTACKERS, center, world.active_checkpoint)
			world.active_checkpoint += 1
			if world.time_remaining >= 0.0:
				world.time_remaining += 90.0      # temps bonus
			if world.active_checkpoint >= cps.size():
				world.end_match(Defs.ASSAULT_ATTACKERS)

	func on_time_up() -> void:
		world.end_match(Defs.ASSAULT_DEFENDERS)

	func can_respawn(p: PlayerState) -> bool:
		return p.respawn_timer <= -Defs.extra_respawn_delay(Defs.MODE_ASSAULT, p.team, false)

	## Les attaquants reapparaissent au dernier checkpoint pris : le front avance.
	func choose_spawn(p: PlayerState) -> Dictionary:
		var active := world.active_checkpoint
		var cps := world.checkpoints
		if p.team != Defs.ASSAULT_ATTACKERS or active == 0 or active > cps.size():
			return super.choose_spawn(p)
		var cp: Dictionary = cps[active - 1]
		var center: Vector3 = cp["pos"]
		var target: Vector3 = cps[active]["pos"] if active < cps.size() else center
		for attempt in 8:
			var a := world.rng.randf_range(0.0, TAU)
			var pos := center + Vector3(cos(a), 0.0, sin(a)) * world.rng.randf_range(0.0, float(cp["radius"]))
			pos.y = world.floor_below(pos.x, pos.z, center.y + 1.5)
			if absf(pos.y - center.y) < 2.5 and not world.blocked(pos, Defs.STAND_HEIGHT) and not world.map.under_water(pos):
				return {"pos": pos, "yaw": Defs.yaw_of(target - pos), "team": p.team}
		return super.choose_spawn(p)

	func bot_objective(p: PlayerState) -> BotObjective:
		var cps := world.checkpoints
		var active := world.active_checkpoint
		if active >= cps.size():
			return super.bot_objective(p)
		var cp: Dictionary = cps[active]
		if p.team == Defs.ASSAULT_ATTACKERS:
			return BotObjective.go(cp["pos"], float(cp["radius"]) * 0.5)
		var watch: Vector3 = cps[active - 1]["pos"] if active > 0 else world.map.flag_bases[Defs.ASSAULT_ATTACKERS]
		return BotObjective.defend(cp["pos"], cp["radius"], watch)


## Survie : humains et bots allies (Bleus) contre des vagues de bots (Rouges). Les ennemis ne reapparaissent
## pas ; la vague est repoussee quand ils sont tous tombes.
class Survival extends TeamDeathmatch:
	func start() -> void:
		world.wave = 0
		world.intermission = 8.0
		world.enemies_remaining = 0
		update_bot_population()

	func choose_team(_is_bot: bool) -> int:
		return Defs.SURVIVAL_DEFENDERS

	func update_bot_population() -> void:
		_fill_squad(Defs.SURVIVAL_DEFENDERS)

	func make_room() -> void:
		_remove_one_bot(Defs.SURVIVAL_DEFENDERS)

	func on_kill(_killer: int, _victim: int) -> void:
		pass

	func can_respawn(p: PlayerState) -> bool:
		if p.team == Defs.SURVIVAL_WAVES:
			return p.deaths == 0      # un ennemi de vague n'apparait qu'une fois
		# Entre deux vagues : immediat. Pendant une vague : renforts apres un delai prolonge ; la partie
		# est perdue si toute l'equipe est a terre en meme temps.
		return p.respawn_timer <= -Defs.extra_respawn_delay(Defs.MODE_SURVIVAL, p.team, world.intermission <= 0.0)

	func tick(dt: float) -> void:
		# Les ennemis morts quittent la partie apres quelques secondes.
		for p in world.players:
			if p.active and p.is_bot and p.team == Defs.SURVIVAL_WAVES and not p.alive and p.deaths > 0 and p.respawn_timer < -3.0:
				world.remove_player(p.id)
		world.enemies_remaining = world.count_players(Defs.SURVIVAL_WAVES, true, false)
		if world.intermission > 0.0:
			world.intermission -= dt
			if world.intermission <= 0.0:
				_start_wave()
			return
		if world.count_alive(Defs.SURVIVAL_WAVES) == 0 and not _wave_spawning():
			_event(Defs.EV_WAVE_CLEARED, -1, Defs.SURVIVAL_DEFENDERS, Vector3.ZERO, world.wave)
			world.team_scores[Defs.SURVIVAL_DEFENDERS] = world.wave
			if world.wave >= int(settings["survival_waves"]):
				world.end_match(Defs.SURVIVAL_DEFENDERS)
				return
			world.intermission = 10.0
			return
		var ready := 0
		for p in world.players:
			if p.active and p.team == Defs.SURVIVAL_DEFENDERS and p.ready_to_spawn:
				ready += 1
		if ready > 0 and world.count_alive(Defs.SURVIVAL_DEFENDERS) == 0:
			world.end_match(Defs.SURVIVAL_WAVES)

	func on_time_up() -> void:
		world.end_match(Defs.SURVIVAL_DEFENDERS)

	func bot_objective(p: PlayerState) -> BotObjective:
		if p.team == Defs.SURVIVAL_WAVES:
			return super.bot_objective(p)      # les vagues traquent les defenseurs
		# Les defenseurs tiennent une position groupee pres de leur base, a couvert.
		var base: Vector3 = world.map.flag_bases[Defs.SURVIVAL_DEFENDERS]
		var at := base + Vector3(20.0 if base.x < 0.0 else -20.0, 0.0, 0.0)      # vers le centre
		at.y = world.floor_below(at.x, at.z, base.y + 3.0)
		var enemy: Variant = nearest_enemy_pos(p)
		return BotObjective.defend(at, 12.0, enemy if enemy != null else world.map.flag_bases[Defs.SURVIVAL_WAVES])

	func _wave_spawning() -> bool:
		for p in world.players:
			if p.active and p.team == Defs.SURVIVAL_WAVES and not p.alive and p.deaths == 0:
				return true
		return false

	func _start_wave() -> void:
		world.wave += 1
		# Premiere vague un cran sous le niveau choisi, puis +1 cran toutes les 3 vagues.
		var skill := clampi(int(settings["bot_skill"]) - 1 + world.wave / 3, 0, Defs.SKILL_ELITE)
		# Taille des vagues : 3, 5, 6, 8, 9, 11... (limitee par les places libres)
		var count := mini(2 + world.wave + world.wave / 2, Defs.MAX_PLAYERS - world.active_count())
		for i in count:
			world.add_bot(Defs.SURVIVAL_WAVES, skill)
		world.enemies_remaining = count
		_event(Defs.EV_WAVE_STARTED, -1, Defs.SURVIVAL_WAVES, Vector3.ZERO, world.wave)
