extends CharacterBody2D
var speed = 0.0
var acceleration = 900.0
var max_speed = 500.0
var friction = 0.98
var rotation_speed = 3.0
var grip = 0.08
var active = false
var session_time = 0.0
var drift_count = 0
var is_drifting = false
# ---------- Gearbox ----------
var gear = 0                  # -1 = reverse, 0 = neutral, 1-6 = forward gears (starts in neutral)
var gear_max_speeds = []      # filled in _ready(): one speed cap per forward gear (1..6)
var reverse_max_speed = 150.0

# ---------- Transmission mode ----------
var transmission_mode = "manual"   # "manual" or "automatic"
const AUTO_UPSHIFT_RATIO = 0.9     # shift up once we hit 90% of current gear's cap
const AUTO_DOWNSHIFT_RATIO = 0.55  # shift down once below 55% of the lower gear's cap (hysteresis prevents gear hunting)

var car_skins = [
	preload("res://cars/colorkit.svg"),
	preload("res://cars/colorkit (1).svg"),
	preload("res://cars/colorkit (2).svg"),
	preload("res://cars/colorkit (3).svg"),
	preload("res://cars/simple-travel-car-top_view.svg")
]
var current_skin = 0
@onready var drift_marks = get_node("/root/Main/DriftMarks")
@onready var engine = $EngineSound
@onready var smoke = $Smoke
@onready var sprite = $Sprite2D

# ---------- Smoke position ----------
# Smoke's original authored local position (rear of the car for forward
# driving). Smoke is now simply suppressed entirely during reverse (see
# _physics_process), rather than repositioned/mirrored, since the trailing
# edge is ambiguous in reverse and mirroring caused it to visually pop out
# in front of the car instead.
var smoke_base_position: Vector2

# ---------- Hover stats popup (built fresh in code, not reusing StatsPanel) ----------
var hover_radius = 110.0          # how close the mouse needs to be to show the popup
var hover_popup: PanelContainer   # created in _ready()
var hover_label: Label

# Display-only toggle: Ctrl+I hides/shows the popup, but stat TRACKING in
# _physics_process never stops — only whether _update_hover_stats() is
# allowed to make the popup visible. Tracking and display are independent.
var stats_display_enabled = true

# Throttle: re-checking mouse distance and rebuilding the label text every
# single physics frame (60/sec) is wasted work most of the time, since the
# mouse position rarely changes meaningfully between two consecutive frames.
# Checking ~12x/sec instead is visually indistinguishable but far cheaper.
var _hover_check_timer = 0.0
const HOVER_CHECK_INTERVAL = 0.08

# ---------- Cheat code ----------
var cheat_max_speed = 1400.0
var cheat_acceleration = 2200.0
var cheat_active = false
var cheat_buffer = ""
const CHEAT_CODE = "driftasf"

# ---------- Mouse passthrough click zone ----------
# On Windows, DisplayServer.window_set_mouse_passthrough() uses SetWindowRgn
# internally — the area OUTSIDE the polygon is not just click-through, it is
# NOT DRAWN AT ALL. This is a Windows API constraint, not a Godot bug, and
# there is no way to keep partial click-through AND avoid visual clipping.
# The only real fix is sizing the region generously enough that NOTHING you
# ever draw near the car (sprite, smoke trail, hover popup) can fall outside
# it during normal play. Car's longest dimension is ~150-190px on screen, so
# this region is sized with deliberate, generous margin around that.
var click_forward_radius = 160.0   # reach in front of the car
var click_back_radius = 320.0      # reach behind the car (covers smoke trail with margin)
var click_side_radius = 200.0      # reach to each side (covers hover popup width)
var click_up_radius = 340.0        # extra reach upward (covers hover popup height + margin above the car)
var _last_passthrough_pos: Vector2 = Vector2.INF
var _last_passthrough_rot: float = 0.0

# Time-based throttle so window_set_mouse_passthrough() can never fire more
# often than this, regardless of how fast the car moves/spins — calling it
# too often causes OS-level stutter (confirmed Windows-specific behavior).
var _passthrough_timer: float = 0.0
const PASSTHROUGH_UPDATE_INTERVAL: float = 0.15


func _ready():
	current_skin = int(SaveSystem.data["car"]["skin_index"]) % car_skins.size()
	if current_skin < 0:
		current_skin += car_skins.size()
	sprite.texture = car_skins[current_skin]
	_build_gear_caps()
	_build_hover_popup()
	_update_passthrough()

	smoke_base_position = smoke.position
	smoke.z_as_relative = true
	smoke.z_index = sprite.z_index - 1


func _build_gear_caps():
	# Divide max_speed evenly into 6 gear caps: 1/6, 2/6, 3/6 ... 6/6.
	gear_max_speeds.clear()
	for i in range(1, 7):
		gear_max_speeds.append(max_speed * (float(i) / 6.0))


func _build_hover_popup():
	# A small styled floating box, built entirely in code so it never
	# inherits a default flat-gray Panel style from elsewhere in the scene.
	hover_popup = PanelContainer.new()
	hover_popup.visible = false
	hover_popup.z_index = 4096
	hover_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.05, 0.05, 0.78)
	style.set_corner_radius_all(8)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.border_color = Color(1, 1, 1, 0.15)
	hover_popup.add_theme_stylebox_override("panel", style)

	hover_label = Label.new()
	hover_label.add_theme_font_size_override("font_size", 13)
	hover_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	hover_popup.add_child(hover_label)

	get_node("/root/Main/StatsLayer").add_child(hover_popup)


func _input(event):
	if event is InputEventKey and event.pressed:
		if event.ctrl_pressed and event.keycode == KEY_S:
			change_car()

		# Ctrl+I: display-only toggle. Stat TRACKING below in
		# _physics_process keeps running either way — this only controls
		# whether the popup is ALLOWED to show when hovering.
		if event.ctrl_pressed and event.keycode == KEY_I:
			stats_display_enabled = not stats_display_enabled
			if not stats_display_enabled:
				hover_popup.visible = false

		# Ctrl+M: toggle manual <-> automatic transmission.
		if event.ctrl_pressed and event.keycode == KEY_M:
			transmission_mode = "automatic" if transmission_mode == "manual" else "manual"
			print("Transmission: ", transmission_mode)

		# ---- Gearbox controls ----
		# Ctrl+1..6 -> forward gears, Ctrl+0 -> neutral, Ctrl+R -> reverse.
		# Accept BOTH top-row number keys AND numpad keys (Godot treats them
		# as completely different keycodes: KEY_0..KEY_6 vs KEY_KP_0..KEY_KP_6).
		# Forward-gear/neutral keys only apply in MANUAL mode, since the
		# auto-shifter owns forward gear selection in AUTOMATIC mode.
		# Reverse stays manually selectable in both modes (like a real R/N/D
		# lever), since no auto-shifter here decides when you want to back up.
		if event.ctrl_pressed:
			var picked_gear = -99   # sentinel: no gear key pressed this event
			if transmission_mode == "manual":
				if event.keycode >= KEY_0 and event.keycode <= KEY_6:
					picked_gear = event.keycode - KEY_0
				elif event.keycode >= KEY_KP_0 and event.keycode <= KEY_KP_6:
					picked_gear = event.keycode - KEY_KP_0
				if picked_gear != -99:
					_set_gear(picked_gear)
			if event.keycode == KEY_R:
				_set_gear(-1)

		if event.keycode == KEY_ESCAPE:
			active = false
		if event.keycode == KEY_C:
			change_car()

		# ---- Cheat code buffer (letters only) ----
		if not event.echo and event.keycode >= KEY_A and event.keycode <= KEY_Z:
			var letter: String = OS.get_keycode_string(event.keycode).to_lower()
			cheat_buffer += letter
			if cheat_buffer.length() > CHEAT_CODE.length():
				cheat_buffer = cheat_buffer.substr(cheat_buffer.length() - CHEAT_CODE.length())
			if cheat_buffer == CHEAT_CODE:
				_activate_cheat()

	if event is InputEventMouseButton and event.pressed:
		var mouse = get_global_mouse_position()
		var distance = global_position.distance_to(mouse)
		if distance < 100:
			active = true
		else:
			active = false


func _activate_cheat():
	cheat_active = true
	cheat_buffer = ""
	SaveSystem.data["stats"]["cheat_unlocked"] = true
	SaveSystem.save_data()
	engine.pitch_scale = 1.5
	print("Cheat code activated: DRIFTASF — turbo mode ON")


func _set_gear(new_gear: int):
	gear = new_gear
	# Gear changes take effect on speed immediately:
	# - Neutral: no snap needed, friction in _physics_process will coast it down on its own.
	# - Reverse: clamp into the reverse range (and zero out if it was positive/forward).
	# - Forward gear: clamp into [0, this gear's cap] (and zero out if it was negative/reverse).
	# This also means going reverse -> neutral -> forward (or vice versa) cleanly resets
	# direction instead of carrying over leftover speed from the old gear.
	if gear == -1:
		speed = clamp(speed, -reverse_max_speed, 0.0)
	elif gear >= 1:
		var cap = gear_max_speeds[gear - 1]
		speed = clamp(speed, 0.0, cap)


func _update_automatic_transmission():
	# Only steps forward gears (1-6) automatically. Reverse and neutral stay
	# under manual control even in automatic mode — mirrors a real car's
	# R/N/D selector, where "D" is the only part that's actually automatic.
	if transmission_mode != "automatic" or cheat_active:
		return
	if gear == -1:
		return
	if gear == 0:
		if Input.is_action_pressed("ui_up"):
			_set_gear(1)
		return

	var current_cap = gear_max_speeds[gear - 1]
	if gear < 6 and speed >= current_cap * AUTO_UPSHIFT_RATIO:
		_set_gear(gear + 1)
	elif gear > 1:
		var lower_cap = gear_max_speeds[gear - 2]
		if speed < lower_cap * AUTO_DOWNSHIFT_RATIO:
			_set_gear(gear - 1)


func change_car():
	current_skin = (current_skin + 1) % car_skins.size()
	sprite.texture = car_skins[current_skin]
	SaveSystem.data["car"]["skin_index"] = current_skin
	SaveSystem.save_data()


func _physics_process(delta):
	session_time += delta
	SaveSystem.data["stats"]["lifetime_seconds"] += delta
	_auto_save_check(delta)

	_passthrough_timer += delta
	if _passthrough_timer >= PASSTHROUGH_UPDATE_INTERVAL:
		_passthrough_timer = 0.0
		_update_passthrough()

	_hover_check_timer += delta
	if _hover_check_timer >= HOVER_CHECK_INTERVAL:
		_hover_check_timer = 0.0
		_update_hover_stats()

	smoke.position = smoke_base_position

	if not active:
		speed *= friction
		smoke.emitting = false
		engine.volume_db = -80
		move_and_slide()
		return

	_update_automatic_transmission()

	# ACCELERATION
	# Cheat mode completely bypasses the gearbox, exactly as before.
	var current_accel = cheat_acceleration if cheat_active else acceleration
	var current_max_speed = max_speed
	if cheat_active:
		current_max_speed = cheat_max_speed
	elif gear == 0:
		current_max_speed = 0.0
	elif gear == -1:
		current_max_speed = reverse_max_speed
	else:
		current_max_speed = gear_max_speeds[gear - 1]

	if cheat_active:
		# Unchanged cheat behavior.
		if Input.is_action_pressed("ui_up"):
			speed += current_accel * delta
		else:
			speed *= friction
		speed = clamp(speed, 0.0, current_max_speed)
	elif gear == 0:
		# Neutral: input does nothing, car just coasts down via friction.
		speed *= friction
	elif gear == -1:
		# Reverse: ui_up pushes speed negative (backward), capped at -reverse_max_speed.
		if Input.is_action_pressed("ui_up"):
			speed -= current_accel * delta
			speed = max(speed, -current_max_speed)
		else:
			speed *= friction
	else:
		# Forward gear: accelerate up to this gear's cap.
		if Input.is_action_pressed("ui_up"):
			speed += current_accel * delta
		else:
			speed *= friction
		speed = clamp(speed, 0.0, current_max_speed)

	# Avoid divide-by-zero below when in neutral (current_max_speed == 0).
	var speed_ratio_denominator = current_max_speed if current_max_speed > 0.0 else max_speed

	# TRACK MAX SPEED — this and all stats below ALWAYS run, regardless of
	# whether the popup display is currently toggled on or off via Ctrl+I.
	var speed_kmh = speed * 0.036
	if speed_kmh > SaveSystem.data["stats"]["max_speed"]:
		SaveSystem.data["stats"]["max_speed"] = speed_kmh

	# STEERING
	var steer = 0
	if Input.is_action_pressed("ui_left"):
		steer = -1
	if Input.is_action_pressed("ui_right"):
		steer = 1
	rotation += steer * (abs(speed) / speed_ratio_denominator) * rotation_speed * delta

	# MOVEMENT
	var forward = Vector2.RIGHT.rotated(rotation)
	velocity = velocity.lerp(forward * speed, grip)

	# DRIFT DETECTION
	# Threshold scales with the CURRENT GEAR's cap (not a fixed number) — otherwise
	# low gears (e.g. gear 1 capped at ~83) could never reach a fixed 150 threshold
	# and would never trigger drift/smoke at all.
	var drift_speed_threshold = speed_ratio_denominator * 0.45
	var sliding = velocity.angle_to(forward)
	var drifting_now = abs(sliding) > 0.3 and abs(speed) > drift_speed_threshold
	if drifting_now and not is_drifting:
		drift_count += 1
		SaveSystem.data["stats"]["drift_count"] += 1
	is_drifting = drifting_now

	if abs(sliding) > SaveSystem.data["stats"]["top_drift_angle"]:
		SaveSystem.data["stats"]["top_drift_angle"] = abs(sliding)

	# TRACK DISTANCE
	SaveSystem.data["stats"]["km_travelled"] += (velocity.length() * delta) / 1000.0

	# ENGINE
	engine.pitch_scale = 0.8 + (abs(speed) / speed_ratio_denominator)
	engine.volume_db = -15 + (abs(speed) / speed_ratio_denominator) * 10

	# SMOKE
	# Never emit while reversing — the trailing edge is ambiguous in reverse
	# (the car's visual "front" becomes the leading edge), so smoke would sit
	# in the wrong place regardless of positioning tricks. Simplest and most
	# reliable fix is to just suppress it outright during reverse gear.
	smoke.emitting = drifting_now and gear != -1

	move_and_slide()


func _update_hover_stats():
	# If display is toggled off via Ctrl+I, never show the popup — but this
	# function being throttled/skipped does NOT affect stat tracking above,
	# which runs unconditionally in _physics_process every frame.
	if not stats_display_enabled:
		hover_popup.visible = false
		return

	var mouse = get_global_mouse_position()
	var distance = global_position.distance_to(mouse)
	if distance < hover_radius:
		hover_popup.visible = true
		var s = SaveSystem.data["stats"]
		hover_label.text = (
			"KM: %.2f   Top: %.0f km/h\nDrifts: %d   Best angle: %.2f rad\nMode: %s"
			% [s["km_travelled"], s["max_speed"], s["drift_count"], s["top_drift_angle"], transmission_mode.to_upper()]
		)
		var popup_size = hover_popup.size
		hover_popup.global_position = global_position - Vector2(popup_size.x / 2.0, popup_size.y + 36.0)
	else:
		hover_popup.visible = false


func _update_passthrough():
	var moved_enough: bool = _last_passthrough_pos == Vector2.INF or global_position.distance_to(_last_passthrough_pos) >= 4.0
	var rot_now: float = rotation
	var rot_delta: float = wrapf(rot_now - _last_passthrough_rot, -PI, PI)
	var turned_enough: bool = abs(rot_delta) >= 0.1
	if not moved_enough and not turned_enough:
		return
	_last_passthrough_pos = global_position
	_last_passthrough_rot = rot_now

	# Build a generously-sized oval so the car, its smoke trail, AND the
	# hover popup above it are ALWAYS fully inside the region — on Windows,
	# anything outside is not drawn (a Windows API constraint, not a bug),
	# so the only reliable fix is sizing this region with real margin once.
	#
	# IMPORTANT: the hover popup is always positioned in fixed SCREEN-SPACE
	# above the car (global_position - Vector2(x, popup_height)), regardless
	# of which way the car is rotated. So the extra upward margin below is
	# added in plain screen-space (Vector2.UP), NOT in the car's rotated
	# side_dir — otherwise the wider part of the oval would spin with the
	# car instead of staying fixed above it where the popup actually is.
	var forward_dir = Vector2.RIGHT.rotated(rotation)
	var side_dir = Vector2.RIGHT.rotated(rotation + PI / 2.0)

	var steps = 20
	var points = PackedVector2Array()
	for i in range(steps):
		var ang = (TAU / steps) * i
		var cx = cos(ang)
		var cy = sin(ang)
		var radius_forward_back = click_forward_radius if cx > 0 else click_back_radius
		var point = global_position
		point += forward_dir * (cx * radius_forward_back)
		point += side_dir * (cy * click_side_radius)
		# Extra fixed screen-space margin upward to guarantee the hover
		# popup (always above the car on screen) stays inside the region.
		if cy < 0:
			point += Vector2.UP * (click_up_radius - click_side_radius) * (-cy)
		points.append(point)

	DisplayServer.window_set_mouse_passthrough(points)


var _save_timer = 0.0
func _auto_save_check(delta):
	_save_timer += delta
	if _save_timer >= 10.0:
		_save_timer = 0.0
		SaveSystem.save_data()
