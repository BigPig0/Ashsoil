extends Node3D
class_name Main3D
## V4.0 3D 主场景入口（Phase 1）：平滑高度场地形 + 第三人称点击移动玩家 + 地形编辑面板
##
## 职责：
## ① 构建 WorldEnvironment（天空/环境光/雾）+ DirectionalLight3D（太阳，实时阴影）+ 海平面水面
## ② 创建 TerrainWorld 与 Player3D，出生点取地形高度
## ③ 正常模式：左键点地面 = 移动指令（带移动标记）；鼠标不锁定，始终用于 UI 点击
## ④ 编辑模式（Tab）：显示地形编辑面板，左键施加笔刷（策划 ⚡.4）
## ⑤ HUD：操作提示（CanvasLayer 解耦）

const WORLD_SEED: int = 20261205
const BRUSH_RADIUS_DEFAULT: float = 6.0
const BRUSH_STRENGTH_DEFAULT: float = 0.6
const MOVE_MARKER_LIFE: float = 0.6
const BOSS_FLASH_DURATION: float = 0.4		## Boss 阶段切换红色闪光时长（§12.5）
const DEATH_DROP_LIFETIME_FALLBACK: float = 600.0	## 死亡掉落包存在时长兜底（秒，§2.12）
const BUFF_TOOLTIP_REFRESH: float = 0.5			## Buff 图标 tooltip 剩余时间刷新间隔（秒）

var terrain_world: TerrainWorld = null
var map_grid: MapGrid = null			## 地图网格系统（逐格肥力/湿度/建筑占用）
var ground_physics: GroundPhysics = null	## 地面/支撑物理（地形升降联动/堆叠下落）
var player: Player3D = null
var sun_light: DirectionalLight3D = null
var world_environment: WorldEnvironment = null
var time_system: TimeSystem = null
var day_night: DayNightLighting = null
var combat_system: CombatSystem = null
var spawn_system: SpawnSystem3D = null
var weather_fx: WeatherFX3D = null

var edit_mode: bool = false
var brush_tool: String = "raise"		# raise / lower / smooth / paint
var brush_paint: String = "grass"		# 涂刷模式的地表类型
var brush_radius: float = BRUSH_RADIUS_DEFAULT
var brush_strength: float = BRUSH_STRENGTH_DEFAULT
var brush_height: float = 6.0			## 抬升/下陷按钮的单次高度（米，制造悬崖）
var _road_cells: Dictionary = {}		## 道路格（世界生成时铺设，散布物避开）
var _gen_rng: RandomNumberGenerator = RandomNumberGenerator.new()	## 世界生成专用确定性随机（同种子同世界）

var _hint_label: Label = null
var _edit_panel: PanelContainer = null
var _tool_buttons: Dictionary = {}		# tool/paint 名 → Button
var _move_marker: MeshInstance3D = null
var _marker_timer: float = 0.0
var _pending_pickup: ItemPickup = null
var _hp_bar: ProgressBar = null
var _hp_text: Label = null
var _toast_label: Label = null
var _toast_timer: float = 0.0
var _clock_label: Label = null
var _hud_canvas: CanvasLayer = null
var _weather_label: Label = null
var _event_banner: Label = null		## 事件横幅（兽潮波次提示，§12.2）
var _attr_panel_label: Label = null
var _talent_box: VBoxContainer = null		## 头像上方天赋列表（逐条名称 + 小字说明，无背景）
var _talent_wrap: Control = null			## 天赋列表裁切容器（固定高度，超出裁切）
var portrait_view: PortraitView = null	## 左下圆形头像
var _portrait_buttons: Array = []		## 环绕头像的功能按钮
var _cam_height_label: Label = null
var _pitch_deg_label: Label = null
var _dist_slider: HSlider = null
var _dist_label: Label = null
var _pitch_slider: HSlider = null
var _camera_cfg: Dictionary = {}
var _status_bars: Dictionary = {}
var _buff_row: HBoxContainer = null			## 左上 Buff/Debuff 图标行（策划 §8.1）
var _buff_icons: Dictionary = {}			## buff id → 图标控件
var _buff_signature: String = ""			## 当前图标签名（id 列表），变化时才重建
var _buff_tooltip_timer: float = 0.0		## tooltip 剩余时间刷新节流
var _tint_rect: ColorRect = null
var _status_tint_rect: ColorRect = null		## 状态阶段屏幕着色（感染泛绿/泛红等 status.screen_tint）
var _boss_flash_timer: float = 0.0		## Boss 阶段红色闪光剩余时间（覆盖温度染色）
var large_map: LargeMapUI3D = null
## 相机配置（user://config/game_config.json，调试面板保存后固化）
const CONFIG_PATH: String = "user://config/game_config.json"

## 技能 HUD（Phase 5 后期）
var _hotbar_cells: Array = []
var _crosshair: CrosshairView = null
var _energy_bar: ProgressBar = null

## 建造/种植（Phase 5）
var build_mode: bool = false
var _build_panel: PanelContainer = null
var _build_buttons_box: GridContainer = null
var _build_grid_scroll: ScrollContainer = null
var _build_tab_row: HBoxContainer = null
var _build_tab_buttons: Dictionary = {}
var _build_tab: String = "all"
var _build_sell_btn: Button = null
var _build_sell_mode: bool = false
var _build_selection: String = ""		## "" / 建筑数据 id / "farm_plot" / 种子物品 id

## 建造放置虚影（C&C3 / 魔兽争霸 3 式：选中建筑 → 虚影跟随 → 按住左键旋转 → 松开确认 → 右键取消）
var _placement_active: bool = false
var _placement_ghost: BuildingPlacementPreview = null
var _placement_dragging: bool = false			## 已按下左键（位置锁定，拖动调整朝向）
var _placement_yaw: float = 0.0					## 当前朝向（弧度）
var _placement_base: Vector3 = Vector3.ZERO		## 跟随鼠标时的地面落点（已吸附网格）
var _placement_locked: Vector3 = Vector3.ZERO	## 按下左键时锁定的放置点
var _placement_valid: bool = false				## 当前位置是否可建造
var _placement_entry: String = ""
var _placement_data: Dictionary = {}
## 手持放置物/种子：选中后出现虚影，左键放置/种植（与建造放置互不影响）
var _held_place_active: bool = false
var _held_place_kind: String = ""			# "item" / "seed"
var _held_place_item: Dictionary = {}
var _held_place_plant: Dictionary = {}
var _held_place_ghost: BuildingPlacementPreview = null
var _held_place_valid: bool = false
var _held_place_pos: Vector3 = Vector3.ZERO
var _held_place_basis: Basis = Basis.IDENTITY
var _held_place_wall_mounted: bool = false
var _held_place_target_plot: WorldProp = null
var map_crop_sim: MapCropSimulation = null	## 全图作物分块多线程数据模拟（仅玩家附近区块渲染节点）
var cell_temperature: CellTemperatureSystem = null	## 单元格温度系统（每 1m 格独立温度，角色/单位/作物按所在格结算）
var ability_system: AbilitySystem = null	## 异能觉醒与升级系统（ashsoil.ability 的 worldgen.ability_system 配置启用）
var _plant_by_seed: Dictionary = {}		# seed_item id → plant data
## 批量建造（建筑数据 batch_build=true，如木篱笆）：按住左键拖出一排虚影，松手批量落成
var _placement_batch: bool = false
var _batch_anchor: Vector2i = Vector2i.ZERO
var _batch_end: Vector2i = Vector2i.ZERO
var _batch_root: Node3D = null
var _batch_previews: Array = []
var _batch_cells: Array = []
var _batch_states: Array = []
var _batch_yaws: Array = []
const MAX_BATCH_CELLS: int = 64

## 背包 / 制作 UI（Phase 5 后期迁移）
var inventory_ui: InventoryUI3D = null
var crafting_ui: CraftingUI3D = null
var talent_ui: TalentUI3D = null
var character_ui: CharacterUI3D = null
var equipment_ui: EquipmentUI3D = null
var pause_menu: PauseMenu3D = null

## 导航（Phase 5 后期）
var nav_region: NavigationRegion3D = null
var _nav_rebake_timer: float = 0.0
var _world_live_save_debounce: float = 0.0		## 世界态自动保存去抖（地形改动后触发）
var _autosave_timer: float = 60.0				## 定期自动保存（世界态 + 当前角色态）
var _char_session_seconds: float = 0.0			## 本次进入游戏的人物游玩时长（保存时累加进角色文件）
var _preview_capture_pending: bool = false		## 世界预览截图进行中（防止重入）
var _preview_task_id: int = -1				## 预览图后台编码/写盘任务
var _world_save_task_id: int = -1				## 世界态后台保存任务
var _world_save_pending_id: String = ""		## 后台保存中的世界 id
var _world_save_dirty: bool = false			## 保存期间又有新改动（完成后再存一次）
var _async_world_save_count: int = 0			## 后台世界态保存派发次数（测试/诊断）
var _autosave_toast_pending: bool = false		## 自动保存后台任务完成后提示
var _explore_timer: float = 0.5					## 战争迷雾探索揭示节流（秒）
var _hud_refresh_timer: float = 0.0				## HUD 属性/Buff 文本节流刷新（0.2s）
var _region_content_enabled: bool = false		## 新流程世界：按区域流式生成城市/乡村/森林内容
var _region_content_cfg: Dictionary = {}
var _region_content_timer: float = 0.0			## 区域内容生成节流（秒）
var _hotbar_cd_timer: float = 0.0				## 快捷栏冷却阴影刷新节流（秒）
var _dda_inventory_warn_cd: float = 0.0			## DDA 背包接近满提示冷却（§12.3）
var _env_modifier_timer: float = 0.0			## 火源/遮蔽体感修正重算间隔（0.5s）
var _herb_respawn_queue: Array = []				## 可再生采集物重生队列 [{prop, day}]
var _cooking_recipe: Dictionary = {}				## 篝火烹饪中的配方（空=空闲）
var _cooking_campfire: CampfireProp = null		## 烹饪所依赖的篝火
var _cooking_timer: float = 0.0					## 烹饪剩余秒数
var _world_flags: Dictionary = {}				## 世界级标记（Boss 首杀等，随世界态持久化）
var arrival_point_type: String = ""				## 降临点类型（worldgen.arrival.types.id：city/village/forest/hills/desert/island；角色进入世界时随机记录到角色×世界状态）
var arrival_point_position: Vector3 = Vector3.ZERO	## 降临点世界坐标（本次进入随机；随角色×世界状态持久化）
var _entry_is_new: bool = false					## 本次进入是否为新角色首次进入（随机降临点 + 补给箱）
static var _arrival_roster_cache: Dictionary = {}	## 降临点候选池缓存（同世界种子/边界/配置共享；每次进入从池中随机抽类型与点位）

## i18n：静态文字控件引用（语言切换时刷新）
var _energy_title_label: Label = null
var _status_labels: Dictionary = {}			## status key → Label
var _body_temp_fill: StyleBoxFlat = null		## 体温条填充色（按低温/正常/发热变色）
var _fishing_panel: PanelContainer = null		## 钓鱼进度条面板
var _fishing_bar: ProgressBar = null
var _fishing_label: Label = null
var _cursor_layer: CanvasLayer = null			## 自绘鼠标图标层（隐藏系统光标）
var _cursor_icon: CursorIcon = null
var _os_cursor_hidden: bool = false
var _cursor_probe_timer: float = 0.0
var _outline_orange: ShaderMaterial = null		## 资源高亮轮廓（橙）
var _outline_red: ShaderMaterial = null			## 敌对单位高亮轮廓（红）
var _outline_yellow: ShaderMaterial = null		## 互动目标高亮轮廓（黄色，同光标悬浮形状）
var _outline_target: Node3D = null
var _outline_color_kind: String = ""
var _outline_meshes: Array = []
## 场景互动（F）：靠近可互动对象显示黄色光边 + 上方 F 提示
var _interact_prompt: Label3D = null
var _interaction_target: Node3D = null
var _interaction_prompt_key: String = ""
var _interaction_height: float = 1.5
var _interaction_timer: float = 0.0
var _interaction_cfg: Dictionary = {}
## 储物箱面板（由 InventoryUI3D 统一显示在背包上方并共用拖拽系统）
var _storage_open_prop: BuildingProp = null
var _hud_buttons: Dictionary = {}			## 按钮名 → Button
var _build_panel_title: Label = null
var _edit_panel_title: Label = null
var _creative_check: CheckButton = null		## 调试面板：创意模式开关
var _cam_title_label: Label = null
var _cam_save_btn: Button = null
var _brush_radius_label: Label = null
var _brush_height_label: Label = null		## 演化高度标签（抬升/下陷单次幅度）
var _terrain_section_label: Label = null	## 调试面板：地形笔刷区标题
var _ops_section_label: Label = null		## 调试面板：一次性操作区标题
var _brush_strength_label: Label = null
var _fx_root: Node3D = null				## 战斗表现容器（伤害飘字等）

const HINT_NORMAL: String = "ui.hud.hint.normal"
const HINT_BUILD: String = "ui.hud.hint.build"
const HINT_EDIT: String = "ui.hud.hint.edit"


func _ready() -> void:
	_build_time_system()
	_build_environment()
	_build_hud()
	_build_cursor()
	_build_interaction_prompt()
	_build_fx_root()
	_load_camera_config()
	# 事件公告（内容体系 §12.2）
	EventBus.subscribe("event_started", _on_event_started)
	EventBus.subscribe("event_ended", _on_event_ended)
	EventBus.subscribe("event_wave", _on_event_wave)
	EventBus.subscribe("boss_stage_changed", _on_boss_stage_changed)
	EventBus.subscribe("boss_defeated", _on_boss_defeated)
	EventBus.subscribe("damage_number", _on_damage_number)
	EventBus.subscribe("crop_temp_death", _on_crop_temp_death)
	EventBus.subscribe("day_changed", _on_day_changed_chests)
	EventBus.subscribe("request_item_drop", _on_request_item_drop)
	# 语言切换：刷新 HUD / 面板静态文案（世界内容名不受影响）
	I18nManager.language_changed.connect(_on_language_changed)
	# ModManager 数据为延迟加载（call_deferred）：等待 mods_loaded 后再建世界与玩家
	if DataRegistry.is_ready():
		_build_world_and_player()
	else:
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _notification(what: int) -> void:
	## 无障碍：窗口失焦自动暂停（§10.3）
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			and AccessibilityManager.is_auto_pause() \
			and GameManager.current_state == GameManager.GameState.PLAYING \
			and pause_menu != null and not pause_menu.is_open():
		pause_menu.open()


func _exit_tree() -> void:
	_flush_async_saves()
	EventBus.unsubscribe("event_started", _on_event_started)
	EventBus.unsubscribe("event_ended", _on_event_ended)
	EventBus.unsubscribe("event_wave", _on_event_wave)
	EventBus.unsubscribe("boss_stage_changed", _on_boss_stage_changed)
	EventBus.unsubscribe("boss_defeated", _on_boss_defeated)
	EventBus.unsubscribe("damage_number", _on_damage_number)
	EventBus.unsubscribe("request_item_drop", _on_request_item_drop)
	I18nManager.language_changed.disconnect(_on_language_changed)
	if not DataRegistry.is_ready():
		EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	# 自绘鼠标/目标轮廓清理
	if _os_cursor_hidden:
		_os_cursor_hidden = false
		if DisplayServer.get_name() != "headless":
			Input.set_custom_mouse_cursor(null)
	_clear_target_highlight()


func _on_event_started(data) -> void:
	if data is Dictionary:
		_show_toast(I18nManager.data_text(data as Dictionary, "announce", "game.event.started"))
		_event_banner.text = I18nManager.data_display_name(data as Dictionary, "game.event.name")
		_event_banner.visible = true


func _on_event_wave(data) -> void:
	if data is Dictionary:
		var wave: int = int((data as Dictionary).get("wave", 0))
		var waves: int = int((data as Dictionary).get("waves", 1))
		if wave < waves:
			_show_toast(I18nManager.t("game.event.wave_incoming", {"wave": wave, "waves": waves}))
			_event_banner.text = I18nManager.t("game.event.banner_wave", {
				"name": str((data as Dictionary).get("event_id", "")),
				"wave": wave,
				"waves": waves,
			})


func _on_event_ended(data) -> void:
	if data is Dictionary:
		_show_toast(I18nManager.t("game.event.ended", {"name": I18nManager.data_display_name(data as Dictionary, "game.event.name")}))
		_event_banner.visible = false


func _on_boss_stage_changed(data) -> void:
	if not (data is Dictionary):
		return
	var npc_id: String = str((data as Dictionary).get("npc_id", "Boss"))
	var phase: int = int((data as Dictionary).get("phase", 2))
	_show_toast(I18nManager.t("game.boss.stage", {"name": npc_id, "phase": phase}))
	# §12.5 阶段切换反馈：镜头震动 + 红色闪光 + 音效
	if player != null:
		player.add_camera_shake(0.6)
	_boss_flash_timer = BOSS_FLASH_DURATION
	AudioManager.play_sfx("boss_phase")


func _on_boss_defeated(data) -> void:
	## Boss 击杀标记（首杀保底只触发一次；随世界态持久化）
	if not (data is Dictionary):
		return
	var npc_id: String = str((data as Dictionary).get("npc_id", ""))
	if npc_id.is_empty():
		return
	_world_flags["boss_defeated:" + npc_id] = true
	_show_toast(I18nManager.t("game.boss.defeated", {"name": str((data as Dictionary).get("npc_name", npc_id))}))
	_save_world_live()


func _on_crop_temp_death(data) -> void:
	## 作物自然死亡（冻死/热死/旱死）：近处提示 + 世界态保存；全图远距死亡只更新数据不刷屏
	if not (data is Dictionary):
		return
	_world_live_save_debounce = 3.0
	var cause: String = str((data as Dictionary).get("cause", "cold"))
	var plant_name: String = str((data as Dictionary).get("name", "game.crop"))
	var notify_dist: float = 48.0
	var sim_cfg_v = DataRegistry.get_data("worldgen", "worldgen.map_simulation")
	if sim_cfg_v is Dictionary:
		notify_dist = float((sim_cfg_v as Dictionary).get("death_notify_distance", 48.0))
	var pos_v = (data as Dictionary).get("position", null)
	if pos_v is Vector3 and player != null and is_instance_valid(player):
		var death_pos: Vector3 = pos_v as Vector3
		if death_pos.distance_squared_to(player.global_position) > notify_dist * notify_dist:
			return
	var key: String = "game.farm.heat_death"
	if cause == "cold":
		key = "game.farm.frozen_death"
	elif cause == "drought":
		key = "game.farm.drought_death"
	_show_toast(I18nManager.t(key, {"name": plant_name}))


func _on_damage_number(data) -> void:
	## 受击反馈：世界坐标伤害飘字 + 命中音效 + 玩家出手时的轻震屏
	## 事件由 NPC3D/Player3D/WorldProp/BuildingProp/CampfireProp 的 take_damage 或 hit_by_tool 发出
	if not (data is Dictionary):
		return
	var payload: Dictionary = data
	var amount: float = float(payload.get("amount", 0.0))
	if amount <= 0.0:
		return
	var pos: Vector3 = payload.get("position", Vector3.ZERO)
	var kind: String = str(payload.get("kind", "flesh"))
	var from_player: bool = bool(payload.get("from_player", false))
	_spawn_damage_number(amount, pos, kind)
	# 音效：玩家造成或发生在玩家附近时播放，避免远处混战噪音
	var play_audio: bool = from_player
	if not play_audio and player != null and is_instance_valid(player):
		play_audio = pos.distance_squared_to(player.global_position) < 18.0 * 18.0
	if play_audio:
		AudioManager.play_sfx(_damage_sfx(kind))
	if from_player and kind != "player" and player != null and is_instance_valid(player):
		player.add_camera_shake(0.06)


func _spawn_damage_number(amount: float, world_pos: Vector3, kind: String) -> void:
	## 生成上浮渐隐的 Label3D 伤害数字（无深度遮挡，始终可读）
	if _fx_root == null or not is_instance_valid(_fx_root):
		_build_fx_root()
	var label: Label3D = Label3D.new()
	label.text = str(maxi(1, int(round(amount))))
	label.font_size = 72
	label.pixel_size = 0.007
	label.outline_size = 18
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = _damage_color(kind)
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.position = world_pos + Vector3(
		randf_range(-0.3, 0.3), randf_range(0.0, 0.25), randf_range(-0.3, 0.3))
	_fx_root.add_child(label)
	var start_y: float = label.position.y
	label.scale = Vector3.ONE * 0.65
	var tween: Tween = create_tween()
	tween.tween_property(label, "scale", Vector3.ONE, 0.10).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "position:y", start_y + 1.1, 0.7).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "modulate:a", 0.0, 0.25).set_delay(0.45)
	tween.parallel().tween_property(label, "outline_modulate:a", 0.0, 0.25).set_delay(0.45)
	tween.tween_callback(label.queue_free)


func _damage_color(kind: String) -> Color:
	## 伤害类型配色：敌人橙红 / 玩家受伤红 / 木褐 / 石蓝白 / 植物绿
	match kind:
		"player":
			return Color(1.0, 0.28, 0.22)
		"flesh":
			return Color(1.0, 0.62, 0.28)
		"wood":
			return Color(0.95, 0.78, 0.42)
		"stone":
			return Color(0.72, 0.85, 1.0)
		"plant":
			return Color(0.58, 1.0, 0.58)
		"building":
			return Color(0.85, 0.85, 0.85)
	return Color.WHITE


func _damage_sfx(kind: String) -> String:
	## 命中音效映射（玩家受伤复用血肉音；拆除建筑复用石质音）
	match kind:
		"player":
			return "hit_flesh"
		"building":
			return "hit_stone"
	return "hit_" + kind


func _build_fx_root() -> void:
	## 战斗表现容器（与地形/角色同属 3D 世界）
	_fx_root = Node3D.new()
	_fx_root.name = "CombatFX"
	add_child(_fx_root)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_build_world_and_player()


func _on_language_changed(_lang: String) -> void:
	## 语言切换：刷新本场景静态 HUD/面板文案（世界内容名不翻译）
	_refresh_i18n_texts()


func _refresh_i18n_texts() -> void:
	if _energy_title_label != null:
		var energy_cfg: Dictionary = _get_status_cfg_by_bind("energy")
		_energy_title_label.text = I18nManager.data_display_name(energy_cfg, "ui.hud.energy") if not energy_cfg.is_empty() else I18nManager.t("ui.hud.energy")
	for status_key in _status_labels:
		var status_label: Label = _status_labels[status_key]
		if is_instance_valid(status_label):
			status_label.text = I18nManager.data_display_name(DataRegistry.get_data("status_attrs", String(status_key)), "ui.hud." + String(status_key))
	var hud_button_keys: Dictionary = {
		"bag": "ui.hud.inventory_short",
		"build": "ui.hud.build_short",
		"craft": "ui.hud.craft_short",
		"research": "ui.hud.research",
		"equipment": "ui.hud.equipment_short",
	}
	for button_name in hud_button_keys:
		var btn: Button = _hud_buttons.get(button_name, null)
		if is_instance_valid(btn):
			btn.text = I18nManager.t(String(hud_button_keys[button_name]))
	var research_btn: Button = _hud_buttons.get("research", null)
	if is_instance_valid(research_btn):
		research_btn.tooltip_text = I18nManager.t("ui.hud.research_tooltip")
	if _talent_box != null:
		_talent_box.tooltip_text = I18nManager.t("ui.hud.talent_text_tooltip")
	if _build_panel_title != null:
		_build_panel_title.text = I18nManager.t("ui.building.panel_title")
	if _build_panel != null and _build_panel.visible:
		_refresh_build_panel()
	if _edit_panel_title != null:
		_edit_panel_title.text = I18nManager.t("ui.debug.title")
	if _creative_check != null:
		_creative_check.text = I18nManager.t("ui.debug.creative")
	if _cam_title_label != null:
		_cam_title_label.text = I18nManager.t("ui.debug.camera")
	if _cam_save_btn != null:
		_cam_save_btn.text = I18nManager.t("ui.debug.save_camera")
	var tool_keys: Array = [
		["raise", "ui.debug.tool.raise"], ["lower", "ui.debug.tool.lower"],
		["smooth", "ui.debug.tool.smooth"], ["paint", "ui.debug.tool.paint"],
		["grass", "ui.debug.paint.grass"], ["dirt", "ui.debug.paint.dirt"],
		["sand", "ui.debug.paint.sand"], ["stone", "ui.debug.paint.stone"],
	]
	for entry in tool_keys:
		var tool_btn: Button = _tool_buttons.get(String(entry[0]), null)
		if is_instance_valid(tool_btn):
			tool_btn.text = I18nManager.t(String(entry[1]))
	if _brush_radius_label != null:
		_brush_radius_label.text = I18nManager.t("ui.debug.radius", {"radius": int(brush_radius)})
	if _brush_strength_label != null:
		_brush_strength_label.text = I18nManager.t("ui.debug.strength", {"strength": "%.1f" % brush_strength})
	if _brush_height_label != null:
		_brush_height_label.text = I18nManager.t("ui.debug.height", {"height": int(brush_height)})
	if _terrain_section_label != null:
		_terrain_section_label.text = I18nManager.t("ui.debug.terrain_tools")
	if _ops_section_label != null:
		_ops_section_label.text = I18nManager.t("ui.debug.ops")
	var op_keys: Array = [
		["raise_step", "ui.debug.op.raise"], ["lower_step", "ui.debug.op.lower"], ["ramp", "ui.debug.op.ramp"],
	]
	for entry in op_keys:
		var op_btn: Button = _tool_buttons.get(String(entry[0]), null)
		if is_instance_valid(op_btn):
			op_btn.text = I18nManager.t(String(entry[1]))
	if player != null:
		_sync_cam_labels()
	_refresh_hint_text()
	_refresh_attr_panel()
	_refresh_talent_text()


func _refresh_hint_text() -> void:
	if _hint_label == null:
		return
	if edit_mode:
		_hint_label.text = I18nManager.t(HINT_EDIT)
	elif _placement_active:
		var place_key: String = "ui.hud.hint.build_rotate" if _placement_dragging else "ui.hud.hint.build_place"
		if _placement_batch:
			place_key = "ui.hud.hint.build_batch"
		_hint_label.text = I18nManager.t(place_key)
	elif _held_place_active:
		_hint_label.text = I18nManager.t("ui.hud.hint.plant_seed" if _held_place_kind == "seed" else "ui.hud.hint.place_item")
	elif build_mode:
		if _build_sell_mode:
			_hint_label.text = I18nManager.t("ui.hud.hint.build_sell")
			return
		var key: String = HINT_BUILD if _build_selection != "" else "ui.hud.hint.build_select"
		_hint_label.text = I18nManager.t(key)
	else:
		_hint_label.text = I18nManager.t(HINT_NORMAL)


func _build_time_system() -> void:
	## TimeSystem 作为 Main 子节点（架构规则），配置来自创建世界表单（昼夜时长/日出日落/过渡）
	time_system = TimeSystem.new()
	time_system.name = "TimeSystem"
	add_child(time_system)
	var world_meta: Dictionary = GameManager.current_world_meta if GameManager.current_world_meta is Dictionary else {}
	var time_config: Dictionary = {
		"seed": int(world_meta.get("seed", WORLD_SEED)),
	}
	if world_meta.has("cycle_duration_seconds"):
		time_config["cycle_duration_seconds"] = float(world_meta["cycle_duration_seconds"])
	if world_meta.has("sunrise_time"):
		time_config["sunrise_time"] = str(world_meta["sunrise_time"])
	if world_meta.has("sunset_time"):
		time_config["sunset_time"] = str(world_meta["sunset_time"])
	if world_meta.has("transition_duration"):
		time_config["transition_duration"] = float(world_meta["transition_duration"])
	if world_meta.has("temperature_mode"):
		time_config["temperature_mode"] = str(world_meta["temperature_mode"])
	time_system.init_from_world_config(time_config)


func _build_environment() -> void:
	world_environment = WorldEnvironment.new()
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	# 距离雾：压缩视距并掩盖 Chunk 加载边界（策划 §8.8.4）
	env.fog_enabled = true
	env.fog_sky_affect = 0.0		# 雾只作用于地形/实体，天空由 worldgen.sky 着色器绘制
	env.fog_light_color = Color(0.62, 0.65, 0.68)
	env.fog_density = 0.004
	# Stylized Realism 统一色调映射（两视角共用同一 Environment：Filmic/曝光/AO/辉光/雾）
	SmartMaterial.apply_environment(env)
	world_environment.environment = env
	add_child(world_environment)

	sun_light = DirectionalLight3D.new()
	sun_light.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	sun_light.light_energy = 1.2
	sun_light.light_color = Color(1.0, 0.96, 0.9)
	sun_light.shadow_enabled = true
	add_child(sun_light)

	# 昼夜光照与程序化天空（策划 ⚡.5）：蓝天/日月/云层/星空，夜间按天气保留星光与月光
	day_night = DayNightLighting.new()
	day_night.name = "DayNightLighting"
	day_night.sun_light = sun_light
	day_night.environment = env
	day_night.time_system = time_system
	add_child(day_night)


func _build_world_and_player() -> void:
	terrain_world = TerrainWorld.new()
	terrain_world.name = "TerrainWorld"
	# 世界配置（主菜单创建世界流程传入：seed/昼夜时长/死亡规则/世界名，与 2D 流程一致）
	var world_meta: Dictionary = GameManager.current_world_meta if GameManager.current_world_meta is Dictionary else {}
	_region_content_enabled = bool(world_meta.get("region_content", false))
	var world_seed: int = int(world_meta.get("seed", WORLD_SEED))
	if world_seed <= 0:
		world_seed = WORLD_SEED
	terrain_world.set_world_seed(world_seed)
	_gen_rng.seed = world_seed + 909		# 世界生成确定性随机（道路/散布同种子一致）
	# 世界边界（创建世界大小：1 tile = 1 m；兼容 Vector2 / [x, y]）
	var size_val: Variant = world_meta.get("world_size", null)
	if size_val is Vector2:
		terrain_world.world_bounds = Vector2i(int((size_val as Vector2).x), int((size_val as Vector2).y))
	elif size_val is Array and (size_val as Array).size() == 2:
		terrain_world.world_bounds = Vector2i(int((size_val as Array)[0]), int((size_val as Array)[1]))
	terrain_world.set_terrain_types(world_meta.get("terrain_types", []))
	add_child(terrain_world)
	_build_water()
	# 地图网格系统：逐格肥力/湿度/保水度/污染度/建筑占用（种植、地形演化、建筑放置共用）
	map_grid = MapGrid.new()
	map_grid.name = "MapGrid"
	map_grid.setup(terrain_world, world_seed)
	add_child(map_grid)
	terrain_world.map_grid = map_grid		# 状态着色（湿度/污染顶点色）与演化引擎读取格子属性
	cell_temperature = CellTemperatureSystem.new()
	cell_temperature.name = "CellTemperature"
	cell_temperature.terrain_world = terrain_world
	cell_temperature.map_grid = map_grid
	cell_temperature.time_system = time_system
	add_child(cell_temperature)
	map_grid.cell_temperature = cell_temperature
	terrain_world.cell_temperature = cell_temperature

	player = Player3D.new()
	player.name = "Player3D"
	add_child(player)
	player.setup(terrain_world)
	cell_temperature.player = player
	player.environment_temperature = cell_temperature.get_temperature_at_world(player.global_position)
	ground_physics = GroundPhysics.new()
	ground_physics.name = "GroundPhysics"
	ground_physics.terrain_world = terrain_world
	add_child(ground_physics)
	player.fishing_state_changed.connect(_on_fishing_state_changed)
	player.fishing_progress_changed.connect(_on_fishing_progress_changed)
	# 种子 → 植物数据索引（手持种子虚影 + 直接种植）
	_plant_by_seed.clear()
	for plant in DataRegistry.get_all("plants"):
		if plant is Dictionary and str((plant as Dictionary).get("seed_item", "")) != "":
			_plant_by_seed[str((plant as Dictionary).get("seed_item", ""))] = plant
	# 降临点（worldgen.arrival）：**角色进入世界时**随机生成（不是世界创建时确定；换角色进入同一世界会重新随机）
	# 记录在 角色×世界 状态（arrival），供人物/地图界面展示；世界态不保存单一降临点
	var entry_char_id: String = ""
	if GameManager.current_character is Dictionary:
		entry_char_id = str((GameManager.current_character as Dictionary).get("char_id", ""))
	var entry_state: Dictionary = {}
	if entry_char_id != "":
		entry_state = SaveSystem.load_world_character(_world_id(), entry_char_id)
	_entry_is_new = false
	var saved_arrival_v = entry_state.get("arrival", null)
	if saved_arrival_v is Dictionary and str((saved_arrival_v as Dictionary).get("type", "")) != "":
		# 该角色已来过此世界：沿用其记录（位置由角色世界态恢复）
		arrival_point_type = str((saved_arrival_v as Dictionary).get("type", "forest"))
		var sap: Array = (saved_arrival_v as Dictionary).get("position", [])
		arrival_point_position = Vector3(float(sap[0]), float(sap[1]), float(sap[2])) \
			if sap is Array and sap.size() == 3 else Vector3(16.5, 0, 16.5)
	else:
		# 首次进入：随机抽取降临点类型与点位（换角色重新随机；旧存档不兼容，直接按新流程重来）
		var arrival: Dictionary = _select_arrival_point(Vector3(16.5, 0, 16.5))
		arrival_point_type = str(arrival.get("type", "forest"))
		arrival_point_position = arrival.get("position", Vector3(16.5, 0, 16.5))
		_entry_is_new = true
	var spawn: Vector3 = arrival_point_position
	# 仅同步生成降临点所在区块保证落地碰撞；周围区块由流式时间预算逐帧补全（避免进入地图一次性建 9 块卡顿）
	var arrival_chunk: Vector2i = Vector2i(
		int(floor(spawn.x / float(TerrainWorld.CHUNK_SIZE))),
		int(floor(spawn.z / float(TerrainWorld.CHUNK_SIZE))))
	terrain_world.create_chunk(arrival_chunk)
	# +0.8：网格碰撞每格两三角形（对角线），格心碰撞面可比双线性 get_height 高 ~0.3m，
	# +0.2 会把玩家嵌进碰撞面 → 被挤到面下坠入虚空
	spawn.y = terrain_world.get_height(spawn.x, spawn.z) + 0.8
	player.global_position = spawn
	player.velocity = Vector3.ZERO
	_build_move_marker()
	_place_demo_campfires(spawn)
	# 天气粒子（P3）：雨/雪/雷暴/雾，随玩家移动的局部粒子区
	weather_fx = WeatherFX3D.new()
	weather_fx.name = "WeatherFX"
	weather_fx.player = player
	weather_fx.time_system = time_system
	weather_fx.world_environment = world_environment
	add_child(weather_fx)
	if GameManager.is_creative():
		_show_toast(I18nManager.t("game.creative.hint"))
	# 进入游玩状态（game_time 才会推进，昼夜循环生效）
	GameManager.change_state(GameManager.GameState.PLAYING)
	# 战斗与生成系统（Phase 3）
	combat_system = CombatSystem.new()
	combat_system.name = "CombatSystem"
	add_child(combat_system)
	player.set_combat_system(combat_system)
	spawn_system = SpawnSystem3D.new()
	spawn_system.name = "SpawnSystem"
	spawn_system.terrain_world = terrain_world
	spawn_system.player = player
	spawn_system.time_system = time_system
	spawn_system.combat_system = combat_system
	spawn_system.npc_root = self
	add_child(spawn_system)
	spawn_system.nav_region = nav_region
	spawn_system.blood_moon_toast.connect(func() -> void:
		_show_toast(I18nManager.t("game.event.blood_moon"))
		AudioManager.play_sfx("blood_moon"))
	player.died.connect(_on_player_died)
	player.hp_changed.connect(_on_player_hp_changed)
	player.inventory_changed.connect(func() -> void: _refresh_skill_hud())
	player.inventory_changed.connect(_refresh_held_place_ghost)
	_on_player_hp_changed(player.hp, player.max_hp)
	# 异能觉醒与升级系统（数据驱动；未装 ashsoil.ability 或配置禁用时不启用）
	_setup_ability_system()
	# 背包 / 制作 UI
	inventory_ui = InventoryUI3D.new()
	inventory_ui.name = "InventoryUI"
	inventory_ui.setup(player)
	add_child(inventory_ui)
	crafting_ui = CraftingUI3D.new()
	crafting_ui.name = "CraftUI"
	crafting_ui.setup(player, Callable(self, "_get_nearby_station_types"))
	add_child(crafting_ui)
	# 面板关闭时恢复操作
	inventory_ui.closed.connect(_on_panel_closed)
	inventory_ui.closed.connect(_on_inventory_closed)
	inventory_ui.storage_changed.connect(_on_storage_changed)
	inventory_ui.notify.connect(_show_toast)
	inventory_ui.item_drop_requested.connect(_on_inventory_item_drop_requested)
	crafting_ui.closed.connect(_on_panel_closed)
	talent_ui = TalentUI3D.new()
	talent_ui.name = "TalentUI"
	talent_ui.setup(player)
	add_child(talent_ui)
	character_ui = CharacterUI3D.new()
	character_ui.name = "CharacterUI"
	var char_name: String = I18nManager.t("game.character.default_name")
	if GameManager.current_character is Dictionary and not GameManager.current_character.is_empty():
		char_name = str(GameManager.current_character.get("name", I18nManager.t("game.character.default_name")))
		# 创建属性（B2 随机 + 背包属性）应用
		var char_attrs = GameManager.current_character.get("attributes", {})
		if char_attrs is Dictionary:
			for attr_key in (char_attrs as Dictionary).keys():
				var attr_name: String = str(attr_key)
				if player.attributes.has(attr_name):
					player.attributes[attr_name] = int((char_attrs as Dictionary)[attr_key])
			player.refresh_inventory_capacity()
		var char_basic_v = GameManager.current_character.get("basic_talents", null)
		if char_basic_v is Dictionary:
			player.set_basic_talents((char_basic_v as Dictionary).duplicate(true))
		else:
			player.set_basic_talents(BasicTalents.roll_all())
	else:
		player.set_basic_talents(BasicTalents.roll_all())
	character_ui.setup(player, char_name)
	add_child(character_ui)
	# 装备面板（与背包同时打开；槽位注册给背包拖放）
	equipment_ui = EquipmentUI3D.new()
	equipment_ui.name = "EquipmentUI"
	equipment_ui.setup(player)
	add_child(equipment_ui)
	equipment_ui.closed.connect(_on_panel_closed)
	inventory_ui.register_equipment_slots(equipment_ui.get_slot_controls())
	# 大地图（M 键）
	large_map = LargeMapUI3D.new()
	large_map.name = "LargeMap"
	large_map.terrain_world = terrain_world
	large_map.player = player
	add_child(large_map)
	large_map.closed.connect(_on_panel_closed)
	# 暂停菜单（Esc）：回调注入
	pause_menu = PauseMenu3D.new()
	pause_menu.name = "PauseMenu"
	pause_menu.return_to_menu = _return_to_main_menu
	add_child(pause_menu)
	pause_menu.closed.connect(_on_panel_closed)
	talent_ui.closed.connect(_on_panel_closed)
	character_ui.closed.connect(_on_panel_closed)
	player.talents_changed.connect(func() -> void:
		_refresh_attr_panel()
		_refresh_talent_text()
		character_ui.refresh())
	player.equipment_changed.connect(func() -> void:
		if equipment_ui != null:
			equipment_ui.refresh()
		if portrait_view != null:
			portrait_view.refresh_visuals())
	player.status_changed.connect(_refresh_status_bars)
	_refresh_status_bars()
	# NavMesh 导航（Phase 5 后期）
	nav_region = NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	var nav_mesh: NavigationMesh = NavigationMesh.new()
	nav_mesh.agent_radius = 0.4
	nav_mesh.agent_height = 1.8
	nav_mesh.agent_max_climb = 0.6
	nav_region.navigation_mesh = nav_mesh
	add_child(nav_region)
	_nav_rebake_timer = 2.0
	player.use_navigation(nav_region)
	terrain_world.terrain_edited.connect(func(_pos: Vector3, _mode: String) -> void:
		_nav_rebake_timer = 3.0)
	# 小地图数据源
	var minimap: MiniMap3D = get_node("HUD/MiniMap") as MiniMap3D
	if minimap != null:
		minimap.terrain_world = terrain_world
		minimap.player = player
	# Phase 5：初始物资 + 采集物散布（数据来自 core/data/loadouts 与 worldgen）
	# 创建界面选择了先天（skills 非空）时只发放所选先天：不追加默认物资/随机天赋/自动异能，避免背包与天赋错位
	var has_chosen_innate: bool = _char_has_chosen_innate()
	if not has_chosen_innate:
		_apply_starter_loadout()
	player.notify_toast.connect(_show_toast)
	player.tool_broken.connect(func(tool_name: String) -> void:
		_show_toast(I18nManager.t("game.tool.broken", {"name": tool_name})))
	if not has_chosen_innate:
		# 无先天选择的旧/测试角色回退：随机 2 个开局天赋 + 火球/治愈之光
		player.grant_starter_talents()
		var fireball: Dictionary = _get_skill_data("ability.fire.fireball")
		if not fireball.is_empty():
			player.inv.hotbar[0] = fireball.duplicate(true)
		var heal: Dictionary = _get_skill_data("ability.healing.healing_light")
		if not heal.is_empty():
			player.inv.hotbar[1] = heal.duplicate(true)
	# 初始快捷栏写入后刷新手持显示
	player.hotbar_changed.emit(player.inv.hotbar_index)
	player.terrain_ref_world(terrain_world)
	_sync_camera_ui()
	# 应用创建界面/角色存档的外观（§2.19 V4.0：创建流程打通 3D）
	if GameManager.current_character is Dictionary and not GameManager.current_character.is_empty():
		var char_appearance = GameManager.current_character.get("appearance", {})
		if char_appearance is Dictionary and not char_appearance.is_empty():
			player.import_2d_appearance(char_appearance)
		# 创建属性（B2 随机 + 背包属性）应用
		var char_attrs = GameManager.current_character.get("attributes", {})
		if char_attrs is Dictionary:
			for attr_key in (char_attrs as Dictionary).keys():
				var attr_name: String = str(attr_key)
				if player.attributes.has(attr_name):
					player.attributes[attr_name] = int((char_attrs as Dictionary)[attr_key])
			player.refresh_inventory_capacity()
		# 先天候选发放（创建时选定的 talent/skill/item/tool，§2.11 移植 2D Main 分发逻辑）
		var innate_list = GameManager.current_character.get("skills", [])
		if innate_list is Array:
			for innate in innate_list:
				if not (innate is Dictionary):
					continue
				var innate_cat: String = str((innate as Dictionary).get("category", ""))
				var innate_id: String = str((innate as Dictionary).get("id", ""))
				var innate_qty: int = int((innate as Dictionary).get("quantity", 1))
				match innate_cat:
					"talent":
						var talent_data = DataRegistry.get_talent(innate_id)
						if talent_data is Dictionary:
							player.learn_talent(talent_data)
					"skill":
						var skill_data: Dictionary = _get_skill_data(innate_id)
						if skill_data.is_empty():
							skill_data = DataRegistry.get_skill(innate_id)
						if not skill_data.is_empty():
							player.inv.store_item(skill_data.duplicate(true), maxi(innate_qty, 1))
					"item", "tool":
						player.add_item(innate_id, maxi(innate_qty, 1))
	# 世界名/难度显示（创建流程消费）
	var world_name: String = str(world_meta.get("world_name", ""))
	if world_name != "" and _clock_label != null:
		_clock_label.tooltip_text = I18nManager.t("game.hud.clock_tooltip", {
			"world": world_name,
			"difficulty": DifficultyManager.get_difficulty_name(),
		})
	_setup_hud_portrait()
	_build_skill_hud(_hud_canvas)
	# 全图作物分块数据模拟（按 32m 区块多线程实时更新状态；仅玩家附近区块实例化渲染节点）
	map_crop_sim = MapCropSimulation.new()
	map_crop_sim.name = "MapCropSimulation"
	map_crop_sim.terrain_world = terrain_world
	map_crop_sim.map_grid = map_grid
	map_crop_sim.player = player
	map_crop_sim.time_system = time_system
	map_crop_sim.cell_temperature = cell_temperature
	add_child(map_crop_sim)
	# 泰拉瑞亚式持久层：先载世界态（地形改动/游戏时间/探索/实体），无实体快照时首次散布采集物
	var has_live_entities: bool = _load_world_live()
	if not has_live_entities:
		_scatter_gather_props(spawn)
	elif _entry_is_new:
		_create_arrival_chests(spawn)		# 已有世界的新角色进入：只为其降临点生成补给箱（世界内容保留）
	_load_current_character_world_state()
	# 创建地图时在整张地图铺开地上单位（worldgen.population.initial_surface；仅新流程世界启用，逐帧实例化避免卡顿）
	if bool(world_meta.get("initial_surface_population", false)):
		spawn_system.begin_initial_surface_population()
	if _entry_is_new and entry_char_id != "":
		_persist_char_arrival(entry_char_id)	# 首次进入立即记录降临点（人物/地图界面展示用）
	if portrait_view != null:
		portrait_view.refresh_visuals()
	# 恢复人物背包/快捷栏后刷新快捷栏图标与手持（否则沿用开局技能占位，需切换选择才恢复）
	player.hotbar_changed.emit(player.inv.hotbar_index)
	_refresh_held_place_ghost()
	# 战争迷雾：揭示出生点/读档位置周围（首次进入至少出生区域可见）
	terrain_world.reveal_around(player.global_position, 64.0)
	# 地形改动 3s 去抖自动保存世界态（大地图地形纹理同步失效）
	terrain_world.terrain_edited.connect(func(_pos: Vector3, _mode: String) -> void:
		_world_live_save_debounce = 3.0
		if large_map != null:
			large_map.mark_terrain_dirty())
	terrain_world.terrain_region_edited.connect(func(center: Vector3, radius_m: float, _mode: String) -> void:
		if ground_physics != null:
			ground_physics.notify_region(center, radius_m))
	# 世界预览截图：进入世界后延迟 2 秒拍一张（之后随自动存档更新）
	get_tree().create_timer(2.0).timeout.connect(_capture_world_preview)
	# 区域内容（新流程世界）：玩家周围已加载区块按帧预算生成城市/乡村/森林内容
	if _region_content_enabled:
		_update_region_content(0.0)


func _rebake_navmesh() -> void:
	## 地形编辑/世界构建后异步烘焙导航网格（绕障寻路数据源）
	if nav_region == null:
		return
	nav_region.bake_navigation_mesh(true)


func _setup_ability_system() -> void:
	## 读取 worldgen.ability_system 配置并挂载异能系统（数据在 ashsoil.ability MOD；缺失则禁用）
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.ability_system")
	if not (cfg_v is Dictionary) or (cfg_v as Dictionary).is_empty() or not bool((cfg_v as Dictionary).get("enabled", true)):
		ability_system = null
		return
	ability_system = AbilitySystem.new()
	ability_system.name = "AbilitySystem"
	add_child(ability_system)
	ability_system.setup(player, cfg_v as Dictionary)
	if not ability_system.is_enabled():
		ability_system.queue_free()
		ability_system = null
		return
	ability_system.state_changed.connect(_on_ability_state_changed)


func _on_ability_state_changed() -> void:
	if character_ui != null and character_ui.is_open():
		character_ui.refresh()


func _try_use_ability_core(item: Dictionary) -> bool:
	## 使用晶核：未觉醒 → 尝试觉醒；已觉醒 → 经验满且同系晶核达标时升级
	if ability_system == null or not ability_system.is_core_item(item):
		return false
	ability_system.use_core(item)
	return true


func _char_has_chosen_innate() -> bool:
	## 当前角色是否在创建界面选择了先天（skills 数组非空）
	var char_v = GameManager.current_character
	if not (char_v is Dictionary):
		return false
	var skills_v = (char_v as Dictionary).get("skills", [])
	return skills_v is Array and not (skills_v as Array).is_empty()


func _get_skill_data(skill_id: String) -> Dictionary:
	## 技能数据查询：skills 类别优先，abilities 类别兜底（MOD 数据类别差异）
	for category in ["skills", "abilities"]:
		var result = DataRegistry.get_data(category, skill_id)
		if result is Dictionary and not result.is_empty():
			return result
	return {}


func _save_camera_config() -> void:
	## 相机配置写入 game_config.json（固化用户调试值）
	var cfg: Dictionary = {
		"cam_distance": player.cam_distance,
		"cam_pitch_deg": -rad_to_deg(player.cam_base_pitch),
	}
	DirAccess.make_dir_recursive_absolute(CONFIG_PATH.get_base_dir())
	var file: FileAccess = FileAccess.open(CONFIG_PATH, FileAccess.WRITE)
	if file == null:
		_show_toast(I18nManager.t("game.config.write_failed"))
		return
	file.store_string(JSON.stringify(cfg, "\t"))
	file.close()
	_show_toast(I18nManager.t("game.config.camera_saved"))


func _load_camera_config() -> void:
	## 读取相机配置（启动时调用，存入 _camera_cfg 待玩家创建后应用）
	if not FileAccess.file_exists(CONFIG_PATH):
		return
	var file: FileAccess = FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		_camera_cfg = parsed


func _sync_camera_ui() -> void:
	## 玩家创建后：应用配置到玩家并同步调试面板滑条/标签
	if player == null:
		return
	if not _camera_cfg.is_empty():
		player.cam_distance = clampf(float(_camera_cfg.get("cam_distance", player.cam_distance)), 4.0, 24.0)
		player.cam_base_pitch = -deg_to_rad(clampf(float(_camera_cfg.get("cam_pitch_deg", 45.0)), 25.0, 80.0))
		player.cam_pitch_limit = 0.2618
		player._cam_pitch = player.cam_base_pitch
	if _dist_slider != null:
		_dist_slider.value = player.cam_distance
	if _pitch_slider != null:
		_pitch_slider.value = -rad_to_deg(player.cam_base_pitch)
	_sync_cam_labels()


func _sync_cam_labels() -> void:
	if _dist_label != null:
		_dist_label.text = I18nManager.t("ui.debug.distance", {"distance": "%.1f" % player.cam_distance})
	if _pitch_deg_label != null:
		_pitch_deg_label.text = I18nManager.t("ui.debug.pitch", {"deg": int(-rad_to_deg(player.cam_base_pitch))})
	if _cam_height_label != null:
		_cam_height_label.text = I18nManager.t("ui.debug.camera_height", {
			"height": "%.1f" % (player.cam_distance * absf(sin(player.cam_base_pitch)) + 1.5),
		})


func _get_nearby_station_types() -> Array:
	## 配方可见性：创造模式直接返回全部 recipe_type（无需附近制作站）；普通模式仅附近 3.5m 制作站解锁类型
	var all_types: Array = []
	for rt in DataRegistry.get_all("recipe_types"):
		if rt is Dictionary:
			var rt_all: String = str((rt as Dictionary).get("id", ""))
			if rt_all != "":
				all_types.append(rt_all)
	if GameManager.is_creative() or (player != null and player.creative_mode):
		return all_types
	var nearby_ids: Dictionary = {}
	var unlocked: Dictionary = {}
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if not (node is Node3D):
			continue
		if (node as Node3D).global_position.distance_to(player.global_position) > 3.5:
			continue
		if node is BuildingProp:
			var bdata: Dictionary = (node as BuildingProp).building_data
			nearby_ids[str(bdata.get("id", ""))] = true
			for rt_id in DataRegistry.get_station_recipe_types(bdata):
				unlocked[str(rt_id)] = true
		elif node is CampfireProp:
			nearby_ids["building.campfire"] = true
			for rt_id in DataRegistry.get_station_recipe_types((node as CampfireProp).building_data):
				unlocked[str(rt_id)] = true
	var types: Array = []
	for rt in DataRegistry.get_all("recipe_types"):
		if not (rt is Dictionary):
			continue
		var rt_id: String = str((rt as Dictionary).get("id", ""))
		var required_v = (rt as Dictionary).get("required_building", "")
		var required: String = "" if required_v == null else str(required_v)
		if required == "" or nearby_ids.has(required) or unlocked.has(rt_id):
			types.append(rt_id)
	if types.is_empty():
		types.append("recipe_type.basic")
	return types


func _open_station_crafting(station_data: Dictionary) -> void:
	## 制作站建筑/篝火 F：打开制作面板，仅显示该建筑可制作的配方，同时打开背包
	if crafting_ui == null or inventory_ui == null or station_data == null or station_data.is_empty():
		return
	var types: Array = DataRegistry.get_station_recipe_types(station_data)
	if types.is_empty():
		return
	var station_name: String = I18nManager.data_display_name(station_data, "?")
	_close_all_panels()
	_set_build_mode(false)
	crafting_ui.open_for_station(station_name, types)
	inventory_ui.open()
	player.input_enabled = false


func _build_skill_hud(canvas: CanvasLayer) -> void:
	## 底部快捷栏（10 个正方形格子，屏幕居中；与背包 10 列严格同尺寸同列宽）
	## 左键点击选中；打开背包时由 InventoryUI3D 接管拖放（可直接在背包/快捷栏之间拖动）
	var bar_w: float = 10.0 * UITheme3D.CELL_SIZE + 9.0 * UITheme3D.CELL_GAP + 12.0
	var bar: PanelContainer = PanelContainer.new()
	bar.name = "HotbarBar"
	bar.add_theme_stylebox_override("panel", UITheme3D.hotbar_bar_style())
	# 锚定底部居中：背包面板下沿（-88）与快捷栏上沿严格相接
	bar.anchor_left = 0.5
	bar.anchor_right = 0.5
	bar.anchor_top = 1.0
	bar.anchor_bottom = 1.0
	bar.offset_left = -bar_w * 0.5
	bar.offset_right = bar_w * 0.5
	bar.offset_top = -88.0
	bar.offset_bottom = -12.0
	canvas.add_child(bar)
	var hotbar_box: HBoxContainer = HBoxContainer.new()
	hotbar_box.name = "SkillHotbar"
	hotbar_box.add_theme_constant_override("separation", int(UITheme3D.CELL_GAP))
	bar.add_child(hotbar_box)
	for i in 10:
		var slot_btn: Button = Button.new()
		slot_btn.name = "HotbarSlot%d" % i
		slot_btn.custom_minimum_size = Vector2(UITheme3D.CELL_SIZE, UITheme3D.CELL_SIZE)
		slot_btn.size = Vector2(UITheme3D.CELL_SIZE, UITheme3D.CELL_SIZE)
		slot_btn.focus_mode = Control.FOCUS_NONE
		slot_btn.clip_text = false
		UITheme3D.apply_slot(slot_btn, false)
		slot_btn.pressed.connect(_select_hotbar.bind(i))
		hotbar_box.add_child(slot_btn)
		# 数字键角标（左上）
		var key_label: Label = Label.new()
		key_label.name = "Key"
		key_label.text = str((i + 1) % 10)
		key_label.position = Vector2(5, 0)
		key_label.add_theme_font_size_override("font_size", 11)
		key_label.add_theme_color_override("font_color", Color(0.70, 0.68, 0.60))
		key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot_btn.add_child(key_label)
		# 程序化物品图标（不再使用像素贴图）
		var icon: ItemIconView = ItemIconView.new()
		icon.name = "Icon"
		icon.size = Vector2(44, 44)
		icon.position = Vector2(10, 10)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot_btn.add_child(icon)
		# 冷却顺时针阴影（覆盖图标、位于数量文字之下）
		var cooldown: CooldownSweep = CooldownSweep.new()
		cooldown.name = "Cooldown"
		cooldown.position = Vector2.ZERO
		cooldown.size = Vector2(UITheme3D.CELL_SIZE, UITheme3D.CELL_SIZE)
		slot_btn.add_child(cooldown)
		cooldown.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		# 数量（右下）
		var qty_label: Label = Label.new()
		qty_label.name = "Qty"
		qty_label.position = Vector2(4, UITheme3D.CELL_SIZE - 20)
		qty_label.size = Vector2(UITheme3D.CELL_SIZE - 8, 18)
		qty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		qty_label.add_theme_font_size_override("font_size", 12)
		qty_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
		qty_label.add_theme_constant_override("outline_size", 4)
		qty_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		qty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot_btn.add_child(qty_label)
		_hotbar_cells.append(slot_btn)
	if inventory_ui != null:
		inventory_ui.register_hotbar_cells(_hotbar_cells)
	# 第一人称准星（屏幕正中，随视角模式显隐）
	_crosshair = CrosshairView.new()
	_crosshair.name = "Crosshair"
	_crosshair.visible = false
	canvas.add_child(_crosshair)
	player.hotbar_changed.connect(func(_slot: int) -> void:
		_refresh_skill_hud()
		_refresh_held_place_ghost())
	_refresh_skill_hud()


func _select_hotbar(index: int) -> void:
	## 点击快捷栏格子选中（数字键同语义）
	if player == null:
		return
	player.inv.hotbar_index = index
	player.hotbar_changed.emit(index)
	_refresh_skill_hud()


# ---------- 手持放置物 / 手持种子（虚影 + 左键放置/种植） ----------

func _panels_open() -> bool:
	if inventory_ui != null and inventory_ui.is_open():
		return true
	if crafting_ui != null and crafting_ui.is_open():
		return true
	if equipment_ui != null and equipment_ui.is_open():
		return true
	if talent_ui != null and talent_ui.is_open():
		return true
	if character_ui != null and character_ui.is_open():
		return true
	if large_map != null and large_map.is_open():
		return true
	if pause_menu != null and pause_menu.is_open():
		return true
	if _is_storage_open():
		return true
	return false


func _selected_placeable_kind(item: Dictionary) -> String:
	if item.is_empty():
		return ""
	if bool(item.get("placeable", false)):
		return "item"
	if _plant_by_seed.has(str(item.get("id", ""))):
		return "seed"
	return ""


func _refresh_held_place_ghost() -> void:
	## 手持可放置物品/种子时创建虚影；切换选中/打开面板时刷新
	if player == null:
		return
	var item: Dictionary = player.get_hotbar_selected_item()
	var kind: String = _selected_placeable_kind(item)
	var blocked: bool = build_mode or edit_mode or _placement_active or _panels_open()
	if kind == "" or blocked:
		_hide_held_place_ghost()
		return
	var item_id: String = str(item.get("id", ""))
	if _held_place_active and _held_place_kind == kind and str(_held_place_item.get("id", "")) == item_id:
		return
	_hide_held_place_ghost()
	_held_place_kind = kind
	_held_place_item = item
	_held_place_plant = {}
	if kind == "seed":
		_held_place_plant = _plant_by_seed.get(item_id, {})
		if _held_place_plant.is_empty():
			_hide_held_place_ghost()
			return
	_held_place_ghost = BuildingPlacementPreview.new()
	_held_place_ghost.name = "HeldPlacementGhost"
	add_child(_held_place_ghost)
	if kind == "seed":
		_held_place_ghost.setup(_held_place_plant, false, true)
	else:
		_held_place_ghost.setup(item, false, false)
	_held_place_basis = Basis.IDENTITY
	_held_place_wall_mounted = false
	if kind == "item" and not _held_place_is_building_item(item):
		_held_place_ghost.set_footprint_visible(false)
	_held_place_active = true
	_update_held_place_ghost()
	_refresh_hint_text()


func _hide_held_place_ghost() -> void:
	if _held_place_ghost != null and is_instance_valid(_held_place_ghost):
		_held_place_ghost.queue_free()
	_held_place_ghost = null
	_held_place_active = false
	_held_place_kind = ""
	_held_place_item = {}
	_held_place_plant = {}
	_held_place_target_plot = null
	_held_place_valid = false
	_held_place_basis = Basis.IDENTITY
	_held_place_wall_mounted = false
	_refresh_hint_text()


func _placement_cfg() -> Dictionary:
	var v = DataRegistry.get_data("worldgen", "worldgen.placement")
	return v if v is Dictionary else {}


func _held_place_is_building_item(item: Dictionary) -> bool:
	## 回收得到的建筑类物品（building.*）仍按建筑放置规则：必须落在地面且自动整平
	var item_id: String = str(item.get("id", ""))
	if not item_id.begins_with("building."):
		return false
	var bv = DataRegistry.get_data("buildings", item_id)
	return bv is Dictionary and not (bv as Dictionary).is_empty()


func _mouse_surface_hit() -> Dictionary:
	## 鼠标射线命中任意实体表面（地形/建筑/桌子/平台/放置物），返回 position/normal/collider
	if player == null:
		return {}
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return {}
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = camera.project_ray_normal(mouse_pos)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return {}
	var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		from, from + dir * 300.0, 1, [player.get_rid()])
	return space.intersect_ray(q)


func _item_placement_cfg() -> Dictionary:
	var item_v = _placement_cfg().get("item", {})
	return item_v if item_v is Dictionary else {}


func _can_place_item_surface(pos: Vector3, normal: Vector3) -> bool:
	## 物品放置条件：任意非朝下表面（地面/室内/桌面/平台/物品顶面 + 可斜插的墙面），仅校验法线与边界
	if terrain_world == null:
		return false
	if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(pos.x, pos.z):
		return false
	var item_cfg: Dictionary = _item_placement_cfg()
	var min_surface_y: float = float(item_cfg.get("min_surface_normal_y", -0.25))
	if normal.length_squared() < 0.25:
		return false
	return normal.normalized().y >= min_surface_y


func _item_surface_basis(normal: Vector3, item_cfg: Dictionary = {}) -> Basis:
	## 物品在表面上的朝向：朝上表面保持直立；墙面按 wall_tilt_degrees 斜插（顶端朝外上方）
	var up_min: float = float(item_cfg.get("min_normal_y", 0.45))
	var n: Vector3 = normal.normalized()
	if n.y >= up_min:
		return Basis.IDENTITY
	var n_h: Vector3 = Vector3(n.x, 0.0, n.z)
	if n_h.length_squared() < 0.0001:
		return Basis.IDENTITY
	n_h = n_h.normalized()
	var tilt: float = deg_to_rad(float(item_cfg.get("wall_tilt_degrees", 35.0)))
	var y_axis: Vector3 = (Vector3.UP * cos(tilt) + n_h * sin(tilt)).normalized()
	var z_axis: Vector3 = n_h - y_axis * y_axis.dot(n_h)
	if z_axis.length_squared() < 0.001:
		z_axis = Vector3.FORWARD
	z_axis = z_axis.normalized()
	var x_axis: Vector3 = y_axis.cross(z_axis).normalized()
	z_axis = x_axis.cross(y_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)


func _update_held_place_ghost() -> void:
	## 虚影跟随鼠标并实时绿/红判定：建筑类走网格/整平规则，普通物品吸附任意朝上表面（可进屋/上桌）
	if not _held_place_active or _held_place_ghost == null:
		return
	if build_mode or edit_mode or _placement_active or _panels_open():
		_hide_held_place_ghost()
		return
	if _held_place_kind == "item" and not _held_place_is_building_item(_held_place_item):
		var surf: Dictionary = _mouse_surface_hit()
		if surf.is_empty():
			_held_place_valid = false
			_held_place_ghost.visible = false
			return
		_held_place_ghost.visible = true
		var hit_pos: Vector3 = surf.get("position", Vector3.ZERO)
		var normal: Vector3 = surf.get("normal", Vector3.UP)
		var item_cfg: Dictionary = _item_placement_cfg()
		var offset: float = float(item_cfg.get("surface_offset", 0.02))
		var free_pos: Vector3 = hit_pos + normal * offset
		var orient: Basis = _item_surface_basis(normal, item_cfg)
		_held_place_target_plot = null
		_held_place_pos = free_pos
		_held_place_basis = orient
		_held_place_wall_mounted = normal.normalized().y < float(item_cfg.get("min_normal_y", 0.45))
		_held_place_valid = _can_place_item_surface(free_pos, normal)
		_held_place_ghost.set_preview_basis(free_pos, orient)
		_held_place_ghost.set_state(_held_place_valid)
		return
	_held_place_ghost.visible = true
	var hit: Dictionary = _mouse_ground_point()
	if hit.is_empty():
		return
	var pos: Vector3 = hit["position"]
	_held_place_target_plot = null
	if _held_place_kind == "seed":
		var plot: WorldProp = _find_plot_near(pos)
		if plot != null:
			_held_place_target_plot = plot
			pos = plot.global_position
		else:
			pos = _snap_build_position(pos, _held_place_plant, 0.0)
		_held_place_valid = _can_plant_at(pos, _held_place_plant, _held_place_target_plot)
	else:
		pos = _snap_build_position(pos, _held_place_item, 0.0)
		_held_place_valid = _can_place_at(pos, _held_place_item, 0.0)
	_held_place_pos = pos
	_held_place_ghost.set_preview(pos, 0.0)
	_held_place_ghost.set_state(_held_place_valid)


func _find_plot_near(pos: Vector3) -> WorldProp:
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp and (node as WorldProp).kind == WorldProp.Kind.PLOT:
			if (node as WorldProp).global_position.distance_to(pos) < 0.9:
				return node
	return null


func _can_plant_at(pos: Vector3, plant: Dictionary, plot: WorldProp = null) -> bool:
	if plot != null:
		return not plot.is_planted
	return _can_place_at(pos, plant, 0.0)


func _place_held_placeable() -> void:
	## 左键：放下一件手持物品 / 种下一颗种子
	if not _held_place_active or player == null:
		return
	if not _held_place_valid:
		if _held_place_kind == "seed":
			_show_toast(I18nManager.t("game.farm.cannot_plant"))
		elif _held_place_kind == "item" and not _held_place_is_building_item(_held_place_item):
			_show_toast(I18nManager.t("game.item.cannot_place"))
		else:
			_show_toast(I18nManager.t("game.building.invalid_position"))
		return
	var creative: bool = GameManager.is_creative()
	if _held_place_kind == "item":
		if not player.try_spend_stamina_action("place_item_cost"):
			return
		var item_id: String = str(_held_place_item.get("id", ""))
		var building_v = DataRegistry.get_data("buildings", item_id) if item_id.begins_with("building.") else {}
		var building_data: Dictionary = building_v if building_v is Dictionary else {}
		if not building_data.is_empty():
			# 回收得到的可放置建筑（储物箱/篝火等）：直接从背包物品落成建筑实体
			var max_placed: int = int(building_data.get("max_placed", 99))
			if max_placed > 0 and _count_placed_buildings(item_id) >= max_placed:
				_show_toast(I18nManager.t("game.building.limit", {"max": max_placed}))
				return
			if not creative and not player.consume_item(item_id, 1):
				_show_toast(I18nManager.t("game.item.missing", {"name": I18nManager.data_display_name(_held_place_item, item_id)}))
				return
			_spawn_building_entity(building_data, _held_place_pos, 0.0)
			_show_toast(I18nManager.t("game.building.built", {"name": I18nManager.data_display_name(building_data, item_id)}))
		else:
			if not creative and not player.consume_item(item_id, 1):
				_show_toast(I18nManager.t("game.item.missing", {"name": I18nManager.data_display_name(_held_place_item, item_id)}))
				return
			var prop: PlacedItemProp = PlacedItemProp.new()
			prop.setup(_held_place_item)
			prop.wall_mounted = _held_place_wall_mounted
			prop.destroyed.connect(_on_placed_item_destroyed)
			add_child(prop)
			prop.global_transform = Transform3D(_held_place_basis, _held_place_pos)
			_show_toast(I18nManager.t("game.item.placed", {"name": I18nManager.data_display_name(_held_place_item, item_id)}))
	else:
		if not player.try_spend_stamina_action("plant_seed_cost"):
			return
		var seed_id: String = str(_held_place_item.get("id", ""))
		var plot: WorldProp = _held_place_target_plot
		if plot != null and is_instance_valid(plot) and not plot.is_planted:
			if not creative and not player.consume_item(seed_id, 1):
				_show_toast(I18nManager.t("game.item.missing", {"name": I18nManager.data_display_name(_held_place_item, seed_id)}))
				return
			plot.plant_crop(_held_place_plant, true)
			_show_toast(I18nManager.t("game.farm.planted", {"name": I18nManager.data_display_name(_held_place_plant)}))
		else:
			if not creative and not player.consume_item(seed_id, 1):
				_show_toast(I18nManager.t("game.item.missing", {"name": I18nManager.data_display_name(_held_place_item, seed_id)}))
				return
			var crop: WorldProp = WorldProp.new()
			crop.setup_plant(_held_place_plant)
			crop.is_planted = true
			crop.planted_in_plot = false
			crop.map_grid = map_grid
			crop.cell_temperature = cell_temperature
			add_child(crop)
			crop.global_position = _held_place_pos
			_show_toast(I18nManager.t("game.farm.planted", {"name": I18nManager.data_display_name(_held_place_plant)}))
	_world_live_save_debounce = 3.0
	_refresh_held_place_ghost()


func _refresh_attr_panel() -> void:
	## 头像下方属性（§2.11；两行紧凑显示）
	if _attr_panel_label == null or player == null:
		return
	var bonus: Dictionary = player.get_talent_stat_bonus()
	var line1: String = I18nManager.t("game.hud.attributes_line1", {
		"strength": int(player.attributes.get("strength", 10)),
		"strength_bonus": int(bonus.get("strength", 0)),
		"defense": int(player.attributes.get("defense", 10)),
		"defense_bonus": int(bonus.get("defense", 0)),
	})
	var line2: String = I18nManager.t("game.hud.attributes_line2", {
		"agility": int(player.attributes.get("agility", 10)),
		"speed": int(player.attributes.get("speed", 10)) + int(bonus.get("speed", 0)),
		"armor": int(player.player_armor),
	})
	_attr_panel_label.text = line1 + "\n" + line2


func _refresh_talent_text() -> void:
	## 头像上方天赋列表：每条天赋一行（名称 + 小字详细说明），点击打开天赋面板
	if _talent_box == null or player == null:
		return
	for child in _talent_box.get_children():
		_talent_box.remove_child(child)
		child.queue_free()
	var max_rows: int = 3
	var total: int = player.talents.size()
	var shown: int = 0
	for t in player.talents:
		if shown >= max_rows:
			break
		if not (t is Dictionary):
			continue
		var talent_id: String = str((t as Dictionary).get("id", ""))
		var data = DataRegistry.get_talent(talent_id)
		var label: Dictionary = data if data is Dictionary else (t as Dictionary)
		var talent_name: String = I18nManager.data_display_name(label, "?")
		var desc: String = I18nManager.data_text(label, "description")
		_talent_box.add_child(_make_talent_row(talent_name, desc))
		shown += 1
	if total > shown:
		var more: Label = UITheme3D.label(I18nManager.t("ui.hud.talent_more", {"count": total - shown}),
			9, UITheme3D.TEXT_DIM)
		more.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_talent_box.add_child(more)


func _make_talent_row(talent_name: String, desc: String) -> Control:
	## 单条天赋：名称一行 + 更小的说明一行；整行可点击打开天赋面板
	var row: Control = Control.new()
	row.custom_minimum_size = Vector2(300, 32)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box: VBoxContainer = VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 2.0
	box.offset_right = -2.0
	box.add_theme_constant_override("separation", -1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name_label: Label = UITheme3D.label(talent_name, 12, UITheme3D.ACCENT)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	name_label.add_theme_constant_override("outline_size", 3)
	box.add_child(name_label)
	var desc_label: Label = UITheme3D.label(desc, 10, UITheme3D.TEXT_DIM)
	desc_label.clip_text = true
	desc_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	desc_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	desc_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.65))
	desc_label.add_theme_constant_override("outline_size", 3)
	box.add_child(desc_label)
	row.add_child(box)
	var hit: Button = Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_preset(Control.PRESET_FULL_RECT)
	hit.tooltip_text = desc
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.pressed.connect(func() -> void: _toggle_panel(talent_ui))
	row.add_child(hit)
	return row


func _setup_hud_portrait() -> void:
	## 玩家创建完成后：在左下占位放入实时圆形头像
	if portrait_view != null or _hud_canvas == null or player == null:
		return
	var holder: Control = _hud_canvas.get_node_or_null("PortraitRoot/PortraitHolder") as Control
	if holder == null:
		return
	portrait_view = PortraitView.new()
	portrait_view.name = "Portrait"
	holder.add_child(portrait_view)
	portrait_view.setup(player)
	_refresh_attr_panel()
	_refresh_talent_text()


func _get_status_cfg_by_bind(bind: String) -> Dictionary:
	## 按 bind 字段查 status_attrs 配置（如 energy → 异能能量条）
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if cfg_v is Dictionary and str((cfg_v as Dictionary).get("bind", "")) == bind:
			return cfg_v
	return {}


func _refresh_status_bars() -> void:
	if player == null:
		return
	for sid in _status_bars.keys():
		var bar: ProgressBar = _status_bars[sid]
		if str(sid) == "status.body_temperature":
			continue		# 体温条由 _refresh_body_temp_bar 单独刷新（含数值/颜色）
		var value: float = player.get_status_value(String(sid))
		var max_v: float = maxf(player._status_max(String(sid)), 1.0)
		bar.max_value = max_v
		bar.value = value


func _on_fishing_state_changed(state: int) -> void:
	## 钓鱼状态 → 底部进度条显隐/文案（0=空闲，1=等待，2=咬钩窗口）
	if _fishing_panel == null:
		return
	var active: bool = state != Player3D.FISHING_IDLE
	_fishing_panel.visible = active
	if active and _fishing_label != null:
		_fishing_label.text = I18nManager.t(
			"ui.hud.fishing_hooked" if state == Player3D.FISHING_HOOKED else "ui.hud.fishing_wait")


func _on_fishing_progress_changed(progress: float) -> void:
	if _fishing_bar != null:
		_fishing_bar.value = clampf(progress, 0.0, 1.0) * 100.0


func _refresh_body_temp_bar() -> void:
	## 体温条：数值映射到 bar_min~bar_max，低于失温阈值偏蓝、高于中暑阈值偏橙
	if player == null or _body_temp_fill == null:
		return
	var cfg: Dictionary = player.get_environment_cfg()
	var bar_min: float = float(cfg.get("body_temp_bar_min_c", 33.0))
	var bar_max: float = float(cfg.get("body_temp_bar_max_c", 41.0))
	var cold_threshold: float = float(cfg.get("body_temp_cold_threshold_c", 35.0))
	var heat_threshold: float = float(cfg.get("body_temp_heat_threshold_c", 38.5))
	var body: float = player.body_temperature
	var bar: ProgressBar = _status_bars.get("status.body_temperature", null)
	if bar != null:
		bar.value = clampf((body - bar_min) / maxf(bar_max - bar_min, 0.01) * 100.0, 0.0, 100.0)
	var label: Label = _status_labels.get("status.body_temperature", null)
	if label != null:
		label.text = I18nManager.t("ui.hud.body_temp_value", {"temp": "%.1f" % body})
	if body < cold_threshold:
		_body_temp_fill.bg_color = Color(0.35, 0.6, 0.95)
	elif body > heat_threshold:
		_body_temp_fill.bg_color = Color(0.95, 0.48, 0.22)
	else:
		_body_temp_fill.bg_color = Color(0.5, 0.8, 0.55)


func _build_cursor() -> void:
	## 自绘鼠标图标层（隐藏系统光标）：手/斧/镐/鱼钩/剑/准星随手持物变化
	_cursor_layer = CanvasLayer.new()
	_cursor_layer.name = "CursorLayer"
	_cursor_layer.layer = 100
	add_child(_cursor_layer)
	_cursor_icon = CursorIcon.new()
	_cursor_icon.name = "Cursor"
	_cursor_icon.visible = false
	_cursor_layer.add_child(_cursor_icon)
	_build_outline_materials()


func _build_outline_materials() -> void:
	var shader: Shader = Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, blend_add;
uniform vec4 outline_color : source_color = vec4(1.0, 0.55, 0.1, 1.0);
void fragment() {
	float rim = 1.0 - clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	ALBEDO = outline_color.rgb * 1.6;
	ALPHA = smoothstep(0.35, 0.9, rim) * outline_color.a;
}
"""
	_outline_orange = ShaderMaterial.new()
	_outline_orange.shader = shader
	_outline_orange.set_shader_parameter("outline_color", Color(1.0, 0.55, 0.12, 0.95))
	_outline_orange.render_priority = 2
	_outline_red = ShaderMaterial.new()
	_outline_red.shader = shader
	_outline_red.set_shader_parameter("outline_color", Color(1.0, 0.18, 0.12, 0.95))
	_outline_red.render_priority = 2
	_outline_yellow = ShaderMaterial.new()
	_outline_yellow.shader = shader
	_outline_yellow.set_shader_parameter("outline_color", Color(1.0, 0.86, 0.18, 0.98))
	_outline_yellow.render_priority = 3


func _set_os_cursor_hidden(hidden: bool) -> void:
	if _os_cursor_hidden == hidden:
		return
	_os_cursor_hidden = hidden
	if DisplayServer.get_name() == "headless":
		return
	if hidden:
		var img: Image = Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		Input.set_custom_mouse_cursor(ImageTexture.create_from_image(img), Input.CURSOR_ARROW, Vector2.ZERO)
	else:
		Input.set_custom_mouse_cursor(null)


func _update_cursor(delta: float) -> void:
	## 游戏内自绘鼠标：按手持物换图标，位置限制在角色攻击半径圆内；悬停资源/敌对单位显示轮廓
	if _cursor_icon == null or player == null:
		return
	var ui_mode: bool = player.is_first_person or build_mode or edit_mode or _panels_open() \
		or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
		or get_viewport().gui_get_hovered_control() != null \
		or player._fishing_state != Player3D.FISHING_IDLE
	if ui_mode:
		# 面板/建造/编辑或鼠标悬停 HUD（快捷栏/头像按钮/小地图等）：恢复真实鼠标
		_set_os_cursor_hidden(false)
		_cursor_icon.visible = false
		_clear_target_highlight()
		return
	_cursor_icon.visible = true
	_cursor_icon.set_kind(player.get_selected_cursor_kind())
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var camera: Camera3D = player.get_camera()
	var hit: Dictionary = _mouse_ground_point()
	if camera == null or hit.is_empty():
		_set_os_cursor_hidden(false)
		_cursor_icon.position = mouse_pos - Vector2(CursorIcon.ICON_SIZE, CursorIcon.ICON_SIZE) * 0.5
		if _interaction_target != null and is_instance_valid(_interaction_target):
			_apply_target_highlight(_interaction_target, "interact")
		else:
			_clear_target_highlight()
		return
	var target_pos: Vector3 = hit["position"]
	var max_range: float = player.get_selected_attack_range()
	var flat: Vector3 = Vector3(target_pos.x - player.global_position.x, 0.0,
		target_pos.z - player.global_position.z)
	var out_of_range: bool = flat.length() > max_range + 0.01
	# 鼠标超出攻击距离：保留真实鼠标指针，图标停在攻击圆边缘
	_set_os_cursor_hidden(not out_of_range)
	var clamped: Vector3 = get_clamped_cursor_world(target_pos, max_range)
	var screen: Vector2 = camera.unproject_position(clamped + Vector3(0, 0.18, 0))
	_cursor_icon.position = screen - Vector2(CursorIcon.ICON_SIZE, CursorIcon.ICON_SIZE) * 0.5
	# 目标轮廓探测（0.08s 节流）
	_cursor_probe_timer -= delta
	if _cursor_probe_timer > 0.0:
		return
	_cursor_probe_timer = 0.08
	var from: Vector3 = camera.project_ray_origin(screen)
	var dir3: Vector3 = camera.project_ray_normal(screen)
	var ray: Dictionary = terrain_world.raycast_terrain(from, dir3, 200.0, player.get_rid())
	_update_target_highlight(ray.get("collider", null))


func get_clamped_cursor_world(target_pos: Vector3, max_range: float) -> Vector3:
	## 世界坐标限制在角色水平攻击半径内（贴地）；用于鼠标图标不超出攻击距离
	if player == null:
		return target_pos
	var flat: Vector3 = Vector3(target_pos.x - player.global_position.x, 0.0,
		target_pos.z - player.global_position.z)
	var dist: float = flat.length()
	if dist <= max_range or dist <= 0.001:
		return target_pos
	var dir: Vector3 = flat / dist
	var clamped: Vector3 = player.global_position + dir * max_range
	if terrain_world != null:
		clamped.y = terrain_world.get_height(clamped.x, clamped.z) + 0.05
	return clamped


func get_highlight_kind(collider: Object) -> String:
	## 目标轮廓分类：资源（橙） / 敌对单位（红） / 其它（无）
	if collider is WorldProp:
		var prop: WorldProp = collider
		if prop.kind in [WorldProp.Kind.TREE, WorldProp.Kind.ROCK, WorldProp.Kind.HERB,
				WorldProp.Kind.STUMP, WorldProp.Kind.CROP, WorldProp.Kind.CHEST]:
			return "resource"
	elif collider is NPC3D:
		var npc: NPC3D = collider
		if npc.behavior == "hostile" or npc.is_boss:
			return "hostile"
	return ""


func _update_target_highlight(collider: Object) -> void:
	# 靠近可互动对象时黄色互动轮廓优先于鼠标悬停轮廓
	if _interaction_target != null and is_instance_valid(_interaction_target):
		_apply_target_highlight(_interaction_target, "interact")
		return
	var kind: String = get_highlight_kind(collider)
	if kind == "":
		_clear_target_highlight()
		return
	_apply_target_highlight(collider as Node3D, kind)


func _apply_target_highlight(target: Node3D, kind: String) -> void:
	if target == null:
		_clear_target_highlight()
		return
	if _outline_target == target and _outline_color_kind == kind:
		return
	_clear_target_highlight()
	var mat: ShaderMaterial
	if kind == "interact":
		mat = _outline_yellow
	elif kind == "resource":
		mat = _outline_orange
	else:
		mat = _outline_red
	if mat == null:
		return
	var roots: Array = [target]
	if kind == "interact" and target is BuildingProp:
		roots = (target as BuildingProp).get_interact_highlight_nodes()
	for root in roots:
		if not (root is Node):
			continue
		for node in (root as Node).find_children("*", "MeshInstance3D", true, false):
			var mesh: MeshInstance3D = node as MeshInstance3D
			_outline_meshes.append({"mesh": mesh, "prev": mesh.material_overlay})
			mesh.material_overlay = mat
	_outline_target = target
	_outline_color_kind = kind


func _clear_target_highlight() -> void:
	for entry in _outline_meshes:
		var mesh = entry.get("mesh", null)
		if mesh != null and is_instance_valid(mesh):
			(mesh as MeshInstance3D).material_overlay = entry.get("prev", null)
	_outline_meshes.clear()
	_outline_target = null
	_outline_color_kind = ""


func _update_environment_modifiers(delta: float) -> void:
	## 火源辐射热 + 室内遮蔽（0.5s 节流）：建筑/放置物数据字段 heat_bonus/heat_radius、shelter_ratio/shelter_radius
	if player == null:
		return
	_env_modifier_timer -= delta
	if _env_modifier_timer > 0.0:
		return
	_env_modifier_timer = 0.5
	var ppos: Vector3 = player.global_position
	var heat_gate: float = float(player.get_environment_cfg().get("heat_active_below_c", 30.0))
	var fire: float = 0.0
	var shelter: float = 0.0
	for node in get_tree().get_nodes_in_group("buildings3d"):
		var n3: Node3D = node as Node3D
		if n3 == null:
			continue
		var data: Dictionary = {}
		if node is BuildingProp:
			data = (node as BuildingProp).building_data
		elif node is CampfireProp:
			data = (node as CampfireProp).building_data
		if data.is_empty():
			continue
		var d2: float = _flat_distance_squared(n3.global_position, ppos)
		var heat_bonus: float = float(data.get("heat_bonus", 0.0))
		# 火源只在低温时供暖（active_below_c）：热天靠近篝火不再升温
		if heat_bonus > 0.0 and player.environment_temperature < float(data.get("active_below_c", heat_gate)):
			var heat_radius: float = maxf(float(data.get("heat_radius", 4.0)), 0.01)
			var dist: float = sqrt(d2)
			if dist <= heat_radius:
				fire = maxf(fire, heat_bonus * (1.0 - dist / heat_radius))
		var shelter_ratio: float = float(data.get("shelter_ratio", 0.0))
		if shelter_ratio > 0.0:
			var sr: float = float(data.get("shelter_radius", 1.0))
			if d2 <= sr * sr:
				shelter = maxf(shelter, shelter_ratio)
	for node in get_tree().get_nodes_in_group("placed_items3d"):
		var n3: Node3D = node as Node3D
		if n3 == null or not (node is PlacedItemProp):
			continue
		var data: Dictionary = (node as PlacedItemProp).item_data
		var heat_bonus: float = float(data.get("heat_bonus", 0.0))
		if heat_bonus <= 0.0 or player.environment_temperature >= float(data.get("active_below_c", heat_gate)):
			continue
		var heat_radius: float = maxf(float(data.get("heat_radius", 3.0)), 0.01)
		var dist: float = sqrt(_flat_distance_squared(n3.global_position, ppos))
		if dist <= heat_radius:
			fire = maxf(fire, heat_bonus * (1.0 - dist / heat_radius))
	player.fire_warmth = fire
	player.shelter_ratio = shelter


func _flat_distance_squared(a: Vector3, b: Vector3) -> float:
	var dx: float = a.x - b.x
	var dz: float = a.z - b.z
	return dx * dx + dz * dz


func _refresh_buff_icons(delta: float = 0.0) -> void:
	## 左上 Buff/Debuff 图标列表（策划 §8.1）：图标签名变化才重建，剩余时间按 0.5s 节流刷新 tooltip
	if _buff_row == null or player == null:
		return
	var buffs: Array = player.get_active_buffs()
	var signature: String = ""
	for b in buffs:
		signature += str((b as Dictionary).get("id", "")) + ","
	if signature != _buff_signature:
		_buff_signature = signature
		_rebuild_buff_icons(buffs)
	_buff_row.visible = not buffs.is_empty()
	if buffs.is_empty():
		return
	_buff_tooltip_timer -= delta
	if _buff_tooltip_timer > 0.0 and delta > 0.0:
		return
	_buff_tooltip_timer = BUFF_TOOLTIP_REFRESH
	for b in buffs:
		var buff: Dictionary = b
		var icon: PanelContainer = _buff_icons.get(str(buff.get("id", "")), null)
		if icon == null:
			continue
		icon.tooltip_text = _buff_tooltip_text(buff)
		var corner: Label = icon.get_node_or_null("Corner") as Label
		if corner != null:
			corner.text = _buff_corner_text(buff)


func _rebuild_buff_icons(buffs: Array) -> void:
	for child in _buff_row.get_children():
		child.queue_free()
	_buff_icons.clear()
	for b in buffs:
		var buff: Dictionary = b
		var icon_color: Color = buff.get("color", Color(0.78, 0.63, 0.35))
		var icon: PanelContainer = UITheme3D.buff_icon(
			str(buff.get("short", "?")), icon_color, 26.0,
			bool(buff.get("negative", false)), _buff_corner_text(buff))
		icon.name = "Buff_" + str(buff.get("id", "")).replace(".", "_")
		icon.tooltip_text = _buff_tooltip_text(buff)
		_buff_row.add_child(icon)
		_buff_icons[str(buff.get("id", ""))] = icon


func _buff_corner_text(buff: Dictionary) -> String:
	## 图标右下角：多层显示 ×N，否则显示剩余时间（m/s），常驻不显示
	var stacks: int = int(buff.get("stacks", 1))
	if stacks > 1:
		return "×%d" % stacks
	var remaining: float = float(buff.get("remaining", -1.0))
	if remaining < 0.0:
		return ""
	if remaining >= 60.0:
		return "%dm" % int(ceilf(remaining / 60.0))
	return "%ds" % int(ceilf(remaining))


func _buff_tooltip_text(buff: Dictionary) -> String:
	var remaining: float = float(buff.get("remaining", -1.0))
	var duration: float = float(buff.get("duration", -1.0))
	var time_text: String = I18nManager.t("game.buff.permanent")
	if remaining >= 0.0:
		time_text = I18nManager.t("game.buff.remaining", {"seconds": int(ceilf(remaining))})
		if duration > 0.0:
			time_text += I18nManager.t("game.buff.duration", {"seconds": int(duration)})
	var desc: String = str(buff.get("desc", ""))
	var title: String = I18nManager.data_display_name(buff)
	var stacks: int = int(buff.get("stacks", 1))
	if stacks > 1:
		title += " ×%d" % stacks
	var text: String = I18nManager.t("game.buff.title", {"name": title, "time": time_text})
	if desc != "":
		text += "\n" + desc
	return text


func _refresh_skill_hud() -> void:
	if _hotbar_cells.is_empty() or player == null:
		return
	for i in _hotbar_cells.size():
		var btn: Button = _hotbar_cells[i]
		var slot = player.inv.hotbar[i]
		var icon: ItemIconView = btn.get_node_or_null("Icon") as ItemIconView
		var qty: Label = btn.get_node_or_null("Qty") as Label
		var selected: bool = (i == player.inv.hotbar_index)
		if slot is Dictionary and not (slot as Dictionary).is_empty():
			var item: Dictionary = slot
			if icon != null:
				icon.set_item(item)
				icon.visible = true
				var skill_id: String = str(item.get("id", ""))
				var cooling: bool = skill_id != "" and float(player._skill_cooldowns.get(skill_id, 0.0)) > 0.0
				icon.modulate = Color(0.42, 0.42, 0.48, 1.0) if cooling else Color(1, 1, 1, 1)
			if qty != null:
				var count: int = int(item.get("quantity", 1))
				qty.text = "×%d" % count if count > 1 else ""
			btn.tooltip_text = ItemTooltip.build(item, [], true)
		else:
			if icon != null:
				icon.clear()
				icon.visible = false
				icon.modulate = Color(1, 1, 1, 1)
			if qty != null:
				qty.text = ""
			btn.tooltip_text = ""
		UITheme3D.apply_slot(btn, selected)
	_refresh_hotbar_cooldowns()


func _refresh_hotbar_cooldowns() -> void:
	## 快捷栏冷却阴影：技能/工具剩余冷却以顺时针暗色扇形展示
	if _hotbar_cells.is_empty() or player == null:
		return
	for i in _hotbar_cells.size():
		var btn: Button = _hotbar_cells[i]
		var sweep: CooldownSweep = btn.get_node_or_null("Cooldown") as CooldownSweep
		if sweep == null:
			continue
		var info: Dictionary = player.get_hotbar_cooldown(i)
		if info.is_empty():
			sweep.set_ratio(0.0)
			continue
		var total: float = maxf(float(info.get("total", 1.0)), 0.001)
		sweep.set_ratio(float(info.get("remaining", 0.0)) / total)


func _on_energy_changed(current: float, max_value: float) -> void:
	if _energy_bar == null:
		return
	_energy_bar.value = current
	_energy_bar.max_value = max_value


func _show_toast(text: String) -> void:
	_toast_label.text = text
	_toast_timer = 3.0


# ---------- 存档（泰拉瑞亚式：世界态 + 人物态自动保存，无独立槽位入口） ----------

func _world_id() -> String:
	## 当前世界 id（创建世界流程传入）；直接启动 3D 场景时用演示 id
	if GameManager.current_world_meta is Dictionary and not GameManager.current_world_meta.is_empty():
		return str(GameManager.current_world_meta.get("world_id", "world3d_demo"))
	return "world3d_demo"


func _on_player_hp_changed(hp: float, max_hp: float) -> void:
	_hp_bar.value = hp
	_hp_bar.max_value = max_hp
	_hp_text.text = "%d / %d HP" % [int(ceili(hp)), int(max_hp)]
	_hp_text.add_theme_color_override("font_color", Color(1, 0.45, 0.4) if hp < max_hp * 0.35 else Color(1, 1, 1))
	# DDA 低血量辅助判定（§12.3）
	if max_hp > 0.0:
		DifficultyManager.notify_player_hp_ratio(hp / max_hp)


func _on_player_died() -> void:
	## 死亡机制（策划 §2.12 死亡掉落规则由创建世界时选择）：
	## all=全部掉落 / hotbar=保留快捷栏 / none=全部保留
	var death_rule: String = "all"
	if GameManager.current_world_meta is Dictionary:
		death_rule = str(GameManager.current_world_meta.get("death_rule", "all"))
	# §12.2：噩梦难度强制全部掉落（覆盖创建界面选择）
	if DifficultyManager.get_difficulty() == 3:
		death_rule = "all"
	var death_pos: Vector3 = player.global_position
	var dropped: Array = []
	match death_rule:
		"hotbar":
			# 保留快捷栏：只掉背包格
			dropped = player.inv.drop_inventory_only()
		"none":
			pass		# 全部保留
		_:
			dropped = player.inv.drop_all()
	var index: int = 0
	var drop_lifetime: float = _get_death_drop_lifetime()
	for item in dropped:
		var pickup: ItemPickup = ItemPickup.new()
		pickup.setup(item)
		pickup.lifetime = drop_lifetime
		add_child(pickup)
		var offset: Vector3 = Vector3(randf_range(-1.2, 1.2), 0, randf_range(-1.2, 1.2))
		var ppos: Vector3 = death_pos + offset
		pickup.global_position = Vector3(ppos.x, terrain_world.get_height(ppos.x, ppos.z), ppos.z)
		index += 1
	var spawn: Vector3 = player.respawn_point
	if spawn == Vector3.ZERO:
		spawn = Vector3(16.5, 0, 16.5)
	spawn.y = terrain_world.get_height(spawn.x, spawn.z) + 0.2
	player.revive_at(spawn)
	if dropped.is_empty():
		_show_toast(I18nManager.t("game.death.respawned"))
	else:
		_show_toast(I18nManager.t("game.death.dropped", {"count": dropped.size()}))
	AudioManager.play_sfx("player_death")


func _get_death_drop_lifetime() -> float:
	## 死亡掉落包存在时长（§2.12）：worldgen.rules.default.death_drop_lifetime_seconds，缺失回退
	var rules_v = DataRegistry.get_data("worldgen", "worldgen.rules.default")
	if rules_v is Dictionary:
		return maxf(0.0, float((rules_v as Dictionary).get(
			"death_drop_lifetime_seconds", DEATH_DROP_LIFETIME_FALLBACK)))
	return DEATH_DROP_LIFETIME_FALLBACK


# ---------- 采集物散布（Phase 5） ----------

func _apply_starter_loadout() -> void:
	## 开局物资：core/data/cores/loadouts.json（MOD 可覆盖 entries）
	var loadout_v = DataRegistry.get_data("loadouts", "loadout.starter")
	if not (loadout_v is Dictionary) or (loadout_v as Dictionary).is_empty():
		push_warning("[Main3D] 未找到 loadout.starter，跳过开局物资发放")
		return
	var entries = (loadout_v as Dictionary).get("entries", null)
	if not (entries is Array):
		return
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var item_id: String = str((entry as Dictionary).get("id", ""))
		if item_id.is_empty():
			continue
		player.add_item(item_id, int((entry as Dictionary).get("quantity", 1)))

func _scatter_gather_props(spawn: Vector3) -> void:
	## 世界生成时在出生点周围散布可采集的树/石（objects 数据驱动掉落表）
	## 数量与范围规格来自 core/data/cores/worldgen.json（scatter 条目，MOD 可覆盖）
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	if not (cfg_v is Dictionary) or (cfg_v as Dictionary).is_empty():
		push_warning("[Main3D] 未找到 worldgen.scatter.default，跳过采集物散布")
		return
	var cfg: Dictionary = cfg_v
	# ④⑤ 区域内容先行：道路铺设（散布物避让）+ 城市锚点建筑
	_generate_district_content(spawn, cfg)
	# 降临点补给箱（1~3，场景工具 + 初始物资）：先占格，采集物散布避让（仅新角色首次进入时）
	if _entry_is_new:
		_create_arrival_chests(spawn)
	var gather_v = cfg.get("gather", null)
	if not (gather_v is Dictionary):
		return
	_scatter_gather(spawn, cfg, gather_v)


func _generate_district_content(spawn: Vector3, cfg: Dictionary) -> void:
	## ④⑤ 区域内容（分阶段生成第 5 步）：道路连接降临点与城市锚点（地表涂刷 + 散布避让）；
	## 城市锚点放置 city_buildings、乡村锚点放置 village_buildings（无材料消耗，世界内容）
	var roads_cfg = cfg.get("roads", {})
	if not (roads_cfg is Dictionary) or bool((roads_cfg as Dictionary).get("enabled", true)) == false:
		return
	var roads: Dictionary = roads_cfg
	var count := int(roads.get("count", 2))
	var width := int(roads.get("width", 2))
	var paint := str(roads.get("paint", "dirt"))
	var max_length := float(roads.get("max_length", 60.0))
	var city_buildings_v = cfg.get("city_buildings", [])
	var city_buildings: Array = city_buildings_v if city_buildings_v is Array else []
	# 城市锚点：从降临点向外环形扫描，取最近 count 个平坦城市格（彼此≥16m 去重）
	var anchors: Array = _scan_region_anchors("city", spawn, max_length, count)
	for anchor_v in anchors:
		var anchor: Vector3 = anchor_v
		var dir: float = atan2(anchor.z - spawn.z, anchor.x - spawn.x)
		# 道路：降临点 → 城市锚点的 Bresenham 直线，宽 width 格（地表涂刷 + 记录避让格）
		var cells: Array = map_grid.line_cells(map_grid.world_to_cell(spawn), map_grid.world_to_cell(anchor), int(max_length) + 8)
		var perp := Vector2(-sin(dir), cos(dir))
		for c_v in cells:
			var c: Vector2i = c_v
			var center := map_grid.cell_to_world(c)
			for w in width:
				var off: float = (float(w) - float(width - 1) * 0.5)
				var wx: float = center.x + perp.x * off
				var wz: float = center.y + perp.y * off
				if not terrain_world.is_inside_bounds(wx, wz):
					continue
				if terrain_world.get_height(wx, wz) <= TerrainWorld.SEA_LEVEL + 0.3:
					continue		# 道路不入水域
				terrain_world.set_paint_at(wx, wz, paint, false)
				_road_cells[Vector2i(int(round(wx)), int(round(wz)))] = true
		_place_buildings_around_anchor(anchor, city_buildings)
	# 乡村建筑：乡村锚点放置 village_buildings（如谷仓/鸡舍/筒仓/厨房/稻草人/水井）
	var village_buildings_v = cfg.get("village_buildings", [])
	var village_buildings: Array = village_buildings_v if village_buildings_v is Array else []
	var village_count := int(cfg.get("village_anchor_count", 1))
	if not village_buildings.is_empty() and village_count > 0:
		for vanchor_v in _scan_region_anchors("village", spawn, max_length, village_count):
			_place_buildings_around_anchor(vanchor_v as Vector3, village_buildings)
	terrain_world.flush_paint_edits()
	_world_live_save_debounce = 3.0


func _scan_region_anchors(region: String, spawn: Vector3, max_length: float, count: int) -> Array:
	## 环形扫描指定区域的平坦锚点（距已选锚点≥16m；要求菱形 4m 内高差≤1.5m 保证建筑可放置）
	var anchors: Array = []
	var scan_r: int = 4
	while scan_r <= int(max_length) and anchors.size() < count:
		for step in 16:
			if anchors.size() >= count:
				break
			var ang: float = TAU * float(step) / 16.0
			var px: float = spawn.x + cos(ang) * float(scan_r)
			var pz: float = spawn.z + sin(ang) * float(scan_r)
			if not terrain_world.is_inside_bounds(px, pz):
				continue
			if terrain_world.get_region_at(px, pz) != region:
				continue
			var h0: float = terrain_world.get_base_height(int(floor(px)), int(floor(pz)))
			var flat: bool = true
			for off in [Vector2(4, 0), Vector2(-4, 0), Vector2(0, 4), Vector2(0, -4)]:
				var sx: float = px + off.x
				var sz: float = pz + off.y
				if not terrain_world.is_inside_bounds(sx, sz) \
						or absf(terrain_world.get_base_height(int(floor(sx)), int(floor(sz))) - h0) > 1.5:
					flat = false
					break
			if not flat:
				continue
			var dup: bool = false
			for av in anchors:
				if (av as Vector3).distance_to(Vector3(px, 0, pz)) < 16.0:
					dup = true
					break
			if not dup:
				anchors.append(Vector3(px, 0, pz))
		scan_r += 4
	return anchors


func _place_buildings_around_anchor(anchor: Vector3, building_specs: Array) -> void:
	## 锚点环形找空地放置配置建筑（无材料消耗，世界内容）
	for b_v in building_specs:
		if not (b_v is Dictionary):
			continue
		var data_v = DataRegistry.get_building(str((b_v as Dictionary).get("id", "")))
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
			continue
		var data: Dictionary = data_v
		for attempt in int((b_v as Dictionary).get("count", 1)):
			var placed := false
			var base_ang: float = _gen_rng.randf() * TAU
			for rr in range(2, 16):
				for aa in range(0, 12):
					var ang: float = base_ang + TAU * float(aa) / 12.0
					var dist: float = float(rr) + float(attempt) * 1.5
					var bpos: Vector3 = anchor + Vector3(cos(ang) * dist, 0, sin(ang) * dist)
					bpos.y = terrain_world.get_height(bpos.x, bpos.z) + 0.2
					if _can_place_at(bpos, data, 0.0):
						_spawn_building_entity(data, bpos, 0.0)
						placed = true
						break
				if placed:
					break


func _is_road_cell(pos: Vector3) -> bool:
	## 该格是否为生成的道路（按最近顶点判定，与道路涂刷顶点一致）
	return _road_cells.has(Vector2i(int(round(pos.x)), int(round(pos.z))))


func _scatter_gather(spawn: Vector3, cfg: Dictionary, gather: Dictionary) -> void:
	## 采集物散布本体（树/石 + 矿/植物/宝箱），由 _scatter_gather_props 调用；道路格与建筑占格避让
	# 降临点类型专属散布配置（worldgen.scatter.default.arrival_profiles）：城市木石稀缺、森林松树、
	# 山丘铜矿、沙漠仙人掌、小岛椰子树与贝壳；缺失时沿用通用 gather 配置
	var profile: Dictionary = {}
	var profiles_v = cfg.get("arrival_profiles", null)
	if profiles_v is Dictionary:
		var pv = (profiles_v as Dictionary).get(arrival_point_type, null)
		if pv is Dictionary:
			profile = pv
	var tree_data_v = DataRegistry.get_data("objects", str(profile.get("tree_id", gather.get("tree_id", "object.tree.oak"))))
	var rock_data_v = DataRegistry.get_data("objects", str(profile.get("rock_id", gather.get("rock_id", "object.rock"))))
	var tree_data: Dictionary = tree_data_v if tree_data_v is Dictionary else {}
	var rock_data: Dictionary = rock_data_v if rock_data_v is Dictionary else {}
	var tree_count: int = int(profile.get("tree_count", gather.get("tree_count", 0)))
	var rock_count: int = int(profile.get("rock_count", gather.get("rock_count", 0)))
	var min_dist: float = float(gather.get("min_dist", 10.0))
	var max_dist: float = float(gather.get("max_dist", 60.0))
	var tree_ratio: float = float(gather.get("tree_ratio", 0.7))
	var max_attempts: int = int(gather.get("max_attempts", 400))
	var attempts: int = 0
	var placed_trees: int = 0
	var placed_rocks: int = 0
	while (placed_trees < tree_count or placed_rocks < rock_count) and attempts < max_attempts:
		attempts += 1
		var angle: float = _gen_rng.randf() * TAU
		var dist: float = _gen_rng.randf_range(min_dist, max_dist)
		var pos: Vector3 = spawn + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
		# 世界边界外不散布（避免界外出现采集物/单位）
		if not terrain_world.is_inside_bounds(pos.x, pos.z):
			continue
		# 道路格与建筑占格避让（道路/城市区不被树石阻挡）
		if _is_road_cell(pos) or map_grid.is_occupied(map_grid.world_to_cell(pos)):
			continue
		var h: float = terrain_world.get_height(pos.x, pos.z)
		if h < TerrainWorld.SEA_LEVEL + 0.4:
			continue	# 水里不放置
		pos.y = h
		var tree_first: bool = placed_trees < tree_count and (placed_rocks >= rock_count or _gen_rng.randf() < tree_ratio)
		var data: Dictionary = tree_data if tree_first else rock_data
		if data.is_empty():
			continue
		var prop: WorldProp = WorldProp.new()
		prop.setup_object(data, WorldProp.Kind.TREE if tree_first else WorldProp.Kind.ROCK)
		prop.prop_destroyed.connect(_on_prop_destroyed)
		add_child(prop)
		prop.global_position = pos
		if tree_first:
			placed_trees += 1
		else:
			placed_rocks += 1
	_scatter_extra_props(spawn, profile.get("extra_props", []))
	_scatter_ores(spawn, cfg)
	_scatter_plants(spawn, cfg)
	_scatter_chests(spawn, cfg)


func _scatter_extra_props(spawn: Vector3, extra: Variant) -> void:
	## 降临点类型专属散布物（extra_props：{id, kind: herb/tree/rock/chest, count, min_dist, max_dist}）
	if not (extra is Array):
		return
	for spec_v in (extra as Array):
		if not (spec_v is Dictionary):
			continue
		var spec: Dictionary = spec_v
		var data_v = DataRegistry.get_data("objects", str(spec.get("id", "")))
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
			continue
		var kind: int = WorldProp.Kind.HERB
		match str(spec.get("kind", "herb")):
			"tree":
				kind = WorldProp.Kind.TREE
			"rock":
				kind = WorldProp.Kind.ROCK
			"chest":
				kind = WorldProp.Kind.CHEST
		var target: int = int(spec.get("count", 0))
		var min_dist: float = float(spec.get("min_dist", 8.0))
		var max_dist: float = float(spec.get("max_dist", 50.0))
		var placed: int = 0
		var attempts: int = 0
		var max_attempts: int = maxi(target * 60, 60)
		while placed < target and attempts < max_attempts:
			attempts += 1
			var angle: float = _gen_rng.randf() * TAU
			var dist: float = _gen_rng.randf_range(min_dist, max_dist)
			var pos: Vector3 = spawn + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
			if not terrain_world.is_inside_bounds(pos.x, pos.z):
				continue
			if _is_road_cell(pos) or map_grid.is_occupied(map_grid.world_to_cell(pos)):
				continue
			var h: float = terrain_world.get_height(pos.x, pos.z)
			if h < TerrainWorld.SEA_LEVEL + 0.4:
				continue
			pos.y = h
			var prop: WorldProp = WorldProp.new()
			prop.setup_object(data_v as Dictionary, kind)
			prop.prop_destroyed.connect(_on_prop_destroyed)
			add_child(prop)
			prop.global_position = pos
			placed += 1


func _scatter_ores(spawn: Vector3, cfg: Dictionary) -> void:
	## 矿脉散布（内容体系 §3.2）：V4.0 高度场无物理矿层，用「距出生点 + 海拔」映射深度
	## 煤/铁常见；精金要求更高海拔或更远；深渊极稀有且必须更远更高，尝试上限后放宽保证每类都有
	## 规格来自 core/data/cores/worldgen.json（scatter 条目）的 ores 数组（MOD 可覆盖）
	var specs_v = cfg.get("ores", [])
	var specs: Array = specs_v if specs_v is Array else []
	var ore_max_dist: float = float(cfg.get("ore_max_dist", 72.0))
	var attempts_per_target: int = int(cfg.get("ore_attempts_per_target", 80))
	var relax_ratio: float = float(cfg.get("ore_relax_ratio", 0.5))
	var spawn_h: float = terrain_world.get_height(spawn.x, spawn.z)
	for spec in specs:
		if not (spec is Dictionary):
			continue
		var data_v = DataRegistry.get_data("objects", str((spec as Dictionary).get("id", "")))
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
			continue
		var data: Dictionary = data_v
		var target: int = int((spec as Dictionary).get("count", 0))
		var min_dist: float = float((spec as Dictionary).get("min_dist", 10.0))
		var min_height: float = spawn_h + float((spec as Dictionary).get("min_height", -100.0))
		var placed: int = 0
		var attempts: int = 0
		var max_attempts: int = target * attempts_per_target
		while placed < target and attempts < max_attempts:
			attempts += 1
			var relaxed: bool = attempts > int(float(max_attempts) * relax_ratio)
			var angle: float = _gen_rng.randf() * TAU
			var dist: float = _gen_rng.randf_range(min_dist, ore_max_dist)
			var pos: Vector3 = spawn + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
			if not terrain_world.is_inside_bounds(pos.x, pos.z):
				continue
			if _is_road_cell(pos) or map_grid.is_occupied(map_grid.world_to_cell(pos)):
				continue
			var h: float = terrain_world.get_height(pos.x, pos.z)
			if h < TerrainWorld.SEA_LEVEL + 0.4:
				continue
			if not relaxed and h < min_height:
				continue
			pos.y = h
			var prop: WorldProp = WorldProp.new()
			prop.setup_object(data, WorldProp.Kind.ROCK)
			prop.prop_destroyed.connect(_on_prop_destroyed)
			add_child(prop)
			prop.global_position = pos
			placed += 1


func _scatter_plants(spawn: Vector3, cfg: Dictionary) -> void:
	## 可采集植物（纤维丛/浆果/蘑菇/草药）：worldgen.scatter.default.plants
	## 采空后由 _herb_respawn_queue 按 respawn_days 重生（内容体系 §10.2）
	_scatter_small_objects(spawn, cfg, "plants", WorldProp.Kind.HERB)


func _scatter_chests(spawn: Vector3, cfg: Dictionary) -> void:
	## 宝箱（内容体系 §14）：worldgen.scatter.default.chests，一次性开启
	_scatter_small_objects(spawn, cfg, "chests", WorldProp.Kind.CHEST)


func _on_day_changed_chests(_data) -> void:
	## 每天在玩家周边随机补充宝箱（worldgen.scatter.default.daily_chests，受 max_total 总量限制）
	_spawn_daily_chests()


func _count_chests_in_world() -> int:
	var count: int = 0
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp and (node as WorldProp).kind == WorldProp.Kind.CHEST:
			count += 1
	return count


func _spawn_daily_chests() -> void:
	if terrain_world == null or player == null:
		return
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.scatter.default")
	if not (cfg_v is Dictionary):
		return
	var cfg_v2 = (cfg_v as Dictionary).get("daily_chests", {})
	if not (cfg_v2 is Dictionary):
		return
	var cfg: Dictionary = cfg_v2
	if not bool(cfg.get("enabled", false)):
		return
	var pool_v = cfg.get("pool", [])
	var pool: Array = pool_v if pool_v is Array else []
	if pool.is_empty():
		return
	var quota: int = int(cfg.get("per_day", 1))
	var max_total: int = int(cfg.get("max_total", 0))
	if max_total > 0:
		quota = mini(quota, maxi(max_total - _count_chests_in_world(), 0))
	if quota <= 0:
		return
	var spawned: int = 0
	for i in quota:
		var chest_id: String = _pick_weighted_entry(pool)
		var data_v = DataRegistry.get_data("objects", chest_id)
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
			continue
		var pos: Vector3 = _find_daily_chest_position(cfg)
		if pos == Vector3.ZERO:
			continue
		var prop: WorldProp = WorldProp.new()
		prop.setup_object(data_v as Dictionary, WorldProp.Kind.CHEST)
		prop.prop_destroyed.connect(_on_prop_destroyed)
		add_child(prop)
		prop.global_position = pos
		spawned += 1
	if spawned > 0:
		_world_live_save_debounce = 3.0


func _pick_weighted_entry(entries: Array) -> String:
	var total: float = 0.0
	for entry in entries:
		if entry is Dictionary:
			total += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return ""
	var roll: float = randf() * total
	var acc: float = 0.0
	for entry in entries:
		if not (entry is Dictionary):
			continue
		acc += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
		if roll <= acc:
			return str((entry as Dictionary).get("id", ""))
	return ""


func _find_daily_chest_position(cfg: Dictionary) -> Vector3:
	var center: Vector3 = player.global_position
	var min_dist: float = float(cfg.get("min_dist", 18.0))
	var max_dist: float = float(cfg.get("max_dist", 65.0))
	var min_player_dist: float = float(cfg.get("min_player_dist", 12.0))
	for i in 80:
		var angle: float = randf() * TAU
		var dist: float = randf_range(min_dist, max_dist)
		var x: float = center.x + cos(angle) * dist
		var z: float = center.z + sin(angle) * dist
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(x, z):
			continue
		var y: float = terrain_world.get_height(x, z)
		if y <= TerrainWorld.SEA_LEVEL + 0.5:
			continue
		var pos: Vector3 = Vector3(x, y, z)
		if _flat_distance_squared(pos, center) < min_player_dist * min_player_dist:
			continue
		if _prop_too_close(pos, 2.0):
			continue
		return pos
	return Vector3.ZERO


func _prop_too_close(pos: Vector3, radius: float) -> bool:
	var r2: float = radius * radius
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is Node3D and _flat_distance_squared((node as Node3D).global_position, pos) < r2:
			return true
	return false


func _scatter_small_objects(spawn: Vector3, cfg: Dictionary, key: String, kind: WorldProp.Kind) -> void:
	var raw_v = cfg.get(key, [])
	var specs: Array = raw_v if raw_v is Array else []
	var spawn_h: float = terrain_world.get_height(spawn.x, spawn.z)
	for spec in specs:
		if not (spec is Dictionary):
			continue
		var data_v = DataRegistry.get_data("objects", str((spec as Dictionary).get("id", "")))
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
			continue
		var data: Dictionary = data_v
		var target: int = int((spec as Dictionary).get("count", 0))
		var min_dist: float = float((spec as Dictionary).get("min_dist", 8.0))
		var max_dist: float = float((spec as Dictionary).get("max_dist", 50.0))
		var min_height: float = spawn_h + float((spec as Dictionary).get("min_height", -100.0))
		var placed: int = 0
		var attempts: int = 0
		var max_attempts: int = target * 60
		while placed < target and attempts < max_attempts:
			attempts += 1
			var relaxed: bool = attempts > int(float(max_attempts) * 0.6)
			var angle: float = _gen_rng.randf() * TAU
			var dist: float = _gen_rng.randf_range(min_dist, max_dist)
			var pos: Vector3 = spawn + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
			if not terrain_world.is_inside_bounds(pos.x, pos.z):
				continue
			if _is_road_cell(pos) or map_grid.is_occupied(map_grid.world_to_cell(pos)):
				continue
			var h: float = terrain_world.get_height(pos.x, pos.z)
			if h < TerrainWorld.SEA_LEVEL + 0.4:
				continue
			if not relaxed and h < min_height:
				continue
			pos.y = h
			var prop: WorldProp = WorldProp.new()
			prop.setup_object(data, kind)
			prop.prop_destroyed.connect(_on_prop_destroyed)
			add_child(prop)
			prop.global_position = pos
			placed += 1


# ---------- 区域内容流式生成（worldgen.region_content 数据驱动：城市建筑 / 乡村农田 / 森林植被） ----------

func _get_region_content_cfg() -> Dictionary:
	if not _region_content_cfg.is_empty():
		return _region_content_cfg
	var v = DataRegistry.get_data("worldgen", "worldgen.region_content")
	if v is Dictionary:
		_region_content_cfg = v
	return _region_content_cfg


func _region_hash01(gx: int, gz: int, salt: int) -> float:
	## 确定性格点哈希 0..1（与区块生成顺序无关）
	var h: int = (gx * 73856093) ^ (gz * 19349663) ^ ((terrain_world.world_seed + salt) * 83492791)
	h = h & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0


func _region_cell_pos(gx: int, gz: int, cell: float, salt: int, jitter_ratio: float) -> Vector2:
	## 格点中心 + 确定性抖动
	var cx: float = (float(gx) + 0.5) * cell
	var cz: float = (float(gz) + 0.5) * cell
	var jx: float = (_region_hash01(gx, gz, salt + 1) - 0.5) * 2.0 * jitter_ratio * cell
	var jz: float = (_region_hash01(gx, gz, salt + 2) - 0.5) * 2.0 * jitter_ratio * cell
	return Vector2(cx + jx, cz + jz)


func _region_pick_weighted_id(entries: Array, roll: float) -> String:
	var total: float = 0.0
	for entry in entries:
		if entry is Dictionary:
			total += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return ""
	var r: float = clampf(roll, 0.0, 0.999999) * total
	var acc: float = 0.0
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var w: float = maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
		acc += w
		if r < acc:
			return str((entry as Dictionary).get("id", ""))
	return ""


func _update_region_content(delta: float) -> void:
	if not _region_content_enabled or terrain_world == null or player == null or map_grid == null:
		return
	_region_content_timer -= delta
	if _region_content_timer > 0.0:
		return
	_region_content_timer = 0.05
	var cfg: Dictionary = _get_region_content_cfg()
	if cfg.is_empty() or not bool(cfg.get("enabled", true)):
		return
	var radius: int = maxi(int(cfg.get("active_radius_chunks", 2)), 0)
	var center: Vector2i = terrain_world._chunk_coords_at(player.global_position.x, player.global_position.z)
	var max_chunk: Vector2i = terrain_world.get_max_chunk_coords()
	var pending: Array[Vector2i] = []
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var coords: Vector2i = center + Vector2i(dx, dz)
			if terrain_world.has_bounds() and (coords.x < 0 or coords.y < 0 or coords.x > max_chunk.x or coords.y > max_chunk.y):
				continue
			if _world_flags.has("region_done:%d,%d" % [coords.x, coords.y]):
				continue
			if terrain_world.get_chunk(coords) == null:
				continue
			pending.append(coords)
	if pending.is_empty():
		return
	pending.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - center).length_squared() < (b - center).length_squared())
	var start_us: int = Time.get_ticks_usec()
	var budget_us: int = maxi(int(cfg.get("frame_budget_usec", 3500)), 500)
	var made: int = 0
	for coords in pending:
		_generate_region_chunk_content(coords, cfg)
		_world_flags["region_done:%d,%d" % [coords.x, coords.y]] = true
		made += 1
		if Time.get_ticks_usec() - start_us >= budget_us:
			break
	if made > 0:
		if not terrain_world._pending_paint.is_empty():
			terrain_world.flush_paint_edits()
		_world_live_save_debounce = 3.0


func _generate_region_chunk_content(coords: Vector2i, cfg: Dictionary) -> void:
	## 为单个 32m 地形区块生成区域内容（位置由世界种子+格点哈希确定，跨区块不重复；按区块边界归属）
	# 先认领全图模拟中该区块的作物数据（若后台已模拟：继承发芽/生长/埋种状态；尚无数据则现场生成）
	var sim_claim: Dictionary = {}
	var using_sim_crops: bool = false
	if map_crop_sim != null:
		sim_claim = map_crop_sim.claim_chunk_for_render(coords)
		using_sim_crops = bool(sim_claim.get("claimed", false))
	var sim_records_by_key: Dictionary = {}
	if using_sim_crops:
		var claim_recs_v = sim_claim.get("records", [])
		if claim_recs_v is Array:
			for rec_v in (claim_recs_v as Array):
				if rec_v is Dictionary:
					var rec: Dictionary = rec_v
					var key: Vector2i = Vector2i(
						int(round(float(rec.get("x", 0.0)) * 100.0)),
						int(round(float(rec.get("z", 0.0)) * 100.0)))
					sim_records_by_key[key] = rec
	var cs: int = TerrainWorld.CHUNK_SIZE
	var base_x: int = coords.x * cs
	var base_z: int = coords.y * cs
	var min_x: float = float(base_x)
	var min_z: float = float(base_z)
	var max_x: float = float(base_x + cs)
	var max_z: float = float(base_z + cs)
	var base_off: int = int(cfg.get("seed_offset", 3301))

	# ① 城市：密集房屋/市场/水井
	var city_v = cfg.get("city", {})
	if city_v is Dictionary and bool((city_v as Dictionary).get("enabled", true)):
		var city: Dictionary = city_v
		var cell: float = maxf(float(city.get("cell_size", 9.0)), 2.0)
		var density: float = clampf(float(city.get("density", 0.55)), 0.0, 1.0)
		var b_v = city.get("buildings", [])
		var buildings: Array = b_v if b_v is Array else []
		if density > 0.0 and not buildings.is_empty():
			var salt: int = base_off + 101
			var gx0: int = int(floor(min_x / cell)) - 1
			var gx1: int = int(floor((max_x - 0.001) / cell)) + 1
			var gz0: int = int(floor(min_z / cell)) - 1
			var gz1: int = int(floor((max_z - 0.001) / cell)) + 1
			for gz in range(gz0, gz1 + 1):
				for gx in range(gx0, gx1 + 1):
					var p: Vector2 = _region_cell_pos(gx, gz, cell, salt, 0.32)
					if p.x < min_x or p.x >= max_x or p.y < min_z or p.y >= max_z:
						continue
					if not terrain_world.is_inside_bounds(p.x, p.y):
						continue
					if _region_hash01(gx, gz, salt + 3) > density:
						continue
					if terrain_world.get_region_at(p.x, p.y) != "city":
						continue
					if _is_road_cell(Vector3(p.x, 0.0, p.y)):
						continue
					var h: float = terrain_world.get_height(p.x, p.y)
					if h < TerrainWorld.SEA_LEVEL + 0.35:
						continue
					var bid: String = _region_pick_weighted_id(buildings, _region_hash01(gx, gz, salt + 4))
					if bid.is_empty():
						continue
					var bdata_v = DataRegistry.get_building(bid)
					if not (bdata_v is Dictionary) or (bdata_v as Dictionary).is_empty():
						continue
					var bdata: Dictionary = bdata_v as Dictionary
					var yaw: float = float(int(_region_hash01(gx, gz, salt + 5) * 4.0)) * PI * 0.5
					var bpos: Vector3 = Vector3(p.x, h + 0.2, p.y)
					if not _can_place_at(bpos, bdata, yaw):
						continue
					var on_road: bool = false
					for c_v in building_cells_for(bpos, bdata, yaw):
						if _road_cells.has(c_v):
							on_road = true
							break
					if on_road:
						continue
					_spawn_building_entity(bdata, bpos, yaw)

	# ② 乡村：农舍/谷仓等 + 成片农田作物
	var village_v = cfg.get("village", {})
	if village_v is Dictionary and bool((village_v as Dictionary).get("enabled", true)):
		var village: Dictionary = village_v
		var bcell: float = maxf(float(village.get("building_cell_size", 18.0)), 4.0)
		var bchance: float = clampf(float(village.get("building_chance", 0.42)), 0.0, 1.0)
		var vb_v = village.get("buildings", [])
		var vbuildings: Array = vb_v if vb_v is Array else []
		if bchance > 0.0 and not vbuildings.is_empty():
			var bsalt: int = base_off + 201
			var gx0: int = int(floor(min_x / bcell)) - 1
			var gx1: int = int(floor((max_x - 0.001) / bcell)) + 1
			var gz0: int = int(floor(min_z / bcell)) - 1
			var gz1: int = int(floor((max_z - 0.001) / bcell)) + 1
			for gz in range(gz0, gz1 + 1):
				for gx in range(gx0, gx1 + 1):
					var p: Vector2 = _region_cell_pos(gx, gz, bcell, bsalt, 0.32)
					if p.x < min_x or p.x >= max_x or p.y < min_z or p.y >= max_z:
						continue
					if not terrain_world.is_inside_bounds(p.x, p.y):
						continue
					if _region_hash01(gx, gz, bsalt + 3) > bchance:
						continue
					if terrain_world.get_region_at(p.x, p.y) != "village":
						continue
					if _is_road_cell(Vector3(p.x, 0.0, p.y)):
						continue
					var h: float = terrain_world.get_height(p.x, p.y)
					if h < TerrainWorld.SEA_LEVEL + 0.45:
						continue
					var bid: String = _region_pick_weighted_id(vbuildings, _region_hash01(gx, gz, bsalt + 4))
					if bid.is_empty():
						continue
					var bdata_v = DataRegistry.get_building(bid)
					if not (bdata_v is Dictionary) or (bdata_v as Dictionary).is_empty():
						continue
					var bdata: Dictionary = bdata_v as Dictionary
					var yaw: float = float(int(_region_hash01(gx, gz, bsalt + 5) * 4.0)) * PI * 0.5
					var bpos: Vector3 = Vector3(p.x, h + 0.2, p.y)
					if not _can_place_at(bpos, bdata, yaw):
						continue
					var on_road: bool = false
					for c_v in building_cells_for(bpos, bdata, yaw):
						if _road_cells.has(c_v):
							on_road = true
							break
					if on_road:
						continue
					_spawn_building_entity(bdata, bpos, yaw)
		var fcell: float = maxf(float(village.get("field_cell_size", 13.0)), 4.0)
		var fdensity: float = clampf(float(village.get("field_density", 0.42)), 0.0, 1.0)
		var patch_n: int = clampi(int(village.get("patch_size", 3)), 1, 8)
		var crop_spacing: float = maxf(float(village.get("crop_spacing", 1.8)), 0.8)
		var crop_ids_v = village.get("crop_ids", [])
		var crop_ids: Array = crop_ids_v if crop_ids_v is Array else []
		var field_paint: String = str(village.get("field_paint", "dirt"))
		if fdensity > 0.0 and not crop_ids.is_empty():
			var half: float = float(patch_n - 1) * crop_spacing * 0.5
			var fsalt: int = base_off + 301
			var gx0: int = int(floor(min_x / fcell)) - 1
			var gx1: int = int(floor((max_x - 0.001) / fcell)) + 1
			var gz0: int = int(floor(min_z / fcell)) - 1
			var gz1: int = int(floor((max_z - 0.001) / fcell)) + 1
			for gz in range(gz0, gz1 + 1):
				for gx in range(gx0, gx1 + 1):
					var p: Vector2 = _region_cell_pos(gx, gz, fcell, fsalt, 0.28)
					# 整片农田必须完整落在一个区块内（避免跨区块裁剪/重复）
					if p.x - half < min_x or p.x + half >= max_x or p.y - half < min_z or p.y + half >= max_z:
						continue
					if not terrain_world.is_inside_bounds(p.x - half, p.y - half) or not terrain_world.is_inside_bounds(p.x + half, p.y + half):
						continue
					if _region_hash01(gx, gz, fsalt + 3) > fdensity:
						continue
					if terrain_world.get_region_at(p.x, p.y) != "village":
						continue
					if _is_road_cell(Vector3(p.x, 0.0, p.y)):
						continue
					var hcenter: float = terrain_world.get_height(p.x, p.y)
					if hcenter < TerrainWorld.SEA_LEVEL + 0.55:
						continue
					var cid: String = _region_pick_weighted_id(crop_ids, _region_hash01(gx, gz, fsalt + 4))
					if cid.is_empty():
						continue
					var plant_v = DataRegistry.get_data("plants", cid)
					if not (plant_v is Dictionary) or (plant_v as Dictionary).is_empty():
						continue
					var plant: Dictionary = plant_v as Dictionary
					var field_ok: bool = false
					for iz in patch_n:
						for ix in patch_n:
							var cx: float = p.x + (float(ix) - float(patch_n - 1) * 0.5) * crop_spacing
							var cz: float = p.y + (float(iz) - float(patch_n - 1) * 0.5) * crop_spacing
							if not terrain_world.is_inside_bounds(cx, cz):
								continue
							if _is_road_cell(Vector3(cx, 0.0, cz)):
								continue
							if terrain_world.get_region_at(cx, cz) != "village":
								continue
							if map_grid.is_occupied(map_grid.world_to_cell(Vector3(cx, 0.0, cz))):
								continue
							var hc: float = terrain_world.get_height(cx, cz)
							if hc < TerrainWorld.SEA_LEVEL + 0.45:
								continue
							var crop: WorldProp = null
							if using_sim_crops:
								var rec_key: Vector2i = Vector2i(int(round(cx * 100.0)), int(round(cz * 100.0)))
								if not sim_records_by_key.has(rec_key):
									continue
								crop = _spawn_crop_from_sim_record(sim_records_by_key[rec_key] as Dictionary, Vector3(cx, hc, cz), true)
								sim_records_by_key.erase(rec_key)
							else:
								crop = WorldProp.new()
								crop.setup_plant(plant)
								crop.is_planted = true
								crop.planted_in_plot = true
								crop.germinated = true
								crop.buried_seed = false
								crop.germ_timer = 0.0
								crop.growth_progress = crop.growth_time
								crop.is_mature = true
								crop._stage_index = crop.current_stage()
								crop.map_grid = map_grid
								crop.cell_temperature = cell_temperature
								crop.prop_destroyed.connect(_on_prop_destroyed)
								add_child(crop)
								crop.global_position = Vector3(cx, hc, cz)
								crop._refresh_crop_visual()
							field_ok = crop != null or field_ok
					if field_ok and not field_paint.is_empty():
						for dz in range(-3, 4):
							for dx in range(-3, 4):
								var fpx: float = p.x + float(dx)
								var fpz: float = p.y + float(dz)
								if not terrain_world.is_inside_bounds(fpx, fpz):
									continue
								if _road_cells.has(Vector2i(int(round(fpx)), int(round(fpz)))):
									continue
								terrain_world.set_paint_at(fpx, fpz, field_paint, false)

	# 认领到的剩余作物记录（未被上面网格循环匹配到的合法位置）同样实例化，保证整图作物不丢失
	if using_sim_crops and not sim_records_by_key.is_empty():
		for rec_v in sim_records_by_key.values():
			if not (rec_v is Dictionary):
				continue
			var rec2: Dictionary = rec_v as Dictionary
			var rx: float = float(rec2.get("x", 0.0))
			var rz: float = float(rec2.get("z", 0.0))
			if not terrain_world.is_inside_bounds(rx, rz) or terrain_world.get_region_at(rx, rz) != "village":
				continue
			var rh: float = terrain_world.get_height(rx, rz)
			if rh < TerrainWorld.SEA_LEVEL + 0.45:
				continue
			if _is_road_cell(Vector3(rx, 0.0, rz)) or map_grid.is_occupied(map_grid.world_to_cell(Vector3(rx, 0.0, rz))):
				continue
			_spawn_crop_from_sim_record(rec2, Vector3(rx, rh, rz), true)

	# ③ 森林：野外森林因子区域密集树木 + 林下灌木/草药
	var forest_v = cfg.get("forest", {})
	if forest_v is Dictionary and bool((forest_v as Dictionary).get("enabled", true)):
		var forest: Dictionary = forest_v
		var cell: float = maxf(float(forest.get("cell_size", 5.0)), 2.0)
		var density: float = clampf(float(forest.get("density", 0.55)), 0.0, 1.0)
		var tree_v = forest.get("tree_ids", [])
		var trees: Array = tree_v if tree_v is Array else []
		var under_chance: float = clampf(float(forest.get("understory_chance", 0.14)), 0.0, 1.0)
		var under_v = forest.get("understory_ids", [])
		var understory: Array = under_v if under_v is Array else []
		var min_h: float = TerrainWorld.SEA_LEVEL + float(forest.get("min_height_above_sea", 0.8))
		var salt: int = base_off + 401
		var gx0: int = int(floor(min_x / cell)) - 1
		var gx1: int = int(floor((max_x - 0.001) / cell)) + 1
		var gz0: int = int(floor(min_z / cell)) - 1
		var gz1: int = int(floor((max_z - 0.001) / cell)) + 1
		for gz in range(gz0, gz1 + 1):
			for gx in range(gx0, gx1 + 1):
				var p: Vector2 = _region_cell_pos(gx, gz, cell, salt, 0.38)
				if p.x < min_x or p.x >= max_x or p.y < min_z or p.y >= max_z:
					continue
				if not terrain_world.is_inside_bounds(p.x, p.y):
					continue
				var h: float = terrain_world.get_height(p.x, p.y)
				if h < min_h:
					continue
				var ff: float = terrain_world.get_forest_factor_at(p.x, p.y)
				if ff <= 0.02:
					continue
				if _is_road_cell(Vector3(p.x, 0.0, p.y)) or map_grid.is_occupied(map_grid.world_to_cell(Vector3(p.x, 0.0, p.y))):
					continue
				var tree_pool: Array = trees
				var ft: String = terrain_world.get_terrain_feature_at(p.x, p.y)
				if not ft.is_empty():
					var ft_cfg: Dictionary = terrain_world.get_feature_type_config(ft)
					var ft_trees_v = ft_cfg.get("trees", [])
					if ft_trees_v is Array and not (ft_trees_v as Array).is_empty():
						tree_pool = ft_trees_v
				if not tree_pool.is_empty() and _region_hash01(gx, gz, salt + 3) < density * ff:
					var oid: String = _region_pick_weighted_id(tree_pool, _region_hash01(gx, gz, salt + 4))
					if oid.is_empty():
						continue
					var obj_v = DataRegistry.get_data("objects", oid)
					if not (obj_v is Dictionary) or (obj_v as Dictionary).is_empty():
						continue
					var prop: WorldProp = WorldProp.new()
					prop.setup_object(obj_v as Dictionary, WorldProp.Kind.TREE)
					prop.prop_destroyed.connect(_on_prop_destroyed)
					add_child(prop)
					prop.global_position = Vector3(p.x, h, p.y)
					prop.rotation.y = _region_hash01(gx, gz, salt + 5) * TAU
				elif not understory.is_empty() and _region_hash01(gx, gz, salt + 6) < under_chance:
					var uid: String = _region_pick_weighted_id(understory, _region_hash01(gx, gz, salt + 7))
					if uid.is_empty():
						continue
					var uobj_v = DataRegistry.get_data("objects", uid)
					if not (uobj_v is Dictionary) or (uobj_v as Dictionary).is_empty():
						continue
					var uprop: WorldProp = WorldProp.new()
					uprop.setup_object(uobj_v as Dictionary, WorldProp.Kind.HERB)
					uprop.prop_destroyed.connect(_on_prop_destroyed)
					add_child(uprop)
					uprop.global_position = Vector3(p.x, h, p.y)


# ---------- 场景互动（F）：探测/黄色光边/F 提示/执行；储物箱面板 ----------

func _interaction_cfg_get() -> Dictionary:
	if _interaction_cfg.is_empty():
		var v = DataRegistry.get_data("worldgen", "worldgen.interaction")
		if v is Dictionary:
			_interaction_cfg = v
	return _interaction_cfg


func _build_interaction_prompt() -> void:
	_interact_prompt = Label3D.new()
	_interact_prompt.name = "InteractPrompt"
	_interact_prompt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_interact_prompt.font_size = 30
	_interact_prompt.outline_size = 9
	_interact_prompt.modulate = Color(1.0, 0.88, 0.28, 1.0)
	_interact_prompt.outline_modulate = Color(0.08, 0.06, 0.02, 0.92)
	_interact_prompt.no_depth_test = true
	_interact_prompt.pixel_size = 0.005
	_interact_prompt.visible = false
	add_child(_interact_prompt)


func _target_interact_prompt_key(node: Node3D) -> String:
	if node is WorldProp:
		return (node as WorldProp).get_interact_prompt_key()
	if node is BuildingProp:
		return (node as BuildingProp).get_interact_prompt_key()
	if node is CampfireProp:
		if not DataRegistry.get_station_recipe_types((node as CampfireProp).building_data).is_empty():
			return "game.interact.craft"
	return ""


func _target_interact_height(node: Node3D) -> float:
	if node is WorldProp:
		return (node as WorldProp).get_interact_height()
	if node is BuildingProp:
		return (node as BuildingProp).get_interact_height()
	return 1.5


func _target_interact_focus_pos(node: Node3D) -> Vector3:
	## 朝向/视线判定焦点：目标互动锚点 + 中等高度（门/柜/站台本体）
	var anchor: Vector3 = _target_interact_world_pos(node)
	var fh: float = clampf(_target_interact_height(node) * 0.45, 0.35, 1.3)
	return anchor + Vector3(0.0, fh, 0.0)


func _can_face_interact_target(node: Node3D) -> bool:
	## 互动需角色面朝目标：第三人称用角色朝向水平夹角；第一人称用相机朝向夹角（目标须在可见视角内）
	if player == null or node == null:
		return false
	var cfg: Dictionary = _interaction_cfg_get()
	var focus: Vector3 = _target_interact_focus_pos(node)
	if player.is_first_person:
		var cam: Camera3D = player.get_camera()
		if cam == null:
			return false
		var to_cam: Vector3 = focus - cam.global_position
		if to_cam.length_squared() < 0.0001:
			return true
		var fwd_cam: Vector3 = -cam.global_transform.basis.z
		return fwd_cam.dot(to_cam.normalized()) >= float(cfg.get("first_person_facing_min_dot", 0.45))
	var to_target: Vector3 = focus - player.global_position
	to_target.y = 0.0
	if to_target.length_squared() < 0.0001:
		return true
	var fwd: Vector3 = -player.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return false
	return fwd.normalized().dot(to_target.normalized()) >= float(cfg.get("facing_min_dot", 0.35))


func _target_interact_world_pos(node: Node3D) -> Vector3:
	if node is BuildingProp:
		return (node as BuildingProp).get_interact_world_position()
	return node.global_position


func _position_interact_prompt(target: Node3D) -> void:
	## 提示锚定在目标（单位/建筑/物件）世界位置；第一人称把高度调到视角区域，但位置不跟随角色视角移动
	if _interact_prompt == null or target == null:
		return
	var anchor: Vector3 = _target_interact_world_pos(target)
	if player != null and player.is_first_person:
		## 水平位置锚定目标；仅垂直高度按相机视线方向投到目标水平距离处（保持落在视角区域，不随视角平移）
		var cfg: Dictionary = _interaction_cfg_get()
		var prompt_y: float = anchor.y + 1.62 - float(cfg.get("first_person_prompt_down", 0.22))
		var cam: Camera3D = player.get_camera()
		if cam != null:
			var horiz: Vector3 = Vector3(anchor.x - cam.global_position.x, 0.0, anchor.z - cam.global_position.z)
			var horiz_dist: float = horiz.length()
			var fwd: Vector3 = -cam.global_transform.basis.z
			var fwd_horiz: float = Vector2(fwd.x, fwd.z).length()
			prompt_y = cam.global_position.y
			if fwd_horiz > 0.001 and horiz_dist > 0.001:
				prompt_y += fwd.y / fwd_horiz * horiz_dist
			prompt_y -= float(cfg.get("first_person_prompt_down", 0.22))
		_interact_prompt.global_position = Vector3(anchor.x, prompt_y, anchor.z)
		return
	_interact_prompt.global_position = anchor + Vector3(0.0, _interaction_height, 0.0)


func _update_interaction(delta: float) -> void:
	if _interact_prompt == null or player == null or terrain_world == null:
		return
	var ui_blocked: bool = edit_mode or build_mode or _panels_open() or _placement_active or _held_place_active
	if ui_blocked or player.hp <= 0.0:
		if _interaction_target != null:
			_clear_interaction_target()
		_interact_prompt.visible = false
		return
	_interaction_timer -= delta
	if _interaction_timer <= 0.0 or (_interaction_target != null and not is_instance_valid(_interaction_target)):
		_interaction_timer = maxf(float(_interaction_cfg_get().get("probe_interval", 0.08)), 0.02)
		_probe_interaction_target()
	if _interaction_target == null or not is_instance_valid(_interaction_target):
		_interact_prompt.visible = false
		return
	if not _can_face_interact_target(_interaction_target):
		_clear_interaction_target()
		_interact_prompt.visible = false
		return
	var prompt_key: String = _target_interact_prompt_key(_interaction_target)
	if prompt_key.is_empty():
		_clear_interaction_target()
		return
	if prompt_key != _interaction_prompt_key:
		_interaction_prompt_key = prompt_key
		_interaction_height = _target_interact_height(_interaction_target)
		_interact_prompt.text = I18nManager.t("game.interact.prompt", {"action": I18nManager.t(prompt_key)})
	# 光标悬停/无地面命中可能清掉高亮；靠近互动目标时每帧确保黄色光边仍在
	if _outline_target != _interaction_target or _outline_color_kind != "interact":
		_apply_target_highlight(_interaction_target, "interact")
	_position_interact_prompt(_interaction_target)
	_interact_prompt.visible = true


func _probe_interaction_target() -> void:
	var range_m: float = float(_interaction_cfg_get().get("range_m", 2.6))
	var best_d2: float = range_m * range_m
	var best: Node3D = null
	var ppos: Vector3 = player.global_position
	for node in get_tree().get_nodes_in_group("interactables"):
		if not (node is Node3D) or (node as Node3D).is_queued_for_deletion():
			continue
		if node is WorldProp and (node as WorldProp).destroyed:
			continue
		if _target_interact_prompt_key(node as Node3D).is_empty():
			continue
		if not _can_face_interact_target(node as Node3D):
			continue
		var d2: float = _flat_distance_squared(_target_interact_world_pos(node as Node3D), ppos)
		if d2 <= best_d2:
			best_d2 = d2
			best = node as Node3D
	if best == _interaction_target:
		return
	_clear_interaction_target()
	if best != null:
		_interaction_target = best
		_interaction_prompt_key = _target_interact_prompt_key(best)
		_interaction_height = _target_interact_height(best)
		_interact_prompt.text = I18nManager.t("game.interact.prompt", {"action": I18nManager.t(_interaction_prompt_key)})
		_position_interact_prompt(best)
		_interact_prompt.visible = true
		_apply_target_highlight(best, "interact")


func _clear_interaction_target() -> void:
	if _outline_color_kind == "interact":
		_clear_target_highlight()
	_interaction_target = null
	_interaction_prompt_key = ""
	if _interact_prompt != null:
		_interact_prompt.visible = false


func _perform_interaction(secondary: bool = false) -> bool:
	## F（主）/右键（secondary）：制作站建筑=F 制作面板；可进入制作站右键=开关门；其余为宝箱/储物/门
	if player == null or _panels_open():
		return false
	if _interaction_target == null or not is_instance_valid(_interaction_target):
		_probe_interaction_target()
	if _interaction_target == null or not is_instance_valid(_interaction_target):
		return false
	if not _can_face_interact_target(_interaction_target):
		return false
	if _interaction_target is WorldProp:
		var wp: WorldProp = _interaction_target as WorldProp
		if wp.kind == WorldProp.Kind.CHEST:
			_clear_interaction_target()
			_open_chest(wp)
			return true
	elif _interaction_target is CampfireProp:
		var fire: CampfireProp = _interaction_target as CampfireProp
		var fire_data: Dictionary = fire.building_data
		_clear_interaction_target()
		_open_station_crafting(fire_data)
		return true
	elif _interaction_target is BuildingProp:
		var bp: BuildingProp = _interaction_target as BuildingProp
		var station_types: Array = DataRegistry.get_station_recipe_types(bp.building_data)
		if not station_types.is_empty():
			if secondary and bp.is_enterable():
				bp.toggle_door()
				_world_live_save_debounce = 3.0
				AudioManager.play_sfx("ui_click")
				_interaction_prompt_key = bp.get_interact_prompt_key()
				_interact_prompt.text = I18nManager.t("game.interact.prompt", {"action": I18nManager.t(_interaction_prompt_key)})
				return true
			_clear_interaction_target()
			_open_station_crafting(bp.building_data)
			return true
		if bp.is_enterable() and bp.is_storage() and bp.is_player_inside_interior():
			_clear_interaction_target()
			_open_storage_chest(bp)
			return true
		if bp.has_usable_door():
			bp.toggle_door()
			_world_live_save_debounce = 3.0
			_interaction_prompt_key = bp.get_interact_prompt_key()
			_interact_prompt.text = I18nManager.t("game.interact.prompt", {"action": I18nManager.t(_interaction_prompt_key)})
			AudioManager.play_sfx("ui_click")
			return true
		if bp.is_storage():
			_clear_interaction_target()
			_open_storage_chest(bp)
			return true
	return false


func _open_chest(prop: WorldProp) -> void:
	## F 打开宝箱：按固定/随机掉落入包并移除（不再通过攻击）
	if not is_instance_valid(prop) or prop.kind != WorldProp.Kind.CHEST or prop.destroyed:
		return
	_on_prop_destroyed(prop)


func _is_storage_open() -> bool:
	return _storage_open_prop != null and inventory_ui != null and inventory_ui.has_storage_open()


func _on_storage_changed() -> void:
	_world_live_save_debounce = 3.0


func _open_storage_chest(bp: BuildingProp) -> void:
	## F 打开储物箱：由 InventoryUI3D 在背包上方显示储物面板并同时打开背包，共享统一拖拽
	if bp == null or not is_instance_valid(bp) or not bp.is_storage() or inventory_ui == null:
		return
	# 已通过装备面板打开背包时保留装备面板，储物箱与背包/装备/快捷栏可同时拖拽
	var keep_equipment: bool = equipment_ui != null and equipment_ui.is_open() \
		and inventory_ui.is_open()
	if not keep_equipment:
		_close_all_panels()
	var slots: int = int(bp.building_data.get("storage_slots", 0))
	if bp.storage_items.size() != slots:
		bp.storage_items.resize(slots)
		bp.storage_items.fill(null)
	_storage_open_prop = bp
	inventory_ui.open_storage(bp.storage_items,
		I18nManager.data_display_name(bp.building_data, "game.interact.storage_title"), slots)
	player.input_enabled = false
	_refresh_held_place_ghost()


func _close_storage() -> void:
	## 关闭储物箱（连带收起同一拖拽会话的背包/装备面板）
	if inventory_ui != null and inventory_ui.is_open():
		inventory_ui.close()
	if equipment_ui != null and equipment_ui.is_open():
		equipment_ui.close()
	if _storage_open_prop != null:
		_storage_open_prop = null
		_world_live_save_debounce = 3.0
	if player != null:
		player.input_enabled = not (edit_mode or build_mode or _panels_open())
		_refresh_held_place_ghost()


func _on_prop_destroyed(prop: WorldProp) -> void:
	## 采集物破坏：掉落入包；HERB 采空后按 respawn_days 重生，树/石 transform_to 变树桩
	if prop.kind == WorldProp.Kind.CROP:
		return	# 作物走收获流程
	_world_live_save_debounce = 3.0
	var drops: Array = prop.get_drops()
	if prop.kind == WorldProp.Kind.CHEST:
		# 宝箱：有 fixed_loot（降临点补给箱等）直接用固定内容；否则按 loot 配置现开随机内容（1~5 种，总价值匹配宝箱等级）
		var fixed_v = prop.object_data.get("fixed_loot", null)
		if fixed_v is Array and not (fixed_v as Array).is_empty():
			drops = (fixed_v as Array).duplicate(true)
		else:
			var rolled: Array = LootTable.roll_chest_loot(prop.object_data)
			if not rolled.is_empty():
				drops = rolled
	_apply_drops_to_player(drops)
	if prop.kind == WorldProp.Kind.HERB:
		var respawn_days: int = int(prop.object_data.get("respawn_days", 0))
		if respawn_days > 0 and time_system != null:
			prop.set_harvested()
			_herb_respawn_queue.append({"prop": prop, "day": time_system.get_day() + respawn_days})
			return
		_notify_support_removed(prop.global_position, 1.4)
		prop.queue_free()
		return
	var transform_to: String = str(prop.object_data.get("transform_to", ""))
	var pos: Vector3 = prop.global_position
	if transform_to != "":
		var stump_data: Dictionary = DataRegistry.get_data("objects", transform_to)
		if not stump_data.is_empty():
			var stump: WorldProp = WorldProp.new()
			stump.setup_object(stump_data, WorldProp.Kind.STUMP)
			stump.prop_destroyed.connect(_on_prop_destroyed)
			add_child(stump)
			stump.global_position = Vector3(pos.x, terrain_world.get_height(pos.x, pos.z), pos.z)
	_notify_support_removed(pos, 1.4)
	prop.queue_free()


func _apply_drops_to_player(drops: Array) -> void:
	## 掉落：幸运硬币提升概率；丰收徽章按概率让每条掉落额外判定一次（额外 +1 产出）
	var drop_mult: float = 1.0 + player.get_accessory_bonus("drop_rate")
	var extra_roll: bool = randf() < player.get_accessory_bonus("harvest_bonus")
	var rolls: int = 2 if extra_roll else 1
	for drop in drops:
		var gain: int = 0
		var chance: float = clampf(float(drop.get("chance", 1.0)) * drop_mult, 0.0, 1.0)
		for i in rolls:
			if randf() <= chance:
				gain += LootTable.roll_count(drop)
		if gain <= 0:
			continue
		var drop_id: String = str(drop.get("id", ""))
		player.add_item(drop_id, gain)
		var item_data = DataRegistry.get_item(drop_id)
		var item_name: String = I18nManager.data_display_name(item_data, drop_id) if item_data is Dictionary else drop_id
		_show_toast(I18nManager.t("game.item.gained", {"item": item_name, "count": gain}))


func _update_herb_respawns() -> void:
	## 可再生采集物：达到重生日恢复视觉与交互
	if _herb_respawn_queue.is_empty() or time_system == null:
		return
	var today: int = time_system.get_day()
	for i in range(_herb_respawn_queue.size() - 1, -1, -1):
		var entry: Dictionary = _herb_respawn_queue[i]
		if today < int(entry.get("day", 0)):
			continue
		var prop = entry.get("prop")
		if is_instance_valid(prop):
			(prop as WorldProp).respawn()
		_herb_respawn_queue.remove_at(i)


# ---------- Boss 召唤（内容体系 §13） ----------

func _try_summon_boss(item_id: String, world_pos: Vector3) -> bool:
	## 召唤物使用：条件校验 → 消耗 → 在点击点生成 Boss（锁场半径由 Boss 数据决定）
	if item_id.is_empty():
		return false
	var item_v = DataRegistry.get_item(item_id)
	if not (item_v is Dictionary):
		return false
	var boss_id: String = str((item_v as Dictionary).get("summon_boss", ""))
	if boss_id.is_empty():
		return false
	if player.global_position.distance_to(world_pos) > 15.0:
		_show_toast(I18nManager.t("game.summon.too_far"))
		return true
	var min_height: float = float((item_v as Dictionary).get("summon_min_height", -100.0))
	if terrain_world.get_height(world_pos.x, world_pos.z) < min_height:
		_show_toast(I18nManager.t("game.summon.altitude", {"height": "%.0f" % min_height}))
		return true
	if bool((item_v as Dictionary).get("summon_night_only", false)) \
			and (time_system == null or time_system.is_daytime()):
		_show_toast(I18nManager.t("game.summon.night_only"))
		return true
	var boss_v = DataRegistry.get_data("creatures", boss_id)
	if not (boss_v is Dictionary):
		return false
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and (npc as NPC3D).npc_id == boss_id:
			_show_toast(I18nManager.t("game.summon.boss_exists"))
			return true
	if not GameManager.is_creative():
		if player.get_item_count(item_id) < 1:
			return true
		player.consume_item(item_id, 1)
	var spawn_pos: Vector3 = world_pos
	spawn_pos.y = terrain_world.get_height(spawn_pos.x, spawn_pos.z) + 0.5
	var npc: NPC3D = spawn_system._spawn_creature(boss_v, 8.0, 12.0)
	if npc != null:
		npc.global_position = spawn_pos
		npc._boss_arena_center = spawn_pos
		npc._arena_initialized = true
		npc.is_first_kill = not _world_flags.has("boss_defeated:" + boss_id)
		_show_toast(I18nManager.t("game.summon.boss_arrived", {"name": I18nManager.data_display_name(boss_v as Dictionary, boss_id)}))
		AudioManager.play_sfx("levelup")
	return true


# ---------- 篝火烹饪（内容体系 §8.2） ----------

func _try_start_campfire_cook(fire: CampfireProp) -> bool:
	## 选中单食材 → 匹配 campfire 配方 → 扣料并开始烹饪
	if not _cooking_recipe.is_empty():
		return false
	var selected: Dictionary = player.get_hotbar_selected_item()
	var item_id: String = str(selected.get("id", ""))
	if item_id.is_empty():
		return false
	for recipe in DataRegistry.get_all("recipes"):
		if not (recipe is Dictionary) or str((recipe as Dictionary).get("recipe_type", "")) != "recipe_type.campfire":
			continue
		var materials: Array = (recipe as Dictionary).get("materials", [])
		if materials.size() != 1:
			continue
		var material: Dictionary = materials[0]
		if str(material.get("id", "")) != item_id:
			continue
		var need: int = int(material.get("count", 1))
		if not player.try_spend_stamina_action("cook_cost"):
			return false
		if not GameManager.is_creative():
			if player.inv.count_item(item_id) < need:
				return false
			player.consume_item(item_id, need)
		_cooking_recipe = recipe
		_cooking_campfire = fire
		_cooking_timer = float((recipe as Dictionary).get("craft_time", 4.0))
		_show_toast(I18nManager.t("game.cooking.started", {
			"name": I18nManager.data_display_name(recipe as Dictionary, "game.food"),
			"seconds": "%.0f" % _cooking_timer,
		}))
		return true
	return false


func _update_campfire_cooking(delta: float) -> void:
	## 烹饪计时；离开篝火 3.5m 或篝火消失则打断返还
	if _cooking_recipe.is_empty():
		return
	if _cooking_campfire == null or not is_instance_valid(_cooking_campfire) \
			or _cooking_campfire.global_position.distance_to(player.global_position) > 3.5:
		_refund_cooking()
		return
	_cooking_timer -= delta
	if _cooking_timer > 0.0:
		return
	var result: Dictionary = _cooking_recipe.get("result", {})
	player.add_item(str(result.get("id", "")), int(result.get("count", 1)))
	_show_toast(I18nManager.t("game.cooking.finished", {
		"name": I18nManager.data_display_name(_cooking_recipe, "game.food"),
		"count": int(result.get("count", 1)),
	}))
	AudioManager.play_sfx("levelup")
	_cooking_recipe = {}
	_cooking_campfire = null
	_cooking_timer = 0.0


func _refund_cooking() -> void:
	## 打断返还已扣材料
	if _cooking_recipe.is_empty():
		return
	for material in _cooking_recipe.get("materials", []):
		player.add_item(str(material.get("id", "")), int(material.get("count", 1)))
	_show_toast(I18nManager.t("game.cooking.interrupted"))
	_cooking_recipe = {}
	_cooking_campfire = null
	_cooking_timer = 0.0


# ---------- 建造与耕作（Phase 5） ----------

func _building_costs(building: Dictionary) -> Array:
	## 建造材料（兼容本体 material_cost 与农场 MOD 的 craft_cost）
	var costs: Array = building.get("material_cost", [])
	if costs.is_empty():
		costs = building.get("craft_cost", [])
	return costs


func building_cells_for(pos: Vector3, data: Dictionary, yaw: float) -> Array:
	## 建筑占用的网格单元（按朝向旋转后的矩形覆盖所有"格心落在矩形内"的格子）
	var foot: Vector2 = BuildingProp.footprint(data)
	var half_w: float = foot.x * 0.5
	var half_d: float = foot.y * 0.5
	var half_ext: Vector2 = _footprint_extents(data, yaw)
	var cells: Array = []
	var c: float = cos(yaw)
	var s: float = sin(yaw)
	var min_x: int = floori(pos.x - half_ext.x)
	var max_x: int = floori(pos.x + half_ext.x)
	var min_z: int = floori(pos.z - half_ext.y)
	var max_z: int = floori(pos.z + half_ext.y)
	for gx in range(min_x, max_x + 1):
		for gz in range(min_z, max_z + 1):
			var cx: float = float(gx) + 0.5
			var cz: float = float(gz) + 0.5
			var dx: float = cx - pos.x
			var dz: float = cz - pos.z
			# 旋转到建筑本地坐标判定（-yaw）
			var lx: float = dx * c + dz * s
			var lz: float = -dx * s + dz * c
			if absf(lx) <= half_w + 0.001 and absf(lz) <= half_d + 0.001:
				cells.append(Vector2i(gx, gz))
	if cells.is_empty():
		cells.append(map_grid.world_to_cell(pos) if map_grid != null else Vector2i.ZERO)
	return cells


func _footprint_height_samples(pos: Vector3, data: Dictionary, yaw: float) -> Array:
	## 建筑 footprint 高度采样：中心 + 四角 + 四边中点（检测真实坡度，避免仅采样格心漏掉角点陡坡）
	var ext: Vector2 = _footprint_extents(data, yaw)
	var pts: Array = [
		Vector2.ZERO,
		Vector2(-ext.x, -ext.y), Vector2(ext.x, -ext.y),
		Vector2(-ext.x, ext.y), Vector2(ext.x, ext.y),
		Vector2(0.0, -ext.y), Vector2(0.0, ext.y),
		Vector2(-ext.x, 0.0), Vector2(ext.x, 0.0),
	]
	var out: Array = []
	for pt in pts:
		out.append(terrain_world.get_height(pos.x + (pt as Vector2).x, pos.z + (pt as Vector2).y))
	return out


func _flatten_ground_for_building(pos: Vector3, building: Dictionary, yaw: float) -> float:
	## 建筑放置地面整平：采样占格与 footprint 角点高度取均值；高差不超过阈值时自动填平（含边缘过渡），返回落成高度
	var placement_v = _placement_cfg()
	var bcfg_v = placement_v.get("building", {})
	var bcfg: Dictionary = bcfg_v if bcfg_v is Dictionary else {}
	var cells: Array = building_cells_for(pos, building, yaw)
	var total: float = 0.0
	var count: int = 0
	var h_min: float = INF
	var h_max: float = -INF
	for cell in cells:
		var wp: Vector2 = map_grid.cell_center_2d(cell) if map_grid != null else Vector2(pos.x, pos.z)
		var h: float = terrain_world.get_height(wp.x, wp.y)
		total += h
		count += 1
		h_min = minf(h_min, h)
		h_max = maxf(h_max, h)
	for sh in _footprint_height_samples(pos, building, yaw):
		var hs: float = float(sh)
		total += hs
		count += 1
		h_min = minf(h_min, hs)
		h_max = maxf(h_max, hs)
	var target_y: float = total / float(maxi(count, 1)) if count > 0 else terrain_world.get_height(pos.x, pos.z)
	var min_diff: float = float(bcfg.get("flatten_min_diff", 0.05))
	var margin: float = float(bcfg.get("flatten_margin", 0.8))
	if count > 0 and h_max - h_min > min_diff:
		terrain_world.flatten_rect(Vector3(pos.x, 0.0, pos.z), BuildingProp.footprint(building), yaw, target_y, margin)
	return target_y


func _spawn_building_entity(building: Dictionary, pos: Vector3, yaw: float) -> Node3D:
	## 实体化建筑（不校验材料/上限）：调用方负责消耗与限制；生成前自动整平地面并登记网格占用
	var target_y: float = _flatten_ground_for_building(pos, building, yaw)
	pos.y = target_y
	var node: Node3D = null
	if str(building.get("id", "")) == "building.campfire":
		var fire: CampfireProp = CampfireProp.new()
		fire.destroyed.connect(_on_building_destroyed)
		add_child(fire)
		fire.global_position = pos
		fire.rotation.y = yaw
		node = fire
	else:
		var prop: BuildingProp = BuildingProp.new()
		prop.setup(building)
		prop.destroyed.connect(_on_building_destroyed)
		add_child(prop)
		prop.global_position = pos
		prop.rotation.y = yaw
		node = prop
	if map_grid != null:
		map_grid.occupy_cells(building_cells_for(pos, building, yaw), str(building.get("id", "")))
	return node


func try_place_building(building: Dictionary, pos: Vector3, yaw: float = 0.0) -> bool:
	## 数据驱动放置：材料校验 → 扣除 → 实体化（campfire 特例用 CampfireProp）；yaw 为绕 Y 轴朝向
	var costs: Array = _building_costs(building)
	if not GameManager.is_creative():
		if not player.has_materials(costs):
			_show_toast(I18nManager.t("game.building.materials_missing", {"costs": _format_costs(costs)}))
			return false
	var max_placed: int = int(building.get("max_placed", 99))
	var placed_count: int = _count_placed_buildings(str(building.get("id", "")))
	if max_placed > 0 and placed_count >= max_placed:
		_show_toast(I18nManager.t("game.building.limit", {"max": max_placed}))
		return false
	if player != null and not player.try_spend_stamina_action("build_cost"):
		return false
	if not GameManager.is_creative():
		player.consume_materials(costs)
	_spawn_building_entity(building, pos, yaw)
	_show_toast(I18nManager.t("game.building.built", {"name": I18nManager.data_display_name(building)}))
	_world_live_save_debounce = 3.0
	return true


func _format_costs(costs: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for cost in costs:
		var item: Dictionary = DataRegistry.get_item(str(cost.get("id", "")))
		parts.append("%s×%d" % [I18nManager.data_display_name(item, String(cost.get("id", ""))), int(cost.get("count", 1))])
	return " ".join(parts)


func _has_mine_tool_selected() -> bool:
	## 选中工具是否可拆除建筑（attack_types 含 mine）
	if player == null:
		return false
	var tool: Dictionary = player.get_selected_tool()
	for entry in tool.get("attack_types", []):
		if entry is Dictionary and str((entry as Dictionary).get("attack_type", "")) == "mine":
			return true
	return false


func _is_combat_item(item: Dictionary) -> bool:
	## 手持武器/工具：左键一律朝面前挥击；钓竿/盾牌/材料等保留点击交互
	var item_id: String = str(item.get("id", ""))
	if item_id.is_empty():
		return false
	if item_id.begins_with("tool.fishing_rod.") or item_id.begins_with("tool.rod.") or item_id.begins_with("tool.shield."):
		return false
	return item_id.begins_with("tool.") or str(item.get("category", "")) == "weapon"


func _notify_support_removed(pos: Vector3, radius: float = 2.0) -> void:
	## 支撑实体消失/被移除：墙面挂载物品脱墙，下一物理帧唤醒附近物品重新判定支撑
	if ground_physics != null:
		ground_physics.detach_wall_mounted(pos, radius)
		ground_physics.notify_region(pos, maxf(radius, 1.0))


func _on_building_destroyed(prop: Node3D) -> void:
	## 建筑拆除（§2.10）：普通建筑按 salvage 回收材料；可放置建筑（placeable）拆回可拾取物品小块
	var data: Dictionary = {}
	if prop is BuildingProp:
		data = (prop as BuildingProp).building_data
	elif prop is CampfireProp:
		data = (prop as CampfireProp).building_data
	if data.is_empty():
		prop.queue_free()
		return
	if _storage_open_prop == prop:
		_close_storage()
	var display_name: String = I18nManager.data_display_name(data, "game.building.name")
	var pos: Vector3 = prop.global_position
	var yaw: float = prop.rotation.y
	if map_grid != null:
		map_grid.free_cells(building_cells_for(pos, data, yaw))
	if str(data.get("id", "")) == "building.spawn_point" and player != null \
			and player.respawn_point.distance_to(pos) <= 2.0:
		player.respawn_point = Vector3.ZERO
		_show_toast(I18nManager.t("game.respawn.removed"))
	_drop_storage_contents(prop, pos)
	if bool(data.get("placeable", false)):
		var item_drop: Dictionary = data.duplicate(true)
		item_drop["quantity"] = 1
		_spawn_item_pickup(item_drop, pos)
		_show_toast(I18nManager.t("game.building.reclaimed", {"name": display_name}))
	else:
		var salvage_v = data.get("salvage", [])
		_apply_drops_to_player(salvage_v if salvage_v is Array else [])
		_show_toast(I18nManager.t("game.building.removed", {"name": display_name}))
	_notify_support_removed(pos, building_cells_for(pos, data, yaw).size() * 0.5 + 1.5)
	_world_live_save_debounce = 3.0
	prop.queue_free()


func _on_inventory_item_drop_requested(item: Dictionary) -> void:
	## 背包丢弃区拖入：与 Q 同一掉落逻辑（技能物品在 InventoryUI 已拒绝）
	_drop_dropped_item(item)


func _drop_selected_hotbar_item() -> void:
	## Q 丢弃当前快捷栏选中物品；技能物品由 Player3D.drop_hotbar_selected 拒绝并提示
	if player == null:
		return
	_drop_dropped_item(player.drop_hotbar_selected())


func _drop_dropped_item(item: Dictionary) -> void:
	## 丢弃物品落在角色朝向一侧、拾取半径之外（worldgen.item_drop）
	if item.is_empty() or player == null or terrain_world == null:
		return
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.item_drop")
	var cfg: Dictionary = cfg_v if cfg_v is Dictionary else {}
	var margin: float = maxf(float(cfg.get("distance_margin_m", 0.75)), 0.05)
	var height_offset: float = float(cfg.get("height_offset_m", 0.2))
	var facing: Vector3 = -player.global_transform.basis.z
	facing.y = 0.0
	if facing.length_squared() < 0.001:
		facing = Vector3.FORWARD
	facing = facing.normalized()
	var dist: float = player.get_pickup_radius() + margin
	var pos: Vector3 = player.global_position + facing * dist
	if terrain_world.has_bounds():
		pos = terrain_world.clamp_to_bounds(pos, 0.6)
	pos.y = terrain_world.get_height(pos.x, pos.z) + height_offset
	_spawn_item_pickup(item, pos)
	_world_live_save_debounce = 3.0


func _spawn_item_pickup(item: Dictionary, pos: Vector3, offset: Vector3 = Vector3.ZERO) -> ItemPickup:
	## 生成地面可拾取物品小块（靠近自动入包；随世界快照 pickups 持久化）
	var pickup: ItemPickup = ItemPickup.new()
	pickup.setup(item)
	add_child(pickup)
	pickup.global_position = pos + offset
	return pickup


func _on_request_item_drop(payload_v = null) -> void:
	## MOD 通用掉落请求（如新人类击杀触发晶核）：在指定位置生成地面物品小块
	if not (payload_v is Dictionary):
		return
	var payload: Dictionary = payload_v
	var item_id: String = str(payload.get("item_id", ""))
	if item_id.is_empty():
		return
	var item_v = DataRegistry.get_item(item_id)
	if not (item_v is Dictionary) or (item_v as Dictionary).is_empty():
		return
	var item: Dictionary = (item_v as Dictionary).duplicate(true)
	item["quantity"] = maxi(1, int(payload.get("count", 1)))
	var pos_v = payload.get("position", Vector3.ZERO)
	var pos: Vector3 = pos_v if pos_v is Vector3 else Vector3.ZERO
	var off_v = payload.get("offset", Vector3.ZERO)
	var offset: Vector3 = off_v if off_v is Vector3 else Vector3.ZERO
	if terrain_world != null:
		pos.y = terrain_world.get_height(pos.x, pos.z) + 0.15
	_spawn_item_pickup(item, pos, offset)
	_world_live_save_debounce = 3.0


func _drop_storage_contents(prop: Node3D, pos: Vector3) -> void:
	## 储物建筑被拆/回收时把箱内物品逐个掉成可拾取小块，避免物品丢失
	if not (prop is BuildingProp):
		return
	var storage: Array = (prop as BuildingProp).storage_items
	if storage.is_empty():
		return
	var dropped: int = 0
	for i in storage.size():
		var slot = storage[i]
		if not (slot is Dictionary) or (slot as Dictionary).is_empty():
			continue
		var angle: float = TAU * float(dropped) / float(maxi(storage.size(), 1))
		var off: Vector3 = Vector3(cos(angle), 0.0, sin(angle)) * 0.45
		_spawn_item_pickup((slot as Dictionary).duplicate(true), pos, off)
		storage[i] = null
		dropped += 1


func _on_placed_item_destroyed(prop: Node3D) -> void:
	## 可放置物品（火把等）被采集攻击拆下：生成物品小块，靠近自动拾取
	if not (prop is PlacedItemProp) or not is_instance_valid(prop):
		return
	var data: Dictionary = (prop as PlacedItemProp).item_data.duplicate(true)
	data["quantity"] = 1
	var pos: Vector3 = prop.global_position
	_spawn_item_pickup(data, pos)
	_show_toast(I18nManager.t("game.building.reclaimed", {"name": I18nManager.data_display_name(data, "?")}))
	_notify_support_removed(pos, 1.2)
	_world_live_save_debounce = 3.0
	prop.queue_free()


func create_farm_plot(pos: Vector3) -> WorldProp:
	var plot: WorldProp = WorldProp.new()
	plot.setup_object({"id": "farm.plot", "name": "耕地"}, WorldProp.Kind.PLOT)
	plot.map_grid = map_grid
	plot.cell_temperature = cell_temperature
	add_child(plot)
	plot.global_position = Vector3(pos.x, terrain_world.get_height(pos.x, pos.z), pos.z)
	_world_live_save_debounce = 3.0
	return plot


func try_plant_seed(plot: WorldProp, seed_item: String) -> bool:
	## 播种：背包扣种子 → 作物数据（plants 按 seed_item 匹配）
	for plant in DataRegistry.get_all("plants"):
		if str(plant.get("seed_item", "")) == seed_item:
			if not player.try_spend_stamina_action("plant_seed_cost"):
				return false
			if not GameManager.is_creative() and not player.consume_item(seed_item, 1):
				return false
			if plot.map_grid == null:
				plot.map_grid = map_grid
			if plot.cell_temperature == null:
				plot.cell_temperature = cell_temperature
			plot.plant_crop(plant)
			_show_toast(I18nManager.t("game.farm.planted", {"name": I18nManager.data_display_name(plant)}))
			_world_live_save_debounce = 3.0
			return true
	_show_toast(I18nManager.t("game.farm.no_crop_data"))
	return false


func _spawn_crop_from_sim_record(rec: Dictionary, pos: Vector3, in_plot: bool = true) -> WorldProp:
	## 把后台分块模拟的作物数据记录实例化为可见 WorldProp 节点（玩家附近区块渲染与交互）
	var pid: String = str(rec.get("pid", ""))
	var plant_v = DataRegistry.get_data("plants", pid)
	if not (plant_v is Dictionary) or (plant_v as Dictionary).is_empty():
		return null
	var crop: WorldProp = WorldProp.new()
	crop.setup_plant(plant_v as Dictionary)
	crop.is_planted = true
	crop.planted_in_plot = in_plot
	crop.germinated = bool(rec.get("germinated", true))
	crop.buried_seed = bool(rec.get("buried", false))
	crop.germ_timer = float(rec.get("germ_timer", 0.0))
	crop.growth_progress = float(rec.get("growth", 0.0))
	crop.is_mature = bool(rec.get("mature", false))
	crop.hp = clampf(float(rec.get("hp", crop.max_hp)), 0.01, crop.max_hp)
	crop._temp_status = str(rec.get("ts", ""))
	crop._stage_index = crop.current_stage()
	crop.map_grid = map_grid
	crop.cell_temperature = cell_temperature
	crop.prop_destroyed.connect(_on_prop_destroyed)
	add_child(crop)
	crop.global_position = pos
	crop._refresh_crop_visual()
	crop._refresh_label()
	return crop


func _harvest_crop(prop: WorldProp) -> void:
	## 收获：发放当前阶段掉落；耕地作物恢复空置，地面种植/树木直接移除
	var crop_name: String = I18nManager.data_display_name(prop.plant_data, "game.crop")
	var stage_name: String = prop.current_stage_name()
	_apply_drops_to_player(prop.harvest_crop())
	_show_toast(I18nManager.t("game.farm.harvested_stage", {"name": crop_name, "stage": stage_name}))
	_world_live_save_debounce = 3.0
	var is_tree: bool = str(prop.plant_data.get("category", "")) == "tree"
	if not prop.planted_in_plot or is_tree:
		_notify_support_removed(prop.global_position, 1.2)
		prop.queue_free()
		return
	prop.kind = WorldProp.Kind.PLOT
	prop.setup_object({"id": "farm.plot", "name": "耕地"}, WorldProp.Kind.PLOT)
	prop.plant_data = {}
	prop.is_planted = false
	prop.is_mature = false
	prop.germinated = false
	prop.germ_timer = 0.0
	prop.buried_seed = false
	prop.growth_progress = 0.0
	prop._refresh_label()
	# 移除作物视觉节点（保留碰撞与标签）
	for child in prop.get_children():
		if child is CollisionShape3D or child is Label3D:
			continue
		child.queue_free()


func _load_arrival_cfg() -> Dictionary:
	## 降临点配置（worldgen.arrival；缺失返回空表回退旧干地搜索）
	var v = DataRegistry.get_data("worldgen", "worldgen.arrival")
	return v if v is Dictionary else {}


func _arrival_type_cfg(type_id: String) -> Dictionary:
	for t in _load_arrival_cfg().get("types", []):
		if t is Dictionary and str((t as Dictionary).get("id", "")) == type_id:
			return t
	return {}


func _select_arrival_point(origin: Vector3, rng_override: RandomNumberGenerator = null) -> Dictionary:
	## 降临点（角色进入世界时调用）：候选池按世界缓存（全图扫描各类型最平坦的若干候选），
	## 本次进入随机抽类型（按 weight 加权）与点位 → 换角色重新进入会重新随机
	var cfg: Dictionary = _load_arrival_cfg()
	var types_v = cfg.get("types", null)
	if not (types_v is Array) or (types_v as Array).is_empty():
		return {"type": "forest", "position": _find_dry_spawn(origin)}
	var types: Array = types_v
	var cache_key: int = hash([terrain_world.world_seed, terrain_world.world_bounds, terrain_world.terrain_types, cfg])
	var roster: Dictionary = {}
	if _arrival_roster_cache.has(cache_key):
		roster = _arrival_roster_cache[cache_key]
	if roster.is_empty():
		var step: float = maxf(float(cfg.get("scan_step", 16.0)), 4.0)
		var flat_v = cfg.get("flat_check", {})
		var flat: Dictionary = flat_v if flat_v is Dictionary else {}
		var near_r: float = float(flat.get("near_radius", 1.5))
		var near_max: float = float(flat.get("near_max_diff", 0.8))
		var far_r: float = float(flat.get("far_radius", 3.0))
		var far_max: float = float(flat.get("far_max_diff", 1.5))
		var max_cands: int = maxi(1, int(cfg.get("max_candidates_per_type", 6)))
		var cands: Dictionary = {}
		for t in types:
			if t is Dictionary:
				cands[str((t as Dictionary).get("id", ""))] = []
		var x0: float
		var x1: float
		var z0: float
		var z1: float
		if terrain_world.has_bounds():
			x0 = step * 0.5
			x1 = float(terrain_world.world_bounds.x)
			z0 = step * 0.5
			z1 = float(terrain_world.world_bounds.y)
		else:
			var ext: float = float(cfg.get("scan_extent", 256.0))
			x0 = origin.x - ext
			x1 = origin.x + ext
			z0 = origin.z - ext
			z1 = origin.z + ext
		var z: float = z0
		while z < z1:
			var x: float = x0
			while x < x1:
				if terrain_world.is_inside_bounds(x, z):
					var h: float = terrain_world.get_base_height(int(floor(x)), int(floor(z)))
					if h >= TerrainWorld.SEA_LEVEL + 0.8:
						var tid: String = _classify_arrival_at(x, z, h, types)
						if tid != "" and cands.has(tid):
							var score: float = _arrival_flat_score(x, z, near_r, near_max, far_r, far_max)
							if score >= 0.0:
								(cands[tid] as Array).append({"pos": Vector3(x, 0.0, z), "score": score})
				x += step
			z += step
		for tid_key in cands.keys():
			var lst: Array = cands[tid_key]
			if lst.is_empty():
				cands.erase(tid_key)
				continue
			lst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				return float(a.get("score", 0.0)) < float(b.get("score", 0.0)))
			if lst.size() > max_cands:
				lst.resize(max_cands)
		roster = cands
		if not roster.is_empty():
			_arrival_roster_cache[cache_key] = roster
	var rng: RandomNumberGenerator = rng_override if rng_override != null else RandomNumberGenerator.new()
	if rng_override == null:
		rng.randomize()
	var avail: Array = []
	var total: float = 0.0
	for t in types:
		if not (t is Dictionary):
			continue
		var tid2: String = str((t as Dictionary).get("id", ""))
		var lv = roster.get(tid2, [])
		if not (lv is Array) or (lv as Array).is_empty():
			continue
		var w: float = maxf(float((t as Dictionary).get("weight", 1.0)), 0.0)
		if w <= 0.0:
			continue
		avail.append([tid2, w])
		total += w
	if total <= 0.0:
		var fb: Vector3 = _find_dry_spawn(origin)
		var ft: String = _classify_arrival_at(fb.x, fb.z, terrain_world.get_height(fb.x, fb.z), types)
		return {"type": ft if ft != "" else "forest", "position": fb}
	var chosen: String = str(avail[avail.size() - 1][0])
	var roll: float = rng.randf() * total
	for item in avail:
		roll -= float(item[1])
		if roll <= 0.0:
			chosen = str(item[0])
			break
	var cands_chosen: Array = roster.get(chosen, [])
	var pick: Dictionary = cands_chosen[rng.randi() % maxi(cands_chosen.size(), 1)]
	return {"type": chosen, "position": pick.get("pos", origin)}


func _classify_arrival_at(x: float, z: float, h: float, types: Array) -> String:
	## 按配置顺序匹配（具体类型在前，forest 空 match 兜底）
	for t in types:
		if not (t is Dictionary):
			continue
		if _arrival_matches((t as Dictionary).get("match", {}), x, z, h):
			return str((t as Dictionary).get("id", ""))
	return ""


func _arrival_matches(match_cfg: Variant, x: float, z: float, h: float) -> bool:
	if not (match_cfg is Dictionary) or (match_cfg as Dictionary).is_empty():
		return true
	var m: Dictionary = match_cfg
	for key_v in m.keys():
		var key: String = str(key_v)
		var val = m[key_v]
		match key:
			"region":
				if terrain_world.get_region_at(x, z) != str(val):
					return false
			"climate":
				if terrain_world.get_climate_at(x, z) != str(val):
					return false
			"island":
				if terrain_world.is_island_land(x, z) != bool(val):
					return false
			"min_height_above_sea":
				if h < TerrainWorld.SEA_LEVEL + float(val):
					return false
			"max_height_above_sea":
				if h > TerrainWorld.SEA_LEVEL + float(val):
					return false
			"min_height":
				if h < float(val):
					return false
			"max_height":
				if h > float(val):
					return false
			"interior":
				if bool(val) and not _arrival_is_region_interior(x, z):
					return false
			_:
				push_warning("[Main3D] 未知降临点匹配条件: " + key)
	return true


func _arrival_is_region_interior(x: float, z: float) -> bool:
	## 区域内部：8 方向 3~15m 同区域且等高（城市/乡村整平带成片，留足行走空间）
	var region: String = terrain_world.get_region_at(x, z)
	if region != "city" and region != "village":
		return false
	var h0: float = terrain_world.get_base_height(int(floor(x)), int(floor(z)))
	for dir_i in 8:
		var ang: float = TAU * float(dir_i) / 8.0
		for step_d in [3.0, 6.0, 9.0, 12.0, 15.0]:
			var sx: float = x + cos(ang) * float(step_d)
			var sz: float = z + sin(ang) * float(step_d)
			if not terrain_world.is_inside_bounds(sx, sz):
				return false
			if terrain_world.get_region_at(sx, sz) != region:
				return false
			if absf(terrain_world.get_base_height(int(floor(sx)), int(floor(sz))) - h0) > 0.8:
				return false
	return true


func _arrival_flat_score(x: float, z: float, near_r: float, near_max: float, far_r: float, far_max: float) -> float:
	## 候选点平坦度：四方向近/远环带高差须在阈值内且不为水域，返回总高差（越小越平）；不合格 -1
	var h0: float = terrain_world.get_base_height(int(floor(x)), int(floor(z)))
	var score: float = 0.0
	for dir_i in 4:
		var ang: float = TAU * float(dir_i) / 4.0
		for spec in [[near_r, near_max], [far_r, far_max]]:
			var r: float = float(spec[0])
			var lim: float = float(spec[1])
			if r <= 0.0:
				continue
			var sx: float = x + cos(ang) * r
			var sz: float = z + sin(ang) * r
			if not terrain_world.is_inside_bounds(sx, sz):
				return -1.0
			var h: float = terrain_world.get_base_height(int(floor(sx)), int(floor(sz)))
			if h < TerrainWorld.SEA_LEVEL + 0.4:
				return -1.0
			var d: float = absf(h - h0)
			if d > lim:
				return -1.0
			score += d
	return score


func _create_arrival_chests(spawn: Vector3) -> int:
	## 首次进入世界：在降临点周围按类型配置创建随机 1~3 个补给箱（场景工具 + 初始生活物资）
	var cfg: Dictionary = _load_arrival_cfg()
	var type_cfg: Dictionary = _arrival_type_cfg(arrival_point_type)
	if type_cfg.is_empty():
		return 0
	var cnt_v = cfg.get("starter_chest_count", {})
	var cnt_cfg: Dictionary = cnt_v if cnt_v is Dictionary else {}
	var min_c: int = int(cnt_cfg.get("min", 1))
	var max_c: int = maxi(min_c, int(cnt_cfg.get("max", 3)))
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()		# 每次角色进入随机（箱子数量/偏移/内容）
	var count: int = rng.randi_range(min_c, max_c)
	var obj_id: String = str(cfg.get("chest_object_id", "object.arrival_chest"))
	var obj_v = DataRegistry.get_data("objects", obj_id)
	if not (obj_v is Dictionary) or (obj_v as Dictionary).is_empty():
		return 0
	var min_d: float = float(cfg.get("chest_min_dist", 3.5))
	var max_d: float = maxf(float(cfg.get("chest_max_dist", 8.0)), min_d)
	var placed: int = 0
	for _idx in count:
		var chosen_pos: Vector3 = Vector3.ZERO
		var found: bool = false
		for attempt in 48:
			var ang: float = rng.randf() * TAU
			# 后半段放宽最近距离到 2m，保证小岛/窄地也能放
			var d_lo: float = 2.0 if attempt >= 24 else min_d
			var dist: float = rng.randf_range(minf(d_lo, max_d), max_d)
			var px: float = spawn.x + cos(ang) * dist
			var pz: float = spawn.z + sin(ang) * dist
			if not terrain_world.is_inside_bounds(px, pz):
				continue
			var ph: float = terrain_world.get_height(px, pz)
			if ph < TerrainWorld.SEA_LEVEL + 0.4:
				continue
			if _is_road_cell(Vector3(px, 0, pz)):
				continue
			if map_grid != null and map_grid.is_occupied(map_grid.world_to_cell(Vector3(px, 0, pz))):
				continue
			chosen_pos = Vector3(px, ph, pz)
			found = true
			break
		if not found:
			continue
		var data: Dictionary = (obj_v as Dictionary).duplicate(true)
		data["fixed_loot"] = _roll_arrival_chest_loot(type_cfg, placed, rng)
		var prop: WorldProp = WorldProp.new()
		prop.setup_object(data, WorldProp.Kind.CHEST)
		prop.prop_destroyed.connect(_on_prop_destroyed)
		add_child(prop)
		prop.global_position = chosen_pos
		if map_grid != null:
			map_grid.occupy_cells([map_grid.world_to_cell(chosen_pos)], obj_id)
		placed += 1
	return placed


func _roll_arrival_chest_loot(type_cfg: Dictionary, chest_index: int, rng: RandomNumberGenerator) -> Array:
	## 宝箱内容：首个箱含类型场景工具（tool_items，可选），每箱按权重抽 1~N 种生活物资
	var sc_v = type_cfg.get("starter_chests", {})
	var sc: Dictionary = sc_v if sc_v is Dictionary else {}
	var loot: Array = []
	if chest_index == 0:
		var tools_v = sc.get("tool_items", [])
		if tools_v is Array and not (tools_v as Array).is_empty():
			var tools: Array = tools_v
			loot.append({"id": str(tools[rng.randi() % tools.size()]), "count": 1, "chance": 1.0})
	var pool: Array = []
	var supplies_v = sc.get("supplies", [])
	if supplies_v is Array:
		for s in supplies_v:
			if s is Dictionary and str((s as Dictionary).get("id", "")) != "":
				pool.append((s as Dictionary).duplicate(true))
	if pool.is_empty():
		return loot
	var kmin: int = maxi(1, int(sc.get("supply_kinds_min", 1)))
	var kmax: int = maxi(kmin, int(sc.get("supply_kinds_max", kmin)))
	var kinds: int = clampi(rng.randi_range(kmin, kmax), 1, pool.size())
	for _i in kinds:
		var total: float = 0.0
		for p in pool:
			total += maxf(float((p as Dictionary).get("weight", 1.0)), 0.0)
		var idx: int = 0
		if total > 0.0:
			var roll: float = rng.randf() * total
			for j in pool.size():
				roll -= maxf(float((pool[j] as Dictionary).get("weight", 1.0)), 0.0)
				if roll <= 0.0:
					idx = j
					break
			idx = clampi(idx, 0, pool.size() - 1)
		var pick: Dictionary = pool[idx]
		pool.remove_at(idx)
		var cmin: int = int(pick.get("count_min", pick.get("count", 1)))
		var cmax: int = maxi(cmin, int(pick.get("count_max", cmin)))
		loot.append({"id": str(pick.get("id", "")), "count": rng.randi_range(cmin, cmax), "chance": 1.0})
	return loot


func _persist_char_arrival(char_id: String) -> void:
	## 立即把本次进入的降临点记录到 角色×世界 状态（人物/地图界面展示用；不覆盖既有位置/复活点）
	if char_id.is_empty() or player == null:
		return
	var state: Dictionary = SaveSystem.load_world_character(_world_id(), char_id)
	if state.is_empty():
		state = {
			"position": [player.global_position.x, player.global_position.y, player.global_position.z],
			"respawn_point": [player.respawn_point.x, player.respawn_point.y, player.respawn_point.z],
		}
	state["arrival"] = {
		"type": arrival_point_type,
		"position": [arrival_point_position.x, arrival_point_position.y, arrival_point_position.z],
	}
	SaveSystem.save_world_character(_world_id(), char_id, state)


func get_arrival_info() -> Dictionary:
	## 降临点信息（人物/地图界面展示用）：类型 id / 名称 key / 世界坐标 / 类型特质
	var cfg: Dictionary = _load_arrival_cfg()
	var info: Dictionary = {
		"type": arrival_point_type,
		"name_key": "arrival.type." + arrival_point_type,
		"position": arrival_point_position,
		"traits": {},
	}
	for t in cfg.get("types", []):
		if t is Dictionary and str((t as Dictionary).get("id", "")) == arrival_point_type:
			info["name_key"] = str((t as Dictionary).get("name_key", info["name_key"]))
			var tr_v = (t as Dictionary).get("traits", {})
			info["traits"] = (tr_v as Dictionary).duplicate(true) if tr_v is Dictionary else {}
			break
	return info


func _find_dry_spawn(origin: Vector3) -> Vector3:
	## 出生点三级搜索（2026-12-16 悬崖/区域地形）：①城市/乡村整平带内部（完全平坦+无崖壁+无水）
	## ②平缓+干燥（坡度<1.2m/2m） ③任意干燥格（旧行为）
	if terrain_world == null:
		return origin
	var target_h: float = TerrainWorld.SEA_LEVEL + 0.8
	# ① 城市/乡村整平带**内部**（候选点周围 10m 同区域且等高：无崖壁/陡坡/水域，留足行走空间）
	for radius in range(4, 97, 4):
		for step in 12:
			var angle: float = TAU * float(step) / 12.0
			var x: float = origin.x + cos(angle) * float(radius)
			var z: float = origin.z + sin(angle) * float(radius)
			if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(x, z):
				continue
			var region: String = terrain_world.get_region_at(x, z)
			if region != "city" and region != "village":
				continue
			var hs: float = terrain_world.get_height(x, z)
			var interior: bool = true
			# 8 方向每 3m 采样到 15m：需超过相机死区远界（约 10~13m）且无中途山包/断带
			for dir_i in 8:
				var dir_ang: float = TAU * float(dir_i) / 8.0
				for step_d in [3.0, 6.0, 9.0, 12.0, 15.0]:
					var sx: float = x + cos(dir_ang) * float(step_d)
					var sz: float = z + sin(dir_ang) * float(step_d)
					if terrain_world.get_region_at(sx, sz) != region \
							or absf(terrain_world.get_height(sx, sz) - hs) > 0.8:
						interior = false
						break
				if not interior:
					break
			if interior:
				return Vector3(x, 0, z)
	# ② 平缓 + 干燥 / ③ 任意干燥
	for pass_flat in [true, false]:
		for radius in range(4, 97, 4):
			for step in 12:
				var angle: float = TAU * float(step) / 12.0
				var x: float = origin.x + cos(angle) * float(radius)
				var z: float = origin.z + sin(angle) * float(radius)
				if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(x, z):
					continue
				var h: float = terrain_world.get_height(x, z)
				if h < target_h:
					continue
				if pass_flat:
					# 平缓检查：东西南北 1.5m 内高差 < 1.2m（悬崖/陡坡不适合出生）
					var steep: bool = false
					for off in [Vector2(1.5, 0), Vector2(-1.5, 0), Vector2(0, 1.5), Vector2(0, -1.5)]:
						if absf(terrain_world.get_height(x + off.x, z + off.y) - h) > 1.2:
							steep = true
							break
					if steep:
						continue
				return Vector3(x, 0, z)
	return origin


func _place_demo_campfires(spawn: Vector3) -> void:
	## Phase 2 验证用篝火（数据驱动：light_radius 等读自 buildings.building.campfire）
	var offsets: Array[Vector2] = [Vector2(3.0, 2.5), Vector2(-2.5, 4.0), Vector2(-4.0, -3.0)]
	for offset in offsets:
		var pos: Vector3 = Vector3(spawn.x + offset.x, 0, spawn.z + offset.y)
		pos.y = terrain_world.get_height(pos.x, pos.z)
		if not terrain_world.is_inside_bounds(pos.x, pos.z) or pos.y < TerrainWorld.SEA_LEVEL + 0.2:
			continue		# 小岛/窄地：篝火不落水/界外
		var fire: CampfireProp = CampfireProp.new()
		fire.name = "Campfire"
		add_child(fire)
		fire.global_position = pos
		if map_grid != null and not fire.building_data.is_empty():
			map_grid.occupy_cells(building_cells_for(pos, fire.building_data, 0.0), "building.campfire")


func _build_water() -> void:
	## 海平面半透明水面（策划 ⚡.5：水体下方为海床地形）
	## 有世界边界时水面严格覆盖世界范围（界外不出现"地形/水面"）；无边界时用大平面
	var water: MeshInstance3D = MeshInstance3D.new()
	water.name = "WaterPlane"
	var plane: PlaneMesh = PlaneMesh.new()
	var water_center: Vector3 = Vector3.ZERO
	if terrain_world.has_bounds():
		plane.size = Vector2(float(terrain_world.world_bounds.x), float(terrain_world.world_bounds.y))
		water_center = Vector3(float(terrain_world.world_bounds.x) * 0.5, 0, float(terrain_world.world_bounds.y) * 0.5)
	else:
		plane.size = Vector2(4096, 4096)
	water.mesh = plane
	water.position = water_center + Vector3(0, TerrainWorld.SEA_LEVEL - 0.15, 0)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.4, 0.75, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	SmartMaterial.apply_to(mat, "water")
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	water.mesh.surface_set_material(0, mat)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)


func _build_move_marker() -> void:
	## 点击移动标记：贴地圆环，淡出
	_move_marker = MeshInstance3D.new()
	_move_marker.name = "MoveMarker"
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 0.32
	torus.outer_radius = 0.4
	_move_marker.mesh = torus
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.3, 0.85, 0.4, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = false
	_move_marker.material_override = mat
	_move_marker.visible = false
	_move_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_move_marker)


# ---------- HUD 与编辑面板 ----------

func _build_hud() -> void:
	## HUD 挂 CanvasLayer，与 3D 世界渲染解耦（策划 ⚡.7）
	## 布局：左上玩家框（HP/异能/状态/属性/物品摘要）/ 顶部居中时钟天气 / 右上小地图 /
	## 底部居中快捷栏（_build_skill_hud）/ 左下右下功能按钮列 / 左下操作提示 —— 全部锚点定位
	var canvas: CanvasLayer = CanvasLayer.new()
	canvas.name = "HUD"
	add_child(canvas)

	# 全屏色调层（§2.5 移植：严寒蓝/酷热橙屏幕效果）——最先加入，垫在所有 HUD 元素下
	# 状态阶段着色（感染泛绿/泛红等 status.screen_tint）垫在温度色调之下
	_status_tint_rect = ColorRect.new()
	_status_tint_rect.name = "StatusTint"
	_status_tint_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_status_tint_rect.color = Color(0, 0, 0, 0)
	_status_tint_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(_status_tint_rect)
	_tint_rect = ColorRect.new()
	_tint_rect.name = "TempTint"
	_tint_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tint_rect.color = Color(0, 0, 0, 0)
	_tint_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(_tint_rect)

	# 左上：仅角色状态（HP/异能/饱食/饥渴/体力条，无面板背景、无日志/物品摘要）
	var status_block: VBoxContainer = VBoxContainer.new()
	status_block.name = "PlayerStatus"
	status_block.set_anchors_preset(Control.PRESET_TOP_LEFT)
	status_block.position = Vector2(16, 14)
	status_block.add_theme_constant_override("separation", 4)
	canvas.add_child(status_block)
	_hp_text = Label.new()
	_hp_text.add_theme_font_size_override("font_size", 18)
	_hp_text.add_theme_color_override("font_color", Color(1, 1, 1))
	_hp_text.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	_hp_text.add_theme_constant_override("outline_size", 4)
	status_block.add_child(_hp_text)
	_hp_bar = UITheme3D.hud_bar(252.0, 13.0, UITheme3D.HP_COLOR)
	_hp_bar.name = "PlayerHP"
	status_block.add_child(_hp_bar)
	var energy_row: HBoxContainer = HBoxContainer.new()
	energy_row.add_theme_constant_override("separation", 8)
	# 能量行：仅当 status_attrs 配置了 bind=energy 的状态（异能 MOD）才显示，名称由配置决定
	var energy_status: Dictionary = _get_status_cfg_by_bind("energy")
	if not energy_status.is_empty():
		var energy_label: Label = UITheme3D.label(I18nManager.data_display_name(energy_status, "ui.hud.energy"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		_energy_title_label = energy_label
		energy_label.custom_minimum_size = Vector2(30, 0)
		energy_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		energy_row.add_child(energy_label)
		_energy_bar = UITheme3D.hud_bar(212.0, 9.0, UITheme3D.ENERGY_COLOR)
		energy_row.add_child(_energy_bar)
		status_block.add_child(energy_row)
	# Buff/Debuff 图标行（策划 §8.1 左上；无增益时隐藏，由 _refresh_buff_icons 维护）
	_buff_row = HBoxContainer.new()
	_buff_row.name = "BuffRow"
	_buff_row.add_theme_constant_override("separation", 4)
	_buff_row.visible = false
	status_block.add_child(_buff_row)
	# 状态条：由 status_attrs 配置驱动（hud.show/order/color/kind；bind=hp 走顶部 HP 条，bind=energy 走能量行）
	_status_bars = {}
	_status_labels = {}
	var status_rows: Array = []
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		var sid: String = str(cfg.get("id", ""))
		if sid.is_empty() or sid.begins_with("attr."):
			continue
		var bind: String = str(cfg.get("bind", ""))
		if bind == "hp" or bind == "energy":
			continue		# 顶部 HP 条 / 能量行单独渲染
		var hud_v = cfg.get("hud", {})
		var hud_cfg: Dictionary = hud_v if hud_v is Dictionary else {}
		if not bool(hud_cfg.get("show", true)):
			continue
		status_rows.append({
			"id": sid,
			"name": I18nManager.data_display_name(cfg, sid),
			"order": float(hud_cfg.get("order", 100.0)),
			"color": Color.from_string(str(hud_cfg.get("color", "#a8a8a8")), Color(0.66, 0.66, 0.66)),
			"kind": str(hud_cfg.get("kind", "bar")),
		})
	status_rows.sort_custom(func(a, b) -> bool: return float(a["order"]) < float(b["order"]))
	for sdef_v in status_rows:
		var sdef: Dictionary = sdef_v
		var skey: String = str(sdef["id"])
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var slabel: Label = UITheme3D.label(str(sdef["name"]), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
		slabel.custom_minimum_size = Vector2(30, 0)
		slabel.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(slabel)
		_status_labels[skey] = slabel
		var sbar: ProgressBar = UITheme3D.hud_bar(212.0, 8.0, sdef["color"])
		_status_bars[skey] = sbar
		if str(sdef["kind"]) == "temp":
			_body_temp_fill = sbar.get_theme_stylebox("fill") as StyleBoxFlat
		row.add_child(sbar)
		status_block.add_child(row)

	# 顶部居中：时钟 + 天气芯片
	var top_chip: PanelContainer = PanelContainer.new()
	top_chip.name = "TopCenter"
	top_chip.add_theme_stylebox_override("panel", UITheme3D.hud_panel_style(0.55))
	top_chip.anchor_left = 0.5
	top_chip.anchor_right = 0.5
	top_chip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	top_chip.position.y = 12
	canvas.add_child(top_chip)
	var top_box: VBoxContainer = VBoxContainer.new()
	top_box.add_theme_constant_override("separation", 2)
	top_chip.add_child(top_box)
	_clock_label = Label.new()
	_clock_label.name = "Clock"
	_clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clock_label.add_theme_font_size_override("font_size", 23)
	_clock_label.add_theme_color_override("font_color", Color(0.95, 0.8, 0.3))
	_clock_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_clock_label.add_theme_constant_override("outline_size", 4)
	top_box.add_child(_clock_label)
	_weather_label = Label.new()
	_weather_label.name = "Weather"
	_weather_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_weather_label.add_theme_font_size_override("font_size", 14)
	_weather_label.add_theme_color_override("font_color", UITheme3D.TEXT_DIM)
	top_box.add_child(_weather_label)
	# 事件横幅（兽潮等事件进行中显示波次，§12.2）
	_event_banner = Label.new()
	_event_banner.name = "EventBanner"
	_event_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_event_banner.add_theme_font_size_override("font_size", 15)
	_event_banner.add_theme_color_override("font_color", Color(0.85, 0.4, 0.3))
	_event_banner.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_event_banner.add_theme_constant_override("outline_size", 4)
	_event_banner.visible = false
	top_box.add_child(_event_banner)

	# 右上：小地图（右下角小按钮打开全屏大地图）——锚点右上，随窗口缩放
	var minimap: MiniMap3D = MiniMap3D.new()
	minimap.name = "MiniMap"
	minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	minimap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	minimap.position = Vector2(-192, 16)
	minimap.open_map_requested.connect(_toggle_large_map)
	canvas.add_child(minimap)

	# 底部居中：Toast 提示（快捷栏上方）
	_toast_label = Label.new()
	_toast_label.anchor_left = 0.5
	_toast_label.anchor_right = 0.5
	_toast_label.anchor_top = 1.0
	_toast_label.anchor_bottom = 1.0
	_toast_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast_label.position.y = -160
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 18)
	_toast_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.66))
	_toast_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	_toast_label.add_theme_constant_override("outline_size", 5)
	canvas.add_child(_toast_label)

	# 底部居中：钓鱼进度条（甩竿等待 / 咬钩窗口；移动会中断并隐藏）
	_fishing_panel = PanelContainer.new()
	_fishing_panel.name = "FishingPanel"
	_fishing_panel.add_theme_stylebox_override("panel", UITheme3D.hud_panel_style(0.7))
	_fishing_panel.anchor_left = 0.5
	_fishing_panel.anchor_right = 0.5
	_fishing_panel.anchor_top = 1.0
	_fishing_panel.anchor_bottom = 1.0
	_fishing_panel.offset_left = -170.0
	_fishing_panel.offset_right = 170.0
	_fishing_panel.offset_top = -252.0
	_fishing_panel.offset_bottom = -198.0
	_fishing_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_fishing_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_fishing_panel.visible = false
	canvas.add_child(_fishing_panel)
	var fishing_box: VBoxContainer = VBoxContainer.new()
	fishing_box.add_theme_constant_override("separation", 4)
	_fishing_panel.add_child(fishing_box)
	_fishing_label = UITheme3D.label(I18nManager.t("ui.hud.fishing_wait"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_fishing_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fishing_box.add_child(_fishing_label)
	_fishing_bar = UITheme3D.hud_bar(300.0, 10.0, Color(0.35, 0.72, 0.95))
	fishing_box.add_child(_fishing_bar)

	# 左下：圆形头像 + 头像上方天赋列表（逐条名称 + 小字说明）+ 头像下方属性 + 环绕头像的功能按钮
	var portrait_root: Control = Control.new()
	portrait_root.name = "PortraitRoot"
	portrait_root.anchor_top = 1.0
	portrait_root.anchor_bottom = 1.0
	portrait_root.offset_left = 0.0
	portrait_root.offset_right = 330.0
	portrait_root.offset_top = -480.0
	portrait_root.offset_bottom = 0.0
	portrait_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(portrait_root)

	# 天赋列表：每条天赋独占一行（名称 + 更小的详细说明），无背景；超出高度裁切
	_talent_wrap = Control.new()
	_talent_wrap.name = "TalentListWrap"
	_talent_wrap.position = Vector2(16, 0)
	_talent_wrap.size = Vector2(310, 132)
	_talent_wrap.clip_contents = true
	_talent_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_talent_wrap.tooltip_text = I18nManager.t("ui.hud.talent_text_tooltip")
	portrait_root.add_child(_talent_wrap)
	_talent_box = VBoxContainer.new()
	_talent_box.name = "TalentList"
	_talent_box.size = Vector2(300, 0)
	_talent_box.add_theme_constant_override("separation", 2)
	_talent_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_talent_wrap.add_child(_talent_box)

	var portrait_holder: Control = Control.new()
	portrait_holder.name = "PortraitHolder"
	portrait_holder.position = Vector2(16, 195)
	portrait_holder.size = Vector2(150, 150)
	portrait_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait_root.add_child(portrait_holder)

	var button_layer: Control = Control.new()
	button_layer.name = "PortraitButtons"
	button_layer.size = Vector2(330, 330)
	button_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait_root.add_child(button_layer)
	var portrait_center: Vector2 = Vector2(16 + 75, 195 + 75)
	var ring_defs: Array = [
		{"key": "bag", "label": "包", "shortcut": "B", "tip_key": "ui.hud.inventory_short"},
		{"key": "build", "label": "建", "shortcut": "N", "tip_key": "ui.hud.build_short"},
		{"key": "craft", "label": "制", "shortcut": "C", "tip_key": "ui.hud.craft_short"},
		{"key": "research", "label": "科", "shortcut": "K", "tip_key": "ui.hud.research"},
		{"key": "equipment", "label": "装", "shortcut": "P", "tip_key": "ui.hud.equipment_short"},
	]
	var ring_angles: Array = [-90.0, -65.0, -40.0, -15.0, 10.0]
	for i in ring_defs.size():
		var def: Dictionary = ring_defs[i]
		var btn: Button = UITheme3D.ghost_button(str(def["label"]), Vector2(42, 42))
		btn.name = "PortraitBtn_" + str(def["key"])
		btn.add_theme_font_size_override("font_size", 14)
		btn.focus_mode = Control.FOCUS_NONE
		btn.tooltip_text = "%s (%s)" % [I18nManager.t(str(def["tip_key"])), str(def["shortcut"])]
		var angle: float = deg_to_rad(float(ring_angles[i]))
		var radius: float = 104.0
		var center: Vector2 = portrait_center + Vector2(cos(angle), sin(angle)) * radius
		btn.position = center - Vector2(21, 21)
		match str(def["key"]):
			"bag":
				btn.pressed.connect(func() -> void: _toggle_panel(inventory_ui))
			"build":
				btn.pressed.connect(func() -> void:
					_close_all_panels()
					_set_build_mode(not build_mode))
			"craft":
				btn.pressed.connect(_toggle_crafting_pair)
			"research":
				btn.pressed.connect(func() -> void:
					_show_toast(I18nManager.t("ui.hud.research_tooltip")))
			"equipment":
				btn.pressed.connect(_toggle_equipment_pair)
		button_layer.add_child(btn)
		var key_label: Label = UITheme3D.label(str(def["shortcut"]), 9, UITheme3D.TEXT_DIM)
		key_label.position = Vector2(29, 1)
		key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(key_label)
		_portrait_buttons.append(btn)
		_hud_buttons[str(def["key"])] = btn

	_attr_panel_label = Label.new()
	_attr_panel_label.name = "Attrs"
	_attr_panel_label.position = Vector2(16, 352)
	_attr_panel_label.size = Vector2(300, 44)
	_attr_panel_label.add_theme_font_size_override("font_size", 12)
	_attr_panel_label.add_theme_color_override("font_color", UITheme3D.TEXT_DIM)
	_attr_panel_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_attr_panel_label.add_theme_constant_override("outline_size", 3)
	portrait_root.add_child(_attr_panel_label)

	# 左下角：操作提示（最底层信息行）
	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hint_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint_label.position = Vector2(16, -34)
	_hint_label.add_theme_font_size_override("font_size", 13)
	_hint_label.add_theme_color_override("font_color", Color(0.58, 0.58, 0.55))
	_hint_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_hint_label.add_theme_constant_override("outline_size", 3)
	_refresh_hint_text()
	canvas.add_child(_hint_label)

	_hud_canvas = canvas
	_build_edit_panel(canvas)
	_build_build_panel(canvas)


func _build_build_panel(canvas: CanvasLayer) -> void:
	## 建造面板（上半屏 20 列网格 + 分类页签 + 出售模式，与制作面板对齐）
	_build_panel = PanelContainer.new()
	_build_panel.name = "BuildPanel"
	_build_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	_build_panel.anchor_left = 0.5
	_build_panel.anchor_right = 0.5
	_build_panel.offset_left = -620.0
	_build_panel.offset_right = 620.0
	_build_panel.offset_top = 16.0
	_build_panel.offset_bottom = 486.0
	_build_panel.visible = false
	canvas.add_child(_build_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_build_panel.add_child(vbox)

	var title_row: HBoxContainer = HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 12)
	vbox.add_child(title_row)
	var title: Label = UITheme3D.label(I18nManager.t("ui.building.panel_title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_build_panel_title = title
	title_row.add_child(title)
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	_build_sell_btn = UITheme3D.danger_button(I18nManager.t("ui.build.sell"), Vector2(120, 32))
	_build_sell_btn.toggle_mode = true
	_build_sell_btn.focus_mode = Control.FOCUS_NONE
	_build_sell_btn.tooltip_text = I18nManager.t("ui.build.sell_tooltip")
	_build_sell_btn.toggled.connect(_on_sell_toggled)
	title_row.add_child(_build_sell_btn)
	var close_btn: Button = UITheme3D.ghost_button("X", Vector2(36, 30))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(func() -> void: _set_build_mode(false))
	title_row.add_child(close_btn)

	_build_tab_row = HBoxContainer.new()
	_build_tab_row.add_theme_constant_override("separation", 4)
	vbox.add_child(_build_tab_row)

	var build_scroll_holder: Control = Control.new()
	build_scroll_holder.name = "BuildScrollHolder"
	build_scroll_holder.custom_minimum_size = Vector2(56.0 * 20 + 4.0 * 19, 344)
	vbox.add_child(build_scroll_holder)
	_build_grid_scroll = ScrollContainer.new()
	_build_grid_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_build_grid_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	build_scroll_holder.add_child(_build_grid_scroll)
	_build_buttons_box = GridContainer.new()
	_build_buttons_box.name = "BuildGrid"
	_build_buttons_box.columns = 20
	_build_buttons_box.add_theme_constant_override("h_separation", 4)
	_build_buttons_box.add_theme_constant_override("v_separation", 4)
	_build_grid_scroll.add_child(_build_buttons_box)


func _count_placed_buildings(building_id: String) -> int:
	## 统计同类建筑数量（含篝火特例），用于 max_placed 限制
	var count: int = 0
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp and str((node as BuildingProp).building_data.get("id", "")) == building_id:
			count += 1
		elif node is CampfireProp and str((node as CampfireProp).building_data.get("id", "")) == building_id:
			count += 1
	return count


func _entry_affordable(costs: Array) -> bool:
	if GameManager.is_creative() or costs.is_empty():
		return true
	return player != null and player.has_materials(costs)


func _build_category_group(building: Dictionary) -> String:
	var cat: String = str(building.get("category", ""))
	match cat:
		"wall", "door", "trap":
			return "defense"
		"storage":
			return "storage"
		"crafting":
			return "crafting"
		"utility":
			return "utility"
		_:
			return "other"


func _build_tab_defs() -> Array:
	return [
		["all", "ui.build.tab.all"],
		["utility", "ui.build.tab.utility"],
		["defense", "ui.build.tab.defense"],
		["storage", "ui.build.tab.storage"],
		["crafting", "ui.build.tab.crafting"],
		["other", "ui.build.tab.other"],
		["farm", "ui.build.tab.farm"],
	]


func _refresh_build_panel() -> void:
	## 20 列建筑网格 + 分类页签 + 出售模式（建筑/耕地/种子）
	if _build_buttons_box == null:
		return
	if _build_sell_btn != null:
		_build_sell_btn.button_pressed = _build_sell_mode
		_build_sell_btn.text = I18nManager.t("ui.build.sell_active" if _build_sell_mode else "ui.build.sell")
	if _build_tab_row != null:
		for child in _build_tab_row.get_children():
			child.queue_free()
		_build_tab_buttons.clear()
		for tab in _build_tab_defs():
			var btn: Button = UITheme3D.ghost_button(I18nManager.t(str(tab[1])), Vector2(84, 30))
			btn.focus_mode = Control.FOCUS_NONE
			btn.toggle_mode = true
			btn.button_pressed = str(tab[0]) == _build_tab
			btn.pressed.connect(_on_build_tab_pressed.bind(str(tab[0])))
			_build_tab_row.add_child(btn)
			_build_tab_buttons[str(tab[0])] = btn
	for child in _build_buttons_box.get_children():
		child.queue_free()
	var buildings: Array = DataRegistry.get_all("buildings")
	if _build_tab == "farm":
		_build_buttons_box.add_child(_make_build_cell({
			"id": "farm.plot", "name": I18nManager.t("ui.building.plot_free"),
			"size": [1, 1], "material_cost": [],
		}, "farm_plot"))
		for slot in player.inv.inventory:
			if slot is Dictionary and int(slot.get("quantity", 0)) > 0 and str(slot.get("id", "")).ends_with("_seed"):
				var item_id: String = str(slot.get("id", ""))
				var item = DataRegistry.get_item(item_id)
				if item is Dictionary:
					_build_buttons_box.add_child(_make_build_cell(item, item_id))
		return
	for building in buildings:
		if not (building is Dictionary) or building.is_empty():
			continue
		if _build_tab != "all" and _build_category_group(building) != _build_tab:
			continue
		_build_buttons_box.add_child(_make_build_cell(building, str(building.get("id", ""))))


func _on_build_tab_pressed(tab: String) -> void:
	_build_tab = tab
	_refresh_build_panel()


func _make_build_cell(data: Dictionary, entry_id: String) -> Button:
	var costs: Array = _building_costs(data)
	var display_name: String = I18nManager.data_display_name(data, entry_id)
	var btn: Button = Button.new()
	btn.custom_minimum_size = Vector2(56, 56)
	btn.size = Vector2(56, 56)
	btn.focus_mode = Control.FOCUS_NONE
	UITheme3D.apply_slot(btn, false)
	var icon: ItemIconView = ItemIconView.new()
	icon.name = "Icon"
	icon.position = Vector2(6, 4)
	icon.size = Vector2(44, 40)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_item(data if not data.is_empty() else {"id": entry_id})
	btn.add_child(icon)
	var label: Label = UITheme3D.label(display_name.substr(0, 4), 9, UITheme3D.TEXT_DIM)
	label.position = Vector2(1, 41)
	label.size = Vector2(54, 14)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(label)
	var disabled: bool = false
	if entry_id.ends_with("_seed"):
		disabled = false
		btn.tooltip_text = ItemTooltip.build(data, [
			I18nManager.t("ui.building.seed_button", {"name": display_name, "count": 1}),
		], false)
	elif entry_id == "farm.plot":
		btn.tooltip_text = ItemTooltip.build(data, [I18nManager.t("ui.building.plot_free")], false)
	else:
		var max_placed: int = int(data.get("max_placed", 99))
		var at_limit: bool = max_placed > 0 and _count_placed_buildings(entry_id) >= max_placed
		disabled = at_limit or not _entry_affordable(costs)
		btn.tooltip_text = ItemTooltip.build(data, [
			_format_costs(costs) if not costs.is_empty() else I18nManager.t("ui.building.plot_free"),
		], false)
	btn.disabled = disabled
	btn.modulate = Color(1, 1, 1, 1) if not disabled else Color(0.5, 0.5, 0.55, 0.75)
	btn.pressed.connect(_on_build_entry_pressed.bind(entry_id))
	return btn


func _on_sell_toggled(enabled: bool) -> void:
	_build_sell_mode = enabled
	if _build_sell_btn != null:
		_build_sell_btn.text = I18nManager.t("ui.build.sell_active" if enabled else "ui.build.sell")
	_refresh_hint_text()
	_show_toast(I18nManager.t("ui.build.sell_on" if enabled else "ui.build.sell_off"))


func _sell_building(node: Node3D) -> void:
	## 出售（命令与征服式）：返还全部建造材料，不做 salvage 概率
	var data: Dictionary = {}
	if node is BuildingProp:
		data = (node as BuildingProp).building_data
	elif node is CampfireProp:
		data = (node as CampfireProp).building_data
	if data.is_empty():
		return
	var costs: Array = _building_costs(data)
	for cost in costs:
		player.add_item(str(cost.get("id", "")), int(cost.get("count", 1)))
	var display_name: String = I18nManager.data_display_name(data, "game.building.name")
	if map_grid != null:
		map_grid.free_cells(building_cells_for(node.global_position, data, node.rotation.y))
	if str(data.get("id", "")) == "building.spawn_point" and player != null \
			and player.respawn_point.distance_to(node.global_position) <= 2.0:
		player.respawn_point = Vector3.ZERO
	if _storage_open_prop == node:
		_close_storage()
	_drop_storage_contents(node, node.global_position)
	_notify_support_removed(node.global_position, building_cells_for(node.global_position, data, node.rotation.y).size() * 0.5 + 1.5)
	node.queue_free()
	_world_live_save_debounce = 3.0
	_show_toast(I18nManager.t("game.building.sold", {"name": display_name}))


func _on_build_entry_pressed(entry: String) -> void:
	## 建筑 / 耕地：收起面板 → 进入虚影放置；种子：保持旧的“选中后点耕地”流程
	if entry.ends_with("_seed"):
		_build_selection = entry
		_refresh_hint_text()
		_refresh_build_panel()
		return
	_start_placement(entry)


func _set_build_mode(enabled: bool) -> void:
	build_mode = enabled
	if _placement_active:
		_finish_placement()
	_build_panel.visible = enabled
	# 建造面板/放置期间释放鼠标（第一人称也能点面板），退出后恢复角色操作
	if player != null:
		player.input_enabled = not enabled and not edit_mode
	if enabled:
		_refresh_build_panel()
		_refresh_hint_text()
	else:
		_build_selection = ""
		_build_sell_mode = false
		if _build_sell_btn != null:
			_build_sell_btn.button_pressed = false
		_refresh_hint_text()
	_refresh_held_place_ghost()


# ---------- 建造放置虚影（C&C3 / 魔兽争霸 3 式） ----------

func _start_placement(entry: String) -> void:
	## 选中建筑/耕地：面板收起，鼠标处出现虚影；左键按住旋转（批量建筑则拖线铺设）、松开确认，右键取消
	if player == null or terrain_world == null or map_grid == null:
		return
	var data: Dictionary = {}
	if entry == "farm_plot":
		data = {"id": "farm.plot", "name": I18nManager.t("ui.building.plot_free"), "size": [1, 1]}
	else:
		var result = DataRegistry.get_data("buildings", entry)
		if not (result is Dictionary) or (result as Dictionary).is_empty():
			return
		data = result
	# 清理旧虚影/批量虚影
	if _placement_ghost != null and is_instance_valid(_placement_ghost):
		_placement_ghost.queue_free()
		_placement_ghost = null
	_cleanup_batch_previews()
	_placement_entry = entry
	_placement_data = data
	_placement_batch = bool(data.get("batch_build", false))
	_build_selection = entry
	_build_sell_mode = false
	if _build_sell_btn != null:
		_build_sell_btn.button_pressed = false
	_placement_active = true
	_placement_dragging = false
	_placement_yaw = 0.0
	_placement_valid = false
	player.input_enabled = false		# 释放鼠标（第一人称）/ 暂停角色操作
	_build_panel.visible = false
	_placement_ghost = BuildingPlacementPreview.new()
	_placement_ghost.name = "BuildPlacementGhost"
	add_child(_placement_ghost)
	_placement_ghost.setup(data, entry == "farm_plot")
	# 初始落点：鼠标地面点；无命中则放在角色面前
	var hit: Dictionary = _mouse_ground_point()
	if hit.is_empty():
		var forward: Vector3 = -player.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
		var front: Vector3 = player.global_position + forward * 3.0
		_placement_base = Vector3(front.x, terrain_world.get_height(front.x, front.z), front.z)
	else:
		_placement_base = hit["position"]
	_placement_base = _snap_build_position(_placement_base, data, _placement_yaw)
	_placement_ghost.set_preview(_placement_base, _placement_yaw)
	_update_placement_validity()
	_refresh_hint_text()


func _mouse_ground_point() -> Dictionary:
	## 鼠标射线与地形求交（放置虚影跟随）
	if player == null or terrain_world == null:
		return {}
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return {}
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = camera.project_ray_normal(mouse_pos)
	return terrain_world.raycast_terrain(from, dir, 300.0, player.get_rid())


func _snap_build_position(pos: Vector3, data: Dictionary = {}, yaw: float = 0.0) -> Vector3:
	## 吸附网格：按旋转后世界轴向占地范围取奇偶——奇数宽对齐格心（+0.5），偶数宽对齐格线（整数）
	var ox: float = 0.5
	var oz: float = 0.5
	if not data.is_empty():
		var ext: Vector2 = _footprint_extents(data, yaw) * 2.0
		if int(round(ext.x)) % 2 == 0:
			ox = 0.0
		if int(round(ext.y)) % 2 == 0:
			oz = 0.0
	var x: float = floorf(pos.x) + ox
	var z: float = floorf(pos.z) + oz
	return Vector3(x, terrain_world.get_height(x, z), z)


func _footprint_extents(data: Dictionary, yaw: float) -> Vector2:
	## 旋转后世界轴向的半宽范围（AABB 半径，米）
	var foot: Vector2 = BuildingProp.footprint(data)
	var ca: float = absf(cos(yaw))
	var sa: float = absf(sin(yaw))
	return Vector2(ca * foot.x + sa * foot.y, sa * foot.x + ca * foot.y) * 0.5


func _update_placement_ghost() -> void:
	## 每帧：未按下时虚影跟随鼠标；批量建造拖动时按网格线铺满虚影
	if not _placement_active:
		return
	if _placement_dragging and _placement_batch:
		var hit: Dictionary = _mouse_ground_point()
		if not hit.is_empty():
			var hover_cell: Vector2i = map_grid.world_to_cell(hit["position"])
			if hover_cell != _batch_end:
				_batch_end = hover_cell
				_refresh_batch_previews()
		return
	if _placement_ghost == null:
		return
	if not _placement_dragging:
		var hit2: Dictionary = _mouse_ground_point()
		if not hit2.is_empty():
			_placement_base = _snap_build_position(hit2["position"], _placement_data, _placement_yaw)
			_placement_ghost.set_preview(_placement_base, _placement_yaw)
	_update_placement_validity()


func _update_placement_validity() -> void:
	if _placement_ghost == null:
		return
	var at: Vector3 = _placement_locked if _placement_dragging else _placement_base
	_placement_valid = _can_place_at(at, _placement_data, _placement_yaw)
	_placement_ghost.set_state(_placement_valid)


func _can_place_at(pos: Vector3, data: Dictionary, yaw: float = 0.0) -> bool:
	## 可建造判定（走地图网格）：边界 / 水面 / 地形坡度 / 建筑网格占用 / 角色·采集物·单位占位
	if terrain_world == null or player == null or map_grid == null:
		return false
	var half_ext: Vector2 = _footprint_extents(data, yaw)
	var ex: float = half_ext.x
	var ez: float = half_ext.y
	if terrain_world.has_bounds():
		if not terrain_world.is_inside_bounds(pos.x - ex, pos.z - ez) \
				or not terrain_world.is_inside_bounds(pos.x + ex, pos.z + ez):
			return false
	# 逐格检查：网格占用 / 水面 / 允许小幅高差（放置时自动填平）
	var bcfg_v = _placement_cfg().get("building", {})
	var bcfg: Dictionary = bcfg_v if bcfg_v is Dictionary else {}
	var max_flatten_diff: float = float(bcfg.get("max_flatten_diff", 1.5))
	var cells: Array = building_cells_for(pos, data, yaw)
	var h_min: float = INF
	var h_max: float = -INF
	for cell in cells:
		if map_grid.is_occupied(cell):
			return false
		var wp: Vector2 = map_grid.cell_center_2d(cell)
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(wp.x, wp.y):
			return false
		var h: float = terrain_world.get_height(wp.x, wp.y)
		if h < TerrainWorld.SEA_LEVEL - 0.1:
			return false
		h_min = minf(h_min, h)
		h_max = maxf(h_max, h)
	for sh in _footprint_height_samples(pos, data, yaw):
		var hs: float = float(sh)
		h_min = minf(h_min, hs)
		h_max = maxf(h_max, hs)
	if h_max - h_min > max_flatten_diff:
		return false
	# 不要压住玩家
	if absf(pos.x - player.global_position.x) < ex + 0.55 and absf(pos.z - player.global_position.z) < ez + 0.55:
		return false
	# 采集物 / 作物 / 耕地（按矩形避让）
	for node in get_tree().get_nodes_in_group("world_props"):
		if not (node is WorldProp):
			continue
		var wp: Vector3 = (node as WorldProp).global_position
		if absf(pos.x - wp.x) < ex + 0.45 and absf(pos.z - wp.z) < ez + 0.45:
			return false
	# 单位（丧尸 / 动物）不压在放置点
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is Node3D:
			var np: Vector3 = (node as Node3D).global_position
			if absf(pos.x - np.x) < ex + 0.55 and absf(pos.z - np.z) < ez + 0.55:
				return false
	# 已放置物品（火把等）视作占据者，不与建筑重叠
	for node in get_tree().get_nodes_in_group("placed_items3d"):
		if node is Node3D:
			var pip: Vector3 = (node as Node3D).global_position
			if absf(pos.x - pip.x) < ex + 0.35 and absf(pos.z - pip.z) < ez + 0.35:
				return false
	return true


# ---------- 批量建造（batch_build=true 的建筑，如木篱笆） ----------

func _ensure_batch_pool(count: int) -> void:
	## 虚影池：同一建筑模型只实例化一次，按需扩容（最多 MAX_BATCH_CELLS 个）
	if _batch_root == null:
		_batch_root = Node3D.new()
		_batch_root.name = "BuildBatchPreviews"
		add_child(_batch_root)
	while _batch_previews.size() < count:
		var preview: BuildingPlacementPreview = BuildingPlacementPreview.new()
		preview.visible = false
		_batch_root.add_child(preview)
		preview.setup(_placement_data, false)
		_batch_previews.append(preview)


func _hide_batch_previews() -> void:
	for preview in _batch_previews:
		if is_instance_valid(preview):
			(preview as BuildingPlacementPreview).visible = false


func _cleanup_batch_previews() -> void:
	if _batch_root != null and is_instance_valid(_batch_root):
		_batch_root.queue_free()
	_batch_root = null
	_batch_previews.clear()
	_batch_cells.clear()
	_batch_states.clear()
	_batch_yaws.clear()
	_placement_batch = false


func _batch_yaws_for(cells: Array) -> Array:
	## 每段朝向沿网格线方向：横向 → 0，纵向 → 90°（木篱笆默认沿 X 展开）
	var yaws: Array = []
	var last: int = cells.size() - 1
	for i in cells.size():
		var prev: Vector2i = cells[maxi(i - 1, 0)]
		var next: Vector2i = cells[mini(i + 1, last)]
		var delta: Vector2i = next - prev
		yaws.append(0.0 if absi(delta.x) >= absi(delta.y) else PI * 0.5)
	return yaws


func _batch_evaluate(cells: Array, yaws: Array) -> Array:
	## 逐格状态：红=地形/占用不允许，灰=材料不足（按顺序累计），绿=可建
	var costs: Array = _building_costs(_placement_data)
	var remaining: Dictionary = {}
	for cost in costs:
		var item_id: String = str(cost.get("id", ""))
		remaining[item_id] = int(remaining.get(item_id, 0)) + player.get_item_count(item_id)
	var creative: bool = GameManager.is_creative()
	var states: Array = []
	for i in cells.size():
		var center: Vector3 = map_grid.cell_to_world(cells[i])
		if not _can_place_at(center, _placement_data, float(yaws[i])):
			states.append(BuildingPlacementPreview.Tint.INVALID)
			continue
		var affordable: bool = true
		if not creative:
			for cost in costs:
				var item_id: String = str(cost.get("id", ""))
				if int(remaining.get(item_id, 0)) < int(cost.get("count", 1)):
					affordable = false
					break
		if not affordable:
			states.append(BuildingPlacementPreview.Tint.UNAFFORDABLE)
			continue
		if not creative:
			for cost in costs:
				var item_id: String = str(cost.get("id", ""))
				remaining[item_id] = int(remaining.get(item_id, 0)) - int(cost.get("count", 1))
		states.append(BuildingPlacementPreview.Tint.VALID)
	return states


func _refresh_batch_previews() -> void:
	## 从锚点到鼠标格铺满虚影，并刷新每格的绿/灰/红状态
	if not _placement_batch or map_grid == null:
		return
	var cells: Array = map_grid.line_cells(_batch_anchor, _batch_end, MAX_BATCH_CELLS)
	var yaws: Array = _batch_yaws_for(cells)
	var states: Array = _batch_evaluate(cells, yaws)
	_batch_cells = cells
	_batch_yaws = yaws
	_batch_states = states
	_ensure_batch_pool(cells.size())
	for i in cells.size():
		var preview: BuildingPlacementPreview = _batch_previews[i]
		preview.visible = true
		preview.set_preview(map_grid.cell_to_world(cells[i]), float(yaws[i]))
		preview.set_tint(int(states[i]))
	for i in range(cells.size(), _batch_previews.size()):
		(_batch_previews[i] as BuildingPlacementPreview).visible = false


func _placement_begin_drag() -> void:
	## 左键按下：单建筑锁定位置进入旋转；批量建筑从当前格开始拖线
	if not _placement_active or _placement_ghost == null:
		return
	if _placement_batch:
		_placement_dragging = true
		_batch_anchor = map_grid.world_to_cell(_placement_base)
		_batch_end = _batch_anchor
		_refresh_batch_previews()
		if _batch_states.is_empty() or int(_batch_states[0]) != BuildingPlacementPreview.Tint.VALID:
			_placement_dragging = false
			_hide_batch_previews()
			_placement_ghost.visible = true
			_update_placement_validity()
			var reason: String = "game.building.invalid_position"
			if not _batch_states.is_empty() and int(_batch_states[0]) == BuildingPlacementPreview.Tint.UNAFFORDABLE:
				reason = "game.building.batch_no_materials"
			_show_toast(I18nManager.t(reason))
			return
		_placement_ghost.visible = false
		_refresh_hint_text()
		return
	if not _placement_valid:
		_show_toast(I18nManager.t("game.building.invalid_position"))
		return
	_placement_dragging = true
	_placement_locked = _placement_base
	_placement_ghost.set_preview(_placement_locked, _placement_yaw)
	_update_placement_validity()
	_refresh_hint_text()


func _placement_confirm() -> void:
	## 左键松开：批量建筑一次落成多个；单建筑按当前朝向放置
	if not _placement_active or not _placement_dragging:
		return
	if _placement_batch:
		_confirm_batch_placement()
		return
	var place_pos: Vector3 = _placement_locked
	var place_yaw: float = _placement_yaw
	var was_valid: bool = _placement_valid
	_placement_dragging = false
	if not was_valid:
		_show_toast(I18nManager.t("game.building.invalid_position"))
		_update_placement_ghost()
		_refresh_hint_text()
		return
	_finish_placement()				# 清理虚影
	if player != null:
		player.input_enabled = true	# 放置动作动画需要玩家操作恢复
	_place_from_selection(place_pos, place_yaw)
	_set_build_mode(false)


func _confirm_batch_placement() -> void:
	## 批量落成：只建造绿色格；灰（材料不足）/红（地形不允许）跳过
	var cells: Array = _batch_cells.duplicate()
	var yaws: Array = _batch_yaws.duplicate()
	var states: Array = _batch_states.duplicate()
	var data: Dictionary = _placement_data
	var build_indices: Array = []
	for i in states.size():
		if int(states[i]) == BuildingPlacementPreview.Tint.VALID:
			build_indices.append(i)
	var skipped: int = cells.size() - build_indices.size()
	# max_placed 上限裁剪
	var max_placed: int = int(data.get("max_placed", 99))
	if max_placed > 0:
		var capacity: int = max_placed - _count_placed_buildings(str(data.get("id", "")))
		if capacity < 0:
			capacity = 0
		if build_indices.size() > capacity:
			skipped += build_indices.size() - capacity
			build_indices.resize(capacity)
	if build_indices.is_empty():
		_show_toast(I18nManager.t("game.building.batch_none"))
		_placement_dragging = false
		_hide_batch_previews()
		if _placement_ghost != null:
			_placement_ghost.visible = true
		_update_placement_ghost()
		_refresh_hint_text()
		return
	# 建造体力：按落成数量扣除（不足则中止，保留虚影可重新确认）
	if player != null and not player.try_spend_stamina_action("build_cost", build_indices.size()):
		_placement_dragging = false
		_hide_batch_previews()
		if _placement_ghost != null:
			_placement_ghost.visible = true
		_update_placement_ghost()
		_refresh_hint_text()
		return
	# 一次性扣除总材料
	if not GameManager.is_creative():
		var costs: Array = _building_costs(data)
		var totals: Dictionary = {}
		for idx in build_indices:
			for cost in costs:
				var item_id: String = str(cost.get("id", ""))
				totals[item_id] = int(totals.get(item_id, 0)) + int(cost.get("count", 1))
		var total_costs: Array = []
		for item_id in totals.keys():
			total_costs.append({"id": item_id, "count": int(totals[item_id])})
		player.consume_materials(total_costs)
	# 批量生成
	for idx in build_indices:
		var center: Vector3 = map_grid.cell_to_world(cells[idx])
		_spawn_building_entity(data, center, float(yaws[idx]))
	var display_name: String = I18nManager.data_display_name(data, "game.building.name")
	if skipped > 0:
		_show_toast(I18nManager.t("game.building.batch_built_partial", {
			"count": build_indices.size(), "name": display_name, "skipped": skipped,
		}))
	else:
		_show_toast(I18nManager.t("game.building.batch_built", {
			"count": build_indices.size(), "name": display_name,
		}))
	_world_live_save_debounce = 3.0
	_finish_placement()
	_set_build_mode(false)


func _finish_placement() -> void:
	## 结束放置：清理虚影/批量虚影（取消 / 确认共用）
	if _placement_ghost != null and is_instance_valid(_placement_ghost):
		_placement_ghost.queue_free()
	_placement_ghost = null
	_cleanup_batch_previews()
	_placement_active = false
	_placement_dragging = false
	_placement_entry = ""
	_placement_data = {}
	_placement_valid = false
	_refresh_hint_text()


func _build_edit_panel(canvas: CanvasLayer) -> void:
	## 调试面板（Tab 开关：地形笔刷 + 相机调试 + 配置存取）
	## 布局（game-ui-ux）：左侧锚定自适应高度列 + 滚动容器防溢出；UITheme3D 统一样式；
	## 打开时聚焦首个控件（手柄可操作）；Tab 已由 _input 优先处理，焦点遍历不会吃掉切换键
	_edit_panel = PanelContainer.new()
	_edit_panel.name = "EditPanel"
	_edit_panel.add_theme_stylebox_override("panel", UITheme3D.hud_panel_style(0.82))
	_edit_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_edit_panel.anchor_bottom = 1.0
	_edit_panel.offset_left = 16
	_edit_panel.offset_top = 110
	_edit_panel.offset_right = 372
	_edit_panel.offset_bottom = -16
	_edit_panel.visible = false
	canvas.add_child(_edit_panel)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_edit_panel.add_child(scroll)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.name = "Content"
	vbox.add_theme_constant_override("separation", 8)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(vbox)

	var title: Label = UITheme3D.label(I18nManager.t("ui.debug.title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_edit_panel_title = title
	vbox.add_child(title)

	# ---- 创意模式开关（无限资源：制作/建造/耐久/状态均不消耗） ----
	var creative_check: CheckButton = CheckButton.new()
	_creative_check = creative_check
	creative_check.name = "CreativeCheck"
	creative_check.text = I18nManager.t("ui.debug.creative")
	creative_check.button_pressed = GameManager.is_creative()
	creative_check.toggled.connect(_set_creative_mode)
	vbox.add_child(creative_check)

	# ---- 相机调试区 ----
	var cam_title: Label = UITheme3D.label(I18nManager.t("ui.debug.camera"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_cam_title_label = cam_title
	vbox.add_child(cam_title)
	var dist_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(dist_row)
	var dist_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_dist_label = dist_label
	dist_label.custom_minimum_size = Vector2(120, 0)
	dist_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dist_row.add_child(dist_label)
	var dist_slider: HSlider = HSlider.new()
	_dist_slider = dist_slider
	dist_slider.min_value = 4.0
	dist_slider.max_value = 24.0
	dist_slider.step = 0.5
	dist_slider.custom_minimum_size = Vector2(180, 20)
	dist_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dist_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dist_slider.value_changed.connect(func(v: float) -> void:
		player.cam_distance = v
		player._apply_camera_mode()
		_sync_cam_labels())
	dist_row.add_child(dist_slider)
	var pitch_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(pitch_row)
	var pitch_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_pitch_deg_label = pitch_label
	pitch_label.custom_minimum_size = Vector2(120, 0)
	pitch_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pitch_row.add_child(pitch_label)
	var pitch_slider: HSlider = HSlider.new()
	_pitch_slider = pitch_slider
	pitch_slider.min_value = 25.0
	pitch_slider.max_value = 80.0
	pitch_slider.step = 1.0
	pitch_slider.custom_minimum_size = Vector2(180, 20)
	pitch_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pitch_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pitch_slider.value_changed.connect(func(v: float) -> void:
		player.cam_base_pitch = -deg_to_rad(v)
		player._cam_pitch = player.cam_base_pitch
		player._update_camera_rig()
		_sync_cam_labels())
	pitch_row.add_child(pitch_slider)
	_pitch_deg_label.text = I18nManager.t("ui.debug.pitch", {"deg": 45})
	var cam_height_label: Label = UITheme3D.label(
		I18nManager.t("ui.debug.camera_height", {"height": "9.4"}), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	cam_height_label.name = "CamHeight"
	vbox.add_child(cam_height_label)
	var cam_save_btn: Button = UITheme3D.ghost_button(I18nManager.t("ui.debug.save_camera"), Vector2(220, 36))
	_cam_save_btn = cam_save_btn
	cam_save_btn.pressed.connect(_save_camera_config)
	vbox.add_child(cam_save_btn)
	_cam_height_label = cam_height_label
	_dist_label = dist_label

	vbox.add_child(UITheme3D.divider(320.0))

	# ---- 地形笔刷区 ----
	var terrain_section: Label = UITheme3D.label(I18nManager.t("ui.debug.terrain_tools"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_terrain_section_label = terrain_section
	vbox.add_child(terrain_section)
	var tools_row: HBoxContainer = HBoxContainer.new()
	tools_row.add_theme_constant_override("separation", 6)
	vbox.add_child(tools_row)
	for tool_def in [["raise", "ui.debug.tool.raise"], ["lower", "ui.debug.tool.lower"], ["smooth", "ui.debug.tool.smooth"], ["paint", "ui.debug.tool.paint"]]:
		var btn: Button = UITheme3D.ghost_button(I18nManager.t(tool_def[1]), Vector2(74, 34))
		btn.toggle_mode = true
		btn.pressed.connect(_on_tool_pressed.bind(tool_def[0]))
		tools_row.add_child(btn)
		_tool_buttons[tool_def[0]] = btn

	# 涂刷目标：草 / 泥 / 沙 / 石
	var paint_row: HBoxContainer = HBoxContainer.new()
	paint_row.add_theme_constant_override("separation", 6)
	vbox.add_child(paint_row)
	for paint_def in [["grass", "ui.debug.paint.grass"], ["dirt", "ui.debug.paint.dirt"], ["sand", "ui.debug.paint.sand"], ["stone", "ui.debug.paint.stone"]]:
		var btn: Button = UITheme3D.ghost_button(I18nManager.t(paint_def[1]), Vector2(74, 34))
		btn.toggle_mode = true
		btn.pressed.connect(_on_paint_pressed.bind(paint_def[0]))
		paint_row.add_child(btn)
		_tool_buttons[paint_def[0]] = btn

	# 笔刷半径
	var radius_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(radius_row)
	var radius_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	radius_label.text = I18nManager.t("ui.debug.radius", {"radius": int(brush_radius)})
	_brush_radius_label = radius_label
	radius_label.custom_minimum_size = Vector2(120, 0)
	radius_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	radius_row.add_child(radius_label)
	var radius_slider: HSlider = HSlider.new()
	radius_slider.min_value = 2.0
	radius_slider.max_value = 15.0
	radius_slider.step = 1.0
	radius_slider.value = brush_radius
	radius_slider.custom_minimum_size = Vector2(180, 20)
	radius_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	radius_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	radius_slider.value_changed.connect(func(v: float) -> void:
		brush_radius = v
		radius_label.text = I18nManager.t("ui.debug.radius", {"radius": int(v)}))
	radius_row.add_child(radius_slider)

	# 笔刷强度
	var strength_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(strength_row)
	var strength_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	strength_label.text = I18nManager.t("ui.debug.strength", {"strength": "%.1f" % brush_strength})
	_brush_strength_label = strength_label
	strength_label.custom_minimum_size = Vector2(120, 0)
	strength_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	strength_row.add_child(strength_label)
	var strength_slider: HSlider = HSlider.new()
	strength_slider.min_value = 0.1
	strength_slider.max_value = 1.0
	strength_slider.step = 0.05
	strength_slider.value = brush_strength
	strength_slider.custom_minimum_size = Vector2(180, 20)
	strength_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strength_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	strength_slider.value_changed.connect(func(v: float) -> void:
		brush_strength = v
		strength_label.text = I18nManager.t("ui.debug.strength", {"strength": "%.1f" % v}))
	strength_row.add_child(strength_slider)

	# 演化高度（抬升/下陷按钮的单次幅度，制造悬崖用）
	var height_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(height_row)
	var height_label: Label = UITheme3D.label("", UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_brush_height_label = height_label
	height_label.text = I18nManager.t("ui.debug.height", {"height": int(brush_height)})
	height_label.custom_minimum_size = Vector2(120, 0)
	height_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	height_row.add_child(height_label)
	var height_slider: HSlider = HSlider.new()
	height_slider.min_value = 1.0
	height_slider.max_value = 15.0
	height_slider.step = 0.5
	height_slider.value = brush_height
	height_slider.custom_minimum_size = Vector2(180, 20)
	height_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	height_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	height_slider.value_changed.connect(func(v: float) -> void:
		brush_height = v
		height_label.text = I18nManager.t("ui.debug.height", {"height": int(v)}))
	height_row.add_child(height_slider)

	vbox.add_child(UITheme3D.divider(320.0))

	# ---- 一次性地形操作（当前鼠标指向处施加） ----
	var ops_section: Label = UITheme3D.label(I18nManager.t("ui.debug.ops"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_ops_section_label = ops_section
	vbox.add_child(ops_section)
	var ops_row: HBoxContainer = HBoxContainer.new()
	ops_row.add_theme_constant_override("separation", 6)
	vbox.add_child(ops_row)
	for op_def in [["raise_step", "ui.debug.op.raise"], ["lower_step", "ui.debug.op.lower"], ["ramp", "ui.debug.op.ramp"]]:
		var btn: Button = UITheme3D.ghost_button(I18nManager.t(op_def[1]), Vector2(100, 34))
		btn.pressed.connect(_apply_terrain_op.bind(op_def[0]))
		ops_row.add_child(btn)
		_tool_buttons[op_def[0]] = btn

	# 焦点环（手柄/键盘导航可见性）
	for btn_v in _tool_buttons.values():
		if btn_v is Button:
			(btn_v as Button).add_theme_stylebox_override("focus", UITheme3D.focus_ring())
	for btn_v in [cam_save_btn, creative_check]:
		if btn_v is Control:
			(btn_v as Control).add_theme_stylebox_override("focus", UITheme3D.focus_ring())
	for btn_v in ops_row.get_children():
		if btn_v is Button:
			(btn_v as Button).add_theme_stylebox_override("focus", UITheme3D.focus_ring())

	# 初始按钮状态
	_refresh_tool_buttons()


func _apply_terrain_op(mode: String) -> void:
	## 调试面板一次性地形操作：在当前鼠标指向的地形位置施加（抬升/下陷/连接缓坡）
	if player == null or terrain_world == null:
		return
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var origin: Vector3 = camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = camera.project_ray_normal(mouse_pos)
	var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
	if hit.is_empty():
		_show_toast(I18nManager.t("ui.debug.no_terrain"))
		return
	terrain_world.apply_brush(hit["position"], mode, brush_radius, 1.0, "", 0.0, brush_height)


func _refresh_tool_buttons() -> void:
	for tool_name in ["raise", "lower", "smooth", "paint"]:
		var btn: Button = _tool_buttons.get(tool_name, null)
		if btn != null:
			btn.button_pressed = (tool_name == brush_tool)
	for paint_name in ["grass", "dirt", "sand", "stone"]:
		var btn: Button = _tool_buttons.get(paint_name, null)
		if btn != null:
			btn.button_pressed = (paint_name == brush_paint)


func _on_tool_pressed(tool_name: String) -> void:
	brush_tool = tool_name
	_refresh_tool_buttons()


func _on_paint_pressed(paint_name: String) -> void:
	brush_paint = paint_name
	_refresh_tool_buttons()


# ---------- 模式切换与鼠标指令 ----------

func _input(event: InputEvent) -> void:
	## Esc 优先级：暂停菜单开 → 关 | 储物箱开 → 关 | 面板开 → 关面板 | 编辑/建造模式 → 退出 | 否则 → 暂停菜单
	if event.is_action_pressed("pause"):
		if _is_storage_open():
			_close_storage()
			get_viewport().set_input_as_handled()
			return
		if pause_menu != null and pause_menu.is_open():
			pause_menu.close()
		elif edit_mode:
			_set_edit_mode(false)
		elif build_mode:
			_set_build_mode(false)
		elif inventory_ui.is_open() or crafting_ui.is_open() or equipment_ui.is_open() \
				or talent_ui.is_open() or character_ui.is_open():
			_close_all_panels()
			player.input_enabled = true
		else:
			pause_menu.open()
			player.input_enabled = false
		get_viewport().set_input_as_handled()
		return
	## 暂停时屏蔽其余游戏输入
	if pause_menu != null and pause_menu.is_open():
		return
	# Q：丢弃当前快捷栏选中物品（技能物品受保护不可丢弃；面板/编辑/建造/放置期间不触发）
	if event.is_action_pressed("drop") and player != null and not _panels_open() \
			and not edit_mode and not build_mode and not _placement_active and not _held_place_active:
		_drop_selected_hotbar_item()
		get_viewport().set_input_as_handled()
		return
	# 互动键（默认 F / 可重绑定 interact_key；右键 interact 亦可）：按附近目标执行打开宝箱/储物箱、开关门
	if event.is_action_pressed("interact_key") or event.is_action_pressed("interact"):
		if not _panels_open() and not edit_mode and not build_mode and not _placement_active and not _held_place_active:
			var secondary_interact: bool = event.is_action_pressed("interact") and not event.is_action_pressed("interact_key")
			if _perform_interaction(secondary_interact):
				get_viewport().set_input_as_handled()
				return
	## 放置虚影中打开其他面板/编辑模式：先退出放置（恢复角色操作）
	var opens_ui: bool = event.is_action_pressed("inventory") or event.is_action_pressed("craft") \
			or event.is_action_pressed("toggle_equipment") or event.is_action_pressed("toggle_research") \
			or event.is_action_pressed("toggle_talents") or event.is_action_pressed("toggle_character") \
			or event.is_action_pressed("map") or event.is_action_pressed("toggle_edit")
	if _placement_active and opens_ui:
		_set_build_mode(false)
	## 用 _input 优先处理 Tab（编辑模式下面板控件会吃掉 Tab 的焦点切换）
	if event.is_action_pressed("toggle_edit"):
		_set_edit_mode(not edit_mode)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("inventory"):
		# B：背包开关（策划 §2.9.1）
		_toggle_inventory()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("craft"):
		# C：制作面板（与背包同时打开，随处可开，按附近制作站过滤配方）
		_toggle_crafting_pair()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_equipment"):
		# P：装备面板（与背包同时打开）
		_toggle_equipment_pair()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_research"):
		# K：科技/科研（占位，未开放）
		_show_toast(I18nManager.t("ui.hud.research_tooltip"))
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_talents"):
		# J：天赋面板（重复按关闭）
		_toggle_panel(talent_ui)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_character"):
		# G：角色数据面板（重复按关闭）
		_toggle_panel(character_ui)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_build"):
		_close_all_panels()
		_set_build_mode(not build_mode)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("map"):
		# M：大地图开关（与小地图按钮共用）
		_toggle_large_map()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("time_speed_toggle"):
		# T：昼夜演示变速 1x ↔ 60x（Phase 2 验证用）
		var scale_now: float = GameManager.game_time_scale
		GameManager.game_time_scale = 60.0 if scale_now < 2.0 else 1.0
		_hint_label.text = I18nManager.t("game.hud.time_scale", {"scale": int(GameManager.game_time_scale)})
		get_viewport().set_input_as_handled()


func _toggle_inventory() -> void:
	if inventory_ui == null:
		return
	if inventory_ui.is_open():
		_close_all_panels()
		player.input_enabled = not (edit_mode or build_mode)
		return
	_close_all_panels()
	_set_build_mode(false)
	inventory_ui.open()
	player.input_enabled = false


func _toggle_crafting_pair() -> void:
	## 制作面板 + 背包同时打开；再次按 C / 关闭时一起收起
	if crafting_ui == null or inventory_ui == null:
		return
	if crafting_ui.is_open():
		_close_all_panels()
		player.input_enabled = not (edit_mode or build_mode)
		return
	_close_all_panels()
	_set_build_mode(false)
	crafting_ui.open()
	inventory_ui.open()
	player.input_enabled = false


func _toggle_equipment_pair() -> void:
	## 装备面板 + 背包同时打开；储物箱打开时保留储物箱/背包，仅切换装备面板
	if equipment_ui == null or inventory_ui == null:
		return
	if equipment_ui.is_open():
		if _is_storage_open():
			equipment_ui.close()
			return
		_close_all_panels()
		player.input_enabled = not (edit_mode or build_mode)
		return
	if _is_storage_open():
		equipment_ui.open()
		player.input_enabled = false
		return
	_close_all_panels()
	_set_build_mode(false)
	equipment_ui.open()
	inventory_ui.open()
	player.input_enabled = false


func _on_inventory_closed() -> void:
	## 关闭背包时连带关闭制作/装备面板（它们是成对打开的）
	if crafting_ui != null and crafting_ui.is_open():
		crafting_ui.close()
	if equipment_ui != null and equipment_ui.is_open():
		equipment_ui.close()


func _on_panel_closed() -> void:
	## 面板关闭：若无其他面板打开则恢复操作（大地图/暂停菜单也属于打开态）
	if _is_storage_open():
		return
	if inventory_ui != null and inventory_ui.is_open():
		return
	if _storage_open_prop != null:
		_storage_open_prop = null
		_world_live_save_debounce = 3.0
	if crafting_ui != null and crafting_ui.is_open():
		return
	if equipment_ui != null and equipment_ui.is_open():
		return
	if talent_ui != null and talent_ui.is_open():
		return
	if character_ui != null and character_ui.is_open():
		return
	if large_map != null and large_map.is_open():
		return
	if pause_menu != null and pause_menu.is_open():
		return
	player.input_enabled = not (edit_mode or build_mode)
	_refresh_held_place_ghost()


func _toggle_large_map() -> void:
	## 大地图开关（M 键 / 小地图按钮共用）
	if large_map == null or player == null:
		return
	if large_map.is_open():
		large_map.close()
		return
	if edit_mode or build_mode or (pause_menu != null and pause_menu.is_open()):
		return
	_close_all_panels()
	large_map.open()
	player.input_enabled = false


func _toggle_panel(panel: CanvasLayer) -> void:
	## 面板开关语义：重复点击/按快捷键关闭（用户反馈 1）
	if panel == null:
		return
	if panel.is_open():
		panel.close()
		return
	_close_all_panels()
	panel.open()
	player.input_enabled = false


func _close_all_panels() -> void:
	## 面板互斥：关闭全部 UI 面板（开新面板前调用）
	if inventory_ui != null and inventory_ui.is_open():
		inventory_ui.close()
	if crafting_ui != null and crafting_ui.is_open():
		crafting_ui.close()
	if equipment_ui != null and equipment_ui.is_open():
		equipment_ui.close()
	if talent_ui != null and talent_ui.is_open():
		talent_ui.close()
	if character_ui != null and character_ui.is_open():
		character_ui.close()
	if large_map != null and large_map.is_open():
		large_map.close()
	if _is_storage_open():
		_close_storage()


func _return_to_main_menu() -> void:
	## 暂停菜单返回：先持久化（世界态 + 角色态）再回主菜单
	_flush_async_saves()
	_save_world_live()
	_save_current_character_world_state()
	GameManager.return_to_main_menu()
	SceneSwitcher.change_scene_to_file("res://Scenes/MainMenu.tscn")


# ---------- 泰拉瑞亚式持久层（世界态 / 角色态） ----------

func _build_world_live_state() -> Dictionary:
	## 世界态快照（仅在主线程收集；交给后台线程后不再修改其内容）
	return {
		"version": 2,
		"bounds": [terrain_world.world_bounds.x, terrain_world.world_bounds.y],
		"game_time": GameManager.game_time,
		"time": time_system.get_season_archive_snapshot(),
		"terrain": terrain_world.get_save_snapshot(),
		"explored": terrain_world.get_explored_snapshot(),
		"grid": map_grid.get_save_snapshot() if map_grid != null else {},
		"entities": _collect_entities_snapshot(),
		"crop_sim": map_crop_sim.get_save_snapshot() if map_crop_sim != null else {},
		"flags": _world_flags.duplicate(true),
	}


func _save_world_live() -> void:
	## 世界态同步保存（返回主菜单/退出/测试用）：先等待后台任务，确保写入顺序
	if not (GameManager.current_world_meta is Dictionary) or (GameManager.current_world_meta as Dictionary).is_empty():
		return
	_flush_world_save_async()
	SaveSystem.save_world_live(_world_id(), _build_world_live_state())
	_touch_world_meta()


func _save_world_live_async() -> void:
	## 自动保存/去抖保存：JSON 序列化与写盘在后台线程，避免主线程卡顿
	if not (GameManager.current_world_meta is Dictionary) or (GameManager.current_world_meta as Dictionary).is_empty():
		return
	if _world_save_task_id >= 0:
		_world_save_dirty = true
		return
	var world_id: String = _world_id()
	var state: Dictionary = _build_world_live_state()
	_world_save_pending_id = world_id
	_async_world_save_count += 1
	_world_save_task_id = SaveSystem.save_world_live_async(world_id, state)
	if _world_save_task_id < 0:
		_world_save_pending_id = ""
		return
	_touch_world_meta()


func _flush_world_save_async() -> void:
	if _world_save_task_id >= 0:
		SaveSystem.finish_world_live_async(_world_save_pending_id, _world_save_task_id)
		_world_save_task_id = -1
		_world_save_pending_id = ""
	_world_save_dirty = false


func _flush_async_saves() -> void:
	## 场景退出/返回主菜单：等待后台写盘结束，避免存档截断
	_flush_world_save_async()
	if _preview_task_id >= 0:
		SaveSystem.finish_world_preview_async(_preview_task_id)
		_preview_task_id = -1
	_preview_capture_pending = false


func _poll_async_saves() -> void:
	if _world_save_task_id >= 0 and SaveSystem.is_async_task_completed(_world_save_task_id):
		var ok: bool = SaveSystem.finish_world_live_async(_world_save_pending_id, _world_save_task_id)
		_world_save_task_id = -1
		_world_save_pending_id = ""
		if _autosave_toast_pending:
			_autosave_toast_pending = false
			if ok:
				_show_toast(I18nManager.t("game.save.autosaved"))
		if _world_save_dirty:
			_world_save_dirty = false
			_save_world_live_async()
	if _preview_task_id >= 0 and SaveSystem.is_async_task_completed(_preview_task_id):
		SaveSystem.finish_world_preview_async(_preview_task_id)
		_preview_task_id = -1
		_preview_capture_pending = false


func _touch_world_meta() -> void:
	## 更新世界卡片元信息（最后游玩时间 / 游戏日），随自动保存刷新
	if not (GameManager.current_world_meta is Dictionary) or (GameManager.current_world_meta as Dictionary).is_empty():
		return
	var meta: Dictionary = (GameManager.current_world_meta as Dictionary).duplicate(true)
	meta["last_played_at"] = int(Time.get_unix_time_from_system())
	meta["game_day"] = time_system.get_day()
	if SaveSystem.save_world_meta(_world_id(), meta):
		GameManager.current_world_meta = meta


func _capture_world_preview() -> void:
	## 世界预览截图（世界选择卡片用）：隐藏 HUD 一帧后抓取画面，随自动存档更新
	if _preview_capture_pending or player == null or is_inside_tree() == false:
		return
	# 只有从主菜单选定世界进入时才写预览（直接启动 3D 场景/无头冒烟不产生存档写入）
	if not (GameManager.current_world_meta is Dictionary) or (GameManager.current_world_meta as Dictionary).is_empty():
		return
	_preview_capture_pending = true
	var world_id: String = _world_id()
	await RenderingServer.frame_post_draw
	var hud_was_visible: bool = _hud_canvas != null and _hud_canvas.visible
	if _hud_canvas != null:
		_hud_canvas.visible = false
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if _hud_canvas != null:
		_hud_canvas.visible = hud_was_visible
	if img == null or img.is_empty():
		_preview_capture_pending = false
		return
	_preview_task_id = SaveSystem.save_world_preview_async(world_id, img)
	if _preview_task_id < 0:
		_preview_capture_pending = false


func _load_world_live() -> bool:
	## 载入世界态；返回是否恢复了世界实体（决定是否需要首次散布采集物）
	var live: Dictionary = SaveSystem.load_world_live(_world_id())
	if live.is_empty():
		return false
	terrain_world.restore_from_snapshot(live.get("terrain", {}))
	terrain_world.restore_explored_snapshot(live.get("explored", {}))
	if map_grid != null:
		map_grid.restore_from_snapshot(live.get("grid", {}))
	GameManager.game_time = float(live.get("game_time", 0.0))
	time_system.restore_season_archive(live.get("time", {}))
	var flags_v = live.get("flags", {})
	if flags_v is Dictionary:
		_world_flags = flags_v
	if map_crop_sim != null:
		var sim_v = live.get("crop_sim", null)
		if sim_v is Dictionary and not (sim_v as Dictionary).is_empty():
			map_crop_sim.restore_from_snapshot(sim_v as Dictionary)
		else:
			map_crop_sim.mark_claimed_from_flags(_world_flags)
	return _restore_entities(live.get("entities", {}))


# ---------- 世界实体持久化（建筑 / 采集物 / 掉落物 = 世界"单位"） ----------

func _collect_entities_snapshot() -> Dictionary:
	var props: Array = []
	for node in get_tree().get_nodes_in_group("world_props"):
		if not (node is WorldProp):
			continue
		var p: WorldProp = node
		var pos: Vector3 = p.global_position
		var prop_entry: Dictionary = {
			"kind": p.kind,
			"object_id": str(p.object_data.get("id", "")),
			"plant": p.plant_data.duplicate(true),
			"pos": [pos.x, pos.y, pos.z],
			"hp": p.hp,
			"max_hp": p.max_hp,
			"growth": p.growth_progress,
			"planted": p.is_planted,
			"mature": p.is_mature,
			"planted_in_plot": p.planted_in_plot,
			"germinated": p.germinated,
			"buried_seed": p.buried_seed,
			"germ_timer": p.germ_timer,
		}
		if p.kind == WorldProp.Kind.CHEST:
			prop_entry["object_data"] = p.object_data.duplicate(true)		# 补给箱 fixed_loot 随箱持久化
		props.append(prop_entry)
	var buildings: Array = []
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if not (node is Node3D):
			continue
		var pos: Vector3 = (node as Node3D).global_position
		if node is CampfireProp:
			buildings.append({"type": "campfire", "id": "building.campfire", "pos": [pos.x, pos.y, pos.z],
				"hp": (node as CampfireProp).hp, "rot": (node as Node3D).rotation.y})
		elif node is BuildingProp:
			var bp: BuildingProp = node as BuildingProp
			var b_entry: Dictionary = {"type": "building", "id": str(bp.building_data.get("id", "")),
				"pos": [pos.x, pos.y, pos.z], "hp": bp.hp, "rot": (node as Node3D).rotation.y}
			if bp.has_usable_door():
				b_entry["open"] = bp.is_open
			if int(bp.building_data.get("storage_slots", 0)) > 0:
				b_entry["storage"] = bp.storage_items.duplicate(true)
			buildings.append(b_entry)
	var pickups: Array = []
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if node is ItemPickup:
			var pos: Vector3 = (node as Node3D).global_position
			pickups.append({
				"item": (node as ItemPickup).item_data.duplicate(true),
				"pos": [pos.x, pos.y, pos.z],
				"lifetime": (node as ItemPickup).lifetime,
				"age": (node as ItemPickup)._age,
			})
	var placed: Array = []
	for node in get_tree().get_nodes_in_group("placed_items3d"):
		if node is PlacedItemProp:
			var pos: Vector3 = (node as Node3D).global_position
			var pq: Quaternion = (node as Node3D).global_transform.basis.get_rotation_quaternion()
			placed.append({
				"item": (node as PlacedItemProp).item_data.duplicate(true),
				"pos": [pos.x, pos.y, pos.z],
				"rot": (node as Node3D).rotation.y,
				"quat": [pq.x, pq.y, pq.z, pq.w],
				"wall_mounted": (node as PlacedItemProp).wall_mounted,
			})
	return {"props": props, "buildings": buildings, "pickups": pickups, "placed": placed}


func _restore_entities(snapshot: Dictionary) -> bool:
	## 从世界态恢复实体；返回是否恢复出至少一个实体
	if not (snapshot is Dictionary):
		return false
	var props: Array = snapshot.get("props", [])
	var buildings: Array = snapshot.get("buildings", [])
	var pickups: Array = snapshot.get("pickups", [])
	var placed_items: Array = snapshot.get("placed", [])
	if props.is_empty() and buildings.is_empty() and pickups.is_empty() and placed_items.is_empty():
		return false
	# 清空当前程序生成的实体（采集物散布 / 演示篝火），避免与存档重复
	for group in ["world_props", "buildings3d", "item_pickups", "placed_items3d"]:
		for node in get_tree().get_nodes_in_group(group):
			node.queue_free()
	if map_grid != null:
		map_grid.clear_occupancy()
	var restored: int = 0
	for entry in props:
		if not (entry is Dictionary):
			continue
		var kind: int = int(entry.get("kind", WorldProp.Kind.TREE))
		var p: WorldProp = WorldProp.new()
		if kind == WorldProp.Kind.CROP:
			var plant_val: Variant = entry.get("plant", {})
			var plant: Dictionary = plant_val if plant_val is Dictionary else {}
			if plant.is_empty():
				continue
			p.setup_plant(plant)
			p.is_planted = bool(entry.get("planted", true))
			p.growth_progress = float(entry.get("growth", 0.0))
			p.is_mature = bool(entry.get("mature", false))
			p.planted_in_plot = bool(entry.get("planted_in_plot", true))
			p.germinated = bool(entry.get("germinated", p.is_mature))
			p.buried_seed = bool(entry.get("buried_seed", false))
			p.germ_timer = float(entry.get("germ_timer", 0.0))
			p.map_grid = map_grid
			p.cell_temperature = cell_temperature
			p._stage_index = p.current_stage()
		else:
			var data: Dictionary = {}
			if kind == WorldProp.Kind.PLOT:
				data = {"id": "farm.plot", "name": "耕地"}
			else:
				var result = DataRegistry.get_data("objects", str(entry.get("object_id", "")))
				if result is Dictionary:
					data = result
				if kind == WorldProp.Kind.CHEST and entry.get("object_data", null) is Dictionary \
						and not (entry["object_data"] as Dictionary).is_empty():
					data = (entry["object_data"] as Dictionary).duplicate(true)		# 恢复宝箱内容（fixed_loot）
			if data.is_empty():
				continue
			p.setup_object(data, kind)
		p.hp = float(entry.get("hp", p.hp))
		p.max_hp = float(entry.get("max_hp", p.max_hp))
		if p.map_grid == null:
			p.map_grid = map_grid
		p.cell_temperature = cell_temperature
		p.prop_destroyed.connect(_on_prop_destroyed)
		add_child(p)
		var pos: Array = entry.get("pos", [])
		if pos.size() == 3:
			var world_pos: Vector3 = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
			if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(world_pos.x, world_pos.z):
				p.queue_free()
				continue
			p.global_position = world_pos
		# 作物：按恢复的生长进度刷新视觉（成熟结果/缩放），否则会停在幼苗默认比例
		if kind == WorldProp.Kind.CROP:
			p._refresh_crop_visual()
		restored += 1
	for entry in buildings:
		if not (entry is Dictionary):
			continue
		var pos: Array = entry.get("pos", [])
		if pos.size() != 3:
			continue
		var world_pos: Vector3 = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(world_pos.x, world_pos.z):
			continue
		if str(entry.get("type", "")) == "campfire":
			var fire: CampfireProp = CampfireProp.new()
			fire.destroyed.connect(_on_building_destroyed)
			add_child(fire)
			fire.hp = clampf(float(entry.get("hp", fire.max_hp)), 1.0, fire.max_hp)
			fire.global_position = world_pos
			fire.rotation.y = float(entry.get("rot", 0.0))
			if map_grid != null and not fire.building_data.is_empty():
				map_grid.occupy_cells(building_cells_for(world_pos, fire.building_data, fire.rotation.y), "building.campfire")
			restored += 1
		else:
			var result = DataRegistry.get_data("buildings", str(entry.get("id", "")))
			if not (result is Dictionary) or (result as Dictionary).is_empty():
				continue
			var prop: BuildingProp = BuildingProp.new()
			prop.setup(result)
			prop.hp = clampf(float(entry.get("hp", prop.max_hp)), 1.0, prop.max_hp)
			if entry.get("storage", null) is Array:
				prop.storage_items = (entry["storage"] as Array).duplicate(true)
			prop.destroyed.connect(_on_building_destroyed)
			add_child(prop)
			prop.global_position = world_pos
			prop.rotation.y = float(entry.get("rot", 0.0))
			if bool(entry.get("open", false)):
				prop.set_door_open(true, true)
			if map_grid != null:
				map_grid.occupy_cells(building_cells_for(world_pos, result, prop.rotation.y), str(result.get("id", "")))
			restored += 1
	for entry in pickups:
		if not (entry is Dictionary):
			continue
		var item_val: Variant = entry.get("item", {})
		var item: Dictionary = item_val if item_val is Dictionary else {}
		var pos: Array = entry.get("pos", [])
		if item.is_empty() or pos.size() != 3:
			continue
		var world_pos: Vector3 = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(world_pos.x, world_pos.z):
			continue
		var pickup: ItemPickup = ItemPickup.new()
		pickup.setup(item)
		pickup.lifetime = float(entry.get("lifetime", -1.0))
		pickup._age = float(entry.get("age", 0.0))
		add_child(pickup)
		pickup.global_position = world_pos
		restored += 1
	for entry in placed_items:
		if not (entry is Dictionary):
			continue
		var item_val: Variant = entry.get("item", {})
		var item: Dictionary = item_val if item_val is Dictionary else {}
		var pos: Array = entry.get("pos", [])
		if item.is_empty() or pos.size() != 3:
			continue
		var world_pos: Vector3 = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(world_pos.x, world_pos.z):
			continue
		var placed_prop: PlacedItemProp = PlacedItemProp.new()
		placed_prop.setup(item)
		placed_prop.wall_mounted = bool(entry.get("wall_mounted", false))
		placed_prop.destroyed.connect(_on_placed_item_destroyed)
		add_child(placed_prop)
		var qv = entry.get("quat", null)
		if qv is Array and (qv as Array).size() == 4:
			var q: Quaternion = Quaternion(float((qv as Array)[0]), float((qv as Array)[1]),
				float((qv as Array)[2]), float((qv as Array)[3]))
			placed_prop.global_transform = Transform3D(Basis(q), world_pos)
		else:
			placed_prop.global_position = world_pos
			placed_prop.rotation.y = float(entry.get("rot", 0.0))
		restored += 1
	return restored > 0


func _save_current_character_world_state() -> void:
	## 人物存档（泰拉瑞亚式）：随身进度写回角色文件；世界文件只保留位置/复活点
	var char_id: String = ""
	if GameManager.current_character is Dictionary:
		char_id = str(GameManager.current_character.get("char_id", ""))
	if char_id == "" or player == null:
		return
	SaveSystem.save_world_character(_world_id(), char_id, {
		"position": [player.global_position.x, player.global_position.y, player.global_position.z],
		"respawn_point": [player.respawn_point.x, player.respawn_point.y, player.respawn_point.z],
		"arrival": {
			"type": arrival_point_type,
			"position": [arrival_point_position.x, arrival_point_position.y, arrival_point_position.z],
		},
	})
	var last_world_id: String = str(GameManager.current_world_meta.get("world_id", "")) if GameManager.current_world_meta is Dictionary else ""
	var prev_play_time: float = 0.0
	if GameManager.current_character is Dictionary:
		prev_play_time = float(GameManager.current_character.get("play_time", 0.0))
	var runtime: Dictionary = {
		"inventory": player.inv.get_save_snapshot(),
		"equipment": player.get_equipment_snapshot(),
		"talents": player.talents.duplicate(true),
		"hp": player.hp,
		"status": player.get_statuses_snapshot(),
		"ability": player.get_ability_snapshot(),
		"last_played_world": last_world_id,
		"play_time": prev_play_time + _char_session_seconds,
		"updated_at": int(Time.get_unix_time_from_system()),
	}
	if SaveSystem.save_character_runtime(char_id, runtime):
		GameManager.current_character.merge(runtime, true)
		_char_session_seconds = 0.0


func _load_current_character_world_state() -> void:
	## 人物随身进度（背包/装备/天赋/生命/状态）从角色文件恢复 → 再恢复世界内位置/复活点
	var char_data: Dictionary = GameManager.current_character if GameManager.current_character is Dictionary else {}
	var char_id: String = str(char_data.get("char_id", ""))
	if char_data.has("inventory"):
		player.inv.restore_from_snapshot(char_data.get("inventory", {}))
		player.restore_equipment(char_data.get("equipment", {}))
		player.talents = (char_data.get("talents", []) as Array).duplicate(true)
		player._recalc_talent_bonus()
		player.hp = minf(float(char_data.get("hp", player.max_hp)), player.max_hp)
		player.hp_changed.emit(player.hp, player.max_hp)
		var status: Dictionary = char_data.get("status", {})
		if status is Dictionary:
			player.apply_statuses_snapshot(status)
	elif not _char_has_chosen_innate():
		# 仅无先天选择的旧/测试角色补随机开局天赋；有先天者天赋已按创建选择发放
		player.grant_starter_talents()
	var ability_v = char_data.get("ability", null)
	if ability_v is Dictionary:
		player.apply_ability_snapshot(ability_v as Dictionary)
	if ability_system != null:
		ability_system.refresh_player_derived()
	player.refresh_inventory_capacity()
	if char_id == "":
		return
	var state: Dictionary = SaveSystem.load_world_character(_world_id(), char_id)
	if state.is_empty():
		return
	var pos_arr: Array = state.get("position", [])
	if pos_arr is Array and pos_arr.size() == 3:
		var restored_pos: Vector3 = Vector3(float(pos_arr[0]), float(pos_arr[1]) + 0.2, float(pos_arr[2]))
		player.global_position = terrain_world.clamp_to_bounds(restored_pos, 1.0)
	var respawn_arr: Array = state.get("respawn_point", [])
	if respawn_arr is Array and respawn_arr.size() == 3:
		player.respawn_point = Vector3(float(respawn_arr[0]), float(respawn_arr[1]), float(respawn_arr[2]))


func _try_creative_teleport(event: InputEvent) -> bool:
	## 创造模式瞬移：右键点地面（§12.4）
	if not (event is InputEventMouseButton) or not (event as InputEventMouseButton).pressed \
			or (event as InputEventMouseButton).button_index != MOUSE_BUTTON_RIGHT:
		return false
	if get_viewport().gui_get_hovered_control() != null:
		return false
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return false
	var origin: Vector3 = camera.project_ray_origin((event as InputEventMouseButton).position)
	var dir: Vector3 = camera.project_ray_normal((event as InputEventMouseButton).position)
	var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
	if hit.is_empty():
		return false
	player.teleport_to(hit["position"])
	_show_toast(I18nManager.t("game.creative.teleported"))
	get_viewport().set_input_as_handled()
	return true


func _unhandled_input(event: InputEvent) -> void:	## 正常模式左键路由（策划 ⚡.2 / §2.19.6）：
	## 左键固定朝角色面前使用当前物品：近战前方扫击 / 远程向前发射 / 技能朝前施放；
	## 建造模式按点击位置放置；钓竿/召唤/食物保留原交互；非武器手持可点建筑/作物交互
	if edit_mode or player == null or terrain_world == null:
		return
	if _is_storage_open():
		return
	if inventory_ui != null and (inventory_ui.is_open() or crafting_ui.is_open() or equipment_ui.is_open()):
		return
	# 建造虚影放置：左键按下锁定 → 按住移动鼠标调朝向 → 松开确认；右键取消
	if _placement_active:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_placement_begin_drag()
				else:
					_placement_confirm()
				get_viewport().set_input_as_handled()
				return
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				_set_build_mode(false)
				_show_toast(I18nManager.t("game.building.placement_cancelled"))
				get_viewport().set_input_as_handled()
				return
		elif event is InputEventMouseMotion and _placement_dragging and not _placement_batch:
			_placement_yaw = fposmod(_placement_yaw + (event as InputEventMouseMotion).relative.x * 0.012, TAU)
			if _placement_ghost != null:
				_placement_ghost.set_preview(_placement_locked, _placement_yaw)
			_update_placement_validity()
			get_viewport().set_input_as_handled()
		return
	# 手持放置物/种子：左键放置（虚影跟随，绿/红）
	if _held_place_active:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			if get_viewport().gui_get_hovered_control() == null:
				_place_held_placeable()
				get_viewport().set_input_as_handled()
				return
		if event is InputEventMouseButton:
			return
	# 创造模式：右键地面瞬移（§12.4）
	if GameManager.is_creative() and _try_creative_teleport(event):
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if get_viewport().gui_get_hovered_control() != null:
			return
		var camera: Camera3D = player.get_camera()
		if camera == null:
			return
		var origin: Vector3 = camera.project_ray_origin(event.position)
		var dir: Vector3 = camera.project_ray_normal(event.position)
		var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
		if hit.is_empty():
			return
		var collider: Object = hit.get("collider")
		# 建造-出售模式（命令与征服式）：点击建筑返还全部材料
		if build_mode and _build_sell_mode:
			if collider is BuildingProp or collider is CampfireProp:
				_sell_building(collider as Node3D)
			else:
				_show_toast(I18nManager.t("game.building.sell_click"))
			get_viewport().set_input_as_handled()
			return
		# 选中钓竿 + 点击水面 → 甩竿/收竿/起竿（内容体系 §4.3）；结冰水面禁止
		var held: Dictionary = player.get_hotbar_selected_item()
		var held_id: String = str(held.get("id", ""))
		if held_id.begins_with("tool."):
			var held_data = DataRegistry.get_data("tools", held_id)
			if held_data is Dictionary and (held_data as Dictionary).has("fishing"):
				var hit_pos: Vector3 = hit.get("position", Vector3.ZERO)
				if cell_temperature != null and cell_temperature.is_water_frozen_at(hit_pos.x, hit_pos.z):
					_show_toast(I18nManager.t("game.fishing.frozen"))
					get_viewport().set_input_as_handled()
					return
				if player.try_fishing_click(hit["position"]):
					get_viewport().set_input_as_handled()
					return
		# 召唤物：选中图腾/暗影眼球点击地面 → 召唤 Boss（内容体系 §13）
		if _try_summon_boss(held_id, hit["position"]):
			get_viewport().set_input_as_handled()
			return
		# 选中可烹饪食材 + 点击篝火 → 开始烹饪（内容体系 §8.2，优先于食物生食）
		if collider is CampfireProp and _try_start_campfire_cook(collider as CampfireProp):
			AudioManager.play_sfx("eat")
			get_viewport().set_input_as_handled()
			return
		# 选中晶核 → 左键使用（未觉醒：尝试觉醒；已觉醒：经验满时消耗同系晶核升级）
		var held_core: Dictionary = player.get_hotbar_selected_item()
		if _try_use_ability_core(held_core):
			get_viewport().set_input_as_handled()
			return
		# 选中食物/消耗品 → 左键使用（§2.11 状态系统：饱食/饥渴/回血）
		var selected_item: Dictionary = player.get_hotbar_selected_item()
		var selected_cat: String = str(selected_item.get("category", ""))
		var selected_type: String = str(selected_item.get("type", ""))
		if selected_cat in ["food", "consumable"] or selected_type in ["food", "consumable"]:
			if player.is_action_busy():
				return
			if not player.consume_food_with_action(selected_item):
				player.consume_food(selected_item)
				player.consume_item(str(selected_item.get("id", "")), 1)
				AudioManager.play_sfx("eat")
			get_viewport().set_input_as_handled()
			return
		# 选中被动技能：已自动生效，点击给一次反馈视觉
		if SkillResolver.is_passive(selected_item) and str(selected_item.get("id", "")).begins_with("ability."):
			SkillVfx.spawn_ring(player.get_parent(), player.global_position, 1.2, SkillResolver.color_for(selected_item), 0.5)
			SkillVfx.spawn_particles(player.get_parent(), player.global_position + Vector3(0, 0.8, 0), SkillResolver.color_for(selected_item), 10, 2.0, 0.5)
			_show_toast(I18nManager.t("game.skill.passive_active", {"name": I18nManager.data_display_name(selected_item, "?")}))
			get_viewport().set_input_as_handled()
			return
		# 选中主动技能 → 朝面前施放（不再以点击位置为目标）
		if player.is_active_skill_item(selected_item):
			if player.is_action_busy():
				return
			var target_pos: Vector3 = _skill_cast_target(selected_item)
			var cast_ok: bool = player.cast_skill_with_action(selected_item, target_pos, null)
			if not cast_ok:
				_show_toast(I18nManager.t("game.skill.energy_or_cooldown"))
			get_viewport().set_input_as_handled()
			return
		# 建造模式：点地面放置
		if build_mode and _build_selection != "":
			if collider is WorldProp and (collider as WorldProp).kind == WorldProp.Kind.PLOT and str(_build_selection).ends_with("_seed"):
				_try_plant_with_action(collider, _build_selection)
				get_viewport().set_input_as_handled()
				return
			if collider is WorldProp:
				get_viewport().set_input_as_handled()
				return	# 点在物件上不放置
			_place_from_selection(hit["position"])
			get_viewport().set_input_as_handled()
			return
		# 非武器手持：保留建筑/作物点击交互（武器手持时左键一律向前挥击）
		if not _is_combat_item(selected_item):
			if collider is BuildingProp:
				var building: BuildingProp = collider as BuildingProp
				var handled: bool = false
				if str(building.building_data.get("id", "")) == "building.spawn_point" \
						and building.global_position.distance_to(player.global_position) <= 3.5:
					player.respawn_point = building.global_position + Vector3(0, 0.2, 0)
					_show_toast(I18nManager.t("game.respawn.set"))
					AudioManager.play_sfx("levelup")
					handled = true
				elif str(building.building_data.get("id", "")) == "building.stove" \
						and building.global_position.distance_to(player.global_position) <= 3.5:
					crafting_ui.open()
					handled = true
				if handled:
					get_viewport().set_input_as_handled()
					return
			elif collider is WorldProp:
				var prop: WorldProp = collider as WorldProp
				if prop.kind == WorldProp.Kind.CROP \
						or (prop.kind == WorldProp.Kind.PLOT and build_mode and _build_selection.ends_with("_seed")):
					_handle_prop_click(prop)
					get_viewport().set_input_as_handled()
					return
		# 默认：左键 = 朝角色面前使用当前武器（近战挥击 / 远程发射，碰撞由武器属性决定）
		player.attack_forward()
		get_viewport().set_input_as_handled()


func _skill_cast_target(item: Dictionary) -> Vector3:
	## 主动技能落点：第一人称取屏幕中心准心命中点（含高度），第三人称取面朝方向固定距离
	var cast_dist: float = clampf(float(item.get("base_range", 6.0)), 2.0, 12.0)
	if not player.is_first_person:
		var forward: Vector3 = -player.global_transform.basis.z
		forward.y = 0.0
		if forward.length_squared() < 0.001:
			forward = Vector3.FORWARD
		forward = forward.normalized()
		var target_pos: Vector3 = player.global_position + forward * cast_dist
		target_pos.y = terrain_world.get_height(target_pos.x, target_pos.z)
		return target_pos
	var camera: Camera3D = player.get_camera()
	if camera != null:
		var center: Vector2 = get_viewport().get_visible_rect().size * 0.5
		var from: Vector3 = camera.project_ray_origin(center)
		var dir: Vector3 = camera.project_ray_normal(center)
		var hit: Dictionary = terrain_world.raycast_terrain(from, dir, 200.0, player.get_rid())
		if not hit.is_empty():
			return hit["position"]
	var aim: Vector3 = player.get_aim_direction()
	return player.global_position + aim * cast_dist


func _auto_repeat_primary() -> void:
	## 按住左键连续使用：武器/工具持续挥击、主动技能冷却结束自动续放；食物/建造/钓鱼等仍为单击一次
	var item: Dictionary = player.get_hotbar_selected_item()
	if SkillResolver.is_passive(item):
		return
	if player.is_active_skill_item(item):
		if player.is_action_busy():
			return
		player.cast_skill_with_action(item, _skill_cast_target(item), null)
		return
	if item.is_empty() or _is_combat_item(item):
		player.attack_forward()


func _handle_prop_click(prop: WorldProp) -> void:
	match prop.kind:
		WorldProp.Kind.TREE, WorldProp.Kind.ROCK, WorldProp.Kind.STUMP:
			# 采集：走近自动挥击（与战斗同一 attack move 流程）
			player.set_attack_target(prop)
			_show_move_marker(prop.global_position, Color(0.9, 0.7, 0.2))
		WorldProp.Kind.PLOT:
			if build_mode and _build_selection.ends_with("_seed"):
				_try_plant_with_action(prop, _build_selection)
			else:
				_show_toast(I18nManager.t("game.farm.select_seed_first"))
		WorldProp.Kind.CROP:
			if prop.can_harvest():
				_harvest_crop(prop)
			else:
				_show_toast(I18nManager.t("game.farm.growing", {
					"name": I18nManager.data_display_name(prop.plant_data, "game.crop"),
					"percent": int(prop.growth_progress / prop.growth_time * 100.0),
				}))
		_:
			pass


func _try_plant_with_action(prop: WorldProp, seed_id: String) -> void:
	## 播种动作：动作 plant 事件帧结算；动作不可用时立即结算
	if player != null and player.play_item_action("action.plant", func() -> void:
		if is_instance_valid(prop) and try_plant_seed(prop, seed_id):
			_refresh_build_panel()
	):
		return
	if is_instance_valid(prop) and try_plant_seed(prop, seed_id):
		_refresh_build_panel()


func _place_from_selection(pos: Vector3, yaw: float = 0.0) -> void:
	## 放置动作：动作 place 事件帧结算（yaw 为建筑朝向；entry 先捕获，避免结算前面板已清空选择）
	var entry: String = _build_selection
	if player != null and player.play_item_action("action.place", func() -> void:
		_place_from_selection_now(pos, yaw, entry)
	):
		return
	_place_from_selection_now(pos, yaw, entry)


func _place_from_selection_now(pos: Vector3, yaw: float = 0.0, entry: String = "") -> void:
	if entry.is_empty():
		entry = _build_selection
	if entry == "farm_plot":
		if player != null and not player.try_spend_stamina_action("plow_cost"):
			return
		create_farm_plot(pos)
		_show_toast(I18nManager.t("game.farm.plowed"))
		return
	var building: Dictionary = DataRegistry.get_data("buildings", entry)
	if not building.is_empty():
		try_place_building(building, pos, yaw)


func _set_edit_mode(enabled: bool) -> void:
	edit_mode = enabled
	_edit_panel.visible = enabled
	player.input_enabled = not enabled
	if enabled:
		player.cancel_move()
		# 打开即聚焦首个控件（手柄/键盘可导航；Tab 已由 _input 优先处理）
		if _creative_check != null:
			_creative_check.grab_focus()
		_refresh_hint_text()
	else:
		if _creative_check != null and _creative_check.has_focus():
			_creative_check.release_focus()
		_refresh_hint_text()


func _set_creative_mode(enabled: bool) -> void:
	## 调试面板：创意模式开关——无限资源（制作/建造/放置/施法/耐久/状态均不消耗）
	if GameManager.current_world_meta is Dictionary:
		(GameManager.current_world_meta as Dictionary)["creative_mode"] = enabled
	if player != null:
		player.set_creative_mode(enabled)
	if _creative_check != null and _creative_check.button_pressed != enabled:
		_creative_check.button_pressed = enabled
	# 面板数值依赖创意标记（材料不足置灰等），打开时立即重算
	if build_mode:
		if enabled:
			_build_tab = "all"
		_refresh_build_panel()
	if crafting_ui != null and crafting_ui.is_open():
		crafting_ui.refresh()
	_refresh_held_place_ghost()
	_show_toast(I18nManager.t("game.creative.enabled" if enabled else "game.creative.disabled"))
	# 立即写回世界元数据（仅真实世界；测试注入的临时 meta 无 world_id 时跳过）
	if GameManager.current_world_meta is Dictionary \
			and str((GameManager.current_world_meta as Dictionary).get("world_id", "")) != "":
		_touch_world_meta()


func _show_move_marker(pos: Vector3, color: Color = Color(0.3, 0.85, 0.4)) -> void:
	_move_marker.visible = true
	_move_marker.global_position = Vector3(pos.x, pos.y + 0.05, pos.z)
	(_move_marker.material_override as StandardMaterial3D).albedo_color = color
	_marker_timer = MOVE_MARKER_LIFE


func _pickup_item(pickup: ItemPickup) -> void:
	if not is_instance_valid(pickup):
		return
	if not player.add_item(str(pickup.item_data.get("id", "")), int(pickup.item_data.get("quantity", 1))):
		return		# 背包已满：保留掉落物，腾出空间后自动重试
	_show_toast(I18nManager.t("game.item.picked", {
		"item": I18nManager.data_display_name(pickup.item_data, "?"),
		"count": int(pickup.item_data.get("quantity", 1)),
	}))
	_notify_support_removed(pickup.global_position, 1.2)
	if _pending_pickup == pickup:
		_pending_pickup = null
	pickup.queue_free()


func _process(delta: float) -> void:
	_poll_async_saves()
	# 状态阶段屏幕着色（感染/中毒等 status.screen_tint 效果，事件驱动于 status_changed）
	if _status_tint_rect != null and player != null:
		var st: Color = player.get_screen_tint()
		_status_tint_rect.color = st
		_status_tint_rect.visible = st.a > 0.003
	if _marker_timer > 0.0:
		_marker_timer -= delta
		if _marker_timer <= 0.0:
			_move_marker.visible = false
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_label.text = ""
	# DDA：背包 ≥90% 提示返回基地整理（§12.3，仅简单/普通）
	if _dda_inventory_warn_cd > 0.0:
		_dda_inventory_warn_cd = maxf(_dda_inventory_warn_cd - delta, 0.0)
	if player != null and _dda_inventory_warn_cd <= 0.0 and DifficultyManager.is_dda_active():
		var dda_cfg: Dictionary = DifficultyManager.get_dda_config()
		var slots: Array = player.inv.inventory
		if not slots.is_empty():
			var used: int = 0
			for slot in slots:
				if slot != null:
					used += 1
			if float(used) / float(slots.size()) >= float(dda_cfg.get("inventory_full_ratio", 0.9)):
				_show_toast(I18nManager.t("game.inventory.almost_full"))
				_dda_inventory_warn_cd = float(dda_cfg.get("inventory_warn_cooldown", 60.0))
	# 游戏时钟
	if time_system != null:
		_clock_label.text = I18nManager.t("game.hud.clock", {
			"day": time_system.get_day(),
			"time": time_system.get_game_time_string(),
		})
		_weather_label.text = I18nManager.t("game.hud.weather", {
			"season": time_system.get_season_display_name(),
			"weather": time_system.get_weather_display_name(),
			"temp": int(time_system.get_current_temperature()),
		})
		# §2.5 环境温度效果：严寒蓝调/酷热橙调（屏幕色调 + 玩家缓慢掉血）
		if player != null:
			var temp: float = time_system.get_current_temperature()
			if cell_temperature != null:
				temp = cell_temperature.get_temperature_at_world(player.global_position)
			player.environment_temperature = temp
			player.set_night(not time_system.is_daytime())
			# §2.4 天气持续效果：移速修正 + 暴风雨镜头震动
			player.weather_speed_mult = 1.0 + time_system.get_weather_movement_modifier()
			player.weather_shake = time_system.get_weather_camera_shake()
			# 火源/遮蔽体感修正（0.5s 节流）
			_update_environment_modifiers(delta)
			# 冷暖色调按【体温】判定（与中暑/失温同源）
			var env_cfg: Dictionary = player.get_environment_cfg()
			var cold_threshold: float = float(env_cfg.get("body_temp_cold_threshold_c", 35.0))
			var heat_threshold: float = float(env_cfg.get("body_temp_heat_threshold_c", 38.5))
			if player.body_temperature < cold_threshold:
				_tint_rect.color = Color(0.3, 0.55, 1.0, 0.12)
			elif player.body_temperature > heat_threshold:
				_tint_rect.color = Color(1.0, 0.45, 0.1, 0.12)
			else:
				_tint_rect.color = Color(0, 0, 0, 0)
			_refresh_body_temp_bar()
	# Boss 阶段切换红色闪光（§12.5）：覆盖温度染色，随时间衰减
	if _boss_flash_timer > 0.0:
		_boss_flash_timer = maxf(0.0, _boss_flash_timer - delta)
		if _tint_rect != null:
			_tint_rect.color = Color(0.85, 0.1, 0.1, 0.30 * (_boss_flash_timer / BOSS_FLASH_DURATION))
	_update_herb_respawns()
	_update_campfire_cooking(delta)
	# HUD 属性/Buff 文本 0.2s 节流（避免每帧重复格式化与 Label 重排）
	_hud_refresh_timer -= delta
	if _hud_refresh_timer <= 0.0:
		_hud_refresh_timer = 0.2
		_refresh_attr_panel()
		_refresh_buff_icons(0.2)
	# 建造虚影：跟随鼠标 + 绿/红合法性实时刷新
	if _placement_active:
		_update_placement_ghost()
	# 手持放置物/种子虚影
	if _held_place_active:
		_update_held_place_ghost()
	if _crosshair != null and player != null:
		_crosshair.visible = player.is_first_person and player.input_enabled and not pause_menu.is_open()
	_update_interaction(delta)
	_update_cursor(delta)
	# 按住左键持续攻击：武器/工具连续挥击，主动技能冷却结束自动续放（其余物品仍单击一次）
	if player != null and player.input_enabled and not edit_mode and Input.is_action_pressed("attack"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or get_viewport().gui_get_hovered_control() == null:
			_auto_repeat_primary()
	# 快捷栏冷却阴影（约 0.08s 刷新一次即可）
	_hotbar_cd_timer -= delta
	if _hotbar_cd_timer <= 0.0:
		_hotbar_cd_timer = 0.08
		_refresh_hotbar_cooldowns()
	# 走近自动拾取
	if _pending_pickup != null:
		if not is_instance_valid(_pending_pickup):
			_pending_pickup = null
		elif _pending_pickup.global_position.distance_to(player.global_position) <= player.get_pickup_radius():
			_pickup_item(_pending_pickup)
	# NavMesh 重建去抖（地形编辑后）
	if _nav_rebake_timer > 0.0:
		_nav_rebake_timer -= delta
		if _nav_rebake_timer <= 0.0:
			_rebake_navmesh()
	# 泰拉瑞亚式持久：世界态去抖保存 + 定期自动保存（世界态 + 当前角色态）+ 世界边界钳制
	if _world_live_save_debounce > 0.0:
		_world_live_save_debounce -= delta
		if _world_live_save_debounce <= 0.0:
			_save_world_live_async()
	if player != null and not pause_menu.is_open():
		_char_session_seconds += delta
		_autosave_timer -= delta
		if _autosave_timer <= 0.0:
			_autosave_timer = 60.0
			# 仅在从主菜单选定世界进入时自动保存（直接启动 3D 演示场景不写存档）
			if GameManager.current_world_meta is Dictionary and not GameManager.current_world_meta.is_empty():
				_autosave_toast_pending = true
				_save_world_live_async()
				_save_current_character_world_state()
				_capture_world_preview()
		# 世界边界（创建世界大小）：角色不可走出界外
		if terrain_world.has_bounds():
			var clamped: Vector3 = terrain_world.clamp_to_bounds(player.global_position, 0.6)
			if not is_equal_approx(clamped.x, player.global_position.x) or not is_equal_approx(clamped.z, player.global_position.z):
				player.global_position = clamped
				player.velocity.x = 0.0
				player.velocity.z = 0.0
		# 战争迷雾：每 0.5s 揭示玩家周围探索格
		_explore_timer -= delta
		if _explore_timer <= 0.0:
			_explore_timer = 0.5
			terrain_world.reveal_around(player.global_position)
			# 左键改为朝前攻击后，掉落物改为走近自动拾取
			for node in get_tree().get_nodes_in_group("item_pickups"):
				if node is ItemPickup and is_instance_valid(node) \
						and (node as ItemPickup).global_position.distance_to(player.global_position) <= player.get_pickup_radius():
					_pickup_item(node as ItemPickup)
					break
		_update_region_content(delta)
	if not edit_mode or player == null or terrain_world == null:
		return
	if not Input.is_action_pressed("attack"):
		return
	# 鼠标悬停在面板等 UI 上时不施加笔刷
	if get_viewport().gui_get_hovered_control() != null:
		return
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return
	var origin: Vector3 = camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = camera.project_ray_normal(mouse_pos)
	var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
	if hit.is_empty():
		return
	terrain_world.apply_brush(hit["position"], brush_tool, brush_radius, brush_strength, brush_paint if brush_tool == "paint" else "", delta)
