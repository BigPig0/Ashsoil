# -*- coding: utf-8 -*-
"""生成四肢段图集（limbs_gen.png + limbs.json）并重建灰阶单鞋（shoes_gen.png + shoes.json）。

四肢段（灰阶，配合 part_tint.gdshader 染色）：
  upper_arm（袖，tint=upper_color/装备色）/ forearm+hand（肤）/
  thigh+shin（裤腿，tint=lower_color/装备色）/ foot（肤，被鞋覆盖）
  全部沿骨骼 +x 延伸、近端粗远端细、上缘受光；挂骨骼后随走/挥动画摆动。

鞋子（灰阶单只，5 样式 × 3 方向）：
  改为挂 foot_L/foot_R 骨（修复旧版挂 spine 顶部导致鞋悬在臀部的 bug），
  anchor=top（踝关节在鞋帮顶部中心），靴子类 offset[1] 负值让鞋筒高出踝骨。
"""
import json
import os
from PIL import Image

ROOT = r'D:\Code\Ashsoil'
PART_DIR = os.path.join(ROOT, 'core', 'data', 'character_parts')
TEX_DIR = os.path.join(ROOT, 'core', 'assets', 'textures', 'character')

OUTLINE = 30
LIGHT = 226
BASE = 196
MID = 172
DARK = 128

SHOE_STYLES = ['运动鞋', '靴子', '皮鞋', '布鞋', '拖鞋']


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

    def disc(self, cx, cy, r, v):
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r, cx + r + 1):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    self.put(x, y, v)

    def vline(self, x, y0, y1, v):
        for y in range(min(y0, y1), max(y0, y1) + 1):
            self.force(x, y, v)

    def rect(self, x0, y0, x1, y1, v):
        for y in range(y0, y1 + 1):
            self.hline(y, x0, x1, v)

    def outline(self):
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

    def to_img(self):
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
        return (min(xs), min(ys), max(xs), max(ys)) if xs else None


def taper_cell(length, w_near, w_far, cy, base=BASE):
    """沿 +x 的锥形肢体段：近端 w_near → 远端 w_far，上缘受光下缘阴影。"""
    c = Cell(length + 2, max(w_near, w_far) + 4)
    for x in range(0, length + 1):
        t = x / float(length)
        hw = (w_near + (w_far - w_near) * t) / 2.0
        top = int(round(cy - hw))
        bot = int(round(cy + hw))
        c.hline(top, x, x, LIGHT if top < cy else base)
        for y in range(top + 1, bot):
            c.put(x, y, base)
        c.hline(bot, x, x, DARK)
    c.outline()
    return c


def build_limbs():
    segs = {
        'upper_arm': taper_cell(17, 7, 5, 4),          # 袖（tint=upper_color）
        'forearm': taper_cell(17, 6, 4, 4),            # 前臂（肤）
        'hand': None,                                  # 下面单独画
        'thigh': taper_cell(19, 10, 7, 5),             # 裤腿（tint=lower_color）
        'shin': taper_cell(19, 8, 5, 4),               # 小腿（裤腿）
        'foot': None,
    }
    hand = Cell(7, 7)
    hand.disc(3, 3, 3, BASE)
    hand.force(2, 1, LIGHT)
    hand.force(3, 5, DARK)
    hand.outline()
    segs['hand'] = hand

    foot = Cell(13, 8)   # 踝在左缘中部，脚尖朝 +x 微下垂
    foot.disc(4, 3, 3, BASE)
    foot.disc(9, 4, 3, BASE)
    foot.hline(6, 4, 11, DARK)
    foot.force(3, 1, LIGHT)
    foot.outline()
    segs['foot'] = foot

    # 打包：横排 + 1px 间隔
    names = list(segs.keys())
    xs, x = {}, 0
    for n in names:
        xs[n] = x
        x += segs[n].w + 1
    W, H = x - 1, max(segs[n].h for n in names)
    img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    seg_json = {}
    for n in names:
        c = segs[n]
        b = c.bbox()
        x0, y0, x1, y1 = b
        tw, th = x1 - x0 + 1, y1 - y0 + 1
        img.paste(c.to_img().crop((x0, y0, x1 + 1, y1 + 1)), (xs[n] + x0, y0))
        seg_json[n] = {
            'region': [xs[n] + x0, y0, tw, th],
            'width': tw, 'height': th,
            'tint': 'upper_color' if n == 'upper_arm' else ('lower_color' if n in ('thigh', 'shin') else 'skin_color'),
        }
    img.save(os.path.join(TEX_DIR, 'limbs_gen.png'))
    cfg = {'id': 'limbs', 'atlas_path': 'assets/textures/character/limbs_gen.png',
           'cell_size': [20, 11], 'segments': seg_json}
    with open(os.path.join(PART_DIR, 'limbs.json'), 'w', encoding='utf-8') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    print('built limbs_gen.png', img.size)


# ============================================================
# 鞋（灰阶单只；anchor=top：踝关节=鞋帮顶部中心）
# ============================================================
def shoe_front(idx):
    """14x10：正视双足重叠前的单只投影，左右对称。"""
    c = Cell(14, 10)
    if idx == 0:      # 运动鞋：圆头厚底
        c.disc(7, 6, 4, BASE)
        c.hline(3, 4, 9, BASE)
        c.hline(9, 3, 10, DARK)
        c.hline(3, 3, 10, LIGHT)
    elif idx == 1:    # 靴子：高筒（offset[1]=-4 上提）
        c.rect(4, 0, 9, 9, BASE)
        c.hline(0, 4, 9, LIGHT)
        c.force(4, 1, LIGHT)
        c.hline(9, 3, 10, DARK)
        c.vline(3, 0, 9, DARK)
        c.vline(10, 0, 9, DARK)
    elif idx == 2:    # 皮鞋：窄长尖头
        c.rect(4, 4, 9, 8, BASE)
        c.force(3, 5, BASE)
        c.force(10, 5, DARK)
        c.hline(4, 4, 9, LIGHT)
        c.hline(8, 3, 10, DARK)
    elif idx == 3:    # 布鞋：平底薄
        c.rect(3, 6, 10, 8, BASE)
        c.hline(6, 3, 10, LIGHT)
        c.hline(8, 3, 10, DARK)
    else:             # 拖鞋：鞋底+一带
        c.rect(3, 7, 10, 9, MID)
        c.hline(7, 3, 10, LIGHT)
        c.hline(9, 3, 10, DARK)
        c.hline(4, 5, 8, BASE)   # 鞋袢
    return c


def shoe_side(idx):
    """16x10：踝=顶部中心(8,0)，脚尖朝 +x。"""
    c = Cell(16, 10)
    if idx == 0:      # 运动鞋
        c.hline(0, 6, 10, BASE)             # 鞋帮
        for r in range(1, 5):
            c.hline(r, 5, 11, BASE)
        c.hline(5, 2, 14, BASE)             # 脚身
        c.hline(6, 1, 14, BASE)
        c.hline(7, 1, 15, DARK)             # 鞋底
        c.hline(8, 2, 14, DARK)
        c.force(5, 1, LIGHT)
        c.hline(5, 2, 12, LIGHT)
        c.force(9, 2, DARK)
    elif idx == 1:    # 靴子：高筒（offset[1]=-5）
        c.rect(5, 0, 11, 9, BASE)
        c.hline(0, 5, 11, LIGHT)
        c.force(5, 1, LIGHT)
        c.hline(5, 1, 15, BASE)             # 脚身前伸
        c.hline(6, 0, 15, BASE)
        c.hline(7, 0, 15, DARK)
        c.hline(8, 1, 14, DARK)
        c.force(13, 5, LIGHT)
    elif idx == 2:    # 皮鞋：低帮尖头
        c.hline(0, 6, 9, BASE)
        for r in range(1, 4):
            c.hline(r, 5, 10, BASE)
        c.hline(4, 3, 15, BASE)
        c.force(2, 5, BASE)
        c.force(15, 5, DARK)
        c.hline(5, 3, 14, DARK)
        c.hline(4, 4, 12, LIGHT)
    elif idx == 3:    # 布鞋：薄底
        c.hline(0, 6, 9, BASE)
        c.hline(1, 5, 10, BASE)
        c.hline(2, 3, 14, BASE)
        c.hline(3, 2, 14, MID)
        c.hline(4, 2, 14, DARK)
    else:             # 拖鞋：底+袢
        c.hline(3, 2, 14, MID)
        c.hline(4, 2, 14, DARK)
        c.hline(0, 6, 9, BASE)
        c.force(7, 1, BASE)
        c.force(8, 2, BASE)
        c.force(6, 2, BASE)
    return c


def shoe_back(idx):
    """12x10：脚跟视角窄形。"""
    c = Cell(12, 10)
    h = {'运动鞋': 6, '靴子': 10, '皮鞋': 5, '布鞋': 4, '拖鞋': 3}[SHOE_STYLES[idx]]
    top = 10 - h
    c.rect(3, top, 8, 9, BASE)
    c.force(3, top, LIGHT)
    c.force(4, top, LIGHT)
    c.hline(9, 3, 8, DARK)
    c.force(2, 8, DARK)
    c.force(9, 8, DARK)
    return c


MOUNT_META = {
    'shoes': {'mount_bone': 'feet', 'anchor': 'top', 'appearance_key': 'shoes',
              'tint': {'mode': 'appearance', 'key': 'shoe_color'}, 'equip_slot': 'shoes'},
    'lower_body': {'mount_bone': 'spine', 'anchor': 'top', 'appearance_key': 'lower_body',
                   'tint': {'mode': 'appearance', 'key': 'lower_color'}, 'equip_slot': 'body_bottom'},
    'upper_body': {'mount_bone': 'spine', 'anchor': 'bottom', 'appearance_key': 'upper_body',
                   'tint': {'mode': 'appearance', 'key': 'upper_color'}, 'equip_slot': 'body_top'},
}


def main():
    build_limbs()

    # ---- 鞋重建（紧 region + 自动 off_x；off_y 显式：anchor=top 语义，0=踝在鞋帮顶）----
    cols = [('front', 14, 10), ('side', 16, 10), ('back', 12, 10)]
    off_y_extra = {'运动鞋': 0, '靴子': -4, '皮鞋': 0, '布鞋': 0, '拖鞋': 0}
    slot_x, x = [], 0
    for _, sw, sh in cols:
        slot_x.append(x)
        x += sw + 1
    W = x - 1
    H = len(SHOE_STYLES) * 11 - 1
    img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    styles_json = []
    for si, sname in enumerate(SHOE_STYLES):
        row_y = si * 11
        oj = {}
        for (orient, sw, sh), sx in zip(cols, slot_x):
            if orient == 'front':
                c = shoe_front(si)
            elif orient == 'side':
                c = shoe_side(si)
            else:
                c = shoe_back(si)
            b = c.bbox()
            assert b, 'shoes %s %s 空白' % (sname, orient)
            x0, y0, x1, y1 = b
            tw, th = x1 - x0 + 1, y1 - y0 + 1
            img.paste(c.to_img().crop((x0, y0, x1 + 1, y1 + 1)), (sx + x0, row_y + y0))
            off_x = int(round((x0 + tw / 2.0) - sw / 2.0))
            # anchor=top：踝关节在鞋帮顶 → 精确控制用 offset[1]（负=鞋筒高出踝骨）
            oj[orient] = {'region': [sx + x0, row_y + y0, tw, th],
                          'offset': [off_x, off_y_extra[sname]], 'width': tw, 'height': th}
        styles_json.append({'name': sname, 'orientations': oj})
    img.save(os.path.join(TEX_DIR, 'shoes_gen.png'))
    cfg = {'id': 'shoes', 'atlas_path': 'assets/textures/character/shoes_gen.png',
           'cell_size': [14, 10], 'orientations': ['front', 'side', 'back'], 'styles': styles_json,
           **MOUNT_META['shoes']}
    with open(os.path.join(PART_DIR, 'shoes.json'), 'w', encoding='utf-8') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    print('built shoes_gen.png', img.size)


# ============================================================
# 下身重 build：腰臀块（腿由四肢段 thigh/shin 跟随骨骼，配色按样式字段）
# ============================================================
LB_STYLES = ['长裤', '短裤', '裙裤', '工装裤', '短裙']
# 腿段配色：lower=裤色 / skin=皮肤（短裤露小腿、短裙露腿）
LB_TINTS = {
    '长裤':   ('lower', 'lower'),
    '短裤':   ('lower', 'skin'),
    '裙裤':   ('lower', 'lower'),
    '工装裤': ('lower', 'lower'),
    '短裙':   ('skin', 'skin'),
}


def _lb_front(idx):
    c = Cell(36, 22)
    skirt = idx in (2, 4)
    c.hline(0, 3, 32, 120)             # 腰带
    c.hline(1, 3, 32, MID)
    c.force(17, 1, 60)                 # 带扣
    hem = 21 if skirt else 17          # 裙摆更低
    for r in range(2, hem):
        a = 3 - (r - 2) // 6 if skirt else 3
        b = 32 + (r - 2) // 6 if skirt else 32
        c.hline(r, max(a, 1), min(b, 34), BASE)
        c.force(max(a, 1), r, MID)
        c.force(min(b, 34), r, DARK)
    if skirt:
        c.hline(hem - 1, 1, 34, DARK)
    else:
        c.vline(17, 8, 17, 150)        # 裆缝
        c.vline(18, 8, 17, 150)
    if idx == 3:                       # 工装裤侧袋
        c.rect(1, 8, 5, 15, MID)
        c.rect(30, 8, 34, 15, MID)
        c.hline(8, 1, 5, DARK)
        c.hline(8, 30, 34, DARK)
    c.outline()
    return c


def _lb_side(idx):
    c = Cell(26, 22)
    skirt = idx in (2, 4)
    c.hline(0, 3, 22, 120)
    c.hline(1, 3, 22, MID)
    hem = 21 if skirt else 17
    for r in range(2, hem):
        a = 2 - (r - 2) // 8 if skirt else 3
        b = 23 + (r - 2) // 8 if skirt else 22
        c.hline(r, max(a, 1), min(b, 24), BASE)
        c.force(max(a, 1), r, MID)
        c.force(min(b, 24), r, DARK)
    if skirt:
        c.hline(hem - 1, 1, 24, DARK)
    if idx == 3:
        c.rect(2, 8, 6, 15, MID)
        c.hline(8, 2, 6, DARK)
    c.outline()
    return c


def _lb_back(idx):
    c = Cell(34, 22)
    skirt = idx in (2, 4)
    c.hline(0, 3, 30, 120)
    c.hline(1, 3, 30, MID)
    hem = 21 if skirt else 17
    for r in range(2, hem):
        a = 3 - (r - 2) // 6 if skirt else 3
        b = 30 + (r - 2) // 6 if skirt else 30
        c.hline(r, max(a, 1), min(b, 32), BASE)
        c.force(max(a, 1), r, MID)
        c.force(min(b, 32), r, DARK)
    if skirt:
        c.hline(hem - 1, 1, 32, DARK)
    if idx == 3:                       # 后袋
        c.rect(7, 6, 12, 11, MID)
        c.rect(21, 6, 26, 11, MID)
    c.outline()
    return c


def build_lower_body():
    cols = [('front', 36, 22), ('side', 26, 22), ('back', 34, 22)]
    slot_x, x = [], 0
    for _, sw, sh in cols:
        slot_x.append(x)
        x += sw + 1
    W = x - 1
    H = len(LB_STYLES) * 23 - 1
    img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    styles_json = []
    for si, sname in enumerate(LB_STYLES):
        row_y = si * 23
        oj = {}
        for (orient, sw, sh), sx in zip(cols, slot_x):
            if orient == 'front':
                c = _lb_front(si)
            elif orient == 'side':
                c = _lb_side(si)
            else:
                c = _lb_back(si)
            b = c.bbox()
            assert b, 'lower_body %s %s 空白' % (sname, orient)
            x0, y0, x1, y1 = b
            tw, th = x1 - x0 + 1, y1 - y0 + 1
            img.paste(c.to_img().crop((x0, y0, x1 + 1, y1 + 1)), (sx + x0, row_y + y0))
            off_x = int(round((x0 + tw / 2.0) - sw / 2.0))
            oj[orient] = {'region': [sx + x0, row_y + y0, tw, th],
                          'offset': [off_x, 0], 'width': tw, 'height': th}
        tt, st_ = LB_TINTS[sname]
        styles_json.append({'name': sname, 'thigh_tint': tt, 'shin_tint': st_,
                            'orientations': oj})
    img.save(os.path.join(TEX_DIR, 'lower_body_gen.png'))
    cfg = {'id': 'lower_body', 'atlas_path': 'assets/textures/character/lower_body_gen.png',
           'cell_size': [36, 22], 'orientations': ['front', 'side', 'back'], 'styles': styles_json,
           **MOUNT_META['lower_body']}
    with open(os.path.join(PART_DIR, 'lower_body.json'), 'w', encoding='utf-8') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    print('built lower_body_gen.png', img.size)


# ============================================================
# 上身重 build：灰阶三方向（旧图 side/back 镂空废图）
# sleeve_len 字段保留（驱动袖套裁剪）
# ============================================================
UB_STYLES = ['T恤', '衬衫', '背心', '外套', '夹克']
UB_SLEEVE = {'T恤': 0.45, '衬衫': 1.0, '背心': 0.0, '外套': 1.0, '夹克': 1.0}


def _ub_shade(c, x0, x1, y0, y1):
    """躯干块左受光右阴影。"""
    for r in range(y0, y1 + 1):
        c.force(x0, r, MID)
        c.force(x1, r, DARK)
    c.hline(y0, x0 + 1, x1 - 1, LIGHT)


def _ub_torso(idx, orient):
    w = {'front': 44, 'side': 26, 'back': 42}[orient]
    c = Cell(w, 40)
    cx = w // 2
    hw = w // 2 - 3                       # 躯干半宽（留袖位）
    top = 1
    skirt_bot = 39
    sleeve_top = 5
    sleeve_bot = 16 if idx == 0 else 30   # T恤短袖其余长袖；背心无袖
    # 躯干主体
    for r in range(top, skirt_bot + 1):
        inset = 2 if r < 4 else 0         # 肩部略收
        c.hline(r, cx - hw + inset, cx + hw - inset, BASE)
    _ub_shade(c, cx - hw + 1, cx + hw - 1, top, skirt_bot)
    if idx == 2:      # 背心：收窄 + 深开领
        for r in range(top, 14):
            c.hline(r, cx - hw + 6, cx + hw - 6, BASE)
        for r in range(top, 18):        # 开领缺口（挖空）
            for x in range(cx - 5, cx + 6):
                c.force(x, r, None)
        _ub_shade(c, cx - hw + 7, cx + hw - 7, 14, skirt_bot)
    # 领口/门襟细节（正面）
    if orient == 'front':
        c.hline(top, cx - 4, cx + 4, 120)
        c.force(cx - 4, top + 1, 120)
        c.force(cx + 4, top + 1, 120)
        if idx == 1:                   # 衬衫：领尖+门襟扣
            c.force(cx - 5, top + 1, LIGHT)
            c.force(cx + 5, top + 1, LIGHT)
            c.vline(cx, top + 3, skirt_bot - 2, 150)
            for r in range(top + 5, skirt_bot - 2, 5):
                c.force(cx, r, 60)
        elif idx == 3:                 # 外套：开襟露内
            for r in range(top + 2, skirt_bot + 1):
                c.hline(r, cx - 2, cx + 2, 96)
            c.vline(cx - 3, top + 2, skirt_bot, DARK)
            c.vline(cx + 3, top + 2, skirt_bot, DARK)
        elif idx == 4:                 # 夹克：拉链
            c.vline(cx, top + 2, skirt_bot, 96)
            c.vline(cx + 1, top + 2, skirt_bot, 140)
        elif idx == 0:                 # T恤：领口弧
            c.hline(top + 1, cx - 3, cx + 3, 130)
    if orient == 'back':
        c.vline(cx, top + 2, skirt_bot, 150)   # 背缝
    # 袖（与躯干同层：正面肩侧垂下；侧面只见近侧袖）
    if idx != 2:
        sl_top, sl_bot = sleeve_top, sleeve_bot
        if orient == 'front':
            for r in range(sl_top, sl_bot):
                c.hline(r, cx - hw - 4, cx - hw + 3, BASE)
                c.hline(r, cx + hw - 3, cx + hw + 4, BASE)
            for r in range(sl_top, sl_bot):
                c.force(cx - hw - 4, r, MID)
                c.force(cx + hw + 4, r, DARK)
            c.hline(sl_bot - 1, cx - hw - 4, cx - hw + 3, DARK)
            c.hline(sl_bot - 1, cx + hw - 3, cx + hw + 4, DARK)
        elif orient == 'side':
            for r in range(sl_top, sl_bot):
                c.hline(r, cx + hw - 6, cx + hw + 2, BASE)
            c.hline(sl_bot - 1, cx + hw - 6, cx + hw + 2, DARK)
    c.outline()
    return c


def build_upper_body():
    cols = [('front', 44, 40), ('side', 26, 40), ('back', 42, 40)]
    slot_x, x = [], 0
    for _, sw, sh in cols:
        slot_x.append(x)
        x += sw + 1
    W = x - 1
    H = len(UB_STYLES) * 41 - 1
    img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    styles_json = []
    for si, sname in enumerate(UB_STYLES):
        row_y = si * 41
        oj = {}
        for (orient, sw, sh), sx in zip(cols, slot_x):
            c = _ub_torso(si, orient)
            b = c.bbox()
            assert b, 'upper_body %s %s 空白' % (sname, orient)
            x0, y0, x1, y1 = b
            tw, th = x1 - x0 + 1, y1 - y0 + 1
            img.paste(c.to_img().crop((x0, y0, x1 + 1, y1 + 1)), (sx + x0, row_y + y0))
            off_x = int(round((x0 + tw / 2.0) - sw / 2.0))
            oj[orient] = {'region': [sx + x0, row_y + y0, tw, th],
                          'offset': [off_x, 0], 'width': tw, 'height': th}
        styles_json.append({'name': sname, 'sleeve_len': UB_SLEEVE[sname], 'orientations': oj})
    img.save(os.path.join(TEX_DIR, 'upper_body_gen.png'))
    cfg = {'id': 'upper_body', 'atlas_path': 'assets/textures/character/upper_body_gen.png',
           'cell_size': [44, 40], 'orientations': ['front', 'side', 'back'], 'styles': styles_json,
           **MOUNT_META['upper_body']}
    with open(os.path.join(PART_DIR, 'upper_body.json'), 'w', encoding='utf-8') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
    print('built upper_body_gen.png', img.size)


if __name__ == '__main__':
    main()
    build_lower_body()
    build_upper_body()

