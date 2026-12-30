extends Node
## Звуки: небольшой пул проигрывателей, громкость зависит от расстояния до своего героя.

const NAMES = ["swing", "hit", "break", "hurt", "shoot", "cast", "block", "pickup", "craft", "place", "eat", "levelup", "roar", "slam", "down"]
const VOICES = 10
const HEARING = 360.0

var _streams: Dictionary = {}
var _voices: Array = []
var _next: int = 0
var _last: Dictionary = {}


func _ready() -> void:
	for sound in NAMES:
		_streams[sound] = load("res://assets/sfx/%s.wav" % sound)
	for i in VOICES:
		var voice = AudioStreamPlayer.new()
		add_child(voice)
		_voices.append(voice)


func play(sound: String, distance: float = 0.0) -> void:
	if not _streams.has(sound) or distance > HEARING:
		return
	# Одинаковые звуки в один момент не должны складываться в треск.
	var now = Time.get_ticks_msec()
	if now - _last.get(sound, -1000) < 40:
		return
	_last[sound] = now
	var voice = _voices[_next]
	_next = (_next + 1) % VOICES
	voice.stream = _streams[sound]
	voice.volume_db = -6.0 - distance / 24.0
	voice.pitch_scale = randf_range(0.92, 1.08)
	voice.play()
