import struct

def generate_bmp(filename, width, height, bpp):
    pixels = bytearray(width * height * (bpp // 8))
    for y in range(height):
        for x in range(width):
            r = (x * 255) // width
            g = (y * 255) // height
            b = 128
            idx = (y * width + x) * (bpp // 8)
            pixels[idx] = b
            pixels[idx + 1] = g
            pixels[idx + 2] = r
            if bpp == 32:
                pixels[idx + 3] = 255 # Alpha

    # BMP Header
    header = struct.pack('<2sIHHI', b'BM', 54 + len(pixels), 0, 0, 54)
    # DIB Header
    dib = struct.pack('<IiiHHIIIIII', 40, width, height, 1, bpp, 0, len(pixels), 2835, 2835, 0, 0)

    with open(filename, 'wb') as f:
        f.write(header)
        f.write(dib)
        f.write(pixels)
    print(f"Generated {filename}")

generate_bmp('test_24.bmp', 64, 64, 24)
generate_bmp('test_32.bmp', 64, 64, 32)
