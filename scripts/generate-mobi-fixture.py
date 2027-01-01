#!/usr/bin/env python3
"""Build an original two-record PalmDOC-compressed MOBI book."""
from pathlib import Path
import struct
import sys


def palmdoc(text):
    # Literal runs also cover non-ASCII UTF-8 bytes.
    data = text.encode("utf-8")
    return b"".join(bytes([len(data[i:i + 8])]) + data[i:i + 8] for i in range(0, len(data), 8))


def main(output):
    title = b"Harbor Lights"
    first = """<html><head><title>Harbor Lights</title></head><body>
<h1>Harbor Lights</h1><p>The last ferry crossed the bay.</p>
<p>A steady light appeared above the breakwater.</p>"""
    second = """<h2>第二章</h2><p>灯塔亮了，海面铺满星光。</p>
<p>小船进港时，码头上的钟刚好敲了九下。</p></body></html>"""
    header = bytearray(16 + 232)
    struct.pack_into(">HHIHHHH", header, 0, 2, 0, len((first + second).encode("utf-8")), 2, 4096, 0, 0)
    struct.pack_into(">4sIIIII", header, 16, b"MOBI", 232, 2, 65001, 12345, 6)
    header[40:80] = b"\xff" * 40
    struct.pack_into(">IIII", header, 80, 3, len(header), len(title), 0x409)
    struct.pack_into(">II", header, 104, 6, 0xffffffff)
    struct.pack_into(">II", header, 164, 0xffffffff, 0xffffffff)
    struct.pack_into(">HH", header, 192, 1, 2)
    struct.pack_into(">I", header, 244, 0xffffffff)
    records = [header + title + b"\0", palmdoc(first), palmdoc(second), b"\xe9\x8e\r\n"]
    pdb = bytearray(78)
    pdb[:len(title)] = title
    struct.pack_into(">8sIIH", pdb, 60, b"BOOKMOBI", len(records) + 1, 0, len(records))
    offset = len(pdb) + 8 * len(records) + 2
    for index, record in enumerate(records):
        pdb.extend(struct.pack(">II", offset, index * 2))
        offset += len(record)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(pdb + b"\0\0" + b"".join(records))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
