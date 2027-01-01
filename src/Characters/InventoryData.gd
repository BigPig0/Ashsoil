extends RefCounted
class_name InventoryData
## 纯数据背包（Phase 5 后期：从 2D Character.gd 物品语义移植，去除 Node 耦合）
##
## inventory: Array（100 格，物品字典 {id,name,quantity,max_stack,...} 或 null）
## hotbar: Array（10 格，直接存放物品字典；快捷栏切换 0-9）
## 与 2D 版语义一致：堆叠同 ID、插入后移（shift_inventory_slot）、整理（分类优先级+名称排序）

signal inventory_changed

const INVENTORY_SIZE: int = 100
const HOTBAR_SIZE: int = 10

var inventory: Array = []
var hotbar: Array = []
var hotbar_index: int = 0

## 整理排序分类优先级（对齐 2D 版 §2.8）
const CATEGORY_ORDER: Dictionary = {
	"weapon": 0, "skill": 1, "tool": 2, "food": 3,
}


func _init() -> void:
	inventory.resize(INVENTORY_SIZE)
	inventory.fill(null)
	hotbar.resize(HOTBAR_SIZE)
	hotbar.fill(null)


func changed() -> void:
	inventory_changed.emit()


# ---------- 存取 ----------

func store_item(item_data: Dictionary, quantity: int = 1) -> int:
	## 存入背包（堆叠同 ID → 放空位），返回格索引；满返回 -1
	if item_data.is_empty():
		return -1
	var item_id: String = String(item_data.get("id", ""))
	var max_stack: int = get_max_stack(item_data)
	var remaining: int = quantity
	var first_idx: int = -1
	# 先补满已有同类堆叠（受 max_stack 约束）
	for i in inventory.size():
		if remaining <= 0:
			break
		if inventory[i] is Dictionary and String(inventory[i].get("id", "")) == item_id:
			var current: int = int(inventory[i].get("quantity", 1))
			var space: int = max_stack - current
			if space > 0:
				var add: int = mini(space, remaining)
				inventory[i]["quantity"] = current + add
				remaining -= add
				if first_idx < 0:
					first_idx = i
	# 空位按堆叠上限分批放入
	if remaining > 0:
		for i in inventory.size():
			if remaining <= 0:
				break
			if inventory[i] == null:
				var add2: int = mini(max_stack, remaining)
				var it: Dictionary = item_data.duplicate(true)
				it["quantity"] = add2
				inventory[i] = it
				remaining -= add2
				if first_idx < 0:
					first_idx = i
	if first_idx >= 0:
		changed()
	return first_idx


func count_item(item_id: String) -> int:
	## 统计背包 + 快捷栏中某物品总数
	var total: int = 0
	for slot in inventory:
		if slot is Dictionary and String(slot.get("id", "")) == item_id:
			total += int(slot.get("quantity", 1))
	for slot in hotbar:
		if slot is Dictionary and String(slot.get("id", "")) == item_id:
			total += int(slot.get("quantity", 1))
	return total


static func is_protected_item(item) -> bool:
	## 技能类物品（核心 skill.* / 异能 ability.* / category=skill）受保护：
	## 不可丢弃、不可消耗、不可存入储物箱、死亡不掉落
	if not (item is Dictionary) or (item as Dictionary).is_empty():
		return false
	if str((item as Dictionary).get("category", "")) == "skill":
		return true
	var item_id: String = str((item as Dictionary).get("id", ""))
	return item_id.begins_with("skill.") or item_id.begins_with("ability.")


func consume_item(item_id: String, quantity: int = 1) -> bool:
	## 消耗（先背包后快捷栏，跨堆叠扣减）；技能物品受保护不参与消耗
	if count_item(item_id) < quantity:
		return false
	var remaining: int = quantity
	for i in inventory.size():
		if remaining <= 0:
			break
		var slot = inventory[i]
		if slot is Dictionary and not is_protected_item(slot) and String(slot.get("id", "")) == item_id:
			var q: int = int(slot.get("quantity", 1))
			var take: int = mini(q, remaining)
			if q - take <= 0:
				inventory[i] = null
			else:
				inventory[i]["quantity"] = q - take
			remaining -= take
	for i in hotbar.size():
		if remaining <= 0:
			break
		var slot = hotbar[i]
		if slot is Dictionary and not is_protected_item(slot) and String(slot.get("id", "")) == item_id:
			var q: int = int(slot.get("quantity", 1))
			var take: int = mini(q, remaining)
			if q - take <= 0:
				hotbar[i] = null
			else:
				hotbar[i]["quantity"] = q - take
			remaining -= take
	changed()
	return remaining <= 0


# ---------- 槽位操作（UI 拖放/点击交换） ----------

func pickup_slot(slot: int, from_hotbar: bool = false) -> Dictionary:
	## 拿走整组物品（UI 拾起），返回物品字典；空返回 {}
	var arr: Array = hotbar if from_hotbar else inventory
	if slot < 0 or slot >= arr.size() or not (arr[slot] is Dictionary):
		return {}
	var item: Dictionary = arr[slot]
	arr[slot] = null
	changed()
	return item


func get_max_stack(item: Dictionary) -> int:
	## 堆叠上限：物品/数据配置 max_stack 优先；未配置时武器/工具默认 1，其余默认 99
	if item.has("max_stack") and int(item.get("max_stack", 0)) > 0:
		return maxi(int(item.get("max_stack", 99)), 1)
	var item_id: String = str(item.get("id", ""))
	var data_v = DataRegistry.get_item(item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		data_v = DataRegistry.get_data("tools", item_id)
	if data_v is Dictionary and (data_v as Dictionary).has("max_stack") and int((data_v as Dictionary).get("max_stack", 0)) > 0:
		return maxi(int((data_v as Dictionary).get("max_stack", 99)), 1)
	var item_type: String = str(item.get("type", ""))
	var item_cat: String = str(item.get("category", ""))
	if data_v is Dictionary:
		if item_type == "":
			item_type = str((data_v as Dictionary).get("type", ""))
		if item_cat == "":
			item_cat = str((data_v as Dictionary).get("category", ""))
	if is_weapon_like(item_id, item_type, item_cat):
		return 1
	return 99


static func is_weapon_like(item_id: String, item_type: String = "", item_category: String = "") -> bool:
	## 武器/工具类默认不可堆叠（max_stack=1）
	if item_id.begins_with("tool."):
		return true
	if item_category in ["tool", "weapon", "backpack"]:
		return true
	return item_type in ["weapon", "sword", "axe", "pickaxe", "bow", "gun", "spear", "warhammer",
		"battleaxe", "shield", "hoe", "shovel", "fishing_rod", "rod", "club", "staff", "dagger", "backpack"]


func place_slot(item: Dictionary, slot: int, to_hotbar: bool = false) -> Dictionary:
	## 放入指定槽：同 ID 可堆叠则合并（目标补满、剩余留在手上）；否则交换
	var arr: Array = hotbar if to_hotbar else inventory
	if slot < 0 or slot >= arr.size() or item.is_empty():
		return item
	var existing = arr[slot]
	if existing is Dictionary and not (existing as Dictionary).is_empty() \
			and str((existing as Dictionary).get("id", "")) == str(item.get("id", "")):
		var max_stack: int = get_max_stack(item)
		var current: int = int((existing as Dictionary).get("quantity", 1))
		var space: int = max_stack - current
		if space > 0:
			var move: int = mini(space, int(item.get("quantity", 1)))
			(existing as Dictionary)["quantity"] = current + move
			item["quantity"] = int(item.get("quantity", 1)) - move
			changed()
			if int(item.get("quantity", 0)) <= 0:
				return {}
			return item
		return item
	var previous = arr[slot]
	arr[slot] = item.duplicate(true)
	changed()
	return previous if previous is Dictionary else {}


func swap_slots(a: int, b: int, a_hotbar: bool = false, b_hotbar: bool = false) -> void:
	var arr_a: Array = hotbar if a_hotbar else inventory
	var arr_b: Array = hotbar if b_hotbar else inventory
	if a < 0 or a >= arr_a.size() or b < 0 or b >= arr_b.size():
		return
	var tmp = arr_a[a]
	arr_a[a] = arr_b[b]
	arr_b[b] = tmp
	changed()


# ---------- 整理（对齐 2D 方案C：分类优先级 + 名称 unicode 序，压缩回填前段） ----------

func sort_inventory() -> void:
	## 整理：先合并同 ID 可堆叠物品（目标补满，溢出留到后续槽），再按分类优先级排序
	var merged: Array = []
	for slot in inventory:
		if not (slot is Dictionary):
			continue
		var item: Dictionary = slot
		var consumed: bool = false
		if int(item.get("quantity", 1)) > 1 or get_max_stack(item) > 1:
			for existing in merged:
				if str((existing as Dictionary).get("id", "")) != str(item.get("id", "")):
					continue
				var max_stack: int = get_max_stack(existing as Dictionary)
				var current: int = int((existing as Dictionary).get("quantity", 1))
				if current >= max_stack:
					continue
				var move: int = mini(max_stack - current, int(item.get("quantity", 1)))
				if move <= 0:
					continue
				(existing as Dictionary)["quantity"] = current + move
				item["quantity"] = int(item.get("quantity", 1)) - move
				if int(item.get("quantity", 0)) <= 0:
					consumed = true
					break
		if not consumed:
			merged.append(item)
	var items: Array = merged
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca: int = CATEGORY_ORDER.get(String(a.get("category", "")), 9)
		var cb: int = CATEGORY_ORDER.get(String(b.get("category", "")), 9)
		if ca != cb:
			return ca < cb
		return String(a.get("name", "")) < String(b.get("name", "")))
	for i in inventory.size():
		inventory[i] = items[i] if i < items.size() else null
	changed()


# ---------- 主动丢弃 / 死亡掉落 / 存档 ----------

func discard_slot(slot: int, from_hotbar: bool = false) -> Dictionary:
	## 主动丢弃整格物品；技能物品受保护拒绝并返回空字典
	var arr: Array = hotbar if from_hotbar else inventory
	if slot < 0 or slot >= arr.size() or not (arr[slot] is Dictionary):
		return {}
	if is_protected_item(arr[slot]):
		return {}
	var item: Dictionary = arr[slot]
	arr[slot] = null
	changed()
	return item


func drop_all() -> Array:
	## 死亡掉落：返回全部可掉落物品并清空（技能物品永久保留）
	var dropped: Array = []
	for i in inventory.size():
		if inventory[i] is Dictionary and not is_protected_item(inventory[i]):
			dropped.append(inventory[i])
			inventory[i] = null
	for i in hotbar.size():
		if hotbar[i] is Dictionary and not is_protected_item(hotbar[i]):
			dropped.append(hotbar[i])
			hotbar[i] = null
	changed()
	return dropped


func drop_inventory_only() -> Array:
	## 死亡掉落规则 hotbar：只掉落背包格非技能物品（快捷栏与技能物品保留）
	var dropped: Array = []
	for i in inventory.size():
		if inventory[i] is Dictionary and not is_protected_item(inventory[i]):
			dropped.append(inventory[i])
			inventory[i] = null
	changed()
	return dropped


func is_empty() -> bool:
	for slot in inventory:
		if slot is Dictionary:
			return false
	for slot in hotbar:
		if slot is Dictionary:
			return false
	return true


func get_save_snapshot() -> Dictionary:
	return {"inventory": inventory.duplicate(true), "hotbar": hotbar.duplicate(true), "hotbar_index": hotbar_index}


func set_capacity(target: int) -> void:
	## 背包可用格子数（角色属性背包 + 背包装备 + 天赋 + 被动技能）
	var cap: int = maxi(target, 1)
	if inventory.size() < cap:
		inventory.resize(cap)
		changed()
		return
	if inventory.size() == cap:
		return
	# 缩容：先把超出格子的物品挪入前 cap 格空位，仍挪不动的保留尾部避免丢物
	for i in range(cap, inventory.size()):
		if not (inventory[i] is Dictionary) or (inventory[i] as Dictionary).is_empty():
			continue
		var free_idx: int = -1
		for j in range(cap):
			if inventory[j] == null:
				free_idx = j
				break
		if free_idx >= 0:
			inventory[free_idx] = inventory[i]
			inventory[i] = null
	var keep: int = cap
	for i in range(cap, inventory.size()):
		if inventory[i] is Dictionary and not (inventory[i] as Dictionary).is_empty():
			keep = i + 1
	if keep < inventory.size():
		inventory.resize(keep)
	changed()


func restore_from_snapshot(snapshot: Dictionary) -> void:
	var inv = snapshot.get("inventory", [])
	if inv is Array and inv.size() >= 1:
		inventory = inv
	var hb = snapshot.get("hotbar", [])
	if hb is Array and hb.size() == HOTBAR_SIZE:
		hotbar = hb
	hotbar_index = int(snapshot.get("hotbar_index", 0))
	changed()
