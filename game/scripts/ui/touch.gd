class_name TouchControls
extends CanvasLayer
## Commandes tactiles (tablette, telephone) : un manche a gauche pour se deplacer, un glisser a
## droite pour regarder, et des boutons. N'existe que si l'ecran est tactile.
## Non essaye sur un appareil pour l'instant : le jeu vise d'abord le PC.

const STICK_RADIUS := 110.0
const BUTTONS := [
	# [texte, bouton de commande, position depuis le coin bas droit, rayon]
	["TIR", Defs.BTN_FIRE, Vector2(-190, -210), 78.0], ["VISER", Defs.BTN_AIM, Vector2(-360, -120), 56.0],
	["SAUT", Defs.BTN_JUMP, Vector2(-90, -380), 56.0], ["ACCR.", Defs.BTN_CROUCH, Vector2(-230, -420), 50.0],
	["RECH.", Defs.BTN_RELOAD, Vector2(-380, -300), 48.0], ["ARME", Defs.BTN_NEXT_WEAPON, Vector2(-500, -200), 46.0],
	["GREN.", Defs.BTN_GRENADE, Vector2(-500, -80), 46.0], ["COUT.", Defs.BTN_MELEE, Vector2(-620, -80), 46.0],
	["MONTER", Defs.BTN_USE, Vector2(-90, -540), 52.0], ["PLACE", Defs.BTN_SWITCH_SEAT, Vector2(-230, -570), 46.0],
]

var move := Vector2.ZERO            # x : droite, y : avant
var _canvas: Control
var _stick_touch := -1
var _stick_origin := Vector2.ZERO
var _look_touch := -1
var _look := Vector2.ZERO
var _held := {}                     # doigt -> indice de bouton
var _sprint := false


func _ready() -> void:
	layer = 6
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw)
	add_child(_canvas)


func buttons() -> int:
	var out := Defs.BTN_SPRINT if _sprint else 0
	for finger: int in _held:
		out |= int(BUTTONS[_held[finger]][1])
	return out


func take_look() -> Vector2:
	var d := _look
	_look = Vector2.ZERO
	return d


func _button_at(pos: Vector2) -> int:
	var corner := _canvas.size
	for i in BUTTONS.size():
		if pos.distance_to(corner + (BUTTONS[i][2] as Vector2)) <= float(BUTTONS[i][3]) * 1.15:
			return i
	return -1


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var pos: Vector2 = event.position
		if event.pressed:
			var button := _button_at(pos)
			if button >= 0:
				_held[event.index] = button
			elif pos.x < _canvas.size.x * 0.4 and _stick_touch < 0:
				_stick_touch = event.index
				_stick_origin = pos
			elif _look_touch < 0:
				_look_touch = event.index
		else:
			_held.erase(event.index)
			if event.index == _stick_touch:
				_stick_touch = -1
				move = Vector2.ZERO
				_sprint = false
			if event.index == _look_touch:
				_look_touch = -1
		_canvas.queue_redraw()
	elif event is InputEventScreenDrag:
		if event.index == _stick_touch:
			var d: Vector2 = (event.position - _stick_origin) / STICK_RADIUS
			_sprint = d.length() > 1.35 and d.y < -0.8      # manche pousse a fond vers l'avant : course
			if d.length() > 1.0:
				d = d.normalized()
			move = Vector2(d.x, -d.y)
			_canvas.queue_redraw()
		elif event.index == _look_touch or _held.has(event.index):
			_look += event.relative      # on peut viser en gardant le doigt sur le bouton de tir


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var corner := _canvas.size
	for i in BUTTONS.size():
		var center: Vector2 = corner + (BUTTONS[i][2] as Vector2)
		var radius: float = BUTTONS[i][3]
		var down := i in _held.values()
		_canvas.draw_circle(center, radius, Color(1, 1, 1, 0.28 if down else 0.12))
		_canvas.draw_arc(center, radius, 0.0, TAU, 40, Color(1, 1, 1, 0.5), 2.0, true)
		var text: String = BUTTONS[i][0]
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
		_canvas.draw_string(font, center + Vector2(-width * 0.5, 6.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, 0.8))
	if _stick_touch >= 0:
		_canvas.draw_arc(_stick_origin, STICK_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 2.0, true)
		_canvas.draw_circle(_stick_origin + Vector2(move.x, -move.y) * STICK_RADIUS, 42.0, Color(1, 1, 1, 0.3))
