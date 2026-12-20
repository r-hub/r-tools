#!/usr/bin/env python3
"""Extract the x64 Visual C++ runtime DLLs from vcredist_x64.exe.

Usage: python3 extract-crt.py <vcredist_x64.exe> <out-dir> <dll>...

vcredist_x64.exe is a WiX Burn bundle. Its payloads are cabinet files
appended to the executable, and one of them has the x64 runtime DLLs.
This finds the cabinets, unpacks them with 7-Zip (7z or 7zz), and copies
the requested DLLs from the cabinet that has all of them as x64 DLLs.
"""

import os
import shutil
import struct
import subprocess
import sys
import tempfile

IMAGE_FILE_MACHINE_AMD64 = 0x8664


def seven_zip():
    for name in ("7z", "7zz"):
        path = shutil.which(name)
        if path:
            return path
    sys.exit("error: needs 7z or 7zz")


def cabinets(data):
    """Offsets and sizes of the cabinet files in data."""
    pos = 0
    while True:
        pos = data.find(b"MSCF\0\0\0\0", pos)
        if pos < 0:
            return
        size = struct.unpack_from("<I", data, pos + 8)[0]
        if 0 < size <= len(data) - pos:
            yield pos, size
            pos += size
        else:
            pos += 4


def pe_machine(path):
    with open(path, "rb") as f:
        head = f.read(4096)
    if head[:2] != b"MZ":
        return None
    pe = struct.unpack_from("<I", head, 0x3C)[0]
    if head[pe:pe + 4] != b"PE\0\0":
        return None
    return struct.unpack_from("<H", head, pe + 4)[0]


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__.strip().splitlines()[2])
    exe, out, dlls = sys.argv[1], sys.argv[2], sys.argv[3:]
    sz = seven_zip()
    with open(exe, "rb") as f:
        data = f.read()
    with tempfile.TemporaryDirectory() as tmp:
        for i, (pos, size) in enumerate(cabinets(data)):
            cab = os.path.join(tmp, f"{i}.cab")
            with open(cab, "wb") as f:
                f.write(data[pos:pos + size])
            # The payload cabinet holds more cabinets and MSIs, unpack
            # those too.
            todo = [cab]
            while todo:
                arch = todo.pop()
                dest = arch + ".d"
                res = subprocess.run(
                    [sz, "x", "-y", "-bd", "-o" + dest, arch],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if res.returncode != 0:
                    continue
                files = {}
                for root, _, names in os.walk(dest):
                    for name in names:
                        path = os.path.join(root, name)
                        files[name.lower()] = path
                        with open(path, "rb") as f:
                            magic = f.read(8)
                        if magic[:4] == b"MSCF":
                            todo.append(path)
                found = [files.get(d.lower()) for d in dlls]
                if all(found) and all(
                        pe_machine(p) == IMAGE_FILE_MACHINE_AMD64
                        for p in found):
                    os.makedirs(out, exist_ok=True)
                    for d, p in zip(dlls, found):
                        shutil.copyfile(p, os.path.join(out, d))
                        print(f"{d}: from {os.path.relpath(arch, tmp)}")
                    return
    sys.exit(f"error: no x64 cabinet with {', '.join(dlls)} in {exe}")


if __name__ == "__main__":
    main()
