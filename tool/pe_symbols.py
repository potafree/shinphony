"""Exported and imported names of a Windows PE DLL, without Windows tools.

Used by tool/build_libghostty_vt.py --windows (FFI symbols present) and by
tool/review_lint.py R33 (one Ghostty copy on Windows too).
"""
import struct
import sys
from pathlib import Path


def _sections(data):
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    if data[pe:pe + 4] != b'PE\0\0':
        raise ValueError('not a PE file')
    count = struct.unpack_from('<H', data, pe + 6)[0]
    optional_size = struct.unpack_from('<H', data, pe + 20)[0]
    optional = pe + 24
    magic = struct.unpack_from('<H', data, optional)[0]
    directories = optional + (112 if magic == 0x20B else 96)
    table = optional + optional_size
    sections = []
    for i in range(count):
        base = table + 40 * i
        size, address, raw_size, raw = struct.unpack_from('<IIII', data, base + 8)
        sections.append((address, max(size, raw_size), raw))
    return directories, sections, magic == 0x20B


def _offset(sections, rva):
    for address, size, raw in sections:
        if address <= rva < address + size:
            return rva - address + raw
    raise ValueError('RVA %#x outside every section' % rva)


def _string(data, offset):
    return data[offset:data.index(b'\0', offset)].decode('ascii')


def exports(path):
    data = Path(path).read_bytes()
    directories, sections, _ = _sections(data)
    rva, size = struct.unpack_from('<II', data, directories)
    if not rva:
        return set()
    base = _offset(sections, rva)
    count, names = struct.unpack_from('<II', data, base + 24)[0], struct.unpack_from('<I', data, base + 32)[0]
    names = _offset(sections, names)
    return {_string(data, _offset(sections, struct.unpack_from('<I', data, names + 4 * i)[0]))
            for i in range(count)}


def imports(path):
    data = Path(path).read_bytes()
    directories, sections, wide = _sections(data)
    rva, _ = struct.unpack_from('<II', data, directories + 8)
    result = {}
    if not rva:
        return result
    entry = _offset(sections, rva)
    while True:
        lookup, _, _, name, thunk = struct.unpack_from('<IIIII', data, entry)
        if not name:
            return result
        dll = _string(data, _offset(sections, name))
        cursor = _offset(sections, lookup or thunk)
        step, flag = (8, 1 << 63) if wide else (4, 1 << 31)
        symbols = result.setdefault(dll.lower(), set())
        while True:
            value = struct.unpack_from('<Q' if wide else '<I', data, cursor)[0]
            if not value:
                break
            if not value & flag:
                symbols.add(_string(data, _offset(sections, value & 0x7FFFFFFF) + 2))
            cursor += step
        entry += 20


if __name__ == '__main__':
    for argument in sys.argv[1:]:
        print(argument)
        for name in sorted(exports(argument)):
            print('  export', name)
        for dll, names in sorted(imports(argument).items()):
            print('  import', dll, len(names))
