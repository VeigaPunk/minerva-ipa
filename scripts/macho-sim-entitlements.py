#!/usr/bin/env python3
"""Give a thin arm64 Mach-O executable the entitlement sections the iOS Simulator reads.

    scripts/macho-sim-entitlements.py <executable> <entitlements.plist> <entitlements.der>

The Simulator does not take entitlements from an ad-hoc code signature. It reads `__TEXT,__entitlements` (XML
plist) and `__TEXT,__ents_der` (DER), which Xcode links into every simulator app (`<App>.app-Simulated.xcent`). A
device build has neither, and without an `application-identifier` the Simulator's daemons refuse the app: the
background URLSession daemon (nsurlsessiond) drops the connection with NSCocoaErrorDomain 4097, so no download can
start. This adds the two sections to the existing `__TEXT` segment and leaves the code alone:

- two section headers are appended to the `__TEXT` load command, in the zero padding after the load commands;
- their data goes in the unused, zero-filled tail of `__TEXT` after its last section (the segment is page-rounded);
- symbols in sections after `__TEXT` get their `n_sect` ordinal moved up by two, so the symbol table stays right.

Run it before `codesign` (it invalidates any signature). It fails rather than guess when the layout leaves no room.
"""
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
N_STAB = 0xE0
N_TYPE = 0x0E
N_SECT = 0x0E
S_REGULAR = 0
SEGMENT = struct.Struct("<II16sQQQQiiII")  # segment_command_64, 72 bytes
SECTION = struct.Struct("<16s16sQQIIIIIIII")  # section_64, 80 bytes
NAMES = (b"__entitlements", b"__ents_der")


def fail(message):
    sys.exit("macho-sim-entitlements: " + message)


def main():
    if len(sys.argv) != 4:
        fail("usage: macho-sim-entitlements.py <executable> <entitlements.plist> <entitlements.der>")
    path, xml_path, der_path = sys.argv[1:]
    with open(path, "rb") as fh:
        data = bytearray(fh.read())
    payloads = []
    for name, source in zip(NAMES, (xml_path, der_path)):
        with open(source, "rb") as fh:
            payloads.append((name, fh.read()))

    magic, _cpu, _sub, _filetype, ncmds, sizeofcmds = struct.unpack_from("<IiiIII", data, 0)
    if magic != MH_MAGIC_64:
        fail("not a thin 64-bit little-endian Mach-O")

    text = None
    symtab = None
    ordinal = 0
    text_last_ordinal = None
    first_data = None
    offset = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmd == LC_SEGMENT_64:
            seg = SEGMENT.unpack_from(data, offset)
            segname, vmaddr, vmsize, fileoff, filesize, nsects = seg[2].rstrip(b"\0"), seg[3], seg[4], seg[5], seg[6], seg[9]
            sections = [SECTION.unpack_from(data, offset + SEGMENT.size + i * SECTION.size) for i in range(nsects)]
            for s in sections:
                if s[4] and (first_data is None or s[4] < first_data):
                    first_data = s[4]
            ordinal += nsects
            if segname == b"__TEXT":
                if any(s[0].rstrip(b"\0") in NAMES for s in sections):
                    fail("__TEXT already has entitlement sections")
                text = dict(offset=offset, vmaddr=vmaddr, vmsize=vmsize, fileoff=fileoff, filesize=filesize,
                            nsects=nsects, sections=sections)
                text_last_ordinal = ordinal
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", data, offset + 8)
        offset += cmdsize
    if text is None or not text["sections"]:
        fail("no __TEXT segment with sections")

    grow = SECTION.size * len(payloads)
    commands_end = 32 + sizeofcmds
    # Keep 16 bytes free for the LC_CODE_SIGNATURE that codesign adds afterwards.
    if commands_end + grow + 16 > first_data:
        fail("no header padding: load commands end at %d, first section data at %d" % (commands_end, first_data))
    if any(data[commands_end:commands_end + grow]):
        fail("the padding after the load commands is not zero")

    last_end = max(s[2] + s[3] for s in text["sections"])
    segment_end = text["vmaddr"] + min(text["vmsize"], text["filesize"])
    cursor = (last_end + 15) & ~15
    headers = b""
    for name, payload in payloads:
        file_offset = text["fileoff"] + (cursor - text["vmaddr"])
        if cursor + len(payload) > segment_end:
            fail("no room at the end of __TEXT for %s (%d bytes)" % (name.decode(), len(payload)))
        if any(data[file_offset:file_offset + len(payload)]):
            fail("the tail of __TEXT is not zero at file offset %d" % file_offset)
        data[file_offset:file_offset + len(payload)] = payload
        headers += SECTION.pack(name.ljust(16, b"\0"), b"__TEXT".ljust(16, b"\0"), cursor, len(payload),
                                file_offset, 4, 0, 0, S_REGULAR, 0, 0, 0)
        print("__TEXT,%s: %d bytes at 0x%x (file offset %d)" % (name.decode(), len(payload), cursor, file_offset))
        cursor = (cursor + len(payload) + 15) & ~15

    # The new headers go right after __TEXT's last section header; later load commands move down.
    insert_at = text["offset"] + SEGMENT.size + text["nsects"] * SECTION.size
    tail = bytes(data[insert_at:commands_end])
    data[insert_at:insert_at + len(tail) + grow] = headers + tail
    struct.pack_into("<I", data, text["offset"] + 4, SEGMENT.size + (text["nsects"] + len(payloads)) * SECTION.size)
    struct.pack_into("<I", data, text["offset"] + 64, text["nsects"] + len(payloads))
    struct.pack_into("<I", data, 20, sizeofcmds + grow)

    renumbered = 0
    if symtab is not None:
        symoff, nsyms = symtab[0], symtab[1]
        for i in range(nsyms):
            entry = symoff + i * 16
            n_type, n_sect = data[entry + 4], data[entry + 5]
            if n_sect > text_last_ordinal and (n_type & N_STAB or (n_type & N_TYPE) == N_SECT):
                if n_sect + len(payloads) > 255:
                    fail("section ordinal overflow")
                data[entry + 5] = n_sect + len(payloads)
                renumbered += 1
    print("__TEXT: %d -> %d sections; %d symbols renumbered" % (text["nsects"], text["nsects"] + len(payloads), renumbered))
    with open(path, "wb") as fh:
        fh.write(data)


main()
