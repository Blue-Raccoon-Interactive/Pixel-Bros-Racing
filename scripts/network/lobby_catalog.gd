extends RefCounted

const TRACK_ART := {
	"track_01": {
		"name": "Autódromo",
		"thumbnail": preload("res://assets/sprites/tracks/track01_miniatura.png"),
	},
}


static func kart_ids() -> Array[String]:
	var ids: Array[String] = []
	for scene in GameState.KART_SCENES:
		ids.append(scene.resource_path.get_file().get_basename())
	return ids


static func kart_scene(kart_id: String) -> PackedScene:
	for scene: PackedScene in GameState.KART_SCENES:
		if scene.resource_path.get_file().get_basename() == kart_id:
			return scene
	return null


static func kart_details() -> Dictionary:
	var details := {}
	var ids := kart_ids()
	for index in ids.size():
		# Ler os exports sem pôr o veículo na árvore ou iniciar sua física.
		var kart := GameState.KART_SCENES[index].instantiate() as Kart
		details[ids[index]] = {
			"name": kart.kart_name,
			"texture": kart.kart_sprite_texture,
			"speed": kart.max_speed,
			"accel": kart.acceleration,
			"handling": kart.rotation_speed,
		}
		kart.free()
	return details


static func tracks() -> Dictionary:
	var available := {}
	for track: Dictionary in GameState.TRACKS:
		var path: String = track.path
		var id := path.get_file().get_basename()
		if TRACK_ART.has(id) and ResourceLoader.exists(path, "PackedScene"):
			available[id] = TRACK_ART[id].merged({"path": path})
	return available
