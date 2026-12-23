class_name OilSlickItemData
extends DeployableItemData

@export var spin_duration: float = 1.2
@export var spin_speed: float = 10.0
@export_range(0.1, 1.0, 0.05) var slip_drag_multiplier: float = 0.55
@export_range(0.8, 2.0, 0.05) var slide_speed_multiplier: float = 1.05
