extends Node2D

var life = 1.0

func _process(delta):

	life -= delta

	modulate.a = life

	if life <= 0:
		queue_free()
