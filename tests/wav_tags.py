"""Small test-fixture writer for RIFF/WAVE ID3v2.4 tags.

Only creates synthetic test fixtures; production media are always read-only.
"""
import struct


def syncsafe(n):
    return bytes((n >> shift) & 127 for shift in (21, 14, 7, 0))


def frame(name, payload):
    return name.encode("ascii") + syncsafe(len(payload)) + b"\0\0" + payload


def write_wav_id3(path, texts=None, *, extra=None, cover=None, lyrics=None):
    raw = path.read_bytes()
    chunks = []
    previous = b""
    offset = 12
    while offset + 8 <= len(raw):
        name = raw[offset:offset+4]
        size = struct.unpack_from("<I", raw, offset+4)[0]
        end = offset + 8 + size + size % 2
        if name.lower() == b"id3 ":
            data = raw[offset+8:offset+8+size]
            if data[:5] == b"ID3\x04\x00":
                previous += data[10:]
        else:
            chunks.append(raw[offset:end])
        offset = end
    frames = previous + b"".join(frame(key, b"\x03" + value.encode()) for key, value in (texts or {}).items())
    frames += b"".join(frame("TXXX", b"\x03" + key.encode() + b"\0" + value.encode()) for key, value in (extra or {}).items())
    if cover:
        frames += frame("APIC", b"\x03image/png\0\x03\0" + cover)
    if lyrics:
        frames += frame("USLT", b"\x03eng\0" + lyrics.encode())
    tag = b"ID3\x04\x00\x00" + syncsafe(len(frames)) + frames
    chunks.append(b"id3 " + struct.pack("<I", len(tag)) + tag + b"\0" * (len(tag) % 2))
    body = b"WAVE" + b"".join(chunks)
    path.write_bytes(b"RIFF" + struct.pack("<I", len(body)) + body)
