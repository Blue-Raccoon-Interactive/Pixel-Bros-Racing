extends Control

enum Navigation { NONE, SINGLE_PLAYER, MULTIPLAYER, OPTIONS, EXIT }

@onready var main_buttons: VBoxContainer = $MainButtons
@onready var title: Label = $Label
@onready var options: OptionsMenu = $Options
@onready var ui_sfx: AudioStreamPlayer = $AudioStreamPlayer
@onready var _navigation_timer := Timer.new()

const SOUND_SELECT = preload("res://sound/sfx/menu/menu_select.wav")
const SOUND_RACE = preload("res://sound/sfx/menu/menu_startGame.wav")

var _navigation := Navigation.NONE
var _locked_buttons: Array[Button] = []
var _previous_focus: Control

func _ready() -> void:
	_play_background()
	_navigation_timer.one_shot = true
	_navigation_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_navigation_timer.timeout.connect(_complete_navigation)
	add_child(_navigation_timer)
	_apply_palette()
	MenuMusic.play_menu_music()
	_show_main()
	$MainButtons/StartButton.grab_focus()
	options.closed.connect(_on_backoptions_pressed)
	$MainButtons/MultiplayerButton.pressed.connect(_on_multiplayer_pressed)

func _exit_tree() -> void:
	_reset_navigation(false)

func _play_background() -> void:
	var video := VideoStreamPlayer.new()
	video.name = "PistaKarts"
	video.stream = preload("res://assets/background/Pista-Karts.ogv")
	video.expand = true
	video.loop = true
	video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	video.self_modulate = Color(0.66, 0.66, 0.66)
	$Background.add_child(video)
	video.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	video.play()

func _apply_palette() -> void:
	UIPalette.sprite_button($MainButtons/StartButton, "play")
	UIPalette.sprite_button($MainButtons/MultiplayerButton, "multiplayer")
	UIPalette.sprite_button($MainButtons/Options, "opcoes")
	UIPalette.sprite_button($MainButtons/Exit, "sair")

func _show_main() -> void:
	main_buttons.visible = true
	title.visible = true
	options.visible = false

func _show_options() -> void:
	main_buttons.visible = false
	title.visible = false
	options.visible = true

func play_ui_sound(sound: AudioStream) -> void:
	ui_sfx.stream = sound
	ui_sfx.play()

func _request_navigation(action: Navigation, sound: AudioStream, delay := 0.0) -> void:
	if _navigation != Navigation.NONE or not main_buttons.is_visible_in_tree():
		return
	_navigation = action
	_previous_focus = get_viewport().gui_get_focus_owner()
	for child in main_buttons.get_children():
		if child is Button and not child.disabled:
			_locked_buttons.append(child)
			child.disabled = true
	play_ui_sound(sound)
	if delay > 0.0:
		_navigation_timer.start(delay)
	else:
		_complete_navigation()

func _complete_navigation() -> void:
	if not main_buttons.is_visible_in_tree():
		_reset_navigation(false)
		return
	match _navigation:
		Navigation.SINGLE_PLAYER:
			_change_menu_scene("res://scenes/ui/selection.tscn")
		Navigation.MULTIPLAYER:
			_change_menu_scene("res://scenes/ui/multiplayer_menu.tscn")
		Navigation.OPTIONS:
			_show_options()
			_reset_navigation(false)
		Navigation.EXIT:
			get_tree().quit()

func _change_menu_scene(path: String) -> void:
	if get_tree().change_scene_to_file(path) != OK:
		_reset_navigation()

func _reset_navigation(restore_focus := true) -> void:
	_navigation_timer.stop()
	for button in _locked_buttons:
		button.disabled = false
	_locked_buttons.clear()
	if restore_focus and is_instance_valid(_previous_focus) and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	_previous_focus = null
	_navigation = Navigation.NONE

func _on_start_pressed() -> void:
	_request_navigation(Navigation.SINGLE_PLAYER, SOUND_RACE, 0.38)

func _on_multiplayer_pressed() -> void:
	_request_navigation(Navigation.MULTIPLAYER, SOUND_SELECT, 0.16)

func _on_options_pressed() -> void:
	_request_navigation(Navigation.OPTIONS, SOUND_SELECT)

func _on_exit_pressed() -> void:
	_request_navigation(Navigation.EXIT, SOUND_SELECT, 0.38)

func _on_backoptions_pressed() -> void:
	_show_main()
	$MainButtons/Options.grab_focus()
