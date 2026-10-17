# -*- coding: utf-8 -*-
"""全身角色拼装预览：按 SkeletonCharacter 骨骼布局（站立姿）组合全部部件，
输出 正/侧/背 × 多角色 网格图，验收四肢美术件/衣裤/鞋/头部整体效果。

骨骼布局（底部中心原点，y 向上为负）：
  pelvis(0,-46) spine(0,-52) head(0,-90)
  shoulder(±13,-72) → elbow(±13,-56) → wrist(±13,-40)
  hip(±4,-46) → knee(±4,-28) → ankle(±4,-10)
绘制顺序（模拟 z）：左臂 → 双腿 → 裤 → 鞋 → 上衣 → 头/发/五官 → 右臂
"""
import json
import os
from PIL import Image

ROOT = r'D:\Code\Ashsoil'
PART_DIR = os.path.join(ROOT, 'core', 'data', 'character_parts')
TEX_DIR = os.path.join(ROOT, 'core', 'assets', 'textures', 'character')

# 每行一个角色：外观键 → 样式索引 + 配色（灰阶 tint 模拟）
CHARACTERS = [
    {'head': 0, 'hairstyle': 0, 'eyebrows': 0, 'eyes': 0, 'nose': 0, 'mouth': 0,
     'upper_body': 0, 'lower_body': 0, 'shoes': 0,
     'skin': (0.95, 0.75, 0.65), 'hair': (0.16, 0.10, 0.06), 'upper': (0.35, 0.45, 0.62),
     'lower': (0.22, 0.22, 0.30), 'shoe': (0.16, 0.16, 0.20)},
    {'head': 2, 'hairstyle': 2, 'eyebrows': 3, 'eyes': 1, 'nose': 3, 'mouth': 1,
     'upper_body': 3, 'lower_body': 3, 'shoes': 1,
     'skin': (0.87, 0.68, 0.55), 'hair': (0.30, 0.20, 0.12), 'upper': (0.55, 0.30, 0.28),
     'lower': (0.25, 0.28, 0.34), 'shoe': (0.28, 0.22, 0.16)},
]
ORIENTS = ['front', 'side', 'back']

_cfgs, _imgs = {}, {}


def load_all():
    for n in ['head', 'hair', 'eyebrows', 'eyes', 'nose', 'mouth',
              'upper_body', 'lower_body', 'shoes', 'limbs']:
        _cfgs[n] = json.load(open(os.path.join(PART_DIR, n + '.json'), encoding='utf-8'))
        _imgs[n] = Image.open(os.path.join(TEX_DIR, n + '_gen.png')).convert('RGBA')


def tinted(img, rgb):
    """模拟 part_tint shader：灰度化 × tint。"""
    g = img.convert('L')
    out = Image.new('RGBA', img.size)
    gp, op = g.load(), out.load()
    ip = img.load()
    for y in range(img.height):
        for x in range(img.width):
            lum = gp[x, y] / 255.0
            a = ip[x, y][3]
            op[x, y] = (int(255 * lum * rgb[0]), int(255 * lum * rgb[1]), int(255 * lum * rgb[2]), a)
    return out


def part(nm, si, orient, rgb):
    cfg = _cfgs[nm]
    st = cfg['styles'][si]
    e = st['orientations'].get(orient) or st['orientations'].get('front')
    x, y, w, h = e['region']
    crop = _imgs[nm].crop((x, y, x + w, y + h))
    return tinted(crop, rgb), e['offset']


def limb(seg, rgb):
    seg_id = 'upper_arm' if seg == 'sleeve' else seg
    e = _cfgs['limbs']['segments'][seg_id]
    x, y, w, h = e['region']
    return tinted(_imgs['limbs'].crop((x, y, x + w, y + h)), rgb)


def rot_down(img):
    """骨骼 rotation=PI/2（+x 指向地）时肢体贴图的落位旋转。"""
    return img.rotate(-90, expand=True)


def compose(ci, orient):
    ch = CHARACTERS[ci]
    comp = Image.new('RGBA', (60, 132), (0, 0, 0, 0))
    ox = 30

    def paste(img, x, y):
        comp.alpha_composite(img, (int(round(x)), int(round(y))))

    def paste_part(nm, si, rgb, bx, by):
        s, off = part(nm, si, orient, rgb)
        paste(s, bx + off[0] - s.width / 2.0, by + off[1] - s.height)

    sleeve_len = 0.45 if ch['upper_body'] == 0 else 1.0   # T恤短袖，其余长袖

    sleeve_len = 0.45 if ch['upper_body'] == 0 else 1.0   # T恤短袖，其余长袖

    def paste_limb(seg, rgb, bx, by, z_down=True, crop=None):
        s = limb(seg, rgb)
        if crop is not None and crop < 1.0:                 # 袖长裁剪（+x 近端保留）
            s = s.crop((0, 0, max(int(s.width * crop), 4), s.height))
        if z_down:
            s = rot_down(s)
        paste(s, bx - s.width + 1, by)

    back_view = orient == 'back'
    front_side = orient != 'side'
    sh_x = 13 if front_side else 3.5   # 侧视肩收拢
    hip_x = 4 if front_side else 2
    # 左臂（身后 z=-1）：皮肤臂全段 + 袖套（sleeve_len 裁剪）
    paste_limb('upper_arm', ch['skin'], ox - sh_x, -85 + 120)
    if sleeve_len > 0.05:
        paste_limb('sleeve', ch['upper'], ox - sh_x, -85 + 120, crop=sleeve_len)
    paste_limb('forearm', ch['skin'], ox - sh_x, -68 + 120)
    paste_limb('hand', ch['skin'], ox - sh_x, -51 + 120)
    # 双腿（大腿根 -46）
    for sx in (-hip_x, hip_x):
        paste_limb('thigh', ch['lower'], ox + sx, -46 + 120)
        paste_limb('shin', ch['lower'], ox + sx, -28 + 120)
        paste_limb('foot', ch['skin'], ox + sx, -10 + 120)
    # 裤（top 锚点挂 spine -52：腰臀块，腿由四肢段表现）
    lp, lp_off = part('lower_body', ch['lower_body'], orient, ch['lower'])
    paste(lp, ox + lp_off[0] - lp.width / 2.0, (-52 + lp_off[1]) + 120)
    # 鞋（top 锚点挂 ankle -10）
    for sx in (-hip_x, hip_x):
        s, off = part('shoes', ch['shoes'], orient, ch['shoe'])
        paste(s, ox + sx + off[0] - s.width / 2.0, (-10 + off[1]) + 120)
    # 上衣（bottom 锚点挂 spine -52）
    paste_part('upper_body', ch['upper_body'], ch['upper'], ox, -52 + 120)
    # 头/发/五官（bottom 锚点挂 head 骨 -90）
    paste_part('head', ch['head'], ch['skin'], ox, -90 + 120)
    paste_part('hair', ch['hairstyle'], ch['hair'], ox, -90 + 120)
    if not back_view:
        paste_part('eyebrows', ch['eyebrows'], (0.2, 0.15, 0.1), ox, -90 + 120)
        paste_part('eyes', ch['eyes'], ch.get('eye', (0.55, 0.68, 0.85)), ox, -90 + 120)
        nose_c = tuple(v * 0.9 for v in ch['skin'])
        paste_part('nose', ch['nose'], nose_c, ox, -90 + 120)
        paste_part('mouth', ch['mouth'], (0.5, 0.2, 0.2), ox, -90 + 120)
    # 右臂（身前 z=+1）
    paste_limb('upper_arm', ch['skin'], ox + sh_x, -85 + 120)
    if sleeve_len > 0.05:
        paste_limb('sleeve', ch['upper'], ox + sh_x, -85 + 120, crop=sleeve_len)
    paste_limb('forearm', ch['skin'], ox + sh_x, -68 + 120)
    paste_limb('hand', ch['skin'], ox + sh_x, -51 + 120)
    return comp


def main():
    load_all()
    sc = 5
    cw, ch_ = 60 * sc, 132 * sc
    prev = Image.new('RGBA', (cw * len(ORIENTS), ch_ * len(CHARACTERS)), (44, 44, 54, 255))
    for ci in range(len(CHARACTERS)):
        for oi, orient in enumerate(ORIENTS):
            cell = compose(ci, orient)
            prev.alpha_composite(cell.resize((cw, ch_), Image.NEAREST), (oi * cw, ci * ch_))
    out = os.path.join(ROOT, 'tools', '_character_preview.png')
    prev.save(out)
    print('preview ->', out)


if __name__ == '__main__':
    main()
