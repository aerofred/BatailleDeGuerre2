class_name BotBrain
extends RefCounted
## Cerveau d'un bot. Il ne triche pas : il lit l'etat du monde comme un joueur (ligne de vue
## reelle, champ de vision, temps de reaction) et produit la meme commande qu'un humain.
## Ses chemins viennent du maillage de navigation de la carte (echelles comprises).

const ORBIT_RADIUS := 30.0      # helicoptere en appui : cercle autour de l'objectif

var id := 0
var serial := 0
var world: World
var rng := RandomNumberGenerator.new()
var recoil: WeaponRecoil

var _alive := false
var _yaw := 0.0
var _pitch := 0.0
var _last_shot := 0

var _target := -1
var _target_visible := false
var _perception_timer := 0.0
var _reaction_left := 0.0
var _time_on_target := 0.0
var _last_seen := Vector3.ZERO
var _last_seen_age := 999.0
var _aim_head := false
var _aim_error := Vector3.ZERO
var _aim_error_timer := 0.0

var _burst := false
var _burst_timer := 0.0
var _tap_timer := 0.0
var _target_distance := 999.0
var _grenade_timer := 0.0

var _path := PackedVector3Array()
var _path_index := 0
var _path_goal := Vector3.ZERO
var _repath := 0.0
var _strafe_dir := 1.0
var _strafe_timer := 0.0
var _wants_move := false
var _last_pos := Vector3.ZERO
var _stuck_timer := 0.0
var _unstuck_timer := 0.0
var _unstuck_dir := 1.0
var _toggle := false

var _heard := Vector3.ZERO           # bruit entendu dans la nuit
var _heard_age := 999.0
var _push_objective := false         # ce bot fonce sur l'objectif plutot que de s'arreter pour un duel
var _advancing := false
var _urgent := false
var _knife_only := false
var _patrol_timer := 0.0
var _patrol_point := Vector3.ZERO
var _road_path := PackedInt32Array()
var _road_index := 0
var _road_goal := Vector3.ZERO
var _road_timer := 0.0

var _seat_time := 0.0
var _drive_stuck := 0.0
var _reverse_timer := 0.0
var _reverse_steer := 1.0

# Commande en cours de construction
var _fwd := 0.0
var _right := 0.0
var _buttons := 0
var _slot := -1


func _init(p_world: World, p_id: int, p_serial: int, rng_seed: int) -> void:
	world = p_world
	id = p_id
	serial = p_serial
	rng.seed = rng_seed
	recoil = WeaponRecoil.new(rng_seed ^ 0xA5A5A5)


func think(dt: float) -> void:
	var me := world.players[id]
	# Recul : comme pour un joueur, chaque tir releve la vue, que la visee du bot doit rattraper.
	if not me.alive or not _alive:
		recoil.reset()
		_last_shot = me.shot_counter
	elif me.shot_counter != _last_shot:
		recoil.kick(world.equipped_weapon(me), me.aiming, me.crouching, mini((me.shot_counter - _last_shot) & 0xFF, 4))
		_last_shot = me.shot_counter
	if me.alive and _alive:
		var gained := recoil.update(dt)
		_yaw = wrapf(_yaw + gained.x, -PI, PI)
		_pitch = clampf(_pitch + gained.y, -Defs.MAX_PITCH, Defs.MAX_PITCH)
	_fwd = 0.0
	_right = 0.0
	_buttons = 0
	_slot = -1
	_decide(me, dt)
	# Un bot ne marche pas a l'eau : il s'arrete au bord (quai, cale) plutot que de s'y noyer.
	if me.alive and not me.in_vehicle() and not world.map.water.is_empty() and (_fwd != 0.0 or _right != 0.0):
		var dir := Defs.flat_forward(_yaw) * _fwd + Defs.flat_right(_yaw) * _right
		var length := dir.length()
		if length > 0.01:
			var ahead := me.pos + dir * (0.9 / length)
			var level := world.map.water_level(ahead.x, ahead.z)
			if level > -1e8 and world.floor_below(ahead.x, ahead.z, me.pos.y + 0.6) < level + 0.05:
				_fwd = 0.0
				_right = 0.0
	var yaw := _yaw
	var pitch := _pitch
	if me.alive:
		yaw = wrapf(yaw + recoil.yaw(), -PI, PI)
		pitch = clampf(pitch + recoil.pitch(), -Defs.MAX_PITCH, Defs.MAX_PITCH)
	world.set_command(id, _fwd, _right, yaw, pitch, _buttons, _slot)


func _press(button: int) -> void:
	_toggle = not _toggle      # front montant un pas sur deux
	if _toggle:
		_buttons |= button


func _decide(me: PlayerState, dt: float) -> void:
	var prof: Dictionary = Defs.BOT_SKILLS[clampi(me.bot_skill, 0, Defs.BOT_SKILLS.size() - 1)]
	if not me.alive:
		_alive = false
		_target = -1
		_path = PackedVector3Array()
		return
	if not _alive:
		_alive = true
		_yaw = me.yaw
		_pitch = me.pitch
		_repath = 0.0
		_stuck_timer = 0.0
		_last_pos = me.pos
		_last_seen_age = 999.0
	if world.ended:
		return

	var objective: BotObjective = world.mode.bot_objective(me) if world.mode else BotObjective.new()
	# Guetteur (mission) : il voit plus loin que son niveau.
	if objective.view_distance > float(prof["view"]):
		prof = prof.duplicate()
		prof["view"] = objective.view_distance

	_perception_timer -= dt
	if _perception_timer <= 0.0:
		_perceive(me, prof, objective.unaware, objective.attack)
		_perception_timer = 0.1 + rng.randf_range(0.0, 0.05)

	if not me.in_vehicle() and _seat_time > 0.0:
		_seat_time = 0.0      # descendu : on repart a pied
		_path = PackedVector3Array()
		_repath = 0.0
	if me.in_vehicle():
		_update_in_vehicle(me, prof, objective, dt)
		return

	# Transport : vehicule designe par le mode (mission), ou celui de l'unique humain de l'equipe, ou
	# montent les bots les plus proches.
	var ride := objective.vehicle if objective.vehicle >= 0 else (-1 if objective.urgent else _ride_to_board(me))
	# Charge ou documents (mission) : a portee, on maintient Utiliser, sur place.
	var interacting := objective.interact and ride < 0 and Defs.dist_xz(me.pos, objective.position) < 1.6 \
		and absf(me.pos.y - objective.position.y) < 1.5
	if ride >= 0:
		var v := world.vehicles[ride]
		objective = BotObjective.go(v.pos, maxf(v.half().x, v.half().z) + 1.2)
	# Un bot qui a un objectif a atteindre ne s'arrete pas pour un duel a longue portee : il avance en
	# tirant. Sinon le combat au centre de la carte bloque tout.
	_knife_only = objective.knife and objective.attack >= 0 and _target == objective.attack
	_advancing = objective.kind == BotObjective.GOTO and (objective.urgent or _push_objective or _target_distance > 40.0 or _knife_only)
	_urgent = objective.kind == BotObjective.GOTO and objective.urgent

	var engaged := _update_combat(me, prof, false, dt)
	_wants_move = false
	if engaged:
		if _advancing:
			_wants_move = _navigate(me, objective.position, objective.radius, dt, false, prof["turn"])
	else:
		var goal := objective.position
		var radius := objective.radius
		var chasing := false
		var guarding := false
		# Poursuite de la derniere position connue si l'objectif le permet : toujours en chasse, seulement
		# a proximite de la zone en defense.
		var may_chase := not objective.no_chase and (objective.kind == BotObjective.HUNT \
			or (objective.kind == BotObjective.DEFEND and Defs.dist_xz(_last_seen, objective.position) < objective.radius + 15.0))
		var pack := _ammo_pack_nearby(me)
		if _last_seen_age < 4.0 and may_chase and ride < 0:
			goal = _last_seen
			radius = 2.0
			chasing = true
		elif pack.x < 1e8 and ride < 0 and not interacting:
			goal = pack
			radius = 0.4
		elif objective.kind == BotObjective.DEFEND and Defs.dist_xz(me.pos, objective.position) < objective.radius + 2.0:
			# Garde : petits deplacements dans la zone, regard tourne vers la menace.
			_patrol_timer -= dt
			if _patrol_timer <= 0.0:
				var a := rng.randf_range(0.0, TAU)
				var r := rng.randf_range(0.0, objective.radius)
				_patrol_point = objective.position + Vector3(cos(a) * r, 0.0, sin(a) * r)
				_patrol_timer = rng.randf_range(3.0, 6.0)
			goal = _patrol_point
			radius = 1.5
			guarding = objective.has_watch_point
		_wants_move = _navigate(me, goal, radius, dt, not guarding, float(prof["turn"]) * 0.6)
		if ride >= 0 and not _wants_move and world.usable_vehicle_near(me) == ride:
			_press(Defs.BTN_USE)
		if guarding:
			var to := objective.watch_point - me.eye_pos()
			_turn_toward(Defs.yaw_of(to) + sin(_patrol_timer * 0.8) * 0.5, 0.0, float(prof["turn"]) * 0.4, dt)
			if _wants_move:
				_move_toward(me, goal)      # recalcule avec la nouvelle orientation
		if _heard_age < 1.5 and not chasing:      # un bruit dans la nuit : on regarde de ce cote
			var to := _heard + Vector3(0, 1.2, 0) - me.eye_pos()
			_turn_toward(Defs.yaw_of(to), Defs.pitch_of(to), float(prof["turn"]) * 0.8, dt)
			if _wants_move:
				_move_toward(me, goal)
		if _wants_move and not chasing and not objective.quiet and not objective.crouch and Defs.dist_xz(me.pos, goal) > 12.0 and _fwd > 0.8:
			_buttons |= Defs.BTN_SPRINT
		# Entretien de l'arme hors combat (discretion : le pistolet a silencieux, tant qu'il a des balles)
		var silent: bool = objective.quiet and Defs.weapon(me.w_id[1])["suppressed"] and (me.w_mag[1] > 0 or me.w_res[1] > 0)
		if silent and me.slot != 1:
			_slot = 1
		elif not silent and me.slot != 0 and (me.w_mag[0] > 0 or me.w_res[0] > 0):
			_slot = 0
		if me.reload_timer <= 0.0 and me.w_res[me.slot] != 0 \
				and me.w_mag[me.slot] < int(Defs.weapon(me.active_weapon())["magazine"]) / 2:
			_press(Defs.BTN_RELOAD)

	if objective.crouch:      # accroupi comme le chef de l'escouade
		_buttons = (_buttons | Defs.BTN_CROUCH) & ~Defs.BTN_SPRINT
	if interacting:
		# On reste a genoux sur la charge jusqu'au bout (le mode compte le temps maintenu).
		_fwd = 0.0
		_right = 0.0
		_buttons = (_buttons | Defs.BTN_USE | Defs.BTN_CROUCH) & ~Defs.BTN_SPRINT
		_wants_move = false
	_handle_stuck(me, dt)


## Sac de munitions a aller chercher : a moins de 20 m, quand l'arme principale s'epuise.
func _ammo_pack_nearby(me: PlayerState) -> Vector3:
	var none := Vector3(1e9, 0, 0)
	if me.w_mag[0] + me.w_res[0] >= 2 * int(Defs.weapon(me.w_id[0])["magazine"]) or not World.missing_ammo(me):
		return none
	var best := none
	var best_dist := 20.0
	for a in world.ammo_packs:
		if not a["active"]:
			continue
		var at: Vector3 = a["pos"]
		var d := Defs.dist_xz(me.pos, at)
		if d < best_dist and absf(at.y - me.pos.y) < 2.0:
			best = at
			best_dist = d
	return best


# ---------------------------------------------------------------------------
# Perception et combat
# ---------------------------------------------------------------------------

func _perceive(me: PlayerState, prof: Dictionary, unaware: bool, attack: int) -> void:
	var eye := me.eye_pos()
	var view_dir := Defs.forward(_yaw, _pitch)
	var half_fov := deg_to_rad(float(prof["fov"]) * 0.5)
	var recently_hit := me.time_since_damage < 1.0 and me.last_attacker >= 0
	var best := -1
	var best_score := 1e9
	# Nuit : l'ennemi le plus proche que l'on entend sans le voir (tir, course, pas, echelle).
	var night := world.map.night
	var heard_dist := 1e9
	var heard := Vector3.ZERO
	for q in world.players:
		if not q.active or not q.alive or not world.are_enemies(id, q.id):
			continue
		var to := q.chest_pos() - eye
		var dist := to.length()
		var is_attacker := recently_hit and q.id == me.last_attacker
		var listen := night and dist < heard_dist and dist <= world.noise_radius(q.id)
		# Garde qui n'a pas donne l'alerte, escouade a qui l'on a dit « ne tirez pas » : il ecoute, il ne
		# cible que qui le touche, ou la cible designee.
		var designated := q.id == attack
		if ((unaware and not designated) or dist > float(prof["view"])) and not is_attacker:
			if listen:
				heard_dist = dist
				heard = q.pos
			continue
		var angle := acos(clampf(view_dir.dot(to / maxf(dist, 0.01)), -1.0, 1.0))
		# Hors du champ de vision : seulement si tout proche, deja suivi, ou s'il vient de nous toucher.
		if angle > half_fov and dist > 6.0 and q.id != _target and not is_attacker:
			if listen:
				heard_dist = dist
				heard = q.pos
			continue
		if not world.can_spot(id, q.id):
			if is_attacker:
				_last_seen = q.pos      # on l'a « entendu » : on se tourne vers lui
				_last_seen_age = 0.5
			elif listen:
				heard_dist = dist
				heard = q.pos
			continue
		var score := dist - (15.0 if q.id == _target else 0.0) - (20.0 if is_attacker else 0.0) - (40.0 if designated else 0.0)
		if score < best_score:
			best_score = score
			best = q.id
	_target_visible = best >= 0
	if best >= 0 and best != _target:
		_target = best
		_reaction_left = float(prof["reaction"]) * rng.randf_range(0.8, 1.3)
		_time_on_target = 0.0
		_aim_head = rng.randf() < float(prof["headshot"])
		_push_objective = rng.randf() < float(prof["focus"])
		_reroll_aim_error()
	if _target_visible:
		_last_seen = world.players[_target].pos
		_last_seen_age = 0.0
	elif heard_dist < 1e8:
		# Entendu : on se tourne vers le bruit ; en defense ou en chasse, on va voir.
		_heard = heard
		_heard_age = 0.0
		if _last_seen_age > 0.5:
			_last_seen = heard
			_last_seen_age = 0.5


func _reroll_aim_error() -> void:
	_aim_error = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 0.6), rng.randf_range(-1.0, 1.0)).normalized()
	_aim_error_timer = rng.randf_range(0.25, 0.5)


## Vrai si le bot est engage (il vise et tire : la navigation ne le deplace pas).
func _update_combat(me: PlayerState, prof: Dictionary, seated: bool, dt: float) -> bool:
	_last_seen_age += dt
	_heard_age += dt
	if _target < 0:
		_burst = false
		_target_distance = 999.0
		_grenade_timer = 0.0
		return false
	var t := world.players[_target]
	if not t.active or not t.alive:
		_target = -1
		_last_seen_age = 999.0
		_grenade_timer = 0.0
		return false

	if not _target_visible:
		# Cible cachee : grenade sur sa derniere position connue. Le bot s'oriente d'abord, a sa
		# vitesse de rotation, et lance quand il est en place.
		var d := me.pos.distance_to(_last_seen)
		if _grenade_timer <= 0.0 and not seated and me.grenades > 0 and _last_seen_age > 0.8 and _last_seen_age < 4.0 \
				and d > 8.0 and d < 30.0 and rng.randf() < float(prof["grenade"]) * dt * 10.0:
			_grenade_timer = 1.2
		if _grenade_timer > 0.0:
			_grenade_timer -= dt
			var to := _last_seen - me.eye_pos()
			var wanted_yaw := Defs.yaw_of(to)
			var wanted_pitch := 0.35 + d * 0.004
			_turn_toward(wanted_yaw, wanted_pitch, float(prof["turn"]) * 1.5, dt)
			if absf(wrapf(wanted_yaw - _yaw, -PI, PI)) < deg_to_rad(5.0) and absf(wanted_pitch - _pitch) < deg_to_rad(5.0):
				_buttons |= Defs.BTN_GRENADE
				_grenade_timer = 0.0
		if _last_seen_age > 1.5 and _grenade_timer <= 0.0:
			_target = -1
		return false
	_grenade_timer = 0.0
	_time_on_target += dt
	_reaction_left -= dt

	var weapon := world.equipped_weapon(me)
	var def := Defs.weapon(weapon)
	var aim_point := t.head_center() if _aim_head else t.chest_pos()
	var dist := me.eye_pos().distance_to(aim_point)
	_target_distance = dist
	# Coureur (porteur de drapeau, assaut sur la base) : il ignore les cibles lointaines et ne riposte qu'a
	# courte portee ou quand il est pris pour cible.
	var under_fire := me.time_since_damage < 1.5 and me.last_attacker == _target
	if _urgent and dist > 25.0 and not under_fire and not seated:
		return false

	# Anticipation : temps de vol pour la roquette, petit retard de reaction sinon.
	var rocket := int(def["fire_mode"]) == Defs.FIRE_ROCKET
	var travel: float = dist / float(def["projectile_speed"]) if rocket else 0.08
	aim_point += t.vel * (travel * float(prof["lead"]))
	if rocket:
		aim_point = t.pos + Vector3(0, 0.3, 0) + t.vel * (travel * float(prof["lead"]))      # viser les pieds

	# Erreur de visee proportionnelle a la distance, qui se resorbe avec le temps passe sur la cible.
	_aim_error_timer -= dt
	if _aim_error_timer <= 0.0:
		_reroll_aim_error()
	var settle := maxf(0.15, 1.0 - _time_on_target / float(prof["settle"]))
	aim_point += _aim_error * (tan(deg_to_rad(prof["aim_error"])) * dist * settle)

	var to := aim_point - me.eye_pos()
	_turn_toward(Defs.yaw_of(to), Defs.pitch_of(to), prof["turn"], dt)

	# Gestion des armes
	if not me.in_vehicle():
		if me.slot == 0 and me.w_mag[0] == 0 and me.w_res[0] == 0:
			_slot = 1
		elif me.slot == 0 and me.w_id[0] == Defs.W_ROCKET and dist < 10.0:
			_slot = 1      # pas de roquette a bout portant
		elif me.slot == 0 and me.w_mag[0] == 0 and me.reload_timer > 1.0 and dist < 25.0 and float(prof["strafe"]) >= 0.5:
			_slot = 1      # plus rapide de degainer que de recharger

	if _reaction_left > 0.0:
		return true
	if not me.in_vehicle() and dist < 2.0 and me.melee_cooldown <= 0.0:
		_press(Defs.BTN_MELEE)
		return true
	if _knife_only and not seated:
		return true      # au contact seulement : il avance, l'arme se tait

	if (dist > 15.0 and not _advancing) or weapon == Defs.W_SNIPER:
		_buttons |= Defs.BTN_AIM
	var effective_range := 90.0
	if weapon == Defs.W_SHOTGUN:
		effective_range = 25.0
	elif Defs.is_pistol(weapon):
		effective_range = 45.0
	elif weapon == Defs.W_SNIPER:
		effective_range = prof["view"]

	var angle_err := rad_to_deg(acos(clampf(Defs.forward(_yaw, _pitch).dot(to.normalized()), -1.0, 1.0)))
	var tolerance: float = float(prof["tolerance"]) + (4.0 if dist < 10.0 else 0.0)
	# En visee, le bot attend d'avoir fini sa mise en joue.
	var aimed := (_buttons & Defs.BTN_AIM) == 0 or me.aim_progress >= 1.0
	if angle_err < tolerance and dist < effective_range and aimed:
		var discipline: float = prof["burst"]
		if def["automatic"]:
			_burst_timer -= dt
			if _burst_timer <= 0.0:
				_burst = not _burst
				_burst_timer = (lerpf(2.0, 0.35, discipline) if _burst else lerpf(0.05, 0.3, discipline)) * rng.randf_range(0.7, 1.3)
			if _burst:
				_buttons |= Defs.BTN_FIRE
		else:
			# Tir au coup par coup : une pression breve, relachee au pas suivant.
			_tap_timer -= dt
			if _tap_timer <= 0.0 and me.fire_cooldown <= 0.0 and not me.has(Defs.BTN_FIRE):
				_buttons |= Defs.BTN_FIRE
				_tap_timer = lerpf(0.35, 0.05, discipline)

	# Deplacements de combat
	if not me.in_vehicle():
		_strafe_timer -= dt
		if _strafe_timer <= 0.0:
			_strafe_dir = 1.0 if rng.randf() < 0.5 else -1.0
			_strafe_timer = rng.randf_range(0.4, 1.2)
		_right = _strafe_dir * float(prof["strafe"])
		if weapon == Defs.W_SHOTGUN and dist > 8.0:
			_fwd = 1.0
		elif weapon == Defs.W_SNIPER and dist < 20.0:
			_fwd = -0.6
		if dist > 35.0 and float(prof["strafe"]) >= 0.5 and weapon != Defs.W_SHOTGUN and not _advancing:
			_buttons |= Defs.BTN_CROUCH
	return true


# ---------------------------------------------------------------------------
# Deplacements
# ---------------------------------------------------------------------------

func _navigate(me: PlayerState, goal: Vector3, radius: float, dt: float, face_movement: bool, turn_speed: float) -> bool:
	# Atteint : a portee et au meme niveau (pas a l'etage du dessous).
	if Defs.dist_xz(me.pos, goal) <= radius and absf(me.pos.y - goal.y) < 2.0:
		_path = PackedVector3Array()
		return false
	# Sur une echelle, on garde son chemin : recalcule a mi-hauteur, il repartirait du pied (le point du
	# maillage le plus proche) et le bot redescendrait ; sur une grande echelle il n'arriverait jamais.
	if not me.on_ladder or _path.is_empty():
		_repath -= dt
	if _repath <= 0.0 or Defs.dist_xz(goal, _path_goal) > 4.0:
		_path = world.find_path(me.pos, goal, false)
		_path_index = 0
		_path_goal = goal
		_repath = rng.randf_range(1.5, 2.5)

	# Un point est atteint a sa portee et a son niveau : un bot qui grimpe ne passe au suivant
	# qu'une fois en haut.
	var waypoint := goal
	while _path_index < _path.size():
		var wp := _path[_path_index]
		if Defs.dist_xz(me.pos, wp) < 0.45 and absf(me.pos.y - wp.y) < 0.7:
			_path_index += 1
			continue
		# En cours de montee ou de descente, le bout d'echelle qu'on a quitte est derriere soi.
		if me.on_ladder and _path_index + 1 < _path.size() and Defs.dist_xz(me.pos, wp) < 1.5:
			var next := _path[_path_index + 1]
			if absf(next.y - wp.y) > 1.0 and (wp.y - me.pos.y) * (next.y - wp.y) < 0.0:
				_path_index += 1
				continue
		waypoint = wp
		break
	# Raccourci : objectif proche, au meme niveau et directement accessible.
	if Defs.dist_xz(me.pos, goal) < 15.0 and absf(me.pos.y - goal.y) < 1.0 \
			and world.line_of_sight(me.pos + Vector3(0, 0.5, 0), goal + Vector3(0, 0.5, 0)):
		waypoint = goal
	if face_movement:
		_turn_toward(Defs.yaw_of(waypoint - me.pos), 0.0, turn_speed, dt)
	_move_toward(me, waypoint)
	return true


func _move_toward(me: PlayerState, target: Vector3) -> void:
	var dir := Vector3(target.x - me.pos.x, 0.0, target.z - me.pos.z).normalized()
	_fwd = dir.dot(Defs.flat_forward(_yaw))
	_right = dir.dot(Defs.flat_right(_yaw))


func _turn_toward(yaw: float, pitch: float, speed_deg: float, dt: float) -> void:
	var max_step := deg_to_rad(speed_deg) * dt
	_yaw = Defs.approach_angle(_yaw, yaw, max_step)
	_pitch = clampf(_pitch + clampf(pitch - _pitch, -max_step, max_step), -Defs.MAX_PITCH, Defs.MAX_PITCH)


func _handle_stuck(me: PlayerState, dt: float) -> void:
	if _unstuck_timer > 0.0:
		_unstuck_timer -= dt
		_right = _unstuck_dir
		_fwd = 0.3
	_stuck_timer += dt
	if _stuck_timer < 1.0:
		return
	if _wants_move and me.pos.distance_to(_last_pos) < 0.6:      # grimper a une echelle, c'est avancer
		if not me.on_ladder:      # sauter lacherait l'echelle
			_buttons |= Defs.BTN_JUMP
		_path = PackedVector3Array()
		_repath = 0.0
		_unstuck_timer = 0.6
		_unstuck_dir = 1.0 if rng.randf() < 0.5 else -1.0
	_last_pos = me.pos
	_stuck_timer = 0.0


# ---------------------------------------------------------------------------
# Vehicules
# ---------------------------------------------------------------------------

## Un humain allie occupe une place du vehicule.
func _allied_human_aboard(v: VehicleState) -> bool:
	for o in v.occupants:
		if o >= 0 and o != id and not world.players[o].is_bot and not world.are_enemies(id, o):
			return true
	return false


## Vehicule que ce bot doit rejoindre : celui ou se trouve l'unique humain de son equipe, s'il y
## reste une place et que le bot est parmi les plus proches pour l'occuper. Un vehicule lance ou en
## vol ne se rattrape pas.
func _ride_to_board(me: PlayerState) -> int:
	if not Defs.is_team_mode(world.settings["mode"]) or world.count_players(me.team, false, true) != 1:
		return -1
	for i in Defs.MAX_VEHICLES:
		var v := world.vehicles[i]
		if not v.active or v.def().get("cable_car", false) or not _allied_human_aboard(v):      # les bots ignorent le telepherique
			continue
		var free_seats := 0
		for s in v.def()["seats"].size():
			if v.occupants[s] < 0:
				free_seats += 1
		if free_seats == 0:
			continue
		var dist := Defs.dist_xz(me.pos, v.pos)
		if v.vel.length() > 4.0 and dist > 15.0:
			continue
		if v.pos.y - world.ground_height(v.pos.x, v.pos.z) > 2.5:
			continue
		# Les places vont aux bots les plus proches : les autres restent a leur objectif.
		var closer := 0
		for q in world.players:
			if not q.active or not q.is_bot or not q.alive or q.id == id or q.team != me.team or q.in_vehicle():
				continue
			var d := Defs.dist_xz(q.pos, v.pos)
			if d < dist or (d == dist and q.id < id):
				closer += 1
		return i if closer < free_seats else -1
	return -1


## A bord avec un humain allie : un bot prend le volant s'il est libre, le tireur tire, le passager
## tire de sa place s'il le peut. Sans humain a bord, le bot descend des que le vehicule est assez
## bas pour cela (un bot pilote d'helicoptere le pose d'abord).
func _update_in_vehicle(me: PlayerState, prof: Dictionary, objective: BotObjective, dt: float) -> void:
	var v := world.vehicles[me.vehicle]
	var seat: Dictionary = v.def()["seats"][me.seat]
	if _seat_time <= 0.0:
		_path = PackedVector3Array()
		_road_path = PackedInt32Array()
		_repath = 0.0
		_drive_stuck = 0.0
		_reverse_timer = 0.0
	_seat_time += dt
	var human_aboard := _allied_human_aboard(v)
	var tasked := objective.vehicle == me.vehicle
	var height := v.pos.y - world.ground_height(v.pos.x, v.pos.z)
	if not human_aboard and not tasked and height <= Defs.SAFE_FALL_HEIGHT - 1.0:
		_press(Defs.BTN_USE)
		return
	if me.seat == 0 and not v.def().get("cable_car", false):
		_drive_vehicle(me, v, human_aboard, tasked, objective, dt)
		return
	if (human_aboard or tasked) and v.occupants[0] < 0 and _takes_wheel(v):
		_press(Defs.BTN_SWITCH_SEAT)      # change de place jusqu'au volant
		return
	if int(seat["role"]) == Defs.SEAT_GUNNER or seat["own_weapon"]:
		_update_combat(me, prof, true, dt)
	_fwd = 0.0
	_right = 0.0


## Le volant est libre : un seul bot a bord le prend, un passager de preference au tireur.
func _takes_wheel(v: VehicleState) -> bool:
	var seats: Array = v.def()["seats"]
	var chosen := -1
	var chosen_is_gunner := true
	for s in range(1, seats.size()):
		var o := v.occupants[s]
		if o < 0 or not world.players[o].is_bot or world.are_enemies(id, o):
			continue
		var gunner := int(seats[s]["role"]) == Defs.SEAT_GUNNER
		if chosen < 0 or (chosen_is_gunner and not gunner):
			chosen = o
			chosen_is_gunner = gunner
	return chosen == id


## Conduite pour l'humain embarque : cap sur l'objectif, arret a proximite pour que le tireur
## travaille. Au depart, le conducteur attend quelques secondes les bots qui accourent.
func _drive_vehicle(me: PlayerState, v: VehicleState, human_aboard: bool, tasked: bool, objective: BotObjective, dt: float) -> void:
	var waiting := false
	if (human_aboard or tasked) and _seat_time < 6.0 and v.free_seat() >= 0:
		for q in world.players:
			if q.active and q.is_bot and q.alive and not q.in_vehicle() and q.team == me.team and Defs.dist_xz(q.pos, v.pos) < 25.0:
				waiting = true
	var crew := human_aboard or tasked
	if v.type == Defs.V_HELICOPTER:
		_fly_helicopter(v, objective.position, not crew or waiting, not crew, objective.land, dt)
		return
	var arrived := Defs.dist_xz(v.pos, objective.position) < objective.radius + 8.0
	_drive_jeep(v, objective.position, not crew or waiting or arrived or objective.hold, objective.max_speed, dt)


## Grande carte (reseau routier) : loin de l'objectif, la jeep suit les routes. Itineraire du point de route
## le plus proche de la jeep a celui le plus proche de l'objectif ; on vise le point suivant, et l'on saute
## ceux qu'on a deja depasses. Renvoie null quand la route ne sert pas (trop pres, au bout).
func _road_waypoint(v: VehicleState, goal: Vector3) -> Variant:
	var map := world.map
	if map.road_nodes.is_empty() or Defs.dist_xz(v.pos, goal) < 140.0:
		return null
	if _road_path.is_empty() or Defs.dist_xz(goal, _road_goal) > 30.0 or _road_timer <= 0.0:
		_road_path = map.road_path(map.nearest_road_node(v.pos), map.nearest_road_node(goal))
		_road_index = 0
		_road_goal = goal
		_road_timer = 6.0
		# Deja entre le premier et le deuxieme point : on file vers le deuxieme.
		if _road_path.size() > 1 and Defs.dist_xz(v.pos, map.road_nodes[_road_path[1]]) \
				< Defs.dist_xz(map.road_nodes[_road_path[0]], map.road_nodes[_road_path[1]]):
			_road_index = 1
	while _road_index < _road_path.size() and Defs.dist_xz(v.pos, map.road_nodes[_road_path[_road_index]]) < 9.0:
		_road_index += 1
	if _road_index >= _road_path.size():
		return null      # au bout de la route : le maillage de navigation prend le relais
	if Defs.dist_xz(map.road_nodes[_road_path[_road_path.size() - 1]], goal) >= Defs.dist_xz(v.pos, goal):
		return null
	# On vise plus loin tant que le point suivant est proche (virages pris en souplesse).
	var at := _road_index
	while at + 1 < _road_path.size() and at < _road_index + 3 and Defs.dist_xz(v.pos, map.road_nodes[_road_path[at]]) < 25.0:
		at += 1
	return map.road_nodes[_road_path[at]]


func _brake(speed: float) -> void:
	_fwd = -1.0 if speed > 0.5 else (1.0 if speed < -0.5 else 0.0)


func _drive_jeep(v: VehicleState, final_goal: Vector3, hold: bool, max_speed: float, dt: float) -> void:
	var goal := final_goal
	_road_timer -= dt
	var road: Variant = null if hold else _road_waypoint(v, final_goal)
	if road != null:
		goal = road
	var speed := v.vel.dot(Defs.flat_forward(v.yaw))
	_turn_toward(v.yaw, 0.0, 360.0, dt)      # le regard suit la route
	if hold:
		_brake(speed)
		_drive_stuck = 0.0
		_reverse_timer = 0.0
		return
	if _reverse_timer > 0.0:
		# Degagement : marche arriere en braquant a l'oppose pour se remettre face a la route.
		_reverse_timer -= dt
		_fwd = -1.0
		_right = -_reverse_steer
		return
	# Itineraire praticable en jeep (maillage de navigation des vehicules). Au bout du praticable
	# (cible dans un batiment...), la jeep s'arrete au plus pres.
	_repath -= dt
	if _repath <= 0.0 or Defs.dist_xz(goal, _path_goal) > 6.0:
		_path = world.find_path(v.pos, goal, true)
		_path_index = 0
		_path_goal = goal
		_repath = rng.randf_range(2.0, 3.0)
	while _path_index < _path.size() and Defs.dist_xz(v.pos, _path[_path_index]) < 5.0:
		_path_index += 1
	if _path_index >= _path.size():
		_brake(speed)
		return
	var target := _path[_path_index]

	# Evitement : un autre vehicule devant, sur la trajectoire : on le contourne par le cote ou il
	# deborde le moins.
	var fwd := Defs.flat_forward(v.yaw)
	var side := Defs.flat_right(v.yaw)
	for o in world.vehicles:
		if not o.active or o == v:
			continue
		var rel := o.pos - v.pos
		var ahead := rel.dot(fwd)
		var lateral := rel.dot(side)
		if ahead > 0.0 and ahead < 16.0 and absf(lateral) < 3.5 and absf(rel.y) < 3.0:
			target = o.pos - side * (5.0 if lateral >= 0.0 else -5.0) + fwd * 4.0
			break
	var angle := -wrapf(Defs.yaw_of(target - v.pos) - v.yaw, -PI, PI)      # > 0 : a droite
	_right = clampf(angle * 2.0, -1.0, 1.0)
	var wanted := 7.0 if absf(angle) > 1.2 else (11.0 if absf(angle) > 0.5 else 22.0)
	wanted = minf(wanted, 6.0 + Defs.dist_xz(v.pos, final_goal) * 0.6)
	if max_speed > 0.0:
		wanted = minf(wanted, max_speed)
	_fwd = 1.0 if speed < wanted else (-0.5 if speed > wanted + 3.0 else 0.0)

	# Bloque contre un obstacle : on recule.
	if _fwd > 0.5 and absf(speed) < 1.0:
		_drive_stuck += dt
	else:
		_drive_stuck = 0.0
	if _drive_stuck > 1.0:
		_drive_stuck = 0.0
		_reverse_timer = 1.5
		_reverse_steer = 1.0 if angle >= 0.0 else -1.0
		_repath = 0.0


func _fly_helicopter(v: VehicleState, goal: Vector3, hold: bool, land: bool, land_at_goal: bool, dt: float) -> void:
	if land:
		_buttons |= Defs.BTN_CROUCH      # plus personne a transporter : on se pose
		return
	var ground_y := world.ground_height(v.pos.x, v.pos.z)
	var to := goal - v.pos
	to.y = 0.0
	var dist := to.length()
	var dir := to / dist if dist > 0.1 else Defs.flat_forward(v.yaw)
	if land_at_goal and not hold and dist < 25.0:
		# Insertion : au-dessus de la zone de poser, on freine et l'on descend se poser ; on y reste tant que
		# l'equipage n'est pas descendu.
		var flat_speed := Vector2(v.vel.x, v.vel.z).length()
		_turn_toward(Defs.yaw_of(to), 0.0, 90.0, dt)
		_fwd = -0.6 if flat_speed > 3.0 else (0.25 if dist > 6.0 else 0.0)
		if dist < 12.0 or v.pos.y - ground_y < 2.0:
			_buttons |= Defs.BTN_CROUCH
		return
	# Altitude de croisiere au-dessus du relief et des toits, sous l'appareil et devant lui.
	var floor := ground_y
	for ahead: float in [0.0, 12.0, 24.0, 36.0]:
		var p := v.pos + dir * ahead
		floor = maxf(floor, world.floor_below(p.x, p.z, 200.0))
	var cruise := floor + 15.0
	if not hold or v.pos.y - ground_y > 1.0:      # au sol, il attend son equipage sans decoller
		if v.pos.y < cruise - 1.0:
			_buttons |= Defs.BTN_JUMP
		elif v.pos.y > cruise + 3.0:
			_buttons |= Defs.BTN_CROUCH
	if hold or v.pos.y - floor < 8.0:
		return
	if dist > ORBIT_RADIUS + 15.0:
		# Transit : cap droit sur l'objectif.
		_turn_toward(Defs.yaw_of(to), 0.0, 120.0, dt)
		if absf(wrapf(Defs.yaw_of(to) - v.yaw, -PI, PI)) < 0.6:
			_fwd = clampf(dist / 40.0, 0.3, 1.0)
		return
	# Sur place : on tourne autour de l'objectif, flanc droit (porte du tireur) vers lui. Un
	# helicoptere immobile au-dessus de l'ennemi serait une cible facile.
	var orbit_yaw := Defs.yaw_of(to) + PI * 0.5
	_turn_toward(orbit_yaw, 0.0, 120.0, dt)
	if absf(wrapf(orbit_yaw - v.yaw, -PI, PI)) < 0.8:
		_fwd = 0.45
	_right = clampf((dist - ORBIT_RADIUS) / 10.0, -1.0, 1.0)
