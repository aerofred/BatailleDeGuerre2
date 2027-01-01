class_name World
extends Node3D
## Etat complet d'une partie et simulation a pas fixe (60 Hz).
##
## Sur l'hote, le World fait autorite : step() applique les commandes, les deplacements, les combats
## et les regles du mode. Chez un client, c'est une replique remplie par les snapshots (step() n'y
## fait rien). L'affichage et le HUD ne lisent que cet etat, d'ou qu'il vienne.
##
## Le decor est la scene de la carte : ses collisions (couches decor et relief) arretent les corps
## et les balles. Joueurs et vehicules, eux, sont touches par le calcul (volumes de Defs.HIT_SHAPES).

signal event_pushed(e: Dictionary)

var snapshot_tick_extra := 0     # client : dernier second paquet d'instantane recu
var hold_spawn_view := false     # vraie partie : voir _update_player (les essais pilotent la vue directement)

const MAX_STORED_EVENTS := 64
const SOLID_MASK := Defs.L_SOLID | Defs.L_TERRAIN

var settings: Dictionary = {}
var authoritative := true
var map: MapData
var mode: GameMode

var players: Array[PlayerState] = []
var vehicles: Array[VehicleState] = []
var projectiles: Array[Dictionary] = []   # {active, type (0 roquette, 1 grenade), owner, pos, vel, timer}
var ammo_packs: Array[Dictionary] = []    # {active, pos, timer}

var ended := false
var time_remaining := -1.0                # < 0 : pas de limite
var elapsed := 0.0
var team_scores: Array[int] = [0, 0, 0]
var winner_team := 0
var winner_player := -1

var events: Array[Dictionary] = []
var tick := 0
var rng := RandomNumberGenerator.new()

## Maillages de navigation de la carte (fantassins, vehicules) ; fournis par la scene de la carte.
var nav_map: RID
var vehicle_nav_map: RID
var brains: Array = []                    # un BotBrain par place occupee par un bot

# Etat des modes de jeu (replique : mode_state)
var mission := MissionState.new()
var flags: Array = [{}, {}, {}]           # capture du drapeau, par equipe : {home, pos, carrier, at_home, return_timer}
var checkpoints: Array[Dictionary] = []   # assaut : {pos, radius, progress, captured}
var active_checkpoint := 0
var wave := 0                             # survie
var intermission := 0.0
var enemies_remaining := 0
var squad_leader := -1                    # mission : qui commande l'escouade (l'humain en solo, l'hote en reseau)

## Replique d'un client : liste des joueurs recue de l'hote, et date du dernier instantane.
var roster := {}
var snapshot_time := 0.0
var snapshot_interval := 1.0 / 30.0

var _next_serial := 1
var _next_event_seq := 1
var _bot_timer := 0.0
var _movers: Array[CharacterBody3D] = []
var _capsules: Array[CylinderShape3D] = []
var _capsule_nodes: Array[CollisionShape3D] = []
var _vehicle_bodies: Array[AnimatableBody3D] = []
var _vehicle_shapes: Array[CollisionShape3D] = []
var _space: PhysicsDirectSpaceState3D
var _ray := PhysicsRayQueryParameters3D.new()
var _shape_query := PhysicsShapeQueryParameters3D.new()
var _box := BoxShape3D.new()
var _col := KinematicCollision3D.new()
var _path_query := NavigationPathQueryParameters3D.new()
var _path_result := NavigationPathQueryResult3D.new()


func setup(p_settings: Dictionary, p_map: MapData, p_authoritative: bool, rng_seed := 1) -> void:
	settings = Defs.sanitize_settings(p_settings)
	map = p_map
	authoritative = p_authoritative
	rng.seed = rng_seed
	for i in Defs.MAX_PLAYERS:
		var p := PlayerState.new()
		p.id = i
		players.append(p)
		brains.append(null)
	for i in Defs.MAX_VEHICLES:
		vehicles.append(VehicleState.new())
	for i in Defs.MAX_PROJECTILES:
		projectiles.append({"active": false, "type": 0, "owner": -1, "pos": Vector3.ZERO, "vel": Vector3.ZERO, "timer": 0.0})
	for i in Defs.MAX_AMMO_PACKS:
		ammo_packs.append({"active": false, "pos": Vector3.ZERO, "timer": 0.0})
	time_remaining = float(settings["time_limit"]) if int(settings["time_limit"]) > 0 else -1.0
	_shape_query.shape = _box
	_path_query.path_search_max_polygons = 1 << 20
	if authoritative:
		_create_bodies()
		mode = GameMode.create(self)
		_spawn_vehicles()
		mode.start()


func _create_bodies() -> void:
	for i in Defs.MAX_PLAYERS:
		var body := CharacterBody3D.new()
		body.name = "Mover%d" % i
		body.collision_layer = 0
		body.collision_mask = Defs.L_SOLID | Defs.L_VEHICLE | Defs.L_TERRAIN | Defs.L_RAIL
		body.floor_max_angle = atan(Defs.MAX_WALK_SLOPE)
		body.floor_snap_length = 0.3
		body.floor_constant_speed = true
		body.max_slides = 4
		# Un cylindre : fond plat (il tient sur le bord d'une marche, comme la boite du jeu d'origine)
		# et flancs ronds (il ne s'accroche pas aux angles des murs).
		var capsule := CylinderShape3D.new()
		capsule.margin = 0.01
		capsule.radius = Defs.PLAYER_HALF_WIDTH
		capsule.height = Defs.STAND_HEIGHT
		var node := CollisionShape3D.new()
		node.shape = capsule
		node.position.y = Defs.STAND_HEIGHT * 0.5
		body.add_child(node)
		add_child(body)
		body.position = Vector3(0, -500 - i * 3, 0)      # rangé sous la carte tant qu'il ne sert pas
		_movers.append(body)
		_capsules.append(capsule)
		_capsule_nodes.append(node)
	for i in Defs.MAX_VEHICLES:
		var body := AnimatableBody3D.new()
		body.name = "VehicleBody%d" % i
		body.sync_to_physics = false
		body.collision_layer = Defs.L_VEHICLE
		body.collision_mask = 0
		var node := CollisionShape3D.new()
		node.shape = BoxShape3D.new()
		node.disabled = true
		body.add_child(node)
		add_child(body)
		body.position = Vector3(0, -800 - i * 10, 0)
		_vehicle_bodies.append(body)
		_vehicle_shapes.append(node)


# ---------------------------------------------------------------------------
# Joueurs
# ---------------------------------------------------------------------------

## Ajoute un joueur ; renvoie NO_PLAYER si la partie est pleine.
func add_player(profile_in: Dictionary, is_bot: bool, forced_team := -1) -> int:
	var slot := -1
	for i in Defs.MAX_PLAYERS:
		if not players[i].active:
			slot = i
			break
	if slot < 0:
		return Defs.NO_PLAYER
	var profile := Defs.sanitize_profile(profile_in)
	# Evite les doublons de noms dans le tableau des scores.
	var wanted: String = profile["name"]
	var name := wanted
	for suffix in range(2, 100):
		var taken := false
		for q in players:
			if q.active and q.name == name:
				taken = true
		if not taken:
			break
		name = "%s(%d)" % [wanted.left(Defs.MAX_NAME_LENGTH - 3), suffix]
	var p := players[slot]
	p.reset(slot)
	p.active = true
	p.is_bot = is_bot
	p.serial = _next_serial
	_next_serial += 1
	p.name = name
	p.classes = profile["classes"]
	p.team = forced_team if forced_team >= 0 else (mode.choose_team(is_bot) if mode else 0)
	p.ready_to_spawn = is_bot        # les humains choisissent d'abord leur classe
	push_event({"type": Defs.EV_JOINED, "a": slot, "team": p.team})
	return slot


func add_bot(team: int, skill: int) -> int:
	var profile := {"name": Defs.BOT_NAMES[rng.randi_range(0, Defs.BOT_NAMES.size() - 1)], "classes": []}
	for i in Defs.CLASS_COUNT:
		profile["classes"].append({"name": "Bot", "primary": Defs.PRIMARY_WEAPONS[rng.randi_range(0, Defs.PRIMARY_WEAPONS.size() - 1)],
			"vest": rng.randi_range(0, 2), "skin": rng.randi_range(0, Defs.SKINS.size() - 1)})
	var id := add_player(profile, true, team)
	if id != Defs.NO_PLAYER:
		players[id].bot_skill = skill
		players[id].pending_class = rng.randi_range(0, Defs.CLASS_COUNT - 1)
	return id


func remove_player(id: int) -> void:
	if id < 0 or id >= Defs.MAX_PLAYERS or not players[id].active:
		return
	var p := players[id]
	if p.in_vehicle():
		exit_vehicle(p)
	if mode:
		mode.on_player_removed(id)
	push_event({"type": Defs.EV_LEFT, "a": id, "team": p.team, "name": p.name})
	p.reset(id)
	if authoritative:
		_movers[id].position = Vector3(0, -500 - id * 3, 0)


## Commande d'un joueur pour les prochains pas. Les fronts montants sont memorises : une pression
## breve entre deux pas n'est jamais perdue.
func set_command(id: int, forward: float, right: float, yaw: float, pitch: float, buttons: int, weapon_slot := -1) -> void:
	if id < 0 or id >= Defs.MAX_PLAYERS or not players[id].active:
		return
	var p := players[id]
	p.pending_press |= buttons & ~p.last_buttons
	p.last_buttons = buttons
	p.cmd_forward = clampf(forward, -1.0, 1.0)
	p.cmd_right = clampf(right, -1.0, 1.0)
	p.cmd_yaw = yaw
	p.cmd_pitch = pitch
	p.cmd_buttons = buttons
	p.cmd_slot = weapon_slot


## Choix de classe : appliquee a la prochaine (re)apparition.
func select_class(id: int, class_index: int) -> void:
	if id < 0 or id >= Defs.MAX_PLAYERS or not players[id].active:
		return
	players[id].pending_class = clampi(class_index, 0, Defs.CLASS_COUNT - 1)
	players[id].ready_to_spawn = true


func can_join_team(id: int, team: int) -> bool:
	if id < 0 or id >= Defs.MAX_PLAYERS or not Defs.is_team_mode(settings["mode"]) or (team != Defs.Team.RED and team != Defs.Team.BLUE):
		return false
	var p := players[id]
	if not p.active or p.is_bot:
		return false
	if p.team == team:
		return true
	# Un camp complet n'accepte un humain de plus que si cela reequilibre les deux camps.
	var target := count_players(team, false, true)
	var own := count_players(p.team, false, true)
	return target < int(settings["players_per_team"]) or target + 1 < own


## Un humain passe dans l'autre camp. En vie, il quitte le terrain sans que cela compte comme une mort.
func change_team(id: int, team: int) -> bool:
	if not authoritative or ended or not can_join_team(id, team) or players[id].team == team:
		return false
	var p := players[id]
	if p.alive:
		if p.in_vehicle():
			exit_vehicle(p)
		mode.on_player_removed(id)
		p.alive = false
		p.health = 0.0
		p.vel = Vector3.ZERO
		p.reload_timer = 0.0
		p.aiming = false
		p.sprinting = false
		p.respawn_timer = float(settings["respawn_delay"])
	p.team = team
	push_event({"type": Defs.EV_TEAM_CHANGED, "a": id, "team": team})
	mode.update_bot_population()
	return true


# ---------------------------------------------------------------------------
# Replication
# ---------------------------------------------------------------------------

## Ce qui change rarement, envoye a part des instantanes : noms, equipes, classes.
func roster_entries() -> Array:
	var out := []
	for p in players:
		if p.active:
			out.append({"id": p.id, "serial": p.serial, "name": p.name, "team": p.team, "bot": p.is_bot,
				"classes": p.classes, "skill": p.bot_skill})
	return out


func apply_roster(entries: Array) -> void:
	roster.clear()
	for e: Dictionary in entries:
		var id := int(e["id"])
		if id < 0 or id >= Defs.MAX_PLAYERS:
			continue
		roster[id] = e
		var p := players[id]
		if p.active and (p.serial & 0xFFFF) == (int(e["serial"]) & 0xFFFF):
			apply_roster_entry(p, e)


func apply_roster_entry(p: PlayerState, e: Dictionary) -> void:
	if e.is_empty():
		p.name = "..."
		p.classes = Defs.default_profile()["classes"]
		return
	p.name = str(e["name"])
	p.team = int(e["team"])
	p.is_bot = bool(e["bot"])
	p.classes = Defs.sanitize_profile({"name": p.name, "classes": e["classes"]})["classes"]
	p.bot_skill = int(e["skill"])


## Positions affichees. Sur l'hote : entre les deux derniers pas de simulation. Chez un client :
## entre les deux derniers instantanes pour les autres, et en avance (extrapolee par la vitesse)
## pour son propre soldat ou son vehicule, qui repondent ainsi sans retard.
func update_view(frac: float, now: float, dt: float, local_id: int) -> void:
	var age := now - snapshot_time
	var t := clampf(age / snapshot_interval, 0.0, 1.5)
	var follow := 1.0 - exp(-25.0 * dt)
	var own_vehicle := players[local_id].vehicle if local_id >= 0 and players[local_id].active else -1
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if not v.active:
			continue
		if authoritative:
			v.view_pos = v.prev_pos.lerp(v.pos, frac)
			v.view_yaw = lerp_angle(v.prev_yaw, v.yaw, frac)
		elif i == own_vehicle:
			v.view_pos = v.view_pos.lerp(v.pos + v.vel * minf(age, 0.1), follow)
			v.view_yaw = lerp_angle(v.view_yaw, v.yaw, follow)
		else:
			v.view_pos = v.prev_pos.lerp(v.pos, t)
			v.view_yaw = lerp_angle(v.prev_yaw, v.yaw, minf(t, 1.0))
	for p in players:
		if not p.active:
			continue
		if p.in_vehicle() and p.alive and vehicles[p.vehicle].active:
			var v := vehicles[p.vehicle]
			p.view_pos = v.seat_pos_at(v.view_pos, v.view_yaw, p.seat, p.yaw)
		elif authoritative:
			p.view_pos = p.prev_pos.lerp(p.pos, frac)
		elif p.id == local_id and p.alive:
			p.view_pos = p.view_pos.lerp(p.pos + p.vel * minf(age, 0.1), follow)
		else:
			p.view_pos = p.prev_pos.lerp(p.pos, t)


# ---------------------------------------------------------------------------
# Simulation
# ---------------------------------------------------------------------------

func step(dt: float) -> void:
	if not authoritative:
		return
	_space = get_world_3d().direct_space_state
	tick += 1
	for p in players:
		p.prev_pos = p.pos
	for v in vehicles:
		v.prev_pos = v.pos
		v.prev_yaw = v.yaw
	if ended:
		return
	elapsed += dt
	if time_remaining > 0.0:
		time_remaining -= dt
		if time_remaining <= 0.0:
			time_remaining = 0.0
			mode.on_time_up()
			if ended:
				return
	_bot_timer -= dt
	if _bot_timer <= 0.0:
		mode.update_bot_population()
		_bot_timer = 1.0
	# Les bots decident, puis tout le monde agit : leur commande suit le meme chemin que celle d'un humain.
	for p in players:
		if p.active and p.is_bot:
			var brain: BotBrain = brains[p.id]
			if brain == null or brain.serial != p.serial:
				brain = BotBrain.new(self, p.id, p.serial, rng.randi())
				brains[p.id] = brain
			brain.think(dt)
	for p in players:
		if p.active:
			_update_player(p, dt)
	_update_vehicles(dt)
	_update_projectiles(dt)
	_update_ammo_packs(dt)
	mode.tick(dt)


func _update_player(p: PlayerState, dt: float) -> void:
	var pressed := p.pending_press
	p.pending_press = 0
	if not p.alive:
		if p.ready_to_spawn:
			p.respawn_timer -= dt
			if p.respawn_timer <= 0.0 and mode.can_respawn(p):
				spawn_player(p)
		return
	# A l'apparition, le joueur regarde dans la direction de son point de depart. Ses ordres portent
	# encore l'ancienne vue tant qu'il n'a pas vu qu'il etait reapparu (un aller-retour reseau) :
	# on les ignore jusqu'a ce qu'ils s'alignent, une seconde au plus.
	if p.spawn_hold > 0.0:
		p.spawn_hold -= dt
		if absf(wrapf(p.cmd_yaw - p.yaw, -PI, PI)) < 0.03 and absf(p.cmd_pitch - p.pitch) < 0.03:
			p.spawn_hold = 0.0
	if p.spawn_hold <= 0.0:
		p.yaw = wrapf(p.cmd_yaw, -PI, PI)
		p.pitch = clampf(p.cmd_pitch, -Defs.MAX_PITCH, Defs.MAX_PITCH)
	p.spawn_protection = maxf(0.0, p.spawn_protection - dt)
	p.time_since_damage += dt
	p.time_since_shot += dt
	if p.time_since_damage > Defs.REGEN_DELAY and p.health < Defs.MAX_HEALTH:
		p.health = minf(Defs.MAX_HEALTH, p.health + Defs.REGEN_RATE * dt)

	if (pressed & Defs.BTN_NIGHT_VISION) and night_vision_available(p):
		p.night_vision = not p.night_vision

	if p.in_vehicle():
		if pressed & Defs.BTN_USE:
			exit_vehicle(p)
		elif pressed & Defs.BTN_SWITCH_SEAT:
			_switch_seat(p)
	elif pressed & Defs.BTN_USE:
		var v := usable_vehicle_near(p)
		if v >= 0:
			_enter_vehicle(p, v)

	if not p.in_vehicle():
		_move_player(p, pressed, dt)
	else:
		p.on_ladder = false
	if not p.alive:      # chute mortelle
		return
	_update_weapons(p, pressed, dt)
	_update_resupply(p, dt)
	# Le rechargement (de l'arme portee ou du poste de tir) fait quitter la visee.
	if p.reload_timer > 0.0 or (p.in_vehicle() and vehicles[p.vehicle].gun_reload > 0.0):
		p.aiming = false
	var aim_step: float = dt / float(Defs.weapon(equipped_weapon(p))["aim_time"])
	p.aim_progress = minf(1.0, p.aim_progress + aim_step) if p.aiming else maxf(0.0, p.aim_progress - aim_step)


func _set_crouch(p: PlayerState, crouch: bool) -> void:
	if p.crouching == crouch:
		return
	p.crouching = crouch
	var h := p.height()
	_capsules[p.id].height = h
	_capsule_nodes[p.id].position.y = h * 0.5


## Y a-t-il la place de se relever ? On teste le volume que le corps debout occuperait en plus.
func _can_stand(p: PlayerState) -> bool:
	var extra := Defs.STAND_HEIGHT - Defs.CROUCH_HEIGHT
	return not _box_hits(p.pos + Vector3(0, Defs.CROUCH_HEIGHT + extra * 0.5, 0), Vector3(0.6, extra, 0.6), 0.0,
		Defs.L_SOLID | Defs.L_VEHICLE | Defs.L_TERRAIN)


func _move_player(p: PlayerState, pressed: int, dt: float) -> void:
	# Accroupi : on ne se releve que s'il y a la place.
	if p.has(Defs.BTN_CROUCH):
		_set_crouch(p, true)
	elif p.crouching and _can_stand(p):
		_set_crouch(p, false)

	var wdef := Defs.weapon(p.active_weapon())
	# On ne vise pas en rechargeant ; tirer ou viser interrompt le sprint.
	p.aiming = p.has(Defs.BTN_AIM) and p.reload_timer <= 0.0
	p.sprinting = p.has(Defs.BTN_SPRINT) and p.cmd_forward > 0.5 and not p.crouching and not p.has(Defs.BTN_AIM) \
		and not p.has(Defs.BTN_FIRE)

	var wish_dir := Defs.flat_forward(p.yaw) * p.cmd_forward + Defs.flat_right(p.yaw) * p.cmd_right
	if wish_dir.length_squared() > 1.0:
		wish_dir = wish_dir.normalized()

	# Echelle : pousser vers elle fait monter, s'en eloigner fait descendre ; face a l'echelle, le
	# regard plonge, avancer fait aussi descendre. Au sol, on ne s'y accroche qu'en la poussant en face.
	p.ladder_cooldown = maxf(0.0, p.ladder_cooldown - dt)
	var ladder: Dictionary = map.ladder_at(p.pos, p.height()) if p.ladder_cooldown <= 0.0 else {}
	var climb := 0.0
	if not ladder.is_empty():
		var inward: Vector3 = -ladder["normal"]
		var center: Vector3 = (ladder["min"] + ladder["max"]) * 0.5
		var half: Vector3 = (ladder["max"] - ladder["min"]) * 0.5
		climb = wish_dir.dot(inward)
		if Defs.flat_forward(p.yaw).dot(inward) > 0.5 and p.pitch < -0.6 and p.cmd_forward > 0.0 and climb > 0.0:
			climb = -climb
		var side := Vector3(inward.z, 0.0, -inward.x)
		var facing := absf((p.pos - center).dot(side)) <= absf(side.x) * half.x + absf(side.z) * half.z
		if p.on_ground and (climb < 0.35 or not facing):
			ladder = {}
	p.on_ladder = not ladder.is_empty()
	if p.on_ladder:
		var normal: Vector3 = ladder["normal"]
		var inward := -normal
		p.sprinting = false
		p.aiming = false
		if pressed & Defs.BTN_JUMP:      # on se laisse tomber en arriere
			p.vel = normal * 4.0 + Vector3(0, 2.0, 0)
			p.on_ladder = false
			p.ladder_cooldown = 0.6
			_resolve_movement(p, dt)
			return
		var lateral := (wish_dir - inward * wish_dir.dot(inward)) * (Defs.CLIMB_SPEED * 0.5)
		p.vel = Vector3(lateral.x, climb * Defs.CLIMB_SPEED, lateral.z)
		var top: float = ladder["max"].y
		if climb > 0.0 and top - p.pos.y < Defs.STEP_HEIGHT:
			# Pres du haut, on avance vers le support pour prendre pied sur le palier.
			p.vel += inward * (climb * Defs.WALK_SPEED * 0.5)
		else:
			# Ailleurs, le corps reste plaque devant le support.
			var center: Vector3 = (ladder["min"] + ladder["max"]) * 0.5
			var half: Vector3 = (ladder["max"] - ladder["min"]) * 0.5
			var depth := absf(normal.x) * half.x + absf(normal.z) * half.z
			var support := center.dot(normal) - depth
			var gap := support + Defs.PLAYER_HALF_WIDTH + 0.02 - p.pos.dot(normal)
			p.vel += normal * clampf(gap / dt, -3.0, 3.0)
		_resolve_movement(p, dt)
		return

	var speed := Defs.CROUCH_SPEED if p.crouching else (Defs.SPRINT_SPEED if p.sprinting else Defs.WALK_SPEED)
	if p.aiming:
		speed *= Defs.AIM_SPEED_FACTOR
	speed *= float(wdef["move_factor"]) * float(Defs.VEST_SPEED[p.vest()])
	var wish := wish_dir * speed
	var accel := Defs.GROUND_ACCEL if p.on_ground else Defs.AIR_ACCEL
	var diff := Vector3(wish.x - p.vel.x, 0.0, wish.z - p.vel.z)
	var max_delta := accel * dt
	if diff.length() > max_delta:
		diff = diff.normalized() * max_delta
	p.vel.x += diff.x
	p.vel.z += diff.z

	if (pressed & Defs.BTN_JUMP) and p.on_ground:
		if p.crouching and _can_stand(p):
			_set_crouch(p, false)
		elif not p.crouching:
			p.vel.y = Defs.JUMP_SPEED
			p.on_ground = false
	if not p.on_ground:
		p.vel.y -= Defs.GRAVITY * dt
	_resolve_movement(p, dt)


func _resolve_movement(p: PlayerState, dt: float) -> void:
	var body := _movers[p.id]
	var was_on_ground := p.on_ground
	var impact_speed := -p.vel.y
	body.global_position = p.pos
	var horizontal := Vector3(p.vel.x, 0.0, p.vel.z)
	var stepped := false
	# Marche a franchir : au sol, ou en haut d'une echelle (le palier).
	if ((was_on_ground and p.vel.y <= 0.01) or p.on_ladder) and horizontal.length_squared() > 0.04:
		stepped = _try_step(body, horizontal * dt)
	# Une marche franchie a deja avance le corps : le pas ne fait plus que le poser.
	body.velocity = Vector3(0.0, minf(p.vel.y, 0.0), 0.0) if stepped else p.vel
	body.move_and_slide()
	p.pos = body.global_position
	p.on_ground = body.is_on_floor()
	if stepped:
		p.vel.y = 0.0
	else:
		p.vel = body.velocity
	if p.on_ground and p.vel.y < 0.0:
		p.vel.y = 0.0
	# En haut d'une echelle ou contre un plafond, on ne garde pas d'elan vertical.
	if p.on_ladder and body.is_on_ceiling():
		p.vel.y = 0.0

	var clamped := Vector3(clampf(p.pos.x, map.bounds_min.x + Defs.PLAYER_HALF_WIDTH, map.bounds_max.x - Defs.PLAYER_HALF_WIDTH),
		p.pos.y, clampf(p.pos.z, map.bounds_min.z + Defs.PLAYER_HALF_WIDTH, map.bounds_max.z - Defs.PLAYER_HALF_WIDTH))
	if clamped != p.pos:
		p.pos = clamped
		body.global_position = clamped

	# Reception d'une chute (toit, echelle lachee, saut d'un vehicule).
	if not was_on_ground and p.on_ground:
		var damage := Defs.fall_damage(impact_speed)
		if damage > 0.0:
			damage_player(p.id, damage, p.id, Defs.W_NONE, Defs.ZONE_NONE, null, Defs.KILL_FALL)
	# Chute a l'eau (Quais) : on s'y noie des que les pieds passent sous la surface.
	if p.alive and map.under_water(p.pos):
		damage_player(p.id, Defs.MAX_HEALTH * 10.0, p.id, Defs.W_NONE, Defs.ZONE_NONE, null, Defs.KILL_DROWN)
	# Tombe sous la carte (trou du decor) : on ne reste pas a chuter sans fin.
	if p.alive and p.pos.y < map.bounds_min.y - 30.0:
		damage_player(p.id, Defs.MAX_HEALTH * 10.0, p.id, Defs.W_NONE, Defs.ZONE_NONE, null, Defs.KILL_FALL)


## Marche (jusqu'a STEP_HEIGHT) : si un obstacle bas arrete le pas, on le franchit en montant.
func _try_step(body: CharacterBody3D, motion: Vector3) -> bool:
	var from := body.global_transform
	# Teste a quelques centimetres du sol : le sol lui-meme ne compte pas pour un obstacle.
	if not body.test_move(from.translated(Vector3(0.0, 0.06, 0.0)), motion, _col):
		return false
	if _col.get_normal().y > 0.6:        # une pente : le glissement du corps s'en charge
		return false
	var up := Vector3(0.0, Defs.STEP_HEIGHT, 0.0)
	if body.test_move(from, up):
		return false
	var raised := from.translated(up)
	var reach := motion.normalized() * maxf(motion.length(), 0.12)
	if body.test_move(raised, reach, _col):
		var travel := _col.get_travel()
		if travel.length() < 0.02:
			return false
		raised = raised.translated(travel)
	else:
		raised = raised.translated(reach)
	if not body.test_move(raised, -up, _col):
		return false
	if _col.get_normal().y < cos(body.floor_max_angle):
		return false
	var landed := raised.translated(_col.get_travel())
	if landed.origin.y - from.origin.y < 0.03:
		return false
	body.global_transform = landed
	return true


func spawn_player(p: PlayerState) -> void:
	p.class_index = mini(p.pending_class, Defs.CLASS_COUNT - 1)
	var cls := p.loadout()
	var primary := Defs.weapon(cls["primary"])
	# Raids (Quais de nuit, Pic Sentinelle) : l'escouade a des pistolets a silencieux.
	var sidearm := Defs.W_SAP9SD if int(settings["mode"]) == Defs.MODE_MISSION and mission.is_raid() and mission.active() \
		and p.team == Defs.MISSION_SQUAD else Defs.W_SAP9
	var pistol := Defs.weapon(sidearm)
	p.night_vision = false      # lunettes relevees a l'apparition
	p.w_id = [int(cls["primary"]), sidearm]
	p.w_mag = [int(primary["magazine"]), int(pistol["magazine"])]
	p.w_res = [int(primary["reserve"]), int(pistol["reserve"])]
	p.slot = 0
	p.grenades = Defs.GRENADES_PER_LIFE
	p.health = Defs.MAX_HEALTH
	p.alive = true
	p.vel = Vector3.ZERO
	p.aiming = false
	p.sprinting = false
	p.on_ladder = false
	p.on_ground = false
	p.aim_progress = 0.0
	p.ladder_cooldown = 0.0
	p.fire_cooldown = 0.0
	p.reload_timer = 0.0
	p.melee_cooldown = 0.0
	p.grenade_cooldown = 0.0
	p.bloom = 0.0
	p.crate_cooldown = 0.0
	p.equip_timer = 0.3
	p.time_since_damage = 99.0
	p.spawn_protection = Defs.SPAWN_PROTECTION
	p.last_attacker = Defs.NO_PLAYER
	p.vehicle = -1
	_set_crouch(p, false)

	var sp: Dictionary = mode.choose_spawn(p)
	var pos: Vector3 = sp.get("pos", Vector3.ZERO)
	# Petite dispersion pour que deux joueurs n'apparaissent pas l'un dans l'autre.
	for attempt in 6:
		var candidate := pos + Vector3(rng.randf_range(-1.5, 1.5), 0.0, rng.randf_range(-1.5, 1.5))
		candidate.y = floor_below(candidate.x, candidate.z, pos.y + 1.5)
		if absf(candidate.y - pos.y) > 1.5:
			continue
		if not blocked(candidate, Defs.STAND_HEIGHT):
			pos = candidate
			break
	p.pos = pos
	p.prev_pos = pos
	p.yaw = sp.get("yaw", 0.0)
	p.pitch = 0.0
	p.cmd_yaw = p.yaw
	p.cmd_pitch = 0.0
	p.spawn_hold = 1.0 if hold_spawn_view and not p.is_bot else 0.0
	_movers[p.id].global_position = pos
	_movers[p.id].velocity = Vector3.ZERO


# ---------------------------------------------------------------------------
# Requetes sur le decor
# ---------------------------------------------------------------------------

func _space_state() -> PhysicsDirectSpaceState3D:
	if _space == null:
		_space = get_world_3d().direct_space_state
	return _space


## Premier impact du decor sur le segment ; {} si rien.
func ray(from: Vector3, to: Vector3, mask := SOLID_MASK) -> Dictionary:
	_ray.from = from
	_ray.to = to
	_ray.collision_mask = mask
	return _space_state().intersect_ray(_ray)


## Chemin praticable de `from` a `to` (a pied, ou en jeep) ; vide si la carte n'a pas de maillage.
func find_path(from: Vector3, to: Vector3, vehicle: bool) -> PackedVector3Array:
	var map_rid := vehicle_nav_map if vehicle else nav_map
	if not map_rid.is_valid():
		return PackedVector3Array()
	# La recherche par defaut s'arrete apres 4096 polygones : trop peu pour traverser une grande carte.
	_path_query.map = map_rid
	_path_query.start_position = from
	_path_query.target_position = to
	NavigationServer3D.query_path(_path_query, _path_result)
	return _path_result.path


func line_of_sight(a: Vector3, b: Vector3) -> bool:
	return ray(a, b).is_empty()


## Sol le plus haut sous `max_y` (plancher ou toit), et au moins le relief : un point donne sous le relief
## (reperes de mission poses a l'altitude zero) est ramene a sa surface.
func floor_below(x: float, z: float, max_y: float) -> float:
	var ground := ray(Vector3(x, 400.0, z), Vector3(x, -200.0, z), Defs.L_TERRAIN)
	var base: float = ground["position"].y if not ground.is_empty() else map.bounds_min.y
	var top := maxf(max_y, base + 0.05)
	var hit := ray(Vector3(x, top, z), Vector3(x, top - 400.0, z))
	return maxf(base, hit["position"].y) if not hit.is_empty() else base


## Hauteur du relief seul.
func ground_height(x: float, z: float) -> float:
	var hit := ray(Vector3(x, 300.0, z), Vector3(x, -100.0, z), Defs.L_TERRAIN)
	return hit["position"].y if not hit.is_empty() else 0.0


func _box_hits(center: Vector3, size: Vector3, yaw: float, mask: int) -> bool:
	_box.size = size
	_shape_query.transform = Transform3D(Basis(Vector3.UP, yaw), center)
	_shape_query.collision_mask = mask
	return not _space_state().intersect_shape(_shape_query, 1).is_empty()


## Un fantassin aux pieds en `feet` serait-il pris dans le decor ou un vehicule ? (le relief ne compte pas :
## la boite est testee a partir de 30 cm du sol)
func blocked(feet: Vector3, height: float) -> bool:
	var h := height - 0.3
	return _box_hits(feet + Vector3(0, 0.3 + h * 0.5, 0), Vector3(0.66, h, 0.66), 0.0, Defs.L_SOLID | Defs.L_VEHICLE)


func are_enemies(a: int, b: int) -> bool:
	if a == b or a < 0 or b < 0 or a >= Defs.MAX_PLAYERS or b >= Defs.MAX_PLAYERS:
		return false
	if not Defs.is_team_mode(settings["mode"]):
		return true
	return players[a].team != players[b].team


func count_players(team: int, count_bots: bool, count_humans: bool) -> int:
	var n := 0
	for p in players:
		if p.active and p.team == team and ((p.is_bot and count_bots) or (not p.is_bot and count_humans)):
			n += 1
	return n


func count_alive(team: int) -> int:
	var n := 0
	for p in players:
		if p.active and p.alive and p.team == team:
			n += 1
	return n


func human_count() -> int:
	var n := 0
	for p in players:
		if p.active and not p.is_bot:
			n += 1
	return n


func active_count() -> int:
	var n := 0
	for p in players:
		if p.active:
			n += 1
	return n


func can_see(viewer: int, target: int) -> bool:
	var a := players[viewer]
	var b := players[target]
	if not a.alive or not b.alive:
		return false
	var eye := a.eye_pos()
	for point: Vector3 in [b.chest_pos(), b.head_center()]:
		if line_of_sight(eye, point) and not cabin_hides(eye, point, a.vehicle):
			return true
	return false


## La caisse basse des cabines du telepherique (leur boite) cache ce qui est derriere elle, et ses
## passagers accroupis ; le haut (baies, toit) laisse voir. Les autres vehicules ne cachent rien.
func cabin_hides(from: Vector3, to: Vector3, ignore_vehicle := -1) -> bool:
	var d := to - from
	var length := d.length()
	if length < 1e-4:
		return false
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if v.active and i != ignore_vehicle and v.type == Defs.V_CABLE_CAR and not ray_vehicle(v, from, d / length, length).is_empty():
			return true
	return false


## La nuit, `viewer` distingue-t-il `target` ? Il faut le voir (can_see), et qu'il soit eclaire par les lumieres
## fixes, tout proche, a bord d'un vehicule, ou qu'il vienne de tirer sans silencieux.
func can_spot(viewer: int, target: int) -> bool:
	if not can_see(viewer, target):
		return false
	if not map.night:
		return true
	var a := players[viewer]
	var b := players[target]
	var d := a.eye_pos().distance_to(b.chest_pos())
	if d < Defs.NIGHT_SPOT_DISTANCE or (b.time_since_shot < 0.5 and not b.quiet_shot) \
			or (b.in_vehicle() and not vehicles[b.vehicle].def().get("cable_car", false)):
		return true
	# Plus il est loin, plus il doit etre eclaire pour se detacher de la nuit.
	return light_at(b.chest_pos()) >= night_spot_light() * (1.0 + d / 25.0)


## Luminance recue des lumieres fixes en `at` (ni lune, ni ciel, ni eclairs de bouche) : dans une piece, ses
## lumieres ; dehors, celles qui voient le point (les blocs font de l'ombre).
func light_at(at: Vector3) -> float:
	var grid_off := port_power_cut()
	var sum := Vector3.ZERO
	var indoor := false
	for l: Dictionary in map.lights:
		if not l.has("zone_min"):
			continue
		var lo: Vector3 = l["zone_min"]
		var hi: Vector3 = l["zone_max"]
		if at.x < lo.x - 0.02 or at.x > hi.x + 0.02 or at.y < lo.y - 0.02 or at.y > hi.y + 0.02 or at.z < lo.z - 0.02 or at.z > hi.z + 0.02:
			continue
		indoor = true      # une piece, meme dans le noir
		if l["on"] and not (grid_off and l["grid"]):
			sum += _irradiance(l, at)
	if not indoor:
		for l: Dictionary in map.lights:
			if l.has("zone_min") or not l["on"] or (grid_off and l["grid"]):
				continue
			var e := _irradiance(l, at)
			if e.x * 0.2126 + e.y * 0.7152 + e.z * 0.0722 < 1e-4:
				continue
			var pos: Vector3 = l["pos"]
			var d := pos.distance_to(at)
			if d > 0.1 and not ray(at, at + (pos - at) * ((d - 0.1) / d), Defs.L_SOLID).is_empty():
				continue      # a l'ombre d'un bloc
			sum += e
	return sum.x * 0.2126 + sum.y * 0.7152 + sum.z * 0.0722


static func _irradiance(l: Dictionary, at: Vector3) -> Vector3:
	var d2 := (l["pos"] as Vector3).distance_squared_to(at)
	var radius := float(l["radius"])
	var window := 1.0 - d2 / (radius * radius)
	return (l["color"] as Vector3) * (window * window / (1.0 + d2)) if window > 0.0 else Vector3.ZERO


## Luminance de base qu'il faut recevoir pour etre repere la nuit (raid des Quais : on s'y cache entre les
## flaques de lumiere).
func night_spot_light() -> float:
	var raid := int(settings["mode"]) == Defs.MODE_MISSION and mission.scenario == MissionState.SCENARIO_HARBOR and mission.active()
	return Defs.STEALTH_SPOT_LIGHT if raid else Defs.NIGHT_SPOT_LIGHT


## Mission des Quais : le courant du port est coupe (les lumieres du reseau sont eteintes).
func port_power_cut() -> bool:
	return int(settings["mode"]) == Defs.MODE_MISSION and mission.active() and mission.scenario == MissionState.SCENARIO_HARBOR \
		and mission.status(MissionState.POWER) == MissionState.DONE


## Lunettes de vision nocturne : l'escouade du raid de nuit des Quais.
func night_vision_available(p: PlayerState) -> bool:
	return int(settings["mode"]) == Defs.MODE_MISSION and mission.active() and mission.scenario == MissionState.SCENARIO_HARBOR \
		and p.team == Defs.MISSION_SQUAD


## Cible de mission a portee de main du joueur (charge a poser, documents a prendre), ou -1.
func mission_target_near(p: PlayerState) -> int:
	if p.in_vehicle() or p.team != Defs.MISSION_SQUAD or not mission.active():
		return -1
	for i in mission.targets.size():
		var t: Dictionary = mission.targets[i]
		var objective := int(t["objective"])
		var at: Vector3 = t["pos"]
		if t["done"] or mission.status(objective) != MissionState.ACTIVE or Defs.dist_xz(p.pos, at) > MissionState.INTERACT_RANGE \
				or absf(p.pos.y - at.y) > 1.5:
			continue
		if objective == mission.carry_objective() and mission.intel != MissionState.INTEL_IN_PLACE:
			continue
		return i
	return -1


## Ordres du chef a l'escouade (mission).
func order_squad(by: int, order: int, point: Vector3, target: int) -> bool:
	return authoritative and by >= 0 and by == squad_leader and mode != null and mode.squad_order(by, order, point, target)


func set_squad_hold_fire(by: int, hold: bool) -> bool:
	return authoritative and by >= 0 and by == squad_leader and mode != null and mode.squad_hold_fire(by, hold)


## Etat du mode de jeu a repliquer (drapeaux, checkpoints, vagues, mission).
func mode_state() -> Dictionary:
	var d := {"cp": active_checkpoint, "wv": wave, "im": ceili(intermission), "er": enemies_remaining}
	match int(settings["mode"]):
		Defs.MODE_CTF:
			d["fl"] = flags
		Defs.MODE_ASSAULT:
			var list := []
			for c in checkpoints:
				list.append([c["pos"], c["radius"], snappedf(c["progress"], 0.1), c["captured"]])
			d["cps"] = list
		Defs.MODE_MISSION:
			d["ms"] = mission.to_dict()
	return d


func apply_mode_state(d: Dictionary) -> void:
	active_checkpoint = int(d.get("cp", 0))
	wave = int(d.get("wv", 0))
	intermission = float(d.get("im", 0.0))
	enemies_remaining = int(d.get("er", 0))
	if d.has("fl") and d["fl"] is Array and (d["fl"] as Array).size() == 3:
		flags = d["fl"]
	if d.has("cps"):
		checkpoints.clear()
		for c: Array in d["cps"]:
			checkpoints.append({"pos": c[0], "radius": c[1], "progress": c[2], "captured": c[3]})
	if d.has("ms"):
		mission.from_dict(d["ms"])


## Portee a laquelle on entend le joueur (m) : tir, course, marche, echelle.
func noise_radius(id: int) -> float:
	var p := players[id]
	if not p.active or not p.alive:
		return 0.0
	var r := (10.0 if p.quiet_shot else 70.0) if p.time_since_shot < 1.0 else 0.0      # coup de feu (silencieux : 10 m)
	if p.in_vehicle():
		return maxf(r, 60.0)
	var speed := Vector2(p.vel.x, p.vel.z).length()
	if p.on_ladder:
		r = maxf(r, 8.0)
	elif p.on_ground and speed > 0.5:
		r = maxf(r, 22.0 if p.sprinting else (3.0 if p.crouching else 10.0))
	return r


## Arme en main, ou celle du poste de tir occupe.
func equipped_weapon(p: PlayerState) -> int:
	if p.in_vehicle():
		var seat: Dictionary = vehicles[p.vehicle].def()["seats"][p.seat]
		if int(seat["weapon"]) != Defs.W_NONE:
			return seat["weapon"]
	return p.active_weapon()


## Dispersion actuelle du tir (angle total du cone, degres).
func current_spread(p: PlayerState) -> float:
	var def := Defs.weapon(equipped_weapon(p))
	var s: float = lerpf(def["spread_hip"], def["spread_aim"], p.aim_progress)
	if int(def["category"]) == Defs.CAT_MOUNTED:
		return s + vehicles[p.vehicle].gun_bloom
	if not p.in_vehicle():
		var moving := minf(1.0, Vector2(p.vel.x, p.vel.z).length() / Defs.WALK_SPEED)
		s += float(def["spread_move"]) * moving
		if not p.on_ground:
			s += float(def["spread_move"])
		if p.crouching:
			s *= 0.8
	return s + p.bloom


# ---------------------------------------------------------------------------
# Evenements (fil des eliminations, effets, sons)
# ---------------------------------------------------------------------------

func push_event(e: Dictionary) -> void:
	e["seq"] = _next_event_seq
	_next_event_seq += 1
	_store_event(e)


## Evenement deja numerote (replique client).
func push_replicated_event(e: Dictionary) -> void:
	_next_event_seq = maxi(_next_event_seq, int(e["seq"]) + 1)
	_store_event(e)


func _store_event(e: Dictionary) -> void:
	events.append(e)
	while events.size() > MAX_STORED_EVENTS:
		events.pop_front()
	event_pushed.emit(e)


## Nouvelle manche : memes joueurs, scores remis a zero, tout le monde reapparait.
func restart() -> void:
	if not authoritative:
		return
	ended = false
	winner_team = 0
	winner_player = -1
	team_scores = [0, 0, 0]
	elapsed = 0.0
	time_remaining = float(settings["time_limit"]) if int(settings["time_limit"]) > 0 else -1.0
	for p in players:
		if not p.active:
			continue
		if p.in_vehicle():
			exit_vehicle(p)
		p.alive = false
		p.health = 0.0
		p.kills = 0
		p.deaths = 0
		p.score = 0
		p.respawn_timer = 0.5
		_movers[p.id].position = Vector3(0, -500 - p.id * 3, 0)
	for pr in projectiles:
		pr["active"] = false
	for a in ammo_packs:
		a["active"] = false
	_spawn_vehicles()
	push_event({"type": Defs.EV_MATCH_STARTED})
	mode.start()


func end_match(team: int, player := -1) -> void:
	if ended:
		return
	ended = true
	winner_team = team
	winner_player = player
	push_event({"type": Defs.EV_MATCH_ENDED, "team": team, "a": player})


# ---------------------------------------------------------------------------
# Armes
# ---------------------------------------------------------------------------

func _update_weapons(p: PlayerState, pressed: int, dt: float) -> void:
	p.fire_cooldown = maxf(0.0, p.fire_cooldown - dt)
	p.melee_cooldown = maxf(0.0, p.melee_cooldown - dt)
	p.grenade_cooldown = maxf(0.0, p.grenade_cooldown - dt)
	p.equip_timer = maxf(0.0, p.equip_timer - dt)

	# Poste de tir d'un vehicule : munitions propres au vehicule, reserve infinie.
	if p.in_vehicle():
		var v := vehicles[p.vehicle]
		var seat: Dictionary = v.def()["seats"][p.seat]
		if int(seat["weapon"]) != Defs.W_NONE:
			var gun := Defs.weapon(seat["weapon"])
			p.aiming = p.has(Defs.BTN_AIM)
			v.gun_cooldown = maxf(0.0, v.gun_cooldown - dt)
			v.gun_bloom = maxf(0.0, v.gun_bloom - float(gun["bloom_recovery"]) * dt)
			if v.gun_reload > 0.0:
				v.gun_reload -= dt
				if v.gun_reload <= 0.0:
					v.gun_reload = 0.0
					v.gun_magazine = gun["magazine"]
				return
			if (pressed & Defs.BTN_RELOAD) and v.gun_magazine < int(gun["magazine"]):
				v.gun_reload = gun["reload"]
				return
			if p.has(Defs.BTN_FIRE) and v.gun_cooldown <= 0.0:
				if v.gun_magazine > 0:
					_fire_weapon(p, seat["weapon"], p.eye_pos(), p.yaw, p.pitch, current_spread(p), p.vehicle)
					v.gun_magazine -= 1
					v.gun_cooldown = gun["interval"]
					v.gun_bloom = minf(gun["bloom_max"], v.gun_bloom + float(gun["bloom_shot"]))
				else:
					v.gun_reload = gun["reload"]
			return
		if not seat["own_weapon"]:
			p.aiming = false
			return
		p.aiming = p.has(Defs.BTN_AIM) and p.reload_timer <= 0.0

	var def := Defs.weapon(p.active_weapon())
	p.bloom = maxf(0.0, p.bloom - float(def["bloom_recovery"]) * dt)

	if p.reload_timer > 0.0:
		p.reload_timer -= dt
		if p.reload_timer <= 0.0:
			p.reload_timer = 0.0
			var needed: int = int(def["magazine"]) - p.w_mag[p.slot]
			var taken: int = needed if p.w_res[p.slot] < 0 else mini(needed, p.w_res[p.slot])
			p.w_mag[p.slot] += taken
			if p.w_res[p.slot] >= 0:
				p.w_res[p.slot] -= taken

	# Changement d'arme
	var requested := -1
	if p.cmd_slot >= 0 and p.cmd_slot < 2 and p.cmd_slot != p.slot:
		requested = p.cmd_slot
	if pressed & Defs.BTN_NEXT_WEAPON:
		requested = 1 - p.slot
	if requested >= 0:
		p.slot = requested
		p.reload_timer = 0.0
		p.bloom = 0.0
		p.equip_timer = Defs.weapon(p.active_weapon())["equip"]
		return

	# Sur une echelle, les mains sont prises : on peut seulement recharger.
	if p.on_ladder:
		if pressed & Defs.BTN_RELOAD:
			_start_reload(p)
		return

	if (pressed & Defs.BTN_MELEE) and p.melee_cooldown <= 0.0:
		_do_melee(p)
		p.melee_counter = (p.melee_counter + 1) & 0xFF
		p.melee_cooldown = Defs.weapon(Defs.W_KNIFE)["interval"]
		p.fire_cooldown = maxf(p.fire_cooldown, 0.5)
		p.reload_timer = 0.0
		return

	if (pressed & Defs.BTN_GRENADE) and p.grenades > 0 and p.grenade_cooldown <= 0.0:
		_throw_grenade(p)
		p.grenades -= 1
		p.grenade_cooldown = 1.0
		p.fire_cooldown = maxf(p.fire_cooldown, 0.6)
		return

	if pressed & Defs.BTN_RELOAD:
		_start_reload(p)

	var want_fire: bool = p.has(Defs.BTN_FIRE) if def["automatic"] else (pressed & Defs.BTN_FIRE) != 0
	if want_fire and p.fire_cooldown <= 0.0 and p.equip_timer <= 0.0 and p.reload_timer <= 0.0:
		if p.w_mag[p.slot] > 0:
			_fire_weapon(p, p.active_weapon(), p.eye_pos(), p.yaw, p.pitch, current_spread(p), p.vehicle)
			p.w_mag[p.slot] -= 1
			p.fire_cooldown = def["interval"]
			p.bloom = minf(def["bloom_max"], p.bloom + float(def["bloom_shot"]))
			p.spawn_protection = 0.0
			if p.w_mag[p.slot] == 0:
				_start_reload(p)
		else:
			_start_reload(p)


func _start_reload(p: PlayerState) -> void:
	var def := Defs.weapon(p.active_weapon())
	if p.reload_timer > 0.0 or p.w_mag[p.slot] >= int(def["magazine"]) or p.w_res[p.slot] == 0:
		return
	p.reload_timer = def["reload"]


func touching_ammo_crate(p: PlayerState) -> bool:
	return p.alive and not p.in_vehicle() and map.touching_crate(p.pos, p.height())


## Manque-t-il des munitions (reserves, grenades) par rapport a la dotation de depart ?
static func missing_ammo(p: PlayerState) -> bool:
	if p.grenades < Defs.GRENADES_PER_LIFE:
		return true
	for i in 2:
		if p.w_res[i] < int(Defs.weapon(p.w_id[i])["reserve"]):
			return true
	return false


## Ravitaillement : contre une caisse, reserves et grenades reviennent a la dotation de depart,
## une fois toutes les AMMO_CRATE_COOLDOWN secondes.
func _update_resupply(p: PlayerState, dt: float) -> void:
	p.crate_cooldown = maxf(0.0, p.crate_cooldown - dt)
	if p.crate_cooldown > 0.0 or not missing_ammo(p) or not touching_ammo_crate(p):
		return
	for i in 2:
		p.w_res[i] = maxi(p.w_res[i], int(Defs.weapon(p.w_id[i])["reserve"]))
	p.grenades = maxi(p.grenades, Defs.GRENADES_PER_LIFE)
	p.crate_cooldown = Defs.AMMO_CRATE_COOLDOWN
	push_event({"type": Defs.EV_RESUPPLY, "a": p.id, "pos": p.pos, "value": 0})


## Sac de munitions lache par un soldat tue.
func _drop_ammo_pack(pos: Vector3) -> void:
	var slot := ammo_packs[0]
	for a in ammo_packs:
		if not a["active"]:
			slot = a
			break
		if a["timer"] < slot["timer"]:
			slot = a
	slot["active"] = true
	slot["pos"] = Vector3(pos.x, floor_below(pos.x, pos.z, pos.y + 0.3), pos.z)
	slot["timer"] = Defs.AMMO_PACK_LIFETIME


## Un sac rend un chargeur a chaque arme et une grenade, sans depasser la dotation de depart.
func _update_ammo_packs(dt: float) -> void:
	for a in ammo_packs:
		if not a["active"]:
			continue
		a["timer"] -= dt
		if a["timer"] <= 0.0:
			a["active"] = false
			continue
		var at: Vector3 = a["pos"]
		for p in players:
			if not p.active or not p.alive or p.in_vehicle() or Defs.dist_xz(p.pos, at) > Defs.AMMO_PACK_REACH \
					or absf(p.pos.y - at.y) > 1.2 or not missing_ammo(p):
				continue
			for i in 2:
				var def := Defs.weapon(p.w_id[i])
				if p.w_res[i] < int(def["reserve"]):
					p.w_res[i] = mini(def["reserve"], p.w_res[i] + int(def["magazine"]))
			p.grenades = mini(Defs.GRENADES_PER_LIFE, p.grenades + 1)
			a["active"] = false
			push_event({"type": Defs.EV_RESUPPLY, "a": p.id, "pos": at, "value": 1})
			break


## Direction aleatoire dans un cone de demi-angle `half_angle` (radians) autour de `dir`.
func _in_cone(dir: Vector3, half_angle: float) -> Vector3:
	if half_angle <= 0.0:
		return dir
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	var right := up.cross(dir).normalized()
	var real_up := dir.cross(right)
	var r := tan(half_angle) * sqrt(rng.randf())
	var phi := rng.randf() * TAU
	return (dir + right * (r * cos(phi)) + real_up * (r * sin(phi))).normalized()


func _fire_weapon(p: PlayerState, weapon: int, origin: Vector3, yaw: float, pitch: float, spread_deg: float, ignore_vehicle: int) -> void:
	var def := Defs.weapon(weapon)
	p.shot_counter = (p.shot_counter + 1) & 0xFF
	p.time_since_shot = 0.0
	p.quiet_shot = Defs.weapon(weapon)["suppressed"]
	var dir := Defs.forward(yaw, pitch)
	var half_cone := deg_to_rad(spread_deg * 0.5)
	if int(def["fire_mode"]) == Defs.FIRE_ROCKET:
		var d := _in_cone(dir, half_cone)
		_spawn_projectile(0, p.id, origin + d * 0.8, d * float(def["projectile_speed"]), 0.0)
		return
	for i in maxi(1, def["pellets"]):
		var d := _in_cone(dir, half_cone)
		var tr := trace(origin, d, def["range"], p.id, ignore_vehicle)
		if not tr["hit"]:
			continue
		var damage: float = float(def["damage"]) * Defs.damage_falloff(def, tr["distance"])
		if tr["player"] >= 0:
			var zone: int = tr["zone"]
			damage *= float(def["headshot"]) if zone == Defs.ZONE_HEAD else (Defs.LIMB_DAMAGE if zone == Defs.ZONE_LIMB else 1.0)
			damage_player(tr["player"], damage, p.id, weapon, zone)
		elif tr["vehicle"] >= 0:
			damage_vehicle(tr["vehicle"], damage * float(def["vehicle_factor"]), p.id)


func _do_melee(p: PlayerState) -> void:
	var knife := Defs.weapon(Defs.W_KNIFE)
	var eye := p.eye_pos()
	var fwd := Defs.flat_forward(p.yaw)
	var best := Defs.NO_PLAYER
	var best_dist: float = knife["range"]
	for q in players:
		if not q.active or not q.alive or q.id == p.id or q.in_vehicle():
			continue
		var to := q.chest_pos() - eye
		var d := to.length()
		var flat := Vector3(to.x, 0.0, to.z)
		if d > best_dist or (flat.length() > 0.001 and flat.normalized().dot(fwd) < 0.5):
			continue
		if not line_of_sight(eye, q.chest_pos()):
			continue
		best = q.id
		best_dist = d
	if best != Defs.NO_PLAYER:
		damage_player(best, knife["damage"], p.id, Defs.W_KNIFE, Defs.ZONE_NONE)


func _throw_grenade(p: PlayerState) -> void:
	var def := Defs.weapon(Defs.W_GRENADE)
	var dir := Defs.forward(p.yaw, minf(Defs.MAX_PITCH, p.pitch + 0.15))
	_spawn_projectile(1, p.id, p.eye_pos() + dir * 0.5, dir * float(def["projectile_speed"]) + p.vel * 0.5, Defs.GRENADE_FUSE)


# ---------------------------------------------------------------------------
# Lancer de rayons
# ---------------------------------------------------------------------------

func body_pose(p: PlayerState) -> int:
	# Debout dans la cabine du telepherique (ou accroupi derriere ses panneaux), comme a pied.
	if p.in_vehicle() and vehicles[p.vehicle].type != Defs.V_CABLE_CAR \
			and int(vehicles[p.vehicle].def()["seats"][p.seat]["role"]) != Defs.SEAT_GUNNER:
		return Defs.POSE_SEATED
	return Defs.POSE_CROUCHING if p.crouching else Defs.POSE_STANDING


## Premier volume du corps de `p` traverse par le rayon avant `max_t` : [zone, t, normale] ou [].
## La tete ou le torse comptent meme atteints au travers d'un membre (avant-bras devant la poitrine).
func ray_body(p: PlayerState, origin: Vector3, dir: Vector3, max_t: float) -> Array:
	var local_origin := Defs.inverse_rotate_y(origin - p.pos, p.yaw)
	var local_dir := Defs.inverse_rotate_y(dir, p.yaw)
	var first := max_t
	var first_zone := Defs.ZONE_NONE
	var vital_zone := Defs.ZONE_NONE
	var vital := max_t
	var normal := Vector3.UP
	for shape: Array in Defs.HIT_SHAPES[body_pose(p)]:
		var t := -1.0
		var n := Vector3.UP
		var center: Vector3 = shape[1]
		if shape[3] > 0.0:
			t = Defs.ray_sphere(local_origin, local_dir, center, shape[3], max_t)
			if t < 0.0:
				continue
			n = (local_origin + local_dir * t - center).normalized()
		else:
			var half: Vector3 = shape[2]
			var hit := Defs.ray_aabb(local_origin, local_dir, center - half, center + half, max_t)
			if hit.is_empty():
				continue
			t = hit[0]
			n = hit[1]
		if t < first or first_zone == Defs.ZONE_NONE:
			first = t
			normal = n
			first_zone = shape[0]
		if shape[0] != Defs.ZONE_LIMB and (t < vital or vital_zone == Defs.ZONE_NONE):
			vital = t
			vital_zone = shape[0]
	if first_zone == Defs.ZONE_NONE:
		return []
	return [vital_zone if vital_zone != Defs.ZONE_NONE else first_zone, first, Defs.rotate_y(normal, p.yaw)]


## Rayon contre la boite d'un vehicule (lacet seul) : [t, normale monde] ou [].
func ray_vehicle(v: VehicleState, origin: Vector3, dir: Vector3, max_t: float) -> Array:
	var half := v.half()
	var hit := Defs.ray_aabb(Defs.inverse_rotate_y(origin - v.pos, v.yaw), Defs.inverse_rotate_y(dir, v.yaw),
		Vector3(-half.x, 0.0, -half.z), Vector3(half.x, 2.0 * half.y, half.z), max_t)
	if hit.is_empty():
		return []
	return [hit[0], Defs.rotate_y(hit[1], v.yaw)]


## Premier obstacle sur le trajet d'une balle : decor, vehicule ou fantassin.
func trace(from: Vector3, dir: Vector3, max_dist: float, ignore_player: int, ignore_vehicle := -1, hit_players := true) -> Dictionary:
	var r := {"hit": false, "distance": max_dist, "point": Vector3.ZERO, "normal": Vector3.UP, "player": -1, "vehicle": -1,
		"zone": Defs.ZONE_NONE}
	var best := max_dist
	var hit := ray(from, from + dir * max_dist)
	if not hit.is_empty():
		r["hit"] = true
		best = from.distance_to(hit["position"])
		r["normal"] = hit["normal"]
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if not v.active or i == ignore_vehicle:
			continue
		var vh := ray_vehicle(v, from, dir, best)
		if not vh.is_empty() and vh[0] < best:
			best = vh[0]
			r["hit"] = true
			r["vehicle"] = i
			r["player"] = -1
			r["zone"] = Defs.ZONE_NONE
			r["normal"] = vh[1]
	if hit_players:
		for q in players:
			if not q.active or not q.alive or q.id == ignore_player:
				continue
			if q.in_vehicle() and not vehicles[q.vehicle].def()["seats"][q.seat]["exposed"]:
				continue
			# Rejet rapide : le rayon passe-t-il a moins de 1,3 m du milieu du corps ?
			var to := q.pos + Vector3(0, 0.9, 0) - from
			var along := to.dot(dir)
			if along < -1.3 or along > best + 1.3 or (to - dir * along).length_squared() > 1.7:
				continue
			var bh := ray_body(q, from, dir, best)
			if not bh.is_empty() and bh[1] < best:
				best = bh[1]
				r["hit"] = true
				r["player"] = q.id
				r["vehicle"] = -1
				r["zone"] = bh[0]
				r["normal"] = bh[2]
	r["distance"] = best
	r["point"] = from + dir * best
	return r


# ---------------------------------------------------------------------------
# Degats
# ---------------------------------------------------------------------------

## `zone` : partie du corps touchee par une balle (ZONE_NONE : explosion, couteau, chute) ; le gilet
## ne protege que le torse et les degats sans zone. `source` : point d'ou viennent les degats
## (explosion) ; par defaut, les yeux de l'attaquant.
func damage_player(victim: int, amount: float, attacker: int, weapon: int, zone: int, source = null, cause := Defs.KILL_WEAPON) -> void:
	if ended or victim < 0 or victim >= Defs.MAX_PLAYERS:
		return
	var v := players[victim]
	if not v.active or not v.alive or amount <= 0.0:
		return
	var self_damage := attacker == victim
	if not self_damage and v.spawn_protection > 0.0:
		return
	if attacker >= 0 and not self_damage and not settings["friendly_fire"] and not are_enemies(attacker, victim):
		return
	if cause == Defs.KILL_WEAPON and (zone == Defs.ZONE_TORSO or zone == Defs.ZONE_NONE) and weapon != Defs.W_KNIFE:
		amount *= float(Defs.VEST_DAMAGE[v.vest()])
	v.health -= amount
	v.time_since_damage = 0.0
	# Direction du coup pour l'indicateur du HUD.
	var known := source != null or (attacker >= 0 and not self_damage and players[attacker].active)
	if known:
		var from: Vector3 = source if source != null else players[attacker].eye_pos()
		v.damage_dir = Defs.yaw_of(from - v.pos)
		v.damage_counter = (v.damage_counter + 1) & 0xFF
	if attacker >= 0 and not self_damage:
		v.last_attacker = attacker
		players[attacker].hit_counter = (players[attacker].hit_counter + 1) & 0xFF
	if v.health <= 0.0:
		kill_player(victim, attacker, weapon, zone == Defs.ZONE_HEAD, cause)


func kill_player(victim: int, killer: int, weapon: int, headshot: bool, cause := Defs.KILL_WEAPON) -> void:
	var v := players[victim]
	if not v.alive:
		return
	if v.in_vehicle():
		exit_vehicle(v)
		# Tue en l'air (helicoptere) : le corps tombe au sol, il ne reste pas suspendu.
		var floor := floor_below(v.pos.x, v.pos.z, v.pos.y + 0.3)
		if v.pos.y - floor > 1.5:
			v.pos.y = floor
	v.alive = false
	v.health = 0.0
	v.vel = Vector3.ZERO
	v.reload_timer = 0.0
	v.aiming = false
	v.sprinting = false
	v.deaths += 1
	v.respawn_timer = float(settings["respawn_delay"])
	_drop_ammo_pack(v.pos)
	if killer >= 0 and killer != victim and players[killer].active:
		var k := players[killer]
		if are_enemies(killer, victim):
			k.kills += 1
			k.score += 100
		else:
			k.score -= 100
	push_event({"type": Defs.EV_KILL, "a": killer, "b": victim, "weapon": weapon, "headshot": headshot, "value": cause, "pos": v.pos})
	if mode:
		mode.on_kill(killer, victim)


func damage_vehicle(index: int, amount: float, attacker: int) -> void:
	if index < 0 or index >= Defs.MAX_VEHICLES or amount <= 0.0 or ended:
		return
	var v := vehicles[index]
	if not v.active:
		return
	if attacker >= 0 and not settings["friendly_fire"]:
		for o in v.occupants:
			if o >= 0 and o != attacker and not are_enemies(attacker, o):
				return      # vehicule occupe par un allie
	v.health -= amount
	if attacker >= 0:
		v.last_attacker = attacker
		v.time_since_attack = 0.0
		players[attacker].hit_counter = (players[attacker].hit_counter + 1) & 0xFF
	if v.health <= 0.0:
		_destroy_vehicle(index)


func explode(pos: Vector3, owner_id: int, weapon: int, radius: float, damage: float) -> void:
	push_event({"type": Defs.EV_EXPLOSION, "a": owner_id, "weapon": weapon, "pos": pos, "value": radius})
	var probe := pos + Vector3(0, 0.2, 0)
	for q in players:
		if not q.active or not q.alive:
			continue
		if q.in_vehicle() and not vehicles[q.vehicle].def()["seats"][q.seat]["exposed"]:
			continue
		var d := pos.distance_to(q.chest_pos())
		if d > radius or not line_of_sight(probe, q.chest_pos()):
			continue
		var dmg := damage * (1.0 - d / radius)
		if q.id == owner_id:
			dmg *= 0.5
		damage_player(q.id, dmg, owner_id, weapon, Defs.ZONE_NONE, pos)
	var vehicle_factor: float = Defs.weapon(weapon)["vehicle_factor"] if weapon != Defs.W_NONE else 0.0
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if not v.active:
			continue
		var half := v.half()
		var d := maxf(0.0, pos.distance_to(v.pos + Vector3(0, half.y, 0)) - maxf(half.x, half.z) * 0.5)
		if d < radius:
			damage_vehicle(i, damage * (1.0 - d / radius) * vehicle_factor, owner_id)


# ---------------------------------------------------------------------------
# Projectiles
# ---------------------------------------------------------------------------

func _spawn_projectile(type: int, owner_id: int, pos: Vector3, vel: Vector3, timer: float) -> void:
	for pr in projectiles:
		if pr["active"]:
			continue
		pr["active"] = true
		pr["type"] = type
		pr["owner"] = owner_id
		pr["pos"] = pos
		pr["vel"] = vel
		pr["timer"] = timer
		return


func _update_projectiles(dt: float) -> void:
	for pr in projectiles:
		if not pr["active"]:
			continue
		var pos: Vector3 = pr["pos"]
		var vel: Vector3 = pr["vel"]
		var owner_id: int = pr["owner"]
		if int(pr["type"]) == 0:
			var def := Defs.weapon(Defs.W_ROCKET)
			pr["timer"] += dt
			var step := vel * dt
			var length := step.length()
			var dir := step / maxf(length, 1e-5)
			var young: bool = pr["timer"] < 0.2
			var ignore_vehicle := players[owner_id].vehicle if young and owner_id >= 0 else -1
			var tr := trace(pos, dir, length, owner_id if young else Defs.NO_PLAYER, ignore_vehicle)
			if tr["hit"]:
				if tr["player"] >= 0:
					damage_player(tr["player"], def["damage"], owner_id, Defs.W_ROCKET, Defs.ZONE_NONE)
				elif tr["vehicle"] >= 0:
					damage_vehicle(tr["vehicle"], float(def["damage"]) * float(def["vehicle_factor"]), owner_id)
				pr["active"] = false
				explode(tr["point"] - dir * 0.2, owner_id, Defs.W_ROCKET, def["splash_radius"], def["splash_damage"])
				continue
			pos += step
			pr["pos"] = pos
			if pr["timer"] > Defs.ROCKET_LIFETIME or not map.contains(pos):
				pr["active"] = false
				explode(pos, owner_id, Defs.W_ROCKET, def["splash_radius"], def["splash_damage"])
		else:
			var def := Defs.weapon(Defs.W_GRENADE)
			pr["timer"] -= dt
			vel.y -= Defs.GRAVITY * dt
			var step := vel * dt
			var length := step.length()
			var hit := ray(pos, pos + step) if length > 1e-5 else {}
			if not hit.is_empty():
				var n: Vector3 = hit["normal"]
				pos = hit["position"] + n * 0.05
				vel = (vel - n * (2.0 * vel.dot(n))) * Defs.GRENADE_BOUNCE
				if n.y > 0.7 and vel.length() < 1.0:
					vel = Vector3.ZERO
			else:
				pos += step
			pr["pos"] = pos
			pr["vel"] = vel
			if pr["timer"] <= 0.0:
				pr["active"] = false
				explode(pos + Vector3(0, 0.1, 0), owner_id, Defs.W_GRENADE, def["splash_radius"], def["splash_damage"])


# ---------------------------------------------------------------------------
# Vehicules
# ---------------------------------------------------------------------------

func _spawn_vehicles() -> void:
	# Les cabines du telepherique font partie du decor : elles marchent meme sans vehicules.
	for i in mini(Defs.MAX_VEHICLES, map.vehicle_spawns.size()):
		var type := int(map.vehicle_spawns[i]["type"])
		if type >= Defs.VEHICLES.size() or (not settings["vehicles"] and type != Defs.V_CABLE_CAR):
			continue
		if type == Defs.V_CABLE_CAR and not Cableway.exists(map.cableway):
			continue
		vehicles[i].spawn_index = i
		_respawn_vehicle(i)


## Horloge du telepherique (s) : l'horaire des cabines (sim/cableway.gd) en decoule.
func cable_clock() -> float:
	return tick * Defs.TICK_DT


## Cabine (0 ou 1) d'un vehicule du telepherique : celle qui apparait a la gare basse est la 0.
func cabin_of(v: VehicleState) -> int:
	var heads: Array = map.cableway.get("heads", [])
	if heads.is_empty() or v.spawn_index < 0:
		return 0
	var at: Vector3 = map.vehicle_spawns[v.spawn_index]["pos"]
	return 0 if Defs.dist_xz(at, heads[0]) <= Defs.dist_xz(at, heads[heads.size() - 1]) else 1


## Pose la cabine ou la met son horaire ; renvoie sa pose (Cableway.cabin_pose).
func _place_cabin(v: VehicleState) -> Dictionary:
	var pose := Cableway.cabin_pose(map.cableway, cabin_of(v), cable_clock())
	v.pos = pose["pos"]
	v.vel = pose["vel"]
	v.yaw = pose["yaw"]
	v.tilt_pitch = 0.0
	v.tilt_roll = 0.0
	return pose


func _respawn_vehicle(index: int) -> void:
	var s: Dictionary = map.vehicle_spawns[vehicles[index].spawn_index]
	var spawn_index := vehicles[index].spawn_index
	var v := VehicleState.new()
	vehicles[index] = v
	v.spawn_index = spawn_index
	v.active = true
	v.type = s["type"]
	v.team = s["team"]
	v.pos = s["pos"]
	v.yaw = s["yaw"]
	if v.type == Defs.V_CABLE_CAR:
		_place_cabin(v)      # suspendue a son cable, pas posee au sol
	else:
		v.pos.y = floor_below(v.pos.x, v.pos.z, v.pos.y + 3.0)
	v.prev_pos = v.pos
	v.prev_yaw = v.yaw
	v.health = v.def()["health"]
	for seat: Dictionary in v.def()["seats"]:
		if int(seat["weapon"]) != Defs.W_NONE:
			v.gun_magazine = Defs.weapon(seat["weapon"])["magazine"]
	_sync_vehicle_body(index)


## La boite du vehicule dans le monde physique : elle arrete les fantassins.
func _sync_vehicle_body(index: int) -> void:
	var v := vehicles[index]
	var body := _vehicle_bodies[index]
	var node := _vehicle_shapes[index]
	if not v.active:
		if not node.disabled:
			node.disabled = true
			body.position = Vector3(0, -800 - index * 10, 0)
		return
	var half := v.half()
	(node.shape as BoxShape3D).size = half * 2.0
	node.position = Vector3(0, half.y, 0)
	node.disabled = false
	body.global_transform = Transform3D(Basis(Vector3.UP, v.yaw), v.pos)


## Vehicule le plus proche dans lequel le joueur peut monter (-1 sinon).
func usable_vehicle_near(p: PlayerState) -> int:
	var best := -1
	var best_dist := 1e9
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if not v.active or v.free_seat() < 0:
			continue
		if v.type == Defs.V_CABLE_CAR and v.vel.length() > 0.05:
			continue      # on monte en cabine a quai, a l'arret
		var half := v.half()
		var d := Defs.dist_xz(p.pos, v.pos)
		if d < maxf(half.x, half.z) + 2.0 and absf(p.pos.y - v.pos.y) < 3.0 and d < best_dist:
			best = i
			best_dist = d
	return best


func _enter_vehicle(p: PlayerState, index: int) -> void:
	var v := vehicles[index]
	var s := v.free_seat()
	if s < 0:
		return
	v.occupants[s] = p.id
	p.vehicle = index
	p.seat = s
	p.reload_timer = 0.0
	p.aiming = false
	p.sprinting = false
	_movers[p.id].position = Vector3(0, -500 - p.id * 3, 0)
	_update_vehicle_occupants(index)


## Pose un vehicule ailleurs (patrouille de mission qui devient reelle, retour a son point de depart).
func place_vehicle(index: int, pos: Vector3, yaw: float) -> void:
	var v := vehicles[index]
	v.pos = pos
	v.prev_pos = pos
	v.vel = Vector3.ZERO
	v.yaw = yaw
	v.prev_yaw = yaw
	_sync_vehicle_body(index)


func board_vehicle(id: int, index: int) -> bool:
	if id < 0 or id >= Defs.MAX_PLAYERS or index < 0 or index >= Defs.MAX_VEHICLES or not vehicles[index].active:
		return false
	var p := players[id]
	if not p.active or not p.alive or p.in_vehicle():
		return false
	_enter_vehicle(p, index)
	return p.vehicle == index


func _switch_seat(p: PlayerState) -> void:
	var v := vehicles[p.vehicle]
	var count: int = v.def()["seats"].size()
	for i in range(1, count):
		var s := (p.seat + i) % count
		if v.occupants[s] >= 0:
			continue
		v.occupants[p.seat] = -1
		v.occupants[s] = p.id
		p.seat = s
		_update_vehicle_occupants(p.vehicle)
		return
	# Vehicule plein : un humain echange sa place avec le bot suivant (pour lui laisser le volant).
	if p.is_bot:
		return
	for i in range(1, count):
		var s := (p.seat + i) % count
		var o := players[v.occupants[s]]
		if not o.is_bot:
			continue
		v.occupants[p.seat] = o.id
		o.seat = p.seat
		o.aiming = false
		v.occupants[s] = p.id
		p.seat = s
		p.aiming = false
		_update_vehicle_occupants(p.vehicle)
		return


func exit_vehicle(p: PlayerState) -> void:
	if not p.in_vehicle():
		return
	var v := vehicles[p.vehicle]
	var half := v.half()
	if p.seat < Defs.MAX_SEATS and v.occupants[p.seat] == p.id:
		v.occupants[p.seat] = -1
	var side := half.x + 0.8
	# Cabine du telepherique : on descend d'abord du cote du quai (l'exterieur de la ligne).
	var cabin := v.type == Defs.V_CABLE_CAR
	var first := -Cableway.cabin_side(cabin_of(v)) if cabin else -1.0
	var candidates := [Vector3(first * side, 0, 0), Vector3(-first * side, 0, 0), Vector3(0, 0, half.z + 1.0), Vector3(0, 0, -(half.z + 1.0))]
	var exit_pos := v.pos + Vector3(0, 2.0 * half.y + 0.1, 0)      # a defaut : sur le toit
	for c: Vector3 in candidates:
		var pos := v.pos + Defs.rotate_y(c, v.yaw)
		if cabin:
			# De la cabine, on sort au niveau de son plancher : celui du quai a l'arret, le vide en ligne.
			pos.y = v.pos.y + float(v.def()["seats"][0]["offset"].y) + 0.01
			var quay := floor_below(pos.x, pos.z, pos.y + 0.6)
			if absf(pos.y - quay) < 0.6:
				pos.y = quay
			if not blocked(pos, Defs.STAND_HEIGHT):
				exit_pos = pos
				break
			continue
		# Au sol, on pose les pieds sur le relief ; en vol, on saute de la hauteur de l'appareil.
		var floor := floor_below(pos.x, pos.z, v.pos.y + 1.0)
		if v.pos.y - floor < 1.5:
			pos.y = floor
		if not blocked(pos, Defs.STAND_HEIGHT):
			exit_pos = pos
			break
	p.pos = exit_pos
	p.prev_pos = exit_pos
	p.vel = v.vel * 0.5
	p.vehicle = -1
	p.seat = 0
	p.on_ground = false
	_set_crouch(p, false)
	_movers[p.id].global_position = exit_pos
	_movers[p.id].velocity = p.vel


func _update_vehicle_occupants(index: int) -> void:
	var v := vehicles[index]
	var seats: Array = v.def()["seats"]
	for s in seats.size():
		var id := v.occupants[s]
		if id < 0:
			continue
		var p := players[id]
		if not p.active or not p.alive or p.vehicle != index:
			v.occupants[s] = -1
			continue
		p.pos = v.seat_pos(s, p.yaw)
		p.vel = v.vel
		p.on_ground = true
		p.sprinting = false
		# Assis (a califourchon sur la motoneige) ; le mitrailleur de la jeep est debout, celui de
		# l'helicoptere a genoux (cabine basse) ; debout dans la cabine du telepherique, accroupi
		# derriere ses panneaux si on le demande.
		if v.type == Defs.V_CABLE_CAR:
			p.crouching = p.has(Defs.BTN_CROUCH)
		else:
			p.crouching = int(seats[s]["role"]) != Defs.SEAT_GUNNER or v.type == Defs.V_HELICOPTER


## Boite alignee sur les axes qui englobe le vehicule : [min, max].
func vehicle_bounds(v: VehicleState) -> Array:
	var half := v.half()
	var r := maxf(half.x, half.z)
	var c := absf(cos(v.yaw))
	var s := absf(sin(v.yaw))
	var ex := minf(r, half.x * c + half.z * s)
	var ez := minf(r, half.x * s + half.z * c)
	return [Vector3(v.pos.x - ex, v.pos.y, v.pos.z - ez), Vector3(v.pos.x + ex, v.pos.y + 2.0 * half.y, v.pos.z + ez)]


## La boite orientee du vehicule recouvre-t-elle celle d'un fantassin aux pieds en `feet` ?
func vehicle_overlaps_player(v: VehicleState, feet: Vector3, height: float) -> bool:
	var half := v.half()
	if feet.y + height <= v.pos.y or feet.y >= v.pos.y + 2.0 * half.y:
		return false
	var local := Defs.inverse_rotate_y(feet - v.pos, v.yaw)
	var reach := Defs.PLAYER_HALF_WIDTH
	return absf(local.x) < half.x + reach and absf(local.z) < half.z + reach


func _vehicles_overlap(a: VehicleState, a_pos: Vector3, a_yaw: float, b: VehicleState) -> bool:
	var ha := a.half()
	var hb := b.half()
	if a_pos.y >= b.pos.y + 2.0 * hb.y or b.pos.y >= a_pos.y + 2.0 * ha.y:
		return false
	var d := b.pos - a_pos
	var axes := [Defs.flat_right(a_yaw), Defs.flat_forward(a_yaw), Defs.flat_right(b.yaw), Defs.flat_forward(b.yaw)]
	for n: Vector3 in axes:
		var ra := ha.x * absf(axes[0].dot(n)) + ha.z * absf(axes[1].dot(n))
		var rb := hb.x * absf(axes[2].dot(n)) + hb.z * absf(axes[3].dot(n))
		if absf(d.dot(n)) >= ra + rb:
			return false
	return true


## Le decor arrete-t-il le vehicule ? Le relief et ce qui fait moins de 45 cm ne comptent pas.
func _vehicle_blocked(v: VehicleState) -> bool:
	var half := v.half()
	var h := 2.0 * half.y - 0.45
	return _box_hits(v.pos + Vector3(0, 0.45 + h * 0.5, 0), Vector3(half.x * 2.0, h, half.z * 2.0), v.yaw, Defs.L_SOLID)


## Hauteur ou roulent les roues : relief, ou dessus d'un obstacle bas.
func drive_height(x: float, z: float, y: float) -> float:
	var hit := ray(Vector3(x, y + 0.5, z), Vector3(x, y - 60.0, z))
	return hit["position"].y if not hit.is_empty() else ground_height(x, z)


## Repousse les fantassins que le vehicule chevauche ; faux si l'un d'eux est coince.
func _push_players_out_of(v: VehicleState) -> bool:
	var half := v.half()
	var top := v.pos.y + 2.0 * half.y
	var reach := Defs.PLAYER_HALF_WIDTH + 0.04
	var ok := true
	for q in players:
		if not q.active or not q.alive or q.in_vehicle():
			continue
		if not vehicle_overlaps_player(v, q.pos, q.height()) or q.pos.y >= top - 0.3:
			continue      # libre, ou debout sur le vehicule
		var local := Defs.inverse_rotate_y(q.pos - v.pos, v.yaw)
		var out_x := half.x + reach - absf(local.x)
		var out_z := half.z + reach - absf(local.z)
		if out_x < out_z:
			local.x = -(half.x + reach) if local.x < 0.0 else half.x + reach
		else:
			local.z = -(half.z + reach) if local.z < 0.0 else half.z + reach
		var pushed := v.pos + Defs.rotate_y(Vector3(local.x, 0.0, local.z), v.yaw)
		pushed.y = q.pos.y
		_box.size = Vector3(0.66, q.height() - 0.3, 0.66)
		if _box_hits(pushed + Vector3(0, 0.3 + (q.height() - 0.3) * 0.5, 0), _box.size, 0.0, Defs.L_SOLID):
			ok = false
			continue
		q.pos = pushed
		q.vel.x = v.vel.x
		q.vel.z = v.vel.z
		_movers[q.id].global_position = pushed
	return ok


func _destroy_vehicle(index: int) -> void:
	var v := vehicles[index]
	v.active = false
	v.respawn_timer = v.def()["respawn"]
	var cause := Defs.KILL_CRASH if v.last_attacker < 0 else Defs.KILL_WEAPON
	for id in v.occupants.duplicate():
		if id >= 0:
			kill_player(id, v.last_attacker, Defs.W_NONE, false, cause)
	v.occupants = [-1, -1, -1, -1]
	_sync_vehicle_body(index)
	push_event({"type": Defs.EV_VEHICLE_DESTROYED, "a": v.last_attacker, "value": v.type, "pos": v.pos})
	explode(v.pos + Vector3(0, 1.0, 0), v.last_attacker, Defs.W_NONE, 8.0, 120.0)


func _update_vehicles(dt: float) -> void:
	for i in Defs.MAX_VEHICLES:
		var v := vehicles[i]
		if not v.active:
			if v.spawn_index >= 0 and v.respawn_timer > 0.0:
				v.respawn_timer -= dt
				# Une cabine remplacee reparait a quai (pas en l'air) : elle attend l'arret de son horaire.
				if v.respawn_timer <= 0.0 and int(map.vehicle_spawns[v.spawn_index]["type"]) == Defs.V_CABLE_CAR \
						and not Cableway.cabin_pose(map.cableway, cabin_of(v), cable_clock())["docked"]:
					v.respawn_timer = 0.01
				elif v.respawn_timer <= 0.0:
					_respawn_vehicle(i)
			continue
		v.time_since_attack += dt
		if v.time_since_attack > Defs.VEHICLE_KILL_CREDIT:
			v.last_attacker = -1
		if v.type == Defs.V_CABLE_CAR:
			# Cabine : suit l'horaire de son cable, sans collision (les gares et les pylones sont faits
			# pour elle) ; elle ecarte les fantassins de son passage a quai.
			_place_cabin(v)
			_push_players_out_of(v)
			_sync_vehicle_body(i)
			_update_vehicle_occupants(i)
			continue
		var half := v.half()
		var driver_id := v.occupants[0]
		var driver: PlayerState = players[driver_id] if driver_id >= 0 else null
		var prev_pos := v.pos
		var prev_yaw := v.yaw

		if v.type == Defs.V_JEEP or v.type == Defs.V_SNOWMOBILE:
			# Conduite au sol : la jeep, ou la motoneige (plus vive, plus courte, qui se couche dans les virages).
			var g: Dictionary = Defs.SNOWMOBILE if v.type == Defs.V_SNOWMOBILE else Defs.JEEP
			var speed := v.vel.dot(Defs.flat_forward(v.yaw))
			var throttle := driver.cmd_forward if driver else 0.0
			var wheel := clampf(driver.cmd_right, -1.0, 1.0) if driver else 0.0
			var centering := absf(wheel) < absf(v.steer) and wheel * v.steer >= 0.0
			v.steer = Defs.approach(v.steer, wheel, float(g["steer_return"] if centering else g["steer_speed"]) * dt)
			if throttle != 0.0:
				speed += throttle * float(g["brake"] if speed * throttle < 0.0 else g["accel"]) * dt
			else:
				speed -= speed * minf(1.0, 1.5 * dt)
			speed += Defs.GRAVITY * 0.5 * sin(v.tilt_pitch) * dt      # la pente freine ou entraine
			speed = clampf(speed, -float(g["max_reverse"]), g["max_speed"])
			# Volant a droite : le cap diminue (lacet positif vers la gauche).
			var yaw_rate := v.steer * minf(g["max_yaw_rate"], absf(speed) / float(g["min_turn_radius"])) * (-1.0 if speed < 0.0 else 1.0)
			v.yaw = wrapf(v.yaw - yaw_rate * dt, -PI, PI)
			# L'essieu arriere avance dans l'axe ; le centre, devant lui, part vers l'interieur du virage.
			v.vel = Defs.flat_forward(v.yaw) * speed + Defs.flat_right(v.yaw) * (yaw_rate * float(g["rear_axle"]))
			v.pos += v.vel * dt
			v.pos.y = drive_height(v.pos.x, v.pos.z, prev_pos.y)
			v.vel.y = 0.0
			var axle := half.z * 0.75
			var track := half.x * 0.8
			var front := v.pos + Defs.rotate_y(Vector3(0, 0, -axle), v.yaw)
			var rear := v.pos + Defs.rotate_y(Vector3(0, 0, axle), v.yaw)
			var right := v.pos + Defs.rotate_y(Vector3(track, 0, 0), v.yaw)
			var left := v.pos + Defs.rotate_y(Vector3(-track, 0, 0), v.yaw)
			v.tilt_pitch = atan2(drive_height(rear.x, rear.z, v.pos.y) - drive_height(front.x, front.z, v.pos.y), 2.0 * axle)
			v.tilt_roll = atan2(drive_height(right.x, right.z, v.pos.y) - drive_height(left.x, left.z, v.pos.y), 2.0 * track) \
				+ clampf(float(g["lean"]) * speed * yaw_rate, -float(g["max_lean"]), g["max_lean"])
			# Ecrasement des fantassins
			if absf(speed) > Defs.RUN_OVER_SPEED:
				for q in players:
					if q.active and q.alive and not q.in_vehicle() and vehicle_overlaps_player(v, q.pos, q.height() - 0.44):
						damage_player(q.id, 200.0, driver_id, Defs.W_NONE, Defs.ZONE_NONE, null, Defs.KILL_VEHICLE)
		else:
			var piloted := driver != null
			v.rotor = Defs.approach(v.rotor, 1.0 if piloted else 0.0, 0.5 * dt)
			if piloted and v.rotor > 0.6:
				var lift := (1.0 if driver.has(Defs.BTN_JUMP) else 0.0) - (1.0 if driver.has(Defs.BTN_CROUCH) else 0.0)
				var wish := (Defs.flat_forward(v.yaw) * driver.cmd_forward + Defs.flat_right(v.yaw) * driver.cmd_right) * Defs.HELI_MAX_SPEED
				var diff := Vector3(wish.x - v.vel.x, 0.0, wish.z - v.vel.z)
				if diff.length() > Defs.HELI_ACCEL * dt:
					diff = diff.normalized() * (Defs.HELI_ACCEL * dt)
				v.vel.x += diff.x
				v.vel.z += diff.z
				v.vel.y = Defs.approach(v.vel.y, lift * Defs.HELI_CLIMB_SPEED, 12.0 * dt)
				v.yaw = Defs.approach_angle(v.yaw, driver.cmd_yaw, Defs.HELI_YAW_RATE * dt)
				v.tilt_pitch = lerpf(v.tilt_pitch, driver.cmd_forward * 0.25, minf(1.0, 3.0 * dt))
				v.tilt_roll = lerpf(v.tilt_roll, driver.cmd_right * 0.3, minf(1.0, 3.0 * dt))
			else:
				# Sans pilote : autorotation, descente controlee.
				v.vel.x *= 1.0 - minf(1.0, 0.8 * dt)
				v.vel.z *= 1.0 - minf(1.0, 0.8 * dt)
				v.vel.y = maxf(v.vel.y - 6.0 * dt, -7.0)
				v.tilt_pitch = lerpf(v.tilt_pitch, 0.0, minf(1.0, 2.0 * dt))
				v.tilt_roll = lerpf(v.tilt_roll, 0.0, minf(1.0, 2.0 * dt))
			v.pos += v.vel * dt
			var ground := floor_below(v.pos.x, v.pos.z, maxf(v.pos.y, prev_pos.y) + 0.6)
			if v.pos.y < ground:
				if v.vel.y < -12.0:
					damage_vehicle(i, -v.vel.y * 15.0, -1)
				v.pos.y = ground
				v.vel = Vector3(v.vel.x * 0.5, 0.0, v.vel.z * 0.5)
			if v.pos.y > Defs.HELI_CEILING:
				v.pos.y = Defs.HELI_CEILING
				v.vel.y = minf(0.0, v.vel.y)

		if not v.active:
			continue
		# Collision avec le decor : retour a la position et au cap precedents.
		if _vehicle_blocked(v):
			var impact := v.vel.length()
			v.pos = prev_pos
			v.yaw = prev_yaw
			v.vel = v.vel * -0.2
			if impact > 12.0:
				damage_vehicle(i, impact * 6.0, -1)
			if not v.active:
				continue
		# Les autres vehicules arretent celui-ci comme le decor (sauf s'ils se chevauchaient deja).
		for j in Defs.MAX_VEHICLES:
			var o := vehicles[j]
			if j == i or not o.active:
				continue
			if not _vehicles_overlap(v, v.pos, v.yaw, o) or _vehicles_overlap(v, prev_pos, prev_yaw, o):
				continue
			var impact := (v.vel - o.vel).length()
			v.pos = prev_pos
			v.yaw = prev_yaw
			v.vel = v.vel * -0.2
			if impact > 12.0:
				damage_vehicle(i, impact * 4.0, -1)
			break
		if not v.active:
			continue
		# Fantassins : ecartes du passage, ou le vehicule s'arrete s'ils sont coinces.
		if not _push_players_out_of(v):
			v.pos = prev_pos
			v.yaw = prev_yaw
			v.vel = Vector3.ZERO
			_push_players_out_of(v)
		v.pos.x = clampf(v.pos.x, map.bounds_min.x + 3.0, map.bounds_max.x - 3.0)
		v.pos.z = clampf(v.pos.z, map.bounds_min.z + 3.0, map.bounds_max.z - 3.0)
		_sync_vehicle_body(i)
		_update_vehicle_occupants(i)
