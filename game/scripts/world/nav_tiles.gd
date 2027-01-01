class_name NavTiles
extends Resource
## Maillage de navigation d'une carte, cuit par dalles (scripts/world/map_root.gd) : une region par dalle,
## que le serveur de navigation raccorde par leurs bords.

@export var meshes: Array[NavigationMesh] = []


func polygon_count() -> int:
	var n := 0
	for m in meshes:
		n += m.get_polygon_count()
	return n
