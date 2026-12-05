"""Clean scan image samples for the native editor over its private worker pipe."""

import ctypes
from ctypes import wintypes
from array import array
import io
from itertools import combinations
import math
import struct
import sys
import zlib

from PIL import Image, ImageChops, ImageFilter, ImageMath, ImageOps, ImageStat


READY = b"PCS3"
REQUEST = struct.Struct("<Q7I")
REPLY = struct.Struct("<2I")
UNCHANGED, CHANGED, IMAGE_ERROR = range(3)
GRAY, RGB, BITONAL, JPEG_GRAY, JPEG_RGB = range(1, 6)
DETECT_CORNERS, STRAIGHTEN_PHOTO = 6, 7
SIGNATURE_PREVIEW, SIGNATURE_FRAME, SIGNATURE_AUTOSCAN = 8, 9, 10
ORIGINAL, COLOUR, GREYSCALE, BLACK_WHITE = range(4)
QUAD = struct.Struct("<8d")
CAMERA_IMAGE = struct.Struct("<4I")
PHOTO_RECT = struct.Struct("<4I")
SIGNATURE_PHOTO = struct.Struct("<6I")
EDGE_SHADOWS, DESPECKLE = 1, 2
MAX_PIXELS = 32_000_000
MAX_BYTES = 128 * 1024 * 1024
MAX_ERROR = 1024
MAX_PHOTO_BYTES = 4 * 1024 * 1024
MAX_PHOTO_SIDE = 4096
MAX_PHOTO_PIXELS = 4 * 1024 * 1024
Image.MAX_IMAGE_PIXELS = MAX_PIXELS


def paper_level(histogram, count):
    target = count * 9 // 10
    for value, frequency in enumerate(histogram):
        target -= frequency
        if target < 0:
            return value
    return 255


def lighten_edge_columns(channel):
    width, height = channel.size
    band = width // 5
    if not band:
        return channel
    reach = min(width, band + 3)
    corrections = []
    for start, end, sample_start, sample_end in (
        (0, band, 0, reach),
        (width - band, width, width - reach, width),
    ):
        values = [
            paper_level(channel.crop((x, 0, x + 1, height)).histogram(), height)
            for x in range(sample_start, sample_end)
        ]
        smooth = []
        for index, x in enumerate(range(sample_start, sample_end)):
            radius = min(x, width - 1 - x, 2)
            nearby = sorted(values[max(0, index - radius) : index + radius + 1])
            smooth.append(nearby[len(nearby) // 2])
        paper = max(smooth)
        gains = [paper / max(smooth[x - sample_start], 0.255) for x in range(start, end)]
        gains = [gain if 1.0 < gain <= 3.0 else 1.0 for gain in gains]
        if any(gain > 1.0 for gain in gains):
            corrections.append((start, end, gains))
    for start, end, gains in corrections:
        row = Image.new("F", (band, 1))
        row.putdata(gains)
        for y in range(0, height, 512):
            bottom = min(y + 512, height)
            strip = channel.crop((start, y, end, bottom))
            light = row.resize(strip.size, Image.Resampling.NEAREST)
            result = ImageMath.lambda_eval(
                lambda args: args["convert"](args["source"] * args["gain"] + 0.5, "L"),
                source=strip, gain=light,
            )
            channel.paste(result, (start, y))
    return channel


def remove_edge_shadows(channel):
    lighten_edge_columns(channel)
    rotated = channel.transpose(Image.Transpose.TRANSPOSE)
    return lighten_edge_columns(rotated).transpose(Image.Transpose.TRANSPOSE)


def background_grid(channel, block):
    width, height = channel.size
    columns = (width + block - 1) // block
    rows = (height + block - 1) // block
    samples = []
    for y in range(0, height, block):
        for x in range(0, width, block):
            tile = channel.crop((x, y, min(x + block, width), min(y + block, height)))
            samples.append(paper_level(tile.histogram(), tile.width * tile.height))
    grid = Image.frombytes("L", (columns, rows), bytes(samples))
    grid = ImageChops.lighter(grid, grid.filter(ImageFilter.RankFilter(5, 18)))
    grid = grid.filter(ImageFilter.BoxBlur(1)).filter(ImageFilter.BoxBlur(1))
    # Add one duplicate edge cell for bilinear sampling outside the first/last centre.
    samples = grid.tobytes()
    padded = []
    for y in range(rows):
        row = samples[y * columns : (y + 1) * columns]
        padded.append(row[:1] + row + row[-1:])
    return Image.frombytes("L", (columns + 2, rows + 2), padded[0] + b"".join(padded) + padded[-1]).convert("F")


def remove_background(channel, level):
    width, height = channel.size
    block = min(128, max(8, min(width, height) // 16))
    grid = background_grid(channel, block)
    strength = level / 100
    flatten = min(1, 2 * strength)
    black = 255 * 0.30 * strength
    white = 255 * (1 - 0.12 * strength)
    stretch = 255 / (white - black)

    def flatten_band(operands):
        original = operands["float"](operands["original"])
        paper = operands["max"](operands["paper"], 12.75)
        if flatten == 1:
            # Pixels brighter than paper already saturate in the final conversion.
            adjusted = original / paper * (255.0 * stretch)
        else:
            even = operands["min"](original / paper * 255.0, 255.0)
            adjusted = (original + (even - original) * flatten) * stretch
        return operands["convert"](adjusted + (0.5 - black * stretch), "L")

    # Float intermediates are bounded to a strip of pixels, even for a large scan.
    step = max(1, min(256, 524_288 // width))
    for y in range(0, height, step):
        bottom = min(y + step, height)
        paper = grid.transform(
            (width, bottom - y),
            Image.Transform.AFFINE,
            (1 / block, 0, 1, 0, 1 / block, 1 + y / block),
            resample=Image.Resampling.BILINEAR,
        )
        strip = channel.crop((0, y, width, bottom))
        channel.paste(ImageMath.lambda_eval(flatten_band, original=strip, paper=paper), (0, y))
    return channel


def remove_specks(image):
    luma = image if image.mode == "L" else image.convert("L")
    dark = luma.point([int(i < 128) for i in range(256)])
    padded = ImageOps.expand(dark, 1, 0)
    adjacent = ImageFilter.Kernel((3, 3), (1, 1, 1, 1, 0, 1, 1, 1, 1), scale=1)
    counts = padded.filter(adjacent).crop((1, 1, image.width + 1, image.height + 1))
    dark = dark.point([0] + [255] * 255)
    sparse = counts.point([255, 255] + [0] * 254)
    fill = ImageChops.multiply(dark, sparse)
    white = (255, 255, 255) if image.mode == "RGB" else 255
    image.paste(white, mask=fill)


def enhance(data, width, height, kind, level, flags):
    if not (1 < width <= 32768 and 1 < height <= 32768 and width * height <= MAX_PIXELS):
        raise ValueError("the image exceeds the sample limit")
    if level > 100 or flags & ~3 or kind not in (GRAY, RGB, BITONAL, JPEG_GRAY, JPEG_RGB):
        raise ValueError("invalid scan cleanup settings or sample format")
    jpeg = kind in (JPEG_GRAY, JPEG_RGB)
    mode = "RGB" if kind in (RGB, JPEG_RGB) else "L"
    if jpeg:
        with Image.open(io.BytesIO(data), formats=("JPEG",)) as decoded:
            if decoded.size != (width, height) or decoded.mode != mode:
                raise ValueError("the JPEG dimensions or color space do not match the PDF image")
            image = decoded.copy()
    else:
        size = ((width + 7) // 8) * height if kind == BITONAL else width * height * len(mode)
        if len(data) != size:
            raise ValueError("the decoded samples do not match the PDF image dimensions")
        image = Image.frombytes("1" if kind == BITONAL else mode, (width, height), data)
        if kind == BITONAL:
            image = image.convert("L")
            level = 0
            flags &= DESPECKLE
    original = image.tobytes()
    if level or flags & EDGE_SHADOWS:
        channels = []
        for channel in image.split():
            if flags & EDGE_SHADOWS:
                channel = remove_edge_shadows(channel)
            if level:
                channel = remove_background(channel, level)
            channels.append(channel)
        image = Image.merge(mode, channels)
    if flags & DESPECKLE:
        remove_specks(image)
    if image.tobytes() == original:
        return None
    if jpeg:
        output = io.BytesIO()
        image.save(output, "JPEG", quality=90)
        return output.getvalue()
    if kind == BITONAL:
        image = image.convert("1", dither=Image.Dither.NONE)
    return zlib.compress(image.tobytes(), 6)


def ordered_corners(points):
    if not all(math.isfinite(x) and math.isfinite(y) for x, y in points):
        raise ValueError("the corners are out of range")
    cx = sum(x for x, _ in points) / 4
    cy = sum(y for _, y in points) / 4
    ring = sorted(points, key=lambda p: math.atan2(p[1] - cy, p[0] - cx))
    span = max(x for x, _ in ring) - min(x for x, _ in ring)
    rise = max(y for _, y in ring) - min(y for _, y in ring)
    turns = [(b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
             for a, b, c in zip(ring, ring[1:] + ring[:1], ring[2:] + ring[:2])]
    largest = max(span, rise) ** 2
    if min(turns) <= largest * 1e-9 or sum(turns) <= largest * 2e-6:
        raise ValueError("the four corners must form a convex quadrilateral")

    def corner_score(i):
        tl, tr, bl = ring[i], ring[(i + 1) % 4], ring[i - 1]
        return (tl[0] + bl[0]) / span + (tl[1] + tr[1]) / rise

    top_left = min(range(4), key=corner_score)
    return ring[top_left:] + ring[:top_left]


def edge_lines(image):
    # Work on downsampled luminance. Keeping the Sobel response signed gives
    # each vote a direction and suppresses lines through unrelated edges.
    gray = image.convert("L")
    gray.thumbnail((360, 360), Image.Resampling.BOX)
    gray = gray.filter(ImageFilter.GaussianBlur(0.9))
    w, h = gray.size
    gx = gray.filter(ImageFilter.Kernel((3, 3), (-1, 0, 1, -2, 0, 2, -1, 0, 1), 8, 128)).tobytes()
    gy = gray.filter(ImageFilter.Kernel((3, 3), (1, 2, 1, 0, 0, 0, -1, -2, -1), 8, 128)).tobytes()
    strengths = [math.hypot(x - 128, y - 128) for x, y in zip(gx, gy)]
    threshold = max(3.0, sorted(strengths)[w * h * 98 // 100] / 4)
    directions = bytearray([255]) * (w * h)
    trig = [(math.cos(math.radians(a)), math.sin(math.radians(a))) for a in range(180)]
    votes = {}
    for y in range(2, h - 2):
        for x in range(2, w - 2):
            i = y * w + x
            strength = strengths[i]
            if strength < threshold:
                continue
            dx, dy = gx[i] - 128, gy[i] - 128
            step = round(dx / strength) + round(dy / strength) * w
            if strength < max(strengths[i - step], strengths[i + step]):
                continue
            angle = round(math.degrees(math.atan2(dy, dx))) % 180
            directions[i] = angle
            for t in range(angle - 6, angle + 7):
                t %= 180
                cos, sin = trig[t]
                key = t, round(x * cos + y * sin)
                votes[key] = votes.get(key, 0) + strength
    lines = []
    minimum = max(votes.values(), default=0) * 0.08
    for (angle, rho), weight in sorted(votes.items(), key=lambda pair: -pair[1]):
        if weight < minimum or len(lines) == 24:
            break
        if any((abs(angle - t) <= 6 and abs(rho - r) <= 6)
               or (abs(angle - t) >= 174 and abs(rho + r) <= 6) for t, r in lines):
            continue
        lines.append((angle, rho))
    return w, h, directions, trig, lines


def detect_corners(image):
    if min(image.size) < 16:
        return None
    w, h, directions, trig, lines = edge_lines(image)

    def crossing(a, b):
        c1, s1, r1 = a
        c2, s2, r2 = b
        det = c1 * s2 - s1 * c2
        if abs(det) < 0.1:
            return None
        return (r1 * s2 - r2 * s1) / det, (c1 * r2 - c2 * r1) / det

    def intersection(a, b):
        return crossing((*trig[a[0]], a[1]), (*trig[b[0]], b[1]))

    def edge_samples(a, b):
        dx, dy = b[0] - a[0], b[1] - a[1]
        length = math.hypot(dx, dy)
        nx, ny = -dy / length, dx / length
        angle = math.degrees(math.atan2(ny, nx)) % 180
        count = min(90, max(8, int(length / 2)))
        samples = []
        for i in range(count):
            t = 0.05 + 0.9 * (i + 0.5) / count
            x, y = a[0] + dx * t, a[1] + dy * t
            for offset in (0, 1, -1, 2, -2):
                px, py = round(x + nx * offset), round(y + ny * offset)
                if 0 <= px < w and 0 <= py < h:
                    direction = directions[py * w + px]
                    if direction != 255 and abs((direction - angle + 90) % 180 - 90) <= 22:
                        samples.append((px, py))
                        break
        return samples, count

    def refine(corners):
        fitted = []
        for a, b in zip(corners, corners[1:] + corners[:1]):
            samples, _ = edge_samples(a, b)
            if len(samples) < 6:
                return corners
            mean_x = sum(x for x, _ in samples) / len(samples)
            mean_y = sum(y for _, y in samples) / len(samples)
            centered = [(x - mean_x, y - mean_y) for x, y in samples]
            angle = math.atan2(2 * sum(x * y for x, y in centered),
                               sum(x * x - y * y for x, y in centered)) / 2
            nx, ny = -math.sin(angle), math.cos(angle)
            fitted.append((nx, ny, nx * mean_x + ny * mean_y))
        refined = [crossing(first, last) for first, last in zip(fitted[-1:] + fitted[:-1], fitted)]
        if any(p is None for p in refined):
            return corners
        try:
            return ordered_corners(refined)
        except ValueError:
            return corners

    horizontal = [line for line in lines if 45 <= line[0] <= 135]
    vertical = [line for line in lines if line not in horizontal]
    best, score = None, 0
    for first, last in combinations(horizontal, 2):
        for left, right in combinations(vertical, 2):
            corners = [intersection(first, left), intersection(first, right),
                       intersection(last, right), intersection(last, left)]
            if any(p is None or not (-0.02 * w <= p[0] <= 1.02 * w and -0.02 * h <= p[1] <= 1.02 * h)
                   for p in corners):
                continue
            try:
                corners = ordered_corners(corners)
            except ValueError:
                continue
            sides = tuple(zip(corners, corners[1:] + corners[:1]))
            area = sum(a[0] * b[1] - a[1] * b[0] for a, b in sides) / 2
            if area <= max(w * h * 0.12, score):
                continue
            support = []
            for a, b in sides:
                samples, count = edge_samples(a, b)
                amount = len(samples) / count
                if amount < 0.55:
                    break
                support.append(amount)
            if len(support) == 4 and (value := area * (sum(support) / 4) ** 2) > score:
                best, score = corners, value
    if best is None:
        return None
    return [coordinate for x, y in refine(best)
            for coordinate in ((x + 0.5) * image.width / w, (y + 0.5) * image.height / h)]


def straighten_photo(image, quad, level, look):
    if not (0 <= level <= 100 and look in (ORIGINAL, COLOUR, GREYSCALE, BLACK_WHITE)):
        raise ValueError("invalid camera cleanup settings")
    a, b, c, d = ordered_corners(quad)
    width = max(math.dist(a, b), math.dist(d, c))
    height = max(math.dist(a, d), math.dist(b, c))
    scale = min(1, math.sqrt(MAX_PIXELS / (width * height)), 32768 / max(width, height))
    w, h = max(1, int(width * scale)), max(1, int(height * scale))
    # Inverse homography maps Pillow's output coordinates into the photo.
    dx1, dx2, dx3 = b[0] - c[0], d[0] - c[0], a[0] - b[0] + c[0] - d[0]
    dy1, dy2, dy3 = b[1] - c[1], d[1] - c[1], a[1] - b[1] + c[1] - d[1]
    det = dx1 * dy2 - dx2 * dy1
    if abs(det) < 0.001:
        raise ValueError("the four corners must enclose an area")
    g = (dx3 * dy2 - dx2 * dy3) / det
    k = (dx1 * dy3 - dx3 * dy1) / det
    coeff = (((1 + g) * b[0] - a[0]) / w, ((1 + k) * d[0] - a[0]) / h, a[0],
             ((1 + g) * b[1] - a[1]) / w, ((1 + k) * d[1] - a[1]) / h, a[1], g / w, k / h)
    result = image.transform((w, h), Image.Transform.PERSPECTIVE, coeff,
                             Image.Resampling.BILINEAR, fillcolor=(255, 255, 255))
    strength = 50 if look == BLACK_WHITE else level
    if strength and look != ORIGINAL:
        result = Image.merge("RGB", [remove_background(channel, strength) for channel in result.split()])
    if look in (COLOUR, GREYSCALE) and level >= 60:
        remove_specks(result)
    if look in (GREYSCALE, BLACK_WHITE):
        result = result.convert("L")
    if look == BLACK_WHITE:
        limit = 255 * (0.45 + level * 0.004)
        result = result.point([0 if value < limit else 255 for value in range(256)])
        remove_specks(result)
        return CAMERA_IMAGE.pack(w, h, 1, 1) + zlib.compress(result.convert("1", dither=Image.Dither.NONE).tobytes())
    output = io.BytesIO()
    result.save(output, "JPEG", quality=90)
    return CAMERA_IMAGE.pack(w, h, 8, len(result.getbands())) + output.getvalue()


def camera(data, width, height, kind, level, look):
    header = QUAD.size if kind == STRAIGHTEN_PHOTO else 0
    if not (1 < width <= 32768 and 1 < height <= 32768 and width * height <= MAX_PIXELS):
        raise ValueError("the camera image exceeds the sample limit")
    if len(data) != header + width * height * 4:
        raise ValueError("the camera pixels do not match the page dimensions")
    image = Image.frombytes("RGB", (width, height), memoryview(data)[header:], "raw", "BGRX")
    if kind == DETECT_CORNERS:
        corners = detect_corners(image)
        return QUAD.pack(*corners) if corners is not None else None
    coords = QUAD.unpack_from(data)
    if any(abs(value) > max(width, height) * 4 for value in coords):
        raise ValueError("the corners are out of range")
    return straighten_photo(image, tuple(zip(coords[::2], coords[1::2])), level, look)


def load_signature_photo(data):
    if not 0 < len(data) <= MAX_PHOTO_BYTES:
        raise ValueError("choose a PNG or JPEG photo up to 4 MiB")
    with Image.open(io.BytesIO(data), formats=("PNG", "JPEG")) as source:
        if max(source.size) > 8192 or source.width * source.height > MAX_PIXELS:
            raise ValueError("choose a photo at most 8192 pixels per side and 32 megapixels")
        scale = min(1, MAX_PHOTO_SIDE / max(source.size), math.sqrt(MAX_PHOTO_PIXELS / (source.width * source.height)))
        if scale < 1:
            source.thumbnail(tuple(max(1, int(v * scale)) for v in source.size), Image.Resampling.BILINEAR)
        oriented = ImageOps.exif_transpose(source).convert("RGBA")
    white = Image.new("RGB", oriented.size, "white")
    white.paste(oriented, mask=oriented.getchannel("A"))
    return white


def signature_darkness(image, radius):
    gray = image.convert("L")
    # A closing estimates the paper behind pen marks. Do the expensive rank filters
    # on a smaller image while preserving illumination changes and table edges.
    scale = max(1, radius / 4)
    proxy = gray.resize((max(1, round(gray.width / scale)), max(1, round(gray.height / scale))),
                        Image.Resampling.BOX)
    proxy = ImageChops.darker(proxy, proxy.filter(ImageFilter.BoxBlur(1)))
    paper = proxy.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.MinFilter(9)).filter(ImageFilter.BoxBlur(1))
    brightest = paper.filter(ImageFilter.MaxFilter(9)).resize(gray.size, Image.Resampling.BILINEAR)
    darkest = paper.filter(ImageFilter.MinFilter(9)).resize(gray.size, Image.Resampling.BILINEAR)
    paper = paper.resize(gray.size, Image.Resampling.BILINEAR)
    darkness = Image.new("L", gray.size)

    def relative(args):
        actual = args["float"](args["actual"])
        base = args["max"](args["paper"], 1)
        shadow_edge = args["dark"] < args["bright"] * 0.45
        return args["convert"](args["max"]((base - actual) * 255 / base, 0) * (1 - shadow_edge), "L")

    strip = max(1, 262144 // gray.width)
    for y in range(0, gray.height, strip):
        box = (0, y, gray.width, min(gray.height, y + strip))
        field = ImageMath.lambda_eval(relative, actual=gray.crop(box), paper=paper.crop(box),
                                      dark=darkest.crop(box), bright=brightest.crop(box))
        darkness.paste(field, (0, y))
    return darkness


def signature_alpha(image, sensitivity, radius, exclude_border=False):
    darkness = signature_darkness(image, radius)
    w, h = darkness.size
    strengths = darkness.tobytes()
    strong = 100 - sensitivity * 0.88
    weak = strong / 2
    allowed = bytearray(darkness.point([int(i >= weak) for i in range(256)]).tobytes())
    opacity = [round(255 * k * k * (3 - 2 * k)) for k in (min(1, max(0, (i - weak) / weak)) for i in range(256))]
    alpha = bytearray(w * h)
    minimum = max(6, round(w * h * 0.00002))
    for start, active in enumerate(allowed):
        if not active:
            continue
        allowed[start] = 0
        members = array("I", [start])
        strong_pixels, touches = 0, False
        for point in members:
            x, y = point % w, point // w
            if strengths[point] >= strong:
                strong_pixels += 1
            if x == 0 or y == 0 or x + 1 == w or y + 1 == h:
                touches = True
            for ny in range(max(0, y - 1), min(h, y + 2)):
                for nx in range(max(0, x - 1), min(w, x + 2)):
                    address = ny * w + nx
                    if allowed[address]:
                        allowed[address] = 0
                        members.append(address)
        if strong_pixels >= minimum and not (exclude_border and touches):
            for point in members:
                alpha[point] = opacity[strengths[point]]
    return Image.frombytes("L", (w, h), bytes(alpha))


def signature_frame(photo):
    proxy = photo.copy()
    proxy.thumbnail((900, 900), Image.Resampling.BILINEAR)
    alpha = signature_alpha(proxy, 70, max(4, round(max(proxy.size) * 0.012)), exclude_border=True)
    bounds = alpha.point([0] * 128 + [255] * 128).getbbox()
    w, h = photo.size
    if bounds is None:
        return photo, (w // 7, h * 7 // 20, w * 6 // 7, h * 13 // 20)
    x0, y0, x1, y1 = (round(value * size / small) for value, size, small in
                      zip(bounds, (w, h, w, h), proxy.size * 2))
    pad = max(8, round(max(w, h) * 0.035))
    box = max(0, x0 - pad), max(0, y0 - pad), min(w, x1 + pad), min(h, y1 + pad)
    if y1 - y0 > 2 * (x1 - x0):
        x0, y0, x1, y1 = box
        return photo.transpose(Image.Transpose.ROTATE_90), (y0, w - x1, y1, w - x0)
    return photo, box


def scan_signature_frame(photo, box, sensitivity):
    if not 0 <= sensitivity <= 100:
        raise ValueError("ink sensitivity must be from 0 to 100")
    x0, y0, x1, y1 = box
    if not (0 <= x0 < x1 <= photo.width and 0 <= y0 < y1 <= photo.height):
        raise ValueError("the signature frame is outside the photo")
    region = photo.crop(box)
    region.thumbnail((2400, 2400), Image.Resampling.BILINEAR)
    radius = max(4, round(max(photo.size) * 0.012 * region.width / (x1 - x0)))
    alpha = signature_alpha(region, sensitivity, radius)
    solid = alpha.point([0] * 128 + [255] * 128)
    bounds = solid.getbbox()
    if bounds is None:
        raise ValueError("no signature was found in the frame; adjust it or raise the ink sensitivity")
    x0, y0, x1, y1 = bounds
    inner = (max(0, x0 - 8), max(0, y0 - 8), min(region.width, x1 + 8), min(region.height, y1 + 8))
    color = tuple(round(c) for c in ImageStat.Stat(region, solid).mean)
    result = Image.new("RGBA", (inner[2] - inner[0], inner[3] - inner[1]), (*color, 0))
    result.putalpha(alpha.crop(inner))
    result.thumbnail((1280, 1280), Image.Resampling.LANCZOS)
    png = io.BytesIO()
    result.save(png, "PNG", compress_level=4)
    return png.getvalue()


def scan_signature_photo(data, sensitivity):
    photo, box = signature_frame(load_signature_photo(data))
    return scan_signature_frame(photo, box, sensitivity)


def signature(data, width, height, kind, level):
    if kind == SIGNATURE_AUTOSCAN:
        return scan_signature_photo(data, level)
    if kind == SIGNATURE_PREVIEW:
        photo, box = signature_frame(load_signature_photo(data))
        return SIGNATURE_PHOTO.pack(*photo.size, *box) + photo.tobytes("raw", "BGRX")
    if not (0 < width <= MAX_PHOTO_SIDE and 0 < height <= MAX_PHOTO_SIDE and width * height <= MAX_PHOTO_PIXELS):
        raise ValueError("the photo is outside the signature image limits")
    if len(data) != PHOTO_RECT.size + width * height * 4:
        raise ValueError("the photo pixels do not match the supplied size")
    frame = PHOTO_RECT.unpack_from(data)
    photo = Image.frombytes("RGB", (width, height), memoryview(data)[PHOTO_RECT.size:], "raw", "BGRX")
    return scan_signature_frame(photo, frame, level)


def run():
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.MapViewOfFile.argtypes = (wintypes.HANDLE, wintypes.DWORD, wintypes.DWORD, wintypes.DWORD, ctypes.c_size_t)
    kernel.MapViewOfFile.restype = ctypes.c_void_p
    kernel.UnmapViewOfFile.argtypes = (ctypes.c_void_p,)
    kernel.UnmapViewOfFile.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    kernel.CloseHandle.restype = wintypes.BOOL

    source, reply = sys.stdin.buffer, sys.stdout.buffer
    reply.write(READY)
    reply.flush()
    while request := source.read(REQUEST.size):
        if len(request) != REQUEST.size:
            return 2
        mapping, capacity, length, w, h, kind, level, flags = REQUEST.unpack(request)
        address = None
        try:
            if not 0 < length <= capacity <= MAX_BYTES:
                raise ValueError("invalid scan worker buffer length")
            address = kernel.MapViewOfFile(mapping, 0x0002, 0, 0, capacity)
            if not address:
                raise ctypes.WinError(ctypes.get_last_error())
            data = ctypes.string_at(address, length)
            if kind in (DETECT_CORNERS, STRAIGHTEN_PHOTO):
                clean = camera(data, w, h, kind, level, flags)
            elif kind in (SIGNATURE_PREVIEW, SIGNATURE_FRAME, SIGNATURE_AUTOSCAN):
                clean = signature(data, w, h, kind, level)
            else:
                clean = enhance(data, w, h, kind, level, flags)
            if clean is None:
                reply.write(REPLY.pack(UNCHANGED, 0))
            else:
                if len(clean) > capacity:
                    raise ValueError("the cleaned image exceeds the output limit")
                ctypes.memmove(address, clean, len(clean))
                reply.write(REPLY.pack(CHANGED, len(clean)))
        except (ValueError, OSError, Image.DecompressionBombError) as problem:
            message = str(problem).encode("utf-8")[:MAX_ERROR]
            reply.write(REPLY.pack(IMAGE_ERROR, len(message)))
            reply.write(message)
        finally:
            if address:
                kernel.UnmapViewOfFile(address)
            kernel.CloseHandle(mapping)
        reply.flush()
    return 0


if __name__ == "__main__":
    sys.exit(run())
