class_name NitroFlame
extends Node2D

@onready var flame_sprite: AnimatedSprite2D = get_node_or_null("FlameSprite") as AnimatedSprite2D
@onready var sparks: GPUParticles2D = get_node_or_null("Sparks") as GPUParticles2D


func _ready() -> void:
	set_active(false)


func set_active(active: bool) -> void:
	visible = active

	if flame_sprite != null:
		if active:
			flame_sprite.frame = 0
			flame_sprite.play()
		else:
			flame_sprite.stop()

	if sparks != null:
		sparks.emitting = active
