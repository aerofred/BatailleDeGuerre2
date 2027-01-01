class_name ValleyMission
extends MissionBase
## Mission du Val de Corre (2,4 km) : relais radio (facultatif), documents du village, tete de pont,
## convoi du genie, depot de carburant, extraction a l'aerodrome. Les garnisons ne deviennent reelles
## qu'a l'approche de l'escouade ; deux patrouilles en jeep parcourent la route.

# Unite d'un bot Rouge : site de sa garnison (0 a 5), patrouille, ou renfort.
const PATROL_UNIT := 16          # + indice de la patrouille
const COUNTER_UNIT := 32         # contre-attaque du pont
const WAVE_UNIT := 33            # vagues de l'extraction
const SITE_COUNT := 6
enum { SITE_FOB, SITE_RELAY, SITE_VILLAGE, SITE_BRIDGE, SITE_DEPOT, SITE_AIRFIELD }

const ACTIVATION := 380.0        # garnison reelle a moins de rayon + ACTIVATION d'un Bleu
const DEACTIVATION := 450.0      # rendue a sa reserve au-dela (bots loin de tout Bleu)
const PATROL_SPEED := 8.0        # patrouille virtuelle (m/s le long de sa route)
const PATROL_WAKE := 320.0       # la patrouille devient reelle a cette distance d'un Bleu
const PATROL_SLEEP := 700.0
const CHARGE_TIME := 6.0         # relais
const INTEL_TIME := 3.0
const DEPOT_CHARGE_TIME := 8.0
const DETONATION_DELAY := 10.0
const BRIDGE_HOLD_TIME := 90.0
const CONVOY_ARRIVAL := 15.0
const TRANSPORT_DISTANCE := 300.0      # un bot a pied plus loin de son objectif prend une jeep
const DEPOT_CHARGES := 3
const DEPOT_TARGETS_FIRST := 2         # cibles : relais, documents, puis les charges du depot

var _garrisons: Array[Dictionary] = []      # {remaining, active}
var _patrols: Array[Dictionary] = []        # {vehicle, s, dir, length, real, dead, crews, waypoint}
var _manage_timer := 0.0
var _pending := 0                # renforts a faire apparaitre des que des places se liberent
var _pending_unit := COUNTER_UNIT
var _counter_launched := false
var _convoy_alive := false
var _convoy_start := Vector3.ZERO
var _last_planter := -1


func start() -> void:
	_setup_mission()
	var rng := world.rng
	# Cibles : le relais, les documents (maison tiree au sort), trois cuves sur cinq.
	ms.targets.append({"pos": layout["relay_target"], "progress": 0.0, "done": false, "objective": MissionState.RELAY})
	var candidates: Array = layout["intel_candidates"]
	var intel: Vector3 = candidates[rng.randi_range(0, candidates.size() - 1)]
	ms.targets.append({"pos": intel, "progress": 0.0, "done": false, "objective": MissionState.INTEL})
	var tanks: Array = (layout["depot_tanks"] as Array).duplicate()
	for i in range(tanks.size() - 1, 0, -1):
		var k := rng.randi_range(0, i)
		var tmp: Vector3 = tanks[i]
		tanks[i] = tanks[k]
		tanks[k] = tmp
	for i in mini(DEPOT_CHARGES, tanks.size()):
		ms.targets.append({"pos": tanks[i], "progress": 0.0, "done": false, "objective": MissionState.DEPOT})
	ms.intel_pos = intel

	var sites: Array = layout["sites"]
	ms.objectives[MissionState.RELAY]["pos"] = layout["relay_target"]
	ms.objectives[MissionState.INTEL]["pos"] = intel
	ms.objectives[MissionState.BRIDGE]["pos"] = layout["bridge_hold"]
	ms.objectives[MissionState.DEPOT]["pos"] = sites[SITE_DEPOT]["center"]
	ms.objectives[MissionState.EXTRACTION]["pos"] = layout["lz"]
	ms.objectives[MissionState.RELAY]["status"] = MissionState.ACTIVE
	ms.objectives[MissionState.INTEL]["status"] = MissionState.ACTIVE
	var convoy_spawn := int(layout["convoy_spawn"])
	for i in Defs.MAX_VEHICLES:
		if convoy_spawn >= 0 and world.vehicles[i].active and world.vehicles[i].spawn_index == convoy_spawn:
			ms.convoy = i
	ms.objectives[MissionState.CONVOY]["pos"] = world.vehicles[ms.convoy].pos if ms.convoy >= 0 else layout["rally"][MissionState.BRIDGE]

	_garrisons.clear()
	for s in SITE_COUNT:
		_garrisons.append({"remaining": roundi(float(sites[s]["garrison"]) * _squad_scale()), "active": false})
	_patrols.clear()
	var routes: Array = layout["patrols"]
	var patrol_vehicles: Array = layout["patrol_vehicles"]
	for k in mini(routes.size(), patrol_vehicles.size()):
		var length := _route_length(routes[k])
		_patrols.append({"vehicle": int(patrol_vehicles[k]), "s": rng.randf_range(0.0, length), "dir": 1.0 if rng.randf() < 0.5 else -1.0,
			"length": length, "real": false, "dead": false, "crews": 2, "waypoint": 0})
	_manage_timer = 0.0
	_pending = 0
	_pending_unit = COUNTER_UNIT
	_counter_launched = false
	_convoy_alive = false
	_last_planter = -1
	update_bot_population()


func choose_spawn(p: PlayerState) -> Dictionary:
	var rng := world.rng
	var u := unit[p.id]
	var sites: Array = layout["sites"]
	if p.team == SQUAD:
		var pos := _rally() + Vector3(rng.randf_range(-5.0, 5.0), 0.0, rng.randf_range(-5.0, 5.0))
		var cur := ms.current()
		return _spawn_at(p, pos, ms.objectives[cur if cur < MissionState.OBJECTIVE_COUNT else MissionState.EXTRACTION]["pos"])
	if u >= 0 and u < SITE_COUNT:
		var site: Dictionary = sites[u]
		return _spawn_at(p, _pick(site["spawns"], site["center"]), site["watch"])
	if u >= PATROL_UNIT and u < COUNTER_UNIT:
		var v := world.vehicles[int(_patrols[u - PATROL_UNIT]["vehicle"])]
		return _spawn_at(p, v.pos + Defs.flat_right(v.yaw) * 3.0, v.pos + Defs.flat_forward(v.yaw))
	var wave := u == WAVE_UNIT
	var list: Array = layout["wave_spawns"] if wave else layout["counter_spawns"]
	return _spawn_at(p, _pick(list, sites[SITE_AIRFIELD]["center"]), layout["lz"] if wave else layout["bridge_hold"])


func tick(dt: float) -> void:
	_update_squad_command()
	_remove_fallen_enemies()
	_manage_timer -= dt
	if _manage_timer <= 0.0:
		_manage_garrisons()
		_manage_patrols(0.5)
		_spawn_pending()
		_manage_timer = 0.5
	_update_relay(dt)
	_update_carry(MissionState.INTEL, 1, INTEL_TIME, dt)
	_update_bridge(dt)
	_update_convoy()
	_update_depot(dt)
	_update_extraction(dt)
	world.team_scores[SQUAD] = ms.completed()


func bot_objective(p: PlayerState) -> BotObjective:
	return _command_squad(p) if p.team == SQUAD else _enemy_objective(p)


func _on_activated(next: int) -> void:
	if next == MissionState.CONVOY and ms.convoy < 0:
		_complete(MissionState.CONVOY)      # vehicules desactives : pas de convoi


func _relay_down() -> bool:
	return ms.status(MissionState.RELAY) == MissionState.DONE


# --- Routes des patrouilles ----------------------------------------------------------------

static func _route_length(route: Array) -> float:
	var length := 0.0
	for i in range(1, route.size()):
		length += Defs.dist_xz(route[i - 1], route[i])
	return length


## [point, lacet, segment] a l'abscisse `s` de la route.
static func _route_point(route: Array, s: float) -> Array:
	for i in range(1, route.size()):
		var a: Vector3 = route[i - 1]
		var b: Vector3 = route[i]
		var seg := Defs.dist_xz(a, b)
		if s <= seg or i + 1 == route.size():
			return [a.lerp(b, clampf(s / maxf(seg, 0.01), 0.0, 1.0)), Defs.yaw_of(b - a), i]
		s -= seg
	return [route[0] if not route.is_empty() else Vector3.ZERO, 0.0, 1]


## Abscisse sur la route du point le plus proche de `p`.
static func _route_project(route: Array, p: Vector3) -> float:
	var best := 1e9
	var at := 0.0
	var s := 0.0
	for i in range(1, route.size()):
		var a: Vector3 = route[i - 1]
		var d: Vector3 = route[i] - a
		var length := Defs.dist_xz(route[i - 1], route[i])
		var t := clampf(((p.x - a.x) * d.x + (p.z - a.z) * d.z) / (length * length), 0.0, 1.0) if length > 0.01 else 0.0
		var dist := Defs.dist_xz(a + d * t, p)
		if dist < best:
			best = dist
			at = s + t * length
		s += length
	return at


# --- Objectifs ---------------------------------------------------------------------------------

func _update_relay(dt: float) -> void:
	var st: Dictionary = ms.objectives[MissionState.RELAY]
	if int(st["status"]) != MissionState.ACTIVE:
		return
	var t: Dictionary = ms.targets[0]
	var actor := _interact(t, CHARGE_TIME, dt)
	st["progress"] = t["progress"]
	if actor >= 0:
		world.explode(t["pos"] + Vector3(2.3, 1.5, 0.0), actor, Defs.W_NONE, 6.0, 120.0)
		_complete(MissionState.RELAY, actor)


func _update_bridge(dt: float) -> void:
	var st: Dictionary = ms.objectives[MissionState.BRIDGE]
	if int(st["status"]) != MissionState.ACTIVE:
		return
	var hold: Vector3 = layout["bridge_hold"]
	var radius := float(layout["bridge_radius"])
	var squad := 0
	for p in world.players:
		if p.active and p.alive and p.team == SQUAD and Defs.dist_xz(p.pos, hold) <= radius and absf(p.pos.y - hold.y) < 4.0:
			squad += 1
	if squad > 0 and _enemies_near(hold, radius) == 0:
		if float(st["progress"]) == 0.0 and not _counter_launched:
			_counter_launched = true
			var count := 3 if _relay_down() else 6
			_pending += count
			_pending_unit = COUNTER_UNIT
			var spawns: Array = layout["counter_spawns"]
			world.push_event({"type": Defs.EV_REINFORCEMENTS, "value": count, "a": -1, "b": 0, "team": ENEMY,
				"pos": hold if spawns.is_empty() else spawns[0]})
		st["progress"] = minf(1.0, float(st["progress"]) + dt / BRIDGE_HOLD_TIME)
	if float(st["progress"]) >= 1.0:
		_complete(MissionState.BRIDGE)


func _update_convoy() -> void:
	var st: Dictionary = ms.objectives[MissionState.CONVOY]
	if int(st["status"]) != MissionState.ACTIVE or ms.convoy < 0:
		return
	var v := world.vehicles[ms.convoy]
	if not v.active:
		if _convoy_alive:
			_convoy_alive = false
			st["progress"] = 0.0
			_mission_event(Defs.EV_CONVOY_LOST, MissionState.CONVOY)
		return
	if not _convoy_alive:
		_convoy_alive = true
		_convoy_start = v.pos
	st["pos"] = v.pos
	var end: Vector3 = layout["convoy_end"]
	var total := maxf(1.0, Defs.dist_xz(_convoy_start, end))
	st["progress"] = clampf(1.0 - Defs.dist_xz(v.pos, end) / total, 0.0, 0.99)
	if Defs.dist_xz(v.pos, end) < CONVOY_ARRIVAL:
		_complete(MissionState.CONVOY, v.occupants[0])


func _update_depot(dt: float) -> void:
	var st: Dictionary = ms.objectives[MissionState.DEPOT]
	if int(st["status"]) != MissionState.ACTIVE:
		return
	var planted := 0
	var sum := 0.0
	for i in range(DEPOT_TARGETS_FIRST, ms.targets.size()):
		var t: Dictionary = ms.targets[i]
		var actor := _interact(t, DEPOT_CHARGE_TIME, dt)
		if actor >= 0:
			_last_planter = actor
			var count := 0
			for j in range(DEPOT_TARGETS_FIRST, ms.targets.size()):
				if ms.targets[j]["done"]:
					count += 1
			_mission_event(Defs.EV_CHARGE_PLANTED, MissionState.DEPOT, actor, count, t["pos"])
		if t["done"]:
			planted += 1
		sum += float(t["progress"])
	var total := ms.targets.size() - DEPOT_TARGETS_FIRST
	st["progress"] = 0.9 * sum / maxf(1.0, total)
	if planted < total:
		return
	if ms.detonation <= 0.0:
		ms.detonation = DETONATION_DELAY
		return
	ms.detonation -= dt
	st["progress"] = 0.9 + 0.1 * (1.0 - ms.detonation / DETONATION_DELAY)
	if ms.detonation > 0.0:
		return
	ms.detonation = 0.0
	for i in range(DEPOT_TARGETS_FIRST, ms.targets.size()):      # sommet de la cuve, a 4,8 m a l'est du point de charge
		world.explode(ms.targets[i]["pos"] + Vector3(4.8, 6.5, 0.0), _last_planter, Defs.W_NONE, 12.0, 200.0)
	_complete(MissionState.DEPOT, _last_planter)


func _update_extraction(dt: float) -> void:
	var st: Dictionary = ms.objectives[MissionState.EXTRACTION]
	if int(st["status"]) != MissionState.ACTIVE:
		return
	var lz: Vector3 = layout["lz"]
	if ms.wave == 0:
		if _nearest_squad(lz) <= float(layout["lz_radius"]):
			ms.wave_count = 2
			ms.wave_timer = 0.0
			ms.wave = 1
			_launch_wave()
		return
	# Vague en cours : terminee quand plus aucun de ses ennemis n'est debout (ni a venir).
	var alive := _pending > 0 and _pending_unit == WAVE_UNIT
	for p in world.players:
		if p.active and unit[p.id] == WAVE_UNIT and (p.alive or p.deaths == 0):
			alive = true
	st["progress"] = (float(ms.wave) - (1.0 if alive else 0.0)) / float(ms.wave_count)
	if alive:
		return
	if ms.wave >= ms.wave_count:
		_complete(MissionState.EXTRACTION)
		world.end_match(SQUAD)
		return
	if ms.wave_timer <= 0.0:
		ms.wave_timer = 12.0
	ms.wave_timer -= dt
	if ms.wave_timer <= 0.0:
		ms.wave += 1
		_launch_wave()


func _launch_wave() -> void:
	var count := maxi(2, (6 if ms.wave == 1 else 8) - (2 if _relay_down() else 0))
	_pending += count
	_pending_unit = WAVE_UNIT
	ms.wave_timer = 0.0
	world.push_event({"type": Defs.EV_REINFORCEMENTS, "value": count, "a": -1, "b": ms.wave, "team": ENEMY, "pos": layout["lz"]})


func _spawn_pending() -> void:
	while _pending > 0:
		if world.active_count() >= Defs.MAX_PLAYERS and not _free_slot():
			return      # plus de place : le reste arrive quand des places se liberent
		if _add_enemy(_pending_unit, _pending, false) < 0:
			return
		_pending -= 1


## Renforts prioritaires : le bot Rouge le plus loin de tout Bleu (a plus de 250 m) laisse sa place ; un
## defenseur retourne a la reserve de sa garnison.
func _free_slot() -> bool:
	var far := -1
	var farthest := 250.0
	for p in world.players:
		if not p.active or p.team != ENEMY or not p.is_bot or p.in_vehicle() or unit[p.id] == _pending_unit:
			continue
		var d := _nearest_squad(p.pos) if p.alive else 1e9
		if d > farthest:
			farthest = d
			far = p.id
	if far < 0:
		return false
	var u := unit[far]
	if world.players[far].alive and u >= 0 and u < SITE_COUNT:
		_garrisons[u]["remaining"] = int(_garrisons[u]["remaining"]) + 1
	world.remove_player(far)
	return true


func _manage_garrisons() -> void:
	var sites: Array = layout["sites"]
	for s in range(1, SITE_COUNT):
		var site: Dictionary = sites[s]
		var g: Dictionary = _garrisons[s]
		var nearest := _nearest_squad(site["center"])
		var radius := float(site["radius"])
		if not g["active"] and int(g["remaining"]) > 0 and nearest < radius + ACTIVATION:
			g["active"] = true
		if not g["active"]:
			continue
		if nearest > radius + DEACTIVATION:
			# Plus aucun Bleu alentour : les defenseurs loin de tout Bleu retournent a la reserve.
			var left := 0
			for p in world.players:
				if not p.active or unit[p.id] != s:
					continue
				if p.alive and _nearest_squad(p.pos) > 300.0:
					world.remove_player(p.id)
					g["remaining"] = int(g["remaining"]) + 1
				else:
					left += 1
			if left == 0:
				g["active"] = false
			continue
		var lookout_count: int = (site["lookouts"] as Array).size()
		while int(g["remaining"]) > 0:
			var present := 0
			var lookouts := 0
			for p in world.players:
				if p.active and unit[p.id] == s:
					present += 1
					if role[p.id] >= 200:
						lookouts += 1
			var lookout := lookouts < lookout_count
			if _add_enemy(s, 200 + lookouts if lookout else present, lookout) < 0:
				break
			g["remaining"] = int(g["remaining"]) - 1


func _manage_patrols(dt: float) -> void:
	var routes: Array = layout["patrols"]
	for k in _patrols.size():
		var pt: Dictionary = _patrols[k]
		var vi := int(pt["vehicle"])
		if pt["dead"] or vi < 0 or vi >= Defs.MAX_VEHICLES:
			continue
		var route: Array = routes[k]
		var v := world.vehicles[vi]
		var u := PATROL_UNIT + k
		var crew: Array[int] = []
		for p in world.players:
			if p.active and unit[p.id] == u:
				crew.append(p.id)
		if not pt["real"]:
			pt["s"] = float(pt["s"]) + float(pt["dir"]) * PATROL_SPEED * dt
			if float(pt["s"]) > float(pt["length"]) or float(pt["s"]) < 0.0:
				pt["dir"] = -float(pt["dir"])
				pt["s"] = clampf(pt["s"], 0.0, pt["length"])
			var at := _route_point(route, pt["s"])
			var pos: Vector3 = at[0]
			var occupied := false
			for o in v.occupants:
				occupied = occupied or o >= 0
			for other in world.vehicles:      # pas sur un autre vehicule
				occupied = occupied or (other.active and other != v and Defs.dist_xz(other.pos, pos) < 25.0)
			if not v.active or occupied or int(pt["crews"]) <= 0 or _nearest_squad(pos) > PATROL_WAKE \
					or world.active_count() + 3 > Defs.MAX_PLAYERS:
				continue
			# La patrouille devient reelle : la jeep est la, sur la route, son equipage a bord.
			var forward := float(pt["dir"]) > 0.0
			pos.y = world.ground_height(pos.x, pos.z)
			world.place_vehicle(vi, pos, float(at[1]) if forward else wrapf(float(at[1]) + PI, -PI, PI))
			pt["waypoint"] = int(at[2]) if forward else int(at[2]) - 1
			pt["real"] = true
			pt["crews"] = int(pt["crews"]) - 1
			for i in 3:
				var id := _add_enemy(u, 0, false)
				if id < 0:
					break
				var p := world.players[id]
				p.ready_to_spawn = true
				world.spawn_player(p)
				world.board_vehicle(id, vi)
			continue
		var aboard := not crew.is_empty()
		var alive := 0
		for id in crew:
			var p := world.players[id]
			if p.alive:
				alive += 1
			aboard = aboard and p.alive and p.vehicle == vi
		if alive == 0 and crew.is_empty():
			# Equipage perdu : la jeep reste ou elle est ; un autre equipage peut la reprendre.
			pt["real"] = false
			pt["s"] = _route_project(route, v.pos)
			if int(pt["crews"]) <= 0:
				pt["dead"] = true
			continue
		var wp := int(pt["waypoint"])
		if aboard and Defs.dist_xz(v.pos, route[wp]) < 18.0:
			if float(pt["dir"]) > 0.0 and wp + 1 >= route.size():
				pt["dir"] = -1.0
			elif float(pt["dir"]) < 0.0 and wp == 0:
				pt["dir"] = 1.0
			pt["waypoint"] = wp + 1 if float(pt["dir"]) > 0.0 else wp - 1
		if aboard and _nearest_squad(v.pos) > PATROL_SLEEP:
			# Loin de tout Bleu : l'equipage retourne a la reserve, la patrouille redevient virtuelle.
			pt["s"] = _route_project(route, v.pos)
			for id in crew:
				world.remove_player(id)
			pt["crews"] = int(pt["crews"]) + 1
			pt["real"] = false
			var home: Dictionary = world.map.vehicle_spawns[v.spawn_index]
			world.place_vehicle(vi, home["pos"], home["yaw"])


# --- Consignes des bots ------------------------------------------------------------------------

func _squad_objective(p: PlayerState) -> BotObjective:
	var o := BotObjective.go(Vector3.ZERO, 10.0)
	var cur := ms.current()
	var rally: Array = layout["rally"]

	# Insertion : le bot pilote d'un helicoptere ou est monte un humain le pose pres de l'objectif.
	if p.in_vehicle() and p.seat == 0:
		var v := world.vehicles[p.vehicle]
		if v.type == Defs.V_HELICOPTER and cur < MissionState.OBJECTIVE_COUNT:
			o.position = layout["landing"][cur]
			o.land = true
			o.radius = 12.0
			return o

	# Relais facultatif : les bots s'en chargent avec un humain qui y va.
	var relay: Vector3 = ms.targets[0]["pos"]
	if ms.status(MissionState.RELAY) == MissionState.ACTIVE and _nearest_squad(relay, true) < 160.0:
		o.position = relay
		if _squad_rank(p, relay) == 0:
			o.radius = MissionState.INTERACT_RANGE * 0.5
			o.interact = true
		else:
			o.radius = 14.0
		return _transport(p, o)

	match cur:
		MissionState.INTEL:
			if ms.intel == MissionState.INTEL_CARRIED:
				if ms.intel_carrier == p.id:
					o.position = layout["intel_drop"]
					o.radius = 3.0
					o.urgent = true
				else:
					o.position = world.players[ms.intel_carrier].pos      # escorte
					o.radius = 8.0
			else:
				o.position = ms.intel_pos
				if _squad_rank(p, ms.intel_pos) == 0:
					o.radius = 0.5 if ms.intel == MissionState.INTEL_DROPPED else MissionState.INTERACT_RANGE * 0.5
					o.interact = ms.intel == MissionState.INTEL_IN_PLACE
					o.urgent = ms.intel == MissionState.INTEL_DROPPED
				else:
					o.radius = 14.0
		MissionState.BRIDGE:
			var hold: Vector3 = layout["bridge_hold"]
			var radius := float(layout["bridge_radius"])
			o.position = hold
			if Defs.dist_xz(p.pos, hold) < radius:
				o.kind = BotObjective.DEFEND
				o.radius = radius * 0.7
				o.has_watch_point = true
				var spawns: Array = layout["counter_spawns"]
				o.watch_point = hold + Vector3(100, 0, 0) if spawns.is_empty() else spawns[0]
			else:
				o.radius = radius * 0.5
		MissionState.CONVOY:
			if ms.convoy < 0 or not world.vehicles[ms.convoy].active:
				o.position = rally[MissionState.BRIDGE]
			else:
				var v := world.vehicles[ms.convoy]
				var driver := v.occupants[0]
				var mine := driver == p.id or (driver < 0 and _squad_rank(p, v.pos) == 0 and not _human_near(v.pos, 4.0))
				if mine:
					o.vehicle = ms.convoy
					o.position = layout["convoy_end"]
					o.radius = 4.0
					o.max_speed = 6.5      # au pas de course de l'escorte
					o.hold = _convoy_under_fire(v)
					return o
				# Escorte : de part et d'autre de la jeep, un peu en arriere (pas sur sa route).
				var side := 1.0 if p.id % 2 == 1 else -1.0
				o.position = v.pos + Defs.flat_right(v.yaw) * (6.0 * side) - Defs.flat_forward(v.yaw) * 3.0
				o.radius = 5.0
		MissionState.DEPOT:
			if ms.detonation > 0.0:
				o.position = rally[MissionState.CONVOY]      # a l'abri de l'explosion
				o.radius = 12.0
				o.urgent = true
			else:
				# Une charge par bot, dans l'ordre de leur rang ; les autres couvrent depuis le depot.
				var rank := 0
				for q in world.players:
					if q.active and q.alive and q.is_bot and q.team == SQUAD and q.id < p.id:
						rank += 1
				var slot := 0
				for i in range(DEPOT_TARGETS_FIRST, ms.targets.size()):
					if ms.targets[i]["done"]:
						continue
					if slot == rank:
						o.position = ms.targets[i]["pos"]
						o.radius = MissionState.INTERACT_RANGE * 0.5
						o.interact = true
						return _transport(p, o)
					slot += 1
				o.position = ms.objectives[MissionState.DEPOT]["pos"]
				o.radius = 30.0
		MissionState.EXTRACTION:
			o.position = layout["lz"]
			if ms.wave > 0:
				o.kind = BotObjective.DEFEND
				o.radius = 12.0
				o.has_watch_point = true
				var spawns: Array = layout["wave_spawns"]
				o.watch_point = layout["lz"] if spawns.is_empty() else spawns[0]
			else:
				o.radius = float(layout["lz_radius"]) * 0.5
		_:
			return super._squad_objective(p)
	return _transport(p, o)


## Le convoi s'arrete tant qu'un ennemi debout le voit a moins de 45 m.
func _convoy_under_fire(v: VehicleState) -> bool:
	var cab := v.pos + Vector3(0, 1.5, 0)
	for q in world.players:
		if q.active and q.alive and q.team == ENEMY and q.pos.distance_to(v.pos) < 45.0 and world.line_of_sight(q.eye_pos(), cab):
			return true
	return false


## Loin de l'objectif, un bot a pied prend une jeep de l'escouade toute proche ; a bord, il y reste jusqu'a
## l'approche (le conducteur l'y emmene).
func _transport(p: PlayerState, o: BotObjective) -> BotObjective:
	if o.urgent and not p.in_vehicle():
		return o
	if p.in_vehicle():
		var v := world.vehicles[p.vehicle]
		if v.type == Defs.V_JEEP and p.vehicle != ms.convoy and Defs.dist_xz(v.pos, o.position) > 140.0:
			o.vehicle = p.vehicle
			o.radius = maxf(o.radius, 20.0)
			o.interact = false
		return o
	if Defs.dist_xz(p.pos, o.position) < TRANSPORT_DISTANCE:
		return o
	var best := -1
	var best_dist := 70.0
	for i in Defs.MAX_VEHICLES:
		var v := world.vehicles[i]
		if not v.active or v.type != Defs.V_JEEP or i == ms.convoy or v.vel.length() > 4.0:
			continue
		var free := 0
		var hostile := false
		for s in v.def()["seats"].size():
			var occ := v.occupants[s]
			if occ < 0:
				free += 1
			elif world.players[occ].team != SQUAD:
				hostile = true
		var d := Defs.dist_xz(p.pos, v.pos)
		if free > 0 and not hostile and d < best_dist and Defs.dist_xz(v.pos, o.position) > 150.0:
			best = i
			best_dist = d
	if best >= 0:
		o.vehicle = best
		o.interact = false
	return o


func _enemy_objective(p: PlayerState) -> BotObjective:
	var u := unit[p.id]
	var enemy: Variant = nearest_enemy_pos(p)
	var found := enemy != null
	var sites: Array = layout["sites"]
	if u >= 0 and u < SITE_COUNT:
		var site: Dictionary = sites[u]
		var center: Vector3 = site["center"]
		var radius := float(site["radius"])
		var r := role[p.id]
		var o := BotObjective.defend(center, 5.0, enemy if found and Defs.dist_xz(enemy, center) < radius + 150.0 else site["watch"])
		var lookouts: Array = site["lookouts"]
		if r >= 200 and r - 200 < lookouts.size():
			o.position = lookouts[r - 200]
			o.radius = 1.5
			o.view_distance = 300.0
			return o
		# Bleus dans le site : un defenseur sur trois part a leur rencontre.
		if found and Defs.dist_xz(enemy, center) < radius and r % 3 == 1:
			return BotObjective.hunt(enemy, 3.0)
		var posts: Array = site["posts"]
		if not posts.is_empty():
			o.position = posts[r % posts.size()]
		return o
	if u >= PATROL_UNIT and u < COUNTER_UNIT:
		var pt: Dictionary = _patrols[u - PATROL_UNIT]
		if p.in_vehicle() and p.vehicle == int(pt["vehicle"]) and pt["real"]:
			var route: Array = layout["patrols"][u - PATROL_UNIT]
			var o := BotObjective.go(route[clampi(int(pt["waypoint"]), 0, route.size() - 1)], 4.0)
			o.vehicle = int(pt["vehicle"])
			o.max_speed = 14.0
			return o
		return super.bot_objective(p)
	if u == COUNTER_UNIT:
		if ms.status(MissionState.BRIDGE) == MissionState.DONE:
			return super.bot_objective(p)
		return BotObjective.go(layout["bridge_hold"], float(layout["bridge_radius"]) * 0.6)
	if u == WAVE_UNIT:
		if found and (enemy as Vector3).distance_to(p.pos) < 60.0:
			return super.bot_objective(p)
		return BotObjective.go(layout["lz"], 10.0)
	return super.bot_objective(p)
