class_name SoldierView
extends Node3D
## Un soldat a l'ecran : modele anime (soldier/soldier.glb : les corps refaits par tools/soldier_pack.py
## sur le squelette et les clips de BattleOfDuty), tenue et gilet de sa classe, brassards a la
## couleur de son equipe, arme en main. Ne fait que lire l'etat du joueur.
## Choix des animations, posture assise, tassement accroupi et horloges des gestes : ceux de
## BattleOfDuty (render/WorldRenderer.cpp : chooseClip, update, seatLook, drawSoldierModel).

const MODELS := "res://assets/models/bod/"
## Le soldat refait : un seul fichier pour les trois gilets, et a cote une image de couleur par
## gilet et par tenue (soldier_<gilet>.png, soldier_<gilet>_<tenue>.png).
const SOLDIER := "res://assets/models/soldier/"
const CORPSE_TIME := 4.0
const BLEND := 0.15
const ONE_SHOT := ["Death", "Death_Back", "Death_Forward", "Death_Side", "Equip", "Unequip", "Fire", "Reload", "Jump_Start",
	"Jump_Land", "HitReact", "Crouch_Fire", "Jump"]
const DEATHS := ["Death", "Death_Back", "Death_Forward", "Death_Side"]
const CROUCH_CLIPS := ["Crouch_Idle", "Crouch_Fire", "Crouch_Walk", "Crouch_Walk_Backward", "Crouch_Strafe_Left", "Crouch_Strafe_Right"]
const STILL_CLIPS := ["Aim_Idle", "Idle", "Fire"]
const FLASH_TIME := 0.06          # duree de l'eclair de bouche : le clip de tir dure autant
const AIR_TIME := 0.15            # en l'air depuis plus longtemps : saut (pas a chaque marche d'escalier)
enum { SEAT_NONE, SEAT_DRIVE, SEAT_PASSENGER, SEAT_DOOR }

static var _scenes := {}
static var _extra: AnimationLibrary
static var _team_materials := {}
static var _skin_materials := {}
static var _loops_set := {}
static var _clip_speeds := {}       # vitesse au sol des clips de deplacement (m/s a vitesse de lecture 1)
static var _head_ratio := {}        # hauteur de la tete de chaque clip accroupi / debout

var world: World
var view: WorldView
var pid := 0
var model: Node3D
var skeleton: Skeleton3D
var anim: AnimationPlayer
var pose: SoldierPose
var gear: Node3D                       # repere du corps (sans le tassement du modele) : arme, chargeur, couteau
var weapon_holder: Node3D
var weapon_model: Node3D
var magazine_holder: Node3D
var knife_holder: Node3D
var label: Label3D
var muzzle_world := Vector3.ZERO      # bouche de l'arme (pour les effets de tir)

var _signature := ""
var _weapon_shown := -2
var _was_alive := false
var _death_time := -100.0
var _death_pos := Vector3.ZERO
var _death_yaw := 0.0
var _current := ""
var _sprint := 0.0
var _aim := 0.0
var _fist := false
var _hips := -1
# Horloges d'affichage du joueur
var _shot_seen := 0
var _melee_seen := 0
var _flash := 0.0
var _kick := 0.0
var _knife_left := 0.0
var _reload_blend := 0.0
var _reload_left := 0.0
var _air_time := 0.0
var _ratio := 1.0                     # hauteur de tete des clips en cours / debout (fondu)
var _still := 0.0


static func scene(file: String) -> PackedScene:
	if not _scenes.has(file):
		var path := MODELS + file + ".glb"
		_scenes[file] = load(path) if ResourceLoader.exists(path) else null
	return _scenes[file]


## Les clips importes ne bouclent pas : on le regle une fois par fichier (`key`).
static func _set_loops(player: AnimationPlayer, key: String) -> void:
	if _loops_set.has(key):
		return
	_loops_set[key] = true
	var lib := player.get_animation_library("")
	for clip in lib.get_animation_list():
		lib.get_animation(clip).loop_mode = Animation.LOOP_NONE if String(clip) in ONE_SHOT else Animation.LOOP_LINEAR


## Place d'un os (repere du squelette) a l'instant `time` d'un clip, sans le jouer.
static func _bone_in_clip(sk: Skeleton3D, clip: Animation, bone: String, time: float) -> Vector3:
	var chain: Array[int] = []
	var index := sk.find_bone(bone)
	while index >= 0:
		chain.push_front(index)
		index = sk.get_bone_parent(index)
	var t := Transform3D.IDENTITY
	for b in chain:
		var local := sk.get_bone_rest(b)
		var path := NodePath("Skeleton3D:" + sk.get_bone_name(b))
		var track := clip.find_track(path, Animation.TYPE_POSITION_3D)
		if track >= 0:
			local.origin = clip.position_track_interpolate(track, time)
		track = clip.find_track(path, Animation.TYPE_ROTATION_3D)
		if track >= 0:
			local.basis = Basis(clip.rotation_track_interpolate(track, time))
		t = t * local
	return t.origin


## Vitesse a laquelle un clip de deplacement, lu a vitesse 1, fait reculer le pied d'appui : la
## lecture suit la vitesse reelle sans que les pieds glissent. Seul compte le pied au sol (a 2 % de
## la hauteur du modele de son point le plus bas). Valeur aberrante : `fallback`.
static func _ground_speed(sk: Skeleton3D, clip: Animation, fallback: float) -> float:
	if clip == null or clip.length <= 0.0:
		return fallback
	var left: Array[Vector3] = []
	var right: Array[Vector3] = []
	var low := INF
	for i in 65:
		left.append(_bone_in_clip(sk, clip, "Foot.L", clip.length * i / 64.0))
		right.append(_bone_in_clip(sk, clip, "Foot.R", clip.length * i / 64.0))
		low = minf(low, minf(left[i].y, right[i].y))
	var contact := low + 0.02 * 1.8
	var back := 0.0
	var time := 0.0
	for i in 64:
		var left_down := left[i].y + left[i + 1].y <= right[i].y + right[i + 1].y
		var a := left[i] if left_down else right[i]
		var b := left[i + 1] if left_down else right[i + 1]
		if maxf(a.y, b.y) > contact:
			continue
		back += a.z - b.z
		time += clip.length / 64.0
	var v := maxf(0.0, back / time) if time > 0.0 else 0.0
	return v if v > 0.3 * fallback and v < 3.0 * fallback else fallback


## Echelle : vitesse de descente du pied qui porte.
static func _climb_speed(sk: Skeleton3D, clip: Animation) -> float:
	if clip == null or clip.length <= 0.0:
		return Defs.CLIMB_SPEED
	var down := 0.0
	var before_left := 0.0
	var before_right := 0.0
	for i in 65:
		var left := _bone_in_clip(sk, clip, "Foot.L", clip.length * i / 64.0).y
		var right := _bone_in_clip(sk, clip, "Foot.R", clip.length * i / 64.0).y
		if i > 0:
			down += maxf(0.0, maxf(before_left - left, before_right - right))
		before_left = left
		before_right = right
	var v := down / clip.length
	return v if v > 0.1 and v < 3.0 * Defs.CLIMB_SPEED else Defs.CLIMB_SPEED


## Mesures faites une fois sur les clips : vitesses au sol, hauteur de la tete accroupi.
func _measure_clips() -> void:
	if not _clip_speeds.is_empty():
		return
	_clip_speeds["walk"] = _ground_speed(skeleton, _clip("Walk_Forward"), 2.0)
	_clip_speeds["run"] = _ground_speed(skeleton, _clip("Run_Forward"), Defs.WALK_SPEED)
	_clip_speeds["sprint"] = _ground_speed(skeleton, _clip("Sprint"), Defs.SPRINT_SPEED)
	_clip_speeds["crouch"] = _ground_speed(skeleton, _clip("Crouch_Walk"), Defs.CROUCH_SPEED)
	_clip_speeds["climb"] = _climb_speed(skeleton, _clip("Ladder_Climb"))
	var standing := maxf(0.1, _bone_in_clip(skeleton, _clip("Idle"), "Head", 0.0).y)
	for clip: String in CROUCH_CLIPS:
		var a := _clip(clip)
		_head_ratio[clip] = clampf(_bone_in_clip(skeleton, a, "Head", 0.0).y / standing, 0.3, 1.0) if a else 1.0
	print("Soldat : vitesses des clips marche %.2f, course %.2f, sprint %.2f, accroupi %.2f, echelle %.2f m/s ; tete accroupie %.3f" % [
		_clip_speeds["walk"], _clip_speeds["run"], _clip_speeds["sprint"], _clip_speeds["crouch"], _clip_speeds["climb"],
		_head_ratio["Crouch_Idle"]])


## Nom complet d'un clip : celui du fichier complementaire (soldier_anims.glb) remplace le clip de
## meme nom du modele, comme dans BattleOfDuty (clips refaits).
func _resolve(clip: String) -> String:
	if anim.has_animation("extra/" + clip):
		return "extra/" + clip
	return clip if anim.has_animation(clip) else ""


func _clip(clip: String) -> Animation:
	var full := _resolve(clip)
	return anim.get_animation(full) if full != "" else null


func _build(p: PlayerState) -> void:
	if model:
		model.queue_free()
		model = null
	if gear:
		gear.queue_free()
		gear = null
	weapon_model = null
	var cls := p.loadout()
	var suffix := String(Defs.SKINS[int(cls["skin"])]["suffix"])
	var file := "soldier/soldier"
	if not _scenes.has(file):
		_scenes[file] = load(SOLDIER + "soldier.glb")
	var packed: PackedScene = _scenes[file]
	model = packed.instantiate()
	model.rotation.y = PI      # le fichier regarde vers +Z, le jeu vers -Z
	add_child(model)
	skeleton = model.find_child("Skeleton3D", true, false)
	anim = model.find_child("AnimationPlayer", true, false)
	_hips = skeleton.find_bone("Hips")
	# Pieces du gilet : une seule des trois tenues est visible. Main gauche en deux pieces
	# (LeftCradle<Niveau>, LeftFist<Niveau>) si le modele les a : les soldier*.glb actuels n'en ont
	# pas (la main est dans le corps), comme dans BattleOfDuty ou ce choix est alors ignore.
	var vest: String = Defs.VEST_PARTS[p.vest()]
	for child in skeleton.get_children():
		var mesh := child as MeshInstance3D
		if mesh == null:
			continue
		var part := String(mesh.name)
		mesh.visible = part.ends_with(vest)
		if part.begins_with("Part_LeftFist") or part.begins_with("Part_LeftCradle"):
			mesh.set_meta("left_hand", part.begins_with("Part_LeftFist"))
			mesh.set_meta("worn", mesh.visible)
		if part.begins_with("Part_Armbands"):
			mesh.visible = mesh.visible and p.team != Defs.Team.NONE
			mesh.set_surface_override_material(0, _team_material(p.team))
		elif mesh.visible and part.begins_with("Part_Soldier") and suffix != "":
			var skin := _skin_material(mesh, vest.to_lower() + suffix)
			if skin:
				mesh.set_surface_override_material(0, skin)
	# Clips supplementaires (assis, echelle, pas chasses accroupi...) : meme squelette, autre fichier.
	if _extra == null:
		var rig := scene("soldier_anims").instantiate()
		var source: AnimationPlayer = rig.find_child("AnimationPlayer", true, false)
		_extra = source.get_animation_library("")
		_set_loops(source, "soldier_anims")
		rig.free()
	anim.add_animation_library("extra", _extra)
	_set_loops(anim, file)
	anim.playback_default_blend_time = BLEND
	_measure_clips()
	# Repere du corps : meme place et meme sens que le modele, sans son tassement ; l'arme, le
	# chargeur sorti et le couteau y sont places par la pose.
	gear = Node3D.new()
	gear.rotation.y = PI
	add_child(gear)
	weapon_holder = Node3D.new()
	gear.add_child(weapon_holder)
	magazine_holder = Node3D.new()
	magazine_holder.visible = false
	gear.add_child(magazine_holder)
	knife_holder = Node3D.new()
	knife_holder.visible = false
	gear.add_child(knife_holder)
	var knife := scene("knife")
	if knife:
		knife_holder.add_child(knife.instantiate())
	# Pose des bras sur l'arme, par-dessus l'animation.
	pose = SoldierPose.new()
	skeleton.add_child(pose)
	skeleton.move_child(pose, 0)
	pose.weapon_node = weapon_holder
	pose.magazine_node = magazine_holder
	pose.knife_node = knife_holder if knife else null
	_fist = false
	_left_hand(false)
	_weapon_shown = -2
	_current = ""
	_ratio = 1.0
	if label == null:
		label = Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.fixed_size = true      # cache par les murs, comme le soldat
		label.pixel_size = 0.0011
		label.font_size = 22
		label.outline_size = 8
		label.position.y = 2.05
		add_child(label)
	label.text = p.name
	label.modulate = Defs.TEAM_COLORS[p.team].lightened(0.35)


## La matiere d'un corps dans une tenue : celle du fichier (relief, rugosite), avec l'image de
## couleur de la tenue. `key` : gilet et tenue ("assault_urban"). Nulle si l'image manque : le
## corps garde alors la tenue standard.
static func _skin_material(mesh: MeshInstance3D, key: String) -> Material:
	if not _skin_materials.has(key):
		var path := SOLDIER + "soldier_" + key + ".png"
		var base := mesh.mesh.surface_get_material(0) as BaseMaterial3D
		var made: BaseMaterial3D = null
		if base and ResourceLoader.exists(path):
			made = base.duplicate()
			made.albedo_texture = load(path)
		_skin_materials[key] = made
	return _skin_materials[key]


static func _team_material(team: int) -> StandardMaterial3D:
	if not _team_materials.has(team):
		var m := StandardMaterial3D.new()
		m.albedo_color = Defs.TEAM_COLORS[team]
		m.roughness = 0.8
		_team_materials[team] = m
	return _team_materials[team]


func _show_weapon(weapon: int) -> void:
	if weapon == _weapon_shown:
		return
	_weapon_shown = weapon
	if weapon_model:
		weapon_model.queue_free()
		weapon_model = null
	for child in magazine_holder.get_children():
		child.queue_free()
	pose.magazine_part = null
	pose.magazine_node = null
	weapon_holder.visible = false
	magazine_holder.visible = false
	if not Defs.WEAPON_MODELS.has(weapon):
		return
	var info: Dictionary = Defs.WEAPON_MODELS[weapon]
	var packed := scene(info["file"])
	if packed == null:
		return
	weapon_model = packed.instantiate()
	# Le lance-roquettes est vu en miroir : viseur du cote du visage.
	if weapon == Defs.W_ROCKET:
		weapon_model.scale = Vector3(1, 1, -1)
	weapon_holder.add_child(weapon_model)
	weapon_holder.visible = true
	if weapon == Defs.W_SAP9SD:
		add_suppressor(weapon_model)
	# Chargeur amovible : piece "Magazine" de l'arme, et sa copie libre qui suit la main gauche.
	var extra: Dictionary = SoldierPose.EXTRA.get(weapon, {})
	var loose := scene(extra["magazine_file"]) if extra.get("magazine_file", "") != "" else null
	var part := weapon_model.get_node_or_null("Part_Magazine") as Node3D
	if loose and part:
		magazine_holder.add_child(loose.instantiate())
		pose.magazine_part = part
		pose.magazine_node = magazine_holder
	# Milieu de l'arme (repere du fichier) : elle est centree dans le dos a l'echelle.
	var bounds := AABB()
	var first := true
	for mesh: MeshInstance3D in weapon_model.find_children("*", "MeshInstance3D", true, false):
		bounds = mesh.get_aabb() if first else bounds.merge(mesh.get_aabb())
		first = false
	pose.bounds_center = bounds.get_center()


## Main gauche du modele : poing (poignee avant) ou main ouverte (garde-main), si le modele a ces
## deux pieces (voir _build).
func _left_hand(fist: bool) -> void:
	_fist = fist
	for child in skeleton.get_children():
		if child.has_meta("left_hand"):
			(child as MeshInstance3D).visible = child.get_meta("worn") and child.get_meta("left_hand") == fist


func _play(clip: String, speed := 1.0) -> void:
	var full := _resolve(clip)
	if full == "":
		clip = "Idle"
		full = _resolve(clip)
	if clip != _current:
		_current = clip
		anim.play(full, BLEND)
	anim.speed_scale = speed


## Posture d'un occupant : [pose, bassin au-dessus de la place, corps tourne vers la gauche (rad)].
## Les tireurs restent debout (jeep) ou a genoux (helicoptere).
static func seat_look(vehicle_type: int, seat: int) -> Array:
	if vehicle_type == Defs.V_CABLE_CAR:      # debout ou accroupi dans la cabine, comme a pied
		return [SEAT_NONE, 0.0, 0.0]
	if vehicle_type == Defs.V_SNOWMOBILE:     # a califourchon : pilote au guidon, passager derriere lui
		return [SEAT_DRIVE, 0.35, 0.0] if seat == 0 else [SEAT_PASSENGER, 0.35, 0.0]
	if vehicle_type == Defs.V_JEEP:
		return [SEAT_DRIVE, 0.35, 0.0] if seat == 0 else ([SEAT_PASSENGER, 0.35, 0.0] if seat == 2 else [SEAT_NONE, 0.0, 0.0])
	if seat == 0:
		return [SEAT_DRIVE, 0.35, 0.0]
	return [SEAT_DOOR, 0.25, PI * 0.5] if seat >= 2 else [SEAT_NONE, 0.0, 0.0]      # assis au bord de la porte gauche


## Silencieux du SAP-9 SD : tube d'acier mat, de la bouche du canon (+X du modele) a 15 cm devant.
static func add_suppressor(model: Node3D) -> void:
	var tube := CylinderMesh.new()
	tube.top_radius = Defs.SUPPRESSOR_RADIUS
	tube.bottom_radius = Defs.SUPPRESSOR_RADIUS
	tube.height = Defs.SUPPRESSOR_LENGTH
	tube.radial_segments = 16
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.133, 0.137, 0.145)
	steel.metallic = 0.6
	steel.roughness = 0.6
	var node := MeshInstance3D.new()
	node.mesh = tube
	node.material_override = steel
	node.rotation.z = PI * 0.5      # l'axe du cylindre (Y) le long du canon (+X)
	node.position = (Defs.WEAPON_MODELS[Defs.W_SAP9SD]["muzzle"] as Vector3) + Vector3(Defs.SUPPRESSOR_LENGTH * 0.5, 0, 0)
	model.add_child(node)


## Recul visible du dernier tir : 1 au coup, nul en 1/7 s.
func kick() -> float:
	return _kick


## Horloges des gestes (tir, couteau, rechargement, saut), tenues meme quand le soldat est cache.
func _advance_clocks(p: PlayerState, dt: float) -> void:
	_flash = maxf(0.0, _flash - dt)
	_kick = maxf(0.0, _kick - 7.0 * dt)
	if p.shot_counter != _shot_seen and p.alive:
		_flash = FLASH_TIME
		_kick = 1.0
	_shot_seen = p.shot_counter
	# Coup de couteau : il part quand le compteur replique change, et s'arrete a la mort ou a l'echelle.
	if p.melee_counter != _melee_seen and p.alive and not p.in_vehicle() and not p.on_ladder:
		_knife_left = SoldierPose.KNIFE_TIME
	else:
		_knife_left = maxf(0.0, _knife_left - dt) if p.alive and not p.on_ladder else 0.0
	_melee_seen = p.melee_counter
	_reload_blend = move_toward(_reload_blend, 1.0 if p.alive and p.reload_timer > 0.15 else 0.0, dt / 0.2)
	# Horloge du geste de rechargement, fluide entre deux etats recus : elle n'est recalee que si
	# elle s'en ecarte (debut, interruption).
	var left := _reload_left - dt
	_reload_left = p.reload_timer if p.reload_timer <= 0.0 or absf(left - p.reload_timer) > 0.1 else maxf(0.0, left)
	# L'arme descend en 0,22 s quand la course commence, et revient en joue plus vite.
	var sprinting := p.alive and (p.sprinting or p.on_ladder) and not p.in_vehicle() and p.reload_timer <= 0.15
	_sprint = move_toward(_sprint, 1.0 if sprinting else 0.0, dt / (0.22 if sprinting else 0.12))
	if _kick >= 1.0:
		_sprint = minf(_sprint, 0.3)
	_air_time = 0.0 if p.on_ground else _air_time + dt


## Met le soldat a jour ; `hidden` : c'est le joueur local en vue subjective.
func update(p: PlayerState, now: float, dt: float, hidden: bool, show_label: bool) -> void:
	if not p.active:
		visible = false
		_signature = ""
		return
	var cls := p.loadout()
	var signature := "%d/%d/%d/%d" % [p.serial, p.team, int(cls["skin"]), int(cls["vest"])]
	if signature != _signature or model == null:
		_signature = signature
		_build(p)
		_was_alive = p.alive
		_death_time = -100.0
		_shot_seen = p.shot_counter
		_melee_seen = p.melee_counter
		_knife_left = 0.0
	_advance_clocks(p, dt)
	if _was_alive and not p.alive:
		_death_time = now
		_death_pos = p.view_pos
		_death_yaw = p.yaw
	_was_alive = p.alive
	var corpse := not p.alive and now - _death_time < CORPSE_TIME
	visible = (p.alive or corpse) and not hidden
	label.visible = visible and p.alive and show_label
	if not visible:
		return
	model.position = Vector3.ZERO
	gear.position = Vector3.ZERO
	pose.on_foot = false
	pose.climbing = false
	pose.gun_grips.clear()
	pose.knife = -1.0
	if not p.alive:
		transform = Transform3D(Basis(Vector3.UP, _death_yaw), _death_pos)
		model.scale = Vector3.ONE
		pose.squash = 1.0
		pose.still = 0.0
		pose.weapon = -1
		_play(DEATHS[(p.id * 3 + p.deaths) % DEATHS.size()])      # une chute differente d'une mort a l'autre
		_show_weapon(-1)
		return
	transform = Transform3D(Basis(Vector3.UP, p.yaw), p.view_pos)

	var weapon := p.active_weapon()
	var firing := _flash > 0.0
	var seated := false
	if p.in_vehicle():
		var v := world.vehicles[p.vehicle]
		var seats: Array = v.def()["seats"]
		var index := mini(p.seat, seats.size() - 1)
		var seat: Dictionary = seats[index]
		var look := seat_look(v.type, index)
		match int(look[0]):
			SEAT_DRIVE:
				_play("Sit_Drive")
			SEAT_PASSENGER:
				_play("Sit_Passenger")
			SEAT_DOOR:
				_play("Heli_Seat")
			_:
				if p.crouching:
					_play("Crouch_Fire" if firing else "Crouch_Idle")
				else:
					_play("Fire" if firing else "Aim_Idle")
		if int(look[0]) != SEAT_NONE:
			# Assis : le bassin de la pose courante est pose sur le siege, au repere du vehicule
			# (il suit son assiette), sans tassement.
			seated = true
			var body := Transform3D(WorldView.vehicle_basis(v), v.view_pos)
			transform = body * Transform3D(Basis(Vector3.UP, float(look[2])), (seat["offset"] as Vector3) + Vector3(0, float(look[1]), 0))
			if _hips >= 0:
				model.position = -(model.basis * skeleton.get_bone_global_pose(_hips).origin)
				gear.position = model.position
		# Au volant : mains sur le volant ; au poste de tir : l'arme du vehicule.
		if not bool(seat["own_weapon"]):
			weapon = -1
		if (int(seat["role"]) == Defs.SEAT_GUNNER or (v.type == Defs.V_SNOWMOBILE and index == 0)) and view:
			# Tireur de la jeep : ses mains tiennent les poignees de beche.
			for point: Vector3 in view.mounted_gun_wrists(p):
				pose.gun_grips.append(gear.global_transform.affine_inverse() * point)
	elif p.on_ladder:
		# Immobile sur l'echelle : pose figee.
		_play("Ladder_Climb", minf(2.5, absf(p.vel.y) / float(_clip_speeds["climb"])))
		pose.climbing = true
	else:
		var forward := p.vel.dot(Defs.flat_forward(p.yaw))
		var side := p.vel.dot(Defs.flat_right(p.yaw))
		var speed := Vector2(forward, side).length()
		if _air_time > AIR_TIME:
			_play("Jump")      # de l'appel a la descente : joue une fois, puis tenu jusqu'a l'atterrissage
		elif p.crouching:
			var rate := clampf(speed / float(_clip_speeds["crouch"]), 0.6, 1.6)
			if speed < 0.6:
				_play("Crouch_Fire" if firing else "Crouch_Idle")
			elif absf(side) > absf(forward):
				_play("Crouch_Strafe_Right" if side > 0.0 else "Crouch_Strafe_Left", rate)
			elif forward < 0.0:
				_play("Crouch_Walk_Backward", rate)
			else:
				_play("Crouch_Walk", rate)
		elif speed < 0.6:
			_play("Fire" if firing else "Aim_Idle")
		elif speed < Defs.WALK_SPEED * 0.6:
			_play("Walk_Forward", clampf(speed / float(_clip_speeds["walk"]), 0.6, 1.8))
		elif absf(side) > absf(forward):
			_play("Strafe_Right" if side > 0.0 else "Strafe_Left", clampf(speed / Defs.WALK_SPEED, 0.7, 1.4))
		elif forward < 0.0:
			_play("Walk_Backward", clampf(speed / Defs.WALK_SPEED, 0.7, 1.4))
		elif p.sprinting:
			_play("Sprint", clampf(speed / float(_clip_speeds["sprint"]), 0.7, 1.8))
		else:
			_play("Run_Forward", clampf(speed / float(_clip_speeds["run"]), 0.7, 1.8))

	# Accroupi : le modele est tasse a la hauteur de la boite de collision, au-dela de ce que
	# l'animation accroupie abaisse deja (selon son poids dans le fondu en cours). BattleOfDuty ne
	# mesure que le clip a l'arret et regle l'articulation de la tete (a 0,9 fois la boite) ; ici
	# chaque clip accroupi a sa mesure, et le sommet du casque de la pose affichee (SoldierPose)
	# borne le tout : la tete ne depasse pas la boite, meme en marchant accroupi (clips moins bas).
	_ratio = move_toward(_ratio, float(_head_ratio.get(_current, 1.0)), dt / BLEND * 0.3)
	_still = move_toward(_still, 1.0 if _current in STILL_CLIPS else 0.0, dt / BLEND)
	var squash := 1.0 if seated else minf(1.0, p.height() / Defs.STAND_HEIGHT / _ratio)
	if not seated and pose.head_top > 0.5:
		squash = minf(squash, p.height() / pose.head_top)
	model.scale = Vector3(1.0, squash, 1.0)

	_show_weapon(weapon)
	# Bras poses sur l'arme.
	_aim = move_toward(_aim, 1.0 if p.aiming or p.time_since_shot < 1.2 else 0.0, dt * 6.0)
	pose.weapon = weapon if weapon_model else -1
	# Dans la cabine du telepherique, on tient son arme comme a pied.
	pose.on_foot = not p.in_vehicle() or world.vehicles[p.vehicle].type == Defs.V_CABLE_CAR
	pose.squash = squash
	pose.still = _still
	pose.pitch = p.pitch
	pose.aim_forward = gear.global_basis.inverse() * Defs.forward(p.yaw, p.pitch)
	pose.aim_right = gear.global_basis.inverse() * Defs.flat_right(p.yaw)
	pose.sprint = smoothstep(0.0, 1.0, _sprint)
	pose.aim = smoothstep(0.0, 1.0, _aim)
	pose.reload_blend = smoothstep(0.0, 1.0, _reload_blend)
	pose.knife = SoldierPose.KNIFE_TIME - _knife_left if _knife_left > 0.0 else -1.0
	pose.phase = TAU * anim.current_animation_position / maxf(0.1, anim.current_animation_length) if anim.is_playing() else 0.0
	pose.moving = clampf(Vector2(p.vel.x, p.vel.z).length() / Defs.WALK_SPEED, 0.0, 1.0)
	pose.reload = 0.0
	if weapon_model:
		var info: Dictionary = Defs.WEAPON_MODELS[weapon]
		var extra: Dictionary = SoldierPose.EXTRA.get(weapon, {})
		var total: float = Defs.weapon(weapon)["reload"]
		if p.reload_timer > 0.0 and _reload_left > 0.0 and total > 0.0:
			pose.reload = 1.0 - minf(1.0, _reload_left / total)
		pose.grip = extra.get("grip", info["grip"])
		pose.support = extra.get("support", info["support"])
		pose.magazine = extra.get("magazine", Vector3.ZERO)
		pose.support_tilt = extra.get("tilt", 0.0)
		var kind: String = info["support_arm"]
		pose.support_kind = SoldierPose.SUPPORT_GRIP if kind == "fist" else (SoldierPose.SUPPORT_HANDGUARD if kind == "support" else SoldierPose.SUPPORT_NONE)
		var fist := pose.support_kind == SoldierPose.SUPPORT_GRIP and weapon != Defs.W_ROCKET
		if fist != _fist:
			_left_hand(fist)
	if weapon_model and weapon_holder.visible:
		muzzle_world = weapon_model.global_transform * (Defs.WEAPON_MODELS[weapon]["muzzle"] as Vector3)
	else:
		muzzle_world = p.view_pos + Vector3(0, p.height() - 0.3, 0) + Defs.forward(p.yaw, p.pitch) * 0.6
