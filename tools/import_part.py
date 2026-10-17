# -*- coding: utf-8 -*-
"""源图标准化入库管线：任意来源（AI 生成/手绘/素材包）→ 灰阶(可选) → 抠底 → 对齐模板格 → 图集 + JSON。

用法：
  python import_part.py --list                       # 列出各部件需要的源图文件名
  python import_part.py --part head --src doc/_source # 导入单个部件（源图在 <src>/<part>/ 下）
  python import_part.py --all --src doc/_source      # 导入 --src 下所有有源图的部件
  python import_part.py --part torso --keep-color ... # 保留彩色（默认强制灰阶）

源图命名：{样式名}_{朝向}.png，如 圆脸_front.png / 短发_side.png / 长裤_back.png
处理规则：
  1. 四角取色判定背景色，色距 < 阈值 的像素置透明（抠底）
  2. 自动灰阶（--keep-color 除外）；描边/明暗保留，配色交给运行时 part_tint shader
  3. LANCZOS 缩放到部件模板格内（保持宽比，不放大），alpha 二值化保持像素干脆
  4. 按 anchor 对齐（bottom=底边贴格底 / top=顶边贴格顶），水平居中
  5. 紧包围盒 region + 自动 offset 写回 JSON；缺源图的样式保留旧图（offset 沿用旧值）
"""
import argparse
import json
import os
from PIL import Image, ImageFilter

ROOT = r'D:\Code\Ashsoil'
PART_DIR = os.path.join(ROOT, 'core', 'data', 'character_parts')
TEX_DIR = os.path.join(ROOT, 'core', 'assets', 'textures', 'character')
BG_TOLERANCE = 46          # 背景色距阈值（0-255）
ALPHA_THRESHOLD = 128      # alpha 二值化
COL_SPLIT = 1              # 列间/行间 1px 分隔

# 部件模板规格：cell=放置格(宽,高) orients=朝向列 anchor=对齐边
# off_y: JSON 纵向落位（小部件由设计定，大件 0）；grayscale: 是否强制灰阶
PART_SPECS = {
    'head':       dict(cell=(28, 26), orients=['front', 'side', 'back'], anchor='bottom', off_y=0, gray=True),
    'hair':       dict(cell=(28, 28), orients=['front', 'side', 'back'], anchor='top', off_y=0, gray=True),
    'upper_body': dict(cell=(44, 40), orients=['front', 'side', 'back'], anchor='bottom', off_y=0, gray=True),
    'lower_body': dict(cell=(36, 22), orients=['front', 'side', 'back'], anchor='top', off_y=0, gray=True),
    'shoes':      dict(cell=(16, 12), orients=['front', 'side', 'back'], anchor='top', off_y=0, gray=True),
    'eyebrows':   dict(cell=(16, 4), orients=['front', 'side'], anchor='bottom', off_y=-14, gray=True),
    'eyes':       dict(cell=(16, 4), orients=['front', 'side'], anchor='bottom', off_y=-11, gray=True),
    'nose':       dict(cell=(10, 7), orients=['front', 'side'], anchor='bottom', off_y=-6, gray=True),
    'mouth':      dict(cell=(10, 3), orients=['front', 'side'], anchor='bottom', off_y=-4, gray=True),
}


def load_part_config(part):
    p = os.path.join(PART_DIR, part + '.json')
    if os.path.exists(p):
        return json.load(open(p, encoding='utf-8'))
    return None


def style_names(cfg):
    out = []
    for st in cfg.get('styles', []):
        nm = st.get('name', '')
        if nm and nm not in out:
            out.append(nm)
    return out


def remove_bg(img):
    """四角取色 → 色距阈值抠底。"""
    rgb = img.convert('RGBA')
    w, h = rgb.size
    corners = [rgb.getpixel(p)[:3] for p in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]]
    bg = tuple(sum(c[i] for c in corners) // 4 for i in range(3))
    px = rgb.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            d = abs(r - bg[0]) + abs(g - bg[1]) + abs(b - bg[2])
            if d < BG_TOLERANCE * 3:
                px[x, y] = (r, g, b, 0)
    return rgb


def to_gray(img):
    """强制灰阶（保留 alpha）。"""
    gray = img.convert('L')
    out = Image.new('RGBA', img.size)
    gp, op, ip = gray.load(), out.load(), img.load()
    for y in range(img.height):
        for x in range(img.width):
            v = gp[x, y]
            op[x, y] = (v, v, v, ip[x, y][3])
    return out


def process_source(path, cell, keep_color):
    """源图 → 抠底 → 灰阶 → 缩放适配 → alpha 二值化 → 紧裁剪。返回 RGBA Image 或 None。"""
    img = Image.open(path).convert('RGBA')
    img = remove_bg(img)
    if not keep_color:
        img = to_gray(img)
    bbox = img.getbbox()
    if not bbox:
        return None
    img = img.crop(bbox)
    cw, ch = cell
    scale = min(cw / img.width, ch / img.height, 1.0) if img.width > cw or img.height > ch \
        else min(cw / img.width, ch / img.height)
    nw, nh = max(1, int(img.width * scale)), max(1, int(img.height * scale))
    img = img.resize((nw, nh), Image.LANCZOS)
    # alpha 二值化 + 轻微收缩噪点
    a = img.getchannel('A').point(lambda v: 255 if v >= ALPHA_THRESHOLD else 0)
    a = a.filter(ImageFilter.MinFilter(3))
    img.putalpha(a)
    bbox = img.getbbox()
    return img.crop(bbox) if bbox else None


def build_atlas(part, src_dir, keep_color):
    spec = PART_SPECS[part]
    cfg = load_part_config(part)
    assert cfg, '%s.json 不存在' % part
    cw, ch = spec['cell']
    orients = spec['orients']
    styles = style_names(cfg)
    cols = len(orients)
    W = cols * cw + (cols - 1) * COL_SPLIT
    H = len(styles) * (ch + COL_SPLIT) - COL_SPLIT
    old_img_p = os.path.join(TEX_DIR, part + '_gen.png')
    old_img = Image.open(old_img_p).convert('RGBA') if os.path.exists(old_img_p) else None
    new_img = Image.new('RGBA', (W, H), (0, 0, 0, 0))

    imported, kept = 0, 0
    for si, sname in enumerate(styles):
        row_y = si * (ch + COL_SPLIT)
        for oi, orient in enumerate(orients):
            slot_x = oi * (cw + COL_SPLIT)
            src = os.path.join(src_dir, part, '%s_%s.png' % (sname, orient))
            cell_img = None
            if os.path.exists(src):
                cell_img = process_source(src, (cw, ch), keep_color)
                if cell_img is None:
                    print('  [跳过-抠空] %s %s %s' % (part, sname, orient))
            st = next(s for s in cfg['styles'] if s['name'] == sname)
            if cell_img is not None:
                imported += 1
                if spec['anchor'] == 'top':
                    px, py = slot_x + (cw - cell_img.width) // 2, row_y
                else:
                    px, py = slot_x + (cw - cell_img.width) // 2, row_y + ch - cell_img.height
                new_img.alpha_composite(cell_img, (px, py))
                off_x, off_y = 0, spec['off_y']
            else:
                # 保留旧图：按旧 region 裁剪 → 贴到新槽位（对齐 anchor 边），offset 沿用旧值
                e = st['orientations'].get(orient) or st['orientations'].get('front')
                x, y, tw, th = e['region']
                if old_img is None:
                    raise SystemExit('缺源图且无旧图集：%s %s %s' % (part, sname, orient))
                crop = old_img.crop((x, y, x + tw, y + th))
                if spec['anchor'] == 'top':
                    px, py = slot_x + (cw - tw) // 2, row_y
                else:
                    px, py = slot_x + (cw - tw) // 2, row_y + ch - th
                new_img.alpha_composite(crop, (px, py))
                off_x, off_y = e.get('offset', [0, 0])
                kept += 1
            # 紧包围盒 region 写回
            cell_crop = new_img.crop((slot_x, row_y, slot_x + cw, row_y + ch))
            bb = cell_crop.getbbox()
            assert bb, '%s %s %s 空白格' % (part, sname, orient)
            bx0, by0, bx1, by1 = bb
            tw2, th2 = bx1 - bx0 + 1, by1 - by0 + 1
            st['orientations'][orient] = {
                'region': [slot_x + bx0, row_y + by0, tw2, th2],
                'offset': [off_x, off_y],
                'width': tw2, 'height': th2,
            }
    out_png = os.path.join(TEX_DIR, part + '_gen.png')
    new_img.save(out_png)
    json.dump(cfg, open(os.path.join(PART_DIR, part + '.json'), 'w', encoding='utf-8'),
              ensure_ascii=False, indent=2)
    print('built %-16s %s  导入 %d 保留 %d' % (out_png, str(new_img.size), imported, kept))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--part', help='部件 id（见 PART_SPECS）')
    ap.add_argument('--all', action='store_true', help='导入所有部件')
    ap.add_argument('--src', default=os.path.join(ROOT, 'doc', '_source'), help='源图根目录')
    ap.add_argument('--list', action='store_true', help='列出需要的源图文件名')
    ap.add_argument('--keep-color', action='store_true', help='保留彩色（默认强制灰阶）')
    args = ap.parse_args()

    if args.list:
        for part, spec in PART_SPECS.items():
            cfg = load_part_config(part)
            if not cfg:
                continue
            print('[%s] 源图目录: %s' % (part, os.path.join(args.src, part)))
            for sname in style_names(cfg):
                print('   ' + '  '.join('%s_%s.png' % (sname, o) for o in spec['orients']))
        return

    parts = list(PART_SPECS.keys()) if args.all else ([args.part] if args.part else [])
    if not parts:
        print('用 --part <id> 或 --all；--list 查看所需源图')
        return
    for part in parts:
        if part not in PART_SPECS:
            print('未知部件 %s（可选: %s）' % (part, ', '.join(PART_SPECS.keys())))
            continue
        src_dir = os.path.join(args.src, part)
        if not os.path.isdir(src_dir):
            print('跳过 %s（无源图目录 %s）' % (part, src_dir))
            continue
        build_atlas(part, args.src, args.keep_color)


if __name__ == '__main__':
    main()
