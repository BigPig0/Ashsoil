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
	var max_stack: int = int(item_data.get("max_stack", 99))
	# 先堆叠
	for i in inventory.size():
		if inventory[i] is Dictionary and String(inventory[i].get("id", "")) == item_id:
			var current: int = int(inventory[i].get("quantity", 1))
			if current + quantity <= max_stack:
				inventory[i]["quantity"] = current + quantity
				changed()
				return i
	# 空位
	for i in inventory.size():
		if inventory[i] == null:
			var it: Dictionary = item_data.duplicate(true)
			it["quantity"] = quantity
			inventory[i] = it
			changed()
			return i
	return -1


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


func consume_item(item_id: String, quantity: int = 1) -> bool:
	## 消耗（先背包后快捷栏，跨堆叠扣减）
	if count_item(item_id) < quantity:
		return false
	var remaining: int = quantity
	for i in inventory.size():
		if remaining <= 0:
			break
		var slot = inventory[i]
		if slot is Dictionary and String(slot.get("id", "")) == item_id:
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
		if slot is Dictionary and String(slot.get("id", "")) == item_id:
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


func place_slot(item: Dictionary, slot: int, to_hotbar: bool = false) -> Dictionary:
	## 放入指定槽（被占则交换），返回换下来的物品（无则 {}）
	var arr: Array = hotbar if to_hotbar else inventory
	if slot < 0 or slot >= arr.size() or item.is_empty():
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
	var items: Array = []
	for slot in inventory:
		if slot is Dictionary:
			items.append(slot)
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca: int = CATEGORY_ORDER.get(String(a.get("category", "")), 9)
		var cb: int = CATEGORY_ORDER.get(String(b.get("category", "")), 9)
		if ca != cb:
			return ca < cb
		return String(a.get("name", "")) < String(b.get("name", "")))
	for i in inventory.size():
		inventory[i] = items[i] if i < items.size() else null
	changed()


# ---------- 死亡掉落 / 存档 ----------

func drop_all() -> Array:
	## 死亡掉落：返回全部物品字典列表并清空（策划 §2.12 全部掉落默认）
	var dropped: Array = []
	for i in inventory.size():
		if inventory[i] is Dictionary:
			dropped.append(inventory[i])
			inventory[i] = null
	for i in hotbar.size():
		if hotbar[i] is Dictionary:
			dropped.append(hotbar[i])
			hotbar[i] = null
	changed()
	return dropped


func drop_inventory_only() -> Array:
	## 死亡掉落规则 hotbar：只掉落背包格（快捷栏保留）
	var dropped: Array = []
	for i in inventory.size():
		if inventory[i] is Dictionary:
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


func restore_from_snapshot(snapshot: Dictionary) -> void:
	var inv = snapshot.get("inventory", [])
	if inv is Array and inv.size() == INVENTORY_SIZE:
		inventory = inv
	var hb = snapshot.get("hotbar", [])
	if hb is Array and hb.size() == HOTBAR_SIZE:
		hotbar = hb
	hotbar_index = int(snapshot.get("hotbar_index", 0))
	changed()
