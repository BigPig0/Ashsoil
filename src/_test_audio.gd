extends Node
## §9 音频资源回归：程序化占位 SFX 存在、可加载、可播放；缺失资源静默失败

var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame

	# ① 占位资源文件存在
	for sfx_name in ["attack", "levelup", "eat", "player_death", "boss_phase", "blood_moon"]:
		_check("sfx file " + sfx_name, ResourceLoader.exists("res://assets/audio/sfx/%s.wav" % sfx_name))
	_check("ui menu_open file", ResourceLoader.exists("res://assets/audio/sfx/ui/menu_open.wav"))
	_check("ui menu_close file", ResourceLoader.exists("res://assets/audio/sfx/ui/menu_close.wav"))

	# ② SFX 可播放（对象池中至少一个 player 处于播放状态）
	AudioManager.play_sfx("levelup")
	await get_tree().process_frame
	var playing: bool = false
	for player in AudioManager._sfx_players:
		if player.playing:
			playing = true
	_check("sfx plays", playing)

	# ③ UI 音效加载到专用 player
	AudioManager.play_ui("menu_open")
	_check("ui stream loaded", AudioManager._ui_player.stream != null)

	# ④ 缺失资源静默失败（不崩溃、不阻塞）
	AudioManager.play_sfx("nonexistent_sound")
	AudioManager.play_ui("nonexistent_sound")
	_check("missing sfx silent", true)

	print("RESULT audio fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)
