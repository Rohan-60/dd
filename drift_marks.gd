extends Node2D

const MAX_MARKS = 300
const FADE_TIME = 4.0

var marks = []


func add_mark(pos: Vector2, angle: float):
	# Evict oldest marks first if we're at capacity, BEFORE creating the new one.
	while marks.size() >= MAX_MARKS:
		var oldest = marks.pop_front()
		_free_mark(oldest)

	var line = Line2D.new()
	line.width = 4.0
	line.default_color = Color(0.1, 0.1, 0.1, 0.6)
	# Points are LOCAL to this node, so convert the incoming global position.
	var local_pos = to_local(pos)
	line.add_point(local_pos)
	line.add_point(local_pos + Vector2.RIGHT.rotated(angle) * 8)
	add_child(line)
	marks.append(line)

	var tween = create_tween()
	tween.tween_property(line, "modulate:a", 0.0, FADE_TIME)
	tween.tween_callback(_on_mark_faded.bind(line))


func _on_mark_faded(line: Line2D):
	# The mark may have already been evicted by add_mark()'s capacity check
	# (e.g. if MAX_MARKS was hit before this tween finished). Guard against
	# freeing/erasing something that's already gone.
	if not is_instance_valid(line):
		return
	marks.erase(line)
	line.queue_free()


func _free_mark(line: Line2D):
	if is_instance_valid(line):
		line.queue_free()
