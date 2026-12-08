# Ashsoil 项目规则

> 本文档为 Claude Code 在 Ashsoil 项目下的工作规则，请严格遵循。

## 项目概述

- **项目名称**：Ashsoil: Awakening Land
- **类型**：3D 沙盒生存游戏（平滑高度场地形 + Low-Poly 风格；丧尸生存 + 种田耕战一体）。**V4.0（2026-12）起全面 3D 化**：第三人称固定 45° 俯视（死区滚动）、WASD + 空格跳跃、左键点选交互、方向键微调视角 + Home 复位、`V` 仅切相机位置、`Tab` 地形编辑面板
- **2D 遗留**：旧 2D 代码与像素资源已于 2026-12-06 从本分支删除，完整保留在 **`legacy-2d` 分支**（查看/恢复 2D 功能请切该分支）；3D 分支内禁止重新引入 2D 依赖
- **引擎**：Godot 4.7（GDScript，禁用 .NET）位于 `D:\Soft\Godot_v4.7\Godot_v4.7-stable_win64_console.exe`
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
│   ├── Characters/              # Player3D / NPC3D / CharacterModel / InventoryData
│   ├── Combat/                  # Projectile3D（3D 弹射物）
│   ├── Terrain/                 # TerrainWorld / TerrainChunk / WorldProp / BuildingProp / CampfireProp / ItemPickup
│   ├── Core/
│   │   ├── Autoload/            # 16 个 Autoload 单例（见下文）
│   │   ├── Data/                # Congenital（先天候选）
│   │   ├── Skills/              # SkillBase / PassiveTalent / SkillOriginRegistry + Passive origins（MOD 技能 API）
│   │   ├── Systems/             # TimeSystem / CombatSystem / SpawnSystem3D / DayNightLighting
│   │   └── UI/                  # MainMenu / *3D 面板 / ItemIconView / UITheme3D
│   ├── I18n/                    # en_US.json / zh_CN.json
│   ├── Mods/                    # BaseMod.gd（MOD 基类）
│   └── Scenes/                  # MainMenu.tscn（入口）/ Main3D.tscn + Main3D.gd（游戏主场景）
├── core/                        # 本体（namespace=core）：基础逻辑 + 最小启动内容
│   ├── core.json                # 声明 data_categories（类型清单，schema）
│   ├── data/<category>/         # 基础内容数据（保证可启动的最小集，纯数据）
│   └── assets/                  # 基础资源（多数内容程序化生成，可为空）
├── mod/                         # MOD 数据（每个子目录一个 MOD）
│   ├── ashsoil.zombie/          # 丧尸扩展
│   ├── ashsoil.farming/         # 农场扩展
│   ├── ashsoil.farming.apocalypse/
│   └── ashsoil.ability/         # 异能系统扩展
└── doc/                         # 策划案与实现进度文档
```

> MOD 目录规范（与 `core` 同构）：`manifest.json`（元数据 + `entry_point`）+ `data/<category>/*.json` + `scripts/`（继承 `BaseMod` 的入口与系统脚本）+ `assets/{textures,sounds,models,scenes}` + `i18n/`。旧布局（类别目录直接在 MOD 根下）仍兼容；4 个内置 MOD 已迁移到 `data/` 新布局。
> 资源路径一律经 `PathResolver.resolve_asset(ns, relative)` 解析（相对 `assets/`，不写死 `res://`）；实体外观字段 `model` 写 3D 资产相对路径（如 `models/items/wood.glb`），运行时统一走 `PathResolver.load_model_for_data(data)`：按数据所属命名空间（含覆盖链追溯）解析，缺失时回退程序化 Low-Poly 网格；可选展示变换 `model_scale` / `model_offset` / `model_rotation`（角度制）在同一入口应用，模型按绝对路径缓存 `PackedScene`。当前 JSON 声明的 `model` 均已生成 Low-Poly GLB（`core/assets/models/` 与各 MOD `assets/models/`）；单位模型由 `ExternalModelRig` 按命名枢轴（`arm_right` / `leg_0..7` / `wing_left`）播放程序化行走/攻击/闪红，玩家仍使用可染色 `CharacterModel`（手部挂点 `hand_right` / `hand_left` 承载装备模型）。UI 图标优先读数据 `icon` 字段（`PathResolver.load_icon_for_data`，相对 `assets/`），缺失回退 `ItemIconView` 程序化绘制。音频经 `PathResolver.load_audio_asset` 加载：`res://assets/audio` 优先，其次 core/MOD 外部 `assets/audio`（`.ogg` → `.wav`）。
> 资源分层：3D 模型/贴图优先放 MOD 的 `assets/`，`core/assets/` 仅保留保证可启动的最小资源；MOD 内容文案放 `<mod>/i18n/<lang>.json`，本体 `src/I18n/` 只保留通用 UI/系统文案。

> 注：`resource/`（Stardew 等外部像素美术）与 `core/assets/`（2D 贴图）已随 2D 移除，仅存在于 `legacy-2d` 分支。

## Autoload 单例（共 16 个）

注册顺序见 `src/project.godot` 的 `[autoload]` 段，运行时通过名称直接访问：

| 单例 | 职责 |
|---|---|
| `PathResolver` | 资源路径解析（res:// vs mod 路径） |
| `I18nManager` | 多语言文本（zh_CN / en_US） |
| `EventBus` | 全局事件总线（subscribe/emit/unsubscribe） |
| `DataRegistry` | 数据注册中心（命名空间 + 覆盖链） |
| `ModAPI` / `ModManager` | MOD 加载与管理 |
| `SaveSystem` | 多槽位存档 + 世界持久层（1 自动 + 5 手动 + .bak 回退） |
| `SceneSwitcher` | 场景切换 |
| `GameManager` | 游戏全局状态（角色/世界/时间/状态机） |
| `DifficultyManager` | 4 档难度倍率（HP/伤害/移速/生成数/掉落） |
| `ProgressionManager` | 玩家进度曲线（4 阶段 + 疲劳期 + MOD 注入点） |
| `AudioManager` | BGM/SFX/UI 三通道 + 对象池 |
| `FactionManager` | 5 阵营关系矩阵（player/wildlife/zombie/demon/boss） |
| `SkillOriginRegistry` | 技能/天赋 origin 注册中心（MOD 扩展 API） |
| `AccessibilityManager` | 无障碍选项（色盲滤镜 / 字体大小 / 屏幕震动 / 持续按下 / 失焦自动暂停，设置持久化） |
| `ControlsManager` | 按键重绑定（InputMap 运行时覆盖 + 同键冲突清理 + `user://settings.json` controls 段持久化 + 恢复默认） |

**访问规则**：Autoload 通过 `EventBus.subscribe("event_name", callable)` 通信，禁止直接 `get_node("/root/XXX")` 跨场景引用。子系统（如 TimeSystem / SpawnSystem3D / CombatSystem）作为 Main3D 的子节点，通过 `get_node_or_null("TimeSystem")` 访问。

## 数据驱动架构

### DataRegistry 命名空间

- **本体**：namespace = `core`，数据 ID 不带前缀（如 `tool.pickaxe.stone`）
- **MOD**：namespace = MOD 目录名（如 `ashsoil.zombie`），数据 ID 在文件中也不带前缀
- **全限定 ID**：`<ns>:<id>`（如 `core:tool.pickaxe.stone`），查询时优先用全限定 ID
- **覆盖链**：MOD 可注册与本体同 ID 的数据，按加载顺序叠加（`override_chain`），`fields` 指定覆盖字段白名单
- **33 个数据类别**：见 `core/core.json` 的 `data_categories`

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

### 本地化（I18n）

- **玩家可见文案必须走 key**：按钮/标签/Tooltip/Toast/提示/事件横幅统一用 `I18nManager.t("key", params)`，禁止硬编码中文；新增 key 必须同时写入 `src/I18n/zh_CN.json` 与 `src/I18n/en_US.json`（值保持现有中文原文）
- **禁止定义 `tr()`**：会与 `Object.tr` 原生方法冲突，简写别名为 `t()`
- **日志/断言不强制 i18n**：`print` / `push_error` / `push_warning` 可保留中文；**内容数据文案统一走 `I18nManager.data_display_name(data)` / `data_text(data, field)`**——优先 `<field>_key` 显式键，其次自动键 `mod.<ns>.content.<逻辑ID>.<field>`（ns 取字段实际提供者，含覆盖链），缺失回退 JSON 内联 `name` / `description`；本体（core）内容暂保留内联单语
- **语言资源分层**：本体 `src/I18n/` 只保留通用 UI/系统文案（保证零 MOD 可启动）；MOD 内容文案随 `<mod>/i18n/<lang>.json` 提供，`register_mod_translations` 自动加 `mod.<mod_id>.` 前缀（4 个内置 MOD 已生成 `zh_CN.json`，键如 `content.item.bone.name`）
- **设置合并写入**：语言持久化在 `user://settings.json` 的 `language` 段，写入前必须读取合并，不得覆盖 `volumes` / `controls` / `accessibility` / `video` 段
- **语言切换刷新**：面板订阅 `I18nManager.language_changed` 重建文案（保留表单值/选中项/快捷栏注册）；游戏内 HUD 静态文字即时刷新
- **验证**：新增玩家可见文案后运行 `_test_i18n`（含代码字面量键静态扫描，确保两份 JSON 都有该键）

### 性能敏感场景

- **每帧执行的代码**（`_process` / `_physics_process`）：避免 `get_nodes_in_group` 全量扫描，缓存引用
- **距离判定**：优先 `position.distance_squared_to(target)` 避免 sqrt
- **AI tick 降频**：远距单位每 N 帧 tick 一次（参见 NPC3D._process 的降频计数器）
- **Chunk 流式加载**：仅加载/生成玩家周围区块（含 1 圈同步预生成），超出视距卸载
- **地形网格化**：高度场 Chunk（32×32 m，33×33 顶点，平滑网格 + 顶点色），只生成/加载玩家周围 Chunk，超出视距卸载；地形改造经编辑面板笔刷按 Chunk 重建

## 关键系统入口

| 系统 | 文件 | 关键方法 |
|---|---|---|
| 游戏主循环 | `src/Scenes/Main3D.gd` | `_ready` / `_build_world_and_player` / `_process` |
| 地形世界 | `src/Terrain/TerrainWorld.gd` | `create_chunk` / `get_height` / `brush_apply` / `get_save_snapshot` |
| 玩家控制 | `src/Characters/Player3D.gd` | `_process` / `setup` / `cast_skill_at` / `equip_item` |
| NPC AI | `src/Characters/NPC3D.gd` | `_process` / `setup` / FSM 五态 |
| 敌人生成 | `src/Core/Systems/SpawnSystem3D.gd` | 玩家周围地表生成 / 超距回收 |
| 时间/季节/天气/温度 | `src/Core/Systems/TimeSystem.gd` | `get_game_hour` / `is_daytime` / `get_current_temperature` |
| 昼夜光照 | `src/Core/Systems/DayNightLighting.gd` | 太阳/月亮/环境光平滑过渡 |
| 战斗 | `src/Core/Systems/CombatSystem.gd` | `calculate_damage` |
| 存档 | `src/Core/Autoload/SaveSystem.gd` | `save_game(slot)` / `load_game(slot)` / 世界持久层 |
| MOD 加载 | `src/Core/Autoload/ModManager.gd` | `load_all_mods` / `notify_tick` |
| UI 主题/图标 | `src/Core/UI/UITheme3D.gd` / `ItemIconView.gd` | 统一方格样式 / 程序化几何图标 |

## 玩家偏好与设计约束

- **美术风格**：Low-Poly 3D（低多边形 + 纯色/顶点色材质，低饱和灰烬色调），第三人称点击移动式操作（方向键转视角，鼠标不锁定）；单位模型 ≤2,000 三角形（详见策划案 §8.8 / V4.0 变更总纲）
- **UI 规范（正式版观感）**：新 UI 一律走 `UITheme3D` 组件（menu_button/primary_button/ghost_button/danger_button、focus_ring 焦点环、hud_bar、label、form_row、menu_background），禁止裸 `Button.new()` + 硬编码位置；布局用锚点/容器（相对屏幕边缘或居中），进度条/列表/输入框用主题工厂；界面打开时 grab_focus 首个可交互控件（键盘/手柄可操作）；菜单背景统一 `menu_background()`（渐变+余烬+暗角），HUD 信息框用 `hud_panel_style`
- **角色外观**：由模型部件组合 + 材质染色（不写死整体模型）；定制维度 schema 沿用旧版
- **数据存储**：所有单位/物品/配方数据存 JSON，启动时加载，禁止写死在代码中
- **数据驱动红线**：任何内容/平衡数据（物品、配方、难度倍率、开局物资、世界散布、阵营关系等）必须存 JSON，禁止在 GDScript 写死
- **分层职责（2026-12-06 确认）**：`core` 只保留基础逻辑 + 最小启动内容数据 + schema（`data_categories`、类型定义、引擎默认值）；更丰富的内容数据、资源与**特殊事件逻辑**放在各 MOD；其余 MOD 都依赖 `core`；MOD 可按加载顺序对同名 ID 向前覆盖（`override_chain`）。原"不做 core/data 迁出"的旧决策作废，迁移按事件 → 生物 → 其余类别逐步进行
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

## ⚠️ 脚本类缓存坑（必读）

Godot 运行时通过 `.godot/global_script_class_cache.cfg` 解析 `class_name` 全局类。**该缓存只在执行 `--import`（或打开编辑器）时刷新**。

- **症状**：新增了 `class_name` 脚本后，直接运行游戏 → 引用该类的脚本全部编译失败 → 主场景缺脚本，表现为**进入游戏后全屏黑、无任何 UI**，且控制台刷 `Identifier "XXX" not declared`
- **规则**：凡是合并/拉取后引入了新 `class_name` 脚本，**必须先执行一次 `--import` 再启动游戏**（见常见命令）；回归测试脚本前也应先 `--import`
- **验证方法**：`--headless --path src res://Scenes/Main3D.tscn --quit-after 240` 无 SCRIPT ERROR 即缓存正常

## 常见命令

```powershell
# 刷新脚本类缓存 + 导入资源（合并/新增 class_name 后必须先跑这个）
D:\Soft\Godot_v4.7\Godot_v4.7-stable_win64_console.exe --headless --path d:\Code\Ashsoil\src --import

# 在 PowerShell 中运行游戏（Windows）
D:\Soft\Godot_v4.7\Godot_v4.7-stable_win64_console.exe --path d:\Code\Ashsoil\src

# 启动 Godot 编辑器（如有本地 Godot）
godot --editor --path d:\Code\Ashsoil\src
```

## 文档约定

- **代码引用**：使用 markdown 链接 `[NPC3D.gd](file:///d:/Code/Ashsoil/src/Characters/NPC3D.gd#L100-L120)` 指向具体行范围
- **代码块**：包含语言标签（` ```gdscript ` / ` ```json `）
- **变更记录**：在 `实现进度.md` 末尾按日期追加表格行，包含日期/章节/简述
- **不主动创建文档**：除非用户明确要求，不创建 README 或其他 .md 文件
