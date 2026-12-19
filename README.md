# Ashsoil: Awakening Land

> 灰烬之地 · 觉醒 —— 3D 风格化写实（Stylized Realism）沙盒生存游戏
> 引擎 **Godot 4.7**（标准版，GDScript，不使用 .NET）

Ashsoil 是一款融合**丧尸生存、农耕经营与近战/远程战斗**的 3D 沙盒生存游戏。世界由**平滑高度场地形**生成，采用 **Stylized Realism（风格化写实）美术**（俯视重剪影与地块可读、第一人称重材质与工具手感，统一智能材质与色调映射）与低饱和灰烬色调；玩家以第三人称固定俯视视角游玩（可切换第一人称），在荒野中采集、建造、耕种、钓鱼、战斗，并通过天赋与异能逐步成长。

本项目从架构上分为「本体（`core`）+ 内容扩展（`mod/`）」两部分：基础逻辑与最小启动内容属于本体，更丰富的生物、农作物、丧尸、异能内容以及特殊事件逻辑全部以 MOD 形式提供，本体不依赖任何 MOD 也能启动。

---

## 技术栈

| 项目 | 说明 |
|------|------|
| 引擎 | Godot 4.7 stable（`gl_compatibility` 渲染器） |
| 脚本 | GDScript（Tab 缩进、中文注释、英文标识符） |
| 视口 | 1920×1080，UI 走 `CanvasLayer`，与 3D 世界渲染解耦 |
| 架构 | 数据驱动（JSON）+ Autoload 单例 + EventBus 事件总线 + MOD 覆盖链 |
| 美术 | Stylized Realism 智能材质模型与程序化 PBR 贴图，由 `tools/blender/` 无头管线批量生成 GLB |

---

## 快速开始

1. 安装 **Godot 4.7**（[官网下载](https://godotengine.org/download)，使用标准版，无需 .NET）。
2. 首次打开或拉取到新增 `class_name` 的脚本后，先执行一次资源导入（刷新脚本类缓存）：
   ```powershell
   godot --headless --path src --import
   ```
3. 运行游戏：
   ```powershell
   godot --path src
   ```
   主场景为 `res://Scenes/MainMenu.tscn`，从主菜单创建角色与世界后进入 `Main3D.tscn`。
4. 用编辑器打开工程：
   ```powershell
   godot --editor --path src
   ```

> Windows 下若使用官方控制台版，可把 `godot` 换成完整路径，例如
> `D:\Soft\Godot_v4.7\Godot_v4.7-stable_win64_console.exe`。

---

## 操作说明

| 操作 | 按键 |
|------|------|
| 移动 | `W` `A` `S` `D` |
| 跳跃 / 游泳上浮 | `Space` |
| 下蹲 / 游泳下潜 / 创意模式下降 | `Alt` |
| 攻击 / 使用手持物（可按住连续攻击） | 鼠标左键 |
| 交互 | 鼠标右键 / `E` |
| 快捷栏 | `1` ~ `0`，滚轮切换 |
| 背包 | `B` |
| 建造 | `N` |
| 制作 | `C` |
| 研究（占位，暂显示提示） | `K` |
| 装备 | `P` |
| 地图 | `M` |
| 天赋 | `J` |
| 角色面板 | `G` |
| 切换第一 / 第三人称 | `V` |
| 地形编辑面板 | `Tab` |
| 时间倍速切换（1x ↔ 60x） | `T` |
| 视角微调 / 复位 | 方向键 / `Home` |
| 丢弃 / 删除 | `Q` / `X` |
| 暂停菜单 | `Esc` |

- 角色始终面朝鼠标（钓鱼、打开面板时除外），左下角头像环形按钮提供面板入口。
- 键位可在「暂停菜单 → 设置」中重绑定（`ControlsManager` 运行时覆盖 InputMap），配置持久化到 `user://settings.json`。

---

## 目录结构

```
Ashsoil/
├── src/                         # Godot 工程（res:// 等价目录）
│   ├── project.godot             # 工程配置 + 16 个 Autoload 注册 + InputMap
│   ├── Scenes/                   # MainMenu.tscn（入口）/ Main3D.tscn（游戏主场景）
│   ├── Characters/               # Player3D / NPC3D / CharacterModel / PlayerActionRig / InventoryData
│   ├── Combat/                   # Projectile3D（3D 弹射物）
│   ├── Terrain/                  # TerrainWorld / TerrainChunk / MapGrid / WorldProp / FishingVisual …
│   ├── Core/
│   │   ├── Autoload/             # 16 个全局单例（见下）
│   │   ├── Systems/              # TimeSystem / CombatSystem / SpawnSystem3D / DayNightLighting
│   │   ├── UI/                   # UITheme3D / 各面板 / CursorIcon / ItemIconView
│   │   ├── Data/  Skills/        # 先天数据、技能与天赋 origin 注册中心
│   ├── I18n/                     # 通用 UI / 系统文案（zh_CN.json / en_US.json）
│   ├── Mods/BaseMod.gd           # MOD 基类
│   └── _test_*.tscn / *.gd       # 无头回归测试场景
├── core/                         # 本体（namespace = core）：基础逻辑 + 最小启动内容
│   ├── core.json                 # data_categories 类型清单
│   ├── data/<category>/          # JSON 内容数据
│   └── assets/                   # 模型 / 贴图 / 音频等基础资源
├── mod/                          # MOD 扩展（每个子目录一个 MOD）
│   ├── ashsoil.zombie/           # 丧尸与枪械
│   ├── ashsoil.farming/          # 农作物、畜牧、钓鱼、烹饪
│   ├── ashsoil.farming.apocalypse/  # 末世农场（辐射作物 / 变异牲畜）
│   └── ashsoil.ability/          # 异能体系（元素 / 身体改造 / 核心）
├── doc/                          # 策划案与实现进度（功能实现的权威依据）
├── tools/blender/               # 无头模型生成与预览渲染管线
└── .gitignore
```

> `legacy-2d` 分支保留了 V4.0 之前的 2D 版本（像素资源与 2D 代码），3D 主线不再依赖它。

---

## 架构要点

### Autoload 单例（16 个）

`PathResolver`（资源路径解析）、`I18nManager`（多语言）、`EventBus`（事件总线）、`DataRegistry`（数据注册与覆盖链）、`ModAPI` / `ModManager`（MOD 加载）、`SaveSystem`（存档）、`SceneSwitcher`（场景切换）、`GameManager`（全局状态）、`DifficultyManager`（难度倍率）、`ProgressionManager`（进度曲线）、`AudioManager`（BGM/SFX/UI 三通道）、`FactionManager`（阵营关系）、`SkillOriginRegistry`（技能 origin 扩展）、`AccessibilityManager`（无障碍）、`ControlsManager`（按键重绑定）。

跨系统通信统一走 `EventBus.subscribe / emit / unsubscribe`，禁止直接跨场景 `get_node("/root/XXX")`；`TimeSystem`、`SpawnSystem3D` 等子系统作为 `Main3D` 子节点存在。

### 数据驱动

- 全部内容（物品、工具、配方、建筑、生物、植物、天气、难度、世界生成、握持与动作、外观等）以 **JSON** 描述，启动时由 `DataRegistry` 加载，**36 个数据类别**见 `core/core.json`。
- 全限定 ID：`<namespace>:<id>`（如 `core:tool.pickaxe.stone`、`ashsoil.zombie:item.bone`）。
- MOD 可注册同 ID 数据对本体覆盖，`override_chain` 声明覆盖字段白名单。

### MOD 结构

```
mod/<mod_id>/
├── manifest.json          # 元数据（id / name / version / dependencies / entry_point …）
├── data/<category>/         # 内容数据（每条目一个文件；MOD 配置覆盖可合并为 <category>.json）
├── scripts/               # 继承 BaseMod 的入口与系统脚本（可选）
├── assets/{models,textures,sounds}/
└── i18n/<lang>.json       # 该 MOD 的内容文案
```

资源路径一律通过 `PathResolver` 解析；单位与物品模型缺失时回退程序化 Stylized Realism 网格，UI 图标缺失时回退 `ItemIconView` 程序化绘制。

### 存档机制

- 世界态自动持久化到 `user://worlds/{world_id}/world_live.dat`（地形 / 时间 / 探索 / 实体），世界卡片预览图 `preview.png` 随存档刷新。
- 人物随身进度（背包 / 装备 / 天赋 / 生命 / 状态）写入 `user://saves/characters/{char_id}.json`，进入任何世界都从角色文件恢复（背包跟随人物）。
- 写入前保留 `.bak` 备份，读取失败自动回退。

### 模型与资源管线

`tools/blender/build_models.py` 在 Blender 无头模式下批量生成 GLB（平滑体块 + 程序化 albedo/normal 贴图内嵌 + 骨骼/枢轴动画），`tools/blender/render_preview.py` 渲染预览对比图：

```powershell
blender -b --factory-startup -P tools/blender/build_models.py -- --names all --batch-root <repo 路径>
```

---

## MOD 开发入门

1. 在 `mod/` 下新建 `<mod_id>/` 目录，编写 `manifest.json`（声明 `id`、`dependencies: ["core"]`、可选 `entry_point`）。
2. 在 `data/<category>/` 中放置 JSON 内容（类别见 `core/core.json`；字段可参考同类 `core/data` 数据）。
3. 需要逻辑时在 `scripts/` 中编写继承 `BaseMod` 的入口脚本，在 `enter()` 中注册数据、监听事件、预留系统扩展点。
4. 内容文案写入 `i18n/zh_CN.json` / `i18n/en_US.json`，键为 `content.<逻辑ID>.<字段>`（运行时自动加 `mod.<mod_id>.` 前缀）。
5. 启动游戏即可加载；MOD 开关、加载顺序与依赖校验由 `ModManager` 统一管理。

---

## 测试

工程内置 58 个无头回归测试场景（`src/_test_*.tscn`），覆盖存档、输入、战斗、UI、温度、钓鱼、种植、MOD 等系统：

```powershell
godot --headless --path src --import

Get-ChildItem src\_test_*.tscn -Name | ForEach-Object {
    $t = $_ -replace "\.tscn$", ""
    $out = & godot --headless --path src ("res://" + $t + ".tscn") --quit-after 12000 2>&1
    ($out | Select-String -Pattern "RESULT" | Select-Object -Last 1).Line.Trim()
}
```

主场景冒烟检查：

```powershell
godot --headless --path src res://Scenes/Main3D.tscn --quit-after 400
```

测试创建角色 / 世界前必须调用 `SaveSystem.use_test_storage(tag)`，避免污染真实存档。

---

## 文档

| 文档 | 内容 |
|------|------|
| [策划案.md](doc/策划案.md) | 功能实现的唯一权威文档（版本、系统、数值、UI 规范） |
| [策划案-内容体系.md](doc/策划案-内容体系.md) | 物品 / 战斗 / 技能 / 生存数值体系 |
| [策划案-丧尸来袭.md](doc/策划案-丧尸来袭.md) | 丧尸与枪械扩展 |
| [策划案-农场物语.md](doc/策划案-农场物语.md) | 农耕、畜牧、钓鱼、烹饪扩展 |
| [策划案-新人类.md](doc/策划案-新人类.md) / [策划案-饥荒.md](doc/策划案-饥荒.md) | 异能觉醒与后续玩法草案 |
| [技能创意.md](doc/技能创意.md) | 技能创意收集（originID 模板与效果） |
| [文案.md](doc/文案.md) | 游戏名称、术语与文案规范 |
| [实现进度.md](doc/实现进度.md) | 各章节完成度与变更记录 |
| [参考-*.md](doc/) | 参考作品拆解（泰拉瑞亚 / 我的世界 / 星界边境） |

---

## 仓库约定

- `master` 为当前 3D 主线；`legacy-2d` 保存旧 2D 版本。
- 提交前需完成：GDScript 语法检查、`--import` 刷新脚本类缓存、相关测试场景回归、更新 `doc/实现进度.md` 完成度与变更记录。
- AI 助手规则文件（`CLAUDE.md`）、编辑器缓存（`src/.godot/`）、Python 缓存与临时交接文档不入库，仅本地保留。

---

## 许可

本仓库暂未附带开源许可证文件，默认保留所有权利。如需引用或分发，请先联系作者。
