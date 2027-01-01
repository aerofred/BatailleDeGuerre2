class_name SoldierPose
extends SkeletonModifier3D
## Tenue de l'arme en vue exterieure, par-dessus l'animation : posture du buste, bras poses sur
## l'arme par cinematique inverse, poignets orientes comme la main sur la poignee, puis place de
## l'arme, du chargeur sorti et du couteau. Porte de BattleOfDuty (render/WorldRenderer.cpp,
## drawSoldierModel) : memes reperes, memes valeurs, meme ordre.
##
## Reperes : celui du squelette (+x a gauche du soldat, +y en haut, +z devant) ; le "repere du
## corps" est le meme en metres vrais (le modele accroupi est tasse en hauteur de `squash`, pas
## l'arme). Les armes ont le canon en +X, le haut en +Y, la droite en +Z.

enum { SUPPORT_NONE, SUPPORT_HANDGUARD, SUPPORT_GRIP }
enum { G_TO_MAGAZINE, G_TO_POUCH, G_PULL, G_SLIDE, G_SEAT, G_MAGAZINE_OUT }

# Main droite et main gauche : axes (le long de la main, sortant de la paume) au repere de l'os du
# poignet ; main sur la poignee au repere des armes ; boucle des doigts.
const RIGHT_A := Vector3(-0.6088, -0.2032, 0.7669)
const RIGHT_P := Vector3(-0.7296, -0.2361, -0.6418)
const LEFT_A := Vector3(-0.5991, -0.3988, 0.6943)
const LEFT_P := Vector3(-0.1405, 0.9061, 0.3991)
const GRIP_A := Vector3(0.9567, 0.21, -0.2017)
const GRIP_P := Vector3(-0.211, 0.0226, -0.9772)
const LOOP := Vector3(0.085, 0.0339, 0.0)
const WEAPON_SCALE := 0.85
# Fusils : poignet droit et coude depuis le buste, poignet gauche sans point d'appui, coude gauche.
const RIFLE_GRIP := Vector3(-0.24, -0.109, 0.115)
const RIFLE_ELBOW := Vector3(-0.6, -1.0, 0.3)
const RIFLE_SUPPORT_WRIST := Vector3(-0.08, -0.06, 0.37)
const RIFLE_SUPPORT_ELBOW := Vector3(0.3, -1.0, 0.0)
const SUPPORT_WRIST_FROM_PALM := Vector3(0.075, 0.02, -0.1)
const STANCE_TWIST := 0.2618
const STANCE_SHOULDERS := 0.4363
const FRONT_FOOT := 0.16
const BACK_FOOT := 0.08
const STANCE_DROP := 0.02
const CARRY_ELBOW := Vector3(-0.3, -1.0, -0.5)
# Rechargement : chargeur devant le buste, puis poche a la ceinture (depuis l'os du buste).
const MAGAZINE_AT := Vector3(-0.03, -0.14, 0.28)
const POUCH := Vector3(0.14, -0.36, 0.12)
# Lance-roquettes epaule : oeil droit depuis l'os de la tete, de l'oeil au viseur, poignets au
# repere du fichier (modele en miroir : z vers la gauche), prise de la main droite pres du buste.
const RIGHT_EYE_FROM_HEAD := Vector3(-0.032, -0.005, 0.14)
const EYE_TO_ROCKET_SIGHT := 0.1
const ROCKET_SUPPORT_WRIST := Vector3(0.29, 0.0, 0.03)
const ROCKET_GRIP_WRIST := Vector3(-0.02, 0.16, 0.0)
const ROCKET_HAND_WRIST := Vector3(-0.11, -0.055, 0.19)
const ROCKET_HAND_ELBOW := Vector3(0.2, -1.0, -0.1)
const ROCKET_ELBOW := Vector3(-1.0, -0.5, -0.3)
# Coup de couteau : poignet droit depuis le buste, en garde puis au bout de la frappe ; coude.
const KNIFE_GUARD := Vector3(-0.2, -0.1, 0.25)
const KNIFE_STRIKE := Vector3(-0.06, 0.02, 0.55)
const KNIFE_ELBOW := Vector3(-1.0, -0.6, -0.3)
const KNIFE_TIME := 0.55
const KNIFE_LEAN := 0.3
const KNIFE_IN_FIST := Vector3(0.0, -0.01, 0.0)
const KNIFE_SCALE := 0.3 / 0.3216          # knife.glb ramene a 30 cm (vue subjective ; x 0,85 sur le soldat)
# Arme de poing (longueurs de bras, depuis l'epaule droite).
const PISTOL_ELBOW_OUT := 0.08
const PISTOL_FOREARM_DOWN := 1.0
const PISTOL_AIM := Vector3(0.27, 0.22, 0.85)
const PISTOL_AIM_ELBOW := Vector3(-1.0, -0.6, 0.0)
const PISTOL_SUPPORT := Vector3(0.13, -0.06, -0.04)
const PISTOL_RELOAD_SUPPORT := Vector3(0.1, -0.16, 0.02)
const ARM_PITCH_UP := 1.1
const ARM_PITCH_DOWN := 0.6
const ARM_PITCH_DOWN_SCALE := 0.6
# A l'echelle, arme principale en bandouliere : centre et canon au repere de l'os du buste.
const SLUNG_CENTER := Vector3(0.0, -0.12, -0.24)
const SLUNG_BARREL := Vector3(0.6, 0.8, 0.0)
# Tireur de la jeep : coudes vers le bas et le dehors.
const GUNNER_ELBOW_RIGHT := Vector3(-0.5, -1.0, -0.2)
const GUNNER_ELBOW_LEFT := Vector3(0.5, -1.0, -0.2)

## Ce que Defs.WEAPON_MODELS ne donne pas (WorldRenderer.cpp, weaponModelInfo) : ou la main gauche
## engage les munitions, chargeur amovible, redressement du poing sur une poignee avant verticale,
## poignee de la vue exterieure quand elle differe, et point d'appui de la main gauche sous un
## garde-main (celui de BattleOfDuty, deja 2 cm sous le bas du garde-main ; Defs le met 2 cm plus bas encore).
const EXTRA := {
	Defs.W_LMG: {"magazine": Vector3(0.185, -0.180, 0), "magazine_file": "lmg7_magazine", "tilt": 0.0,
		"support": Vector3(0.341, -0.002, 0)},
	Defs.W_HMG: {"magazine": Vector3(0.195, -0.188, 0), "magazine_file": "hmg50_magazine", "tilt": -0.2},
	Defs.W_SNIPER: {"magazine": Vector3(0.137, -0.108, 0), "magazine_file": "sr338_magazine", "tilt": 0.0,
		"support": Vector3(0.413, -0.009, 0)},
	Defs.W_ROCKET: {"magazine": Vector3(0.671, 0.012, 0), "magazine_file": "", "tilt": -0.2},
	Defs.W_SHOTGUN: {"magazine": Vector3(0.215, 0.012, 0), "magazine_file": "", "tilt": 0.0,
		"support": Vector3(0.505, -0.015, 0)},
	Defs.W_SAP9: {"magazine": Vector3(-0.035, -0.09, -0.03), "magazine_file": "pistol_magazine", "tilt": 0.0,
		"support": Vector3(-0.022, -0.036, -0.03), "grip": Vector3(-0.042, -0.022, 0)},
	Defs.W_SAP9SD: {"magazine": Vector3(-0.035, -0.09, -0.03), "magazine_file": "pistol_magazine", "tilt": 0.0,
		"support": Vector3(-0.022, -0.036, -0.03), "grip": Vector3(-0.042, -0.022, 0)},
}

# --- Entrees : SoldierView les regle a chaque image -------------------------------------------
var weapon := -1                          # arme montree (Defs.W_*), -1 : aucune
var on_foot := false                      # vivant, hors vehicule : les bras tiennent l'arme
var climbing := false                     # a l'echelle : arme en bandouliere, mains aux barreaux
var aim_forward := Vector3(0, 0, 1)       # visee et droite du tireur, au repere du corps
var aim_right := Vector3(-1, 0, 0)
var pitch := 0.0
var sprint := 0.0                         # 0 : arme pointee ; 1 : arme portee en courant
var aim := 0.0
var reload_blend := 0.0                   # arme de poing : main gauche sous l'arme
var reload := 0.0                         # avancement du rechargement (0 : aucun)
var knife := -1.0                         # temps ecoule du coup de couteau, < 0 : aucun
var squash := 1.0                         # tassement vertical du modele accroupi
var still := 0.0                          # poids des animations sur place (pieds en posture de tir)
var phase := 0.0                          # phase du clip en cours (balancement de l'arme portee)
var moving := 0.0                         # 0..1 : vitesse de marche
var gun_grips: Array[Vector3] = []        # poignets sur les poignees de l'arme montee (repere du corps)
var grip := Vector3.ZERO                  # poignee, point d'appui, chargeur (repere du fichier)
var support := Vector3.ZERO
var support_kind := SUPPORT_NONE
var support_tilt := 0.0
var magazine := Vector3.ZERO
var bounds_center := Vector3.ZERO         # milieu de l'arme (bandouliere)
## Sortie : hauteur du sommet du casque dans la pose courante, sans le tassement (0 : inconnue).
var head_top := 0.0
const HEAD_TOP := Vector3(0.0, 0.18, 0.1)  # point le plus haut du casque, au repere de l'os de la tete

# --- Noeuds places ici (enfants d'un noeud au repere du corps) ---------------------------------
var weapon_node: Node3D
var magazine_part: Node3D                 # piece "Magazine" de l'arme, cachee quand le chargeur est sorti
var magazine_node: Node3D                 # chargeur libre, qui suit la main gauche
var knife_node: Node3D

var _bones := {}
var _ready_bones := false
var _complete := false
var _left_hand_rest := Basis.IDENTITY


static func _frame(a: Vector3, p: Vector3) -> Basis:
	var x := a.normalized()
	var y := (p - x * p.dot(x)).normalized()
	return Basis(x, y, x.cross(y))


static func _ramp(t: float, from: float, to: float) -> float:
	return smoothstep(from, to, t)


static func _pulse(t: float, from: float, to: float) -> float:
	return sin(PI * (t - from) / (to - from)) if t > from and t < to else 0.0


## Geste de rechargement selon l'avancement (0 -> 1) : la main gauche va au chargeur
## (G_TO_MAGAZINE), l'arrache (G_PULL) et le sort du puits (G_SLIDE), en prend un neuf a la ceinture
## (G_TO_POUCH), l'engage (G_SEAT) puis revient. G_MAGAZINE_OUT : le chargeur suit la main.
## Le fusil a pompe glisse quatre cartouches une a une.
static func reload_gesture(p_weapon: int, t: float) -> PackedFloat32Array:
	var g := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	if t <= 0.0 or t >= 1.0:
		return g
	if p_weapon == Defs.W_SHOTGUN:
		var u := clampf((t - 0.1) / 0.76, 0.0, 1.0)
		var shell := fmod(u * 4.0, 1.0)
		g[G_TO_MAGAZINE] = _ramp(t, 0.0, 0.1) - _ramp(t, 0.88, 1.0)
		g[G_TO_POUCH] = 0.5 - 0.5 * cos(TAU * shell)
		g[G_SEAT] = _pulse(shell, 0.85, 1.0) if u < 1.0 else 0.0
		return g
	g[G_TO_MAGAZINE] = _ramp(t, 0.0, 0.14) - _ramp(t, 0.8, 0.95)
	g[G_PULL] = _pulse(t, 0.16, 0.26)
	g[G_SLIDE] = _ramp(t, 0.16, 0.24) - _ramp(t, 0.4, 0.52)
	g[G_TO_POUCH] = _ramp(t, 0.22, 0.4) - _ramp(t, 0.52, 0.7)
	g[G_SEAT] = _pulse(t, 0.68, 0.78)
	g[G_MAGAZINE_OUT] = 1.0 if t >= 0.16 and t < 0.7 else 0.0
	return g


## Coup de couteau au temps `t` : (x) l'arme tenue s'ecarte, (y) la main monte en garde, (z) frappe.
static func knife_stroke(t: float) -> Vector3:
	if t < 0.0 or t >= KNIFE_TIME:
		return Vector3.ZERO
	var out := clampf((t - 0.1) / 0.07, 0.0, 1.0)
	return Vector3(_ramp(t, 0.0, 0.12) - _ramp(t, 0.4, 0.55), _ramp(t, 0.0, 0.1) - _ramp(t, 0.3, 0.45),
		(1.0 - (1.0 - out) * (1.0 - out)) * (1.0 - _ramp(t, 0.24, 0.38)))


## Couteau dans le poing ferme, au repere des armes (origine : boucle des doigts) : le manche passe
## dans le poing, la lame sort au-dessus du pouce, couchee vers l'avant.
static func knife_in_hand(scale: float) -> Transform3D:
	var blade := Vector3(sin(KNIFE_LEAN), cos(KNIFE_LEAN), 0.0)
	var edge := Vector3(cos(KNIFE_LEAN), -sin(KNIFE_LEAN), 0.0)
	return Transform3D(Basis(edge, blade, Vector3(0, 0, 1)).scaled(Vector3.ONE * scale), KNIFE_IN_FIST)


func _find_bones(sk: Skeleton3D) -> void:
	_ready_bones = true
	_complete = true
	for bone: String in ["Root", "Spine", "Chest", "Neck", "Head", "Shoulder.L", "UpperArm.L", "LowerArm.L", "Wrist.L",
			"UpperArm.R", "LowerArm.R", "Wrist.R", "UpperLeg.L", "LowerLeg.L", "Foot.L", "UpperLeg.R", "LowerLeg.R", "Foot.R"]:
		_bones[bone] = sk.find_bone(bone)
		_complete = _complete and _bones[bone] >= 0
	if _complete:
		_left_hand_rest = sk.get_bone_rest(_bones["Wrist.L"]).basis


func _at(sk: Skeleton3D, bone: String) -> Vector3:
	return sk.get_bone_global_pose(_bones[bone]).origin


func _pose(sk: Skeleton3D, bone: String) -> Transform3D:
	return sk.get_bone_global_pose(_bones[bone])


func _orient(sk: Skeleton3D, bone: String, basis: Basis, weight := 1.0) -> void:
	var t := sk.get_bone_global_pose(_bones[bone])
	var want := basis.orthonormalized()
	t.basis = want if weight >= 1.0 else Basis(t.basis.get_rotation_quaternion().slerp(want.get_rotation_quaternion(), weight))
	sk.set_bone_global_pose(_bones[bone], t)


## Tourne un os (et ce qu'il porte) autour de la verticale.
func _turn(sk: Skeleton3D, bone: String, angle: float) -> void:
	var t := sk.get_bone_global_pose(_bones[bone])
	t.basis = Basis(Vector3.UP, angle) * t.basis
	sk.set_bone_global_pose(_bones[bone], t)


static func _arc(from: Vector3, to: Vector3) -> Basis:
	var u := from.normalized()
	var v := to.normalized()
	if u.dot(v) < -0.9999 or u.length_squared() < 0.5 or v.length_squared() < 0.5:
		return Basis.IDENTITY
	return Basis(Quaternion(u, v))


## Chaine a deux os : le bout (`wrist`) va a `target`, le coude (ou le genou) du cote de `pole`.
func _ik(sk: Skeleton3D, upper: String, lower: String, wrist: String, target: Vector3, pole: Vector3) -> void:
	var iu: int = _bones[upper]
	var il: int = _bones[lower]
	var iw: int = _bones[wrist]
	var s := sk.get_bone_global_pose(iu)
	var e := sk.get_bone_global_pose(il)
	var w := sk.get_bone_global_pose(iw)
	var a := s.origin.distance_to(e.origin)
	var b := e.origin.distance_to(w.origin)
	if a < 0.00001 or b < 0.00001:
		return
	var to := target - s.origin
	var dir := to.normalized() if to.length_squared() > 0.00000001 else (w.origin - s.origin).normalized()
	var d := clampf(to.length(), absf(a - b) + 0.0001, a + b - 0.0001)
	var along := (a * a + d * d - b * b) / (2.0 * d)
	var bend := pole - dir * pole.dot(dir)
	if bend.length_squared() < 0.000001:
		bend = dir.cross(Vector3.RIGHT)
	bend = bend.normalized()
	var elbow := s.origin + dir * along + bend * sqrt(maxf(0.0, a * a - along * along))
	s.basis = _arc(e.origin - s.origin, elbow - s.origin) * s.basis
	sk.set_bone_global_pose(iu, s)
	e = sk.get_bone_global_pose(il)
	w = sk.get_bone_global_pose(iw)
	e.basis = _arc(w.origin - e.origin, s.origin + dir * d - e.origin) * e.basis
	sk.set_bone_global_pose(il, e)


# --- Repere du corps <-> repere du squelette (tassement) ---------------------------------------

func _to_skel(b: Vector3) -> Vector3:
	return Vector3(b.x, b.y / squash, b.z)


func _from_skel(s: Vector3) -> Vector3:
	return Vector3(s.x, s.y * squash, s.z)


## Axes d'une arme (colonnes : canon, haut, droite) qui pointe vers `forward`, la droite en `right`.
static func _axes(forward: Vector3, right: Vector3) -> Basis:
	return Basis(forward, right.cross(forward), right)


## Repere de la visee, releve de `lift` radians.
func _aim_axes(lift := 0.0) -> Basis:
	var forward := aim_forward
	if lift != 0.0:
		forward = aim_forward * cos(lift) + aim_right.cross(aim_forward) * sin(lift)
	return _axes(forward, aim_right)


## Repere de l'arme tenue : pointee la ou le soldat vise ; en courant, portee en travers du buste
## (fusils), tenue a l'horizontale (lance-roquettes) ou baissee vers le sol (arme de poing).
func _weapon_axes(rifle: bool, carry_dir: Vector3) -> Basis:
	if sprint <= 0.0:
		return _aim_axes()
	var carried := _from_skel(carry_dir).normalized()
	if not rifle:
		var down := 0.0 if weapon == Defs.W_ROCKET else -0.9
		carried = Vector3(0.0, sin(down), cos(down))
	var forward := aim_forward.lerp(carried, sprint).normalized()
	var side := forward.cross(Vector3.UP).normalized()
	var up := side.cross(forward)
	var cant := 0.35 * sprint if rifle else 0.0      # fusil couche sur le flanc
	return _axes(forward, side * cos(cant) + up * sin(cant))


## Orientation d'un poignet (repere du squelette) pour que la main, d'axes (`hand_a`, `hand_p`) au
## repere de son os, ait les axes (`a`, `p`) du repere des armes `axes`.
func _hand_basis(axes: Basis, a: Vector3, p: Vector3, hand_a: Vector3, hand_p: Vector3) -> Basis:
	var sa := _to_skel(axes * a).normalized()
	var sp := _to_skel(axes * p).normalized()
	sp = (sp - sa * sa.dot(sp)).normalized()
	return Basis(sa, sp, sa.cross(sp)) * _frame(hand_a, hand_p).inverse()


## Point du repere du fichier d'une arme vue en miroir (z vers la gauche), pointee la ou le soldat
## vise : decalage au repere du corps, a l'echelle des armes portees.
func _mirrored(q: Vector3) -> Vector3:
	return (aim_right * -q.z + aim_right.cross(aim_forward) * q.y + aim_forward * q.x) * WEAPON_SCALE


## Point de la main (coordonnees a, p, n) depuis le poignet, au repere des armes.
static func _hand_point(a: Vector3, p: Vector3, c: Vector3) -> Vector3:
	return a * c.x + p * c.y + a.cross(p) * c.z


## Referme la main droite sur la poignee, l'index sur la detente : oriente le poignet et renvoie
## le decalage du poignet a l'origine de l'arme (repere du corps).
func _grip_right_hand(sk: Skeleton3D, axes: Basis) -> Vector3:
	_orient(sk, "Wrist.R", _hand_basis(axes, GRIP_A, GRIP_P, RIGHT_A, RIGHT_P))
	return axes * (_hand_point(GRIP_A, GRIP_P, LOOP) - grip * WEAPON_SCALE)


func _process_modification_with_delta(_delta: float) -> void:
	var sk := get_skeleton()
	if sk == null:
		return
	if not _ready_bones:
		_find_bones(sk)
	if not _complete:
		return
	var rocket := weapon == Defs.W_ROCKET
	var primary := weapon in Defs.PRIMARY_WEAPONS
	var rifle := primary and not rocket
	var sidearm := Defs.is_pistol(weapon)
	var held := on_foot and not climbing

	# Course : l'arme portee balance au rythme de l'animation, les epaules tournent avec les jambes.
	var swing := sin(phase)
	var carry_turn := 0.15 * swing
	var carry_dir := Vector3(0.5 * cos(carry_turn) + 0.83 * sin(carry_turn), 0.25, 0.83 * cos(carry_turn) - 0.5 * sin(carry_turn)).normalized()

	# Posture des fusils : buste tourne, epaule gauche en avant (la ligne des epaules est amenee a
	# STANCE_SHOULDERS de la perpendiculaire a l'arme), la tete revient vers la cible. Le
	# lance-roquettes, cale sur l'oeil, garde le buste de face.
	var shoulder_gun := primary and held
	var twist := STANCE_TWIST * (1.0 - sprint) if shoulder_gun and rifle else 0.0
	var torso := Basis(Vector3.UP, -twist)
	if twist > 0.0:
		var across := _at(sk, "UpperArm.L") - _at(sk, "UpperArm.R")
		var turn := (STANCE_SHOULDERS - atan2(across.z, across.x)) * (1.0 - sprint)
		_turn(sk, "Spine", -turn)
		_turn(sk, "Neck", turn)
	# Arme de poing : les epaules sont remises de face (les clips, captures au fusil, les tournent).
	if held and sidearm:
		var across := _at(sk, "UpperArm.L") - _at(sk, "UpperArm.R")
		var square := atan2(across.z, across.x) * (1.0 - sprint)
		_turn(sk, "Spine", square)
		_turn(sk, "Neck", -square)
	# Debout a l'arret avec une arme d'epaule : pied gauche en avant, pied droit en arriere, a plat,
	# le bassin un peu abaisse pour que les jambes y arrivent.
	var step := minf(still, 1.0) if shoulder_gun else 0.0
	if step > 0.0:
		var left_foot := _pose(sk, "Foot.L")
		var right_foot := _pose(sk, "Foot.R")
		var root := _pose(sk, "Root")
		root.origin.y -= STANCE_DROP * step
		sk.set_bone_global_pose(_bones["Root"], root)
		_ik(sk, "UpperLeg.L", "LowerLeg.L", "Foot.L", left_foot.origin + Vector3(0, 0, FRONT_FOOT * step), Vector3(0, 0, 1))
		_orient(sk, "Foot.L", left_foot.basis)
		_ik(sk, "UpperLeg.R", "LowerLeg.R", "Foot.R", right_foot.origin - Vector3(0, 0, BACK_FOOT * step), Vector3(0, 0, 1))
		_orient(sk, "Foot.R", right_foot.basis)

	# Inclinaison du tir appliquee aux bras : rotation autour de l'epaule droite, bornee ; vers le
	# bas, reduite (les mains rentreraient dans les hanches), l'arme seule s'incline au-dela.
	var arm_pitch := minf(pitch, ARM_PITCH_UP) if pitch >= 0.0 else maxf(pitch * ARM_PITCH_DOWN_SCALE, -ARM_PITCH_DOWN)
	var pitched := Basis(Vector3.RIGHT, -arm_pitch)      # +z (devant) monte vers +y
	var chest := _at(sk, "Chest")
	var grip_shift := Vector3.ZERO      # du poignet droit a l'origine de l'arme (repere du corps)
	var magazine_out := false
	var magazine_shift := Vector3.ZERO  # deplacement de la main gauche depuis le chargeur en place

	if held and sidearm:
		# Bras droit : pistolet a la hanche (ou tendu en visee), le bras tourne autour de l'epaule
		# pour suivre l'inclinaison du tir ; en courant, il reprend l'animation (arme baissee).
		var shoulder := _at(sk, "UpperArm.R")
		var upper := shoulder.distance_to(_at(sk, "LowerArm.R"))
		var forearm := _at(sk, "LowerArm.R").distance_to(_at(sk, "Wrist.R"))
		var reach := upper + forearm
		var out := PISTOL_ELBOW_OUT * upper
		var hang := Vector3(-out, -sqrt(upper * upper - out * out), 0.0)
		var up := pitch >= 0.0
		var down := minf(-pitch, PISTOL_FOREARM_DOWN)
		var hip_elbow := shoulder + (pitched * hang if up else hang)
		var ahead := pitched * Vector3(0, 0, 1) if up else Vector3(0.0, -sin(down), cos(down))
		var hip := hip_elbow + ahead * forearm
		var target := hip.lerp(shoulder + pitched * PISTOL_AIM * reach, aim)
		var elbow := (hip_elbow - (shoulder + hip) * 0.5).lerp(pitched * PISTOL_AIM_ELBOW * reach, aim)
		var animated := _at(sk, "Wrist.R")
		var animated_pole := _at(sk, "LowerArm.R") - (shoulder + animated) * 0.5
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", target.lerp(animated, sprint), elbow.lerp(animated_pole, sprint))
		grip_shift = _grip_right_hand(sk, _weapon_axes(false, carry_dir))

	if held and rifle:
		var carry_grip := Vector3(-0.14 + 0.04 * swing, -0.2 + 0.02 * cos(2.0 * phase), 0.14 + 0.03 * swing)
		# La main droite (et l'arme, donc la main gauche qui la suit) tourne autour de l'epaule
		# droite avec l'inclinaison du tir.
		var pivot := _at(sk, "UpperArm.R") - chest
		var aimed := pivot + pitched * (torso * RIFLE_GRIP - pivot)
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", chest + aimed.lerp(carry_grip, sprint),
			(pitched * (torso * RIFLE_ELBOW)).lerp(CARRY_ELBOW, sprint))
		grip_shift = _grip_right_hand(sk, _weapon_axes(true, carry_dir))
		# Main gauche sous le garde-main ou sur la poignee avant : l'arme etant placee comme plus
		# bas (main droite, visee), elle suit l'arme et l'inclinaison du tir.
		var hold := pivot + pitched * (torso * RIFLE_SUPPORT_WRIST - pivot)
		var left_want := Basis.IDENTITY
		var oriented := false
		var hand := _from_skel(_at(sk, "Wrist.R")) + grip_shift
		var axes := _aim_axes()
		if support_kind == SUPPORT_GRIP:
			# Poignee avant : poing gauche dans la pose du poing droit en miroir (z -> -z), redresse
			# de `support_tilt` ; la poignee passe dans la boucle des doigts.
			var c := cos(support_tilt)
			var s := sin(support_tilt)
			var a := Vector3(GRIP_A.x * c - GRIP_A.y * s, GRIP_A.x * s + GRIP_A.y * c, -GRIP_A.z)
			var p := Vector3(GRIP_P.x * c - GRIP_P.y * s, GRIP_P.x * s + GRIP_P.y * c, -GRIP_P.z)
			left_want = _hand_basis(axes, a, p, LEFT_A, LEFT_P)
			oriented = true
			hold = _to_skel(hand + axes * (support * WEAPON_SCALE - _hand_point(a, p, LOOP))) - chest
		elif support_kind == SUPPORT_HANDGUARD:
			# Sous le garde-main : poignet un peu en arriere, en dessous et a gauche du point d'appui.
			hold = _to_skel(hand + axes * (support * WEAPON_SCALE)) - chest + SUPPORT_WRIST_FROM_PALM
		var left := hold.lerp(carry_grip + carry_dir * 0.26, sprint)
		# Rechargement : la main gauche passe du garde-main au chargeur, puis a la ceinture.
		var g := reload_gesture(weapon, reload)
		var magazine_at := torso * MAGAZINE_AT      # tourne avec l'arme
		left = left.lerp(magazine_at, g[G_TO_MAGAZINE]).lerp(POUCH, g[G_TO_POUCH])
		left.y -= 0.06 * g[G_SLIDE]
		magazine_out = g[G_MAGAZINE_OUT] > 0.5
		magazine_shift = left - magazine_at
		left.y += 0.02 * g[G_SEAT]
		if oriented:
			_reach_with_shoulder(sk, chest + left)
		_ik(sk, "UpperArm.L", "LowerArm.L", "Wrist.L", chest + left, torso * RIFLE_SUPPORT_ELBOW)
		# La main gauche quitte la pose de l'arme en courant et au rechargement.
		var on_weapon := (1.0 - sprint) * (1.0 - g[G_TO_MAGAZINE]) * (1.0 - g[G_TO_POUCH])
		if oriented and on_weapon > 0.0:
			_orient(sk, "Wrist.L", left_want, on_weapon)

	if held and rocket:
		# Lance-roquettes epaule : l'oeil droit derriere le viseur, le tube sur l'epaule droite,
		# les mains sur la poignee et la poignee avant. Le modele est vu en miroir.
		var eye := _from_skel(_at(sk, "Head") + RIGHT_EYE_FROM_HEAD)
		var origin := eye + aim_forward * EYE_TO_ROCKET_SIGHT - _mirrored(Defs.WEAPON_MODELS[Defs.W_ROCKET]["sight"])
		# Rechargement : la main gauche va chercher la roquette a la ceinture et la glisse dans le tube.
		var g := reload_gesture(weapon, reload)
		var left := _to_skel(origin + _mirrored(ROCKET_SUPPORT_WRIST.lerp(magazine, g[G_TO_MAGAZINE])))
		left = left.lerp(chest + POUCH, g[G_TO_POUCH])
		# En courant, les bras reprennent l'animation (arme a l'horizontale). La main droite prend
		# l'orientation qu'elle a sur la poignee d'un fusil.
		var hold := 1.0 - sprint
		var animated := _pose(sk, "Wrist.R")
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", chest + ROCKET_HAND_WRIST, ROCKET_HAND_ELBOW)
		var gripping := animated.basis.get_rotation_quaternion().slerp(_pose(sk, "Wrist.R").basis.get_rotation_quaternion(), hold)
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", animated.origin.lerp(_to_skel(origin + _mirrored(ROCKET_GRIP_WRIST)), hold), ROCKET_ELBOW)
		grip_shift = _mirrored(ROCKET_GRIP_WRIST) * -hold
		_orient(sk, "Wrist.R", Basis(gripping))
		_ik(sk, "UpperArm.L", "LowerArm.L", "Wrist.L", _at(sk, "Wrist.L").lerp(left, hold), Vector3(0.3, -1.0, 0.0))

	if held and sidearm:
		# Arme de poing tenue a une main : le bras gauche pend le long du corps et balance a l'oppose
		# du pied gauche ; en visee, il vient tenir l'arme a deux mains ; au rechargement, sa main
		# passe sous l'arme ; en courant, il reprend l'animation.
		var ls := _at(sk, "UpperArm.L")
		var le := _at(sk, "LowerArm.L")
		var lw := _at(sk, "Wrist.L")
		var reach := ls.distance_to(le) + le.distance_to(lw)
		var stride := (_at(sk, "Foot.L").z - _at(sk, "Foot.R").z) * moving
		var hanging := ls + Vector3(0.1 * reach, -0.93 * reach, 0.04 * reach - 0.3 * stride)
		var on_gun := _at(sk, "Wrist.R") + pitched * (PISTOL_SUPPORT.lerp(PISTOL_RELOAD_SUPPORT, reload_blend) * reach)
		var two_hands := maxf(aim, reload_blend)
		var target := hanging.lerp(on_gun, two_hands).lerp(lw, sprint)
		var pole := (Vector3(0.2, 0.0, -1.0).lerp(Vector3(1.0, -0.6, 0.0), two_hands) * reach).lerp(le - (ls + lw) * 0.5, sprint)
		_ik(sk, "UpperArm.L", "LowerArm.L", "Wrist.L", target, pole)
		# Main dans l'axe de l'avant-bras (pose de repos) au lieu de l'angle de la prise animee.
		_orient(sk, "Wrist.L", _pose(sk, "LowerArm.L").basis * _left_hand_rest, 1.0 - sprint)

	# Tireur de la jeep : une main sur chaque poignee de beche.
	if gun_grips.size() == 2:
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", _to_skel(gun_grips[0]), GUNNER_ELBOW_RIGHT)
		_ik(sk, "UpperArm.L", "LowerArm.L", "Wrist.L", _to_skel(gun_grips[1]), GUNNER_ELBOW_LEFT)

	# Coup de couteau : la main droite lache l'arme, qui reste ou elle etait (tenue par la main
	# gauche ; l'arme de poing est rangee le temps du coup), monte en garde et frappe devant le
	# soldat, couteau dans le poing.
	var held_hand := _from_skel(_at(sk, "Wrist.R")) + grip_shift
	var stroke := knife_stroke(knife)
	var stabbing := stroke.y > 0.0 and held and knife_node != null
	if stabbing:
		var wrist := _at(sk, "Wrist.R")
		var full := Basis(Vector3.RIGHT, -pitch)
		var strike := chest + full * KNIFE_GUARD.lerp(KNIFE_STRIKE, stroke.z)
		_ik(sk, "UpperArm.R", "LowerArm.R", "Wrist.R", wrist.lerp(strike, stroke.y), KNIFE_ELBOW)
		# Poing dans la pose de la vue subjective : lame relevee en garde, couchee a la frappe.
		var axes := _aim_axes(0.35 - 0.55 * stroke.z)
		_orient(sk, "Wrist.R", _hand_basis(axes, GRIP_A, GRIP_P, RIGHT_A, RIGHT_P), stroke.y)
		var hand := _from_skel(_at(sk, "Wrist.R"))
		knife_node.transform = Transform3D(axes, hand + axes * _hand_point(GRIP_A, GRIP_P, LOOP)) * knife_in_hand(KNIFE_SCALE * WEAPON_SCALE)
	if knife_node:
		knife_node.visible = stabbing

	head_top = (_pose(sk, "Head") * HEAD_TOP).y
	_place_weapon(sk, primary, rifle, sidearm, carry_dir, held_hand, stabbing, stroke.x, magazine_out, magazine_shift)


## Place l'arme : en main (la ou la main droite la tient), ou en bandouliere a l'echelle.
func _place_weapon(sk: Skeleton3D, primary: bool, rifle: bool, sidearm: bool, carry_dir: Vector3, held_hand: Vector3,
		stabbing: bool, away: float, magazine_out: bool, magazine_shift: Vector3) -> void:
	if magazine_node:
		magazine_node.visible = false
	if weapon_node == null or weapon < 0:
		return
	var scale := Vector3.ONE * WEAPON_SCALE
	if climbing:
		# En bandouliere : a plat contre le dos, en travers (canon vers le haut et l'epaule gauche),
		# le dessus de l'arme vers le haut ; l'arme de poing est rangee.
		weapon_node.visible = primary
		if magazine_part:
			magazine_part.visible = true
		if not primary:
			return
		var chest := _pose(sk, "Chest")
		var forward := _from_skel(chest.basis * SLUNG_BARREL).normalized()
		var back := _from_skel(chest.basis * Vector3(0, 0, -1)).normalized()
		var flank := (back - forward * back.dot(forward)).normalized()
		if flank.cross(forward).y < 0.0:
			flank = -flank
		var turned := _axes(forward, flank).scaled(scale)
		var middle := turned * (Vector3(bounds_center.x, bounds_center.y, -bounds_center.z) if weapon == Defs.W_ROCKET else bounds_center)
		weapon_node.transform = Transform3D(turned, _from_skel(chest * SLUNG_CENTER) - middle)
		return
	weapon_node.visible = not (stabbing and sidearm)
	var axes := _weapon_axes(rifle, carry_dir) if on_foot else _aim_axes()
	var placed := Transform3D(axes.scaled(scale), held_hand)
	if stabbing:
		# L'arme pivote autour de la main gauche, bouche vers la gauche du soldat : le bras droit
		# passe devant.
		var pivot := placed * support
		placed = Transform3D(Basis.IDENTITY, pivot) * Transform3D(Basis(Vector3.UP, 0.6 * away), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -pivot) * placed
	weapon_node.transform = placed
	# Chargeur sorti : il suit la main gauche.
	var loose := magazine_out and magazine_node != null and magazine_part != null
	if magazine_part:
		magazine_part.visible = not loose
	if loose:
		magazine_node.visible = true
		magazine_node.transform = Transform3D(placed.basis, placed.origin + _from_skel(magazine_shift))


## Poignee avant trop loin pour le bras gauche : l'epaule s'avance, la clavicule tournant autour
## de la verticale, juste assez pour que le bras atteigne la cible (35 degres au plus).
func _reach_with_shoulder(sk: Skeleton3D, target: Vector3) -> void:
	var reach := 0.98 * (_at(sk, "UpperArm.L").distance_to(_at(sk, "LowerArm.L")) + _at(sk, "LowerArm.L").distance_to(_at(sk, "Wrist.L")))
	var clavicle := sk.get_bone_global_pose(_bones["Shoulder.L"])
	var arm := _at(sk, "UpperArm.L") - clavicle.origin
	if target.distance_to(clavicle.origin + arm) <= reach:
		return
	var nearer := 1.0 if target.distance_to(clavicle.origin + arm.rotated(Vector3.UP, 0.05)) < target.distance_to(clavicle.origin + arm.rotated(Vector3.UP, -0.05)) else -1.0
	var angle := 0.0
	while angle < deg_to_rad(35.0) and target.distance_to(clavicle.origin + arm.rotated(Vector3.UP, nearer * angle)) > reach:
		angle += deg_to_rad(0.5)
	clavicle.basis = Basis(Vector3.UP, nearer * angle) * clavicle.basis
	sk.set_bone_global_pose(_bones["Shoulder.L"], clavicle)
