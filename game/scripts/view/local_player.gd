class_name LocalPlayer
extends Node3D
## Le joueur local : ses entrees deviennent une commande (la meme structure que celle d'un bot ou
## d'un client distant), sa camera suit son soldat en vue subjective ou par-dessus l'epaule, et
## son arme s'affiche devant lui. La vue (angles) est locale : elle ne subit aucun retard reseau.

const MOUSE_SPEED := 0.0022
const PAD_SPEED := 2.8
const HIP := Vector3(0.17, -0.165, -0.34)      # poignee de l'arme devant l'oeil, a la hanche
# Bras de la vue subjective (BattleOfDuty, render/WorldRenderer.cpp : drawArm, drawHands), au repere de
# la camera (x a droite, y en haut, -z devant) : coudes vers lesquels les avant-bras sont diriges, dans
# les coins du bas de l'ecran (plus en avant et plus serres en visee), et epaules sous la camera.
const ELBOW_RIGHT := Vector3(0.24, -0.46, -0.04)
const ELBOW_LEFT := Vector3(-0.24, -0.46, -0.04)
const ELBOW_RIGHT_AIM := Vector3(0.12, -0.22, -0.16)
const ELBOW_LEFT_AIM := Vector3(-0.14, -0.24, -0.20)
const SHOULDER_RIGHT := Vector3(0.08, -0.53, -0.04)
const SHOULDER_LEFT := Vector3(-0.08, -0.53, -0.04)
const SHOULDER_LEFT_GRIP := Vector3(-0.16, -0.32, -0.16)     # poing gauche sur une poignee verticale
const ELBOW_SHIFT_LEFT_GRIP := Vector3(-0.05, 0.0, 0.0)
const MAX_WRIST_BEND := 0.9
const ELBOW_CONE := 0.6
const FOREGRIP_ARM_YAW := -0.3
const SUPPORT_RELOAD_ROLL := 1.83                            # main gauche au chargeur : paume vers le haut
const SUPPORT_FOREARM_AXIS := Vector3(-0.577, -0.742, -0.34)
# Coup de couteau : poignee du couteau sous le bord de l'ecran, en garde, puis au bout de la frappe.
const KNIFE_HIDDEN := Vector3(0.26, -0.55, -0.22)
const KNIFE_GUARD := Vector3(0.16, -0.17, -0.34)
const KNIFE_STRIKE := Vector3(0.09, -0.15, -0.5)
const KNIFE_ELBOW_STRIKE := Vector3(0.26, -0.36, -0.16)
# Arme montee : sous l'oeil, poignees de beche en bas de l'ecran.
const MOUNTED_VIEW_JEEP := Vector3(0.0, -0.31, -0.7)
const MOUNTED_VIEW_HELI := Vector3(0.0, -0.30, -0.7)
const SPADE_GRIP_TILT := -0.245                              # redresse la main (faite pour une poignee inclinee)
# Mains a l'echelle (drawLadderHands). Barreaux tous les 0,3 m depuis le pied, a 9 cm du support (ceux
# des cartes d'ici, tools/build_proving.py ; 7 cm dans BattleOfDuty) ; chaque main tient un vrai barreau,
# un cran au-dessus de l'oeil, a 13 cm de l'axe, le lache quand l'oeil est monte de 65 % de deux
# barreaux et prend celui deux crans plus haut ; les mains alternent.
const RUNG_STEP := 0.3
const RUNG_OUT := 0.09
const HAND_RUNGS_ABOVE := 1.0
const HAND_SPREAD := 0.13
const HAND_GRIP_SHARE := 0.65
const RUNG_HAND_PITCH := -0.5                                # l'avant-bras revient vers le grimpeur
const RUNG_HAND_DROP := 0.04                                 # boucle des doigts sous le dessus du barreau
const HAND_RELEASE := 0.04                                   # la main qui change de barreau s'en ecarte
# Epaule et coude du grimpeur depuis l'oeil (x a sa droite, y en haut, z vers l'echelle).
const CLIMB_SHOULDER := Vector3(0.15, -0.5, 0.0)
const CLIMB_ELBOW := Vector3(0.25, -0.62, 0.06)
const REFERENCE_FOV := 70.0                                  # champ vertical pour lequel ces points sont regles

var game: Match
var camera: Camera3D
var yaw := 0.0
var pitch := 0.0
var first_person := true
var input_enabled := true
var recoil := WeaponRecoil.new()
var touch: Node                                # commandes tactiles, si l'ecran l'est

var _aim_yaw := 0.0                            # angles envoyes : ceux de la vue, corriges en vue d'epaule
var _aim_pitch := 0.0
var _crouch_toggle := false
var _slot_request := -1
var _last_shot := 0
var _was_alive := false
var _eye_height := Defs.STAND_HEIGHT - Defs.EYE_BELOW_TOP
var _sway_time := 0.0
var _kick := 0.0
var _bob := 0.0
var _view_model: Node3D
var _weapon_node: Node3D
var _shown := ""
var _last_vehicle := -1
var _spectate_angle := 0.0
var cockpit := false                           # au volant : vue du siege au lieu de la poursuite
var _vehicle_yaw := 0.0
var _vehicle_yaw_known := false
var _run := 0.0
# Horloges des gestes de la vue subjective (celles de WorldRenderer::update)
var _time := 0.0
var _melee_seen := 0
var _knife_left := 0.0
var _reload_blend := 0.0
var _reload_left := 0.0
var _sprint_blend := 0.0
var _ladder := 0.0
var _stride := 0.0
var _arms := {}                                # bras de la vue : {noeud, squelette, os, epaule}
var _magazine_part: Node3D
var _magazine_loose: Node3D
var _knife_rig: Node3D
var _ladder_rig: Node3D
var _mounted: Node3D
var _mounted_key := ""
var _mounted_muzzle := Vector3.ZERO
var _barrels: Node3D


func setup(p_game: Match) -> void:
	game = p_game


func _ready() -> void:
	camera = Camera3D.new()
	camera.near = 0.04
	camera.far = maxf(1500.0, game.map.view_distance * 1.5)
	camera.fov = Game.options["fov"]
	add_child(camera)
	camera.make_current()
	_view_model = Node3D.new()
	camera.add_child(_view_model)
	var listener := AudioListener3D.new()
	camera.add_child(listener)
	listener.make_current()
	if DisplayServer.is_touchscreen_available():
		touch = TouchControls.new()
		game.add_child.call_deferred(touch)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var k: float = MOUSE_SPEED * float(Game.options["sensitivity"]) * camera.fov / float(Game.options["fov"])
		look(-event.relative.x * k, -event.relative.y * k)
	elif event.is_action_pressed("next_weapon"):
		var me := game.me()
		if me and _driving(me):
			cockpit = not cockpit      # au volant, pas d'arme : le bouton change de vue
		elif me:
			_slot_request = 1 - (me.slot if _slot_request < 0 else _slot_request)
	elif event.is_action_pressed("weapon_1"):
		_slot_request = 0
	elif event.is_action_pressed("weapon_2"):
		_slot_request = 1
	elif event.is_action_pressed("crouch"):
		_crouch_toggle = not _crouch_toggle
	elif event.is_action_pressed("view"):
		Game.options["third_person"] = not Game.options["third_person"]


func _driving(me: PlayerState) -> bool:
	if not me.alive or not me.in_vehicle():
		return false
	var v := game.world.vehicles[me.vehicle]
	return int(v.def()["seats"][mini(me.seat, v.def()["seats"].size() - 1)]["role"]) == Defs.SEAT_DRIVER


## Tourne la vue (radians) ; souris, manette et tactile passent par ici.
func look(dyaw: float, dpitch: float) -> void:
	yaw = wrapf(yaw + dyaw, -PI, PI)
	pitch = clampf(pitch + (-dpitch if Game.options["invert_y"] else dpitch), -Defs.MAX_PITCH, Defs.MAX_PITCH)


## Commande du pas courant : [avant, droite, lacet, tangage, boutons, arme].
func command() -> Array:
	var me := game.me()
	var out := [0.0, 0.0, _aim_yaw, _aim_pitch, Dev.forced_buttons, Dev.forced_slot]
	if me == null or not input_enabled:
		return out
	var forward := Input.get_action_strength("move_forward") - Input.get_action_strength("move_back")
	var right := Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	var buttons: int = Dev.forced_buttons
	var held := {"fire": Defs.BTN_FIRE, "aim": Defs.BTN_AIM, "jump": Defs.BTN_JUMP, "sprint": Defs.BTN_SPRINT, "reload": Defs.BTN_RELOAD,
		"melee": Defs.BTN_MELEE, "grenade": Defs.BTN_GRENADE, "use": Defs.BTN_USE, "switch_seat": Defs.BTN_SWITCH_SEAT,
		"night_vision": Defs.BTN_NIGHT_VISION}
	for action: String in held:
		if Input.is_action_pressed(action) or Input.is_action_just_pressed(action):
			buttons |= held[action]
	forward += Dev.forced_move.y
	right += Dev.forced_move.x
	if touch:
		forward += touch.move.y
		right += touch.move.x
		buttons |= touch.buttons()
	# Accroupi : une pression bascule ; sauter ou courir releve. En vehicule, la touche est tenue
	# (descente de l'helicoptere), sauf debout dans la cabine du telepherique (on s'y accroupit comme a pied).
	if me.in_vehicle() and game.world.vehicles[me.vehicle].type != Defs.V_CABLE_CAR:
		_crouch_toggle = false
		if Input.is_action_pressed("crouch"):
			buttons |= Defs.BTN_CROUCH
	else:
		if buttons & (Defs.BTN_JUMP | Defs.BTN_SPRINT):
			_crouch_toggle = false
		if _crouch_toggle:
			buttons |= Defs.BTN_CROUCH
	if _slot_request == me.slot:
		_slot_request = -1
	out[0] = clampf(forward, -1.0, 1.0)
	out[1] = clampf(right, -1.0, 1.0)
	out[4] = buttons
	out[5] = _slot_request if Dev.forced_slot < 0 else Dev.forced_slot
	return out


func _process(dt: float) -> void:
	var me := game.me()
	var world := game.world
	if input_enabled:
		var lx := Input.get_action_strength("look_right") - Input.get_action_strength("look_left")
		var ly := Input.get_action_strength("look_down") - Input.get_action_strength("look_up")
		if absf(lx) + absf(ly) > 0.0:
			var k: float = PAD_SPEED * float(Game.options["pad_sensitivity"]) * dt * camera.fov / float(Game.options["fov"])
			look(-lx * absf(lx) * k, -ly * absf(ly) * k * 0.7)
		if touch:
			var d: Vector2 = touch.take_look()
			look(-d.x * 0.006, -d.y * 0.006)
	if me == null or not me.active:
		_spectate(dt)
		return
	if me.alive and not _was_alive:      # apparition : la vue prend l'orientation du point de depart
		yaw = me.yaw
		pitch = 0.0
		recoil.reset()
		_crouch_toggle = false
		_slot_request = -1
		_last_shot = me.shot_counter
		_melee_seen = me.melee_counter
		_knife_left = 0.0
	_was_alive = me.alive
	if not me.alive:
		_hide_view_models()
		first_person = false
		_vehicle_yaw_known = false
		camera.fov = lerpf(camera.fov, Game.options["fov"], minf(1.0, 6.0 * dt))
		var look := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		var from: Vector3
		if me.deaths == 0:
			# Pas encore deploye : vue d'ensemble au-dessus de sa base.
			var base: Vector3 = world.map.flag_bases[Defs.Team.BLUE if me.team == Defs.Team.BLUE else Defs.Team.RED]
			from = base + Vector3(-15.0 if base.x < 0.0 else 15.0, 25.0, 0.0)
			look = Basis(Vector3.UP, -PI * 0.5 if base.x < 0.0 else PI * 0.5) * Basis(Vector3.RIGHT, -0.35)
		else:
			# Mort : la camera recule au-dessus du corps, le regard reste libre.
			from = me.view_pos + Vector3(0, 4.0, 0) + look.z * 6.0
			from.y = maxf(from.y, world.ground_height(from.x, from.z) + 1.0)
		camera.global_transform = Transform3D(look, from)
		return

	var weapon := world.equipped_weapon(me)
	if me.shot_counter != _last_shot:
		var shots := mini((me.shot_counter - _last_shot) & 0xFF, 4)
		_last_shot = me.shot_counter
		recoil.kick(weapon, me.aiming, me.crouching, shots)
		_kick = 1.0
	var gained := recoil.update(dt)
	look(gained.x, gained.y if not Game.options["invert_y"] else -gained.y)
	_kick = maxf(0.0, _kick - 7.0 * dt)
	if me.vehicle != _last_vehicle:
		_last_vehicle = me.vehicle
		cockpit = false
		if _driving(me):      # au volant : la vue de poursuite part dans l'axe du vehicule
			yaw = world.vehicles[me.vehicle].view_yaw
			pitch = -0.12
	# Au volant de la jeep ou au guidon de la motoneige, la vue tourne avec le vehicule ; le regard reste libre.
	if _driving(me) and world.vehicles[me.vehicle].type in [Defs.V_JEEP, Defs.V_SNOWMOBILE]:
		var vy := world.vehicles[me.vehicle].view_yaw
		if _vehicle_yaw_known:
			yaw = wrapf(yaw + wrapf(vy - _vehicle_yaw, -PI, PI), -PI, PI)
		_vehicle_yaw = vy
		_vehicle_yaw_known = true
	else:
		_vehicle_yaw_known = false

	# Tremblement de la visee : plus fort en marchant, plus faible accroupi.
	_sway_time += dt
	var moving := minf(1.0, Vector2(me.vel.x, me.vel.z).length() / Defs.WALK_SPEED)
	var sway_amp := deg_to_rad(float(Defs.weapon(weapon)["sway"])) * (1.0 + 1.5 * moving) * (0.6 if me.crouching else 1.0) * me.aim_progress
	var view_yaw := yaw + recoil.yaw() + sway_amp * sin(_sway_time * 1.3) * cos(_sway_time * 0.47)
	var view_pitch := clampf(pitch + recoil.pitch() + sway_amp * 0.7 * sin(_sway_time * 0.9 + 1.0), -Defs.MAX_PITCH, Defs.MAX_PITCH)
	var view_basis := Basis(Vector3.UP, view_yaw) * Basis(Vector3.RIGHT, view_pitch)
	var view_dir := -view_basis.z

	_eye_height = lerpf(_eye_height, me.height() - Defs.EYE_BELOW_TOP, minf(1.0, 14.0 * dt))
	var eye := me.view_pos + Vector3(0, _eye_height, 0)
	var origin := eye
	var driving := _driving(me)
	# Par defaut, depuis les yeux : a pied, et pour le tireur et les passagers d'un vehicule (place
	# du siege + hauteur des yeux, comme BattleOfDuty) ; l'arme montee est alors celle de la vue
	# (_update_mounted).
	first_person = true
	if driving:
		var v := world.vehicles[me.vehicle]
		var heli := v.type == Defs.V_HELICOPTER
		if cockpit:
			# Vue du siege : les yeux du conducteur assis, qui suivent l'assiette du vehicule.
			var seat: Dictionary = v.def()["seats"][me.seat]
			var body := Basis(Vector3.UP, v.view_yaw) * Basis(Vector3.RIGHT, -v.tilt_pitch) * Basis(Vector3.BACK, -v.tilt_roll if heli else v.tilt_roll)
			origin = v.view_pos + body * ((seat["offset"] as Vector3) + Vector3(0, me.height() - Defs.EYE_BELOW_TOP, 0))
		else:
			# Poursuite : derriere et au-dessus du vehicule, dans l'axe du regard.
			first_person = false
			origin = v.view_pos + Vector3(0, 4.0 if heli else 2.5, 0) - view_dir * (15.0 if heli else 8.0)
			origin.y = maxf(origin.y, world.ground_height(origin.x, origin.z) + 0.5)
	elif not me.in_vehicle() and Game.options["third_person"] and world.settings["third_person"] and me.aim_progress < 0.05:
		# Par-dessus l'epaule ; viser repasse en vue subjective.
		var wanted := eye + view_basis.x * Defs.SHOULDER_RIGHT + Vector3(0, Defs.SHOULDER_UP, 0) - view_dir * Defs.SHOULDER_BACK
		var hit := world.ray(eye, wanted)
		var reach := eye.distance_to(wanted)
		if not hit.is_empty():
			reach = maxf(0.0, eye.distance_to(hit["position"]) - 0.28)
		if reach >= Defs.SHOULDER_MIN_BACK:
			origin = eye + (wanted - eye).normalized() * reach
			first_person = false
	camera.global_transform = Transform3D(view_basis, origin)
	if Dev.show_self:      # mise au point : le soldat du joueur local reste affiche (camera fixe de dev.gd)
		first_person = false
	# Champ : un peu plus large en courant, resserre en visant.
	_run = move_toward(_run, 1.0 if me.sprinting and not me.in_vehicle() else 0.0, dt * 4.0)
	var fov: float = float(Game.options["fov"]) + 7.0 * smoothstep(0.0, 1.0, _run)
	var zoom := lerpf(1.0, Defs.weapon(weapon)["zoom"], smoothstep(0.0, 1.0, me.aim_progress))
	camera.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(fov * 0.5)) / zoom))

	# Angles envoyes : les tirs partent de l'oeil. En vue d'epaule, on vise le point que montre
	# le reticule de la camera.
	_aim_yaw = view_yaw
	_aim_pitch = view_pitch
	if not first_person:
		var tr := world.trace(origin, view_dir, 600.0, me.id, me.vehicle)
		var point: Vector3 = tr["point"]
		if point.distance_to(eye) > 1.5 and (point - origin).dot(view_dir) > origin.distance_to(eye) + 0.5:
			var aim := (point - eye).normalized()
			_aim_yaw = Defs.yaw_of(aim)
			_aim_pitch = clampf(Defs.pitch_of(aim), -Defs.MAX_PITCH, Defs.MAX_PITCH)
	_update_view_model(me, weapon, dt)


## Sans soldat (spectateur, essais) : la camera tourne au-dessus de la carte.
func _spectate(dt: float) -> void:
	_hide_view_models()
	first_person = false
	_spectate_angle += dt * 0.12
	var center := Vector3(0, 0, 0)
	var from := center + Vector3(cos(_spectate_angle) * 70.0, 38.0, sin(_spectate_angle) * 70.0)
	camera.global_transform = Transform3D(Basis.IDENTITY, from).looking_at(center + Vector3(0, 4, 0), Vector3.UP)


# ---------------------------------------------------------------------------
# Arme en vue subjective (BattleOfDuty, render/WorldRenderer.cpp : drawViewModel, drawHands,
# drawArm, drawKnifeStroke, drawMountedViewModel)
# ---------------------------------------------------------------------------

func _hide_view_models() -> void:
	_view_model.visible = false
	if _knife_rig:
		_knife_rig.visible = false
	if _mounted:
		_mounted.visible = false
	if _ladder_rig:
		_ladder_rig.visible = false


## Rotation de l'arme tenue autour de la verticale de la vue : canon vers la gauche si `left` > 0.
static func _view_turn(left: float) -> Basis:
	return Basis(Vector3.UP, left)


## Inclinaison de l'arme tenue : canon releve, puis roulis (cote droit vers le haut si `roll` > 0).
static func _view_tilt(pitch_up: float, roll: float) -> Basis:
	return Basis(Vector3.RIGHT, pitch_up) * Basis(Vector3.BACK, roll)


## Ajoute sous `parent` un bras de la vue (arm_<pose>_<gilet>.glb : main a l'origine, os Forearm au
## debut du gant et Elbow au coude, noeud Shoulder a l'epaule) et note de quoi le poser.
func _add_arm(key: String, pose_name: String, vest: int, parent: Node3D) -> Node3D:
	_arms.erase(key)
	var packed := SoldierView.scene("arm_%s_%s" % [pose_name, String(Defs.VEST_PARTS[vest]).to_lower()])
	if packed == null:
		return null
	var arm: Node3D = packed.instantiate()
	parent.add_child(arm)
	var sk := arm.find_child("Skeleton3D", true, false) as Skeleton3D
	var shoulder := arm.get_node_or_null("Shoulder") as Node3D
	if sk and shoulder and sk.find_bone("Forearm") >= 0 and sk.find_bone("Elbow") >= 0:
		_arms[key] = {"node": arm, "skeleton": sk, "forearm": sk.find_bone("Forearm"), "elbow": sk.find_bone("Elbow"),
			"shoulder": shoulder.position}
	return arm


## Place a l'ecran d'un point regle pour le champ de BattleOfDuty (70 degres) : ses ecarts a l'axe
## du regard sont ramenes au champ choisi dans les options, pour qu'il tombe au meme endroit de
## l'image (sinon, a champ plus serre, les poignees et le couteau sortent par le bas de l'ecran).
func _on_screen(point: Vector3) -> Vector3:
	var k := tan(deg_to_rad(float(Game.options["fov"]) * 0.5)) / tan(deg_to_rad(REFERENCE_FOV * 0.5))
	return Vector3(point.x * k, point.y * k, point.z)


static func _no_shadows(root: Node) -> void:
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _arc(from: Vector3, to: Vector3) -> Basis:
	if from.dot(to) < -0.9999:
		return Basis.IDENTITY
	return Basis(Quaternion(from, to))


static func _about(point: Vector3, rotation: Basis) -> Transform3D:
	return Transform3D(rotation, point - rotation * point)


## Coude d'une chaine a deux os : poignet, epaule, longueurs de l'avant-bras et du haut du bras ; plie
## du cote de `pole`, ramene a `max_angle` au plus de `hint` (direction ou le coude peut pointer).
static func _solve_elbow(wrist: Vector3, shoulder: Vector3, fore: float, upper: float, pole: Vector3, hint: Vector3, max_angle: float) -> Vector3:
	var d := shoulder - wrist
	var dist := clampf(d.length(), absf(fore - upper) + 0.0001, fore + upper - 0.0001)
	var axis := d.normalized()
	var a := (fore * fore - upper * upper + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(0.0, fore * fore - a * a))
	var side := pole - wrist
	side -= axis * side.dot(axis)
	var along := hint - axis * hint.dot(axis)
	along = along.normalized() if along.length() > 0.00001 else axis.cross(Vector3(0, 0, 1)).normalized()
	side = side.normalized() if side.length() > 0.00001 else along
	# Angle du cote autour de l'axe poignet-epaule, compte depuis `along`. Au-dela du cone, il
	# revient vers le centre a mesure que le cote s'en eloigne (pas de saut d'un bord a l'autre).
	var ortho := axis.cross(along).normalized()
	var angle := atan2(side.dot(ortho), side.dot(along))
	if absf(angle) > max_angle:
		angle = signf(angle) * max_angle * (PI - absf(angle)) / (PI - max_angle)
	return wrist + axis * a + (along * cos(angle) + ortho * sin(angle)) * h


## Pose un bras de la vue : la main reste ou l'arme la met ; le coude est resolu entre le poignet et
## l'epaule `shoulder` (repere de la camera), plie vers le bas et le dehors, au plus pres du
## prolongement de l'avant-bras du modele ; le haut du bras tourne autour du coude pour viser
## l'epaule. `hand_follow` > 0 : la main tourne aussi sur sa prise pour suivre l'avant-bras (course).
func _pose_arm(key: String, elbow: Vector3, shoulder: Vector3, elbow_shift := Vector3.ZERO, hand_follow := 0.0) -> void:
	if not _arms.has(key):
		return
	var entry: Dictionary = _arms[key]
	var arm: Node3D = entry["node"]
	var sk: Skeleton3D = entry["skeleton"]
	var rest_forearm := sk.get_bone_rest(entry["forearm"])
	var rest_elbow := sk.get_bone_rest(entry["elbow"])
	var to_camera := camera.global_transform.affine_inverse()
	var placed := to_camera * arm.global_transform      # modele du bras -> camera
	var target := elbow
	var wrist := Vector3.ZERO
	var mesh_elbow := Vector3.ZERO
	var mesh_shoulder := Vector3.ZERO
	var mesh_dir := Vector3.ZERO
	for attempt in 2:
		wrist = placed * rest_forearm.origin
		mesh_elbow = placed * rest_elbow.origin
		mesh_shoulder = placed * (entry["shoulder"] as Vector3)
		mesh_dir = (mesh_elbow - wrist).normalized()
		var hint := Vector3(-0.4 if shoulder.x < 0.0 else 0.4, -1.0, 0.0).normalized()
		target = _solve_elbow(wrist, shoulder, mesh_elbow.distance_to(wrist), mesh_shoulder.distance_to(mesh_elbow), mesh_elbow, hint,
			ELBOW_CONE) + elbow_shift
		if attempt == 1 or hand_follow <= 0.0:
			break
		# Main reorientee : toute la main tourne autour de son point de prise, d'une part de l'angle
		# entre l'avant-bras du modele et celui que vise le coude ; le bras est resolu ensuite.
		var want := (target - wrist).normalized()
		var cos_angle := clampf(mesh_dir.dot(want), -1.0, 1.0)
		var across := want - mesh_dir * cos_angle
		if across.length() <= 0.0001:
			break
		var turn := acos(cos_angle) * minf(hand_follow, 1.0)
		var dir := mesh_dir * cos(turn) + across.normalized() * sin(turn)
		placed = _about(placed.origin, _arc(mesh_dir, dir)) * placed
		arm.global_transform = camera.global_transform * placed
	var want_dir := (target - wrist).normalized()
	var c := clampf(mesh_dir.dot(want_dir), -1.0, 1.0)
	if acos(c) > MAX_WRIST_BEND:
		# Flexion bornee : direction visee ramenee a MAX_WRIST_BEND de celle du modele, dans le meme plan.
		var side := (want_dir - mesh_dir * c).normalized()
		want_dir = mesh_dir * cos(MAX_WRIST_BEND) + side * sin(MAX_WRIST_BEND)
	var bend := _about(wrist, _arc(mesh_dir, want_dir))
	var moved_elbow := bend * mesh_elbow
	var upper_dir := (bend * mesh_shoulder - moved_elbow).normalized()
	var upper_bend := _about(moved_elbow, _arc(upper_dir, (shoulder - moved_elbow).normalized())) * bend
	var back := placed.affine_inverse()
	sk.set_bone_global_pose(entry["forearm"], (back * bend * placed * rest_forearm).orthonormalized())
	sk.set_bone_global_pose(entry["elbow"], (back * upper_bend * placed * rest_elbow).orthonormalized())


func _build_view_model(weapon: int, vest: int) -> void:
	for child in _view_model.get_children():
		child.queue_free()
	_weapon_node = null
	_magazine_part = null
	_magazine_loose = null
	_arms.erase("grip")
	_arms.erase("support")
	if not Defs.WEAPON_MODELS.has(weapon):
		return
	var info: Dictionary = Defs.WEAPON_MODELS[weapon]
	var packed := SoldierView.scene(String(info["file"]) + "_fp")
	if packed == null:
		packed = SoldierView.scene(info["file"])
	if packed == null:
		return
	_weapon_node = Node3D.new()
	_weapon_node.basis = WorldView.GUN_AXES      # canon du fichier (+X) vers l'avant (-Z)
	_view_model.add_child(_weapon_node)
	var model: Node3D = packed.instantiate()
	_weapon_node.add_child(model)
	if weapon == Defs.W_SAP9SD:
		SoldierView.add_suppressor(model)
	# Chargeur amovible : piece "Magazine" de l'arme, et sa copie libre qui suit la main gauche.
	var extra: Dictionary = SoldierPose.EXTRA.get(weapon, {})
	var loose := SoldierView.scene(extra["magazine_file"]) if extra.get("magazine_file", "") != "" else null
	var part := model.get_node_or_null("Part_Magazine") as Node3D
	if loose and part:
		_magazine_part = part
		_magazine_loose = loose.instantiate()
		_magazine_loose.visible = false
		_weapon_node.add_child(_magazine_loose)
	# Bras : la main droite sur la poignee, la gauche sous le garde-main ou fermee sur la poignee
	# avant ; celle du pistolet ne vient qu'au rechargement.
	_add_arm("grip", "pistol" if Defs.is_pistol(weapon) else "grip", vest, _weapon_node)
	var kind := String(info["support_arm"])
	if kind == "" and _magazine_loose:
		kind = "fist"
	if kind != "":
		_add_arm("support", kind, vest, _weapon_node)
	_no_shadows(_view_model)


func _update_view_model(me: PlayerState, weapon: int, dt: float) -> void:
	# Horloges des gestes.
	_time += dt
	if me.melee_counter != _melee_seen and not me.in_vehicle() and not me.on_ladder:
		_knife_left = SoldierPose.KNIFE_TIME
	else:
		_knife_left = maxf(0.0, _knife_left - dt) if not me.on_ladder else 0.0
	_melee_seen = me.melee_counter
	_reload_blend = move_toward(_reload_blend, 1.0 if me.reload_timer > 0.15 else 0.0, dt / 0.2)
	var left := _reload_left - dt
	_reload_left = me.reload_timer if me.reload_timer <= 0.0 or absf(left - me.reload_timer) > 0.1 else maxf(0.0, left)
	var sprinting := (me.sprinting or me.on_ladder) and not me.in_vehicle() and me.reload_timer <= 0.15
	_sprint_blend = move_toward(_sprint_blend, 1.0 if sprinting else 0.0, dt / (0.22 if sprinting else 0.12))
	if _kick >= 1.0:
		_sprint_blend = minf(_sprint_blend, 0.3)
	_ladder = move_toward(_ladder, 1.0 if me.on_ladder and not me.in_vehicle() else 0.0, dt / 0.5)
	var ground_speed := Vector2(me.vel.x, me.vel.z).length()
	_stride = fmod(_stride + ground_speed * dt / (2.4 if me.sprinting else 1.75) * PI, TAU)

	var mounted := me.in_vehicle() and weapon >= Defs.W_JEEP_GUN
	_update_mounted(me, weapon, mounted and first_person)
	# Coup de couteau : l'arme plonge hors de l'ecran, la main droite la lache et frappe ; la main
	# gauche reste sur l'arme. A l'echelle : l'arme est poussee vers le bas, hors de l'ecran.
	var knife_time := SoldierPose.KNIFE_TIME - _knife_left if _knife_left > 0.0 else -1.0
	var stroke := SoldierPose.knife_stroke(knife_time)
	_update_knife(me, stroke, first_person and stroke.y > 0.0 and not me.in_vehicle())
	# Echelle : premiere moitie du fondu, l'arme est poussee hors de l'ecran ; seconde moitie, les
	# mains montent aux barreaux.
	_update_ladder_hands(me, smoothstep(0.0, 1.0, clampf(_ladder * 2.0 - 1.0, 0.0, 1.0)) if first_person else 0.0)
	var away := maxf(smoothstep(0.0, 1.0, clampf(_ladder * 2.0, 0.0, 1.0)), stroke.x)

	var held := weapon == me.active_weapon()      # pas a l'arme montee, ni au volant
	if me.in_vehicle():
		var seats: Array = game.world.vehicles[me.vehicle].def()["seats"]
		held = held and bool(seats[mini(me.seat, seats.size() - 1)]["own_weapon"])
	var scoped := weapon == Defs.W_SNIPER and me.aim_progress > 0.9
	_view_model.visible = first_person and held and not scoped and away < 1.0
	if not _view_model.visible:
		return
	var key := "%d/%d" % [weapon, me.vest()]
	if key != _shown:
		_shown = key
		_build_view_model(weapon, me.vest())
	if _weapon_node == null:
		return
	var info: Dictionary = Defs.WEAPON_MODELS[weapon]
	var extra: Dictionary = SoldierPose.EXTRA.get(weapon, {})
	var def := Defs.weapon(weapon)
	# Point du fichier (canon +X, haut +Y, droite +Z) vers le repere de la camera (-Z devant).
	var grip: Vector3 = info["grip"]
	var sight: Vector3 = info["sight"]
	var hip := HIP + (info["hip"] as Vector3) - Vector3(grip.z, grip.y, -grip.x)
	var ads := Vector3(-sight.z, -sight.y, -float(info["sight_distance"]) + sight.x)
	var aim := smoothstep(0.0, 1.0, me.aim_progress)
	var reload := smoothstep(0.0, 1.0, _reload_blend)
	var total: float = def["reload"]
	var progress := 1.0 - minf(1.0, _reload_left / total) if me.reload_timer > 0.0 and _reload_left > 0.0 and total > 0.0 else 0.0
	var g := SoldierPose.reload_gesture(weapon, progress)
	# Recul visible de l'arme : plus ample pour les armes puissantes.
	var kick := _kick * clampf(0.7 + 0.22 * float(def["recoil"]), 0.7, 1.6)
	# Course : le fusil est porte en travers ; le pistolet, tenu d'une main, balance avec le bras.
	var running := smoothstep(0.0, 1.0, _sprint_blend)
	var sidearm := Defs.is_pistol(weapon)
	var sprint := 0.0 if sidearm else running
	var pistol_run := running if sidearm else 0.0
	# Balancement de la marche, presque nul en visee ; la course a le sien : l'arme, plus basse et
	# plus pres, suit les bras a chaque foulee.
	var speed := 0.0 if me.in_vehicle() else minf(1.0, ground_speed / Defs.WALK_SPEED)
	var sway := speed * (1.0 - 0.85 * aim) * (1.0 - running)
	var swing := sin(_stride)
	var bob := Vector3(sin(_time * 9.0) * 0.012 * sway, absf(cos(_time * 9.0)) * 0.01 * sway, 0.0)
	bob += (Vector3(-0.04, -0.03, 0.07) + Vector3(0.035 * swing, -0.022 * cos(2.0 * _stride), -0.025 * swing)) * sprint
	var lowered := minf(0.3, me.equip_timer * 0.4) if me.equip_timer > 0.0 else 0.0
	# Rechargement : l'arme remonte vers le centre, inclinee pour presenter le chargeur a la main
	# gauche ; elle cede quand on arrache le chargeur et sursaute quand le neuf s'enclenche.
	var pos := hip.lerp(ads, aim) + bob + Vector3(-0.05, 0.03, 0.03) * reload
	pos.y -= lowered + 0.012 * g[SoldierPose.G_PULL] - 0.01 * g[SoldierPose.G_SEAT]
	pos.z += (0.045 - 0.025 * aim) * kick
	pos = pos.lerp(Vector3(0.17, -0.31, -0.3) + Vector3(-0.04, 0.11, -0.12) * swing, pistol_run)
	pos += Vector3(0.02, -0.55, 0.08) * away
	# En courant, canon bascule vers la gauche et vers le sol, couche sur le flanc.
	var turn := (0.3 + 0.08 * swing) * sprint + 0.15 * reload + (0.12 + 0.06 * swing) * pistol_run
	var pitch_up := (0.07 - 0.05 * aim) * kick - (0.18 + 0.04 * cos(2.0 * _stride)) * sprint + 0.1 * reload \
		- 0.04 * g[SoldierPose.G_PULL] + 0.05 * g[SoldierPose.G_SEAT] + (0.1 + 0.3 * swing) * pistol_run - 0.9 * away
	var roll := -0.45 * reload + (0.3 + 0.07 * swing) * sprint + 0.15 * pistol_run
	_view_model.transform = Transform3D(_view_turn(turn) * _view_tilt(pitch_up, roll), pos)

	# Main gauche : arme -> chargeur -> ceinture (hors champ, en bas a gauche) et retour ; le
	# chargeur sorti la suit.
	var magazine: Vector3 = extra.get("magazine", Vector3.ZERO)
	var at: Vector3 = extra.get("support", info["support"])
	at = at.lerp(magazine, g[SoldierPose.G_TO_MAGAZINE]).lerp(magazine + Vector3(-0.12, -0.4, -0.15), g[SoldierPose.G_TO_POUCH])
	at.y -= 0.08 * g[SoldierPose.G_SLIDE]
	var loose := g[SoldierPose.G_MAGAZINE_OUT] > 0.5 and _magazine_loose != null
	if _magazine_part:
		_magazine_part.visible = not loose
		_magazine_loose.visible = loose
		_magazine_loose.position = at - magazine
	at.y += 0.015 * g[SoldierPose.G_SEAT]
	var elbow_right := ELBOW_RIGHT.lerp(ELBOW_RIGHT_AIM, aim)
	var elbow_left := ELBOW_LEFT.lerp(ELBOW_LEFT_AIM, aim)
	if _arms.has("grip"):
		var arm: Node3D = _arms["grip"]["node"]
		arm.visible = knife_time < 0.0      # sinon la main droite tient le couteau
		arm.transform = Transform3D(Basis.IDENTITY, grip)
		_pose_arm("grip", elbow_right, SHOULDER_RIGHT, Vector3.ZERO, sprint)
	if _arms.has("support"):
		var arm: Node3D = _arms["support"]["node"]
		var kind := String(info["support_arm"])
		var to_magazine := maxf(g[SoldierPose.G_TO_MAGAZINE], g[SoldierPose.G_TO_POUCH])
		arm.visible = kind != "" or to_magazine > 0.0
		if kind == "support":
			# Au chargeur et a la ceinture, la main tourne sur son avant-bras, paume vers le haut.
			var turned := Basis(SUPPORT_FOREARM_AXIS.normalized(), SUPPORT_RELOAD_ROLL * smoothstep(0.0, 1.0, to_magazine))
			arm.transform = Transform3D(turned, at)
			_pose_arm("support", elbow_left, SHOULDER_LEFT, Vector3.ZERO, sprint)
		else:
			# Poing gauche : le poing droit en miroir (z -> -z), redresse sur une poignee verticale ;
			# le bras part en diagonale vers le bas a gauche.
			var yaw := FOREGRIP_ARM_YAW if kind == "fist" else 0.0
			var tilt := float(extra.get("tilt", 0.0)) if kind == "fist" else 0.0
			arm.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(1, 1, -1)) * Basis(Vector3(0, 0, 1), tilt), at)
			_pose_arm("support", elbow_left, SHOULDER_LEFT_GRIP, ELBOW_SHIFT_LEFT_GRIP, sprint)


## Coup de couteau : le poing droit monte du bas a droite, couteau en garde (lame relevee, tournee
## vers le centre), frappe devant d'un coup sec (lame couchee vers l'avant), puis redescend.
func _update_knife(me: PlayerState, stroke: Vector3, shown: bool) -> void:
	if not shown:
		if _knife_rig:
			_knife_rig.visible = false
		return
	var key := "knife/%d" % me.vest()
	if _knife_rig == null or _knife_rig.get_meta("key", "") != key:
		if _knife_rig:
			_knife_rig.queue_free()
		_knife_rig = Node3D.new()
		_knife_rig.set_meta("key", key)
		camera.add_child(_knife_rig)
		_add_arm("knife", "fist", me.vest(), _knife_rig)
		var knife := SoldierView.scene("knife")
		if knife:
			var blade: Node3D = knife.instantiate()
			blade.transform = SoldierPose.knife_in_hand(SoldierPose.KNIFE_SCALE)
			_knife_rig.add_child(blade)
		_no_shadows(_knife_rig)
	_knife_rig.visible = true
	var hand := _on_screen(KNIFE_HIDDEN.lerp(KNIFE_GUARD.lerp(KNIFE_STRIKE, stroke.z), stroke.y))
	var axes := _view_turn(0.2 - 0.1 * stroke.z) * _view_tilt(0.1 - 0.45 * stroke.z - 0.8 * (1.0 - stroke.y), 0.1 + 0.25 * stroke.z)
	_knife_rig.transform = Transform3D(axes * WorldView.GUN_AXES, hand)
	_pose_arm("knife", ELBOW_RIGHT.lerp(KNIFE_ELBOW_STRIKE, stroke.z), SHOULDER_RIGHT)


## Mains du grimpeur sur les barreaux de l'echelle la plus proche ; `hands` : 0 sous l'ecran, 1 en place.
func _update_ladder_hands(me: PlayerState, hands: float) -> void:
	var ladder := {}
	if hands > 0.0:
		var best := 0.8
		for l: Dictionary in game.world.map.ladders:
			var low: Vector3 = l["min"]
			var high: Vector3 = l["max"]
			if me.view_pos.y < low.y - 1.0 or me.view_pos.y > high.y + 0.5:
				continue
			var d := Vector2(maxf(0.0, absf(me.view_pos.x - (low.x + high.x) * 0.5) - (high.x - low.x) * 0.5),
				maxf(0.0, absf(me.view_pos.z - (low.z + high.z) * 0.5) - (high.z - low.z) * 0.5)).length()
			if d < best:
				best = d
				ladder = l
	if ladder.is_empty():
		if _ladder_rig:
			_ladder_rig.visible = false
		return
	var key := "ladder/%d" % me.vest()
	if _ladder_rig == null or _ladder_rig.get_meta("key", "") != key:
		if _ladder_rig:
			_ladder_rig.queue_free()
		_ladder_rig = Node3D.new()
		_ladder_rig.set_meta("key", key)
		camera.add_child(_ladder_rig)
		_add_arm("ladder_0", "grip", me.vest(), _ladder_rig)
		_add_arm("ladder_1", "grip", me.vest(), _ladder_rig)
		_no_shadows(_ladder_rig)
	_ladder_rig.visible = true
	var low: Vector3 = ladder["min"]
	var high: Vector3 = ladder["max"]
	var out: Vector3 = ladder["normal"]      # du support vers le grimpeur
	var depth := absf(out.x) * (high.x - low.x) * 0.5 + absf(out.z) * (high.z - low.z) * 0.5
	var foot := Vector3((low.x + high.x) * 0.5, low.y, (low.z + high.z) * 0.5) - out * depth + out * RUNG_OUT
	var across := (-out).cross(Vector3.UP)      # droite du grimpeur, face a l'echelle
	var top_rung := floorf((high.y - low.y + 0.9) / RUNG_STEP)
	var frame := Basis(across, Vector3.UP, out)
	# Main de la poignee (canon +X, poignee -Y, dos de la main droite vers +Z) tournee pour que la
	# poignee soit le barreau, l'avant-bras vers le bas et le dos de la main vers le grimpeur.
	var grip := Basis(Vector3.RIGHT, RUNG_HAND_PITCH) * Basis(Vector3(0, 1, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1))
	var to_camera := camera.global_basis.inverse()
	var eye := (camera.global_position.y - low.y) / RUNG_STEP      # hauteur de l'oeil, en barreaux
	for i in 2:
		var arm_key := "ladder_%d" % i
		if not _arms.has(arm_key):
			continue
		var side := 1.0 if i == 0 else -1.0
		var u := (eye + float(i)) * 0.5
		var f := u - floorf(u)
		var held := 2.0 * floorf(u) - float(i) + HAND_RUNGS_ABOVE
		var rung_low := foot + Vector3(0, clampf(held, 1.0, top_rung) * RUNG_STEP, 0) + across * (HAND_SPREAD * side)
		var rung_high := foot + Vector3(0, clampf(held + 2.0, 1.0, top_rung) * RUNG_STEP, 0) + across * (HAND_SPREAD * side)
		var at := rung_low
		if f > HAND_GRIP_SHARE:      # la main lache, s'ecarte du barreau et va prendre celui deux crans plus haut
			var e := smoothstep(0.0, 1.0, (f - HAND_GRIP_SHARE) / (1.0 - HAND_GRIP_SHARE))
			at = rung_low.lerp(rung_high, e) + out * (HAND_RELEASE * sin(PI * e))
		at.y -= RUNG_HAND_DROP
		var view := to_camera * (at - camera.global_position) + Vector3(0.0, -0.55, 0.1) * (1.0 - hands)      # montent du bas de l'ecran
		var mirrored := frame * Basis.from_scale(Vector3(side, 1, 1))
		(_arms[arm_key]["node"] as Node3D).transform = Transform3D(to_camera * mirrored * grip, view)
		_pose_arm(arm_key, to_camera * (mirrored * Vector3(CLIMB_ELBOW.x, CLIMB_ELBOW.y, -CLIMB_ELBOW.z)),
			to_camera * (mirrored * Vector3(CLIMB_SHOULDER.x, CLIMB_SHOULDER.y, -CLIMB_SHOULDER.z)))


## Poste de tir : l'arme montee sous l'oeil, dans l'axe du regard, une main sur chaque poignee de
## beche ; elle tremble et recule pendant le tir. (L'arme du vehicule est alors cachee : WorldView.)
func _update_mounted(me: PlayerState, weapon: int, shown: bool) -> void:
	if not shown:
		if _mounted:
			_mounted.visible = false
		return
	var heli := weapon == Defs.W_HELI_GUN
	var key := "%d/%d" % [weapon, me.vest()]
	if _mounted == null or _mounted_key != key:
		if _mounted:
			_mounted.queue_free()
		_mounted_key = key
		_mounted = Node3D.new()
		_mounted.basis = WorldView.GUN_AXES
		camera.add_child(_mounted)
		_barrels = null
		var gun := SoldierView.scene("minigun" if heli else "mounted_mg")
		if gun:
			_mounted.add_child(gun.instantiate())
		var barrels := SoldierView.scene("minigun_barrels") if heli else null
		if barrels:
			_barrels = Node3D.new()
			_barrels.position = WorldView.MINIGUN_BARRELS
			_mounted.add_child(_barrels)
			_barrels.add_child(barrels.instantiate())
		var grip := WorldView.MINIGUN_GRIP if heli else WorldView.MOUNTED_MG_GRIP
		var tilt := Basis(Vector3(0, 0, 1), SPADE_GRIP_TILT)
		var right := _add_arm("mount_right", "grip", me.vest(), _mounted)
		if right:
			right.transform = Transform3D(tilt, grip)
		var left_arm := _add_arm("mount_left", "fist", me.vest(), _mounted)
		if left_arm:
			left_arm.transform = Transform3D(Basis.from_scale(Vector3(1, 1, -1)) * tilt, Vector3(grip.x, grip.y, -grip.z))
		_no_shadows(_mounted)
	_mounted.visible = true
	_mounted.position = _on_screen(MOUNTED_VIEW_HELI if heli else MOUNTED_VIEW_JEEP) \
		+ Vector3(sin(_time * 71.0) * 0.004, sin(_time * 53.0) * 0.004, 0.025) * _kick
	if _barrels and game.view:
		_barrels.rotation.x = game.view.barrel_spin(me.vehicle)
	var aim := smoothstep(0.0, 1.0, me.aim_progress)
	_pose_arm("mount_right", ELBOW_RIGHT.lerp(ELBOW_RIGHT_AIM, aim), SHOULDER_RIGHT)
	_pose_arm("mount_left", ELBOW_LEFT.lerp(ELBOW_LEFT_AIM, aim), SHOULDER_LEFT_GRIP, ELBOW_SHIFT_LEFT_GRIP)
	_mounted_muzzle = _mounted.global_transform * (WorldView.MINIGUN_MUZZLE if heli else WorldView.MOUNTED_MG_MUZZLE)


## Bouche de l'arme affichee (depart des traceurs et de l'eclair).
func muzzle_world() -> Vector3:
	var me := game.me()
	if me and _mounted and _mounted.visible:
		return _mounted_muzzle
	if me and _weapon_node and _view_model.visible and Defs.WEAPON_MODELS.has(me.active_weapon()):
		return _weapon_node.global_transform * (Defs.WEAPON_MODELS[me.active_weapon()]["muzzle"] as Vector3)
	return camera.global_position - camera.global_basis.z * 0.6 - camera.global_basis.y * 0.12
