extends Node
## 大厅背景乐：开机算一遍探索层（后台线程），之后淡入循环播放。
## 没有音乐素材，所以直接复用 MusicSynth 的合成乐句；音量跟随 Sfx.master_volume × music_volume。

const MusicSynthScript := preload("res://scripts/audio/music_synth.gd")

const BUS := "Music"
const FADE_IN := 2.5
const SYNC := 0.2
const TRIM_DB := -5.0
const LOBBY_MOOD := "explore"

static var _stream: AudioStreamWAV = null
static var _busy := false
static var _pending: AudioStreamWAV = null

var _player: AudioStreamPlayer = null
var _bus := -1
var _task := -1
var _fade := 0.0
var _sync := 0.0


func _ready() -> void:
	_bus = _ensure_bus()
	_player = AudioStreamPlayer.new()
	_player.bus = BUS
	_player.volume_db = -40.0
	add_child(_player)
	if _stream != null:
		_start_play()
		return
	if _pending != null:
		return
	if _busy:
		return
	_busy = true
	_task = WorkerThreadPool.add_task(_build, false, "lobby_music")


func _build() -> void:
	# 只写静态槽位，不往场景里 call_deferred：节点可能先一步被释放。
	_pending = MusicSynthScript.build(LOBBY_MOOD, 0)


func _ensure_bus() -> int:
	var idx := AudioServer.get_bus_index(BUS)
	if idx >= 0:
		return idx
	AudioServer.add_bus()
	idx = AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, BUS)
	AudioServer.set_bus_send(idx, "Master")
	return idx


func _start_play() -> void:
	if _stream == null or _player == null:
		return
	_player.stream = _stream
	_player.volume_db = -40.0
	_fade = 0.0
	_player.play()


func _process(delta: float) -> void:
	if _pending != null:
		_stream = _pending
		_pending = null
		_busy = false
		if _player != null and not _player.playing:
			_start_play()
	if _player == null or not _player.playing:
		return
	if _fade < 1.0:
		_fade = minf(1.0, _fade + delta / FADE_IN)
		_player.volume_db = -40.0 + 40.0 * _fade + TRIM_DB * _fade
	_sync -= delta
	if _sync > 0.0:
		return
	_sync = SYNC
	if _bus < 0:
		_bus = _ensure_bus()
	var sfx: Node = get_node_or_null("/root/Sfx")
	var gain: float = 1.0
	if sfx != null:
		gain = clampf(float(sfx.get("master_volume")) * float(sfx.get("music_volume")), 0.0, 1.0)
	AudioServer.set_bus_volume_db(_bus, linear_to_db(clampf(gain, 0.0001, 1.0)))


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
