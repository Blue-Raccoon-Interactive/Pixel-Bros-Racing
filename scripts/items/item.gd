class_name Item
extends Area2D

## Emitido quando o item é coletado por um kart.
signal item_collected(item: Item, kart: Node2D)

## Tipo do item (ex.: "melzition_and_chupeticion").
@export var item_type: String = "melzition_and_chupeticion"

## Tempo (s) antes do item reaparecer após ser coletado.
@export_range(0.0, 60.0, 1.0) var respawn_time: float = 8.0

## Duração do efeito no kart, em segundos.
@export_range(0.0, 30.0, 0.5) var effect_duration: float = 5.0

var _is_available: bool = true
var _respawn_timer: float = 0.0


func _ready() -> void:
	# Garante que a detecção de colisão esteja ativa.
	monitoring = true
	monitorable = true
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	if not _is_available:
		_respawn_timer += delta
		if _respawn_timer >= respawn_time:
			_respawn()
		return

	# Animação simples: o item flutua para chamar atenção.
	var offset: float = sin(Time.get_ticks_msec() / 200.0) * 4.0
	position = position.lerp(Vector2(position.x, position.y + offset), 0.1)


func _on_body_entered(body: Node2D) -> void:
	if not _is_available:
		return
	if not body.is_in_group("race_kart"):
		return

	var kart: Kart = body as Kart
	if kart == null:
		return

	# Tenta equipar o item no kart (um por vez, por kart).
	if kart.equip_item(item_type, effect_duration):
		_is_available = false
		# Desliga detecção e visibilidade enquanto não estiver disponível.
		set_deferred("monitoring", false)
		set_deferred("monitorable", false)
		set_deferred("visible", false)
		item_collected.emit(self, kart)


func _respawn() -> void:
	_is_available = true
	set_deferred("monitoring", true)
	set_deferred("monitorable", true)
	set_deferred("visible", true)
	_respawn_timer = 0.0


## Chamado pelo RaceManager para forçar respawn (ex.: reinício da corrida).
func reset() -> void:
	_is_available = true
	set_deferred("monitoring", true)
	set_deferred("monitorable", true)
	set_deferred("visible", true)
	_respawn_timer = 0.0
