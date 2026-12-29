"""Reference format and fault injection for sd_save_layout.v.

Run with python3 tb/test_sd_save_layout.py. All storage is in memory.
Only the last 128 sectors of each 4096-sector game slot may change.
Each copy occupies 64 sectors. Sectors 0..23 contain the frozen snapshot
in physical address order. Sectors 24..62 are reserved. Sector 63 is
written last after all data commands report success. Its bytes are:

    0..499   zero
    500..501 ASCII NS
    502      slot number latched by the boot controller
    503      sequence, incremented modulo 256
    504..507 CRC32 of the 16-byte iNES header plus declared PRG and CHR
    508..511 CRC32 of the 12288 payload bytes followed by bytes 500..507

Use CRC-32/ISO-HDLC (zlib.crc32), little-endian integers, no ROM padding.
Only trainer-free images are supported. Validate before restoring. A card
read failure must abort the scan, never classify unread data as blank.
Re-scan after reset. Never update the in-memory active copy on write error.
The model assumes faults affect only the sector being programmed. Physical
cards may reorder, cache or lose other sectors on power failure.
"""
import struct
import unittest
from zlib import crc32

BLOCK = 512
SIZE = 24 * BLOCK
SLOT = 4096 * BLOCK
GAME = 2
ROM = crc32(b"synthetic cartridge")
OLD = bytes([0x55]) * SIZE
CURRENT = bytes([0x33]) * SIZE
NEW = bytes([0xaa]) * SIZE


def offsets(slot, bank):
    start = (4096 * slot + 3968 + 64 * bank) * BLOCK
    return start, start + 63 * BLOCK


def writes(slot, bank, seq, payload, rom=ROM):
    start, end = offsets(slot, bank)
    assert len(payload) == SIZE
    for i in range(0, SIZE, BLOCK):
        yield start + i, payload[i:i + BLOCK]
    header = struct.pack("<2sBBI", b"NS", slot, seq, rom)
    yield end, bytes(500) + header + struct.pack("<I", crc32(payload + header))


def validate(image, slot, bank, rom):
    start, end = offsets(slot, bank)
    record = image[end:end + BLOCK]
    if len(record) != BLOCK:
        raise IOError("Truncated image")
    magic, index, seq, ident, check = struct.unpack("<2sBBII", record[500:])
    if any(record[:500]) or (magic, index, ident) != (b"NS", slot, rom):
        return None
    payload = image[start:start + SIZE]
    if crc32(payload + record[500:508]) != check:
        return None
    return seq, payload


def recover(image, slot=GAME, rom=ROM):
    a, b = (validate(image, slot, bank, rom) for bank in (0, 1))
    if a is None or b is None:
        return a or b
    if (a[0] + 1) % 256 == b[0]:
        return b
    if (b[0] + 1) % 256 == a[0]:
        return a
    raise ValueError("Conflicting records")


def store(image, bank, seq, data):
    for offset, block in writes(GAME, bank, seq, data):
        image[offset:offset + BLOCK] = block


class LayoutTest(unittest.TestCase):
    def setUp(self):
        self.image = bytearray(4 * SLOT)

    def test_interrupted_updates(self):
        for target in (0, 1):
            store(self.image, target, 254, OLD)
            store(self.image, 1 - target, 255, CURRENT)
            before = self.image.copy()
            for offset, block in writes(GAME, target, 0, NEW):
                # Try every prefix of this sector with prior sectors complete.
                for cut in range(BLOCK):
                    self.image[offset:offset + cut] = block[:cut]
                    self.assertEqual(recover(self.image), (255, CURRENT))
                self.image[offset:offset + BLOCK] = block
            self.assertEqual(recover(self.image), (0, NEW))
            start, end = offsets(GAME, target)
            self.assertEqual(self.image[:start], before[:start])
            self.assertEqual(self.image[start + SIZE:end], before[start + SIZE:end])
            self.assertEqual(self.image[end + BLOCK:], before[end + BLOCK:])

    def test_empty_and_first_save(self):
        for fill in (0, 255):
            image = bytearray([fill]) * (3 * SLOT)
            for offset, block in writes(GAME, 0, 0, NEW):
                self.assertIsNone(recover(image))
                image[offset:offset + BLOCK] = block
            self.assertEqual(recover(image), (0, NEW))
            self.assertIsNone(recover(image, rom=ROM ^ 1))

    def test_corruption(self):
        store(self.image, 0, 8, OLD)
        store(self.image, 1, 9, NEW)
        start, end = offsets(GAME, 1)
        for off in [start, start + SIZE - 1, end + 503, end + 511]:
            self.image[off] ^= 1
            self.assertEqual(recover(self.image), (8, OLD))
            self.image[off] ^= 1
        store(self.image, 1, 11, NEW)
        with self.assertRaises(ValueError):
            recover(self.image)
        with self.assertRaises(IOError):
            recover(self.image[:-SLOT-1])


if __name__ == "__main__":
    unittest.main()
