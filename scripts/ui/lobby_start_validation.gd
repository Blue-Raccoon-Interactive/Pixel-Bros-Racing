extends Control

const Catalog := preload("res://scripts/network/lobby_catalog.gd")
const FONT := preload("res://assets/fonts/upheavtt.ttf")
const MENU := "res://scenes/ui/multiplayer_menu.tscn"
const MAIN := "res://scenes/main/main_menu.tscn"

var _status: Label
var _leaving := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if LobbyManager.phase not in [LobbyManager.Phase.LOADING, LobbyManager.Phase.VALIDATION]:
		_return_to_menu.call_deferred("")
		return
	var scene_theme := Theme.new()
	scene_theme.default_font = FONT
	scene_theme.default_font_size = 20
	theme = scene_theme
	var background := ColorRect.new()
	background.color = UIPalette.TEXT_DARK
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	UIPalette.style_panel(panel)
	center.add_child(panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 18)
	panel.add_child(content)
	_add_label(content, "INÍCIO MULTIPLAYER LAN", UIPalette.GOLD)
	_status = _add_label(content, "", UIPalette.TEXT_LIGHT)
	var snapshot := LobbyManager.get_snapshot()
	var track: Dictionary = Catalog.tracks()[snapshot.track_id]
	_add_label(content, "%s  |  %d jogadores" % [track.name, snapshot.players.size()], UIPalette.TEXT_LIGHT)
	_add_label(content, "Sessão %d  |  Início %d" % [snapshot.room_id, snapshot.start_id], UIPalette.TEXT_MUTED)
	var leave := Button.new()
	leave.text = "SAIR DA SALA"
	UIPalette.secondary_button(leave)
	content.add_child(leave)
	leave.pressed.connect(LobbyManager.leave_room)
	LobbyManager.snapshot_changed.connect(_refresh)
	LobbyManager.session_ended.connect(_return_to_menu)
	_refresh()


func _add_label(parent: Control, value: String, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIPalette.style_label(label, color)
	parent.add_child(label)
	return label


func _refresh() -> void:
	if LobbyManager.phase == LobbyManager.Phase.VALIDATION:
		_status.text = "Todos os jogadores carregaram a cena de validação."
	else:
		_status.text = "Confirmando a chegada dos jogadores..."


func _return_to_menu(reason: String) -> void:
	if _leaving:
		return
	_leaving = true
	var tree := get_tree()
	var next_scene := MENU if ResourceLoader.exists(MENU) else MAIN
	if tree.change_scene_to_file(next_scene) == OK and not reason.is_empty():
		await tree.scene_changed
		if tree.current_scene.has_method("show_notice"):
			tree.current_scene.show_notice(reason)
