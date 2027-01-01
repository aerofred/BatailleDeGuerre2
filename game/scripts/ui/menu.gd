extends Control
## Ecran d'accueil : partie solo, hebergement et recherche d'une partie sur le reseau local,
## classes du joueur, reglages. Le Terrain d'essai tourne lentement en fond.

const DURATIONS := [0, 300, 600, 900, 1200, 1800]
const DURATION_NAMES := ["Sans limite", "5 minutes", "10 minutes", "15 minutes", "20 minutes", "30 minutes"]

var _content: MarginContainer
var _main_buttons: VBoxContainer
var _camera: Camera3D
var _angle := 0.6
var _settings: Dictionary
var _servers: VBoxContainer
var _status: Label
var _first_main: Button


func _ready() -> void:
	theme = UiKit.theme()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = false
	_settings = Game.match_settings.duplicate()
	if not Game.headless:
		_build_backdrop()
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.04, 0.5)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var left := MarginContainer.new()
	left.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	left.custom_minimum_size = Vector2(520.0, 0.0)
	left.add_theme_constant_override("margin_left", 80)
	left.add_theme_constant_override("margin_top", 90)
	add_child(left)
	_main_buttons = UiKit.column(4)
	left.add_child(_main_buttons)
	_main_buttons.add_child(UiKit.label("BATAILLE DE", 34, UiKit.ACCENT, true))
	_main_buttons.add_child(UiKit.label("GUERRE 2", 84, Color.WHITE, true))
	_main_buttons.add_child(UiKit.label("Six cartes, six modes, trois missions", 18, UiKit.DIM))
	_main_buttons.add_child(UiKit.gap(34.0))
	_first_main = UiKit.button("Partie solo", func() -> void: _open(_match_setup(false)), 30)
	_main_buttons.add_child(_first_main)
	_main_buttons.add_child(UiKit.button("Héberger une partie", func() -> void: _open(_match_setup(true)), 30))
	_main_buttons.add_child(UiKit.button("Rejoindre une partie", func() -> void: _open(_join()), 30))
	_main_buttons.add_child(UiKit.button("Classes", func() -> void: _open(_classes()), 30))
	_main_buttons.add_child(UiKit.button("Réglages", func() -> void: _open(UiKit.settings(_close)), 30))
	_main_buttons.add_child(UiKit.button("Quitter", func() -> void: get_tree().quit(), 30))
	_main_buttons.add_child(UiKit.gap(20.0))
	_main_buttons.add_child(UiKit.label("Joueur : %s" % Game.profile["name"], 17, UiKit.DIM))
	_content = MarginContainer.new()
	_content.set_anchors_preset(Control.PRESET_FULL_RECT)
	_content.add_theme_constant_override("margin_left", 640)
	_content.add_theme_constant_override("margin_top", 90)
	_content.add_theme_constant_override("margin_right", 80)
	_content.add_theme_constant_override("margin_bottom", 60)
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content)
	Net.servers_changed.connect(_refresh_servers)
	if Game.message != "":
		var box := UiKit.column(10)
		box.add_child(UiKit.title("Partie terminée", 32))
		box.add_child(UiKit.label(Game.message, 20))
		box.add_child(UiKit.button("Fermer", _close))
		Game.message = ""
		_open(box)
	else:
		_first_main.grab_focus.call_deferred()


func _exit_tree() -> void:
	Net.stop_discovery()


func _build_backdrop() -> void:
	var scene := load(Defs.MAPS[0]["scene"]) as PackedScene
	if scene == null:
		return
	add_child(scene.instantiate())
	_camera = Camera3D.new()
	_camera.fov = 50.0
	_camera.far = 1500.0
	add_child(_camera)
	_camera.make_current()


func _process(dt: float) -> void:
	if _camera:
		_angle += dt * 0.035
		var from := Vector3(cos(_angle) * 64.0, 17.0, sin(_angle) * 52.0)
		_camera.global_transform = Transform3D(Basis.IDENTITY, from).looking_at(Vector3(0, 3.0, 0), Vector3.UP)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _content.get_child_count() > 0:
		_close()
		get_viewport().set_input_as_handled()


func _open(content: Control) -> void:
	Net.stop_discovery()
	for child in _content.get_children():
		child.queue_free()
	var holder := UiKit.panel(content)
	holder.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	holder.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_content.add_child(holder)


func _close() -> void:
	Net.stop_discovery()
	for child in _content.get_children():
		child.queue_free()
	_first_main.grab_focus.call_deferred()


# ---------------------------------------------------------------------------
# Preparation d'une partie (solo ou hebergee)
# ---------------------------------------------------------------------------

func _match_setup(hosting: bool) -> Control:
	var s := _settings
	var mode := int(s["mode"])
	var team_mode := Defs.is_team_mode(mode)
	var box := UiKit.column(6)
	box.add_child(UiKit.title("Héberger une partie" if hosting else "Partie solo"))
	box.add_child(UiKit.label(Defs.MODE_DESCRIPTIONS[mode], 17, UiKit.DIM))
	box.add_child(UiKit.gap(6.0))
	var mode_row := UiKit.choice_row("Mode de jeu", Defs.MODE_NAMES, mode, func(i: int) -> void:
		s["mode"] = i
		Defs.mode_defaults(s)
		# La carte suit le mode : la mission a les siennes, le Val de Corre ne sert qu'a elle.
		if not Defs.maps_for_mode(i).has(int(s["map"])):
			s["map"] = Defs.maps_for_mode(i)[0]
		if i == Defs.MODE_FFA:
			s["players_per_team"] = maxi(int(s["players_per_team"]), 8)
		elif i == Defs.MODE_SURVIVAL or i == Defs.MODE_MISSION:
			s["players_per_team"] = mini(int(s["players_per_team"]), 8)
		else:
			s["players_per_team"] = mini(int(s["players_per_team"]), 16)
		_open(_match_setup(hosting)))
	box.add_child(mode_row)
	var maps := Defs.maps_for_mode(mode)
	if not maps.has(int(s["map"])):
		s["map"] = maps[0]
	var map_names := []
	for index: int in maps:
		map_names.append(Defs.MAPS[index]["name"])
	box.add_child(UiKit.choice_row("Carte", map_names, maps.find(int(s["map"])), func(i: int) -> void: s["map"] = maps[i]))
	var count := func(v: float) -> String: return str(roundi(v))
	var one_side := mode == Defs.MODE_SURVIVAL or mode == Defs.MODE_MISSION      # tous les humains du meme cote
	var players_label := "Joueurs au maximum"
	if mode == Defs.MODE_MISSION:
		players_label = "Escouade (joueurs et bots)"
	elif mode == Defs.MODE_SURVIVAL:
		players_label = "Défenseurs (joueurs et bots)"
	elif team_mode:
		players_label = "Joueurs par équipe"
	box.add_child(UiKit.slider_row(players_label, 2.0 if mode == Defs.MODE_FFA else 1.0, 8.0 if one_side else (16.0 if team_mode else 32.0),
		1.0, s["players_per_team"], count, func(v: float) -> void: s["players_per_team"] = roundi(v)))
	box.add_child(UiKit.slider_row("Coéquipiers bots" if one_side else "Bots", 0.0, 7.0 if one_side else 31.0, 1.0, mini(int(s["bot_count"]), 7 if one_side else 31),
		count, func(v: float) -> void:
			s["bot_count"] = roundi(v)
			s["fill_bots"] = roundi(v) > 0))
	box.add_child(UiKit.choice_row("Niveau des bots", Defs.SKILL_NAMES, s["bot_skill"], func(i: int) -> void: s["bot_skill"] = i))
	if mode == Defs.MODE_ASSAULT:
		box.add_child(UiKit.slider_row("Tenir un point", 5.0, 30.0, 1.0, s["assault_hold"], func(v: float) -> String: return "%d s" % roundi(v),
			func(v: float) -> void: s["assault_hold"] = roundi(v)))
	if mode == Defs.MODE_SURVIVAL:
		box.add_child(UiKit.slider_row("Vagues à repousser", 3.0, 20.0, 1.0, s["survival_waves"], count, func(v: float) -> void: s["survival_waves"] = roundi(v)))
	if mode != Defs.MODE_SURVIVAL and mode != Defs.MODE_MISSION:
		box.add_child(UiKit.choice_row("Durée", DURATION_NAMES, maxi(0, DURATIONS.find(int(s["time_limit"]))), func(i: int) -> void: s["time_limit"] = DURATIONS[i]))
	if mode == Defs.MODE_FFA or mode == Defs.MODE_TDM:
		box.add_child(UiKit.slider_row("Score à atteindre", 0.0, 200.0, 5.0, s["score_limit"],
			func(v: float) -> String: return "sans limite" if roundi(v) == 0 else str(roundi(v)), func(v: float) -> void: s["score_limit"] = roundi(v)))
	elif mode == Defs.MODE_CTF:
		box.add_child(UiKit.slider_row("Captures pour gagner", 1.0, 10.0, 1.0, s["score_limit"], count, func(v: float) -> void: s["score_limit"] = roundi(v)))
	box.add_child(UiKit.slider_row("Réapparition", 0.0, 15.0, 1.0, s["respawn_delay"], func(v: float) -> String: return "%d s" % roundi(v),
		func(v: float) -> void: s["respawn_delay"] = roundi(v)))
	box.add_child(UiKit.toggle_row("Véhicules", s["vehicles"], func(v: bool) -> void: s["vehicles"] = v))
	box.add_child(UiKit.toggle_row("Vue à la 3e personne permise", s["third_person"], func(v: bool) -> void: s["third_person"] = v))
	if team_mode:
		box.add_child(UiKit.toggle_row("Tir ami", s["friendly_fire"], func(v: bool) -> void: s["friendly_fire"] = v))
	if hosting:
		box.add_child(UiKit.slider_row("Joueurs humains au maximum", 1.0, 32.0, 1.0, s["max_humans"], count, func(v: float) -> void: s["max_humans"] = roundi(v)))
	box.add_child(UiKit.gap(8.0))
	_status = UiKit.label("", 17, UiKit.RED)
	var go := UiKit.button("Héberger" if hosting else "Lancer la partie", func() -> void:
		if hosting:
			var err := Game.start_host(s)
			if err != "":
				_status.text = err
		else:
			Game.start_solo(s), 28)
	box.add_child(go)
	if hosting:
		box.add_child(UiKit.label("Port %d (UDP). Les joueurs du réseau local verront la partie dans « Rejoindre »." % Defs.GAME_PORT, 15, UiKit.DIM))
	box.add_child(_status)
	box.add_child(UiKit.button("Retour", _close))
	go.grab_focus.call_deferred()
	return box


# ---------------------------------------------------------------------------
# Rejoindre
# ---------------------------------------------------------------------------

func _join() -> Control:
	var box := UiKit.column(8)
	box.add_child(UiKit.title("Rejoindre une partie"))
	box.add_child(UiKit.label("Parties trouvées sur le réseau local", 17, UiKit.DIM))
	_servers = UiKit.column(2)
	_servers.custom_minimum_size = Vector2(640.0, 150.0)
	box.add_child(_servers)
	box.add_child(UiKit.gap(6.0))
	box.add_child(UiKit.label("Ou par adresse", 17, UiKit.DIM))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 14)
	var address := LineEdit.new()
	address.placeholder_text = "192.168.1.20"
	address.custom_minimum_size = Vector2(320.0, 0.0)
	address.add_theme_font_size_override("font_size", 22)
	line.add_child(address)
	_status = UiKit.label("", 17, UiKit.DIM)
	var connect_to := func(target: String) -> void:
		if target.strip_edges() == "":
			return
		var err := Game.join(target)
		_status.text = err if err != "" else "Connexion à %s…" % target.strip_edges()
	line.add_child(UiKit.button("Se connecter", func() -> void: connect_to.call(address.text)))
	address.text_submitted.connect(func(text: String) -> void: connect_to.call(text))
	box.add_child(line)
	box.add_child(_status)
	box.add_child(UiKit.button("Retour", _close))
	# L'ecoute ne commence qu'une fois l'ecran ouvert (ouvrir un ecran arrete la recherche).
	(func() -> void:
		if not Net.start_discovery():
			_status.text = "Recherche impossible : le port %d est déjà utilisé sur cette machine." % Defs.DISCOVERY_PORT
		_refresh_servers()).call_deferred()
	return box


func _refresh_servers() -> void:
	if _servers == null or not is_instance_valid(_servers):
		return
	for child in _servers.get_children():
		child.queue_free()
	if Net.servers.is_empty():
		_servers.add_child(UiKit.label("Recherche en cours…", 20, UiKit.DIM))
		return
	for address: String in Net.servers:
		var info: Dictionary = Net.servers[address]
		var mode := clampi(int(info.get("mode", 0)), 0, Defs.MODE_COUNT - 1)
		var text := "%s — %s · %s · %d/%d joueurs, %d bots   (%s)" % [info.get("name", "Partie"), Defs.MODE_NAMES[mode], info.get("map", ""),
			int(info.get("players", 0)), int(info.get("max", 0)), int(info.get("bots", 0)), address]
		var target := address
		_servers.add_child(UiKit.button(text, func() -> void:
			var err := Game.join(target)
			_status.text = err if err != "" else "Connexion à %s…" % target, 20))
	if _servers.get_child_count() > 0:
		(_servers.get_child(_servers.get_child_count() - 1) as Control).grab_focus.call_deferred()


# ---------------------------------------------------------------------------
# Classes
# ---------------------------------------------------------------------------

func _classes() -> Control:
	var profile: Dictionary = Game.profile
	var box := UiKit.column(6)
	box.add_child(UiKit.title("Classes"))
	var name_line := HBoxContainer.new()
	name_line.add_theme_constant_override("separation", 16)
	var name_label := UiKit.label("Nom du joueur", 20)
	name_label.custom_minimum_size = Vector2(230.0, 0.0)
	name_line.add_child(name_label)
	var name_edit := LineEdit.new()
	name_edit.text = profile["name"]
	name_edit.max_length = Defs.MAX_NAME_LENGTH
	name_edit.custom_minimum_size = Vector2(280.0, 0.0)
	name_edit.text_changed.connect(func(text: String) -> void: profile["name"] = text)
	name_line.add_child(name_edit)
	box.add_child(name_line)
	var weapon_names := []
	for id: int in Defs.PRIMARY_WEAPONS:
		weapon_names.append(Defs.weapon(id)["name"])
	var skin_names := []
	for skin: Dictionary in Defs.SKINS:
		skin_names.append(skin["name"])
	var classes: Array = profile["classes"]
	for i in classes.size():
		var c: Dictionary = classes[i]
		box.add_child(UiKit.gap(6.0))
		box.add_child(UiKit.label("Classe %d — %s" % [i + 1, c["name"]], 22, UiKit.ACCENT, true))
		box.add_child(UiKit.choice_row("Arme principale", weapon_names, Defs.PRIMARY_WEAPONS.find(int(c["primary"])),
			func(k: int) -> void: c["primary"] = Defs.PRIMARY_WEAPONS[k], 230.0))
		box.add_child(UiKit.choice_row("Gilet", ["Léger — rapide, fragile", "Assaut — équilibré", "Lourd — résistant, lent"], c["vest"],
			func(k: int) -> void: c["vest"] = k, 230.0))
		box.add_child(UiKit.choice_row("Tenue", skin_names, c["skin"], func(k: int) -> void: c["skin"] = k, 230.0))
	box.add_child(UiKit.gap(8.0))
	box.add_child(UiKit.label("Arme de poing SAP-9 (à silencieux en raid), couteau et 3 grenades pour tous.", 16, UiKit.DIM))
	var back := UiKit.button("Enregistrer", func() -> void:
		Game.profile = Defs.sanitize_profile(profile)
		Game.save()
		_close())
	box.add_child(back)
	back.grab_focus.call_deferred()
	return box
