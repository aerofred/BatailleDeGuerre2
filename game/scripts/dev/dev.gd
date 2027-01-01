extends Node
## Outils de mise au point, pilotes par la ligne de commande (apres `--`) :
##   --selftest[=nom]        essais automatiques de la simulation, puis quitte (code 0 si tout passe)
##   --solo  --mode=ffa|tdm|ctf|assault|survival|mission  --bots=N  --skill=0..4   lance une partie sans passer par le menu
##   --map=NOM|N             carte (proving, village, airport, harbor, summit, valley)
##   --maptest[=NOM]         essais des cartes (relief, apparitions, chemins, match de bots), puis quitte
##   --modetest[=NOM]        essais des modes (ctf, assault, survival, rules, harbor, summit, valley), puis quitte
##   --bake-nav[=NOM]        cuit les maillages de navigation des cartes (scenes/maps/*_nav_*.res), puis quitte
##   --host | --join=ADRESSE                           idem en reseau local
##   --autoplay              le joueur local est pilote par un bot
##   --third                 vue a la troisieme personne
##   --shot=FICHIER  --after=SECONDES                  capture d'ecran puis quitte
##   --hold=ACTION [--holdafter=T]  --squadmenu=T  --nvg   action tenue (scores...), menu des ordres ouvert a T, vision nocturne forcee
##   --quit-after=SECONDES   --windowed   --nolocal
##   --record=FICHIER.wav    enregistre la sortie son jusqu'a --quit-after (verification sans haut-parleur)
##   --soundlog              affiche chaque voix lancee (instant depuis le debut de l'enregistrement, son, distance, gain)
##   --sound=NOM@T[@DIST[@ANGLE]],...   joue un son a l'instant T : au centre, ou a DIST metres de l'oreille, ANGLE degres a droite du regard
##   --class=N  --press=aim+fire+...  --slot=0|1     classe, boutons tenus et arme du joueur local
##   --go=avant,droite  --board=N [--seat=K]          le joueur local avance ; monte dans le vehicule N (et change K fois de place)
##   --discover              cherche les parties du reseau local pendant 4 s, les affiche, quitte
##   --inputtest             verifie le sens de la souris et des touches de deplacement, puis quitte
##   --uitest=DOSSIER        ouvre chaque ecran (menus, pause, classes, scores) et en garde une capture
##   --cam=x,y,z,cx,cy,cz    camera fixe (position, point vise)
##   --look=ID | --lookveh=N [--dist=M]                camera devant un soldat ou un vehicule
##   --first  --showself     vue subjective forcee ; le soldat du joueur local reste affiche (camera fixe)
##   --tap=melee@4,reload@5  appuie 0,2 s sur un bouton a l'instant donne (ceux de --press, plus nvg et next : arme suivante)
##   --timelimit=SECONDES    duree de la manche (pour en voir la fin)
##   --pause=T[,T2]          met la partie solo en pause a l'instant T (et la reprend a T2)
##   --event=N@T,...         l'hote pousse l'evenement Defs.EV_* de numero N a l'instant T, au nom du joueur local, 6 m devant lui (sons, HUD)
##   --mapinfo               affiche une fois vehicules (rang, type, position), echelles, caisses de munitions et position du joueur local
##   --tp=x,y,z,lacet        deplace le joueur local (lacet en degres) ; --yaw=DEG --pitch=DEG : son regard
##   --hitbox                montre la boite de collision des soldats
##   --shots=T1,T2,...       captures intermediaires (FICHIER de --shot, suffixe _1, _2...) avant celle de --after
##   --primary=N  --vest=N   arme principale (Defs.W_*) et gilet des classes du joueur local, pour cette session
##   --cable=SECONDES        avance l'horloge du telepherique (les cabines partent apres 12 s d'arret)

var args := {}
var windowed := false
var no_local_player := false
var _elapsed := 0.0
var _shot_done := false
var _camera: Camera3D
var _log_time := 0.0
var _seat_switches := 0
var _squad_opened := false
var forced_buttons := 0         # --press=aim+fire+crouch... : boutons tenus par le joueur local
var forced_slot := -1
var forced_move := Vector2.ZERO  # x : droite, y : avant
var show_self := false           # --showself : le soldat du joueur local est affiche meme en vue subjective
var _held_buttons := 0
var _taps: Array = []            # [bouton, instant]
var _teleported := false
var _classes_forced := false
var _shots_taken := 0
var _cable_advanced := false
var _sounds: Array = []          # --sound : sons a jouer
var _events: Array = []          # --event : [numero, instant]
var _boxes: Array[MeshInstance3D] = []
const BUTTON_NAMES := {"fire": Defs.BTN_FIRE, "aim": Defs.BTN_AIM, "jump": Defs.BTN_JUMP, "crouch": Defs.BTN_CROUCH,
	"sprint": Defs.BTN_SPRINT, "reload": Defs.BTN_RELOAD, "melee": Defs.BTN_MELEE, "grenade": Defs.BTN_GRENADE, "use": Defs.BTN_USE,
	"nvg": Defs.BTN_NIGHT_VISION, "next": Defs.BTN_NEXT_WEAPON}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a: String in OS.get_cmdline_user_args():
		var body := a.trim_prefix("--")
		var eq := body.find("=")
		if eq >= 0:
			args[body.left(eq)] = body.substr(eq + 1)
		else:
			args[body] = ""
	windowed = args.has("windowed") or args.has("shot")
	var names := {"fire": Defs.BTN_FIRE, "aim": Defs.BTN_AIM, "jump": Defs.BTN_JUMP, "crouch": Defs.BTN_CROUCH, "sprint": Defs.BTN_SPRINT,
		"reload": Defs.BTN_RELOAD, "melee": Defs.BTN_MELEE, "grenade": Defs.BTN_GRENADE, "use": Defs.BTN_USE}
	for word: String in str(args.get("press", "")).split("+", false):
		forced_buttons |= int(names.get(word, 0))
	forced_slot = int(args.get("slot", "-1"))
	_held_buttons = forced_buttons
	show_self = args.has("showself")
	for tap: String in str(args.get("tap", "")).split(",", false):
		var parts := tap.split("@")
		if parts.size() == 2:
			_taps.append([int(BUTTON_NAMES.get(parts[0], 0)), float(parts[1])])
	if args.has("go"):
		var go := str(args["go"]).split_floats(",")
		forced_move = Vector2(go[1], go[0])
	no_local_player = args.has("nolocal")
	if args.has("record"):
		_start_recording()
	if args.has("soundlog"):
		Sound.trace_origin = Time.get_ticks_msec() / 1000.0
	for entry: String in str(args.get("event", "")).split(",", false):
		_events.append([int(entry.get_slice("@", 0)), float(entry.get_slice("@", 1))])
	for entry: String in str(args.get("sound", "")).split(",", false):      # [nom, instant, distance (< 0 : au centre), angle]
		var fields := entry.split("@")
		_sounds.append([fields[0], float(fields[1]) if fields.size() > 1 else 0.0, float(fields[2]) if fields.size() > 2 else -1.0,
			float(fields[3]) if fields.size() > 3 else 0.0])
	if windowed and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(1600, 900))
	if args.has("bake-nav"):
		_bake_nav.call_deferred()
	elif args.has("maptest"):
		_run_maptest.call_deferred()
	elif args.has("modetest"):
		_run_modetest.call_deferred()
	elif args.has("selftest"):
		_run_selftest.call_deferred()
	elif args.has("inputtest"):
		args["class"] = "0"
		args["novehicles"] = ""
		_auto_start.call_deferred()
		_input_test.call_deferred()
	elif args.has("discover"):
		_discover.call_deferred()
	elif args.has("uitest"):
		windowed = true
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(1600, 900))
		_ui_test.call_deferred()
	elif args.has("solo") or args.has("host") or args.has("join"):
		_auto_start.call_deferred()


func _run_modetest() -> void:
	var tree := get_tree()
	if tree.current_scene:
		tree.current_scene.queue_free()
	var test: Node = load("res://scripts/dev/modetest.gd").new()
	test.only = args["modetest"]
	tree.root.add_child(test)


## --record=FICHIER.wav : enregistre ce qui sort du bus principal (ce qu'on entendrait), pour verifier le
## son sans haut-parleur ; le fichier est ecrit a la fin de --quit-after.
var _recorder: AudioEffectRecord


func _start_recording() -> void:
	_recorder = AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, _recorder)
	_recorder.set_recording_active(true)
	print("Son : pilote %s, %d Hz, sortie « %s »" % [AudioServer.get_driver_name(), int(AudioServer.get_mix_rate()), AudioServer.output_device])


func _save_recording() -> void:
	if _recorder == null:
		return
	_recorder.set_recording_active(false)
	var wav := _recorder.get_recording()
	if wav:
		wav.save_to_wav(str(args["record"]))
		print("Son : %.1f s enregistrees dans %s" % [wav.get_length(), args["record"]])
	else:
		print("Son : rien d'enregistre")
	_recorder = null


func _run_selftest() -> void:
	var tree := get_tree()
	if tree.current_scene:
		tree.current_scene.queue_free()
	var test: Node = load("res://scripts/dev/selftest.gd").new()
	test.only = args["selftest"]
	tree.root.add_child(test)


func settings_from_args() -> Dictionary:
	var s := Defs.default_settings()
	var modes := {"ffa": Defs.MODE_FFA, "tdm": Defs.MODE_TDM, "ctf": Defs.MODE_CTF, "assault": Defs.MODE_ASSAULT, "survival": Defs.MODE_SURVIVAL,
		"mission": Defs.MODE_MISSION}
	s["mode"] = int(modes.get(str(args.get("mode", "tdm")), Defs.MODE_TDM))
	if s["mode"] == Defs.MODE_FFA:
		s["players_per_team"] = 12
	if args.has("map"):
		s["map"] = map_index(str(args["map"]))
	Defs.mode_defaults(s)
	if args.has("bots"):
		s["bot_count"] = int(args["bots"])
		s["fill_bots"] = int(args["bots"]) > 0
		s["players_per_team"] = maxi(s["players_per_team"], (int(args["bots"]) + 2) / (2 if Defs.has_team_choice(s["mode"]) else 1))
	if args.has("skill"):
		s["bot_skill"] = int(args["skill"])
	if args.has("novehicles"):
		s["vehicles"] = false
	if args.has("timelimit"):
		s["time_limit"] = int(args["timelimit"])
	return s


func _auto_start() -> void:
	if args.has("name"):
		Game.profile["name"] = str(args["name"])
	if args.has("third"):
		Game.options["third_person"] = true
	if args.has("join"):
		var err := Game.join(args["join"] if args["join"] != "" else "127.0.0.1")
		if err != "":
			push_error(err)
	elif args.has("host"):
		var err := Game.start_host(settings_from_args())
		if err != "":
			push_error(err)
	else:
		Game.start_solo(settings_from_args())


func _process(delta: float) -> void:
	_elapsed += delta
	var m := Game.current
	if args.has("autoplay") and m and is_instance_valid(m) and m.world and m.autoplay == null and m.local_id >= 0 and not m.is_client:
		var p := m.world.players[m.local_id]
		if not p.ready_to_spawn:
			m.world.select_class(m.local_id, int(args.get("class", "0")))
		p.bot_skill = Defs.SKILL_VETERAN
		m.autoplay = BotBrain.new(m.world, m.local_id, p.serial, 42)
	if m and is_instance_valid(m) and m.world and (args.has("cam") or args.has("look") or args.has("lookveh")):
		_place_camera(m)
	_focus_extras(m)
	# --hold=ACTION : une action tenue (scores : la carte tactique) ; --squadmenu=T : ouvre les ordres a l'escouade.
	if args.has("hold") and _elapsed > float(args.get("holdafter", "3")):
		Input.action_press(str(args["hold"]))
	if args.has("squadmenu") and not _squad_opened and _elapsed >= float(args["squadmenu"]) and m and is_instance_valid(m) and m.overlay \
			and m.commands_squad():
		_squad_opened = true
		m.overlay._open_squad()
	if args.has("board") and m and is_instance_valid(m) and m.world and m.local_id >= 0 and not m.is_client and _elapsed > 1.5:
		var me := m.world.players[m.local_id]
		if me.alive and not me.in_vehicle() and _elapsed < 3.0:
			m.world.board_vehicle(m.local_id, int(args["board"]))
		if me.in_vehicle() and _seat_switches < int(args.get("seat", "0")):
			_seat_switches += 1
			m.world._switch_seat(me)
	# Sans ecran de choix (essais sans affichage), la classe demandee est prise d'office.
	if args.has("class") and Game.headless and m and is_instance_valid(m) and m.world and m.me() and not m.me().ready_to_spawn and _elapsed >= _log_time:
		m.select_class(int(args["class"]))
	if args.has("netlog") and _elapsed >= _log_time:
		_log_time = _elapsed + 2.0
		if m and is_instance_valid(m) and m.world:
			var humans := 0
			var bots := 0
			var alive := 0
			for q in m.world.players:
				if q.active:
					bots += 1 if q.is_bot else 0
					humans += 0 if q.is_bot else 1
					alive += 1 if q.alive else 0
			var me := m.me()
			print("[%5.1f] %s id=%d humains=%d bots=%d vivants=%d scores=%s moi=%s" % [_elapsed, "client" if m.is_client else "hote", m.local_id,
				humans, bots, alive, str(m.world.team_scores), ("%s vie=%d tues=%d pos=%s" % [me.name, int(me.health), me.kills, str(me.pos.snapped(Vector3.ONE * 0.1))]) if me and me.active else "-"])
		else:
			print("[%5.1f] pas de partie (%s)" % [_elapsed, Game.message])
	if args.has("shot") and not _shot_done and _elapsed >= float(args.get("after", "6")):
		_shot_done = true
		await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		image.save_png(args["shot"])
		print("Capture : ", args["shot"])
		get_tree().quit()
	if args.has("mapinfo") and _elapsed > 2.5 and m and is_instance_valid(m) and m.world and m.world.map:
		args.erase("mapinfo")
		for i in Defs.MAX_VEHICLES:
			if m.world.vehicles[i].active:
				print("Vehicule %d : type %d en %s" % [i, m.world.vehicles[i].type, str(m.world.vehicles[i].pos.snapped(Vector3.ONE * 0.1))])
		for ladder: Dictionary in m.world.map.ladders:
			print("Echelle : ", ladder)
		for crate: Dictionary in m.world.map.ammo_crates:
			print("Caisse : ", crate)
		if m.me():
			print("Joueur local : %s, lacet %.0f" % [str(m.me().pos.snapped(Vector3.ONE * 0.1)), rad_to_deg(m.me().yaw)])
	if args.has("pause") and m and is_instance_valid(m) and m.world:
		var times := str(args["pause"]).split_floats(",")
		m.set_paused(_elapsed >= times[0] and (times.size() < 2 or _elapsed < times[1]))
	for e: Array in _events:      # --event : chaque evenement une fois, a son instant
		if float(e[1]) >= 0.0 and _elapsed >= float(e[1]) and m and is_instance_valid(m) and m.world and m.me() and not m.is_client:
			e[1] = -1.0
			m.world.push_event({"type": int(e[0]), "a": m.local_id, "b": -1, "team": m.me().team, "value": 0, "weapon": 0, "headshot": false,
				"name": "", "pos": m.me().pos + Defs.flat_forward(m.me().yaw) * 6.0})
	for s: Array in _sounds:      # --sound : chaque son une fois, a son instant
		if float(s[1]) >= 0.0 and _elapsed >= float(s[1]):
			s[1] = -1.0
			var ear := Sound.listener_transform()
			var angle := deg_to_rad(float(s[3]))
			Sound.play(s[0], null if float(s[2]) < 0.0 else ear * (Vector3(sin(angle), 0.0, -cos(angle)) * float(s[2])))
	if args.has("quit-after") and _elapsed >= float(args["quit-after"]):
		_save_recording()
		get_tree().quit()


## Options ajoutees pour la mise au point de l'affichage des soldats.
func _focus_extras(m: Match) -> void:
	if args.has("shots") and args.has("shot"):
		var times := str(args["shots"]).split_floats(",")
		if _shots_taken < times.size() and _elapsed >= times[_shots_taken]:
			_shots_taken += 1
			get_viewport().get_texture().get_image().save_png("%s_%d.png" % [str(args["shot"]).get_basename(), _shots_taken])
	if not _taps.is_empty():
		forced_buttons = _held_buttons
		for tap: Array in _taps:
			if _elapsed >= float(tap[1]) and _elapsed < float(tap[1]) + 0.2:
				forced_buttons |= int(tap[0])
	if args.has("cable") and not _cable_advanced and m and is_instance_valid(m) and m.world and not m.is_client:
		_cable_advanced = true
		m.world.tick += int(float(args["cable"]) * 60.0)
	if m == null or not is_instance_valid(m) or m.world == null or m.local_id < 0:
		return
	var me := m.world.players[m.local_id]
	# Appliques une fois la partie lancee (Game.save() est deja passe) : ni les options ni le
	# profil enregistres ne sont touches.
	if args.has("first"):
		Game.options["third_person"] = false
	if (args.has("primary") or args.has("vest")) and not _classes_forced and not m.is_client:
		_classes_forced = true
		for c: Dictionary in me.classes:
			if args.has("primary"):
				c["primary"] = int(args["primary"])
			if args.has("vest"):
				c["vest"] = int(args["vest"])
		if me.alive and args.has("primary"):      # deja apparu : l'arme en main est changee sur place
			var primary := Defs.weapon(int(args["primary"]))
			me.w_id[0] = int(args["primary"])
			me.w_mag[0] = int(primary["magazine"])
			me.w_res[0] = int(primary["reserve"])
	if args.has("tp") and not _teleported and not m.is_client and me.alive and _elapsed > 1.8:
		_teleported = true
		var v := str(args["tp"]).split_floats(",")
		me.pos = Vector3(v[0], v[1], v[2])
		me.prev_pos = me.pos
		me.view_pos = me.pos
		me.vel = Vector3.ZERO
		if v.size() > 3 and m.local:
			m.local.yaw = deg_to_rad(v[3])
	if m.local and me.alive and _elapsed > 1.8:
		if args.has("yaw"):
			m.local.yaw = deg_to_rad(float(args["yaw"]))
		if args.has("pitch"):
			m.local.pitch = deg_to_rad(float(args["pitch"]))
	if args.has("hitbox"):
		var used := 0
		for p in m.world.players:
			if not p.active or not p.alive:
				continue
			if used >= _boxes.size():
				var box := MeshInstance3D.new()
				box.mesh = BoxMesh.new()
				var material := StandardMaterial3D.new()
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				material.albedo_color = Color(1.0, 0.9, 0.1, 0.28)
				material.cull_mode = BaseMaterial3D.CULL_DISABLED
				box.material_override = material
				box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				m.add_child(box)
				_boxes.append(box)
			var node := _boxes[used]
			used += 1
			if not is_instance_valid(node):
				continue
			node.visible = true
			(node.mesh as BoxMesh).size = Vector3(Defs.PLAYER_HALF_WIDTH * 2.0, p.height(), Defs.PLAYER_HALF_WIDTH * 2.0)
			node.position = p.view_pos + Vector3(0, p.height() * 0.5, 0)
		for i in range(used, _boxes.size()):
			if is_instance_valid(_boxes[i]):
				_boxes[i].visible = false


func _place_camera(m: Match) -> void:
	if _camera == null or not is_instance_valid(_camera):
		_camera = Camera3D.new()
		_camera.fov = 50.0
		_camera.far = 1500.0
		m.add_child(_camera)
	_camera.make_current()
	var from := Vector3(0, 30, 60)
	var target := Vector3.ZERO
	var dist := float(args.get("dist", "3"))
	if args.has("cam"):
		var v := str(args["cam"]).split_floats(",")
		from = Vector3(v[0], v[1], v[2])
		target = Vector3(v[3], v[4], v[5])
	elif args.has("look"):
		var p := m.world.players[int(args["look"])]
		target = p.view_pos + Vector3(0, 1.1, 0)
		var side := float(args.get("side", "0.5"))
		from = target + Defs.flat_forward(p.yaw + side) * dist + Vector3(0, 0.4, 0)
	else:
		var v := m.world.vehicles[int(args["lookveh"])]
		target = v.view_pos + Vector3(0, 1.0, 0)
		from = target + Defs.flat_forward(v.yaw + float(args.get("side", "0.7"))) * dist * 2.5 + Vector3(0, 2.0, 0)
	if from.distance_to(target) > 0.01:
		_camera.global_transform = Transform3D(Basis.IDENTITY, from).looking_at(target, Vector3.UP)


func _capture(file: String) -> void:
	await get_tree().create_timer(0.7, true, false, true).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(str(args["uitest"]) + "/" + file + ".png")
	print("Capture : ", file)


## Passe par tous les ecrans du jeu : une faute dans l'un d'eux s'arrete ici, avec son message.
func _ui_test() -> void:
	await get_tree().create_timer(1.5).timeout
	var menu: Node = get_tree().current_scene
	await _capture("menu")
	menu._open(menu._match_setup(false))
	await _capture("menu_solo")
	menu._open(menu._match_setup(true))
	await _capture("menu_heberger")
	menu._open(menu._join())
	await _capture("menu_rejoindre")
	menu._open(menu._classes())
	await _capture("menu_classes")
	menu._open(UiKit.settings(menu._close))
	await _capture("menu_reglages")
	Game.start_solo(settings_from_args())
	await get_tree().create_timer(1.5).timeout
	var m := Game.current
	await _capture("jeu_classes")
	m.overlay._show(Overlay.PAUSE)
	await _capture("jeu_pause")
	m.overlay._show(Overlay.SETTINGS)
	await _capture("jeu_reglages")
	m.overlay._show(Overlay.HELP)
	await _capture("jeu_commandes")
	m.overlay._show(Overlay.CLASSES)
	m.select_class(2)
	m.overlay._show(Overlay.NONE)
	await get_tree().create_timer(6.0).timeout
	m.hud.show_help = true
	m.hud.show_perf = true
	await _capture("jeu_aide")
	m.hud.show_help = false
	m.world.kill_player(m.local_id, (m.local_id + 1) % 8, Defs.W_LMG, false)
	await _capture("jeu_mort")
	m.world.end_match(Defs.Team.RED)
	await _capture("jeu_fin")
	Game.leave("Essai des écrans terminé.")
	await _capture("menu_message")
	get_tree().quit()


func _discover() -> void:
	print("Recherche : ", "ouverte" if Net.start_discovery() else "port occupe")
	await get_tree().create_timer(4.0).timeout
	print("Parties trouvees : ", Net.servers)
	get_tree().quit()


## Souris et touches passent par le vrai chemin d'entree (Input) : on verifie le sens de chacune.
func _input_test() -> void:
	await get_tree().create_timer(3.0).timeout
	var m := Game.current
	var me := m.me()
	var ok := true
	var report := func(good: bool, text: String) -> void:
		print("  ", "ok     " if good else "ECHEC  ", text)
		if not good:
			ok = false
	report.call(me.alive and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "en jeu, souris capturee")
	var yaw0 := m.local.yaw
	var pitch0 := m.local.pitch
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(200, -100)
	Input.parse_input_event(motion)
	await get_tree().create_timer(0.3).timeout
	var right_of := Defs.flat_right(yaw0)
	report.call(Defs.flat_forward(m.local.yaw).dot(right_of) > 0.1, "souris a droite : la vue tourne a droite")
	report.call(m.local.pitch > pitch0 + 0.05, "souris vers le haut : la vue monte")
	for step: Array in [["move_forward", Vector2(0, 1)], ["move_right", Vector2(1, 0)], ["move_back", Vector2(0, -1)], ["move_left", Vector2(-1, 0)]]:
		var from := me.pos
		var yaw := m.local.yaw
		Input.action_press(step[0])
		await get_tree().create_timer(0.8).timeout
		Input.action_release(step[0])
		var moved := me.pos - from
		var along := Vector2(moved.dot(Defs.flat_right(yaw)), moved.dot(Defs.flat_forward(yaw)))
		report.call(along.dot(step[1]) > 1.5 and absf(along.dot(Vector2(step[1].y, -step[1].x))) < 0.5, "%s : %.1f m dans le bon sens" % [step[0], along.dot(step[1])])
		await get_tree().create_timer(0.3).timeout
	var shots := me.shot_counter
	Input.action_press("fire")
	await get_tree().create_timer(0.5).timeout
	Input.action_release("fire")
	report.call(me.shot_counter != shots, "tir : %d coups" % ((me.shot_counter - shots) & 0xFF))
	Input.action_press("jump")
	await get_tree().create_timer(0.25).timeout
	Input.action_release("jump")
	report.call(not me.on_ground, "saut")
	await get_tree().create_timer(0.8).timeout
	var press := InputEventAction.new()
	press.action = "crouch"
	press.pressed = true
	Input.parse_input_event(press)
	await get_tree().create_timer(0.4).timeout
	report.call(me.crouching, "accroupi (bascule)")
	press = InputEventAction.new()
	press.action = "next_weapon"
	press.pressed = true
	Input.parse_input_event(press)
	await get_tree().create_timer(0.6).timeout
	report.call(me.slot == 1, "changement d'arme")
	press = InputEventAction.new()
	press.action = "pause"
	press.pressed = true
	Input.parse_input_event(press)
	await get_tree().create_timer(0.3).timeout
	report.call(m.overlay.is_open() and get_tree().paused and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Echap : pause, temps arrete, souris libre")
	print("Essai des entrees : ", "tout passe" if ok else "ECHECS")
	get_tree().quit(0 if ok else 1)


func map_index(text: String) -> int:
	for i in Defs.MAPS.size():
		if Defs.MAPS[i]["key"] == text:
			return i
	return clampi(int(text), 0, Defs.MAPS.size() - 1)


## Cuit les maillages de navigation (a pied, en jeep) de chaque carte et les range a cote de sa scene.
func _bake_nav() -> void:
	var wanted := str(args["bake-nav"])
	for entry: Dictionary in Defs.MAPS:
		if wanted != "" and wanted != entry["key"]:
			continue
		for vehicle in [false, true]:
			var path: String = "%s_nav_%s.res" % [str(entry["scene"]).get_basename(), "v" if vehicle else "s"]
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		var root: Node3D = (load(entry["scene"]) as PackedScene).instantiate()
		root.set_meta("skip_nav", true)
		get_tree().root.add_child(root)
		await get_tree().physics_frame
		await get_tree().physics_frame
		for vehicle in [false, true]:
			var start := Time.get_ticks_msec()
			var mesh: NavTiles = root.bake_navigation(vehicle)
			var err := ResourceSaver.save(mesh, root.nav_path(vehicle), ResourceSaver.FLAG_COMPRESS)
			print("%s %s : %d dalles, %d polygones, %d ms%s" % [entry["key"], "jeep" if vehicle else "pied", mesh.meshes.size(), mesh.polygon_count(),
				Time.get_ticks_msec() - start, "" if err == OK else " ECHEC %d" % err])
		root.queue_free()
		await get_tree().process_frame
	get_tree().quit()


func _run_maptest() -> void:
	var tree := get_tree()
	if tree.current_scene:
		tree.current_scene.queue_free()
	var test: Node = load("res://scripts/dev/maptest.gd").new()
	test.only = args["maptest"]
	tree.root.add_child(test)
