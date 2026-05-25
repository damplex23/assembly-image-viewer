#!/bin/bash
nasm -f elf64 nasmimage.asm -o nasmimage.o
ld nasmimage.o -o nasmimage
echo "Build complete."
