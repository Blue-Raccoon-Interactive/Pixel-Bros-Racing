class_name ItemBox
extends Area2D

## Emitido quando o item é coletado por um kart.
signal item_collected(item: ItemBox, kart: Node2D)

## Itens possíveis de sortear nesta caixa. Se vazio, usa fallback_item_type.
@export var item_pool: Array[ItemData] = []

## Fallback legado caso a cena ainda use String.
@export var fallback_item_type: String = ""

## Tempo (s) antes do item reaparecer após ser coletado.
@export_range(0.0, 60.0, 1.0) var respawn_time: float = 8.0

## Se maior que 0, sobrescreve a duração do ItemData sorteado.
@export_range(0.0, 30.0, 0.5) var effect_duration_override: float = 0.0

## Quadros por segundo da animação da sprite (tira vertical da caixa).
@export_range(1.0, 30.0, 1.0) var animation_fps: float = 8.0

@onready var sprite: Sprite2D = $Sprite2D

##Audio de Coleta da Caixa
@onready var audio_coleta: AudioStreamPlayer2D = $AudioColeta

var _is_available: bool = true
var _respawn_timer: float = 0.0
var _base_position: Vector2 = Vector2.ZERO
var _float_time: float = 0.0
var _anim_time: float = 0.0
## Na LAN, o gerenciador controla a disponibilidade e o monitoramento.
var externally_managed := false


func _ready() -> void:
	monitoring = not externally_managed
	monitorable = not externally_managed
	_base_position = position
	if not externally_managed and not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	if not _is_available:
		if externally_managed:
			return
		_respawn_timer += delta
		if _respawn_timer >= respawn_time:
			_respawn()
		return

	_float_time += delta
	var offset: float = sin(_float_time * 3.0) * 6.0
	if externally_managed:
		# A colisão fica na posição do percurso em todos os peers.
		sprite.position.y = offset
	else:
		position = Vector2(_base_position.x, _base_position.y + offset)

	if sprite != null and sprite.vframes > 1:
		_anim_time += delta
		var interval: float = 1.0 / maxf(animation_fps, 1.0)
		if _anim_time >= interval:
			_anim_time = fmod(_anim_time, interval)
			sprite.frame = (sprite.frame + 1) % sprite.vframes


func _on_body_entered(body: Node2D) -> void:
	if not _is_available:
		return
	if not body.is_in_group("race_kart"):
		return

	var kart: Kart = body as Kart
	if kart == null or kart.has_item():
		return

	var equipped: bool = false
	var chosen: ItemData = pick_item_data()

	if chosen != null:
		equipped = kart.equip_item_data(chosen)
	elif fallback_item_type != "":
		equipped = kart.equip_item(fallback_item_type, effect_duration_override)

	if equipped:
		audio_coleta.play() ##<- Audio play coleta da caixa. 
		_set_available(false)
		item_collected.emit(self, kart)


func pick_item_data() -> ItemData:
	var valid_items: Array[ItemData] = []
	for entry in item_pool:
		if entry != null:
			valid_items.append(entry)
	if valid_items.is_empty():
		return null
	var chosen: ItemData = valid_items.pick_random()
	if effect_duration_override > 0.0 and chosen is TimedItemData:
		var timed := chosen.duplicate() as TimedItemData
		timed.duration = effect_duration_override
		return timed
	return chosen


func is_available() -> bool:
	return _is_available


func apply_external_state(available: bool, detect_bodies: bool) -> void:
	if available and not _is_available:
		_reset_animation()
		sprite.position.y = 0.0
	_is_available = available
	visible = available
	set_deferred("monitoring", available and detect_bodies)


func _set_available(available: bool) -> void:
	_is_available = available
	set_deferred("monitoring", available)
	set_deferred("monitorable", available)
	set_deferred("visible", available)


func _respawn() -> void:
	_respawn_timer = 0.0
	_reset_animation()
	_set_available(true)


func _reset_animation() -> void:
	_float_time = 0.0
	_anim_time = 0.0
	position = _base_position


## Chamado pelo RaceManager para forçar respawn (ex.: reinício da corrida).
func reset() -> void:
	_respawn()


## Reposiciona o item e atualiza a posição base da animação.
func set_base_position(new_position: Vector2) -> void:
	_base_position = new_position
	position = new_position
