extends Node
## 音频系统管理器（Autoload 单例）
## 实现策划案 §9 音频设计方向 + §10.3 无障碍音频选项
##
## 职责：
##   - BGM 分段播放（主菜单/白天/夜晚/战斗，策划案 §9.1）
##   - SFX 一次性播放（UI/攻击/采集/受击，策划案 §9.2）
##   - 动态混音：BGM 在战斗状态自动降低音量 30%（§9.3）
##   - 持久化音量设置到 user://settings.json
##   - 提供接口供 MOD/本体触发音效（emit 事件 + AudioManager 监听）
##
## 音频资源约定（策划案 §9.2）：
##   - BGM: res://assets/audio/bgm/{name}.ogg
##   - SFX: res://assets/audio/sfx/{name}.ogg（缺失时回退同名 .wav 占位音效）
##   - 资源不存在时静默失败，不报错（避免阻碍开发）
##
## 使用方式：
##   AudioManager.play_bgm("main_menu")
##   AudioManager.play_sfx("ui_click")
##   AudioManager.set_master_volume(0.8)

signal bgm_changed(track_name: String)
signal volume_changed(channel: String, value: float)

# ============================================================
# 通道分类（策划案 §9.3）
# ============================================================
enum Channel {
	MASTER,    # 主音量（影响所有通道）
	BGM,        # 背景音乐
	SFX,        # 音效
	AMBIENT,    # 环境音（风声、雨声等）
	UI          # UI 音效
}

const CHANNEL_NAMES: Array = ["master", "bgm", "sfx", "ambient", "ui"]

# 默认音量（0.0 ~ 1.0）
const DEFAULT_VOLUMES: Dictionary = {
	Channel.MASTER: 1.0,
	Channel.BGM: 0.7,
	Channel.SFX: 0.8,
	Channel.AMBIENT: 0.5,
	Channel.UI: 0.8
}

# ============================================================
# State
# ============================================================
var _volumes: Dictionary = {}
var _bgm_player: AudioStreamPlayer
var _ambient_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []  # 对象池
var _ui_player: AudioStreamPlayer
const _SFX_POOL_SIZE: int = 8

var _current_bgm: String = ""
var _bgm_fade_tween: Tween
var _combat_mode: bool = false  # 战斗模式下 BGM 音量降低

var _settings_path: String = "user://settings.json"

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_load_settings()
	_create_players()
	# 监听游戏状态切换自动 BGM
	EventBus.subscribe("game_state_changed", _on_game_state_changed)
	EventBus.subscribe("day_night_transition", _on_day_night_transition)
	EventBus.subscribe("player_death", _on_player_death)

func _create_players() -> void:
	## 创建 AudioStreamPlayer 节点池
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.name = "BGMPlayer"
	_bgm_player.bus = "Master"
	add_child(_bgm_player)
	_ambient_player = AudioStreamPlayer.new()
	_ambient_player.name = "AmbientPlayer"
	add_child(_ambient_player)
	_ui_player = AudioStreamPlayer.new()
	_ui_player.name = "UIPlayer"
	add_child(_ui_player)
	# SFX 对象池：支持多 SFX 同时播放
	for i in range(_SFX_POOL_SIZE):
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		player.name = "SFXPlayer_%d" % i
		add_child(player)
		_sfx_players.append(player)
	_apply_volumes()

# ============================================================
# BGM 播放
# ============================================================
func play_bgm(track_name: String) -> void:
	## 播放 BGM，名称为空时停止
	if track_name == _current_bgm:
		return
	if track_name.is_empty():
		stop_bgm()
		return
	var stream: AudioStream = _load_audio("bgm/%s" % track_name)
	if stream == null:
		push_warning("AudioManager: BGM 不存在 bgm/%s" % track_name)
		return
	# 平滑过渡淡入淡出（1 秒）
	_fade_to_new_bgm(stream)
	_current_bgm = track_name
	bgm_changed.emit(track_name)

func stop_bgm() -> void:
	if _bgm_fade_tween and _bgm_fade_tween.is_running():
		_bgm_fade_tween.kill()
	_bgm_player.stop()
	_current_bgm = ""

func _fade_to_new_bgm(stream: AudioStream) -> void:
	## 1 秒淡出旧 BGM，淡入新 BGM
	if _bgm_fade_tween and _bgm_fade_tween.is_running():
		_bgm_fade_tween.kill()
	_bgm_fade_tween = create_tween()
	if _bgm_player.playing:
		_bgm_fade_tween.tween_property(_bgm_player, "volume_db", -40.0, 0.5)
		_bgm_fade_tween.tween_callback(_bgm_player.stop)
	else:
		_bgm_fade_tween.tween_interval(0.0)
	_bgm_player.stream = stream
	_bgm_fade_tween.tween_callback(_bgm_player.play)
	_bgm_fade_tween.tween_property(_bgm_player, "volume_db", _get_bgm_volume_db(), 0.5)

# ============================================================
# SFX 播放
# ============================================================
func play_sfx(track_name: String) -> void:
	## 播放一次性音效（从对象池取空闲 player）
	var stream: AudioStream = _load_audio("sfx/%s" % track_name)
	if stream == null:
		return  # 静默失败，避免阻塞开发
	_play_sfx_stream(stream)


func play_audio_asset(relative_path: String) -> void:
	## 通用音频播放（数据 sound 字段；PathResolver 解析 res:// 与 core/MOD assets/audio）
	if relative_path.is_empty():
		return
	var stream: AudioStream = PathResolver.load_audio_asset(relative_path)
	if stream == null:
		return
	_play_sfx_stream(stream)


func _play_sfx_stream(stream: AudioStream) -> void:
	var player: AudioStreamPlayer = _find_idle_sfx_player()
	if player == null:
		return
	player.stream = stream
	player.volume_db = _get_channel_volume_db(Channel.SFX)
	player.play()

func play_ui(track_name: String) -> void:
	## 播放 UI 音效（按钮点击/开关面板）
	var stream: AudioStream = _load_audio("sfx/ui/%s" % track_name)
	if stream == null:
		stream = _load_audio("sfx/%s" % track_name)
	if stream == null:
		return
	_ui_player.stream = stream
	_ui_player.volume_db = _get_channel_volume_db(Channel.UI)
	_ui_player.play()

func _find_idle_sfx_player() -> AudioStreamPlayer:
	## 找一个空闲的 SFX player；全部占用则取第 0 个（强制停止）
	for player in _sfx_players:
		if not player.playing:
			return player
	return _sfx_players[0]

# ============================================================
# 音量控制
# ============================================================
func set_volume(channel: int, value: float) -> void:
	## 设置通道音量（0.0 ~ 1.0）
	var clamped: float = clampf(value, 0.0, 1.0)
	_volumes[channel] = clamped
	_apply_volumes()
	volume_changed.emit(CHANNEL_NAMES[channel], clamped)
	_save_settings()

func get_volume(channel: int) -> float:
	return float(_volumes.get(channel, DEFAULT_VOLUMES[channel]))

func _apply_volumes() -> void:
	## 应用音量到所有 player（通过 volume_db 而非 Bus，简化实现）
	_bgm_player.volume_db = _get_bgm_volume_db()
	_ui_player.volume_db = _get_channel_volume_db(Channel.UI)
	for player in _sfx_players:
		player.volume_db = _get_channel_volume_db(Channel.SFX)
	_ambient_player.volume_db = _get_channel_volume_db(Channel.AMBIENT)

func _get_channel_volume_db(channel: int) -> float:
	## 单通道音量 → dB
	var master: float = get_volume(Channel.MASTER)
	var ch: float = get_volume(channel)
	var combined: float = master * ch
	if combined <= 0.0:
		return -80.0
	return linear_to_db(combined)

func _get_bgm_volume_db() -> float:
	## BGM 受战斗模式影响（§9.3：战斗时自动降低 30%）
	var base: float = _get_channel_volume_db(Channel.BGM)
	if _combat_mode:
		base -= 3.0  # -3 dB 约等于音量减半
	return base

# ============================================================
# 战斗模式（动态混音）
# ============================================================
func set_combat_mode(active: bool) -> void:
	## 战斗模式下 BGM 自动降低音量（§9.3）
	if _combat_mode == active:
		return
	_combat_mode = active
	if _bgm_player.playing:
		var target_db: float = _get_bgm_volume_db()
		var tween: Tween = create_tween()
		tween.tween_property(_bgm_player, "volume_db", target_db, 0.5)

# ============================================================
# 资源加载
# ============================================================
func _load_audio(relative_path: String) -> AudioStream:
	## 加载音频资源：项目内置 res://assets/audio 优先，其次 core/MOD 外部 assets/audio
	## （.ogg 优先，回退 .wav 占位音效）；资源不存在返回 null（静默失败）
	return PathResolver.load_audio_asset(relative_path)

# ============================================================
# 事件回调（自动切换 BGM）
# ============================================================
func _on_game_state_changed(data: Variant) -> void:
	if not data is Dictionary:
		return
	var new_state: int = int(data.get("new", -1))
	match new_state:
		GameManager.GameState.MAIN_MENU:
			play_bgm("main_menu")
		GameManager.GameState.PLAYING:
			# 游戏中 BGM 由昼夜决定，见 _on_day_night_transition
			_on_day_night_transition({})
		GameManager.GameState.PAUSED:
			# 暂停时降低 BGM 音量
			if _bgm_player.playing:
				var tween: Tween = create_tween()
				tween.tween_property(_bgm_player, "volume_db", -30.0, 0.3)
		_:
			pass

func _on_day_night_transition(_data: Variant) -> void:
	## 昼夜切换时切换 BGM（白天/夜晚）
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	var time_sys: TimeSystem = get_node_or_null("/root/Main/TimeSystem") as TimeSystem
	if not time_sys:
		return
	if time_sys.is_daytime():
		play_bgm("day")
	else:
		play_bgm("night")

func _on_player_death(_data: Variant) -> void:
	## 玩家死亡时切换 BGM
	play_bgm("death")

# ============================================================
# 设置持久化
# ============================================================
func _load_settings() -> void:
	## 从 user://settings.json 加载音量设置
	_volumes = DEFAULT_VOLUMES.duplicate()
	if not FileAccess.file_exists(_settings_path):
		return
	var data: Dictionary = _read_json(_settings_path)
	var vol_data: Dictionary = data.get("volumes", {})
	for channel_key in vol_data:
		var channel_int: int = int(channel_key)
		_volumes[channel_int] = float(vol_data[channel_key])

func _save_settings() -> void:
	## 保存音量设置到 user://settings.json
	## 合并写入：保留 controls（键位）/ accessibility / video 等其它段，避免互相覆盖
	var data: Dictionary = _read_json(_settings_path)
	var volumes: Dictionary = {}
	for channel in _volumes:
		volumes[str(channel)] = _volumes[channel]
	data["volumes"] = volumes
	var file: FileAccess = FileAccess.open(_settings_path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data, "\t"))
	file.close()

func _read_json(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {}
	return parsed
