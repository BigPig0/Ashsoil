# -*- coding: utf-8 -*-
"""重画角色头部与五官（灰阶白模 + 调色板染色管线）。

生成：
  head_gen.png(5 样式×3 方向) + eyebrows/eyes/nose/mouth_gen.png(5 样式×2 方向)
  并重写 core/data/character_parts/*.json 的 region/width/height/offset。

设计约定（配合 part_tint.gdshader，全部灰阶，光源左上）：
  - front 头型左右对称；side 朝右（左向由引擎 scale.x=-1 镜像）
  - 侧面头骨后缘 -11 / 前缘 +5~+6，与发型 side(±11) 对齐；鼻 sprite 凸出至 +7
  - 五官纵向节奏（头顶 row0 → 下巴 row25）：
    眉 rows 9~10 / 眼 rows 12~14 / 鼻 rows 13~18 / 嘴 rows 19~20
    （由各部件 offset_y 显式控制，region=紧包围盒）
"""
import json
import os
from PIL import Image

ROOT = r'D:\Code\Ashsoil'
PART_DIR = os.path.join(ROOT, 'core', 'data', 'character_parts')
TEX_DIR = os.path.join(ROOT, 'core', 'assets', 'textures', 'character')

OUTLINE = 30
SHADOW_D = 130
SHADOW = 155
MID = 182
BASE = 200
LIGHT = 222
HILITE = 238

HEAD_STYLES = ['圆脸', '方脸', '尖脸', '椭圆脸', '瓜子脸']
HAIR_STYLES = ['短发', '长发', '马尾', '卷发', '平头']
BROW_STYLES = ['平眉', '柳眉', '粗眉', '剑眉', '挑眉']
EYE_STYLES = ['圆眼', '杏眼', '单眼皮', '双眼皮', '凤眼']
NOSE_STYLES = ['默认', '挺鼻', '圆鼻', '鹰钩鼻', '蒜头鼻']
MOUTH_STYLES = ['默认', '微笑', '抿嘴', '厚唇', '嘟嘴']


class Cell:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[None] * w for _ in range(h)]

    def put(self, x, y, v):
        if 0 <= x < self.w and 0 <= y < self.h and self.px[y][x] is None:
            self.px[y][x] = v

    def force(self, x, y, v):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = v

    def get(self, x, y):
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.px[y][x]
        return None

    def hline(self, y, x0, x1, v):
        for x in range(min(x0, x1), max(x0, x1) + 1):
            self.put(x, y, v)

    def rect(self, x0, y0, x1, y1, v):
        for y in range(y0, y1 + 1):
            self.hline(y, x0, x1, v)

    def disc(self, cx, cy, r, v):
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r, cx + r + 1):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    self.put(x, y, v)

    def outline_pass(self):
        edges = []
        for y in range(self.h):
            for x in range(self.w):
                if self.px[y][x] is None:
                    continue
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    if self.get(x + dx, y + dy) is None:
                        edges.append((x, y))
                        break
        for x, y in edges:
            self.force(x, y, OUTLINE)

    def to_image(self):
        img = Image.new('RGBA', (self.w, self.h), (0, 0, 0, 0))
        for y in range(self.h):
            for x in range(self.w):
                v = self.px[y][x]
                if v is not None:
                    img.putpixel((x, y), (v, v, v, 255))
        return img

    def bbox(self):
        xs, ys = [], []
        for y in range(self.h):
            for x in range(self.w):
                if self.px[y][x] is not None:
                    xs.append(x)
                    ys.append(y)
        if not xs:
            return None
        return (min(xs), min(ys), max(xs), max(ys))


# ============================================================
# 头型
# ============================================================
FRONT_HW = {
    '圆脸':   [4, 8, 10, 11, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 11, 11, 10, 9, 8, 7, 6, 4, 3, 2],
    '方脸':   [5, 9, 11, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 12, 11, 10, 9, 8, 7, 6, 5, 4],
    '尖脸':   [4, 8, 10, 11, 11, 11, 11, 11, 11, 11, 11, 10, 10, 9, 9, 8, 8, 7, 6, 5, 4, 3, 3, 2, 2, 1],
    '椭圆脸': [3, 7, 9, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 9, 9, 8, 8, 7, 6, 5, 4, 3, 2],
    '瓜子脸': [4, 8, 10, 11, 12, 12, 12, 12, 12, 11, 11, 10, 10, 9, 9, 8, 7, 6, 6, 5, 4, 4, 3, 3, 2, 1],
}

# side 设计坐标（脸朝 +x）：每行 (x_left, x_right)，-11~+7 与发型 side 对齐
SIDE_BASE = [
    (-5, 1), (-7, 3), (-9, 5), (-10, 6), (-11, 6), (-11, 6), (-11, 6), (-11, 5), (-11, 6), (-11, 6),
    (-11, 6), (-11, 6), (-11, 6), (-11, 6), (-11, 5), (-11, 5), (-11, 5), (-11, 5), (-11, 5), (-10, 4),
    (-10, 4), (-9, 4), (-9, 3), (-8, 2), (-8, 1), (-7, 0),
]
SIDE_OVERRIDES = {
    '圆脸':   {17: (-11, 6), 18: (-11, 6), 19: (-10, 5), 20: (-10, 4), 23: (-8, 3), 24: (-8, 2)},
    '方脸':   {16: (-11, 6), 17: (-11, 6), 18: (-11, 6), 19: (-10, 5), 20: (-10, 5), 23: (-8, 3), 24: (-8, 3), 25: (-7, 1)},
    '尖脸':   {14: (-11, 5), 15: (-11, 4), 16: (-11, 4), 17: (-11, 4), 18: (-11, 3), 19: (-10, 3), 20: (-10, 3), 24: (-8, 0)},
    '椭圆脸': None,
    '瓜子脸': {2: (-9, 6), 3: (-10, 6), 14: (-11, 5), 15: (-11, 4), 16: (-11, 4), 17: (-11, 4), 18: (-11, 3), 19: (-10, 3), 20: (-10, 2)},
}

CX = 13  # 28 宽画布对称中心


def build_head_front(style):
    c = Cell(28, 26)
    hw = FRONT_HW[style]
    for y, w in enumerate(hw):
        c.hline(y, CX - w + 1, CX + w, BASE)
    # 右缘阴影（光左上）
    for y, w in enumerate(hw):
        c.force(CX + w, y, SHADOW)
        c.force(CX + w - 1, y, SHADOW if y < 18 else SHADOW_D)
    # 颅顶受光
    c.disc(CX - 4, 4, 4, LIGHT)
    c.put(CX - 5, 3, HILITE)
    # 眉弓/眼窝结构由五官层自带，头骨仅保留大面明暗
    # 左颊受光
    for y in range(13, 17):
        c.force(CX - hw[y] + 2, y, LIGHT)
        c.force(CX - hw[y] + 3, y, LIGHT)
    # 鼻区结构
    for y in range(14, 19):
        c.hline(y, CX - 2, CX + 2, 194)
    c.force(CX - 2, 17, 176)
    c.force(CX + 2, 17, 176)
    # 下巴
    for y in range(22, 25):
        c.force(CX - hw[y] + 1, y, 208)
    c.force(CX, 25, 168)
    # 耳廓（两侧外凸 1px，row12~15）
    for y in range(12, 16):
        c.put(CX - hw[y] - 1, y, 150)
        c.put(CX + hw[y] + 1, y, 138)
    c.outline_pass()
    return c


def build_head_side(style):
    c = Cell(28, 26)
    ox = CX + 3  # 设计原点 0 → 画布 16（后缘 -11→5，前缘 +7→23）
    prof = dict(enumerate(SIDE_BASE))
    ov = SIDE_OVERRIDES.get(style)
    if ov:
        prof.update(ov)
    if style == '椭圆脸':
        prof = {k: (v[0] + 1, v[1]) for k, v in prof.items()}
    for y in range(26):
        xl, xr = prof[y]
        c.hline(y, ox + xl, ox + xr, MID)
        c.force(ox + xr, y, SHADOW if y >= 20 else LIGHT)   # 脸前缘受光
        c.force(ox + xl, y, SHADOW)                          # 颅后阴影
        if y <= 2:
            c.force(ox + xr - 1, y, HILITE)                  # 颅顶高光
        if y >= 23:
            c.force(ox + xl + 1, y, SHADOW_D)                # 颌底深影
    # 眉凹（row7 前缘）
    c.force(ox + prof[7][1], 7, 150)
    c.force(ox + prof[7][1], 8, 174)
    # 颧骨受光
    for y in range(12, 16):
        c.force(ox + 2, y, 214)
        c.force(ox + 3, y, 208)
    # 耳廓（设计 x -6..-3，row10~15）
    for y in range(10, 16):
        for x in range(-6, -2):
            c.put(ox + x, y, 118 if y in (10, 15) else 148)
    c.force(ox - 4, 12, 92)
    c.force(ox - 4, 13, 92)
    # 下巴受光
    c.force(ox + prof[18][1], 18, 218)
    c.outline_pass()
    return c


def build_head_back(style):
    c = Cell(28, 26)
    fw = FRONT_HW[style]
    full = fw[13]
    hw = list(fw[:14]) + [max(full - 1 - i // 2, 3) for i in range(12)]
    for y, w in enumerate(hw):
        c.hline(y, CX - w + 1, CX + w, BASE)
    for y, w in enumerate(hw):
        c.force(CX + w, y, SHADOW)
        c.force(CX + w - 1, y, 176)
        c.force(CX - w + 1, y, LIGHT if y < 20 else SHADOW)
    c.disc(CX - 3, 4, 4, LIGHT)
    c.disc(CX - 4, 3, 2, HILITE)
    for y in range(13, 17):     # 枕部微亮
        c.hline(y, CX - 4, CX + 4, 206)
    for y in range(21, 26):     # 后颈发际阴影
        c.hline(y, CX - hw[y] + 2, CX + hw[y] - 2, 158)
    for y in range(11, 16):     # 耳廓背面
        c.put(CX - hw[y] - 1, y, 150)
        c.put(CX + hw[y] + 1, y, 140)
    c.outline_pass()
    return c


# ============================================================
# 五官（灰阶；offset_y 显式控制纵向落位）
# ============================================================
def brow_front(idx):
    """16x2（off_y=-14 → 头 rows9~10），两道眉随眼位 x2..6 / x9..13，骨位 ±3.5。
    每道眉独立：鼻侧内端（靠中线）、颞侧外端（靠耳）。"""
    c = Cell(16, 2)
    for base in (2, 9):
        if idx == 0:      # 平眉：1px 横杠
            c.hline(1, base, base + 4, 45)
        elif idx == 1:    # 柳眉：内粗外尖
            c.hline(1, base, base + 3, 45)
            c.put(base + 4, 1, 70)
        elif idx == 2:    # 粗眉：2px 厚
            c.rect(base, 0, base + 4, 1, 40)
        elif idx == 3:    # 剑眉：外端（颞侧）上挑
            c.put(base, 0, 45)
            c.hline(1, base + 1, base + 3, 45)
            c.put(base + 4, 1, 60)
        else:             # 挑眉：中段拱起
            c.hline(1, base, base + 4, 45)
            c.put(base + 1, 0, 45)
            c.put(base + 2, 0, 45)
    return c


def brow_side(idx):
    """8x2，画 x5..7（骨坐标 +1..+3，落在侧脸前缘）。"""
    c = Cell(8, 2)
    c.hline(1, 5, 7, 45)
    if idx in (1, 3):
        c.put(7, 0, 45)
    if idx == 2:
        c.force(5, 0, 40)
    return c


def _eye_front(c, cx, idx, mirror):
    """单眼（中线 row1，眼位 ±3.5）。mirror=True 为右眼（凤眼外高）。"""
    s = 1 if mirror else -1   # 外侧方向
    if idx == 0:          # 圆眼：饱满 3 行
        c.hline(1, cx - 2, cx + 2, 255)
        c.force(cx - s, 1, 120)
        c.force(cx, 1, 25)
        c.force(cx + s, 1, 120)
        c.hline(0, cx - 1, cx + 1, 255)
        c.put(cx - 1, 2, 255)
        c.put(cx + 1, 2, 255)
    elif idx == 1:        # 杏眼：中行 5px + 上尖
        c.hline(1, cx - 2, cx + 2, 255)
        c.force(cx, 1, 25)
        c.force(cx - s, 1, 120)
        c.put(cx + s, 0, 255)
        c.put(cx, 0, 255)
    elif idx == 2:        # 单眼皮：暗线压睫
        c.hline(0, cx - 2, cx + 2, 185)
        c.hline(1, cx - 2, cx + 2, 255)
        c.force(cx, 1, 25)
    elif idx == 3:        # 双眼皮：褶线 + 眼
        c.hline(0, cx - 1, cx + 1, 168)
        c.hline(1, cx - 2, cx + 2, 255)
        c.force(cx, 1, 25)
        c.put(cx - s, 2, 255)
    else:                 # 凤眼：外端上挑
        c.force(cx + s * 2, 0, 255)
        c.hline(1, cx - 2, cx + 2, 255)
        c.force(cx, 1, 25)
        c.force(cx - s, 1, 120)
        c.force(cx - s * 2, 2, 255)


def eye_front(idx):
    c = Cell(16, 3)
    _eye_front(c, 4, idx, False)
    _eye_front(c, 11, idx, True)
    return c


def eye_side(idx):
    """8x3，画 x4..7（骨坐标 0..+3，贴侧脸前缘）。"""
    c = Cell(8, 3)
    up = -1 if idx == 4 else 0
    c.force(4, 1, 255)      # 眼尾
    c.force(5, 0 + up, 255)  # 上睑/上挑
    c.force(5, 1, 120)      # 虹膜
    c.force(6, 1, 25)       # 瞳孔
    c.force(7, 1, 255)      # 眼前缘
    c.force(6, 2, 200)      # 下睑
    if idx == 3:
        c.hline(0, 5, 7, 168)
    return c


def nose_front(idx):
    """10x6：梁 rows0~1，头 rows3~4，鼻翼阴影 row5。"""
    c = Cell(10, 6)
    cx = 4
    c.force(cx, 0, 176)
    c.force(cx, 1, 176)
    c.force(cx + 1, 1, 196)
    if idx == 0:          # 默认
        c.hline(3, cx - 1, cx + 2, 196)
        c.force(cx - 2, 4, 150)
        c.force(cx - 1, 4, 188)
        c.force(cx, 4, 188)
        c.force(cx + 1, 4, 176)
        c.force(cx + 2, 4, 150)
    elif idx == 1:        # 挺鼻：梁更长
        c.force(cx, 2, 182)
        c.hline(3, cx - 1, cx + 2, 196)
        c.force(cx - 1, 4, 188)
        c.force(cx, 4, 196)
        c.force(cx + 1, 4, 182)
        c.force(cx - 2, 4, 150)
        c.force(cx + 2, 4, 150)
    elif idx == 2:        # 圆鼻
        c.disc(cx, 4, 1, 192)
        c.force(cx - 2, 4, 150)
        c.force(cx + 2, 4, 150)
        c.force(cx, 5, 150)
    elif idx == 3:        # 鹰钩鼻：梁+下勾
        c.force(cx + 1, 2, 200)
        c.force(cx + 2, 3, 200)
        c.force(cx + 2, 4, 176)
        c.force(cx + 1, 4, 182)
        c.force(cx, 5, 150)
    else:                 # 蒜头鼻
        c.hline(3, cx - 2, cx + 3, 190)
        c.hline(4, cx - 2, cx + 3, 182)
        c.force(cx - 3, 4, 150)
        c.force(cx - 1, 5, 150)
        c.force(cx + 2, 5, 150)
    return c


def nose_side(idx):
    """16x6：画 x12..15（骨坐标 +4..+7，凸出侧脸前缘 +5）。"""
    c = Cell(16, 6)
    bx = 13
    c.force(bx, 0, 176)
    c.force(bx, 1, 182)
    c.force(bx + 1, 2, 198)
    c.force(bx + 1, 3, 204)
    if idx == 3:          # 鹰钩：下勾
        c.force(bx + 2, 3, 200)
        c.force(bx + 2, 4, 176)
        c.force(bx + 1, 4, 170)
        c.force(bx + 1, 5, 150)
    else:
        c.force(bx + 1, 4, 190)
        c.force(bx, 4, 160)
        c.force(bx + 1, 5, 150)
    if idx == 4:          # 蒜头：加宽
        c.force(bx + 2, 4, 182)
        c.force(bx + 2, 5, 150)
    if idx == 1:          # 挺鼻：梁起点更高
        c.force(bx, 0, 170)
    return c


def mouth_front(idx):
    """10x2：唇 rows0~1。"""
    c = Cell(10, 2)
    if idx == 0:
        c.hline(1, 2, 7, 90)
    elif idx == 1:
        c.hline(1, 2, 7, 90)
        c.put(2, 0, 90)
        c.put(7, 0, 90)
    elif idx == 2:
        c.hline(1, 1, 8, 80)
    elif idx == 3:
        c.hline(0, 2, 7, 70)
        c.hline(1, 2, 7, 120)
    else:
        c.hline(1, 3, 6, 90)
        c.put(3, 0, 110)
        c.put(6, 0, 110)
    return c


def mouth_side(idx):
    """8x2：画 x6..7（骨坐标 +2..+3）。"""
    c = Cell(8, 2)
    c.force(6, 1, 90)
    c.force(7, 1, 90)
    if idx == 3:
        c.force(6, 0, 70)
        c.force(7, 0, 110)
    if idx == 1:
        c.force(7, 0, 90)
    return c


# ============================================================
# 发型（灰阶；front/side 重建，back 重绘——原彩色色块盖脸/内容错误）
# 约定：发帘底缘不低于眉线（头 rows9~10），刘海不遮眼（rows11~13）
# ============================================================
HAIR_BASE = 150
HAIR_LIGHT = 188
HAIR_DARK = 104
HAIR_OUTLINE = 58


def _hair_outline(c):
    edges = []
    for y in range(c.h):
        for x in range(c.w):
            if c.px[y][x] is None:
                continue
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                if c.get(x + dx, y + dy) is None:
                    edges.append((x, y))
                    break
    for x, y in edges:
        c.force(x, y, HAIR_OUTLINE)


def _strands(c, cols, y0, y1):
    for x in cols:
        for y in range(y0, y1 + 1):
            if c.px[y][x] is not None and (y // 3) % 2 == 0:
                c.force(x, y, HAIR_DARK)


def hair_front(idx):
    """28x28，槽中心=骨 0；发帘止于眉上，侧发可垂颊侧。"""
    c = Cell(28, 28)
    if idx == 0:      # 短发：圆顶+两侧垂颊（鲍伯）
        for r, (a, b) in {0: (9, 18), 1: (6, 21), 2: (4, 23)}.items():
            c.hline(r, a, b, HAIR_BASE)
        for r in range(3, 13):
            c.hline(r, 3, 24, HAIR_BASE)
        for r in range(13, 20):     # 两侧幕帘（收窄，露颊）
            c.hline(r, 3, 6, HAIR_BASE)
            c.hline(r, 21, 24, HAIR_BASE)
        c.hline(20, 4, 5, HAIR_BASE)
        c.hline(20, 22, 23, HAIR_BASE)
        c.force(13, 0, HAIR_DARK)   # 中缝
        _strands(c, (5, 13, 22), 2, 19)
        c.hline(12, 8, 19, HAIR_DARK)   # 发帘底缘内衬
    elif idx == 1:    # 长发：同顶+长幕帘到底
        for r, (a, b) in {0: (9, 18), 1: (6, 21), 2: (4, 23)}.items():
            c.hline(r, a, b, HAIR_BASE)
        for r in range(3, 13):
            c.hline(r, 3, 24, HAIR_BASE)
        for r in range(13, 28):     # 长幕帘垂至发尾
            c.hline(r, 3, 7, HAIR_BASE)
            c.hline(r, 20, 24, HAIR_BASE)
        _strands(c, (5, 22), 14, 26)
        c.hline(27, 4, 7, HAIR_DARK)
        c.hline(27, 20, 23, HAIR_DARK)
        c.hline(12, 8, 19, HAIR_DARK)
    elif idx == 2:    # 马尾：贴头露额，光洁后梳
        for r, (a, b) in {1: (9, 18), 2: (6, 21), 3: (4, 23)}.items():
            c.hline(r, a, b, HAIR_BASE)
        for r in range(4, 13):      # 发际线弧（中低侧高→露额）
            a, b = (2, 25) if r < 10 else (3, 24)
            c.hline(r, a, b, HAIR_BASE)
        c.hline(11, 6, 21, HAIR_DARK)   # 发际内衬
        c.hline(12, 9, 18, HAIR_DARK)
        _strands(c, (7, 20), 3, 10)
        c.hline(2, 10, 17, HAIR_LIGHT)  # 顶部的光泽
    else:             # 卷发(idx==3) / 平头(idx==4)
        if idx == 3:
            blobs = [(13, 3, 4), (6, 5, 4), (20, 5, 4), (3, 9, 4), (24, 9, 4),
                     (13, 8, 5), (5, 13, 4), (22, 13, 4), (13, 13, 4),
                     (4, 17, 3), (23, 17, 3), (8, 17, 3), (18, 17, 3)]
            for cx, cy, r in blobs:
                c.disc(cx, cy, r, HAIR_BASE)
            for cx, cy, r in [(9, 6, 2), (17, 5, 2), (5, 10, 2), (21, 10, 2), (13, 11, 2)]:
                c.disc(cx, cy, r, HAIR_DARK)
        else:
            for r, (a, b) in {3: (8, 19), 4: (5, 22)}.items():
                c.hline(r, a, b, HAIR_BASE)
            for r in range(5, 12):
                c.hline(r, 3, 24, 142)
            c.hline(12, 5, 22, HAIR_DARK)   # 发际线
            _strands(c, (9, 17), 5, 11, )
    _hair_outline(c)
    return c


def hair_side(idx):
    """28x28，设计原点 x16（与侧头同）。前缘发际止于骨 +4 附近，露出脸。"""
    c = Cell(28, 28)
    if idx == 0:      # 短发
        c.hline(1, 8, 20, HAIR_BASE)
        c.hline(2, 5, 23, HAIR_BASE)
        for r in range(3, 14):
            c.hline(r, 4, 24, HAIR_BASE)
        for r in range(14, 21):     # 后段幕帘（骨 -12..-4）
            c.hline(r, 4, 12, HAIR_BASE)
        c.hline(21, 5, 11, HAIR_BASE)
        c.hline(22, 6, 10, HAIR_BASE)
        c.rect(19, 14, 20, 19, HAIR_BASE)   # 鬓角（骨 +3..+4）
        c.force(19, 13, HAIR_DARK)
        _strands(c, (7, 12, 17), 3, 20)
        c.hline(13, 14, 24, HAIR_DARK)      # 前段发帘内衬
    elif idx == 1:    # 长发：后侧长发幕帘垂到底
        c.hline(1, 8, 20, HAIR_BASE)
        c.hline(2, 5, 23, HAIR_BASE)
        for r in range(3, 14):
            c.hline(r, 4, 24, HAIR_BASE)
        for r in range(14, 28):
            c.hline(r, 4, 15, HAIR_BASE)
        c.rect(19, 14, 20, 19, HAIR_BASE)
        _strands(c, (6, 10, 14), 14, 27)
        c.hline(27, 5, 14, HAIR_DARK)
        c.hline(13, 14, 24, HAIR_DARK)
    elif idx == 2:    # 马尾：光洁贴头+脑后束发凸起
        c.hline(1, 8, 20, HAIR_BASE)
        c.hline(2, 5, 23, HAIR_BASE)
        for r in range(3, 12):
            c.hline(r, 4, 24, HAIR_BASE)
        c.hline(12, 5, 22, HAIR_DARK)       # 发际内衬
        c.disc(7, 14, 3, HAIR_BASE)         # 脑后束发点
        c.hline(11, 5, 16, HAIR_BASE)
        c.force(4, 8, HAIR_LIGHT)
        c.force(5, 6, HAIR_LIGHT)
    else:             # 卷发 / 平头
        if idx == 3:
            blobs = [(10, 3, 4), (17, 4, 4), (22, 7, 3), (6, 6, 4), (4, 11, 3),
                     (10, 9, 4), (16, 10, 3), (6, 14, 3), (11, 15, 3)]
            for cx, cy, r in blobs:
                c.disc(cx, cy, r, HAIR_BASE)
            for cx, cy, r in [(13, 6, 2), (8, 9, 2), (18, 8, 2)]:
                c.disc(cx, cy, r, HAIR_DARK)
        else:
            c.hline(3, 8, 20, HAIR_BASE)
            c.hline(4, 5, 23, HAIR_BASE)
            for r in range(5, 12):
                c.hline(r, 4, 24, 142)
            c.hline(12, 6, 23, HAIR_DARK)
    _hair_outline(c)
    return c


def hair_back(idx):
    """28x28，槽中心=骨 0。发型背面（旧图为肤色后脑勺，内容错误）。"""
    c = Cell(28, 28)
    if idx == 0:      # 短发：圆顶鲍伯
        prof = {1: (9, 18), 2: (6, 21), 3: (4, 23)}
        for r in range(4, 24):
            prof[r] = (3, 24)
        prof.update({24: (4, 23), 25: (5, 22), 26: (6, 21)})
        for r, (a, b) in prof.items():
            c.hline(r, a, b, HAIR_BASE)
            c.force(a, r, HAIR_LIGHT)
            c.force(b, r, HAIR_DARK)
        _strands(c, (8, 13, 19), 4, 23)
        c.hline(24, 6, 21, HAIR_DARK)
    elif idx == 1:    # 长发：垂帘到底
        prof = {1: (9, 18), 2: (6, 21), 3: (4, 23)}
        for r in range(4, 27):
            prof[r] = (3, 24)
        prof[27] = (4, 23)
        for r, (a, b) in prof.items():
            c.hline(r, a, b, HAIR_BASE)
            c.force(a, r, HAIR_LIGHT)
            c.force(b, r, HAIR_DARK)
        _strands(c, (6, 13, 21), 4, 26)
        c.force(13, 2, HAIR_DARK)
        c.force(13, 3, HAIR_DARK)
        c.hline(27, 4, 23, HAIR_DARK)
    elif idx == 2:    # 马尾：贴头+中垂马尾
        for r, (a, b) in {1: (9, 18), 2: (6, 21), 3: (4, 23)}.items():
            c.hline(r, a, b, HAIR_BASE)
        for r in range(4, 14):
            c.hline(r, 3, 24, HAIR_BASE)
            c.force(3, r, HAIR_LIGHT)
            c.force(24, r, HAIR_DARK)
        _strands(c, (8, 19), 4, 12)
        c.hline(14, 10, 17, HAIR_DARK)      # 束带
        for r in range(15, 27):             # 马尾
            c.hline(r, 10, 17, HAIR_BASE)
            c.force(10, r, HAIR_DARK)
            c.force(17, r, HAIR_DARK)
            c.force(13, r, HAIR_LIGHT if r % 3 else HAIR_DARK)
        c.hline(27, 11, 16, HAIR_DARK)
    elif idx == 3:    # 卷发：云团
        blobs = [(13, 5, 5), (6, 8, 5), (20, 8, 5), (3, 13, 4), (23, 13, 4),
                 (6, 17, 5), (13, 14, 6), (20, 17, 5), (9, 22, 5), (17, 22, 5),
                 (13, 25, 4), (4, 23, 3), (22, 23, 3)]
        for cx, cy, r in blobs:
            c.disc(cx, cy, r, HAIR_BASE)
        for cx, cy, r in [(8, 6, 2), (16, 9, 2), (11, 18, 2), (19, 20, 2), (6, 13, 2), (21, 12, 2)]:
            c.disc(cx, cy, r, HAIR_DARK)
    else:             # 平头：薄帽
        prof = {4: (9, 18), 5: (6, 21)}
        for r in range(6, 14):
            prof[r] = (4, 23)
        prof[14] = (5, 22)
        for r, (a, b) in prof.items():
            c.hline(r, a, b, 142)
            c.force(a, r, 162)
            c.force(b, r, 120)
        c.hline(14, 6, 21, HAIR_DARK)
    _hair_outline(c)
    return c



# ============================================================
# 打包 + JSON
# ============================================================
MOUNT_META = {
    'head': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'head',
             'tint': {'mode': 'appearance', 'key': 'skin_color'}},
    'hair': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'hairstyle',
             'tint': {'mode': 'appearance', 'key': 'hair_color'}, 'hidden_by_equip': 'head'},
    'eyebrows': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'eyebrows',
                 'tint': {'mode': 'fixed', 'color': [0.2, 0.15, 0.1]}, 'hide_on_back': True},
    'eyes': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'eyes',
             'tint': {'mode': 'appearance', 'key': 'eye_color'}, 'hide_on_back': True},
    'nose': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'nose',
             'tint': {'mode': 'skin_darkened', 'amount': 0.1}, 'hide_on_back': True},
    'mouth': {'mount_bone': 'head', 'anchor': 'bottom', 'appearance_key': 'mouth',
              'tint': {'mode': 'fixed', 'color': [0.5, 0.2, 0.2]}, 'hide_on_back': True},
}


def pack(atlas_id, cols, styles, build_fn, off_y, origin_x=None, meta=None):
    """cols: [(orient, slot_w, slot_h)]；off_y: {orient: int} 纵向落位（骨坐标，负向上）。
    origin_x: {orient: float} 设计原点在槽内的画布 x（默认槽位中心）。
    off_x = bbox中心 - 设计原点（引擎把 bbox 中心放在骨坐标 off_x 处）。"""
    slot_x, x = [], 0
    for _, sw, sh in cols:
        slot_x.append(x)
        x += sw + 1
    W = x - 1
    H = len(styles) * (max(sh for _, _, sh in cols) + 1) - 1
    img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    styles_json = []
    for si, sname in enumerate(styles):
        row_y = si * (H // len(styles) + 1)
        orients_json = {}
        for (orient, sw, sh), sx in zip(cols, slot_x):
            cell = build_fn(si, orient)
            b = cell.bbox()
            assert b is not None, '%s %s %s 空白' % (atlas_id, sname, orient)
            x0, y0, x1, y1 = b
            tw, th = x1 - x0 + 1, y1 - y0 + 1
            img.paste(cell.to_image().crop((x0, y0, x1 + 1, y1 + 1)), (sx + x0, row_y + y0))
            org = (sw / 2.0) if origin_x is None else origin_x.get(orient, sw / 2.0)
            off_x = int(round((x0 + tw / 2.0) - org))   # bbox 中心相对槽内设计原点
            if isinstance(off_y, str) and off_y == 'anchor_top':
                # 贴顶锚定：美术画在哪，就落在哪（顶部对齐 cell 顶）
                oy = (y0 + th) - sh
            elif isinstance(off_y, dict):
                oy = off_y.get(orient, 0)
            else:
                oy = off_y
            orients_json[orient] = {
                'region': [sx + x0, row_y + y0, tw, th],
                'offset': [off_x, oy],
                'width': tw, 'height': th,
            }
        styles_json.append({'name': sname, 'orientations': orients_json})
    out_png = os.path.join(TEX_DIR, atlas_id + '_gen.png')
    img.save(out_png)
    cfg = {
        'id': atlas_id,
        'atlas_path': 'assets/textures/character/%s_gen.png' % atlas_id,
        'cell_size': [cols[0][1], cols[0][2]],
        'orientations': [o for o, _, _ in cols],
        'styles': styles_json,
    }
    if meta:
        cfg.update(meta)
    with open(os.path.join(PART_DIR, atlas_id + '.json'), 'w', encoding='utf-8') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    print('built %-12s %s' % (out_png, str(img.size)))
    return img


def main():
    imgs = {}
    # 侧头设计原点=画布 x16（build_head_side 的 ox）；正/背面画布中心 13.5
    imgs['head'] = pack('head', [('front', 28, 26), ('side', 28, 26), ('back', 28, 26)], HEAD_STYLES,
                        lambda i, o: build_head_front(HEAD_STYLES[i]) if o == 'front'
                        else (build_head_side(HEAD_STYLES[i]) if o == 'side'
                              else build_head_back(HEAD_STYLES[i])), 0, meta=MOUNT_META['head'],
                        origin_x={'front': 13.5, 'side': 16.0, 'back': 13.5})
    imgs['eyebrows'] = pack('eyebrows', [('front', 16, 2), ('side', 8, 2)], BROW_STYLES,
                            lambda i, o: brow_front(i) if o == 'front' else brow_side(i),
                            {'front': -14, 'side': -14}, meta=MOUNT_META['eyebrows'])
    imgs['eyes'] = pack('eyes', [('front', 16, 3), ('side', 8, 3)], EYE_STYLES,
                        lambda i, o: eye_front(i) if o == 'front' else eye_side(i),
                        {'front': -11, 'side': -11}, meta=MOUNT_META['eyes'])
    imgs['nose'] = pack('nose', [('front', 10, 6), ('side', 16, 6)], NOSE_STYLES,
                        lambda i, o: nose_front(i) if o == 'front' else nose_side(i),
                        {'front': -6, 'side': -6}, meta=MOUNT_META['nose'])
    imgs['mouth'] = pack('mouth', [('front', 10, 2), ('side', 8, 2)], MOUTH_STYLES,
                         lambda i, o: mouth_front(i) if o == 'front' else mouth_side(i),
                         {'front': -4, 'side': -4}, meta=MOUNT_META['mouth'])
    # 发型：贴顶锚定（anchor_top），side 与侧头同原点 x16
    imgs['hair'] = pack('hair', [('front', 28, 28), ('side', 28, 28), ('back', 28, 28)], HAIR_STYLES,
                        lambda i, o: hair_front(i) if o == 'front'
                        else (hair_side(i) if o == 'side' else hair_back(i)),
                        'anchor_top', origin_x={'front': 14.0, 'side': 16.0, 'back': 14.0}, meta=MOUNT_META['hair'])

    # ---- 拼装预览：每行 = 头型 i + 发型 i，模拟游戏内叠加 ----
    cfgs = {nm: json.load(open(os.path.join(PART_DIR, nm + '.json'), encoding='utf-8'))
            for nm in ['head', 'hair', 'eyebrows', 'eyes', 'nose', 'mouth']}

    def spr(cfg, img, si, orient):
        st = cfg['styles'][si]
        e = st['orientations'].get(orient) or st['orientations'].get('front')
        x, y, w, h = e['region']
        return img.crop((x, y, x + w, y + h)), e['offset']

    def compose(si, orient, with_hair):
        comp = Image.new('RGBA', (44, 40), (0, 0, 0, 0))
        ox, oy = 22, 38
        order = ['head', 'hair', 'eyebrows', 'eyes', 'nose', 'mouth'] if with_hair \
            else ['head', 'eyebrows', 'eyes', 'nose', 'mouth']
        for nm in order:
            if orient == 'back' and nm in ('eyebrows', 'eyes', 'nose', 'mouth'):
                continue
            s, off = spr(cfgs[nm], imgs[nm], si, orient)
            comp.alpha_composite(s, (int(ox + off[0] - s.width / 2.0), int(oy + off[1] - s.height)))
        return comp

    sc = 6
    cw, ch = 44 * sc, 40 * sc
    for with_hair, fname in ((False, '_head_preview.png'), (True, '_face_preview.png')):
        prev = Image.new('RGBA', (cw * 3, ch * 5), (44, 44, 54, 255))
        for si in range(5):
            for oi, orient in enumerate(['front', 'side', 'back']):
                cell = compose(si, orient, with_hair)
                prev.alpha_composite(cell.resize((cw, ch), Image.NEAREST), (oi * cw, si * ch))
        out = os.path.join(ROOT, 'tools', fname)
        prev.save(out)
        print('preview ->', out)


if __name__ == '__main__':
    main()
