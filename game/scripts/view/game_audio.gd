class_name GameAudio
extends Node
## Sons d'une partie, deduits de l'etat du World (comme WorldView) : tirs et impacts, pas, sauts,
## rechargements, changements d'arme, grenades, vehicules, explosions et retours du joueur local
## (coup au but, blessure, elimination). Fonctionne a l'identique sur l'hote et les clients.
## Repris de GameAudio de BattleOfDuty (src/audio/GameAudio.cpp) : toutes les regles sont ici, le
## mixage (volumes des fichiers, distance, versions lointaines) est dans core/sound.gd.

const SHOT_SOUNDS := {Defs.W_HMG: "shot_heavy", Defs.W_SNIPER: "shot_sniper", Defs.W_ROCKET: "rocket_launch",
	Defs.W_SHOTGUN: "shot_shotgun", Defs.W_SAP9: "shot_pistol", Defs.W_JEEP_GUN: "shot_mounted", Defs.W_HELI_GUN: "shot_minigun",
	Defs.W_SAP9SD: "shot_suppressed"}      # toute autre arme : "shot_rifle"
const NOTIFY_EVENTS := [Defs.EV_FLAG_TAKEN, Defs.EV_FLAG_CAPTURED, Defs.EV_FLAG_RETURNED, Defs.EV_CHECKPOINT_CAPTURED,
	Defs.EV_WAVE_STARTED, Defs.EV_WAVE_CLEARED, Defs.EV_MATCH_ENDED, Defs.EV_OBJECTIVE_ACTIVATED, Defs.EV_OBJECTIVE_COMPLETED,
	Defs.EV_INTEL_TAKEN, Defs.EV_CONVOY_LOST, Defs.EV_REINFORCEMENTS]


## Etat d'un joueur a l'image precedente.
class Track:
	var serial := 0
	var alive := false
	var on_ground := true
	var reloading := false
	var shots := 0
	var hits := 0
	var damage := 0
	var grenades := 0
	var slot := 0
	var vehicle := -1
	var stride := 0.0          # distance parcourue depuis le dernier pas
	var fall_speed := 0.0      # vitesse de chute maximale depuis le decollage


var world: World
var game: Match
var _tracks: Array[Track] = []
var _engines: Array[int] = []              # voix en boucle de chaque vehicule
var _engine_sounds: Array[String] = []
var _grenade_vel_y: Array[float] = []
var _last_night_vision := false            # lunettes du joueur local a l'image precedente
var _melee_seen := -1                      # compteur de coups de couteau du joueur local
var _melee_serial := -1
var _initialized := false
var _rng := RandomNumberGenerator.new()


func setup(p_world: World, p_game: Match) -> void:
	world = p_world
	game = p_game


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS      # en pause, les moteurs doivent se taire
	for i in Defs.MAX_PLAYERS:
		_tracks.append(Track.new())
	for i in Defs.MAX_VEHICLES:
		_engines.append(0)
		_engine_sounds.append("")
	for i in Defs.MAX_PROJECTILES:
		_grenade_vel_y.append(0.0)
	world.event_pushed.connect(_on_event)


func _exit_tree() -> void:
	for i in _engines.size():
		Sound.stop(_engines[i])
		_engines[i] = 0


# ---------------------------------------------------------------------------
# Etat sonde a chaque image
# ---------------------------------------------------------------------------

func _process(dt: float) -> void:
	var paused := get_tree().paused      # partie solo en pause : rien de neuf, boucles coupees
	var ear := Sound.listener_transform().origin
	var local_id := game.local_id
	for p in world.players:
		var t := _tracks[p.id]
		var fresh := not _initialized or not p.active or t.serial != p.serial
		var own := p.id == local_id
		if not fresh and p.alive and not paused:
			if p.shot_counter != t.shots:
				_play_shot(p, own)
				_play_bullets(p, ear)
			if not t.reloading and p.reload_timer > 0.0:
				_play(p, "reload", own, 0.8 if own else 1.0)
			if t.alive and p.slot != t.slot and not p.in_vehicle():
				_play(p, "weapon_switch", own, 0.8 if own else 1.0)
			if t.alive and p.grenades < t.grenades:
				_play(p, "grenade_throw", own, 1.0)
			if t.alive and p.vehicle != t.vehicle:
				_play(p, "vehicle_door", own, 1.0, _rng.randf_range(0.95, 1.05))

			if not p.in_vehicle():
				if p.on_ladder:
					# Un barreau tous les 30 cm, plus discret qu'un pas.
					t.stride += absf(p.vel.y) * dt
					if t.stride >= 0.6:
						t.stride = 0.0
						_play(p, _step(), own, 0.3 if own else 0.55, _rng.randf_range(1.1, 1.25))
					t.fall_speed = 0.0
				elif p.on_ground:
					if not t.on_ground and t.fall_speed > 4.5:
						_play(p, "land", own, clampf(t.fall_speed / 12.0, 0.4, 1.0) * (0.7 if own else 1.0))
					if not t.on_ground and own and Defs.fall_damage(t.fall_speed) > 0.0:      # chute qui fait mal
						Sound.play("hurt", null, 1.0, _rng.randf_range(0.94, 1.04))
					# Un pas a chaque foulee ; plus discret accroupi, plus appuye au sprint.
					var speed := Vector2(p.vel.x, p.vel.z).length()
					var stride_length := 2.4 if p.sprinting else (1.25 if p.crouching else 1.75)
					if speed > 0.8:
						t.stride += speed * dt
						if t.stride >= stride_length:
							t.stride = 0.0
							var volume := 1.0 if p.sprinting else (0.35 if p.crouching else 0.7)
							_play(p, _step(), own, volume * (0.55 if own else 1.0), _rng.randf_range(0.92, 1.08))
					else:
						t.stride = stride_length * 0.6      # le premier pas vient vite
					t.fall_speed = 0.0
				else:
					if t.on_ground and p.vel.y > 2.0:
						_play(p, "jump", own, 0.6 if own else 1.0)
					t.fall_speed = maxf(t.fall_speed, -p.vel.y)
			if own:
				if p.hit_counter != t.hits:
					Sound.play("hitmarker", null, 1.0, _rng.randf_range(0.98, 1.03))
				if p.damage_counter != t.damage:
					# Le coup s'entend du cote d'ou il vient.
					Sound.play("hurt", ear + Defs.flat_forward(p.damage_dir) * 2.5, 1.0, _rng.randf_range(0.94, 1.04))
		if not p.active:
			t.serial = 0
			t.alive = false
			t.on_ground = true
			t.reloading = false
			t.stride = 0.0
			t.fall_speed = 0.0
			continue
		t.serial = p.serial
		t.alive = p.alive
		t.on_ground = p.on_ground or p.in_vehicle() or p.on_ladder
		t.reloading = p.reload_timer > 0.0
		t.shots = p.shot_counter
		t.hits = p.hit_counter
		t.damage = p.damage_counter
		t.grenades = p.grenades
		t.slot = p.slot
		t.vehicle = p.vehicle

	# Rebonds des grenades : la vitesse verticale change de signe.
	for k in mini(world.projectiles.size(), _grenade_vel_y.size()):
		var pr := world.projectiles[k]
		if not pr["active"] or int(pr["type"]) != 1:
			_grenade_vel_y[k] = 0.0
			continue
		var vel_y: float = (pr["vel"] as Vector3).y
		if _initialized and _grenade_vel_y[k] < -1.5 and vel_y > 0.3 and not paused:
			Sound.play("grenade_bounce", pr["pos"], clampf(-_grenade_vel_y[k] / 8.0, 0.3, 1.0), _rng.randf_range(0.9, 1.1))
		_grenade_vel_y[k] = vel_y

	# Moteurs en boucle : regime selon la vitesse de la jeep ou de la motoneige, ou du rotor.
	for i in Defs.MAX_VEHICLES:
		var v := world.vehicles[i]
		var volume := 0.0
		var pitch := 1.0
		var sound := "rotor" if v.type == Defs.V_HELICOPTER else "engine_jeep"
		if v.active and not paused:
			if v.type == Defs.V_HELICOPTER:
				volume = v.rotor
				pitch = 0.55 + 0.45 * v.rotor
			elif v.occupants[0] >= 0 and v.type != Defs.V_CABLE_CAR:      # la cabine n'a pas de moteur
				var engine_load := clampf(v.vel.length() / 24.0, 0.0, 1.0)
				volume = 0.45 + 0.55 * engine_load
				pitch = 0.75 + 0.85 * engine_load
				if v.type == Defs.V_SNOWMOBILE:      # deux-temps plus petit : plus aigu, un peu moins fort
					volume *= 0.85
					pitch *= 1.45
		var pos := v.view_pos + Vector3(0.0, 1.0, 0.0)
		if _engines[i] != 0 and (volume <= 0.01 or _engine_sounds[i] != sound):
			Sound.stop(_engines[i])
			_engines[i] = 0
		if volume > 0.01:
			if _engines[i] == 0:
				_engines[i] = Sound.play_loop(sound, pos, volume, pitch)
				_engine_sounds[i] = sound
			else:
				Sound.set_voice(_engines[i], pos, volume, pitch)
	_initialized = true
	_local_player()


## Sons que seul le joueur local entend : ses lunettes de vision nocturne et son coup de couteau.
func _local_player() -> void:
	var me := game.me()
	if me == null or not me.active:
		_melee_serial = -1
		return
	# Lunettes baissees (aigu) ou relevees (plus grave).
	if me.night_vision != _last_night_vision and me.alive:
		Sound.play("nvg_on", null, 1.0, 1.0 if me.night_vision else 0.75)
	_last_night_vision = me.night_vision
	# Le couteau : BattleOfDuty lit la touche (le coup n'y est pas replique) ; ici le compteur de
	# coups du joueur local, qui avance dans les memes conditions (a pied, delai du couteau ecoule).
	if _melee_serial == me.serial and me.melee_counter != _melee_seen and me.alive and not me.in_vehicle() \
			and not get_tree().paused:
		Sound.play("knife", null, 1.0, _rng.randf_range(0.93, 1.07))
	_melee_serial = me.serial
	_melee_seen = me.melee_counter


func _step() -> String:
	return "step_%d" % _rng.randi_range(1, 4)


## Ses propres sons ne sont pas places dans le monde (ils viennent de la camera).
func _play(p: PlayerState, sound: String, own: bool, volume: float, pitch := 1.0) -> void:
	if own:
		Sound.play(sound, null, volume, pitch)
	else:
		Sound.play(sound, p.view_pos + Vector3(0.0, 1.0, 0.0), volume, pitch)


func _eye(p: PlayerState) -> Vector3:
	return p.view_pos + Vector3(0.0, p.height() - Defs.EYE_BELOW_TOP, 0.0)


func _play_shot(p: PlayerState, own: bool) -> void:
	var sound: String = SHOT_SOUNDS.get(world.equipped_weapon(p), "shot_rifle")
	var pitch := _rng.randf_range(0.95, 1.05)
	if own:
		Sound.play(sound, null, 0.9, pitch)
		return
	Sound.play(sound, _eye(p) + Defs.forward(p.yaw, p.pitch) * 0.8, 1.0, pitch, p.id + 1)


## Impacts d'un tir (terre, beton, metal, chair) et balle qui frole l'oreille.
func _play_bullets(p: PlayerState, ear: Vector3) -> void:
	var def := Defs.weapon(world.equipped_weapon(p))
	if int(def["fire_mode"]) != Defs.FIRE_HITSCAN:
		return
	# Les points d'impact ne sont pas repliques : on refait le tir le long de la visee, comme
	# l'hote (sans sa dispersion) ; quelques plombs seulement pour le fusil a pompe.
	var origin := _eye(p)
	var aim := Defs.forward(p.yaw, p.pitch)
	var rays := mini(maxi(1, int(def["pellets"])), 3)
	for k in rays:
		var dir := _in_cone(aim, deg_to_rad(float(def["spread_hip"]) * 0.5)) if rays > 1 else aim
		var tr := world.trace(origin, dir, def["range"], p.id, p.vehicle)
		var distance: float = tr["distance"]
		var victim := int(tr["player"])
		if victim >= 0 and victim == game.local_id:
			continue      # le joueur local est touche : la blessure s'entend deja
		# Balle qui frole l'oreille (tir d'un autre, de suffisamment loin pour ne pas etre couvert).
		if k == 0 and p.id != game.local_id:
			var along := clampf((ear - origin).dot(dir), 0.0, distance)
			var closest := origin + dir * along
			var miss := ear.distance_to(closest)
			if miss < 3.5 and along > 6.0 and along < distance - 0.05:
				Sound.play("bullet_whiz", closest, 1.0 - miss / 5.0, _rng.randf_range(0.9, 1.15))
		if not tr["hit"]:
			continue
		var point: Vector3 = tr["point"]
		var sound := "impact_concrete"
		if victim >= 0:
			sound = "impact_flesh"
		elif int(tr["vehicle"]) >= 0:
			sound = "impact_metal"
		elif (tr["normal"] as Vector3).y > 0.5 and point.y < world.ground_height(point.x, point.z) + 0.05:
			sound = "impact_dirt"      # le sol ; les toits, planchers et murs sont en dur
		var volume := 0.65 if rays > 1 else 1.0
		Sound.play(sound, point, volume, _rng.randf_range(0.88, 1.12))
		if (sound == "impact_concrete" or sound == "impact_metal") and _rng.randf() < 0.15:
			Sound.play("ricochet", point, volume, _rng.randf_range(0.85, 1.2))


## Direction tiree au hasard dans un cone de demi-angle `half_angle` autour de `dir`.
func _in_cone(dir: Vector3, half_angle: float) -> Vector3:
	var side := dir.cross(Vector3.UP)
	side = side.normalized() if side.length_squared() > 0.0001 else Vector3.RIGHT
	var up := side.cross(dir)
	var angle := half_angle * sqrt(_rng.randf())
	var turn := _rng.randf() * TAU
	return (dir * cos(angle) + (side * cos(turn) + up * sin(turn)) * sin(angle)).normalized()


# ---------------------------------------------------------------------------
# Evenements
# ---------------------------------------------------------------------------

func _on_event(e: Dictionary) -> void:
	var type := int(e["type"])
	var actor := int(e.get("a", -1))
	var local := game.local_id >= 0 and actor == game.local_id
	var pos: Vector3 = e.get("pos", Vector3.ZERO)
	if Sound.trace_origin >= 0.0:      # mise au point (--soundlog)
		print("Evenement %7.2f  type %d  a %d%s" % [Time.get_ticks_msec() / 1000.0 - Sound.trace_origin, type, actor, "  (joueur local)" if local else ""])
	match type:
		Defs.EV_EXPLOSION:
			Sound.play("explosion", pos, 1.0, _rng.randf_range(0.9, 1.05))
		Defs.EV_SQUAD_ORDER, Defs.EV_SQUAD_TARGET_DOWN:
			Sound.play("radio")
		Defs.EV_RESUPPLY:
			Sound.play("reload", null if local else pos, 0.8, 1.15)
		Defs.EV_VEHICLE_DESTROYED:
			Sound.play("explosion_big", pos, 1.0, _rng.randf_range(0.92, 1.02))
		Defs.EV_KILL:
			if local and int(e.get("b", -1)) != actor:      # le joueur local en elimine un autre (pas lui-meme)
				Sound.play("kill")
		Defs.EV_ALARM:
			Sound.play("siren")
		Defs.EV_CHARGE_PLANTED:
			Sound.play("reload", null if local else pos, 0.9, 0.7)
		_:
			if type in NOTIFY_EVENTS:
				Sound.play("notify")
