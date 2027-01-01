extends Node
## Mixage des sons, repris d'AudioSystem de BattleOfDuty (src/audio/AudioSystem.cpp). Les fichiers
## viennent de BattleOfDuty (assets/audio/*.wav) et sont charges a la demande par leur nom.
##
## Chaque voix joue un son, une fois ou en boucle, a une hauteur donnee. Une voix placee dans le
## monde est attenuee avec la distance, assourdie au loin (absorption de l'air), retardee (vitesse
## du son) et repartie entre les deux canaux selon sa direction par rapport a l'oreille ; un tir
## ou une explosion passe progressivement a sa version lointaine. Les tirs lointains sont limites
## en nombre, et un son fort et proche (son propre tir, une explosion) couvre un instant les sons
## lointains. Les autres voix (interface, sons du joueur local) sont au centre. Un limiteur sur
## le bus principal tient lieu de l'ecretage doux de BattleOfDuty.
## Les regles du jeu (quel son, quand) sont dans view/game_audio.gd ; les menus passent par ui().
##
## Godot ne fait ici que lire les fichiers : les gains gauche et droit de chaque voix sont ceux de
## BattleOfDuty, calcules a chaque image (_apply). Un AudioStreamPlayer2D rend exactement un
## couple (gauche, droite) : il repartit son volume selon sa position (gauche = 1 - p, droite = p),
## dans une scene a part (_stage) dont la taille fixe ne depend ni de la fenetre ni du jeu. Le
## filtre de distance est celui du bus ou joue la voix : un bus par palier de coupure.

const DIR := "res://assets/audio/"
const POOL_2D := 10
const MAX_VOICES := 64
const SPEED_OF_SOUND := 343.0          # m/s
# Courbe de distance : plus raide que la physique (-6 dB par doublement) pour que les combats
# lointains restent a leur place.
const KNEE_DISTANCE := 40.0            # m
const NEAR_ROLLOFF := 9.0 / 6.0206     # -9 dB par doublement avant le coude
const FAR_ROLLOFF := 18.0 / 6.0206     # -18 dB par doublement apres
const MAX_DISTANT_SHOTS := 6
# Un son fort et proche baisse les sons lointains de 12 dB, 0,5 s, puis les rend en 0,3 s.
const DUCK_DEPTH := 0.749              # 1 - 10^(-12/20)
const DUCK_HOLD := 0.5
const DUCK_RELEASE := 0.3
const DUCK_TRIGGER := 0.3              # gain de distance a partir duquel un son fort couvre les autres
const EFFECTS_VOLUME := 1.0            # jeu : armes, pas, vehicules...
const INTERFACE_VOLUME := 0.7          # alertes, radio, notifications
const CENTER_GAIN := 0.7071            # une voix non placee sort a ce gain sur chaque canal
const LIMITER_CEILING_DB := -0.3
const STAGE_SIZE := 1000.0             # scene des lecteurs (pixels) : l'oreille est au milieu
const PAN_STRENGTH := 3.0              # force de repartition des lecteurs (le maximum de Godot)
# Coupures (Hz) des bus de distance : la voix joue sur le bus dont la coupure est la plus proche
# de celle de BattleOfDuty (20 000 x exp(-distance / 70), au moins 500 Hz) ; au-dessus de la
# premiere, sans filtre (bus principal).
const FILTER_CUTOFFS := [11000.0, 7500.0, 5000.0, 3400.0, 2300.0, 1500.0, 1000.0, 700.0, 500.0]
const FILTER_FREE_ABOVE := 13500.0     # coupure au-dessus de laquelle le filtre ne s'entend pas (a moins de 27 m)

# Volume du fichier, distance (m) jusqu'a laquelle il garde tout son volume, portee (il s'eteint
# progressivement a partir de la moitie de cette distance) ; quatrieme valeur : son d'interface.
const INFO := {
	"shot_rifle": [0.8, 4.0, 300.0], "shot_heavy": [0.85, 5.0, 330.0], "shot_sniper": [1.0, 6.0, 450.0],
	"shot_shotgun": [0.9, 5.0, 260.0], "shot_pistol": [0.7, 3.5, 220.0], "shot_mounted": [0.9, 6.0, 360.0],
	"shot_minigun": [0.65, 6.0, 340.0], "rocket_launch": [0.9, 6.0, 280.0],
	"explosion": [1.0, 10.0, 500.0], "explosion_big": [1.0, 14.0, 600.0],
	"reload": [0.55, 2.0, 25.0], "weapon_switch": [0.5, 2.0, 20.0], "knife": [0.6, 2.0, 20.0],
	"grenade_throw": [0.5, 2.0, 25.0], "grenade_bounce": [0.6, 3.0, 40.0],
	"step_1": [0.45, 2.0, 35.0], "step_2": [0.45, 2.0, 35.0], "step_3": [0.45, 2.0, 35.0], "step_4": [0.45, 2.0, 35.0],
	"jump": [0.4, 2.0, 20.0], "land": [0.55, 2.0, 30.0], "hurt": [0.75, 3.0, 30.0],
	"hitmarker": [0.55, 1.0, 10.0], "kill": [0.6, 1.0, 10.0], "vehicle_door": [0.6, 3.0, 40.0],
	# Versions lointaines : la portee est celle du son proche dont elles prennent le relais.
	# Volumes 4 dB sous les sons proches : plus longues, elles portent plus d'energie.
	"shot_far": [0.54, 1.0, 1.0], "shot_far_heavy": [0.63, 1.0, 1.0], "explosion_far": [0.63, 1.0, 1.0],
	"impact_dirt": [0.5, 2.0, 50.0], "impact_concrete": [0.55, 2.0, 60.0], "impact_metal": [0.6, 2.5, 90.0],
	"impact_flesh": [0.6, 1.5, 30.0], "ricochet": [0.45, 2.5, 80.0], "bullet_whiz": [0.6, 1.5, 15.0],
	"engine_jeep": [0.6, 5.0, 120.0], "rotor": [0.9, 14.0, 350.0],
	"shot_suppressed": [0.6, 1.5, 35.0],
	"siren": [0.55, 1.0, 1.0, true], "nvg_on": [0.5, 1.0, 1.0, true], "radio": [0.45, 1.0, 1.0, true],
	"ui_move": [0.5, 1.0, 1.0, true], "ui_adjust": [0.55, 1.0, 1.0, true], "ui_confirm": [0.6, 1.0, 1.0, true],
	"ui_back": [0.55, 1.0, 1.0, true], "ui_type": [0.45, 1.0, 1.0, true], "notify": [0.55, 1.0, 1.0, true],
}
# Version lointaine d'un son.
const FAR := {
	"shot_rifle": "shot_far", "shot_shotgun": "shot_far", "shot_pistol": "shot_far", "shot_minigun": "shot_far",
	"shot_heavy": "shot_far_heavy", "shot_sniper": "shot_far_heavy", "shot_mounted": "shot_far_heavy",
	"explosion": "explosion_far", "explosion_big": "explosion_far",
}
const DISTANT_SHOTS := ["shot_far", "shot_far_heavy"]
# Sons assez forts pour couvrir un instant les sons lointains.
const LOUD := ["shot_rifle", "shot_heavy", "shot_sniper", "shot_shotgun", "shot_pistol", "shot_mounted", "shot_minigun",
	"rocket_launch", "explosion", "explosion_big", "bullet_whiz"]


class Voice:
	var handle := 0
	var sound := ""                 # fichier joue
	var level := 1.0                # volume du fichier x categorie (jeu ou interface)
	var reference := 1.0            # distance de reference et portee du son dont la voix suit la portee
	var reach := 1.0                # (version lointaine : celles du son proche)
	var volume := 1.0
	var pitch := 1.0
	var loop := false
	var positional := false
	var position := Vector3.ZERO
	var emitter := 0                # source (0 : aucune)
	var delay := 0.0                # secondes a attendre avant de jouer (trajet du son)
	var started := false
	var cursor := 0.0               # secondes de son deja jouees
	var length := 1.0
	var player: AudioStreamPlayer2D
	var gain := 0.0                 # dernier gain applique (gauche + droite), pour --soundlog


var trace_origin := -1.0            # mise au point (--soundlog) : >= 0, chaque voix lancee est affichee avec son instant
var _streams := {}
var _players_2d: Array[AudioStreamPlayer] = []
var _next_2d := 0
var _voices: Array[Voice] = []
var _free: Array[AudioStreamPlayer2D] = []
var _stage: SubViewport             # scene des lecteurs des voix
var _filter_buses: Array[StringName] = []
var _pan_span := STAGE_SIZE         # ecart en x entre tout a gauche et tout a droite
var _next_handle := 1
var _master := 1.0                  # volume general (reglages), applique a chaque voix comme dans BattleOfDuty
var _duck := 0.0                    # couverture des sons lointains (0..1)
var _duck_hold := 0.0               # secondes avant qu'elle ne retombe
var _ear := Vector3.ZERO
var _ear_forward := Vector3.FORWARD
var _ear_right := Vector3.RIGHT
var _trace_timer := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Plusieurs sons forts ensemble depassent la pleine echelle : ils sont retenus ici, sans ecreter.
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = LIMITER_CEILING_DB
	AudioServer.add_bus_effect(0, limiter, 0)
	# Bus de distance : un passe-bas a deux poles reels (12 dB par octave), comme les deux etages
	# du filtre de BattleOfDuty.
	for cutoff: float in FILTER_CUTOFFS:
		var index := AudioServer.bus_count
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, "Distance%d" % int(cutoff))
		AudioServer.set_bus_send(index, &"Master")
		var filter := AudioEffectLowPassFilter.new()
		filter.cutoff_hz = cutoff
		filter.resonance = 0.5
		filter.db = AudioEffectFilter.FILTER_6DB
		AudioServer.add_bus_effect(index, filter)
		_filter_buses.append(AudioServer.get_bus_name(index))
	# Un lecteur a x pixels du milieu sort la part 0,5 + (x / largeur) x force x reglage du projet x 0,5
	# a droite (mesure avec --sound : 0,625 a un quart de largeur, force 1, reglage 0,5).
	_pan_span = STAGE_SIZE / (PAN_STRENGTH * float(ProjectSettings.get_setting("audio/general/2d_panning_strength", 0.5)) * 0.5)
	_stage = SubViewport.new()
	_stage.size = Vector2i(int(STAGE_SIZE), int(STAGE_SIZE))
	_stage.disable_3d = true
	_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_stage.audio_listener_enable_2d = true
	add_child(_stage)
	for i in POOL_2D:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players_2d.append(p)


func _exit_tree() -> void:
	stop_all()


func stream(sound: String) -> AudioStream:
	if not _streams.has(sound):
		var path := DIR + sound + ".wav"
		_streams[sound] = load(path) if ResourceLoader.exists(path) else null
	return _streams[sound]


## Version en boucle d'un son (moteur, rotor).
func looped(sound: String) -> AudioStream:
	var key := sound + "#loop"
	if not _streams.has(key):
		var src := stream(sound) as AudioStreamWAV
		var copy: AudioStreamWAV = null
		if src:
			copy = src.duplicate()
			copy.loop_mode = AudioStreamWAV.LOOP_FORWARD
			copy.loop_begin = 0
			copy.loop_end = int(src.get_length() * src.mix_rate)
		_streams[key] = copy
	return _streams[key]


## Son des menus, au centre, a un niveau donne en decibels (ui/ui_kit.gd).
func ui(sound: String, volume_db := 0.0, pitch := 1.0) -> void:
	var s := stream(sound)
	if s == null:
		return
	var p := _players_2d[_next_2d]
	_next_2d = (_next_2d + 1) % POOL_2D
	p.stream = s
	p.volume_db = volume_db + linear_to_db(maxf(_master, 0.00001))
	p.pitch_scale = pitch
	p.play()


## Volume general (0..1). Il entre dans le gain de chaque voix, avant le limiteur, comme dans
## BattleOfDuty : le bus principal reste a 0 dB.
func set_volume(linear: float) -> void:
	_master = clampf(linear, 0.0, 1.0)
	AudioServer.set_bus_volume_db(0, 0.0)
	AudioServer.set_bus_mute(0, linear <= 0.001)


# ---------------------------------------------------------------------------
# Voix
# ---------------------------------------------------------------------------

## Joue un son une fois. `pos` nul : son non place (au centre). `emitter` (non nul) : source du
## son ; son tir lointain suivant coupe l'echo du precedent. Renvoie un identifiant de voix (0 si aucune).
func play(sound: String, pos: Variant = null, volume := 1.0, pitch := 1.0, emitter := 0) -> int:
	return _start(sound, pos, volume, pitch, false, emitter)


## Son en boucle, a mettre a jour avec set_voice() et a arreter avec stop().
func play_loop(sound: String, pos: Vector3, volume: float, pitch: float) -> int:
	return _start(sound, pos, volume, pitch, true, 0)


func set_voice(handle: int, pos: Vector3, volume: float, pitch: float) -> void:
	if handle == 0:
		return
	for v in _voices:
		if v.handle == handle:
			v.position = pos
			v.volume = volume
			v.pitch = maxf(0.05, pitch)
			if v.started:
				_apply(v)
			return


func stop(handle: int) -> void:
	if handle == 0:
		return
	for i in _voices.size():
		if _voices[i].handle == handle:
			_release(i)
			return


func stop_all() -> void:
	while not _voices.is_empty():
		_release(_voices.size() - 1)


## Nombre de voix qui jouent (ou attendent de jouer) ce son. Pour les essais.
func playing(sound: String) -> int:
	var count := 0
	for v in _voices:
		if v.sound == sound:
			count += 1
	return count


## Couverture des sons lointains par un son fort et proche (0..1). Pour les essais.
func ducking() -> float:
	return _duck


## Gain d'un son a `distance` (m) : 1 jusqu'a `reference`, puis -9 dB par doublement jusqu'a
## 40 m, -18 dB par doublement au-dela (hors fin de portee).
static func distance_gain(distance: float, reference: float) -> float:
	if distance <= reference:
		return 1.0
	var knee := maxf(KNEE_DISTANCE, reference)
	if distance <= knee:
		return pow(reference / distance, NEAR_ROLLOFF)
	return pow(reference / knee, NEAR_ROLLOFF) * pow(knee / distance, FAR_ROLLOFF)


## Oreille : l'auditeur 3D courant, sinon la camera (position et orientation dans le monde).
func listener_transform() -> Transform3D:
	var viewport := get_viewport()
	var listener := viewport.get_audio_listener_3d()
	if listener:
		return listener.global_transform
	var camera := viewport.get_camera_3d()
	return camera.global_transform if camera else Transform3D.IDENTITY


func _start(sound: String, pos: Variant, volume: float, pitch: float, loop: bool, emitter: int) -> int:
	if not INFO.has(sound):
		return 0
	_update_ear()
	var far: String = FAR.get(sound, "")
	if pos != null and not loop and far != "" and stream(far) != null:
		# De pres le claquement, de loin le grondement et les echos : fondu a puissance constante
		# entre 3 et 18 distances de reference.
		var reference: float = INFO[sound][1]
		var w := smoothstep(3.0 * reference, 18.0 * reference, _ear.distance_to(pos))
		var near_gain := cos(w * PI * 0.5)
		var far_gain := sin(w * PI * 0.5)
		var handle := 0
		if near_gain > 0.02:
			handle = _add_voice(sound, sound, pos, volume * near_gain, pitch, false, emitter)
		if far_gain > 0.02:
			if far in DISTANT_SHOTS:
				_limit_distant_shots(emitter)
			var far_handle := _add_voice(far, sound, pos, volume * far_gain, pitch, false, emitter)
			if handle == 0:
				handle = far_handle
		return handle
	return _add_voice(sound, sound, pos, volume, pitch, loop, emitter)


## Avant un nouveau tir lointain : coupe l'echo du meme tireur et garde au plus quelques tirs lointains.
func _limit_distant_shots(emitter: int) -> void:
	var count := 0
	var oldest: Voice = null
	var i := _voices.size() - 1
	while i >= 0:
		var v := _voices[i]
		if v.sound in DISTANT_SHOTS:
			if emitter != 0 and v.emitter == emitter:
				_release(i)
			else:
				count += 1
				if oldest == null or v.cursor > oldest.cursor:
					oldest = v
		i -= 1
	if count >= MAX_DISTANT_SHOTS and oldest:
		_release(_voices.find(oldest))


## Ajoute une voix ; 0 si hors de portee ou sans voix libre. `profile` : son dont la voix suit
## la portee (version lointaine : le son proche).
func _add_voice(sound: String, profile: String, pos: Variant, volume: float, pitch: float, loop: bool, emitter: int) -> int:
	var s := looped(sound) if loop else stream(sound)
	if s == null:
		return 0
	var info: Array = INFO[profile]
	var v := Voice.new()
	v.sound = sound
	v.level = float(INFO[sound][0]) * (INTERFACE_VOLUME if info.size() > 3 else EFFECTS_VOLUME)
	v.reference = info[1]
	v.reach = info[2]
	v.volume = volume
	v.pitch = maxf(0.05, pitch)
	v.loop = loop
	v.emitter = emitter
	v.positional = pos != null
	v.length = s.get_length()
	var distance := 0.0
	if v.positional:
		v.position = pos
		distance = _ear.distance_to(v.position)
	# Un son fort et proche (son propre tir, une explosion a cote) couvre les sons lointains.
	if sound in LOUD and (not v.positional or distance_gain(distance, v.reference) >= DUCK_TRIGGER):
		_duck = 1.0
		_duck_hold = DUCK_HOLD
	if v.positional and not loop:
		# Hors de portee : inutile d'occuper une voix pour un son qui ne s'entendrait pas.
		if v.volume * v.level * _attenuation(v, distance) <= 0.0:
			return 0
		# Le son met du temps a arriver : l'eclair d'une explosion lointaine precede son grondement.
		v.delay = minf(distance / SPEED_OF_SOUND, 2.0)
	if _voices.size() >= MAX_VOICES:
		# Voix pleines : on remplace le son ponctuel le plus avance (le moins audible en general).
		var victim := -1
		var best := -1.0
		for i in _voices.size():
			var progress := _voices[i].cursor / maxf(_voices[i].length, 0.001)
			if not _voices[i].loop and progress > best:
				best = progress
				victim = i
		if victim < 0:
			return 0
		_release(victim)
	v.handle = _next_handle
	_next_handle += 1
	if _free.is_empty():
		var p := AudioStreamPlayer2D.new()
		p.max_distance = 1.0e9      # ni attenuation ni coupure de Godot : tout est calcule ici
		p.attenuation = 1.0
		p.panning_strength = PAN_STRENGTH
		p.area_mask = 0
		_stage.add_child(p)
		_free.append(p)
	v.player = _free.pop_back()
	v.player.stream = s
	_voices.append(v)
	if v.delay <= 0.0:
		_begin(v)
	return v.handle


func _begin(v: Voice) -> void:
	v.started = true
	_apply(v)
	# Depart un rien apres le debut du fichier : Godot ne recalcule les gains d'un lecteur avant de
	# le lancer que dans ce cas ; depuis zero, la premiere image sortirait aux gains de la voix precedente.
	v.player.play(0.0002)
	if trace_origin >= 0.0:
		print("Son %7.2f  %-16s %s  gain G+D %.3f  hauteur %.2f  %s%s" % [Time.get_ticks_msec() / 1000.0 - trace_origin, v.sound,
			("a %5.1f m" % _ear.distance_to(v.position)) if v.positional else "au centre", v.gain, v.pitch, v.player.bus,
			"  boucle" if v.loop else ""])


## Arrete la voix de rang `index` et rend son lecteur.
func _release(index: int) -> void:
	var v := _voices[index]
	_voices.remove_at(index)
	v.player.stop()
	_free.append(v.player)


## Part du volume qui reste a `distance` : courbe de distance, extinction progressive sur la
## seconde moitie de la portee, et couverture par un son fort et proche au-dela de 15-40 m.
func _attenuation(v: Voice, distance: float) -> float:
	return distance_gain(distance, v.reference) * (1.0 - smoothstep(v.reach * 0.5, v.reach, distance)) \
		* (1.0 - _duck * DUCK_DEPTH * smoothstep(15.0, 40.0, distance))


## Regle le lecteur d'une voix pour l'oreille courante : gains gauche et droit, hauteur, filtre de distance.
func _apply(v: Voice) -> void:
	var level := v.volume * v.level * _master
	var left := level * CENTER_GAIN
	var right := left
	var bus := &"Master"
	if v.positional:
		var d := v.position - _ear
		var distance := d.length()
		# Repartition stereo a puissance constante ; un son derriere est un peu plus discret.
		var pan := 0.0
		var behind := 1.0
		if distance > 0.5:
			pan = clampf(d.dot(_ear_right) / distance, -1.0, 1.0)
			behind = 0.85 if d.dot(_ear_forward) < 0.0 else 1.0
		var angle := (pan + 1.0) * PI * 0.25
		level *= _attenuation(v, distance) * behind
		left = level * cos(angle)
		right = level * sin(angle)
		# L'air et le decor absorbent les aigus des sons lointains : ~11 kHz a 40 m, ~4 kHz a
		# 100 m, ~1 kHz a 200 m.
		var cutoff := maxf(500.0, 20000.0 * exp(-distance / 70.0))
		if cutoff < FILTER_FREE_ABOVE:
			var best := INF
			for k in FILTER_CUTOFFS.size():
				var gap := absf(log(cutoff / float(FILTER_CUTOFFS[k])))
				if gap < best:
					best = gap
					bus = _filter_buses[k]
	# Le lecteur sort (1 - p) x volume a gauche et p x volume a droite, p allant de 0 a 1 avec sa position.
	var total := left + right
	var share := right / total if total > 0.0 else 0.5
	v.gain = total
	v.player.position = Vector2(STAGE_SIZE * 0.5 + (share - 0.5) * _pan_span, STAGE_SIZE * 0.5)
	v.player.volume_db = linear_to_db(maxf(total, 0.00001))
	v.player.pitch_scale = v.pitch
	if v.player.bus != bus:
		v.player.bus = bus


func _update_ear() -> void:
	var t := listener_transform()
	_ear = t.origin
	var forward := -t.basis.z
	forward.y = 0.0
	_ear_forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	_ear_right = Vector3(-_ear_forward.z, 0.0, _ear_forward.x)


func _process(dt: float) -> void:
	_update_ear()
	if _duck_hold > 0.0:
		_duck_hold = maxf(0.0, _duck_hold - dt)
	else:
		_duck = maxf(0.0, _duck - dt / DUCK_RELEASE)
	var i := _voices.size() - 1
	while i >= 0:
		var v := _voices[i]
		if not v.started:
			v.delay -= dt
			if v.delay <= 0.0:
				_begin(v)
		else:
			v.cursor += dt * v.pitch
			if not v.loop and (v.cursor >= v.length + 0.25 or (v.cursor > 0.1 and not v.player.playing)):
				_release(i)
			else:
				_apply(v)
		i -= 1
	if trace_origin >= 0.0:      # mise au point : l'etat des boucles, une fois par seconde
		_trace_timer += dt
		if _trace_timer >= 1.0:
			_trace_timer = 0.0
			for v in _voices:
				if v.loop:
					print("Boucle %6.2f  %-16s a %5.1f m  gain G+D %.3f  volume %.2f  hauteur %.2f  %s" % [Time.get_ticks_msec() / 1000.0 - trace_origin,
						v.sound, _ear.distance_to(v.position), v.gain, v.volume, v.pitch, v.player.bus])
