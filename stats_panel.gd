extends Panel

@onready var label_km = $VBox/LabelKM
@onready var label_time = $VBox/LabelTime
@onready var label_lifetime = $VBox/LabelLifetime
@onready var label_top_speed = $VBox/LabelTopSpeed
@onready var label_drifts = $VBox/LabelDrifts
@onready var label_top_angle = $VBox/LabelTopAngle

@onready var car = get_node("/root/Main/car")


func toggle():
	visible = not visible
	if visible:
		_update()


func _process(_delta):
	# Keep stats live-updating while the panel is open, instead of only
	# refreshing once at toggle time.
	if visible:
		_update()


func _update():
	var s = SaveSystem.data["stats"]

	label_km.text = "KM Travelled: %.2f km" % s["km_travelled"]

	var total_sec = int(s["lifetime_seconds"])
	var h = total_sec / 3600
	var m = (total_sec % 3600) / 60
	var sec = total_sec % 60
	label_lifetime.text = "Lifetime Time: %02d:%02d:%02d" % [h, m, sec]

	# Session time now comes straight from the car's own running clock,
	# not from total engine frames (which never reset between sessions).
	var session_sec = int(car.session_time)
	var sh = session_sec / 3600
	var sm = (session_sec % 3600) / 60
	var ss = session_sec % 60
	label_time.text = "Session Time: %02d:%02d:%02d" % [sh, sm, ss]

	label_top_speed.text = "Top Speed: %.1f km/h" % s["max_speed"]
	label_drifts.text = "Total Drifts: %d" % s["drift_count"]
	label_top_angle.text = "Top Drift Angle: %.2f rad" % s["top_drift_angle"]
