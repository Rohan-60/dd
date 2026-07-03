extends Node

func _physics_process(_delta):
	var car = get_node("/root/Main/car")
	var screen = DisplayServer.screen_get_size()
	var pos = car.global_position
	pos.x = clamp(pos.x, 30, screen.x - 30)
	pos.y = clamp(pos.y, 30, screen.y - 30)
	car.global_position = pos
