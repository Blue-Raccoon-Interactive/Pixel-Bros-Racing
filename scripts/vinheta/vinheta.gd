extends Control

@export var menu_inicial: PackedScene

@onready var video: VideoStreamPlayer = $VideoStreamPlayer
@onready var click_audio: AudioStreamPlayer = $ClickAudio

var saindo: bool = false


func _ready() -> void:
	video.finished.connect(_video_terminou)
	video.play()


func _input(event: InputEvent) -> void:
	if saindo:
		return

	if event is InputEventKey:
		if event.pressed and not event.echo and event.keycode == KEY_SPACE:
			_pular_vinheta()


func _pular_vinheta() -> void:
	if menu_inicial == null:
		push_warning("Configure o menu inicial no Inspector.")
		return

	saindo = true
	video.stop()

	if click_audio.stream != null:
		click_audio.play()
		await click_audio.finished

	get_tree().change_scene_to_packed(menu_inicial)


func _video_terminou() -> void:
	if saindo:
		return

	if menu_inicial == null:
		push_warning("Configure o menu inicial no Inspector.")
		return

	saindo = true
	get_tree().change_scene_to_packed(menu_inicial)
