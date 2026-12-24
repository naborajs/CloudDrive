#!/usr/bin/env python3
"""
Pure-Python ISO/IEC 18004 QR Code Generator (Byte Mode, ECC Level M, Versions 1-20).
Zero external dependencies beyond Pillow (optional for PNG output; raw matrix always available).
Used by NS Cloud Drive Desktop to render real scannable QR codes offline.
"""

from __future__ import annotations

from typing import List, Tuple

# GF(256) with primitive polynomial 0x11d
_EXP = [0] * 512
_LOG = [0] * 256
_x = 1
for _i in range(255):
    _EXP[_i] = _x
    _LOG[_x] = _i
    _x <<= 1
    if _x & 0x100:
        _x ^= 0x11D
for _i in range(255, 512):
    _EXP[_i] = _EXP[_i - 255]


def _gf_mul(a: int, b: int) -> int:
    if a == 0 or b == 0:
        return 0
    return _EXP[_LOG[a] + _LOG[b]]


def _rs_gen_poly(degree: int) -> List[int]:
    g = [1]
    for i in range(degree):
        ng = [0] * (len(g) + 1)
        root = _EXP[i]
        for j, coef in enumerate(g):
            ng[j] ^= coef
            ng[j + 1] ^= _gf_mul(coef, root)
        g = ng
    return g


def _rs_encode(data: List[int], ec_len: int) -> List[int]:
    gen = _rs_gen_poly(ec_len)
    rem = [0] * ec_len
    for byte in data:
        factor = byte ^ rem[0]
        rem = rem[1:] + [0]
        if factor != 0:
            for j in range(ec_len):
                rem[j] ^= _gf_mul(gen[j + 1], factor)
    return rem


# Version specs for ECC Level M: (total_codewords, ec_per_block, g1_blocks, g1_data, g2_blocks, g2_data, align_centers)
_VERSION_SPECS_M = {
    1: (26, 10, 1, 16, 0, 0, []),
    2: (44, 16, 1, 28, 0, 0, [6, 18]),
    3: (70, 26, 1, 44, 0, 0, [6, 22]),
    4: (100, 18, 2, 32, 0, 0, [6, 26]),
    5: (134, 24, 2, 43, 0, 0, [6, 30]),
    6: (172, 16, 4, 27, 0, 0, [6, 34]),
    7: (196, 18, 4, 31, 0, 0, [6, 22, 38]),
    8: (242, 22, 2, 38, 2, 39, [6, 24, 42]),
    9: (292, 22, 3, 36, 2, 37, [6, 26, 46]),
    10: (346, 26, 4, 43, 1, 44, [6, 28, 50]),
    11: (404, 30, 1, 50, 4, 51, [6, 30, 54]),
    12: (466, 22, 6, 36, 2, 37, [6, 32, 58]),
    13: (532, 22, 8, 37, 1, 38, [6, 34, 62]),
    14: (581, 24, 4, 40, 5, 41, [6, 26, 46, 66]),
    15: (655, 24, 5, 41, 5, 42, [6, 26, 48, 70]),
    16: (733, 28, 7, 45, 3, 46, [6, 26, 50, 74]),
    17: (815, 28, 10, 46, 1, 47, [6, 30, 54, 78]),
    18: (901, 26, 9, 43, 4, 44, [6, 30, 56, 82]),
    19: (991, 26, 3, 44, 11, 45, [6, 30, 58, 86]),
    20: (1085, 26, 3, 41, 13, 42, [6, 34, 62, 90]),
}

_FORMAT_INFO_BCH_GEN = 0x537
_FORMAT_INFO_MASK = 0x5412
_VERSION_INFO_BCH_GEN = 0x1F25


def _bch_format_bits(ec_bits: int, mask_id: int) -> int:
    data = (ec_bits << 3) | mask_id
    d = data << 10
    while d.bit_length() >= 11:
        d ^= _FORMAT_INFO_BCH_GEN << (d.bit_length() - 11)
    return ((data << 10) | d) ^ _FORMAT_INFO_MASK


def _bch_version_bits(version: int) -> int:
    d = version << 12
    while d.bit_length() >= 13:
        d ^= _VERSION_INFO_BCH_GEN << (d.bit_length() - 13)
    return (version << 12) | d


def _select_version(payload_len: int) -> int:
    for ver in sorted(_VERSION_SPECS_M):
        _, _, g1b, g1d, g2b, g2d, _ = _VERSION_SPECS_M[ver]
        data_cw = g1b * g1d + g2b * g2d
        count_bits = 8 if ver < 10 else 16
        # 4 mode bits + count_bits + 8 * payload_len <= 8 * data_cw
        if 4 + count_bits + 8 * payload_len <= 8 * data_cw:
            return ver
    raise ValueError(f"QR payload too large ({payload_len} bytes)")


def _build_codewords(payload: bytes, ver: int) -> List[int]:
    _, ec_len, g1b, g1d, g2b, g2d, _ = _VERSION_SPECS_M[ver]
    data_cw = g1b * g1d + g2b * g2d
    count_bits = 8 if ver < 10 else 16

    bits: List[int] = []

    def push_bits(val: int, width: int) -> None:
        for i in range(width - 1, -1, -1):
            bits.append((val >> i) & 1)

    push_bits(0b0100, 4)  # Byte mode
    push_bits(len(payload), count_bits)
    for b in payload:
        push_bits(b, 8)
    # Terminator
    rem = data_cw * 8 - len(bits)
    push_bits(0, min(4, rem))
    # Byte align
    if len(bits) % 8 != 0:
        push_bits(0, 8 - (len(bits) % 8))

    data_bytes = []
    for i in range(0, len(bits), 8):
        val = 0
        for j in range(8):
            val = (val << 1) | bits[i + j]
        data_bytes.append(val)

    pad_cycle = [0xEC, 0x11]
    idx = 0
    while len(data_bytes) < data_cw:
        data_bytes.append(pad_cycle[idx % 2])
        idx += 1

    # Split into blocks and generate RS ECC
    blocks: List[Tuple[List[int], List[int]]] = []
    pos = 0
    for _ in range(g1b):
        blk = data_bytes[pos:pos + g1d]
        pos += g1d
        blocks.append((blk, _rs_encode(blk, ec_len)))
    for _ in range(g2b):
        blk = data_bytes[pos:pos + g2d]
        pos += g2d
        blocks.append((blk, _rs_encode(blk, ec_len)))

    out: List[int] = []
    max_d = max(len(b[0]) for b in blocks)
    for i in range(max_d):
        for blk, _ in blocks:
            if i < len(blk):
                out.append(blk[i])
    for i in range(ec_len):
        for _, ec in blocks:
            out.append(ec[i])
    return out


def _mask_bit(mask_id: int, r: int, c: int) -> bool:
    if mask_id == 0:
        return (r + c) % 2 == 0
    if mask_id == 1:
        return r % 2 == 0
    if mask_id == 2:
        return c % 3 == 0
    if mask_id == 3:
        return (r + c) % 3 == 0
    if mask_id == 4:
        return ((r // 2) + (c // 3)) % 2 == 0
    if mask_id == 5:
        return ((r * c) % 2) + ((r * c) % 3) == 0
    if mask_id == 6:
        return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
    return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0


def _penalty(mat: List[List[bool]]) -> int:
    n = len(mat)
    score = 0
    # Rule 1: runs of same color
    for r in range(n):
        run = 1
        for c in range(1, n):
            if mat[r][c] == mat[r][c - 1]:
                run += 1
            else:
                if run >= 5:
                    score += run - 2
                run = 1
        if run >= 5:
            score += run - 2
    for c in range(n):
        run = 1
        for r in range(1, n):
            if mat[r][c] == mat[r - 1][c]:
                run += 1
            else:
                if run >= 5:
                    score += run - 2
                run = 1
        if run >= 5:
            score += run - 2
    # Rule 2: 2x2 blocks
    for r in range(n - 1):
        for c in range(n - 1):
            v = mat[r][c]
            if mat[r][c + 1] == v and mat[r + 1][c] == v and mat[r + 1][c + 1] == v:
                score += 3
    # Rule 4: dark ratio balance
    dark = sum(1 for row in mat for v in row if v)
    pct = (dark * 100) / (n * n)
    score += int(abs(pct - 50) // 5) * 10
    return score


def encode_qr_matrix(text: str) -> List[List[bool]]:
    payload = text.encode("utf-8")
    ver = _select_version(len(payload))
    size = ver * 4 + 17
    align = _VERSION_SPECS_M[ver][6]
    codewords = _build_codewords(payload, ver)

    base = [[False] * size for _ in range(size)]
    func = [[False] * size for _ in range(size)]

    def set_fn(r: int, c: int, val: bool) -> None:
        if 0 <= r < size and 0 <= c < size:
            base[r][c] = val
            func[r][c] = True

    def place_finder(top: int, left: int) -> None:
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                r, c = top + dr, left + dc
                if not (0 <= r < size and 0 <= c < size):
                    continue
                if 0 <= dr <= 6 and 0 <= dc <= 6:
                    dark = dr in (0, 6) or dc in (0, 6) or (2 <= dr <= 4 and 2 <= dc <= 4)
                else:
                    dark = False
                set_fn(r, c, dark)

    place_finder(0, 0)
    place_finder(0, size - 7)
    place_finder(size - 7, 0)

    # Timing patterns
    for i in range(8, size - 8):
        set_fn(6, i, i % 2 == 0)
        set_fn(i, 6, i % 2 == 0)

    # Alignment patterns (skip only the 3 finder corners, never row/col 6 timing overlap)
    n_al = len(align)
    for ri, r in enumerate(align):
        for ci, c in enumerate(align):
            if (ri == 0 and ci == 0) or (ri == 0 and ci == n_al - 1) or (ri == n_al - 1 and ci == 0):
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    dark = max(abs(dr), abs(dc)) in (0, 2)
                    set_fn(r + dr, c + dc, dark)

    # Reserve format info + dark module
    for i in range(9):
        if i != 6:
            set_fn(8, i, False)
            set_fn(i, 8, False)
    for i in range(8):
        set_fn(8, size - 1 - i, False)
        set_fn(size - 1 - i, 8, False)
    set_fn(size - 8, 8, True)

    # Reserve & write version info (>= 7)
    if ver >= 7:
        vbits = _bch_version_bits(ver)
        for i in range(18):
            bit = ((vbits >> i) & 1) == 1
            a = size - 11 + (i % 3)
            b = i // 3
            set_fn(a, b, bit)
            set_fn(b, a, bit)

    # Place data bits in upward/downward zig-zag columns
    bits: List[bool] = []
    for cw in codewords:
        for i in range(7, -1, -1):
            bits.append(((cw >> i) & 1) == 1)

    bit_idx = 0
    upward = True
    col = size - 1
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if upward else range(size)
        for r in rows:
            for dc in (0, -1):
                c = col + dc
                if not func[r][c]:
                    if bit_idx < len(bits):
                        base[r][c] = bits[bit_idx]
                        bit_idx += 1
        upward = not upward
        col -= 2

    # Evaluate masks 0..7 and choose lowest penalty
    best_mat = None
    best_score = 10**9
    for mask_id in range(8):
        mat = [row[:] for row in base]
        for r in range(size):
            for c in range(size):
                if not func[r][c] and _mask_bit(mask_id, r, c):
                    mat[r][c] = not mat[r][c]
        # Format bits for ECC M (00)
        fbits = _bch_format_bits(0b00, mask_id)
        for i in range(15):
            bit = ((fbits >> i) & 1) == 1
            # Copy 1 around top-left finder
            if i < 6:
                mat[i][8] = bit
            elif i < 8:
                mat[i + 1][8] = bit
            elif i == 8:
                mat[8][7] = bit
            else:
                mat[8][14 - i] = bit
            # Copy 2 around bottom-left & top-right
            if i < 8:
                mat[8][size - 1 - i] = bit
            else:
                mat[size - 15 + i][8] = bit
        mat[size - 8][8] = True
        sc = _penalty(mat)
        if sc < best_score:
            best_score = sc
            best_mat = mat

    return best_mat if best_mat is not None else base


def save_qr_png(text: str, out_path: str, scale: int = 8, border: int = 4) -> str:
    from PIL import Image, ImageDraw

    mat = encode_qr_matrix(text)
    n = len(mat)
    px = (n + border * 2) * scale
    img = Image.new("RGB", (px, px), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    for r in range(n):
        for c in range(n):
            if mat[r][c]:
                x0 = (c + border) * scale
                y0 = (r + border) * scale
                draw.rectangle((x0, y0, x0 + scale - 1, y0 + scale - 1), fill=(0, 0, 0))
    img.save(out_path, "PNG")
    return out_path


if __name__ == "__main__":
    import sys

    if len(sys.argv) == 4 and sys.argv[1] == "--in-file":
        with open(sys.argv[2], "r", encoding="utf-8") as _f:
            _text = _f.read()
        save_qr_png(_text, sys.argv[3])
    elif len(sys.argv) == 3:
        save_qr_png(sys.argv[1], sys.argv[2])
    else:
        raise SystemExit("Usage: qr_encoder.py [--in-file <payload.json> | <text>] <out.png>")
