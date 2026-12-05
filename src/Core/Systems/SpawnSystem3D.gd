extends Node
class_name SpawnSystem3D
## 3D 敌人生成系统（Phase 3，策划 §2.1.4 / ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别（当前用 enemy.zombie.normal，其余丧尸待 abilities 迁移）
## 规则：玩家周围按上限维持敌人数；夜晚生成上限提升（黑暗环境生成率提升，策划 §2.1.4）
## 范围：出生距离 25~40 m，超出 90 m 回收（不清理玩家身边战斗）

const SPAWN_INTERVAL: float = 3.0
const DAY_CAP: int = 4
const NIGHT_CAP: int = 10
const SPAWN_MIN_DIST: float = 25.0
const SPAWN_MAX_DIST: float = 40.0
const DESPAWN_DIST: float = 90.0

const ENEMY_DATA_ID: String = "enemy.zombie.normal"

var terrain_world: TerrainWorld = null
var player: Player3D = null
var time_system: TimeSystem = null
var combat_system: CombatSystem = null
var npc_root: Node3D = null
var nav_region: NavigationRegion3D = null

var _timer: float = SPAWN_INTERVAL
var _enemy_data: Dictionary = {}


func _ready() -> void:
	var data_result = DataRegistry.get_data("enemies", ENEMY_DATA_ID)
	_enemy_data = data_result if data_result is Dictionary else {}


func _process(delta: float) -> void:
	if terrain_world == null or player == null or _enemy_data.is_empty():
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = SPAWN_INTERVAL
	_despawn_far()
	_try_spawn()


func _try_spawn() -> void:
	var cap: int = DAY_CAP if time_system == null or time_system.is_daytime() else NIGHT_CAP
	var count: int = get_tree().get_nodes_in_group("npc3d").size()
	if count >= cap:
		return
	# 玩家周围随机方向生成于地表
	var angle: float = randf() * TAU
	var dist: float = randf_range(SPAWN_MIN_DIST, SPAWN_MAX_DIST)
	var pos: Vector3 = player.global_position + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
	pos.y = terrain_world.get_height(pos.x, pos.z) + 0.2
	var npc: NPC3D = NPC3D.new()
	npc.name = "NPC3D"
	npc.setup(_enemy_data, terrain_world, player)
	npc.combat_system = combat_system
	npc.use_navigation()
	npc_root.add_child(npc)
	npc.global_position = pos
	EventBus.emit("enemy_spawned", {"npc_id": npc.npc_id, "position": pos})


func _despawn_far() -> void:
	## 超出回收距离的敌人直接释放（远距敌人生成上限由生成频率自然控制）
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and npc.global_position.distance_to(player.global_position) > DESPAWN_DIST:
			npc.queue_free()
