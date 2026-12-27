class_name LanRace
extends Node2D
## Corrida LAN montada a partir da pista e da grade confirmadas pelo lobby.

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const HOST_ID := MultiplayerPeer.TARGET_PEER_SERVER

@onready var _grid: Node2D = $Karts

var _karts: Dictionary[int, Kart] = {}
var _room_id := 0
var _start_id := 0
var _roster_revision := 0
var _local_peer := 0
var _active := false


func configure(snapshot: Dictionary, track_scene: PackedScene) -> bool:
	if _room_id != 0 or track_scene == null:
		return false
	var track_node := track_scene.instantiate()
	if not track_node is RaceTrack:
		track_node.free()
		return false
	var track := track_node as RaceTrack
	add_child(track)
	move_child(track, 0)
	var positions := track.get_start_positions()
	var players: Dictionary = snapshot.players
	var peers := players.keys()
	peers.sort_custom(func(a: int, b: int) -> bool: return players[a].slot < players[b].slot)
	_local_peer = multiplayer.get_unique_id()
	for peer: int in peers:
		var player: Dictionary = players[peer]
		if player.slot >= positions.size() or not _spawn_kart(peer, player.kart_id, positions[player.slot]):
			return false
	_room_id = snapshot.room_id
	_start_id = snapshot.start_id
	_roster_revision = snapshot.revision
	return _karts.has(_local_peer)


func _spawn_kart(peer: int, kart_id: String, marker: Marker2D) -> bool:
	var scene := Catalog.kart_scene(kart_id)
	if scene == null:
		return false
	var node := scene.instantiate()
	if not node is Kart:
		node.free()
		return false
	var kart := node as Kart
	kart.name = "Kart_%d" % peer
	kart.transform = _grid.global_transform.affine_inverse() * marker.global_transform
	var controller := kart.get_node_or_null("PlayerController")
	if controller != null:
		controller.free()
	var camera := kart.get_node_or_null("Camera2D") as Camera2D
	if camera == null and peer == _local_peer:
		kart.free()
		return false
	if camera != null and peer != _local_peer:
		camera.free()
	_grid.add_child(kart)
	kart.set_physics_process(false)
	_karts[peer] = kart
	return true
