extends Node

const KART_SCENES: Array[PackedScene] = [
	preload("res://scenes/karts/kart_01.tscn"),
	preload("res://scenes/karts/kart_02.tscn"),
	preload("res://scenes/karts/kart_03.tscn"),
	preload("res://scenes/karts/kart_04.tscn"),
	preload("res://scenes/karts/kart_05.tscn"),
	preload("res://scenes/karts/kart_06.tscn"),
	preload("res://scenes/karts/kart_07.tscn"),
	preload("res://scenes/karts/kart_08.tscn"),
]

const TRACKS := [
	{
		"name": "Cidade Noturna",
		"path": "res://scenes/tracks/track_01.tscn",
		"thumbnail": preload("res://assets/interface/pista_cidade_noturna.png"),
		"preview": preload("res://assets/interface/previa_cidade_noturna.png"),
	},
]

const GameSettings := preload("res://scripts/ui/game_settings.gd")

var selected_kart: int = 3
var selected_track: int = 0
var has_selection: bool = false
var settings: GameSettings


func _ready() -> void:
	var test_path := OS.get_environment("PIXEL_BROS_TEST_SETTINGS") if OS.is_debug_build() else ""
	settings = GameSettings.new(test_path) if not test_path.is_empty() else GameSettings.new()
	add_child(settings)
