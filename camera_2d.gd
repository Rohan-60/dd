extends Camera2D

@export var min_zoom = 1.0
@export var max_zoom = 0.7

@onready var car = get_parent()


func _process(delta):

	var t = car.speed / car.max_speed

	var z = lerp(
		min_zoom,
		max_zoom,
		t
	)

	zoom = Vector2(z, z)
