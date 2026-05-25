# Assembly Image Viewer (by me and 3000mg of adderall)

A blazing fast, console-based image viewer written entirely in pure x86_64 assembly (NASM) for Linux. No C standard library (`libc`) dependencies are used—all system interactions happen directly via Linux syscalls. (because i got bored and i wanted to make something cool and because the voice in my head said i need to prove to those sissy libs users that using garbage collecotrs and libraries are for losers and cucks)

## Features (No C libs used here motherfucker)

- **Zero Dependencies**: Pure x86_64 assembly using Linux syscalls (`sys_open`, `sys_mmap`, `sys_write`, etc.).(and the best part is that this is faster than any image viewer written in c or c++)
- **True Color ANSI Output**: Renders images directly in your terminal using 24-bit ANSI background color escape sequences.(and it supports transparency because i hate palantir)
- **Smart Resizing**: Automatically calculates rendering resolution based on current terminal dimensions using `ioctl` constraints. 
- **Supported Formats**:
  - **24-bit BMP**: Uncompressed (BI_RGB).
  - **32-bit BMP**: Uncompressed or BI_BITFIELDS (ignores alpha channel).
  - **8-bit BMP**: Full support for RLE8 (Run-Length Encoded) compression, including on-the-fly decompression and palette lookups.

## Building (no i wont make tiktok subway surfers tutorials use your fucking brain cell motherfucker)

A simple build script is provided. Ensure you have `nasm` and `ld` installed.

```bash
./build.sh
```

Or run manually:

```bash
nasm -f elf64 nasmimage.asm -o nasmimage.o
ld nasmimage.o -o nasmimage
```

## Usage (you wont miss like you missed your girlfriend you faggot)

Pass the path to your BMP file as the first argument:

```bash
./nasmimage my_image.bmp
```

### Generating Test Images (i sorry assembly gods i used python but its only for test images) (i wont touch python again i swear on my dick)

A python script is included to generate valid test BMP files (24-bit and 32-bit) for testing:

```bash
python3 generate_test_bmp.py
./nasmimage test_24.bmp
./nasmimage test_32.bmp
```
