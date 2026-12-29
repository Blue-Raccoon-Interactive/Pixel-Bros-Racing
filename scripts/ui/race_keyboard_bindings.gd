extends RefCounted

const ACTIONS := {
	&"accelerate": "ACELERAR",
	&"brake": "FREAR / RÉ",
	&"steer_left": "VIRAR À ESQUERDA",
	&"steer_right": "VIRAR À DIREITA",
	&"use_item": "USAR ITEM",
}

const SECTION := "controls"
const MODIFIERS := [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_SCROLLLOCK]
const SYSTEM_KEYS := [KEY_ESCAPE, KEY_F5, KEY_F11, KEY_F12]
const KEY_NAMES := {
	KEY_UP: "CIMA", KEY_DOWN: "BAIXO",
	KEY_LEFT: "ESQ.", KEY_RIGHT: "DIR.", KEY_SPACE: "ESPAÇO",
}

var defaults: Dictionary[StringName, Key] = {}
var current: Dictionary[StringName, Key] = {}
var _primary_events: Dictionary[StringName, InputEventKey] = {}
var _protected_keys: Dictionary[Key, StringName] = {}
var _navigation_keys: Array[InputEventKey] = []


func _init() -> void:
	for action: StringName in ACTIONS:
		# No projeto, o primeiro evento de teclado é a tecla principal.
		for event in ProjectSettings.get_setting("input/" + action).events:
			if event is not InputEventKey:
				continue
			if not defaults.has(action):
				defaults[action] = event.keycode
				_primary_events[action] = event
			else:
				_protected_keys[event.keycode] = action
	current.assign(defaults)

	for action in InputMap.get_actions():
		# Atalhos internos do seletor de arquivos não são usados pelos menus do jogo.
		if not action.begins_with("ui_") or action.begins_with("ui_filedialog_"):
			continue
		for event in InputMap.action_get_events(action):
			if event is InputEventKey and event.get_modifiers_mask() == 0:
				_navigation_keys.append(event)


func apply(action: StringName, code: Key) -> void:
	if current[action] == code:
		return
	var previous := _primary_events[action]
	var replacement := previous.duplicate() as InputEventKey
	replacement.keycode = code
	InputMap.action_erase_event(action, previous)
	InputMap.action_add_event(action, replacement)
	_primary_events[action] = replacement
	current[action] = code


func key_name(code: Key) -> String:
	return KEY_NAMES.get(code, OS.get_keycode_string(code).to_upper())


func conflict(action: StringName, code: Key) -> String:
	if _protected_keys.has(code):
		return ACTIONS[_protected_keys[code]]
	if not _can_assign(action, code):
		return "NAVEGAÇÃO OU ATALHO DO SISTEMA"
	for other: StringName in ACTIONS:
		if other != action and current[other] == code:
			return ACTIONS[other]
	return ""


func _can_assign(action: StringName, value: Variant) -> bool:
	if value is not int or value <= KEY_NONE or value > KEY_UNKNOWN:
		return false
	var code := value as Key
	if code == defaults[action]:
		return true
	if code in MODIFIERS or code in SYSTEM_KEYS or _protected_keys.has(code):
		return false
	# O Espaço já é compartilhado por USAR ITEM e ui_accept.
	if code == KEY_SPACE:
		return false
	if code < KEY_SPECIAL and (code < KEY_SPACE or (code >= 0xd800 and code <= 0xdfff) or code > 0x10ffff):
		return false
	for event in _navigation_keys:
		if code == event.keycode or code == event.physical_keycode:
			return false
	return code != KEY_UNKNOWN and not OS.get_keycode_string(code).is_empty()


func resolve(config: ConfigFile, pending: ConfigFile = null) -> Dictionary[StringName, Key]:
	var actions := defaults.keys()
	var requested: Dictionary[StringName, Key] = {}
	for action in actions:
		var value: Variant = config.get_value(SECTION, action, defaults[action])
		if pending != null:
			value = pending.get_value(SECTION, action, value)
		if _can_assign(action, value):
			requested[action] = value as Key

	# Cinco ações permitem conferir as 32 combinações de padrão e preferência.
	# Escolher em conjunto preserva trocas válidas e evita conflitos com padrões de fallback.
	var best := defaults
	var best_score := 0
	for mask in range(1, 1 << actions.size()):
		var candidate: Dictionary[StringName, Key] = {}
		var score := 0
		for index in actions.size():
			var action: StringName = actions[index]
			var code := defaults[action]
			if mask & (1 << index) and requested.has(action):
				code = requested[action]
				score += actions.size() + 1 if pending != null and pending.has_section_key(SECTION, action) else 1
			if code in candidate.values():
				break
			candidate[action] = code
		if candidate.size() == actions.size() and score > best_score:
			best = candidate
			best_score = score
	return best


func merge_saved(config: ConfigFile, pending: ConfigFile) -> void:
	# Normaliza primeiro a versão em disco para uma preferência rejeitada não reaparecer
	# quando outra tecla for alterada. Preferências pendentes têm prioridade no novo conjunto.
	var disk := ConfigFile.new()
	var saved := resolve(config)
	for action in saved:
		disk.set_value(SECTION, action, saved[action])
	var merged := resolve(disk, pending)
	for action in merged:
		if config.has_section_key(SECTION, action) or pending.has_section_key(SECTION, action):
			config.set_value(SECTION, action, merged[action])
