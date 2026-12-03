"""Clean scan image samples for the native editor over its private worker pipe."""

import ctypes
from ctypes import wintypes
import io
import struct
import sys
import zlib

from PIL import Image, ImageChops, ImageFilter, ImageMath, ImageOps


READY = b"PCS1"
REQUEST = struct.Struct("<Q7I")
REPLY = struct.Struct("<2I")
UNCHANGED, CHANGED, IMAGE_ERROR = range(3)
GRAY, RGB, BITONAL, JPEG_GRAY, JPEG_RGB = range(1, 6)
EDGE_SHADOWS, DESPECKLE = 1, 2
MAX_PIXELS = 32_000_000
MAX_BYTES = 128 * 1024 * 1024
MAX_ERROR = 1024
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
            clean = enhance(ctypes.string_at(address, length), w, h, kind, level, flags)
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
