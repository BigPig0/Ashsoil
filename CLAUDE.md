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
│   ├── Characters/              # Player3D / NPC3D / CharacterModel / PlayerActionRig / InventoryData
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
├── doc/                         # 策划案与实现进度文档
└── tools/blender/               # Blender 无头模型生成与预览管线（build_models.py / render_preview.py）
```

> MOD 目录规范（与 `core` 同构）：`manifest.json`（元数据 + `entry_point`）+ `data/<category>/*.json` + `scripts/`（继承 `BaseMod` 的入口与系统脚本）+ `assets/{textures,sounds,models,scenes}` + `i18n/`。旧布局（类别目录直接在 MOD 根下）仍兼容；4 个内置 MOD 已迁移到 `data/` 新布局。
> 资源路径一律经 `PathResolver.resolve_asset(ns, relative)` 解析（相对 `assets/`，不写死 `res://`）；实体外观字段 `model` 写 3D 资产相对路径（如 `models/items/wood.glb`），运行时统一走 `PathResolver.load_model_for_data(data)`：按数据所属命名空间（含覆盖链追溯）解析，缺失时回退程序化 Low-Poly 网格；可选展示变换 `model_scale` / `model_offset` / `model_rotation`（角度制）在同一入口应用，模型按绝对路径缓存 `PackedScene`。当前 JSON 声明的 `model` 均已生成 Low-Poly GLB（`core/assets/models/` 与各 MOD `assets/models/`）；单位模型由 `ExternalModelRig` 驱动——带骨骼动画的 GLB 播放内置 `idle` / `walk` / `attack`，无动画模型按命名枢轴（`arm_right` / `leg_0..7` / `wing_left`）程序化摆动，统一支持闪红/渐隐，玩家使用可染色 `CharacterModel`（加载 `core/assets/models/units/player.glb` 平滑分件低模，手部挂点 `hand_right` / `hand_left` 承载装备模型）。UI 图标优先读数据 `icon` 字段（`PathResolver.load_icon_for_data`，相对 `assets/`），缺失回退 `ItemIconView` 程序化绘制。音频经 `PathResolver.load_audio_asset` 加载：`res://assets/audio` 优先，其次 core/MOD 外部 `assets/audio`（`.ogg` → `.wav`）。
> 资源分层：3D 模型/贴图优先放 MOD 的 `assets/`，`core/assets/` 仅保留保证可启动的最小资源；MOD 内容文案放 `<mod>/i18n/<lang>.json`，本体 `src/I18n/` 只保留通用 UI/系统文案。
> 模型制作管线：`tools/blender/build_models.py`（Blender 4.5 无头模式生成 GLB：平滑体块 + 程序化可平铺 albedo/normal 贴图内嵌 GLB + 骨骼/枢轴动画）与 `tools/blender/render_preview.py`（预览渲染对比图）。单位模型优先由 `ExternalModelRig` 播放 GLB 内置 `idle` / `walk` / `attack` 骨骼动画，无动画模型回退按命名枢轴程序化摆动。
> 批量生成命令：`blender -b --factory-startup -P tools/blender/build_models.py -- --names all --batch-root d:\Code\Ashsoil`（按脚本 `MODEL_HOME` 写入各命名空间 `assets/models/`）；单目录调试用 `--names a,b,c --out <目录>`。写建筑/道具几何时注意 `box(size)` 的 size 轴序是 `(宽,深,高)`，`size.y` 是深度不是高度。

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
| `SaveSystem` | 泰拉瑞亚式存档：世界态持久层（地形/时间/实体）+ 人物存档（背包/装备随人物）+ .bak 回退，无独立槽位入口 |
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
- **35 个数据类别**：见 `core/core.json` 的 `data_categories`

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

### 玩家持握与动作（poses 类别）

- **数据位置**：`core/data/poses/grips.json`（握持档案）与 `core/data/poses/actions.json`（动作关键帧），JSON 可写数组文件，每条自带 `id`；类别已登记到 `core.json` 的 `data_categories` 与 `ModManager` 兜底清单
- **grip 档案字段**：`hand`（right/left 决定渲染手与 IK 驱动手）、`rotation`（装备模型角度制欧拉）、`grip_height`（物品原点沿手上移量）、可选待机手位 `idle_r` / `idle_l` 与手部朝向 `idle_rrot` / `idle_lrot`；解析优先级为 物品内联 `grip` > 物品 `grip_id` > 类型/类别映射 > 内置回退
- **action 字段**：`duration`（秒）+ `keys` 关键帧数组，关键帧 `{t, rhand, lhand, rrot, lrot, event}`——`rhand/lhand` 为模型局部坐标手部目标，`rrot/lrot` 为手部模型空间朝向（缺省=手随前臂），`event` 取值 `hit` / `release` / `consume` / `plant` / `place` / `use`，到达时间由 `PlayerActionRig` 只触发一次，`Player3D` 负责玩法结算
- **动作映射**：攻击 gun→`gun_fire`、bow→`bow_draw`、pickaxe/hoe/sickle/axe→`chop`、spear→`spear_thrust`、重型→`slash_2h`、空手→`punch`、其余→`slash_1h`；施法 fireball/fire_spear→`cast_charge`、lightning/earth→`cast_raise`、其余→`cast_ground`；食物→`eat`、种子→`plant`、放置→`place`
- **两段手臂契约**：`CharacterModel` 为肩→肘 0.26 m、肘→手 0.24 m 两段结构，`PlayerActionRig` 用解析二骨 IK 求解肘位并覆盖 `arm_*` / `elbow_*` 旋转（在 `CharacterModel.animate()` 之后调用，后写生效）；新增动作/握持只改 JSON，不改代码
### 角色外观与服装（customization 类别）

- **数据位置**：`core/data/customization/{hair,face,eyes,brows,nose,mouth,outfit_top,outfit_bottom,outfit_shoes,outfit_head}.json`，数组文件、每条自带 `id`；类别已登记到 `core.json` 与 `ModManager` 兜底清单
- **条目 schema**：`{id, kind, style, name_key, sleeves?, head_scale?}`（只作样式目录 / UI 名称；具体几何在玩家 GLB 的命名变体网格中，不再写盒/柱/球部件）
- **模型资源**：`core/assets/models/units/player.glb` 由 `tools/blender/build_models.py` 的 `build_player()` 生成（平滑分件低模）。关节约定 `ArmL/R → ElbowL/R → HandL/R`（0.26 / 0.24 m）、`LegL/R → LegScaleL/R`、`Head`、`HipRoot`；变体网格命名 `<组>_<样式>_<部件>`（组：Face/Hair/Eyes/Brows/Nose/Mouth/Top/Bottom/Shoes/Helm）；材质名固定 `m_skin / m_hair / m_eye / m_sclera / m_mouth / m_upper / m_lower / m_shoe / m_trim / m_metal`，Godot 端按名覆盖 albedo 染色
- **坐标约定**：模型原点脚底、+Y 向上、正面 -Z；头节点 y=1.66、肩 y=1.40、髋 y=0.92；肩/袖球球心与手臂枢轴重合，抬臂不露接缝
- **appearance 键**：`hairstyle / face_style / eye_style / brow_style / nose_style / mouth_style / outfit_top / outfit_bottom / outfit_shoes / outfit_head(-1) / height(0.94~1.06) / weight(0.85~1.15)` + 6 色；旧键（`head` 与五色）保留兼容
- **身高/体型**：身高只改腿长与髋/躯干/头/肩纵向位置，**肩→肘 0.26m、肘→手 0.24m 恒定**（保护 PlayerActionRig 二骨 IK）；体型只缩放躯干/头/四肢网格的 x/z 厚度，不移动肩枢轴
- **分层**：`appearance` 是创建基线；装备外观写入 `CharacterModel.set_equipment_visuals(overrides)` 覆盖层（颜色 + `outfit_*` 样式），**卸下装备清空覆盖层即恢复创建时默认款**，装备颜色不得写回 `appearance`
- **装备数据**：20 件防具在 `color` 之外增加 `outfit_style`（对应部位 style）；头部装备同时隐藏发型。`Player3D._apply_equipment_visuals()` 每次从空字典重建完整覆盖（空装备也调用空字典）
- **渲染开关**：`CharacterModel.customization_enabled` 默认 false（NPC 只显示发型与基础身体，隐藏五官/服装/头盔），玩家与两个角色预览显式开启；变体切换只改网格可见性、颜色只改材质；身高/体型只改变换，不得销毁或改写肩/肘/手/腿关节
- **兼容**：旧存档缺新键时取默认；样式值读取统一 `int()`（JSON 数字可能是 float）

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
| 玩家持握/动作 | `src/Characters/PlayerActionRig.gd` | `get_grip` / `set_held_items` / `play` / `update`（二骨 IK） |
| 角色外观/服装 | `src/Characters/CharacterModel.gd` | `set_appearance_all` / `apply_appearance` / `set_equipment_visuals` / `set_customization_enabled` |
| NPC AI | `src/Characters/NPC3D.gd` | `_process` / `setup` / FSM 五态 |
| 敌人生成 | `src/Core/Systems/SpawnSystem3D.gd` | 玩家周围地表生成 / 超距回收 |
| 时间/季节/天气/温度 | `src/Core/Systems/TimeSystem.gd` | `get_game_hour` / `is_daytime` / `get_current_temperature` |
| 昼夜光照 | `src/Core/Systems/DayNightLighting.gd` | 太阳/月亮/环境光平滑过渡 |
| 战斗 | `src/Core/Systems/CombatSystem.gd` | `calculate_damage` |
| 存档 | `src/Core/Autoload/SaveSystem.gd` | `save_game(slot)` / `load_game(slot)` / 世界持久层 |
| MOD 加载 | `src/Core/Autoload/ModManager.gd` | `load_all_mods` / `notify_tick` |
| UI 主题/图标 | `src/Core/UI/UITheme3D.gd` / `ItemIconView.gd` | 统一方格样式 / 程序化几何图标 |

## 玩家偏好与设计约束

- **美术风格**：Low-Poly 3D（低多边形 + 程序化贴图/纯色材质，低饱和灰烬色调），第三人称 WASD 移动 + 角色始终面朝鼠标（方向键转视角，鼠标不锁定）；单位/物品模型不设单模型硬性面数上限，按观感与运行帧率控制（单屏可见单位总面数建议 ≤30 万，必要时 LOD/合批，详见策划案 §8.8 / V4.0 变更总纲）；模型统一经 `tools/blender/` 无头管线生成，禁止回到方块拼装的像素体风格
- **UI 规范（正式版观感）**：新 UI 一律走 `UITheme3D` 组件（menu_button/primary_button/ghost_button/danger_button、focus_ring 焦点环、hud_bar、label、form_row、menu_background），禁止裸 `Button.new()` + 硬编码位置；布局用锚点/容器（相对屏幕边缘或居中），进度条/列表/输入框用主题工厂；界面打开时 grab_focus 首个可交互控件（键盘/手柄可操作）；菜单背景统一 `menu_background()`（渐变+余烬+暗角），HUD 信息框用 `hud_panel_style`
- **HUD 布局（2026-12-12 定案，2026-12-13 调整）**：左上只显示角色状态条（HP/异能/饱食/饥渴/体力/体温），**透明无面板背景、不显示属性/物品/历史日志文字**；左下为圆形头像（SubViewport 实时渲染 + 圆形遮罩，直径 150px），头像上方为**逐条天赋列表**（每条一行名称 + 更小的说明文字，最多 3 条 + “等 N 个”，无背景，点击打开天赋面板），头像下方两行属性；功能按钮（包 B / 建 N / 制 C / 科 K / 装 P）沿头像上缘向右环形排列，带快捷键角标；快捷栏锚定底边居中
- **面板布局（2026-12-12 定案）**：背包面板下沿贴快捷栏上沿、10 列同轴，高度不固定（约 4.5 行可视 + 滚动），最高点不越过屏幕下半部分；制作（C）与建造（N）为**上半屏 20 列网格 + 分类页签**，制作时同时打开背包；建造面板带「出售」模式（点击建筑返还全部材料）；装备面板（P）与背包成对打开，拖拽到对应槽位穿戴、点击卸下。面板成对关系由 Main3D 统一管理，禁止各自独立开关导致只关一半
- **建造放置（2026-12-12 定案）**：参考命令与征服 3 / 魔兽争霸 3 的 RTS 手感——点击建造面板条目后面板收起并出现建筑虚影（1m 网格吸附），绿色滤镜=可建造 / 红色=不可建造（水面、坡度>0.9m、与建筑/采集物/单位重叠、压住玩家、超出世界边界）；**左键按下锁定位置并进入旋转，按住移动鼠标绕 Y 轴调朝向，松开确认放置**；**右键 / Esc 取消**；朝向随世界存档持久化。实现入口 `BuildingPlacementPreview` + `Main3D._start_placement / _can_place_at`，合法性判定与占用数据均来自建筑 JSON（`size` 支持 `[w,d]` 与 `{width,height}`）
- **地图网格（2026-12-12 定案）**：`MapGrid`（`src/Terrain/MapGrid.gd`）是 1m 网格子系统，逐格属性 `fertility`（肥力）/ `moisture`（湿度）/ `occupant`（建筑占用）。默认值由种子 + 地表类型 + 高度确定性生成；修改走稀疏覆盖 `get_save_snapshot()` 写入 `world_live` 的 `grid` 段；建筑占地用 `Main3D.building_cells_for(pos,data,yaw)`（旋转矩形覆盖格心）统一登记与判定。种植/陷阱/领地等需要格子属性的系统一律走 `MapGrid`，禁止各自维护坐标系
- **批量建造（2026-12-12 定案）**：建筑 JSON 字段 `batch_build`（木篱笆 `building.fence_wood` 开启）。选中后左键按下=起点，按住拖动在起点与当前格之间铺满虚影，松开批量落成；颜色语义：绿=可建、红=该格地形/占用不允许（只红该格）、灰=地形合法但材料不足（按拖动顺序累计，前面够的仍绿）；落成只生成绿格并一次性扣材料，单次上限 64 格。非批量建筑保持"按住旋转 / 松开落成"
- **手持放置物 / 手持种子（2026-12-12 定案）**：物品 JSON 标 `placeable: true`（再加可选 `light_radius`）即视为可放置物，装备在手上时鼠标处显示**该物品的虚影**（与建造同源的 1m 吸附 + 绿/红合法性），左键放置并消耗 1 件，落成对象为 `PlacedItemProp`（模型 + 可选 OmniLight3D + 小碰撞体），随世界实体快照 `placed` 段持久化。手持带 `seed_item` 关联的植物种子时显示**幼苗/树苗虚影**，左键种植：落在空耕地格上则占用该耕地，落在普通地面则新建独立植株（`WorldProp.planted_in_plot=false`）。放置/种植**不要求按住旋转**；打开任意面板/进入建造或地形编辑时虚影自动隐藏
- **植物分阶段（2026-12-12 定案）**：植物 JSON 用 `stage_defs`（`[{at,name,scale,drops}]`）描述阶段——按进度阈值取当前阶段、按 `scale` 缩放模型、按 `drops` 决定该阶段可收获材料；当前阶段 `drops` 非空即 `can_harvest()`（幼树可出木材，成熟才出种子）。无 `stage_defs` 时回退 `stages` + `harvest` 旧字段（必须成熟才可收）。收获后：耕地作物恢复空耕地，地面种植/树木类直接移除节点。橡树种子闭环：`object.tree.oak` 砍伐必掉 `item.oak_seed`，`plant.tree.oak` 供种植生长
- **制造/建造去重（2026-12-12 定案）**：制造面板过滤掉产出为建筑（`result.id` 以 `building.` 开头或 `buildings` 类别存在该 id）的配方，建筑统一只在建造面板出现，禁止两处重复
- **创意模式开关 / 无限资源（2026-12-12 定案）**：`Tab` 调试面板顶部提供「创意模式」开关（`Main3D._set_creative_mode`），开启后同步 `world_meta.creative_mode` + `Player3D.creative_mode`，并即时刷新建造/制作面板置灰与手持虚影；**一切数值不消耗**——物品（制作/建造/放置/播种/烹饪/召唤/鱼饵/箭矢）、工具/防具耐久、技能能量（无视能量不足门槛）、跳跃体力、饱食/饥渴衰减；关闭后恢复常规消耗。任何新增消耗点都必须尊重 `Player3D.creative_mode`（物品与材料走 `Player3D.consume_item/has_materials/consume_materials`），禁止在新系统里绕过该判定
- **气温随时间与天气变化（2026-12-12 定案）**：温度 = 季节基础（**按季节内日期在 `start→mid?→end` 间渐变，季节交界连续**）+ 温度模式偏移 + 季节摆幅×昼夜余弦（14:00 峰 / 02:00 谷）+ 天气偏移（晴暖雨冷，夜间按 35% 缩放），`TimeSystem._target_temperature()` 计算、8s 平滑跟随；参数一律在 `core/data/worldgen/temperature.json`（`worldgen.temperature.default`），禁止把温度写成季节常量；HUD/屏幕色调/体温伤害统一读 `get_current_temperature()`，色调阈值读 `worldgen.environment.default` 的 `cold/heat_threshold_c`
- **体温与体感温度（2026-12-13 定案）**：环境温度不直接扣血，先折算**体感温度**（环境 + **单字段 `temperature_mod`（正=保暖 / 负=降温）** + 火源辐射 + 食物调节，遮蔽按 `shelter_ratio` 向舒适 22°C 靠拢），再以约 20s 时间常数驱动 `Player3D.body_temperature`（37°C 基准，`worldgen.environment.default` 的 `body_temp_*` 字段）。**中暑 = 体温 >38.5°C、失温 = 体温 <35°C**，伤害与 debuff、屏幕冷暖色调都按体温判定；左上状态区新增「体温」条（显示 °C，绿/橙/蓝三态）。**火源只在低温时供暖（`active_below_c`，默认 30°C）且最多补到舒适温度，热天靠近篝火不会升温**；**负值 `temperature_mod` 装备只在高温时生效（`active_above_c`，默认 26°C）**；正值保暖始终生效（夏天穿厚甲仍会热）。**烈火地狱/冰河时代**为季节覆盖：温度基础固定取盛夏中段 32°C / 严冬中段 −4°C（`TimeSystem.get_effective_season_key()`）。新增修正来源必须走数据字段：篝火/火把 `heat_bonus/heat_radius/active_below_c`、地板 `shelter_ratio/shelter_radius`、装备/配饰 `temperature_mod`（可选 `active_above_c`）、食物 `temperature_mod/temperature_duration`，禁止在 UI/玩法代码里另写温度加成或另开保暖/降温双字段
- **植物温度应激（2026-12-13 定案）**：作物生长只看**室外实时温度**（不看季节字段）：植物数据 `temperature` 的 `min/max` 是存活界限、`growth_min/growth_max` 是最适区间；最适 1.0 → 边界 0.2 → 越界 0 且持续掉 HP（渐进，类似中暑 Buff，速率随越界幅度提高），回到区间缓慢回血；HP 归零才死亡（耕地复原空耕地 / 地面植株与树木移除 + `crop_temp_death` 提示）。速率/回血/边缘倍率一律在 `worldgen.environment.default` 的 `plant_*` 字段，禁止把作物生长写回纯 `growth_time` 或季节判断
- **果实/种子掉落（2026-12-13 定案）**：植物收获分「果实/产物」与「种子」两类，全部写在 `stage_defs[].drops` 中，**禁止在作物代码里写死掉落**；成熟阶段掉种子、未成熟阶段只可少量果实无种子。数量用 `LootTable`：固定 `count` 或区间 `count_min/count_max`（默认二项式分布，中间值概率最高、两端低，可用 `count_weights` 覆盖），种子统一 0~4 颗；所有掉落结算走 `Main3D._apply_drops_to_player`（含 DropLuck 与丰收额外判定）
- **每日随机宝箱（2026-12-13 定案）**：`worldgen.scatter.default.daily_chests` 配置 `per_day/max_total/pool[{id,weight}]`，`day_changed` 时在玩家周边随机补充；`max_total` 以地图上**实际存在的宝箱数**为准（开启后空出名额），生成需避开水面、贴脸玩家与既有采集物；宝箱内容由物体 JSON 的 `loot` 段随机生成（`LootTable.roll_chest_loot`）：按 `types_weights` 抽 **1~5 种物品**（1 种概率最高、种类越多越稀有），按 `value_min~value_max` 总价值预算与物品 `sell_value` 折算数量（单条 `max_count` 上限），宝箱等级用 `loot.level` 标记；新增宝箱类型/掉落只改物体数据，禁止写死在代码里
- **角色外观**：由模型部件组合 + 材质染色（不写死整体模型）；定制维度 schema 沿用旧版
- **数据存储**：所有单位/物品/配方数据存 JSON，启动时加载，禁止写死在代码中
- **数据驱动红线**：任何内容/平衡数据（物品、配方、难度倍率、开局物资、世界散布、阵营关系等）必须存 JSON，禁止在 GDScript 写死
- **分层职责（2026-12-06 确认）**：`core` 只保留基础逻辑 + 最小启动内容数据 + schema（`data_categories`、类型定义、引擎默认值）；更丰富的内容数据、资源与**特殊事件逻辑**放在各 MOD；其余 MOD 都依赖 `core`；MOD 可按加载顺序对同名 ID 向前覆盖（`override_chain`）。原"不做 core/data 迁出"的旧决策作废，迁移按事件 → 生物 → 其余类别逐步进行
- **战斗操作（2026-12-08 定案）**：角色**始终面朝鼠标**；左键固定朝角色面前使用当前物品——近战按武器 `attack_range` / `attack_width` 前方矩形区扫击，弓/枪/火球向前弹道并按碰撞体积命中单位；禁止用鼠标点击位置决定攻击目标或技能落点。采集/砍树/挖矿同样由前方武器碰撞结算，掉落物走近自动拾取
- **弹药槽（2026-12-13 定案）**：装备面板除六件装备外固定两个弹药槽——`quiver`（箭筒，只收 `ammo_kind=arrow`）与 `magazine`（弹夹，只收 `ammo_kind=bullet`），由 `Player3D._slot_for_item` 分类、拖拽入槽保留整叠、卸下整叠返还。弓/枪从各自槽位消耗 1 发（`get_weapon_ammo_kind` → `consume_ammo`），空槽禁止射击并提示 `game.attack.need_arrow/need_bullet`；箭矢 `damage_bonus` 计入伤害，创意模式免消耗，弹药随装备快照存档。新增弹药/武器只需写 `ammo_kind` 数据字段，禁止在射击代码里写死 `item.arrow`
- **游泳与下蹲（2026-12-13 定案）**：脚下水深 ≥ `swim_depth_m`（默认 0.9m）且在水面附近自动游泳——空格上浮 / `Alt` 下沉 / 松开浮向水面，移速 ×0.6、体力 5/s（走路 0.5/s，静止回复 12/s），模型播放前倾划水打水姿态；地面按住 `Alt` 为下蹲（移速 ×0.5、镜头/模型压低、不可跳跃），普通与创意模式都生效；创意模式空格上升、`Alt` 下降，落地后 `Alt` 转下蹲。参数全部在 `worldgen.environment.default` 的 `swim_* / walk_stamina_per_sec / crouch_speed_mult`；`descend` 输入动作（Alt）已注册到 InputMap 与 ControlsManager。出生点自动避开海平面以下（`Main3D._find_dry_spawn`），避免一出生就在水里
- **钓鱼品质（2026-12-13 定案）**：钓竿品质全部由工具 JSON 的 `fishing` 段属性实现——`success_chance` 起竿成功率、`bite_min/bite_max` 单次等待时间、`hook_window` 咬钩窗口、`treasure_chance` 宝箱率、`fish_pool`/`treasure_pool` 的 `{id,weight}` 鱼种/物品比例；结算统一走 `Player3D.roll_fishing_result`（成功率 → 宝箱/鱼池 → 权重抽取），宝箱池为空回退鱼池，成功与失败都扣 1 耐久。禁止在钓鱼代码里写死鱼种/物品，新增鱼或宝箱物品只改数据。**手持与流程**：钓竿必须带 `model`（`models/items/fishing_rod.glb`）并走 `grip.rod`，甩竿/收线播放 `action.fish_cast` / `action.fish_reel`（第一人称同步手势）；甩竿后角色定住，底部 HUD 显示进度条（`fishing_state_changed` / `fishing_progress_changed`），**移动/跳跃/攻击/提前收竿都会中断本次钓鱼并判失败**；相关提示键 `game.fishing.cancel_move/failed/reel`。**鱼漂/鱼线**：甩竿后由 `FishingVisual` 在目标水面生成红白鱼漂（周期浮动 + 每 ~2.8s 短促抽动）和从 `get_fishing_rod_tip()`（手持模型顶端）到鱼漂的鱼线，收竿/中断隐藏；**钓鱼期间角色不再跟随鼠标旋转，鼠标恢复系统指针（不显示鱼钩图标）**
- **鼠标图标与目标高亮（2026-12-13 定案）**：游戏内隐藏系统光标，由 `CursorIcon` 自绘图标（手/斧/镐/鱼钩/剑/准星，数据可用 `cursor_icon` 覆盖）；`Player3D.get_selected_cursor_kind()` 决定图标、`get_selected_attack_range()` 由 `cursor_range` > `attack_range`/`reach_max` 决定半径，`Main3D.get_clamped_cursor_world()` 把图标钳制在角色攻击圆边缘；**鼠标超出攻击距离时恢复真实鼠标指针（自绘图标仍在圆边）**；**鼠标悬停快捷栏/左下按钮/右上小地图/任意面板 UI 时恢复系统鼠标并隐藏自绘图标**；目标高亮用 `MeshInstance3D.material_overlay` 菲涅尔边缘光——资源（树/石/草药/作物/宝箱）橙色、敌对单位（`behavior=hostile` 或 Boss）红色；第一人称/面板/建造/编辑模式清除高亮
- **UI 堆叠合并与装备拖拽（2026-12-13 定案）**：背包/快捷栏/装备槽之间拖动同 ID 可堆叠物品一律**合并**（`InventoryData.place_slot` 与 `Player3D.merge_into_equipment`：目标补满、超出部分留在鼠标上；目标已满不交换）；不同物品才交换。装备面板位于右侧，槽位支持拖出到背包/快捷栏/其它槽位（`take_equipment_item`；未移动的单击=卸下），弹药槽显示剩余数量；「整理」先合并同 ID 堆叠再排序（`InventoryData.sort_inventory`）。堆叠上限统一走 `InventoryData.get_max_stack()`
- **两种相机模式操作不同（2026-12-08 定案）**：**第三人称**用方向键微调视角（鼠标不锁定），近战/投射物判定**忽略高度**（只按水平面距离，与 2D 体验一致）；**第一人称**（`V` 切换）改为射击游戏式操作——锁定鼠标、鼠标移动改 yaw/pitch（俯仰 ±83°）、屏幕中心固定准星，攻击沿相机准心做 **3D 判定并考虑高度**，技能落点取准心命中点
- **按住左键连续攻击（2026-12-09 定案）**：武器/工具按住左键按冷却连续挥击，主动技能冷却+能量满足时自动续放；食物/建造/钓鱼等交互仍为单击一次。**第一人称使用独立视角模型**（`FirstPersonViewModel`）：复用玩家 GLB 的 `ArmL/R → ElbowL/R → HandL/R` 手臂链（含服装袖子/手套，随 appearance 与装备覆盖层同步），只显示手臂、不显示角色本体（避免相机穿入头部/躯干）；武器/元素球挂真实手部挂点；**第一人称动作按同一 `action_id` 映射为视角模型专属手势**（直拳/单手斜挥/双手重挥/过顶劈砍/拉弓/枪械后坐/三种施法/进食饮用/种植/放置），与第三人称关键帧分开，由 `FirstPersonViewModel.play_action` 用 tween 驱动肩肘；第三人称仍显示完整角色模型并播放 `actions.json` 关键帧
- **选择界面卡片网格（2026-12-09 定案，2026-12-13 补充详情）**：角色/世界选择统一用可滚动卡片网格——角色卡 246×398 圆角竖版（1:1.618 黄金比例、首张为“＋”新建卡），世界卡 420×260 圆角横向大卡；卡面信息用半透明遮罩叠在底部，点击卡片即进入下一级，删除移到卡片右上角「×」；**卡片左上角新增「详情」按钮**，点击打开居中详情弹窗（角色：头像 + 创建时间/游玩时长/属性/先天列表；世界：预览图 + 种子/地图大小/难度/游戏日/最后保存/MOD 数），弹窗打开时聚焦关闭按钮、Esc/点击遮罩关闭，不进入游戏；世界卡面必须是**真实游戏截图**（`saves/{world_id}/preview.png`，进入世界 2 秒、手动/自动存档时抓屏更新），禁止使用 2D 像素噪声缩略图；角色卡面用隐藏 SubViewport 实时渲染的正面照
- **存档机制（2026-12-10 定案）**：取消独立槽位存档与读档入口（主菜单“读取存档”、暂停菜单槽位、F5/F9 快捷键全部移除），改为泰拉瑞亚式——世界态（地形/时间/探索/实体）自动持久化到 `user://worlds/{world_id}/world_live.dat`（每 60 秒 / 地形改动去抖 / 返回主菜单前保存），人物随身进度（背包/装备/天赋/生命/状态/游玩时长）写回 `user://saves/characters/{char_id}.json`，进入任何世界都从角色文件恢复（**背包跟随人物**）；世界文件只记录该角色在此世界的位置与复活点；世界卡片的最后保存时间随自动保存刷新
- **测试存档隔离**：自动化测试创建角色/世界前必须调用 `SaveSystem.use_test_storage(tag)`，禁止写入 `user://saves` / `user://worlds` 真实存档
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
