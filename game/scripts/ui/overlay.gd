class_name Overlay
extends CanvasLayer
## Ecrans par-dessus le jeu : choix de la classe, pause, reglages, commandes. Quand l'un d'eux est
## ouvert, la souris est libre et le soldat ne recoit plus d'ordres. En solo, la pause arrete le temps.

enum { NONE, CLASSES, PAUSE, SETTINGS, HELP, SQUAD }

var game: Match
var state := NONE
# Ordres a l'escouade : ce que designait le reticule a l'ouverture du menu.
var squad_point := Vector3.ZERO
var squad_point_valid := false
var squad_target := -1
var _shade: ColorRect
var _holder: CenterContainer
var _bottom: CenterContainer      # barre des ordres, en bas de l'ecran : le jeu reste visible
var _orders: Array[Button] = []


func setup(p_game: Match) -> void:
	game = p_game


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_shade = ColorRect.new()
	_shade.color = Color(0, 0, 0, 0.55)
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_shade)
	_holder = CenterContainer.new()
	_holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	_holder.theme = UiKit.theme()
	add_child(_holder)
	_bottom = CenterContainer.new()
	_bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_bottom.offset_top = -150.0
	_bottom.offset_bottom = -70.0
	_bottom.theme = UiKit.theme()
	add_child(_bottom)
	_show(NONE)
	# Au debut, un humain choisit sa classe avant d'apparaitre (sauf essais automatiques).
	var me := game.me()
	if Dev.args.has("class"):
		game.select_class(int(Dev.args["class"]))
	elif me and not me.ready_to_spawn and not Dev.args.has("autoplay"):
		_show(CLASSES)


func is_open() -> bool:
	return state != NONE


func _process(_dt: float) -> void:
	if state == SQUAD and not game.commands_squad():
		_show(NONE)      # le chef est tombe, ou la mission est finie


func _unhandled_input(event: InputEvent) -> void:
	if state == SQUAD:
		# T (ou Echap) a nouveau : on referme ; 1 a 6 : l'ordre.
		if event.is_action_pressed("squad_menu") or event.is_action_pressed("pause"):
			_show(NONE)
			get_viewport().set_input_as_handled()
			return
		for i in _orders.size():
			if event.is_action_pressed("order_%d" % (i + 1)) and event is InputEventKey:
				if not _orders[i].disabled:
					_orders[i].pressed.emit()
				get_viewport().set_input_as_handled()
				return
		return
	if event.is_action_pressed("squad_menu") and state == NONE and game.commands_squad():
		_open_squad()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause"):
		if state == NONE:
			_show(PAUSE)
		elif state == CLASSES and game.me() and not game.me().ready_to_spawn:
			_show(PAUSE)
		elif state == SETTINGS or state == HELP:
			_show(PAUSE)
		else:
			_show(NONE)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("class_menu") and state == NONE:
		_show(CLASSES)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and state == NONE and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED      # la fenetre a perdu la souris : un clic la reprend


func _show(next: int) -> void:
	state = next
	for child in _holder.get_children():
		child.queue_free()
	for child in _bottom.get_children():
		child.queue_free()
	_orders.clear()
	var open := state != NONE
	var covering := open and state != SQUAD      # les ordres laissent voir le jeu et son affichage
	_shade.visible = covering
	_holder.visible = covering
	_bottom.visible = state == SQUAD
	if game.local:
		game.local.input_enabled = not open
	if game.hud:
		game.hud.hidden = covering
	game.set_paused(state in [PAUSE, SETTINGS, HELP])
	if Game.headless:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	match state:
		CLASSES:
			_holder.add_child(UiKit.panel(_classes()))
		PAUSE:
			_holder.add_child(UiKit.panel(_pause()))
		SQUAD:
			_bottom.add_child(_squad())
		SETTINGS:
			_holder.add_child(UiKit.panel(UiKit.settings(func() -> void: _show(PAUSE))))
		HELP:
			var box := UiKit.column(10)
			box.add_child(UiKit.title("Commandes"))
			box.add_child(UiKit.controls_help())
			box.add_child(UiKit.gap(6.0))
			var back := UiKit.button("Retour", func() -> void: _show(PAUSE))
			box.add_child(back)
			back.grab_focus.call_deferred()
			_holder.add_child(UiKit.panel(box))


func _classes() -> Control:
	var box := UiKit.column(8)
	box.add_child(UiKit.title("Choisissez votre classe"))
	var me := game.me()
	box.add_child(UiKit.label("Elle s'applique à la prochaine apparition." if me and me.ready_to_spawn else "Trois tenues, trois façons de se battre.", 18, UiKit.DIM))
	box.add_child(UiKit.gap(8.0))
	# chez un client, le soldat recu de l'hote ne porte pas ses classes : ce sont celles du profil
	var classes: Array = me.classes if me and not me.classes.is_empty() else Game.profile["classes"]
	var first: Button
	for i in classes.size():
		var c: Dictionary = classes[i]
		var w := Defs.weapon(c["primary"])
		var vest := int(c["vest"])
		var detail := "%s + SAP-9 · gilet %s" % [w["name"], String(Defs.VEST_NAMES[vest]).to_lower()]
		var style: String = ["rapide, plus fragile", "équilibré", "résistant, plus lent"][vest]
		var item := UiKit.button("%d   %s\n      %s — %s" % [i + 1, c["name"], detail, style], func() -> void:
			game.select_class(i)
			_show(NONE), 22)
		box.add_child(item)
		if first == null or (me and me.pending_class == i):
			first = item
	box.add_child(UiKit.gap(6.0))
	box.add_child(UiKit.label(String(Defs.weapon(classes[0]["primary"])["description"]) if classes.size() > 0 else "", 16, UiKit.DIM))
	if first:
		first.grab_focus.call_deferred()
	return box


func _pause() -> Control:
	var box := UiKit.column(6)
	var w := game.world
	box.add_child(UiKit.title("Pause" if game.solo else "Menu"))
	box.add_child(UiKit.label("%s · %s%s" % [Defs.MODE_NAMES[int(w.settings["mode"])], w.map.name, "" if game.solo else " · la partie continue"], 18, UiKit.DIM))
	box.add_child(UiKit.gap(10.0))
	var resume := UiKit.button("Reprendre", func() -> void: _show(NONE))
	box.add_child(resume)
	box.add_child(UiKit.button("Changer de classe", func() -> void: _show(CLASSES)))
	var me := game.me()
	if me and Defs.has_team_choice(w.settings["mode"]):
		var other := Defs.Team.BLUE if me.team == Defs.Team.RED else Defs.Team.RED
		var change := UiKit.button("Passer chez les %s" % ("Bleus" if other == Defs.Team.BLUE else "Rouges"), func() -> void:
			game.change_team(other)
			_show(NONE))
		change.disabled = not w.can_join_team(me.id, other)
		box.add_child(change)
	box.add_child(UiKit.button("Réglages", func() -> void: _show(SETTINGS)))
	box.add_child(UiKit.button("Commandes", func() -> void: _show(HELP)))
	box.add_child(UiKit.gap(8.0))
	box.add_child(UiKit.button("Quitter la partie", func() -> void: Game.leave()))
	resume.grab_focus.call_deferred()
	return box


# ---------------------------------------------------------------------------
# Ordres a l'escouade (mission)
# ---------------------------------------------------------------------------

## Ouvre le menu des ordres : « Allez la » vise le sol que montre le reticule (150 m au plus),
## « Eliminez » l'ennemi en vue le plus pres du reticule (3 degres).
func _open_squad() -> void:
	var w := game.world
	var me := game.me()
	var eye := me.eye_pos()
	var dir := Defs.forward(me.yaw, me.pitch)
	var hit := w.trace(eye, dir, 150.0, me.id, -1, false)
	squad_point_valid = bool(hit["hit"]) and (hit["normal"] as Vector3).y > 0.5      # un sol, pas un mur
	squad_point = hit["point"]
	squad_target = -1
	var best := cos(deg_to_rad(3.0))
	for q in w.players:
		if not q.active or not q.alive or q.team != Defs.MISSION_ENEMY:
			continue
		var to := q.chest_pos() - eye
		var d := to.length()
		var c := dir.dot(to / maxf(d, 0.01))
		if d < 150.0 and c > best and w.line_of_sight(eye, q.chest_pos()):
			best = c
			squad_target = q.id
	_show(SQUAD)


func _squad() -> Control:
	var ms := game.world.mission
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var entries := [["1  SUIVEZ-MOI", MissionState.ORDER_FOLLOW, true], ["2  EN POSITION", MissionState.ORDER_HOLD, true],
		["3  ALLEZ LÀ", MissionState.ORDER_MOVE, squad_point_valid], ["4  OBJECTIF", MissionState.ORDER_OBJECTIVE, true],
		["5  ÉLIMINEZ", MissionState.ORDER_ELIMINATE, squad_target >= 0]]
	for entry: Array in entries:
		var order: int = entry[1]
		var item := UiKit.button(entry[0], func() -> void:
			game.order_squad(order, squad_point, squad_target)
			_show(NONE), 20)
		item.disabled = not entry[2]
		row.add_child(item)
		_orders.append(item)
	var hold := ms.hold_fire
	var rule := UiKit.button("6  TIR LIBRE" if hold else "6  NE TIREZ PAS", func() -> void:
		game.set_squad_hold_fire(not hold)
		_show(NONE), 20)
	row.add_child(rule)
	_orders.append(rule)
	# Selection de depart : l'ordre en cours.
	var selected := clampi(ms.order, 0, 4)
	if _orders[selected].disabled:
		selected = 0
	_orders[selected].grab_focus.call_deferred()
	return row
