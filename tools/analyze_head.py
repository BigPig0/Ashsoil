# -*- coding: utf-8 -*-
"""分析旧角色图集：每个 region 的实际不透明包围盒 + 五官相对头骨的落位，输出拼装预览。"""
import json, os
from PIL import Image

ROOT = r'D:\Code\Ashsoil\core'
PART_DIR = os.path.join(ROOT, 'data', 'character_parts')
TEX_DIR = os.path.join(ROOT, 'assets', 'textures', 'character')
OUT = r'D:\Code\Ashsoil\tools\_analyze_old.png'

_atlas = {}
def atlas(rel):
    if rel not in _atlas:
        _atlas[rel] = Image.open(os.path.join(TEX_DIR, os.path.basename(rel))).convert('RGBA')
    return _atlas[rel]

def bbox_in_region(cfg, orient):
    """返回该 style 在指定朝向下 region 内实际不透明像素的包围盒（region 局部坐标）。"""
    e = cfg['styles'][0]['orientations'][orient] if 'orientations' in cfg['styles'][0] else cfg['styles'][0]
    x, y, w, h = e['region']
    img = atlas(cfg['atlas_path']).crop((x, y, x + w, y + h))
    b = img.getbbox()  # 非(0,0,0,0)包围盒
    return (b, w, h) if b else (None, w, h)

def main():
    parts = {}
    for name in ['head', 'hair', 'eyebrows', 'eyes', 'nose', 'mouth']:
        cfg = json.load(open(os.path.join(PART_DIR, name + '.json'), encoding='utf-8'))
        parts[name] = cfg
        for st in cfg['styles'][:1]:
            for orient in ['front', 'side']:
                b, w, h = bbox_in_region(cfg, orient)
                ox, oy = st['orientations'][orient].get('offset', [0, 0])
                # 头底中心为原点：sprite 左上 = (ox-w/2, oy-h)，实际美术包围盒再平移 region 内偏移
                if b:
                    ax0 = ox - w / 2.0 + b[0]
                    ay0 = oy - h + b[1]
                    ax1 = ox - w / 2.0 + b[2]
                    ay1 = oy - h + b[3]
                    print('%-8s %-5s region %dx%d 美术bbox=(%d,%d,%d,%d) 相对头底中心 x[%.0f,%.0f] y[%.0f,%.0f]'
                          % (name, orient, w, h, b[0], b[1], b[2], b[3], ax0, ax1, ay0, ay1))

    # 拼 1 个旧头预览（head style0 front + side，叠五官/hair style0）
    scale = 6
    cell_w, cell_h = 32 * scale, 40 * scale
    prev = Image.new('RGBA', (cell_w * 2, cell_h), (40, 40, 48, 255))
    for i, orient in enumerate(['front', 'side']):
        img = Image.new('RGBA', (32, 40), (0, 0, 0, 0))
        ox = 16  # 头底中心在 32 宽画布的 x
        oy = 38  # 头底基线 y
        for name in ['head', 'hair', 'eyebrows', 'eyes', 'nose', 'mouth']:
            cfg = parts[name]
            st = cfg['styles'][0]
            e = st['orientations'].get(orient, st['orientations'].get('front'))
            x, y, w, h = e['region']
            sx, sy = e.get('offset', [0, 0])
            crop = atlas(cfg['atlas_path']).crop((x, y, x + w, y + h))
            img.alpha_composite(crop, (int(ox + sx - w / 2.0), int(oy + sy - h)))
        prev.alpha_composite(img.resize((cell_w, cell_h), Image.NEAREST), (i * cell_w, 0))
    prev.save(OUT)
    print('preview ->', OUT)

main()
