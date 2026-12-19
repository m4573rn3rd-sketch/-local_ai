#!/usr/bin/env python3
"""
Generates a layered 1024x1024 macOS AppIcon for Local AI directly inside GIMP 3.x,
saving both the editable layered AppIcon.xcf and the full Xcode AppIcon.appiconset.

Run via:
  gimp-console -i --batch-interpreter=python-fu-eval -b 'exec(open("scripts/make_icon_gimp.py").read())' --quit
"""

import json
import math
import os
import gi

gi.require_version("Gimp", "3.0")
gi.require_version("Gegl", "0.4")
from gi.repository import Gimp, Gegl, Gio

PROJECT_DIR = "/Users/bmcclain/Code/local_ai"
GUI_DIR = os.path.join(PROJECT_DIR, "LocalAIGUI")
XCF_PATH = os.path.join(GUI_DIR, "AppIcon.xcf")
ASSETS_DIR = os.path.join(GUI_DIR, "Assets.xcassets")
ICONSET_DIR = os.path.join(ASSETS_DIR, "AppIcon.appiconset")

SIZE = 1024


def make_color(hex_str: str, alpha: float = 1.0) -> Gegl.Color:
    c = Gegl.Color.new(hex_str)
    if alpha < 1.0:
        rgba = list(c.get_rgba())
        c.set_rgba(rgba[0], rgba[1], rgba[2], alpha)
    return c


def new_layer(img: Gimp.Image, name: str, opacity: float = 100.0) -> Gimp.Layer:
    layer = Gimp.Layer.new(
        img, name, SIZE, SIZE, Gimp.ImageType.RGBA_IMAGE, opacity, Gimp.LayerMode.NORMAL
    )
    img.insert_layer(layer, None, 0)
    return layer


def apply_blur(layer: Gimp.Layer, radius: float) -> None:
    flt = Gimp.DrawableFilter.new(layer, "gegl:gaussian-blur", "Gaussian Blur")
    cfg = flt.get_config()
    cfg.set_property("std-dev-x", float(radius))
    cfg.set_property("std-dev-y", float(radius))
    flt.update()
    layer.merge_filter(flt)


def fill_solid(layer: Gimp.Layer, hex_str: str, alpha: float = 1.0) -> None:
    Gimp.context_set_foreground(make_color(hex_str, alpha))
    layer.edit_fill(Gimp.FillType.FOREGROUND)


def fill_gradient(
    layer: Gimp.Layer,
    fg_hex: str,
    bg_hex: str,
    x1: float,
    y1: float,
    x2: float,
    y2: float,
    grad_type=Gimp.GradientType.LINEAR,
) -> None:
    Gimp.context_set_foreground(make_color(fg_hex))
    Gimp.context_set_background(make_color(bg_hex))
    Gimp.context_set_gradient_fg_bg_rgb()
    layer.edit_gradient_fill(
        grad_type,
        0.0,
        False,
        0,
        0.0,
        True,
        float(x1),
        float(y1),
        float(x2),
        float(y2),
    )


def star4_polygon(cx: float, cy: float, outer_r: float, inner_ratio: float = 0.28, steps_per_quad: int = 12):
    """Smooth 4-point AI spark star using concave quadratic Bezier curves."""
    pts = []
    # 4 outer tips: top, right, bottom, left
    tips = [
        (cx, cy - outer_r),
        (cx + outer_r, cy),
        (cx, cy + outer_r),
        (cx - outer_r, cy),
    ]
    # Control point pulled smoothly toward center for crisp concave star rays
    ctrl_r = outer_r * inner_ratio
    ctrls = [
        (cx + ctrl_r, cy - ctrl_r),
        (cx + ctrl_r, cy + ctrl_r),
        (cx - ctrl_r, cy + ctrl_r),
        (cx - ctrl_r, cy - ctrl_r),
    ]
    for q in range(4):
        p0 = tips[q]
        pc = ctrls[q]
        p1 = tips[(q + 1) % 4]
        for s in range(steps_per_quad):
            t = s / float(steps_per_quad)
            mt = 1.0 - t
            x = mt * mt * p0[0] + 2.0 * mt * t * pc[0] + t * t * p1[0]
            y = mt * mt * p0[1] + 2.0 * mt * t * pc[1] + t * t * p1[1]
            pts.extend([x, y])
    return pts


def chevron_polygon():
    """Bold geometric '>' terminal prompt chevron with exact 90-degree end caps (44px stroke)."""
    return [
        358.0, 392.0,  # top-left outer
        504.0, 512.0,  # right outer tip
        358.0, 632.0,  # bottom-left outer
        330.0, 598.0,  # bottom-left inner
        436.0, 512.0,  # inner notch
        330.0, 426.0,  # top-left inner
    ]


def select_emblem(img: Gimp.Image) -> None:
    Gimp.Selection.none(img)
    # 1. Terminal chevron '>'
    img.select_polygon(Gimp.ChannelOps.REPLACE, chevron_polygon())
    # 2. Terminal cursor underscore '_'
    img.select_round_rectangle(Gimp.ChannelOps.ADD, 518.0, 588.0, 152.0, 44.0, 22.0, 22.0)
    # 3. Main 4-point AI spark star (upper right inside badge)
    img.select_polygon(Gimp.ChannelOps.ADD, star4_polygon(626.0, 396.0, 88.0, inner_ratio=0.22))
    # 4. Small companion AI spark
    img.select_polygon(Gimp.ChannelOps.ADD, star4_polygon(520.0, 344.0, 34.0, inner_ratio=0.24))


def clip_layer_to_squircle(img: Gimp.Image, layer: Gimp.Layer) -> None:
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 100.0, 100.0, 824.0, 824.0, 185.0, 185.0)
    Gimp.Selection.invert(img)
    layer.edit_clear()
    Gimp.Selection.none(img)


def build_icon():
    os.makedirs(ICONSET_DIR, exist_ok=True)
    Gimp.context_push()
    Gimp.context_set_antialias(True)
    Gimp.context_set_feather(False)

    img = Gimp.Image.new(SIZE, SIZE, Gimp.ImageBaseType.RGB)

    # 1. Drop Shadow
    shadow = new_layer(img, "Drop Shadow", opacity=42.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 100.0, 126.0, 824.0, 824.0, 185.0, 185.0)
    fill_solid(shadow, "#000000")
    Gimp.Selection.none(img)
    apply_blur(shadow, 26.0)

    # 2. Base Squircle (deep midnight navy -> rich indigo-violet gradient)
    base = new_layer(img, "Base Squircle", opacity=100.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 100.0, 100.0, 824.0, 824.0, 185.0, 185.0)
    fill_gradient(base, "#0B1120", "#2E1065", 120.0, 100.0, 904.0, 924.0)
    Gimp.Selection.none(img)

    # 3. Ambient Cyan & Violet Glows (clipped inside squircle)
    cyan_glow = new_layer(img, "Ambient Cyan Glow", opacity=42.0)
    img.select_ellipse(Gimp.ChannelOps.REPLACE, 430.0, 100.0, 480.0, 480.0)
    fill_solid(cyan_glow, "#06B6D4")
    Gimp.Selection.none(img)
    apply_blur(cyan_glow, 115.0)
    clip_layer_to_squircle(img, cyan_glow)

    violet_glow = new_layer(img, "Ambient Violet Glow", opacity=36.0)
    img.select_ellipse(Gimp.ChannelOps.REPLACE, 110.0, 440.0, 470.0, 470.0)
    fill_solid(violet_glow, "#8B5CF6")
    Gimp.Selection.none(img)
    apply_blur(violet_glow, 115.0)
    clip_layer_to_squircle(img, violet_glow)

    # 4. Apple Silicon / Local Hardware Chip Pins (4 sides of central core badge)
    pins = new_layer(img, "Chip Pins", opacity=62.0)
    Gimp.Selection.none(img)
    pin_offsets = [400.0, 512.0, 624.0]  # symmetric around 512
    pin_w = 24.0
    pin_len = 56.0
    # Top & bottom pins
    for cx in pin_offsets:
        img.select_round_rectangle(Gimp.ChannelOps.ADD, cx - pin_w / 2.0, 206.0, pin_w, pin_len, 10.0, 10.0)
        img.select_round_rectangle(Gimp.ChannelOps.ADD, cx - pin_w / 2.0, 762.0, pin_w, pin_len, 10.0, 10.0)
    # Left & right pins
    for cy in pin_offsets:
        img.select_round_rectangle(Gimp.ChannelOps.ADD, 206.0, cy - pin_w / 2.0, pin_len, pin_w, 10.0, 10.0)
        img.select_round_rectangle(Gimp.ChannelOps.ADD, 762.0, cy - pin_w / 2.0, pin_len, pin_w, 10.0, 10.0)
    fill_gradient(pins, "#38BDF8", "#A855F7", 206.0, 206.0, 818.0, 818.0)
    Gimp.Selection.none(img)

    # 5. Core Badge Drop Shadow
    badge_shadow = new_layer(img, "Core Badge Shadow", opacity=55.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 252.0, 270.0, 520.0, 520.0, 104.0, 104.0)
    fill_solid(badge_shadow, "#020617")
    Gimp.Selection.none(img)
    apply_blur(badge_shadow, 22.0)

    # 6. Core Glass Badge + Glowing Border
    badge = new_layer(img, "Core Badge", opacity=92.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 252.0, 252.0, 520.0, 520.0, 104.0, 104.0)
    fill_gradient(badge, "#0F172A", "#17142C", 252.0, 252.0, 772.0, 772.0)
    Gimp.Selection.none(img)

    badge_rim = new_layer(img, "Core Badge Rim", opacity=85.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 252.0, 252.0, 520.0, 520.0, 104.0, 104.0)
    img.select_round_rectangle(Gimp.ChannelOps.SUBTRACT, 260.0, 260.0, 504.0, 504.0, 96.0, 96.0)
    fill_gradient(badge_rim, "#38BDF8", "#C084FC", 252.0, 252.0, 772.0, 772.0)
    Gimp.Selection.none(img)

    # 7. Emblem Soft Neon Glow
    emblem_glow = new_layer(img, "Emblem Glow", opacity=70.0)
    select_emblem(img)
    fill_solid(emblem_glow, "#38BDF8")
    Gimp.Selection.none(img)
    apply_blur(emblem_glow, 22.0)

    # 8. Crisp Foreground Emblem ('>_' + AI Spark)
    emblem = new_layer(img, "Terminal & AI Spark", opacity=100.0)
    select_emblem(img)
    fill_gradient(emblem, "#FFFFFF", "#7DD3FC", 340.0, 320.0, 700.0, 650.0)
    Gimp.Selection.none(img)

    # 9. Outer macOS Glass Rim
    glass_rim = new_layer(img, "Outer Glass Rim", opacity=26.0)
    img.select_round_rectangle(Gimp.ChannelOps.REPLACE, 100.0, 100.0, 824.0, 824.0, 185.0, 185.0)
    img.select_round_rectangle(Gimp.ChannelOps.SUBTRACT, 106.0, 106.0, 812.0, 812.0, 179.0, 179.0)
    fill_gradient(glass_rim, "#FFFFFF", "#38BDF8", 100.0, 100.0, 924.0, 924.0)
    Gimp.Selection.none(img)

    # Save editable layered XCF source file
    Gimp.file_save(Gimp.RunMode.NONINTERACTIVE, img, Gio.File.new_for_path(XCF_PATH), None)
    print("Saved layered XCF:", XCF_PATH)

    # Export all macOS AppIcon PNG sizes directly from GIMP
    icon_specs = [
        (16, 1, "icon_16x16.png"),
        (16, 2, "icon_16x16@2x.png"),
        (32, 1, "icon_32x32.png"),
        (32, 2, "icon_32x32@2x.png"),
        (128, 1, "icon_128x128.png"),
        (128, 2, "icon_128x128@2x.png"),
        (256, 1, "icon_256x256.png"),
        (256, 2, "icon_256x256@2x.png"),
        (512, 1, "icon_512x512.png"),
        (512, 2, "icon_512x512@2x.png"),
    ]

    # Flatten a duplicate for crisp Lanczos/Cubic downscaling exports
    export_img = img.duplicate()
    export_img.merge_visible_layers(Gimp.MergeType.CLIP_TO_IMAGE)

    # Export from largest to smallest
    by_px = {}
    for pt, scale, fname in icon_specs:
        px = pt * scale
        by_px.setdefault(px, []).append(fname)

    for px in sorted(by_px.keys(), reverse=True):
        scaled = export_img.duplicate()
        if px != SIZE:
            scaled.scale(px, px)
        for fname in by_px[px]:
            out_path = os.path.join(ICONSET_DIR, fname)
            Gimp.file_save(Gimp.RunMode.NONINTERACTIVE, scaled, Gio.File.new_for_path(out_path), None)
        scaled.delete()

    export_img.delete()
    img.delete()
    Gimp.context_pop()

    # Write Xcode Assets.xcassets and AppIcon.appiconset Contents.json
    with open(os.path.join(ASSETS_DIR, "Contents.json"), "w", encoding="utf-8") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

    images_json = []
    for pt, scale, fname in icon_specs:
        images_json.append({
            "filename": fname,
            "idiom": "mac",
            "scale": f"{scale}x",
            "size": f"{pt}x{pt}",
        })

    with open(os.path.join(ICONSET_DIR, "Contents.json"), "w", encoding="utf-8") as f:
        json.dump(
            {"images": images_json, "info": {"author": "xcode", "version": 1}},
            f,
            indent=2,
        )

    print("Exported AppIcon.appiconset to:", ICONSET_DIR)


build_icon()
