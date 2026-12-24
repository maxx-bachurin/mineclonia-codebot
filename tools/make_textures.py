#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Generated textures are original work, released under CC BY-SA 4.0.
"""Generate Codebot's editor, skin and icon textures using only the standard library."""

import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "textures")


def chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))


def write_png(name, w, h, pix):
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            row.extend(pix[y][x])
        rows.append(bytes(row))
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
           + chunk(b"IEND", b""))
    with open(os.path.join(OUT, name), "wb") as f:
        f.write(png)


def inside(x, y, w, h, r):
    if x < 0 or y < 0 or x >= w or y >= h:
        return False
    corners = ((r, r), (w - r, r), (r, h - r), (w - r, h - r))
    for i, (cx, cy) in enumerate(corners):
        if ((i in (0, 2) and x < r) or (i in (1, 3) and x >= w - r)) and \
           ((i in (0, 1) and y < r) or (i in (2, 3) and y >= h - r)):
            return (x - cx + 0.5) ** 2 + (y - cy + 0.5) ** 2 <= r * r
    return True


def rounded_texture(name, w, h, r, top, bottom, border, border_alpha=255):
    pix = []
    for y in range(h):
        row = []
        t = y / max(1, h - 1)
        for x in range(w):
            if not inside(x, y, w, h, r):
                row.append((0, 0, 0, 0))
                continue
            edge = not (inside(x - 1, y, w, h, r) and inside(x + 1, y, w, h, r)
                        and inside(x, y - 1, w, h, r) and inside(x, y + 1, w, h, r))
            if edge and border is not None:
                row.append(border + (border_alpha,))
            else:
                hi = 12 if y <= 1 else 0
                row.append(tuple(max(0, min(255, int(top[i] * (1 - t) + bottom[i] * t + hi)))
                                 for i in range(3)) + (255,))
        pix.append(row)
    write_png(name, w, h, pix)


def frame_texture(name, color):
    w = h = 16
    r, inset = 3, 2
    pix = []
    for y in range(h):
        row = []
        for x in range(w):
            outer = inside(x, y, w, h, r)
            inner = inside(x - inset, y - inset, w - 2 * inset, h - 2 * inset, max(1, r - 1))
            row.append(color + (255,) if outer and not inner else (0, 0, 0, 0))
        pix.append(row)
    write_png(name, w, h, pix)


class Skin:
    def __init__(self):
        self.w, self.h = 64, 32
        self.pix = [[(0, 0, 0, 0) for _ in range(self.w)] for _ in range(self.h)]

    def rect(self, x, y, w, h, color, shade=False):
        if len(color) == 3:
            color = color + (255,)
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                c = color
                if shade:
                    if yy == y:
                        c = (min(255, color[0] + 18), min(255, color[1] + 18),
                             min(255, color[2] + 18), color[3])
                    elif yy == y + h - 1:
                        c = (max(0, color[0] - 24), max(0, color[1] - 24),
                             max(0, color[2] - 24), color[3])
                self.pix[yy][xx] = c

    def dot(self, x, y, color):
        if len(color) == 3:
            color = color + (255,)
        self.pix[y][x] = color

    def head(self, color):
        for x, y in ((8, 0), (16, 0), (0, 8), (8, 8), (16, 8), (24, 8)):
            self.rect(x, y, 8, 8, color, shade=True)

    def hat(self, color, top_color=None, stripe=None):
        for x, y in ((40, 0), (48, 0), (32, 8), (48, 8), (56, 8)):
            self.rect(x, y, 8, 8, color, shade=True)
        # Only the top two rows of the front overlap the forehead; the rest
        # of the face must stay visible below the hat brim.
        self.rect(40, 8, 8, 2, color, shade=True)
        if top_color:
            self.rect(40, 0, 8, 8, top_color)
        if stripe:
            self.rect(40, 8, 8, 2, stripe)

    def body(self, color, stripe=None):
        self.rect(20, 20, 8, 12, color, shade=True)
        self.rect(16, 20, 4, 12, color, shade=True)
        self.rect(28, 20, 4, 12, color, shade=True)
        self.rect(32, 20, 8, 12, color, shade=True)
        self.rect(20, 16, 8, 4, color)
        self.rect(28, 16, 8, 4, color)
        if stripe:
            self.rect(20, 27, 8, 2, stripe)
            self.rect(32, 27, 8, 2, stripe)
            self.rect(16, 27, 4, 2, stripe)
            self.rect(28, 27, 4, 2, stripe)

    def legs(self, color, boot=None):
        for x, y in ((4, 20), (0, 20), (8, 20), (12, 20)):
            self.rect(x, y, 4, 12, color, shade=True)
        self.rect(4, 16, 4, 4, color)
        self.rect(8, 16, 4, 4, color)
        if boot:
            for x in (4, 0, 8, 12):
                self.rect(x, 29, 4, 3, boot)

    def arms(self, color, glove=None):
        for x, y in ((44, 20), (40, 20), (48, 20), (52, 20)):
            self.rect(x, y, 4, 12, color, shade=True)
        self.rect(44, 16, 4, 4, color)
        self.rect(48, 16, 4, 4, color)
        if glove:
            for x in (44, 40, 48, 52):
                self.rect(x, 29, 4, 3, glove)

    def face(self, skin, eye, hair=None, visor=None):
        if hair:
            self.rect(8, 8, 8, 2, hair)
            self.rect(24, 8, 8, 2, hair)
        if visor:
            self.rect(8, 10, 8, 2, visor)
            self.dot(10, 10, (255, 255, 255))
            self.dot(13, 10, (255, 255, 255))
        else:
            self.rect(9, 10, 2, 1, eye)
            self.rect(13, 10, 2, 1, eye)
            self.dot(9, 11, eye)
            self.dot(10, 11, eye)
            self.dot(13, 11, eye)
            self.dot(14, 11, eye)
            self.rect(10, 13, 4, 1, (90, 45, 35))

    def save(self, name):
        write_png(name, self.w, self.h, self.pix)


def make_skins():
    # default: blue and white agent bot
    s = Skin()
    s.head((232, 241, 248))
    s.body((58, 123, 213), (242, 201, 76))
    s.legs((44, 62, 80), (30, 42, 56))
    s.arms((45, 95, 168), (232, 241, 248))
    s.face((232, 241, 248), (32, 160, 220), hair=(190, 208, 224), visor=(32, 160, 220))
    s.save("codebot_skin_default.png")

    # robot: silver metal and red sensor
    s = Skin()
    s.head((201, 206, 214))
    s.rect(11, 8, 2, 1, (90, 98, 110))
    s.rect(17, 8, 2, 1, (90, 98, 110))
    s.body((150, 159, 173), (200, 55, 55))
    s.legs((90, 98, 112), (55, 62, 74))
    s.arms((120, 128, 142), (70, 76, 88))
    s.face((201, 206, 214), (220, 45, 45), visor=(60, 65, 75))
    s.hat((90, 98, 112))
    s.rect(40, 4, 8, 4, (200, 55, 55))
    s.save("codebot_skin_robot.png")

    # miner: yellow hardhat and blue overalls
    s = Skin()
    s.head((224, 172, 105))
    s.body((47, 111, 181), (242, 201, 76))
    s.legs((36, 75, 122), (55, 45, 35))
    s.arms((47, 111, 181), (224, 172, 105))
    s.face((224, 172, 105), (55, 42, 32), hair=(90, 62, 42))
    s.hat((242, 201, 76), (255, 224, 102), (230, 130, 30))
    s.save("codebot_skin_miner.png")

    # farmer: straw hat, green shirt and earth tones
    s = Skin()
    s.head((224, 172, 105))
    s.body((78, 125, 58), (201, 162, 39))
    s.legs((107, 79, 42), (75, 55, 32))
    s.arms((78, 125, 58), (224, 172, 105))
    s.face((224, 172, 105), (55, 42, 32), hair=(120, 78, 42))
    s.hat((217, 180, 74), (238, 205, 100), (150, 110, 45))
    s.save("codebot_skin_farmer.png")

    # guard: iron helmet, dark red tunic and steel chest
    s = Skin()
    s.head((224, 172, 105))
    s.body((155, 44, 44), (189, 195, 199))
    s.rect(23, 21, 2, 5, (189, 195, 199))
    s.rect(23, 21, 2, 5, (189, 195, 199))
    s.legs((44, 62, 80), (25, 32, 42))
    s.arms((115, 36, 36), (127, 140, 141))
    s.face((224, 172, 105), (40, 35, 30), hair=(60, 45, 35))
    s.hat((127, 140, 141), (160, 174, 176), (80, 90, 94))
    s.save("codebot_skin_guard.png")

    # builder: orange vest and white hardhat
    s = Skin()
    s.head((224, 184, 140))
    s.body((230, 126, 34), (41, 128, 185))
    s.legs((41, 128, 185), (90, 65, 45))
    s.arms((230, 126, 34), (224, 184, 140))
    s.face((224, 184, 140), (45, 40, 35), hair=(80, 55, 35))
    s.hat((245, 245, 245), (255, 255, 255), (230, 126, 34))
    s.save("codebot_skin_builder.png")

    # explorer: brown hat, khaki jacket and olive trousers
    s = Skin()
    s.head((215, 168, 125))
    s.body((93, 64, 55), (154, 140, 92))
    s.legs((107, 112, 92), (70, 55, 42))
    s.arms((93, 64, 55), (215, 168, 125))
    s.face((215, 168, 125), (50, 40, 32), hair=(70, 48, 32))
    s.hat((123, 75, 42), (153, 98, 55), (78, 50, 30))
    s.save("codebot_skin_explorer.png")


def make_icon():
    w = h = 16
    pix = [[(0, 0, 0, 0) for _ in range(w)] for _ in range(h)]
    def rect(x, y, rw, rh, c):
        for yy in range(y, y + rh):
            for xx in range(x, x + rw):
                if 0 <= xx < w and 0 <= yy < h:
                    pix[yy][xx] = c + (255,)
    rect(3, 1, 10, 7, (232, 241, 248))
    rect(3, 1, 10, 2, (58, 123, 213))
    rect(5, 4, 2, 2, (32, 160, 220))
    rect(9, 4, 2, 2, (32, 160, 220))
    rect(5, 9, 6, 1, (58, 123, 213))
    rect(4, 10, 8, 4, (58, 123, 213))
    rect(6, 11, 4, 1, (242, 201, 76))
    rect(2, 10, 1, 3, (45, 95, 168))
    rect(13, 10, 1, 3, (45, 95, 168))
    rect(5, 14, 2, 1, (44, 62, 80))
    rect(9, 14, 2, 1, (44, 62, 80))
    write_png("codebot_agent.png", w, h, pix)


def main():
    os.makedirs(OUT, exist_ok=True)
    rounded_texture("codebot_bg.png", 16, 16, 3, (36, 42, 54), (28, 32, 42), (64, 76, 96))
    rounded_texture("codebot_panel.png", 16, 16, 3, (48, 55, 70), (39, 45, 58), (78, 91, 115))
    rounded_texture("codebot_block.png", 16, 16, 3, (252, 252, 252), (224, 224, 224), (196, 196, 196))
    rounded_texture("codebot_block_pressed.png", 16, 16, 3, (214, 214, 214), (186, 186, 186), (160, 160, 160))
    frame_texture("codebot_frame_white.png", (255, 255, 255))
    make_skins()
    make_icon()


if __name__ == "__main__":
    main()
