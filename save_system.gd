extends Node

const SAVE_PATH = "user://save.dat"

var data = {
	"stats": {
		"km_travelled": 0.0,
		"lifetime_seconds": 0.0,
		"max_speed": 0.0,
		"drift_count": 0,
		"top_drift_angle": 0.0,
		"cheat_unlocked": false
	},
	"car": {
		"skin_index": 0,
		"color_index": 0
	},
	"smoke": {
		"style_index": 0
	},
	"audio": {
		"master_volume": 1.0,
		"sfx_volume": 1.0
	}
}

func _ready():
	load_data()

func save_data():
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(data))
		file.close()

func load_data():
	if not FileAccess.file_exists(SAVE_PATH):
		save_data()
		return
	var file = FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file:
		var text = file.get_as_text()
		file.close()
		var parsed = JSON.parse_string(text)
		if parsed and typeof(parsed) == TYPE_DICTIONARY:
			_merge(data, parsed)

func _merge(base: Dictionary, loaded: Dictionary):
	for key in loaded.keys():
		if base.has(key):
			if typeof(base[key]) == TYPE_DICTIONARY and typeof(loaded[key]) == TYPE_DICTIONARY:
				_merge(base[key], loaded[key])
			else:
				base[key] = loaded[key]
