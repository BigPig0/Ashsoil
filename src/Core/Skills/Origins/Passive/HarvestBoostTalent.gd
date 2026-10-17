extends PassiveTalent
class_name HarvestBoostTalent
## originID: harvest_boost —— 提升自种植物收获量（农场系）
## 读取字段：harvest_mult（浮点乘数，1.0=正常）
## 注意：收益绑定种植者而非收获者，须由收获逻辑查询种植者的该天赋加成

func get_harvest_mult() -> float:
	return float(_data.get("harvest_mult", 1.0))