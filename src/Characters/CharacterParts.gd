extends RefCounted
class_name CharacterParts
## character_parts 数据查询静态工具（原 CharacterVisual/SkeletonCharacter 中的重复实现收敛于此）
##
## 外观键 → 图集配置 id（appearance 键与部件 id 不同名时在此映射，如 hairstyle → hair）
const PART_CONFIG_ID: Dictionary = {
	"hairstyle": "hair", "head": "head", "eyebrows": "eyebrows",
	"eyes": "eyes", "nose": "nose", "mouth": "mouth",
	"upper_body": "upper_body", "lower_body": "lower_body", "shoes": "shoes"
}

## 方向后缀（旧配置兼容）：样式名尾缀 (front)/(side)/(back) 不参与样式计数
const ORIENT_SUFFIXES: Array[String] = ["(front)", "(side)", "(back)"]


static func strip_orient_suffix(nm: String) -> String:
	## 去掉样式名末尾的方向后缀
	for suffix in ORIENT_SUFFIXES:
		if nm.ends_with(suffix):
			return nm.substr(0, nm.length() - suffix.length())
	return nm


static func get_style_base_names(styles: Array) -> Array:
	## 分组配置中每个 style 即一种样式，返回其 name 列表（去重，顺序与配置一致）
	var names: Array = []
	for s in styles:
		var nm := String(s.get("name", ""))
		if nm.is_empty():
			continue
		nm = strip_orient_suffix(nm)
		if nm not in names:
			names.append(nm)
	return names


static func style_count_for_styles(styles: Array) -> int:
	return get_style_base_names(styles).size()


static func select_style_entry(styles: Array, style_index: int, orient: String) -> Dictionary:
	## 按【样式序号】取 style，再按朝向取该 style 下 orientations 的方向条目。
	## 返回空 Dictionary 表示未找到；无方向分组的旧配置返回 style 本身。
	if style_index < 0 or style_index >= styles.size():
		return {}
	var style: Dictionary = styles[style_index]
	var orients: Dictionary = style.get("orientations", {})
	if orients.is_empty():
		return style
	var entry: Dictionary = orients.get(orient, {})
	if entry.is_empty():
		entry = orients.get("front", {})
	return entry
