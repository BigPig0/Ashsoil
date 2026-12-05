# Ashsoil 项目规则

> 本文档为 Claude Code 在 Ashsoil 项目下的工作规则，请严格遵循。

## 项目概述

- **项目名称**：Ashsoil: Awakening Land
- **类型**：3D 沙盒生存游戏（平滑高度场地形 + Low-Poly 风格；丧尸生存 + 种田耕战一体）。**V4.0（2026-12）起全面 3D 化**：第三人称默认、鼠标点击移动/交互（操作习惯与原 2D 一致，非 WASD）、方向键旋转视角、`V` 仅切相机位置、`Tab` 地形编辑面板（类魔兽地图编辑器，非方块拼接）；主分支 2D 功能冻结，3D 改造在独立分支渐进替换
- **引擎**：Godot 4.7（GDScript，禁用 .NET）位于`d:\Godot\Godot-4.7`
- **渲染**：gl_compatibility（平滑高度场地形 + Low-Poly 单位，实时阴影白天开夜晚关）
- **视口**：1920×1080（UI 走 CanvasLayer，与 3D 世界渲染解耦）
- **主语言**：代码注释与文档使用中文，标识符使用英文（snake_case / PascalCase 按场景）
- **策划案**：`doc/策划案.md`（约 3600 行，是功能实现的唯一权威）
- **进度跟踪**：`doc/实现进度.md`（每次完成功能必须同步更新对应章节完成度）

## 目录结构

```
d:\Code\Ashsoil\
├── src/                        # 源代码（res:// 等价）
│   ├── project.godot            # Godot 项目配置 + Autoload 注册
│   ├── Characters/              # Character / Player / NPC / CharacterVisual
│   ├── Combat/                  # MeleeHitbox / Projectile
│   ├── Core/
│   │   ├── AI/                  # AggroList / BehaviorTree（FSM+BT 混合）
│   │   ├── Autoload/            # 14 个 Autoload 单例（见下文）
│   │   ├── Data/                # DataLoader / DataValidator
│   │   ├── Physics/             # AABBPhysics
│   │   ├── Systems/             # TimeSystem / SpawnSystem / BuildingSystem / CombatSystem / InventorySystem / LayerSystem / MapSystem / WorldGenerator
│   │   └── UI/                  # HUD / MainMenu / 各种 UI 面板
│   ├── I18n/                    # en_US.json / zh_CN.json
│   ├── Mods/                    # BaseMod.gd（MOD 基类）
│   ├── Scenes/                  # Main.tscn / Main.gd（游戏主场景入口）
│   └── World/                   # World / Chunk / WorldRenderer / ObjectRenderer / TerrainCursor
├── core/                        # 本体数据（namespace=core）
│   ├── core.json                # 声明本体 data_categories
│   ├── data/                    # 按 category 分文件夹的 JSON 数据
│   │   ├── items/ tools/ recipes/ buildings/ races/ factions/
│   │   ├── damage_types/ terrains/ objects/ ores/ biomes/
│   │   ├── recipe_types/ projectiles/ status_attrs/ ui_assets/
│   └── assets/                  # 本体贴图（tiles/items/buildings/ui）
├── mod/                         # MOD 数据（每个子目录一个 MOD）
│   ├── ashsoil.zombie/          # 丧尸扩展
│   ├── ashsoil.farming/         # 农场扩展
│   ├── ashsoil.farming.apocalypse/
│   └── ashsoil.ability/         # 异能系统扩展
├── resource/                    # 外部美术资源（Stardew Valley 等）
└── doc/                         # 策划案与实现进度文档
```

## Autoload 单例（共 14 个）

注册顺序见 `src/project.godot` 的 `[autoload]` 段，运行时通过名称直接访问：

| 单例 | 职责 |
|---|---|
| `PathResolver` | 资源路径解析（res:// vs mod 路径） |
| `I18nManager` | 多语言文本（zh_CN / en_US） |
| `EventBus` | 全局事件总线（subscribe/emit/unsubscribe） |
| `DataRegistry` | 数据注册中心（命名空间 + 覆盖链） |
| `ModAPI` / `ModManager` | MOD 加载与管理 |
| `SaveSystem` | 多槽位存档（1 自动 + 5 手动 + .bak 回退） |
| `SceneSwitcher` | 场景切换 |
| `AssetsPaths` | 资源路径缓存 |
| `GameManager` | 游戏全局状态（角色/世界/时间/状态机） |
| `DifficultyManager` | 4 档难度倍率（HP/伤害/移速/生成数/掉落） |
| `ProgressionManager` | 玩家进度曲线（4 阶段 + 疲劳期 + MOD 注入点） |
| `AudioManager` | BGM/SFX/UI 三通道 + 对象池 |
| `FactionManager` | 5 阵营关系矩阵（player/wildlife/zombie/demon/boss） |

**访问规则**：Autoload 通过 `EventBus.subscribe("event_name", callable)` 通信，禁止直接 `get_node("/root/XXX")` 跨场景引用。子系统（如 TimeSystem / SpawnSystem / BuildingSystem）作为 Main 的子节点，通过 `get_node_or_null("TimeSystem")` 访问。

## 数据驱动架构

### DataRegistry 命名空间

- **本体**：namespace = `core`，数据 ID 不带前缀（如 `tool.pickaxe.stone`）
- **MOD**：namespace = MOD 目录名（如 `ashsoil.zombie`），数据 ID 在文件中也不带前缀
- **全限定 ID**：`<ns>:<id>`（如 `core:tool.pickaxe.stone`），查询时优先用全限定 ID
- **覆盖链**：MOD 可注册与本体同 ID 的数据，按加载顺序叠加（`override_chain`），`fields` 指定覆盖字段白名单
- **24 个数据类别**：见 `core/core.json` 的 `data_categories`

### 数据查询 API

```gdscript
# 按类别 + 全限定 ID 查询
var data: Dictionary = DataRegistry.get_data("items", "core:item.wood")

# 按 category 获取全部（返回 Array）
var all_items: Array = DataRegistry.get_all("items")

# 注册数据（MOD 启动时调用）
DataRegistry.register("items", "ashsoil.zombie:item.bone", bone_data, "ashsoil.zombie")

# 覆盖已有数据
DataRegistry.override("items", "core:item.wood", override_data, "ashsoil.zombie", ["weight"])
```

### EventBus 事件

- **命名**：`snake_case`（如 `day_changed` / `boss_stage_changed` / `enemy_spawned`）
- **订阅**：`EventBus.subscribe("event_name", callable)`，回调签名 `(data: Variant) -> void`
- **触发**：`EventBus.emit("event_name", data)`，data 通常为 Dictionary
- **取消订阅**：`EventBus.unsubscribe("event_name", callable)`（场景切换/退出时必须清理）

## 编码规范

### GDScript 风格

- **版本**：Godot 4.7，绝对禁止Godot3的旧API
- **缩进**：Tab（不混用空格）
- **文件头**：`extends <Base>` + `class_name <Name>` + `## 中文文档注释`
- **变量命名**：`snake_case`（变量、函数、信号、枚举值）
- **类/常量命名**：`PascalCase` / `UPPER_SNAKE_CASE`
- **类型注解**：尽量显式声明（`var x: int = 0`、`func foo(a: String) -> void:`）
- **私有成员**：以 `_` 开头（`var _internal_state: int = 0`）
- **信号声明**：`signal name_changed(new_name: String)`

- **Godot 正面缠绕**：Godot 4 正面三角形为**顺时针（CW）**缠绕（与 OpenGL 的 CCW 相反）。自绘网格的渲染索引与 `ConcavePolygonShape3D.set_faces` 碰撞面必须同向，否则正面全被背面剔除（世界"看穿成雾色"）且碰撞全成背面（角色穿地）——V4.0 Phase 1 踩坑

### 字符串转换

- **Godot 4 已移除** `String(int)` / `String(float)` / `String(Variant)` 构造函数
- **正确写法**：用 `str(value)` 进行 Variant → String 转换
- **错误示例**：`String(stage)` → 报错 `No constructor of "String" matches the signature`
- **正确示例**：`str(stage)` / `var key: String = str(int_value)`

### 数值安全

- 整数除法显式用 `int()` 或 `@` 整除运算符
- 浮点比较用 `is_equal_approx(a, b)` 而非 `==`
- `clampf(value, min, max)` 用于 float，`clampi(value, min, max)` 用于 int

### 性能敏感场景

- **每帧执行的代码**（`_process` / `_physics_process`）：避免 `get_nodes_in_group` 全量扫描，缓存引用
- **距离判定**：优先 `position.distance_squared_to(target)` 避免 sqrt
- **AI tick 降频**：远距单位每 N 帧 tick 一次（参见 NPC._process 的 `_ai_tick_counter`）
- **Chunk 流式加载**：仅加载玩家周围 3×3 区块，超出范围的 tile 不渲染
- **Chunk 网格化**：地形为高度场 Chunk（32×32 m，33×33 顶点，平滑网格 + 顶点色），只生成/加载玩家周围 Chunk，超出视距卸载；地形改造经编辑面板笔刷按 Chunk 重建

## 关键系统入口

| 系统 | 文件 | 关键方法 |
|---|---|---|
| 游戏主循环 | `src/Scenes/Main.gd` | `_ready` / `_process` / `_start_game_from_menu` |
| 世界生成 | `src/Core/Systems/WorldGenerator.gd` | `generate_world(config)` |
| Chunk 流式加载 | `src/World/World.gd` | `init_from_data` / `get_tile` / `set_tile` |
| 玩家控制 | `src/Characters/Player.gd` | `_process` / `_handle_input` |
| NPC AI | `src/Characters/NPC.gd` | `_process` / `_apply_npc_data` / `_detect_enemies` |
| 时间/季节/天气/温度 | `src/Core/Systems/TimeSystem.gd` | `get_game_hour` / `is_daytime` / `get_water_state` |
| 敌人生成 | `src/Core/Systems/SpawnSystem.gd` | `spawn_npc_at` / `_cleanup_far_enemies` |
| 战斗 | `src/Core/Systems/CombatSystem.gd` | `calculate_damage` |
| 建造 | `src/Core/Systems/BuildingSystem.gd` | `place_building` / `get_all_campfires` |
| 存档 | `src/Core/Autoload/SaveSystem.gd` | `save_game(slot)` / `load_game(slot)` |
| MOD 加载 | `src/Core/Autoload/ModManager.gd` | `load_all_mods` / `notify_tick` |

## 玩家偏好与设计约束

- **美术风格**：Low-Poly 3D（低多边形 + 纯色/顶点色材质，低饱和灰烬色调），第三人称点击移动式操作（方向键转视角，鼠标不锁定）；单位模型 ≤2,000 三角形（详见策划案 §8.8 / V4.0 变更总纲）
- **角色外观**：由模型部件组合 + 材质染色（不写死整体模型）；定制维度 schema 沿用旧版
- **数据存储**：所有单位/物品/配方数据存 JSON，启动时加载，禁止写死在代码中
- **夜晚可见性**：无光源处几乎不可见（WorldEnvironment 夜晚环境光压至接近全黑），仅 OmniLight3D 光源（火把/营火）附近可见
- **难度扩展**：通过模块化架构支持（分离 core 与 MODs）
- 文案更新：当对话中提出的要求和策划文档不一致时，需要更新策划。
- CLAUDE.md进化：当用户在会话中提出原则性的要求时，将其更新到CLAUDE.md中。如果总是有同样的错误修改，出现超过3次，也要将其记录在该文档中。

## 工作流程

### 实现新功能时

1. **先读策划案**：定位相关章节（如 §7.2 行为树），核对数字与字段名
2. **检查 DataRegistry**：相关数据是否已有 JSON，是否需要新增 category
3. **事件驱动**：跨系统通信走 EventBus，不直接互相 `get_node`
4. **数据驱动**：可配置参数（如 Boss 召唤数量、冷却）从 `npc_data` 读取，不硬编码
5. **MOD 注入点**：关键决策点预留 `register_xxx_extension` 接口供 MOD 扩展
6. **同步文档**：完成后更新 `doc/实现进度.md` 对应章节完成度 + 末尾变更记录表

### 修复 Bug 时

1. **复现条件**：明确触发场景（玩家位置/时间/操作）
2. **根因分析**：用 `print` / `push_warning` 输出关键状态，不靠猜
3. **最小改动**：仅修改导致问题的代码，不顺手重构
4. **回归验证**：相关功能验证一遍（如修 NPC AI 不破坏 Boss BT）

### 提交前检查

- [ ] GDScript 语法正确（无 `String(int)` 类构造错误）
- [ ] 新增 Autoload 已注册到 `project.godot`
- [ ] 新增数据 JSON 已加入 `core/data/` 或对应 MOD 目录
- [ ] 完成度表已更新
- [ ] 变更记录已追加到 `实现进度.md` 末尾

## 常见命令

```powershell
# 在 PowerShell 中运行游戏（Windows）
# 注意：旧版 PowerShell 不支持 && 运算符，用 ; 分隔
Set-Location d:\Code\Ashsoil\bin
.\Ashsoil.console.exe --path d:\Code\Ashsoil\src

# 启动 Godot 编辑器（如有本地 Godot）
godot --editor --path d:\Code\Ashsoil\src
```

## 文档约定

- **代码引用**：使用 markdown 链接 `[NPC.gd](file:///d:/Code/Ashsoil/src/Characters/NPC.gd#L100-L120)` 指向具体行范围
- **代码块**：包含语言标签（` ```gdscript ` / ` ```json `）
- **变更记录**：在 `实现进度.md` 末尾按日期追加表格行，包含日期/章节/简述
- **不主动创建文档**：除非用户明确要求，不创建 README 或其他 .md 文件
