class_name RaidMission
extends MissionBase
## Raids : de nuit sur le cargo des Quais, et assaut de la station du Pic Sentinelle. L'escouade Bleue
## s'infiltre ; la garnison Rouge tient ses postes et ses rondes. Tant que l'alerte n'est pas donnee, les
## gardes ne prennent personne pour cible d'eux-memes : c'est la regle du mode qui dit qui voit qui
## (champ, portee, lumiere, une seconde de soupcon). Un Bleu repere, un coup de feu entendu, un garde
## touche ou abattu sous les yeux d'un autre, et c'est l'alerte : la reserve sort, la moitie des gardes
## part a la chasse.

# Unite d'un bot Rouge : poste de garde (indice dans `posts`), ronde, guetteur, reserve.
const ROUND_UNIT := 64           # + indice de la ronde
const LOOKOUT_UNIT := 96
const RESERVE_UNIT := 97         # reserve (role : sa place dans `reserve`)
const WAVE_UNIT := 98            # vagues de l'extraction

const POWER_TIME := 6.0          # couper le courant (disjoncteurs : sans bruit)
const INSPECT_TIME := 4.0        # ouvrir et fouiller un conteneur
const MANIFEST_TIME := 3.0
const CHARGE_TIME := 8.0
const DETONATION_DELAY := 15.0
const EXTRACTION_HOLD := 90.0    # jusqu'a la vedette
const EXTRACTION_WAVES := 3      # a 0, 25 et 50 s
const WAVE_INTERVAL := 25.0
const SPOT_TIME := 1.0           # un garde qui voit un Bleu aussi longtemps donne l'alerte
const GUARD_VIEW := 45.0         # portee de vue d'un garde
const LOOKOUT_VIEW := 120.0
const GUARD_FOV := 0.6           # cosinus du demi-champ de vision (~53 degres)
const BACK_SENSE := 1.5          # dans son dos, un garde ne sent qu'un homme a le toucher
const WITNESS_RANGE := 35.0      # un garde voit tomber un camarade a cette distance
const GUNSHOT_RADIUS := 60.0     # un coup de feu s'entend jusque-la
const CARGO_DOORS := 3

# Cibles : courant, manifeste, trois portes de conteneurs, charges du moteur et du conteneur.
const POWER_TARGET := 0
const MANIFEST_TARGET := 1
const CARGO_FIRST := 2
const ENGINE_TARGET := CARGO_FIRST + CARGO_DOORS
const ARMS_TARGET := ENGINE_TARGET + 1

var _round_step: Array[int] = []
var _posts := 0
var _rounds := 0
var _reserve := 0
var _garrison_placed := false
var _lookout := -1
var _arms := CARGO_FIRST
var _wave_pending := 0
var _alarm_at := Vector3.ZERO
var _manage_timer := 0.0
var _last_planter := -1


func start() -> void:
	_setup_mission()
	var rng := world.rng
	var doors_all: Array = layout["cargo_doors"]
	_garrison_placed = false
	_wave_pending = 0
	_lookout = -1
	_last_planter = -1
	_manage_timer = 0.0
	if doors_all.size() < CARGO_DOORS:
		update_bot_population()
		return
	var candidates: Array = layout["intel_candidates"]
	var manifest: Vector3 = candidates[rng.randi_range(0, candidates.size() - 1)]
	_target(layout["power_target"], MissionState.POWER)
	_target(manifest, MissionState.MANIFEST)
	# Trois portes tirees au sort ; une seule (tiree a son tour) cache les armes.
	var doors := doors_all.duplicate()
	for i in range(doors.size() - 1, 0, -1):
		var k := rng.randi_range(0, i)
		var tmp: Vector3 = doors[i]
		doors[i] = doors[k]
		doors[k] = tmp
	for i in CARGO_DOORS:
		_target(doors[i], MissionState.CARGO)
	_arms = CARGO_FIRST + rng.randi_range(0, CARGO_DOORS - 1)
	_target(layout["engine_target"], MissionState.SABOTAGE)
	_target(ms.targets[_arms]["pos"], MissionState.SABOTAGE)
	ms.intel_pos = manifest

	ms.objectives[MissionState.POWER]["pos"] = layout["power_target"]
	ms.objectives[MissionState.LOOKOUT]["pos"] = layout["lookout"]
	ms.objectives[MissionState.CARGO]["pos"] = ms.targets[CARGO_FIRST]["pos"]
	ms.objectives[MissionState.SABOTAGE]["pos"] = layout["engine_target"]
	ms.objectives[MissionState.MANIFEST]["pos"] = manifest
	ms.objectives[MissionState.RAID_EXTRACTION]["pos"] = layout["lz"]
	ms.objectives[MissionState.POWER]["status"] = MissionState.ACTIVE
	ms.objectives[MissionState.LOOKOUT]["status"] = MissionState.ACTIVE

	# Garnison : selon la taille de l'escouade (6 : douze postes et six hommes en reserve), dans la limite
	# des places de la partie.
	var squad_size := int(settings["players_per_team"])
	_rounds = (layout["rounds"] as Array).size()
	_reserve = mini((layout["reserve"] as Array).size(), roundi(6.0 * _squad_scale()))
	_posts = mini((layout["posts"] as Array).size(), roundi(12.0 * _squad_scale()))
	_posts = clampi(_posts, 0, Defs.MAX_PLAYERS - squad_size - 1 - _rounds - _reserve)
	_round_step.resize(8)
	_round_step.fill(0)
	update_bot_population()


func _target(pos: Vector3, objective: int) -> void:
	ms.targets.append({"pos": pos, "progress": 0.0, "done": false, "objective": objective})


func _stealthy() -> bool:
	return not ms.alarm


func _default_hold_fire() -> bool:
	return true


func choose_spawn(p: PlayerState) -> Dictionary:
	var rng := world.rng
	var u := unit[p.id]
	var posts: Array = layout["posts"]
	var reserve: Array = layout["reserve"]
	var lookout: Vector3 = layout["lookout"]
	if p.team == SQUAD:
		return _spawn_at(p, _rally() + Vector3(rng.randf_range(-3.0, 3.0), 0.0, rng.randf_range(-1.5, 1.5)), _current_goal())
	if u >= 0 and u < posts.size():
		return _spawn_at(p, posts[u]["pos"], posts[u]["watch"])
	if u >= ROUND_UNIT and u < ROUND_UNIT + _rounds:
		var round: Array = layout["rounds"][u - ROUND_UNIT]
		return _spawn_at(p, round[0], round[1] if round.size() > 1 else round[0] + Vector3(1, 0, 0))
	if u == LOOKOUT_UNIT:
		return _spawn_at(p, lookout, Vector3(lookout.x, 0.0, 0.0))      # vers le parc
	if u == RESERVE_UNIT and role[p.id] < reserve.size():
		return _spawn_at(p, reserve[role[p.id]]["pos"], reserve[role[p.id]]["watch"])
	return _spawn_at(p, _pick(layout["wave_spawns"], layout["lz"]), layout["lz"])


func on_kill(killer: int, victim: int) -> void:
	super.on_kill(killer, victim)
	var v := world.players[victim]
	if v.team == ENEMY and ms.active() and not ms.alarm and _witnessed(v):
		_raise_alarm(v.pos)


func tick(dt: float) -> void:
	if not ms.active():
		return
	_update_squad_command()
	_remove_fallen_enemies()
	if not _garrison_placed:
		_place_garrison()
		_garrison_placed = true
	_manage_timer -= dt
	if _manage_timer <= 0.0:
		_spawn_pending()
		_manage_timer = 0.5
	_advance_rounds()
	_watch_for_intruders(dt)

	_update_power(dt)
	_update_lookout()
	_update_cargo(dt)
	_update_sabotage(dt)
	_update_carry(MissionState.MANIFEST, MANIFEST_TARGET, MANIFEST_TIME, dt)
	_update_extraction(dt)
	world.team_scores[SQUAD] = ms.completed()


func bot_objective(p: PlayerState) -> BotObjective:
	if not ms.active():
		return super.bot_objective(p)
	return _command_squad(p) if p.team == SQUAD else _enemy_objective(p)


## Point a montrer pour l'objectif en cours (documents portes : le quai).
func _current_goal() -> Vector3:
	var cur := ms.current()
	if cur >= MissionState.OBJECTIVE_COUNT:
		return layout["lz"]
	if cur == MissionState.MANIFEST and ms.intel == MissionState.INTEL_CARRIED:
		return layout["intel_drop"]
	return ms.objectives[cur]["pos"]


# --- Garnison ----------------------------------------------------------------------------------

func _place(p_unit: int, p_role: int, sniper: bool) -> int:
	var id := _add_enemy(p_unit, p_role, sniper)
	if id < 0:
		return -1
	var p := world.players[id]
	p.ready_to_spawn = true
	world.spawn_player(p)
	return id


func _place_garrison() -> void:
	_lookout = _place(LOOKOUT_UNIT, 0, true)
	for k in _rounds:
		_place(ROUND_UNIT + k, k, false)
	for i in _posts:
		_place(i, i, false)
	for i in _reserve:
		_place(RESERVE_UNIT, i, false)


## Rondes : au point suivant de la boucle quand le garde y arrive.
func _advance_rounds() -> void:
	var rounds: Array = layout["rounds"]
	for p in world.players:
		var u := unit[p.id]
		if not p.active or not p.alive or u < ROUND_UNIT or u >= ROUND_UNIT + _rounds:
			continue
		var k := u - ROUND_UNIT
		var round: Array = rounds[k]
		if Defs.dist_xz(p.pos, round[_round_step[k] % round.size()]) < 2.0:
			_round_step[k] = (_round_step[k] + 1) % round.size()


func _spawn_pending() -> void:
	while _wave_pending > 0 and _add_enemy(WAVE_UNIT, _wave_pending, false) >= 0:
		_wave_pending -= 1


# --- Alerte ------------------------------------------------------------------------------------

## Un garde debout voit-il `target` (champ de vision, portee, lumiere : World.can_spot) ?
func _guard_sees(g: PlayerState, target: PlayerState) -> bool:
	var view_range := LOOKOUT_VIEW if unit[g.id] == LOOKOUT_UNIT else GUARD_VIEW
	var to := target.chest_pos() - g.eye_pos()
	var d := to.length()
	if d > view_range:
		return false
	if d > BACK_SENSE and Defs.forward(g.yaw, g.pitch).dot(to / maxf(d, 0.01)) < GUARD_FOV:
		return false
	return world.can_spot(g.id, target.id)


## Un autre garde a-t-il vu tomber `victim` ?
func _witnessed(victim: PlayerState) -> bool:
	var chest := victim.chest_pos()
	for g in world.players:
		if not g.active or not g.alive or g.team != ENEMY or g.id == victim.id:
			continue
		var to := chest - g.eye_pos()
		var d := to.length()
		if d > WITNESS_RANGE or (d > 3.0 and Defs.forward(g.yaw, g.pitch).dot(to / maxf(d, 0.01)) < GUARD_FOV):
			continue
		if not world.line_of_sight(g.eye_pos(), chest):
			continue
		if not world.map.night or d < Defs.NIGHT_SPOT_DISTANCE or world.light_at(chest) >= world.night_spot_light() * (1.0 + d / 25.0):
			return true
	return false


func _watch_for_intruders(dt: float) -> void:
	if ms.alarm:
		return
	for g in world.players:
		if not g.active or g.team != ENEMY or not g.alive:
			ms.suspicion[g.id] = 0.0
			continue
		# Touche par un Bleu sans mourir, ou il tire : il donne l'alerte (une chute ne compte pas).
		var wounded := g.health < Defs.MAX_HEALTH and g.last_attacker >= 0 and world.players[g.last_attacker].team == SQUAD
		if wounded or g.time_since_shot < 0.5:
			_raise_alarm(g.pos)
			return
		var sees := false
		var seen := Vector3.ZERO
		var suspect := -1
		var closest := 1e9
		for b in world.players:
			if not b.active or not b.alive or b.team != SQUAD:
				continue
			# Coup de feu entendu (World.noise_radius : un tir s'entend loin, un silencieux non).
			if b.time_since_shot < 0.5 and b.pos.distance_to(g.pos) < minf(GUNSHOT_RADIUS, world.noise_radius(b.id)):
				_raise_alarm(b.pos)
				return
			if _guard_sees(g, b):
				var d := g.pos.distance_to(b.pos)
				if d < closest:
					closest = d
					seen = b.pos
					suspect = b.id
					sees = true
		# De pres, l'alerte vient plus vite ; hors de vue, le soupcon retombe (deux fois moins vite).
		var s := ms.suspicion[g.id]
		s = s + dt / SPOT_TIME * (2.5 if closest < 12.0 else 1.0) if sees else maxf(0.0, s - dt * 0.5 / SPOT_TIME)
		ms.suspicion[g.id] = s
		if sees:
			ms.suspect[g.id] = suspect
		if s >= 1.0:
			_raise_alarm(seen)
			return


func _raise_alarm(at: Vector3) -> void:
	if ms.alarm:
		return
	ms.alarm = true
	ms.suspicion.fill(0.0)
	_alarm_at = at
	var reserve := 0      # la reserve sort du hangar
	for p in world.players:
		if p.active and p.alive and p.team == ENEMY and unit[p.id] == RESERVE_UNIT:
			reserve += 1
	world.push_event({"type": Defs.EV_ALARM, "value": reserve, "a": -1, "b": -1, "team": ENEMY, "pos": at})
	# Repere : l'escouade passe au tir libre.
	if ms.hold_fire and ms.leader >= 0:
		ms.hold_fire = false
		_squad_event(ms.leader, MissionState.FIRE_RULE_EVENT)


# --- Objectifs ---------------------------------------------------------------------------------

func _update_power(dt: float) -> void:
	if ms.status(MissionState.POWER) != MissionState.ACTIVE:
		return
	var t: Dictionary = ms.targets[POWER_TARGET]
	var actor := _interact(t, POWER_TIME, dt)
	ms.objectives[MissionState.POWER]["progress"] = t["progress"]
	if actor >= 0:
		_complete(MissionState.POWER, actor)


func _update_lookout() -> void:
	if ms.status(MissionState.LOOKOUT) != MissionState.ACTIVE or not _garrison_placed:
		return
	var by := -1
	if _lookout >= 0:
		var l := world.players[_lookout]
		if l.active and l.alive and unit[_lookout] == LOOKOUT_UNIT:
			return
		if l.active and l.last_attacker >= 0 and world.players[l.last_attacker].team == SQUAD:
			by = l.last_attacker
	_complete(MissionState.LOOKOUT, by)
	_lookout = -1


func _update_cargo(dt: float) -> void:
	if ms.status(MissionState.CARGO) != MissionState.ACTIVE:
		return
	var inspected := 0
	for i in range(CARGO_FIRST, ENGINE_TARGET):
		var t: Dictionary = ms.targets[i]
		var actor := _interact(t, INSPECT_TIME, dt)
		if t["done"]:
			inspected += 1
		if actor < 0:
			continue
		if i == _arms:
			ms.objectives[MissionState.CARGO]["pos"] = t["pos"]
			ms.objectives[MissionState.SABOTAGE]["pos"] = t["pos"]
			_complete(MissionState.CARGO, actor)
			return
		_mission_event(Defs.EV_CARGO_EMPTY, MissionState.CARGO, actor, 0, t["pos"])
	var best := 0.0
	for i in range(CARGO_FIRST, ENGINE_TARGET):
		if not ms.targets[i]["done"]:
			best = maxf(best, ms.targets[i]["progress"])
	ms.objectives[MissionState.CARGO]["progress"] = (float(inspected) + best) / float(CARGO_DOORS)


func _update_sabotage(dt: float) -> void:
	if ms.status(MissionState.SABOTAGE) != MissionState.ACTIVE:
		return
	var planted := 0
	var sum := 0.0
	for i in range(ENGINE_TARGET, ARMS_TARGET + 1):
		var t: Dictionary = ms.targets[i]
		var actor := _interact(t, CHARGE_TIME, dt)
		if actor >= 0:
			_last_planter = actor
			var count := 0
			for j in range(ENGINE_TARGET, ARMS_TARGET + 1):
				if ms.targets[j]["done"]:
					count += 1
			_mission_event(Defs.EV_CHARGE_PLANTED, MissionState.SABOTAGE, actor, count, t["pos"])
		if t["done"]:
			planted += 1
		sum += float(t["progress"])
	var st: Dictionary = ms.objectives[MissionState.SABOTAGE]
	st["progress"] = 0.9 * sum / 2.0
	if planted < 2:
		return
	if ms.detonation <= 0.0:
		ms.detonation = DETONATION_DELAY
		return
	ms.detonation -= dt
	st["progress"] = 0.9 + 0.1 * (1.0 - ms.detonation / DETONATION_DELAY)
	if ms.detonation > 0.0:
		return
	ms.detonation = 0.0
	for i in range(ENGINE_TARGET, ARMS_TARGET + 1):
		world.explode(ms.targets[i]["pos"] + Vector3(0.0, 1.2, 0.0), _last_planter, Defs.W_NONE, 7.0, 200.0)
	_complete(MissionState.SABOTAGE, _last_planter)
	_raise_alarm(ms.targets[ENGINE_TARGET]["pos"])      # si ce n'etait deja fait


func _update_extraction(dt: float) -> void:
	if ms.status(MissionState.RAID_EXTRACTION) != MissionState.ACTIVE:
		return
	var lz: Vector3 = layout["lz"]
	var in_zone := _nearest_squad(lz) <= float(layout["lz_radius"])
	if ms.wave == 0:
		if not in_zone:
			return
		ms.wave_count = EXTRACTION_WAVES
		ms.wave = 1
		_launch_wave()
		ms.wave_timer = WAVE_INTERVAL
		_raise_alarm(lz)
	# Le temps ne court que si un Bleu tient la zone.
	var st: Dictionary = ms.objectives[MissionState.RAID_EXTRACTION]
	if in_zone:
		st["progress"] = minf(1.0, float(st["progress"]) + dt / EXTRACTION_HOLD)
		ms.wave_timer -= dt
		if ms.wave_timer <= 0.0 and ms.wave < ms.wave_count:
			ms.wave += 1
			_launch_wave()
			ms.wave_timer = WAVE_INTERVAL
	if ms.wave >= ms.wave_count:
		ms.wave_timer = 0.0
	if float(st["progress"]) >= 1.0:
		_complete(MissionState.RAID_EXTRACTION)
		world.end_match(SQUAD)


func _launch_wave() -> void:
	var count := maxi(2, roundi((4.0 if ms.wave == 1 else 6.0) * _squad_scale()))
	# Pic : relais radio sabote, la station n'appelle qu'une partie de ses renforts.
	if ms.scenario == MissionState.SCENARIO_SUMMIT and ms.status(MissionState.POWER) == MissionState.DONE:
		count = maxi(2, count * 2 / 3)
	_wave_pending += count
	world.push_event({"type": Defs.EV_REINFORCEMENTS, "value": count, "a": -1, "b": ms.wave, "team": ENEMY, "pos": layout["lz"]})
	_spawn_pending()


# --- Consignes des bots ------------------------------------------------------------------------

## Rang de `me` parmi les bots Bleus a pied, du plus proche de `at` au plus loin ; la hauteur compte triple
## (le navire a trois niveaux : un bot sur le pont n'est pas pres de la salle des machines).
func _close_rank(me: PlayerState, at: Vector3) -> int:
	var v := me.pos - at
	var mine := v.x * v.x + v.z * v.z + 9.0 * v.y * v.y
	var rank := 0
	for q in world.players:
		if not q.active or not q.alive or not q.is_bot or q.team != SQUAD or q.id == me.id or q.in_vehicle():
			continue
		v = q.pos - at
		var other := v.x * v.x + v.z * v.z + 9.0 * v.y * v.y
		if other < mine or (other == mine and q.id < me.id):
			rank += 1
	return rank


func _squad_objective(p: PlayerState) -> BotObjective:
	var o := BotObjective.go(Vector3.ZERO, 8.0)
	o.quiet = not ms.alarm
	var lz: Vector3 = layout["lz"]
	var lz_radius := float(layout["lz_radius"])
	var lookout: Vector3 = layout["lookout"]
	var shelter: Vector3 = layout["shelter"]
	var rally: Array = layout["rally"]
	var reserve: Array = layout["reserve"]

	# Courant (facultatif) : un bot s'en charge quand un humain y va.
	var power: Vector3 = ms.targets[POWER_TARGET]["pos"]
	if ms.status(MissionState.POWER) == MissionState.ACTIVE and _nearest_squad(power, true) < 20.0:
		o.position = power
		if _squad_rank(p, power) == 0:
			o.radius = MissionState.INTERACT_RANGE * 0.5
			o.interact = true
			return o

	var cur := ms.current()
	match cur:
		MissionState.LOOKOUT:
			# Deux bots montent vers le guetteur (on ne le voit que de pres, dans l'ombre) ; les autres
			# attendent en bas.
			var rank := _squad_rank(p, lookout)
			o.position = lookout if rank < 2 else rally[MissionState.LOOKOUT]
			o.radius = 1.5 if rank < 2 else 6.0
		MissionState.CARGO, MissionState.SABOTAGE:
			if ms.detonation > 0.0:
				o.position = shelter      # a l'abri des charges
				o.radius = 4.0
				o.urgent = true
			else:
				# Chaque cible restante revient aux deux bots les plus proches (un bot coince ne bloque pas
				# l'objectif) ; les autres couvrent.
				var cargo := cur == MissionState.CARGO
				var first := CARGO_FIRST if cargo else ENGINE_TARGET
				var last := ENGINE_TARGET if cargo else ARMS_TARGET + 1
				var best_rank := 2
				var best := last
				for i in range(first, last):
					if ms.targets[i]["done"]:
						continue
					var rank := _close_rank(p, ms.targets[i]["pos"])
					if rank < best_rank:
						best_rank = rank
						best = i
				if best < last:
					o.position = ms.targets[best]["pos"]
					o.radius = MissionState.INTERACT_RANGE * 0.5
					o.interact = true
					return o
				o.kind = BotObjective.DEFEND
				o.position = shelter
				o.radius = 3.0
				o.has_watch_point = true
				o.watch_point = lz if reserve.is_empty() else reserve[0]["pos"]
		MissionState.MANIFEST:
			if ms.intel == MissionState.INTEL_CARRIED:
				if ms.intel_carrier == p.id:
					o.position = layout["intel_drop"]
					o.radius = 3.0
					o.urgent = true
				else:
					o.position = world.players[ms.intel_carrier].pos      # escorte
					o.radius = 6.0
			else:
				o.position = ms.intel_pos
				if _close_rank(p, ms.intel_pos) < 2:
					o.radius = 0.5 if ms.intel == MissionState.INTEL_DROPPED else MissionState.INTERACT_RANGE * 0.5
					o.interact = ms.intel == MissionState.INTEL_IN_PLACE
					o.urgent = ms.intel == MissionState.INTEL_DROPPED
				else:
					o.radius = 8.0
		MissionState.RAID_EXTRACTION:
			o.position = lz
			if Defs.dist_xz(p.pos, lz) < lz_radius:
				o.kind = BotObjective.DEFEND
				o.radius = lz_radius * 0.6
				o.has_watch_point = true
				var spawns: Array = layout["wave_spawns"]
				o.watch_point = layout["fob"] if spawns.is_empty() else spawns[0]
			else:
				o.radius = lz_radius * 0.5
		_:
			return super._squad_objective(p)
	return o


func _enemy_objective(p: PlayerState) -> BotObjective:
	var u := unit[p.id]
	var enemy: Variant = nearest_enemy_pos(p)
	var found := enemy != null
	var near := found and (enemy as Vector3).distance_to(p.pos) < 45.0
	var posts: Array = layout["posts"]
	var reserve: Array = layout["reserve"]
	var lookout: Vector3 = layout["lookout"]
	# Avant l'alerte : personne pour cible (la regle du mode decide) ; un garde qui a remarque quelqu'un le
	# regarde (une ronde s'arrete pour regarder).
	var suspect := ms.suspect[p.id]
	var suspicious := not ms.alarm and ms.suspicion[p.id] > 0.0 and suspect >= 0 and suspect < Defs.MAX_PLAYERS \
		and world.players[suspect].alive
	var o: BotObjective
	if u == LOOKOUT_UNIT:
		var usual := Vector3(lookout.x, 0.0, 0.0)
		o = BotObjective.defend(lookout, 1.0, enemy if ms.alarm and found else (world.players[suspect].pos if suspicious else usual))
		o.view_distance = LOOKOUT_VIEW
	elif u >= 0 and u < posts.size():
		var post: Dictionary = posts[u]
		# Alerte : un garde sur deux part a la chasse.
		if ms.alarm and role[p.id] % 2 == 1 and found:
			return super.bot_objective(p)
		o = BotObjective.defend(post["pos"], 1.5, enemy if ms.alarm and near else (world.players[suspect].pos if suspicious else post["watch"]))
	elif u >= ROUND_UNIT and u < ROUND_UNIT + _rounds:
		if ms.alarm:
			return super.bot_objective(p)
		if suspicious:
			o = BotObjective.defend(p.pos, 0.5, world.players[suspect].pos)
		else:
			var k := u - ROUND_UNIT
			var round: Array = layout["rounds"][k]
			o = BotObjective.go(round[_round_step[k] % round.size()], 1.5)
	elif u == RESERVE_UNIT:
		# Reserve : au hangar jusqu'a l'alerte, puis vers le point de l'alerte, et la chasse.
		if not ms.alarm and role[p.id] < reserve.size():
			var place: Dictionary = reserve[role[p.id]]
			o = BotObjective.defend(place["pos"], 1.0, world.players[suspect].pos if suspicious else place["watch"])
		elif near:
			return super.bot_objective(p)
		else:
			o = BotObjective.go(_alarm_at, 6.0)
	elif u == WAVE_UNIT:
		if near:
			return super.bot_objective(p)
		o = BotObjective.go(layout["lz"], 8.0)
	else:
		return super.bot_objective(p)
	o.unaware = not ms.alarm
	return o
