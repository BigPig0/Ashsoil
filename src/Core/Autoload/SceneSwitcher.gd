extends Node
## 场景切换器
## 简化场景切换的 Autoload，统一入口
##
## 用法:
##   SceneSwitcher.change_scene_to_file("res://Scenes/Main3D.tscn")
##   SceneSwitcher.change_scene_to_packed(packed_scene)

# ============================================================
# State
# ============================================================
var _current_transition: Node = null  # 过渡动画节点（占位）

# ============================================================
# Public API
# ============================================================
func change_scene_to_file(scene_path: String) -> void:
	get_tree().change_scene_to_file(scene_path)

func change_scene_to_packed(packed: PackedScene) -> void:
	get_tree().change_scene_to_packed(packed)

func change_scene_to_scene_file(scene_file: Resource) -> void:
	if scene_file is PackedScene:
		get_tree().change_scene_to_packed(scene_file)
