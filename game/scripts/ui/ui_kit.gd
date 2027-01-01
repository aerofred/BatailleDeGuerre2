class_name UiKit
extends RefCounted
## Habillage commun des ecrans : accueil, preparation d'une partie, pause, reglages. Tout est fait
## de noeuds Control ordinaires, qu'on parcourt au clavier, a la manette ou a la souris.
## Repris de GuerreDeLOmbre (scripts/ui/ui_kit.gd), avec des lignes de reglage generiques.

const ACCENT := Color(1.0, 0.78, 0.32)
const TEXT := Color(1, 1, 1, 0.88)
const DIM := Color(1, 1, 1, 0.55)
const PANEL := Color(0.04, 0.05, 0.06, 0.9)
const RED := Color8(226, 84, 70)
const BLUE := Color8(84, 146, 240)

static var _theme: Theme
static var _heavy: Font


## Police des titres : une grasse etroite du systeme.
static func heavy() -> Font:
	if _heavy == null:
		var font := SystemFont.new()
		font.font_names = PackedStringArray(["Bahnschrift", "Impact", "Arial Narrow", "sans-serif"])
		font.font_weight = 700
		_heavy = font
	return _heavy


static func theme() -> Theme:
	if _theme:
		return _theme
	_theme = Theme.new()
	_theme.default_font_size = 22
	var idle := StyleBoxFlat.new()
	idle.bg_color = Color(0, 0, 0, 0)
	idle.content_margin_left = 16.0
	idle.content_margin_right = 16.0
	idle.content_margin_top = 6.0
	idle.content_margin_bottom = 6.0
	# Le bouton choisi : un trait clair a gauche, sur un fond a peine eclairci.
	var chosen := idle.duplicate() as StyleBoxFlat
	chosen.bg_color = Color(1, 1, 1, 0.08)
	chosen.border_color = ACCENT
	chosen.border_width_left = 3
	for state: String in ["normal", "disabled"]:
		_theme.set_stylebox(state, "Button", idle)
	for state: String in ["hover", "focus", "pressed"]:
		_theme.set_stylebox(state, "Button", chosen)
	_theme.set_color("font_color", "Button", TEXT)
	_theme.set_color("font_hover_color", "Button", Color.WHITE)
	_theme.set_color("font_focus_color", "Button", Color.WHITE)
	_theme.set_color("font_pressed_color", "Button", ACCENT)
	_theme.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.3))
	_theme.set_color("font_color", "Label", TEXT)
	var panel := StyleBoxFlat.new()
	panel.bg_color = PANEL
	panel.border_color = Color(1, 1, 1, 0.12)
	panel.set_border_width_all(1)
	panel.set_content_margin_all(30.0)
	_theme.set_stylebox("panel", "PanelContainer", panel)
	var groove := StyleBoxFlat.new()
	groove.bg_color = Color(1, 1, 1, 0.16)
	groove.content_margin_top = 2.0
	groove.content_margin_bottom = 2.0
	var filled := groove.duplicate() as StyleBoxFlat
	filled.bg_color = ACCENT
	_theme.set_stylebox("slider", "HSlider", groove)
	_theme.set_stylebox("grabber_area", "HSlider", filled)
	_theme.set_stylebox("grabber_area_highlight", "HSlider", filled)
	var field := StyleBoxFlat.new()
	field.bg_color = Color(1, 1, 1, 0.08)
	field.border_color = Color(1, 1, 1, 0.25)
	field.border_width_bottom = 2
	field.set_content_margin_all(6.0)
	var field_focus := field.duplicate() as StyleBoxFlat
	field_focus.border_color = ACCENT
	_theme.set_stylebox("normal", "LineEdit", field)
	_theme.set_stylebox("focus", "LineEdit", field_focus)
	return _theme


static func label(text: String, font_size := 22, color := TEXT, with_heavy := false) -> Label:
	var item := Label.new()
	item.text = text
	item.add_theme_font_size_override("font_size", font_size)
	item.add_theme_color_override("font_color", color)
	if with_heavy:
		item.add_theme_font_override("font", heavy())
	return item


static func title(text: String, font_size := 40) -> Label:
	return label(text, font_size, Color.WHITE, true)


## Un bouton de menu ; la souris qu'on bouge dessus le choisit, comme les fleches.
static func button(text: String, action: Callable, font_size := 24) -> Button:
	var item := Button.new()
	item.text = text
	item.alignment = HORIZONTAL_ALIGNMENT_LEFT
	item.add_theme_font_size_override("font_size", font_size)
	item.pressed.connect(func() -> void:
		Sound.ui("ui_confirm", -8.0)
		action.call())
	item.focus_entered.connect(func() -> void: Sound.ui("ui_move", -16.0))
	# La souris ne choisit un bouton que si on la bouge : a l'ouverture d'un ecran elle est posee
	# au hasard, et c'est le premier bouton qui doit etre choisi.
	item.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseMotion and (event as InputEventMouseMotion).relative.length() > 0.0 and not item.has_focus():
			item.grab_focus())
	return item


static func gap(height: float) -> Control:
	var item := Control.new()
	item.custom_minimum_size = Vector2(0.0, height)
	return item


static func column(separation := 8) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box


static func _row(text: String, width: float) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 16)
	var name := label(text, 20)
	name.custom_minimum_size = Vector2(width, 0.0)
	line.add_child(name)
	return line


## Ligne « nom — curseur — valeur ». `shown` : fonction qui met la valeur en texte.
static func slider_row(text: String, low: float, high: float, step: float, value: float, shown: Callable, changed: Callable,
		width := 270.0) -> HBoxContainer:
	var line := _row(text, width)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(280.0, 28.0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(slider)
	var text_value := label(str(shown.call(value)), 18, DIM)
	text_value.custom_minimum_size = Vector2(120.0, 0.0)
	text_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(text_value)
	slider.value_changed.connect(func(v: float) -> void:
		text_value.text = str(shown.call(v))
		Sound.ui("ui_adjust", -18.0)
		changed.call(v))
	return line


## Ligne « nom — choix » : le bouton passe au choix suivant ; gauche et droite le changent aussi.
static func choice_row(text: String, options: Array, index: int, changed: Callable, width := 270.0) -> HBoxContainer:
	var line := _row(text, width)
	var state := [clampi(index, 0, options.size() - 1)]
	var item := Button.new()
	item.text = "‹  %s  ›" % options[state[0]]
	item.custom_minimum_size = Vector2(280.0, 0.0)
	item.add_theme_font_size_override("font_size", 20)
	var move := func(delta: int) -> void:
		state[0] = posmod(state[0] + delta, options.size())
		item.text = "‹  %s  ›" % options[state[0]]
		Sound.ui("ui_adjust", -14.0)
		changed.call(state[0])
	item.pressed.connect(func() -> void: move.call(1))
	item.gui_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_left"):
			move.call(-1)
			item.accept_event()
		elif event.is_action_pressed("ui_right"):
			move.call(1)
			item.accept_event()
		elif event is InputEventMouseMotion and (event as InputEventMouseMotion).relative.length() > 0.0 and not item.has_focus():
			item.grab_focus())
	line.add_child(item)
	return line


static func toggle_row(text: String, value: bool, changed: Callable, width := 270.0) -> HBoxContainer:
	return choice_row(text, ["Non", "Oui"], 1 if value else 0, func(i: int) -> void: changed.call(i == 1), width)


static func panel(content: Control) -> PanelContainer:
	var box := PanelContainer.new()
	box.theme = theme()
	box.add_child(content)
	return box


## Les reglages du joueur (souris, champ de vision, son, image), puis le bouton de retour.
static func settings(back: Callable) -> VBoxContainer:
	var box := column(8)
	box.add_child(title("Réglages"))
	box.add_child(gap(6.0))
	var o: Dictionary = Game.options
	var percent := func(v: float) -> String: return "%d %%" % roundi(v * 100.0)
	var set_option := func(key: String, value: Variant) -> void:
		o[key] = value
		Game.apply_options()
	var first := slider_row("Sensibilité de la souris", 0.2, 3.0, 0.05, o["sensitivity"], percent, func(v: float) -> void: set_option.call("sensitivity", v))
	box.add_child(first)
	box.add_child(slider_row("Sensibilité de la manette", 0.2, 3.0, 0.05, o["pad_sensitivity"], percent, func(v: float) -> void: set_option.call("pad_sensitivity", v)))
	box.add_child(toggle_row("Inverser l'axe vertical", o["invert_y"], func(v: bool) -> void: set_option.call("invert_y", v)))
	box.add_child(slider_row("Champ de vision", 45.0, 80.0, 1.0, o["fov"], func(v: float) -> String: return "%d°" % roundi(v), func(v: float) -> void: set_option.call("fov", v)))
	box.add_child(toggle_row("Vue à la 3e personne", o["third_person"], func(v: bool) -> void: set_option.call("third_person", v)))
	box.add_child(slider_row("Volume", 0.0, 1.0, 0.05, o["volume"], percent, func(v: float) -> void: set_option.call("volume", v)))
	box.add_child(choice_row("Qualité de l'image", Game.QUALITY_NAMES, o["quality"], func(i: int) -> void: set_option.call("quality", i)))
	box.add_child(toggle_row("Plein écran", o["fullscreen"], func(v: bool) -> void: set_option.call("fullscreen", v)))
	box.add_child(gap(8.0))
	box.add_child(button("Retour", func() -> void:
		Game.save()
		back.call()))
	(first.get_child(1) as Control).grab_focus.call_deferred()
	return box


## La liste des commandes (menu de pause, F1).
static func controls_help() -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 34)
	grid.add_theme_constant_override("v_separation", 4)
	for row: Array in Controls.help_rows():
		grid.add_child(label(row[0], 19, TEXT))
		grid.add_child(label(row[1], 19, DIM))
	return grid


## 3 min 07 s -> "3:07".
static func clock(seconds: float) -> String:
	var s := maxi(0, int(ceil(seconds)))
	return "%d:%02d" % [s / 60, s % 60]
