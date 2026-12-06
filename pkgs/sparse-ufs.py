#!/usr/bin/env python3
"""Wrap a raw UFS image in Android sparse format, omitting the swap body.

Arguments: raw-image output sector-size skip-start skip-size (in sectors).
Only use this for an unpopulated range that does not need to be erased.
"""
import os
import struct
import sys


def main():
    image, output, sector_size, skip_start, skip_size = sys.argv[1:]
    block, skip_start, skip_size = map(int, (sector_size, skip_start, skip_size))
    total, partial = divmod(os.path.getsize(image), block)
    if partial or not (0 < skip_start < skip_start + skip_size < total < 2**32):
        raise ValueError("invalid sparse image layout")

    # A RAW chunk's byte size, including its header, is a uint32.
    max_raw_blocks = (2**32 - 1 - 12) // block
    chunks = []
    for start, end in ((0, skip_start), (skip_start + skip_size, total)):
        if start:
            chunks.append((0xCAC3, skip_start, skip_size))  # DONT_CARE
        for offset in range(start, end, max_raw_blocks):
            chunks.append((0xCAC1, offset, min(max_raw_blocks, end - offset)))

    with open(image, "rb") as src, open(output, "wb") as out:
        out.write(struct.pack("<I4H4I", 0xED26FF3A, 1, 0, 28, 12, block, total, len(chunks), 0))
        for kind, offset, count in chunks:
            remaining = count * block if kind == 0xCAC1 else 0
            out.write(struct.pack("<2H2I", kind, 0, count, 12 + remaining))
            src.seek(offset * block)
            while remaining:
                data = src.read(min(remaining, 1024 * 1024))
                if not data:
                    raise EOFError("raw image ended inside a chunk")
                out.write(data)
                remaining -= len(data)


if __name__ == "__main__":
    main()
