class_name MissionBase
extends GameMode
## Base commune des missions (Val de Corre : mission_valley.gd ; raids : mission_raid.gd), sur l'hote
## seulement : escouade Bleue (humains et bots) contre des bots Rouges qui n'apparaissent qu'une fois ;
## objectif 0 facultatif, puis une suite d'objectifs enchaines.

const SQUAD := Defs.MISSION_SQUAD
const ENEMY := Defs.MISSION_ENEMY
const NO_UNIT := -1

var ms: MissionState
var layout: Dictionary
var unit: Array[int] = []        # unite de chaque bot Rouge (garnison, patrouille, renfort)
var role: Array[int] = []

# Commandement de l'escouade
var _trail: Array[Vector3] = []  # piste du chef, un point par metre, le plus recent d'abord
var _hold_pos: Array[Vector3] = []
var _hold_known: Array[bool] = []
var _order_facing := Vector3(0, 0, -1)
var _previous_order := MissionState.ORDER_FOLLOW
var _eliminator := -1
var _command_started := false


func _setup_mission() -> void:
	ms = world.mission
	layout = world.map.mission
	ms.reset()
	ms.scenario = int(layout["scenario"])
	unit.resize(Defs.MAX_PLAYERS)
	unit.fill(NO_UNIT)
	role.resize(Defs.MAX_PLAYERS)
	role.fill(0)
	_hold_pos.resize(Defs.MAX_PLAYERS)
	_hold_known.resize(Defs.MAX_PLAYERS)
	_hold_known.fill(false)
	_trail.clear()
	_previous_order = MissionState.ORDER_FOLLOW
	_eliminator = -1
	_command_started = false
	# Une nouvelle manche repart d'une garnison neuve.
	for p in world.players:
		if p.active and p.is_bot and p.team == ENEMY:
			world.remove_player(p.id)


func is_team_mode() -> bool:
	return true


func choose_team(_is_bot: bool) -> int:
	return SQUAD


func update_bot_population() -> void:
	_fill_squad(SQUAD)


func make_room() -> void:
	_remove_one_bot(SQUAD)


func can_respawn(p: PlayerState) -> bool:
	if p.team == ENEMY:
		return p.deaths == 0      # garnisons et renforts n'apparaissent qu'une fois
	return p.respawn_timer <= 0.0


func on_time_up() -> void:
	world.end_match(ENEMY)


func on_kill(_killer: int, victim: int) -> void:
	_drop_intel(victim)


func on_player_removed(id: int) -> void:
	_drop_intel(id)
	unit[id] = NO_UNIT


# ---------------------------------------------------------------------------
# Commandement de l'escouade
# ---------------------------------------------------------------------------
# Le chef (World.squad_leader : l'humain en solo, l'hote en reseau) donne un ordre a ses bots : suivez-moi
# (en file sur ses pas), tenez la position, allez la (point vise), objectif (ils remplissent la mission
# d'eux-memes), eliminez la cible, et une regle de tir (« ne tirez pas » : seulement si le chef tire, si on
# les touche, ou a l'alerte).

func squad_order(by: int, order: int, point: Vector3, target: int) -> bool:
	if ms.leader < 0 or by != ms.leader or order < 0 or order >= MissionState.ORDER_COUNT or not ms.active():
		return false
	var leader := world.players[by]
	if order == MissionState.ORDER_ELIMINATE:
		if target < 0 or target >= Defs.MAX_PLAYERS or not world.players[target].active or not world.players[target].alive \
				or world.players[target].team != ENEMY:
			return false
		if ms.order != MissionState.ORDER_ELIMINATE:
			_previous_order = ms.order
		ms.order_target = target
		_eliminator = -1
	else:
		ms.order_target = -1
	if order == MissionState.ORDER_MOVE:
		ms.order_pos = Vector3(point.x, world.floor_below(point.x, point.z, point.y + 0.5), point.z)
	_hold_known.fill(false)
	if order == MissionState.ORDER_HOLD:
		for p in world.players:
			if p.active and p.alive and p.is_bot and p.team == SQUAD:
				_hold_pos[p.id] = p.pos
				_hold_known[p.id] = true
	_order_facing = Defs.flat_forward(leader.yaw)
	ms.order = order
	_squad_event(by, order)
	return true


func squad_hold_fire(by: int, hold: bool) -> bool:
	if ms.leader < 0 or by != ms.leader or not ms.active():
		return false
	ms.hold_fire = hold
	_squad_event(by, MissionState.FIRE_RULE_EVENT)
	return true


## A chaque pas, avant le reste : chef (et ordres par defaut a son arrivee), piste qu'il laisse, cible a
## eliminer (abattue : on reprend l'ordre precedent).
func _update_squad_command() -> void:
	var leader := world.squad_leader
	if leader < 0 or leader >= Defs.MAX_PLAYERS or not world.players[leader].active or world.players[leader].team != SQUAD:
		leader = -1
	if leader != ms.leader:
		ms.leader = leader
		_trail.clear()
		if leader < 0:
			ms.order = MissionState.ORDER_OBJECTIVE
			ms.order_target = -1
		elif not _command_started:
			# Premier chef : l'escouade le suit, et (raid) ne tire pas tant qu'on ne l'a pas repere.
			_command_started = true
			ms.order = MissionState.ORDER_FOLLOW
			ms.hold_fire = _default_hold_fire()
	if leader < 0:
		return
	# Piste du chef : un point par metre parcouru a pied (une reapparition ou un vehicule la coupent).
	var l := world.players[leader]
	if not l.alive or l.in_vehicle():
		_trail.clear()
	elif _trail.is_empty() or _trail[0].distance_to(l.pos) > 6.0:
		_trail.assign([l.pos])
	elif _trail[0].distance_to(l.pos) >= 1.0:
		_trail.push_front(l.pos)
		if _trail.size() > 60:
			_trail.pop_back()
	if ms.order == MissionState.ORDER_ELIMINATE:
		var valid := ms.order_target >= 0 and ms.order_target < Defs.MAX_PLAYERS
		var t := world.players[ms.order_target if valid else 0]
		if not valid or not t.active or not t.alive:
			world.push_event({"type": Defs.EV_SQUAD_TARGET_DOWN, "a": t.last_attacker if valid else -1, "b": -1, "team": SQUAD,
				"pos": t.pos, "value": 0})
			ms.order = _previous_order
			ms.order_target = -1
			_eliminator = -1
		elif _eliminator < 0 or not world.players[_eliminator].active or not world.players[_eliminator].alive \
				or world.players[_eliminator].team != SQUAD:
			# Le bot a pied le plus proche de la cible (la hauteur compte triple : etages, ponts).
			var best := 1e18
			_eliminator = -1
			for p in world.players:
				if not p.active or not p.alive or not p.is_bot or p.team != SQUAD or p.in_vehicle():
					continue
				var d := p.pos - t.pos
				var score := d.x * d.x + d.z * d.z + 9.0 * d.y * d.y
				if score < best:
					best = score
					_eliminator = p.id


## Raid : discretion (avant l'alerte) ; on marche, pistolet a silencieux en main.
func _stealthy() -> bool:
	return false


## Regle de tir a l'arrivee du chef (raid : « ne tirez pas »).
func _default_hold_fire() -> bool:
	return false


## Ce que fait un bot de l'escouade de lui-meme (ordre Objectif, pas de chef, bot dans un vehicule).
func _squad_objective(_p: PlayerState) -> BotObjective:
	return super.bot_objective(_p)


func _station(o: BotObjective, p: PlayerState, at: Vector3, facing: Vector3, reach: float) -> void:
	if Defs.dist_xz(p.pos, at) < reach and absf(p.pos.y - at.y) < 1.5:
		o.kind = BotObjective.DEFEND
		o.radius = 0.6
		o.has_watch_point = true
		o.watch_point = at + facing * 20.0 + Vector3(0, 1.5, 0)
	else:
		o.kind = BotObjective.GOTO
		o.radius = 0.8
	o.position = at
	o.no_chase = true


## Objectif d'un bot de l'escouade : l'ordre du chef, ou ce qu'il fait de lui-meme, puis la regle de tir.
func _command_squad(p: PlayerState) -> BotObjective:
	if ms.leader < 0 or p.in_vehicle():
		return _with_fire_rule(_squad_objective(p))
	var leader := world.players[ms.leader]
	var o := BotObjective.new()
	# Eliminez : « ne tirez pas », le bot le plus proche s'approche seul, sans bruit ; au tir libre, toute
	# l'escouade converge sur la cible. Des qu'ils la voient, ils la visent et tirent.
	var together := not ms.hold_fire
	if ms.order == MissionState.ORDER_ELIMINATE and (p.id == _eliminator or together) and ms.order_target >= 0:
		var t := world.players[ms.order_target]
		o.kind = BotObjective.GOTO
		o.position = t.pos
		o.radius = 8.0 if together else 0.8
		o.attack = t.id
		o.quiet = _stealthy()
		o.crouch = _stealthy() and not together
		o.knife = _stealthy() and not together      # seul et sans bruit : au couteau, dans le dos
		return _with_fire_rule(o)
	var order := _previous_order if ms.order == MissionState.ORDER_ELIMINATE else ms.order
	var rank := _squad_slot(p)
	match order:
		MissionState.ORDER_FOLLOW:
			if not leader.alive:
				_station(o, p, p.pos, Defs.flat_forward(p.yaw), 99.0)      # chef tombe : on tient la ou l'on est
			elif leader.in_vehicle():
				o.kind = BotObjective.GOTO      # il monte a bord du vehicule du chef (BotBrain)
				o.position = leader.pos
				o.radius = 3.0
			else:
				_station(o, p, _trail_point(leader, 2.5 + 1.8 * rank), Defs.flat_forward(leader.yaw), 2.5)
		MissionState.ORDER_HOLD:
			_station(o, p, _hold_pos[p.id] if _hold_known[p.id] else p.pos, _order_facing, 2.0)
		MissionState.ORDER_MOVE:
			# En etoile autour du point : le premier dessus, les autres a 1,8 m.
			var a := rank * 1.2566
			var at := ms.order_pos + (Vector3.ZERO if rank == 0 else Vector3(cos(a) * 1.8, 0.0, sin(a) * 1.8))
			_station(o, p, at, _order_facing, 2.0)
		_:
			return _with_fire_rule(_squad_objective(p))
	o.quiet = _stealthy() or (leader.alive and leader.crouching)
	o.crouch = leader.alive and leader.crouching and not leader.in_vehicle()
	return _with_fire_rule(o)


## « Ne tirez pas » : personne pour cible de soi-meme, sauf si le chef vient de tirer.
func _with_fire_rule(o: BotObjective) -> BotObjective:
	if ms.hold_fire and ms.leader >= 0:
		var leader := world.players[ms.leader]
		o.unaware = not (leader.alive and leader.time_since_shot < 3.0)
	return o


## Place du bot dans l'escouade (a pied, hors du chef), par numero : stable d'un pas a l'autre.
func _squad_slot(me: PlayerState) -> int:
	var rank := 0
	for q in world.players:
		if q.active and q.alive and q.is_bot and q.team == SQUAD and not q.in_vehicle() and q.id < me.id:
			rank += 1
	return rank


## Point de la piste du chef a `back` metres derriere lui (le long du chemin qu'il a pris).
func _trail_point(leader: PlayerState, back: float) -> Vector3:
	var last := leader.pos
	var left := back
	for p in _trail:
		var d := last.distance_to(p)
		if d >= left:
			return last + (p - last) * (left / maxf(d, 0.001))
		left -= d
		last = p
	if _trail.size() > 1:
		return last      # piste trop courte : le bout
	# Pas encore de piste : derriere lui.
	var behind := leader.pos - Defs.flat_forward(leader.yaw) * back
	return behind if world.line_of_sight(leader.pos + Vector3(0, 0.5, 0), behind + Vector3(0, 0.5, 0)) else leader.pos


func _squad_event(by: int, what: int) -> void:
	world.push_event({"type": Defs.EV_SQUAD_ORDER, "a": by, "b": what, "value": 1 if ms.hold_fire else 0, "team": SQUAD,
		"pos": world.players[by].pos})


# ---------------------------------------------------------------------------
# Outils des missions
# ---------------------------------------------------------------------------

## Les ennemis tombes quittent la partie (leur place sert aux renforts suivants).
func _remove_fallen_enemies() -> void:
	for p in world.players:
		if p.active and p.is_bot and p.team == ENEMY and not p.alive and p.deaths > 0 and p.respawn_timer < -3.0:
			world.remove_player(p.id)


func _nearest_squad(at: Vector3, humans_only := false) -> float:
	var best := 1e9
	for q in world.players:
		if q.active and q.alive and q.team == SQUAD and (not humans_only or not q.is_bot):
			best = minf(best, Defs.dist_xz(q.pos, at))
	return best


func _enemies_near(at: Vector3, radius: float) -> int:
	var n := 0
	for q in world.players:
		if q.active and q.alive and q.team == ENEMY and Defs.dist_xz(q.pos, at) < radius:
			n += 1
	return n


## Rang de `me` parmi les bots Bleus a pied, du plus proche de `at` au plus loin.
func _squad_rank(me: PlayerState, at: Vector3) -> int:
	var d := Defs.dist_xz(me.pos, at)
	var rank := 0
	for q in world.players:
		if not q.active or not q.alive or not q.is_bot or q.team != SQUAD or q.id == me.id or q.in_vehicle():
			continue
		var dq := Defs.dist_xz(q.pos, at)
		if dq < d or (dq == d and q.id < me.id):
			rank += 1
	return rank


func _human_near(at: Vector3, radius: float) -> bool:
	for q in world.players:
		if q.active and q.alive and not q.is_bot and q.team == SQUAD and Defs.dist_xz(q.pos, at) < radius:
			return true
	return false


func _mission_event(type: int, objective: int, actor := -1, b := 0, pos: Variant = null) -> void:
	world.push_event({"type": type, "value": objective, "a": actor, "b": b, "team": SQUAD,
		"pos": pos if pos != null else ms.objectives[objective]["pos"]})


## Objectif rempli (300 points a qui l'a rempli). Hors du facultatif (0) et du dernier, ouvre le suivant.
func _complete(o: int, actor := -1) -> void:
	var st: Dictionary = ms.objectives[o]
	if int(st["status"]) == MissionState.DONE:
		return
	st["status"] = MissionState.DONE
	st["progress"] = 1.0
	_mission_event(Defs.EV_OBJECTIVE_COMPLETED, o, actor)
	if actor >= 0 and actor < Defs.MAX_PLAYERS and world.players[actor].active:
		world.players[actor].score += 300
	if o == 0 or o == MissionState.OBJECTIVE_COUNT - 1:
		return
	var next := o + 1
	ms.objectives[next]["status"] = MissionState.ACTIVE
	_mission_event(Defs.EV_OBJECTIVE_ACTIVATED, next)
	_on_activated(next)


func _on_activated(_objective: int) -> void:
	pass


## Progression d'une cible : un Bleu a pied, a portee, maintient Utiliser. Renvoie l'acteur quand la cible
## est remplie, -1 sinon.
func _interact(t: Dictionary, duration: float, dt: float) -> int:
	if t["done"]:
		return -1
	var actor := -1
	var at: Vector3 = t["pos"]
	for p in world.players:
		if not p.active or not p.alive or p.team != SQUAD or p.in_vehicle() or not p.has(Defs.BTN_USE):
			continue
		if Defs.dist_xz(p.pos, at) <= MissionState.INTERACT_RANGE and absf(p.pos.y - at.y) < 1.5:
			actor = p.id
			break
	if actor < 0:
		return -1
	t["progress"] = minf(1.0, float(t["progress"]) + dt / duration)
	if float(t["progress"]) < 1.0:
		return -1
	t["done"] = true
	return actor


## Documents (objectif `objective`, cible `target`) : on les prend en maintenant Utiliser, on les porte
## jusqu'au point de depot ; le porteur tombe, ils restent au sol.
func _update_carry(objective: int, target: int, take_time: float, dt: float) -> void:
	var st: Dictionary = ms.objectives[objective]
	if int(st["status"]) != MissionState.ACTIVE:
		return
	var drop: Vector3 = layout["intel_drop"]
	var t: Dictionary = ms.targets[target]
	match ms.intel:
		MissionState.INTEL_IN_PLACE:
			var actor := _interact(t, take_time, dt)
			st["progress"] = 0.25 * float(t["progress"])
			if actor >= 0:
				ms.intel = MissionState.INTEL_CARRIED
				ms.intel_carrier = actor
				_mission_event(Defs.EV_INTEL_TAKEN, objective, actor)
		MissionState.INTEL_CARRIED:
			var c := world.players[ms.intel_carrier]
			ms.intel_pos = c.pos
			var total := maxf(1.0, Defs.dist_xz(t["pos"], drop))
			st["progress"] = maxf(st["progress"], 0.25 + 0.75 * (1.0 - minf(1.0, Defs.dist_xz(c.pos, drop) / total)))
			if Defs.dist_xz(c.pos, drop) < 8.0:
				ms.intel = MissionState.INTEL_DELIVERED
				ms.intel_pos = drop
				var carrier := ms.intel_carrier
				ms.intel_carrier = -1
				_complete(objective, carrier)
		MissionState.INTEL_DROPPED:
			for p in world.players:
				if p.active and p.alive and p.team == SQUAD and not p.in_vehicle() and Defs.dist_xz(p.pos, ms.intel_pos) < 1.5 \
						and absf(p.pos.y - ms.intel_pos.y) < 1.5:
					ms.intel = MissionState.INTEL_CARRIED
					ms.intel_carrier = p.id
					_mission_event(Defs.EV_INTEL_TAKEN, objective, p.id)
					break
	st["pos"] = drop if ms.intel == MissionState.INTEL_CARRIED else ms.intel_pos


func _drop_intel(id: int) -> void:
	if ms == null or ms.intel != MissionState.INTEL_CARRIED or ms.intel_carrier != id:
		return
	var at := world.players[id].pos
	ms.intel = MissionState.INTEL_DROPPED
	ms.intel_carrier = -1
	ms.intel_pos = Vector3(at.x, world.floor_below(at.x, at.z, at.y + 0.1), at.z)
	_mission_event(Defs.EV_INTEL_DROPPED, ms.carry_objective(), id, 0, ms.intel_pos)


## Bot Rouge de l'unite `p_unit` (garnison, renfort) ; `sniper` : fusil de precision. -1 si la partie est pleine.
func _add_enemy(p_unit: int, p_role: int, sniper: bool) -> int:
	if world.active_count() >= Defs.MAX_PLAYERS:
		return -1
	var id := world.add_bot(ENEMY, settings["bot_skill"])
	if id < 0:
		return -1
	unit[id] = p_unit
	role[id] = p_role
	if sniper:
		for c: Dictionary in world.players[id].classes:
			c["primary"] = Defs.W_SNIPER
	return id


## Apparition des Bleus : au ralliement du dernier objectif principal rempli.
func _rally() -> Vector3:
	var pos: Vector3 = layout["fob"]
	var rally: Array = layout["rally"]
	for i in range(1, MissionState.OBJECTIVE_COUNT):
		if ms.status(i) == MissionState.DONE:
			pos = rally[i]
	return pos


func _pick(list: Array, fallback: Vector3) -> Vector3:
	return fallback if list.is_empty() else list[world.rng.randi_range(0, list.size() - 1)]


func _spawn_at(p: PlayerState, pos: Vector3, facing: Vector3) -> Dictionary:
	pos.y = world.floor_below(pos.x, pos.z, pos.y + 0.3)
	return {"pos": pos, "yaw": Defs.yaw_of(facing - pos), "team": p.team}


func _squad_scale() -> float:
	return clampf(float(settings["players_per_team"]) / 6.0, 0.67, 1.34)
