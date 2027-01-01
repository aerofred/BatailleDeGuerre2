extends Node
## Touches du jeu, declarees ici plutot que dans project.godot : une action = clavier + souris +
## manette. Les touches sont reperees par leur position (ZQSD sur AZERTY = WASD sur QWERTY).

const KEYS := {
	"move_forward": [KEY_W, KEY_UP], "move_back": [KEY_S, KEY_DOWN], "move_left": [KEY_A], "move_right": [KEY_D],
	"fire": [KEY_CTRL], "aim": [KEY_ALT], "jump": [KEY_SPACE], "crouch": [KEY_C], "sprint": [KEY_SHIFT],
	"reload": [KEY_R], "melee": [KEY_V], "grenade": [KEY_G], "use": [KEY_E], "switch_seat": [KEY_F],
	"next_weapon": [KEY_Q], "weapon_1": [KEY_1], "weapon_2": [KEY_2], "class_menu": [KEY_B], "scores": [KEY_TAB],
	"pause": [KEY_ESCAPE], "view": [KEY_H], "perf": [KEY_F3], "fullscreen": [KEY_F11], "help": [KEY_F1],
	"night_vision": [KEY_N], "squad_menu": [KEY_T],
	"order_1": [KEY_1], "order_2": [KEY_2], "order_3": [KEY_3], "order_4": [KEY_4], "order_5": [KEY_5], "order_6": [KEY_6],
}
const MOUSE := {
	"fire": [MOUSE_BUTTON_LEFT], "aim": [MOUSE_BUTTON_RIGHT], "melee": [MOUSE_BUTTON_MIDDLE],
	"next_weapon": [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN],
}
const PAD_BUTTONS := {
	"jump": [JOY_BUTTON_A], "crouch": [JOY_BUTTON_B], "reload": [JOY_BUTTON_X], "next_weapon": [JOY_BUTTON_Y],
	"sprint": [JOY_BUTTON_LEFT_STICK], "melee": [JOY_BUTTON_RIGHT_STICK], "grenade": [JOY_BUTTON_RIGHT_SHOULDER],
	"use": [JOY_BUTTON_LEFT_SHOULDER], "switch_seat": [JOY_BUTTON_DPAD_UP], "class_menu": [JOY_BUTTON_DPAD_DOWN],
	"view": [JOY_BUTTON_DPAD_RIGHT], "scores": [JOY_BUTTON_BACK], "pause": [JOY_BUTTON_START],
	# Croix bas : les ordres a l'escouade quand on la commande (mission), sinon le choix de la classe.
	"night_vision": [JOY_BUTTON_DPAD_LEFT], "squad_menu": [JOY_BUTTON_DPAD_DOWN],
}
## [axe, sens]
const PAD_AXES := {
	"move_forward": [[JOY_AXIS_LEFT_Y, -1.0]], "move_back": [[JOY_AXIS_LEFT_Y, 1.0]],
	"move_left": [[JOY_AXIS_LEFT_X, -1.0]], "move_right": [[JOY_AXIS_LEFT_X, 1.0]],
	"look_left": [[JOY_AXIS_RIGHT_X, -1.0]], "look_right": [[JOY_AXIS_RIGHT_X, 1.0]],
	"look_up": [[JOY_AXIS_RIGHT_Y, -1.0]], "look_down": [[JOY_AXIS_RIGHT_Y, 1.0]],
	"fire": [[JOY_AXIS_TRIGGER_RIGHT, 1.0]], "aim": [[JOY_AXIS_TRIGGER_LEFT, 1.0]],
}
## Aide affichee dans le menu de pause et avec F1 ; {action} : la touche de l'action sur ce clavier.
const HELP := [
	["Se déplacer", "{move_forward} {move_left} {move_back} {move_right} · stick gauche"], ["Regarder", "Souris · stick droit"],
	["Tirer / Viser", "Clic gauche ou {fire} / Clic droit ou {aim} · RT / LT"],
	["Sauter / S'accroupir", "{jump} / {crouch} · A / B"], ["Courir", "{sprint} · clic du stick gauche"],
	["Recharger", "{reload} · X"], ["Changer d'arme", "Molette, {weapon_1}, {weapon_2}, {next_weapon} · Y"],
	["Couteau / Grenade", "{melee} ou clic milieu / {grenade} · clic du stick droit / RB"],
	["Véhicule : monter, descendre", "{use} · LB"], ["Véhicule : changer de place", "{switch_seat} · croix haut"],
	["Véhicule : vue du siège", "{next_weapon} · Y (au volant)"],
	["Hélicoptère", "{jump} monte, {crouch} descend, la vue oriente l'appareil"],
	["Classe / Scores (carte en mission)", "{class_menu} / {scores} · croix bas / Select"],
	["Mission : ordres à l'escouade", "{squad_menu}, puis {order_1} à {order_6} · croix bas"],
	["Mission de nuit : vision nocturne", "{night_vision} · croix gauche"], ["Vue à la 3e personne", "{view} · croix droite"],
	["Pause", "{pause} · Start"], ["Plein écran / Performances", "{fullscreen} / {perf}"],
]
const KEY_NAMES := {KEY_SPACE: "Espace", KEY_SHIFT: "Maj", KEY_CTRL: "Ctrl", KEY_ALT: "Alt", KEY_ESCAPE: "Échap", KEY_TAB: "Tab",
	KEY_UP: "↑", KEY_DOWN: "↓"}


## Nom de la touche d'une action sur le clavier de l'utilisateur (les touches sont reperees par
## leur position : la meme action est « A » sur un AZERTY et « Q » sur un QWERTY).
func key(action: String) -> String:
	if not KEYS.has(action):
		return "?"
	var physical: int = KEYS[action][0]
	if KEY_NAMES.has(physical):
		return KEY_NAMES[physical]
	var label := DisplayServer.keyboard_get_label_from_physical(physical)
	return OS.get_keycode_string(label if label != KEY_NONE else physical)


func help_rows() -> Array:
	var rows := []
	var names := {}
	for action: String in KEYS:
		names[action] = key(action)
	for row: Array in HELP:
		rows.append([row[0], String(row[1]).format(names)])
	return rows


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var actions := {}
	for table: Dictionary in [KEYS, MOUSE, PAD_BUTTONS, PAD_AXES]:
		for action: String in table:
			actions[action] = true
	for action: String in actions:
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.25)
	for action: String in KEYS:
		for key: int in KEYS[action]:
			var e := InputEventKey.new()
			e.physical_keycode = key
			InputMap.action_add_event(action, e)
	for action: String in MOUSE:
		for button: int in MOUSE[action]:
			var e := InputEventMouseButton.new()
			e.button_index = button
			InputMap.action_add_event(action, e)
	for action: String in PAD_BUTTONS:
		for button: int in PAD_BUTTONS[action]:
			var e := InputEventJoypadButton.new()
			e.button_index = button
			InputMap.action_add_event(action, e)
	for action: String in PAD_AXES:
		for pair: Array in PAD_AXES[action]:
			var e := InputEventJoypadMotion.new()
			e.axis = pair[0]
			e.axis_value = pair[1]
			InputMap.action_add_event(action, e)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("fullscreen"):
		var full := DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
