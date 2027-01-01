class_name CablewayView
extends RefCounted
## Affichage du telepherique (BattleOfDuty, render/WorldRenderer.cpp : drawCableway, drawPylon,
## drawCableCar) : les deux cables de tete en tete, les volants des gares, la tete des pylones
## (traverse, sabots, galets) et les cabines. Tout est fait de primitives, reunies en un maillage par
## piece ; le treillis des pylones et les gares sont deja dans la scene de la carte.

const CABLE_SEGMENTS := 18       # par portee
const CABLE_RADIUS := 0.035
const ROOF := 2.3                # dessous du toit de la cabine, au-dessus de son dessous
const SHOE_HALF := 1.4           # demi-longueur du sabot d'un pylone, de part et d'autre de sa tete
const ROLLER_RADIUS := 0.16
# Couleur, metal, rugosite.
const LOOKS := {
	"cable": [Color8(38, 40, 42), 0.6, 0.5],
	"galva": [Color8(176, 180, 178), 0.7, 0.45],
	"wheel": [Color8(70, 74, 78), 0.7, 0.5],
	"roller": [Color8(40, 42, 44), 0.6, 0.5],
	"dark": [Color8(52, 56, 60), 0.5, 0.6],
	"red": [Color8(178, 38, 34), 0.2, 0.5],
	"red_dark": [Color8(107, 23, 20), 0.2, 0.6],
	"white": [Color8(214, 216, 218), 0.2, 0.5],
	"steel": [Color8(60, 62, 64), 0.7, 0.45],
	"floor": [Color8(70, 72, 74), 0.6, 0.6],
	"rail": [Color8(170, 172, 168), 0.8, 0.35],
	"snow": [Color8(244, 247, 252), 0.0, 0.9],
}

static var _materials := {}


static func _material(look: String) -> StandardMaterial3D:
	if not _materials.has(look):
		var m := StandardMaterial3D.new()
		m.albedo_color = LOOKS[look][0]
		m.metallic = LOOKS[look][1]
		m.roughness = LOOKS[look][2]
		_materials[look] = m
	return _materials[look]


## Reunit des boites et des futs en un seul maillage, une surface par matiere.
class Builder:
	var _tools := {}

	func _tool(look: String) -> SurfaceTool:
		if not _tools.has(look):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			_tools[look] = st
		return _tools[look]

	## Quadrilatere a, b, c, d (dans l'ordre du tour), visible du cote de `normal`.
	func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3) -> void:
		# Godot montre les faces dont les sommets tournent dans le sens des aiguilles d'une montre.
		var corners := [a, b, c, a, c, d] if (b - a).cross(c - a).dot(normal) < 0.0 else [a, c, b, a, d, c]
		for p: Vector3 in corners:
			st.set_normal(normal)
			st.add_vertex(p)

	func _triangle(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, normal: Vector3) -> void:
		var corners := [a, b, c] if (b - a).cross(c - a).dot(normal) < 0.0 else [a, c, b]
		for p: Vector3 in corners:
			st.set_normal(normal)
			st.add_vertex(p)

	## Boite de demi-tailles `half` centree en `center`, tournee par `basis`.
	func box(look: String, center: Vector3, half: Vector3, basis := Basis.IDENTITY) -> void:
		var st := _tool(look)
		for axis in 3:
			var u := (axis + 1) % 3
			var w := (axis + 2) % 3
			for sign_: float in [-1.0, 1.0]:
				var n := Vector3.ZERO
				n[axis] = sign_
				var du := Vector3.ZERO
				du[u] = half[u]
				var dw := Vector3.ZERO
				dw[w] = half[w]
				var c := n * half[axis]
				_quad(st, center + basis * (c - du - dw), center + basis * (c + du - dw), center + basis * (c + du + dw),
					center + basis * (c - du + dw), basis * n)

	## Fut de `from` a `to`, de rayons `r0` et `r1`, a `sides` pans ; `capped` : ferme aux deux bouts.
	func tube(look: String, from: Vector3, to: Vector3, r0: float, r1: float, sides: int, capped := false) -> void:
		var st := _tool(look)
		var axis := (to - from).normalized()
		var side := axis.cross(Vector3.UP if absf(axis.y) < 0.95 else Vector3.RIGHT).normalized()
		var up := side.cross(axis)
		for k in sides:
			var a0 := TAU * k / sides
			var a1 := TAU * (k + 1) / sides
			var d0 := side * cos(a0) + up * sin(a0)
			var d1 := side * cos(a1) + up * sin(a1)
			if sides <= 8:      # pans francs
				_quad(st, from + d0 * r0, from + d1 * r0, to + d1 * r1, to + d0 * r1, (d0 + d1).normalized())
			else:               # fut rond : normales lissees
				var corners := [[from + d0 * r0, d0], [from + d1 * r0, d1], [to + d1 * r1, d1], [from + d0 * r0, d0], [to + d1 * r1, d1], [to + d0 * r1, d0]]
				if (corners[1][0] - corners[0][0]).cross(corners[2][0] - corners[0][0]).dot(d0 + d1) > 0.0:
					corners = [corners[0], corners[2], corners[1], corners[3], corners[5], corners[4]]
				for corner: Array in corners:
					st.set_normal(corner[1])
					st.add_vertex(corner[0])
			if capped:
				_triangle(st, from, from + d0 * r0, from + d1 * r0, -axis)
				_triangle(st, to, to + d0 * r1, to + d1 * r1, axis)

	func node(node_name: String) -> MeshInstance3D:
		var mesh := ArrayMesh.new()
		for look: String in _tools:
			(_tools[look] as SurfaceTool).commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, CablewayView._material(look))
		var out := MeshInstance3D.new()
		out.name = node_name
		out.mesh = mesh
		return out


## Le decor fixe de la ligne : cables, volants des gares, tetes des pylones.
static func build_line(c: Dictionary) -> Node3D:
	var heads: Array = c["heads"]
	var spread: float = c["side"]
	var b := Builder.new()
	for i in heads.size() - 1:
		for side: float in [-spread, spread]:
			for k in CABLE_SEGMENTS:
				b.tube("cable", Cableway.cable_point(heads[i], heads[i + 1], float(k) / CABLE_SEGMENTS, side),
					Cableway.cable_point(heads[i], heads[i + 1], float(k + 1) / CABLE_SEGMENTS, side), CABLE_RADIUS, CABLE_RADIUS, 4)
	# Volants horizontaux des deux gares : les cables en font le tour.
	for head: Vector3 in [heads[0], heads[heads.size() - 1]]:
		b.tube("wheel", head + Vector3(0, 0.35, 0), head + Vector3(0, 0.65, 0), spread, spread, 24, true)
		b.box("dark", head + Vector3(0, 0.25, 0), Vector3(0.35, 0.25, 0.35))
	# Pylones : traverse en tete, perpendiculaire a la ligne ; sous chaque cable, un sabot et ses galets.
	# Le cable change de pente au pylone : le sabot est en deux balanciers, un par portee, pour que
	# les galets le portent (le jeu d'origine dessine un sabot droit, 37 cm sous le cable).
	for i in range(1, heads.size() - 1):
		var head: Vector3 = heads[i]
		var top := head - Vector3(0, 0.6, 0)
		var across := Cableway.across(head, heads[i + 1])
		b.tube("galva", top - across * (spread + 0.4), top + across * (spread + 0.4), 0.14, 0.14, 6, true)
		for side: float in [-spread, spread]:
			var saddle := Cableway.cable_point(head, heads[i + 1], 0.0, side)
			b.box("galva", (top + across * side + saddle) * 0.5 - Vector3(0, 0.2, 0), Vector3(0.07, (saddle.y - top.y) * 0.5 - 0.2, 0.07))
			for toward: int in [i - 1, i + 1]:
				var other: Vector3 = heads[toward]
				var run := Vector2(other.x - head.x, other.z - head.z).length()
				var tip := Cableway.cable_point(head, other, SHOE_HALF / run, side if toward > i else -side)
				var along := (tip - saddle).normalized()
				var up := across.cross(along)
				if up.y < 0.0:
					up = -up
				var under := up * (CABLE_RADIUS + ROLLER_RADIUS)
				b.box("wheel", (saddle + tip) * 0.5 - under - up * 0.12, Vector3(0.12, 0.12, SHOE_HALF * 0.5), Basis(across, up, along))
				for k: float in [0.25, 0.72]:
					var axle := saddle.lerp(tip, k) - under
					b.tube("roller", axle - across * 0.1, axle + across * 0.1, ROLLER_RADIUS, ROLLER_RADIUS, 8, true)
	var root := Node3D.new()
	root.name = "Cableway"
	root.add_child(b.node("Line"))
	return root


## Une cabine (repere : centre du dessous, -z vers la gare haute) : caisse basse rouge jusqu'a 1,34 m,
## baies ouvertes entre montants (on tire au travers), toit, joug et suspente jusqu'au chariot dont
## les galets roulent sur le cable. Le noeud "Carriage" (le chariot) s'incline comme le cable.
static func build_cabin(hang: float, winter: bool) -> Node3D:
	var h: Vector3 = Defs.VEHICLES[Defs.V_CABLE_CAR]["half"]
	var wall := 2.0 * h.y
	var b := Builder.new()
	# Plancher et fond.
	b.box("floor", Vector3(0, 0.06, 0), Vector3(h.x, 0.06, h.z))
	b.box("red_dark", Vector3(0, -0.07, 0), Vector3(h.x - 0.2, 0.07, h.z - 0.2))
	# Caisse basse : quatre panneaux, lisse blanche en haut.
	var panel := 0.5 * (wall - 0.12)
	for s: float in [-1.0, 1.0]:
		b.box("red", Vector3(s * (h.x - 0.03), 0.12 + panel, 0), Vector3(0.03, panel, h.z))
		b.box("red", Vector3(0, 0.12 + panel, s * (h.z - 0.03)), Vector3(h.x - 0.06, panel, 0.03))
		b.box("white", Vector3(s * (h.x - 0.03), wall + 0.03, 0), Vector3(0.045, 0.03, h.z + 0.01))
		b.box("white", Vector3(0, wall + 0.03, s * (h.z - 0.03)), Vector3(h.x, 0.03, 0.045))
	# Montants des baies (coins, milieu des longs cotes) et bandeau sous le toit.
	var post := 0.5 * (ROOF - wall)
	for s: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			b.box("red", Vector3(s * (h.x - 0.05), wall + post, sz * (h.z - 0.05)), Vector3(0.05, post, 0.05))
		b.box("red", Vector3(s * (h.x - 0.04), wall + post, 0), Vector3(0.035, post, 0.035))
		b.box("red", Vector3(s * (h.x - 0.03), ROOF - 0.08, 0), Vector3(0.03, 0.08, h.z))
		b.box("red", Vector3(0, ROOF - 0.08, s * (h.z - 0.03)), Vector3(h.x - 0.06, 0.08, 0.03))
		# Main courante interieure, sous les baies.
		b.box("rail", Vector3(s * (h.x - 0.14), wall - 0.08, 0), Vector3(0.02, 0.02, h.z - 0.2))
	# Toit (plafond clair dessous) et capot.
	b.box("white", Vector3(0, ROOF + 0.05, 0), Vector3(h.x + 0.03, 0.05, h.z + 0.03))
	b.box("white", Vector3(0, ROOF + 0.16, 0), Vector3(h.x - 0.3, 0.06, h.z - 0.3))
	if winter:
		b.box("snow", Vector3(0, ROOF + 0.255, 0), Vector3(h.x - 0.35, 0.035, h.z - 0.35))
	# Joug sur le toit et suspente jusqu'au chariot.
	b.box("steel", Vector3(0, ROOF + 0.3, 0), Vector3(0.7, 0.07, 0.14))
	b.tube("steel", Vector3(0, ROOF + 0.3, 0), Vector3(0, hang - 0.42, 0), 0.075, 0.06, 8)
	var root := Node3D.new()
	root.add_child(b.node("Cabin"))
	# Chariot au cable, et ses quatre galets.
	var c := Builder.new()
	c.box("steel", Vector3(0, -0.3, 0), Vector3(0.16, 0.14, 0.95))
	for z: float in [-0.75, -0.3, 0.3, 0.75]:
		c.tube("roller", Vector3(-0.07, -0.04, z), Vector3(0.07, -0.04, z), 0.13, 0.13, 10, true)
	var carriage := Node3D.new()
	carriage.name = "Carriage"
	carriage.position = Vector3(0, hang, 0)
	carriage.add_child(c.node("Trolley"))
	root.add_child(carriage)
	return root
