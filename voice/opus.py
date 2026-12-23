"""Opus encode/decode through libopus with ctypes (no Python package needed, only the library).

SRS sends one raw Opus frame per datagram: 16 kHz mono, 40 ms (640 samples) (SRS PROTOCOL.md 5.3).

Where libopus comes from:
  Linux:   the system's libopus.so.0 (apt install libopus0)
  Windows: set OPUS_DLL to an opus.dll / libopus-0.x64.dll, or put one next to this file. One ships
           inside the discord.py package (discord\\bin\\libopus-0.x64.dll): `pip install discord.py`
           and this finds it. VERIFY on the PC.
"""
import ctypes
import ctypes.util
import os
import sys

RATE = 16000
FRAME = 640                 # 40 ms at 16 kHz
APPLICATION_VOIP = 2048
OK = 0


def _candidates():
    here = os.path.dirname(os.path.abspath(__file__))
    if os.environ.get("OPUS_DLL"):
        yield os.environ["OPUS_DLL"]
    for n in ("opus.dll", "libopus-0.x64.dll", "libopus-0.dll", "libopus.so.0", "libopus.dylib"):
        p = os.path.join(here, n)
        if os.path.exists(p):
            yield p
    try:   # discord.py bundles libopus on Windows
        import importlib.util
        spec = importlib.util.find_spec("discord")
        if spec and spec.origin:
            b = os.path.join(os.path.dirname(spec.origin), "bin")
            for n in ("libopus-0.x64.dll", "libopus-0.x86.dll"):
                yield os.path.join(b, n)
    except Exception:
        pass
    found = ctypes.util.find_library("opus")
    if found:
        yield found
    yield "libopus.so.0"


_lib = None


def lib():
    """The loaded libopus, or raises OSError saying where it looked."""
    global _lib
    if _lib is not None:
        return _lib
    tried = []
    for c in _candidates():
        tried.append(c)
        try:
            L = ctypes.CDLL(c)
        except OSError:
            continue
        L.opus_encoder_create.restype = ctypes.c_void_p
        L.opus_encoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        L.opus_encode.restype = ctypes.c_int32
        L.opus_encode.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int16), ctypes.c_int, ctypes.c_char_p, ctypes.c_int32]
        L.opus_encoder_destroy.argtypes = [ctypes.c_void_p]
        L.opus_decoder_create.restype = ctypes.c_void_p
        L.opus_decoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        L.opus_decode.restype = ctypes.c_int
        L.opus_decode.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int32, ctypes.POINTER(ctypes.c_int16), ctypes.c_int, ctypes.c_int]
        L.opus_decoder_destroy.argtypes = [ctypes.c_void_p]
        _lib = L
        return L
    raise OSError("libopus not found (tried: " + ", ".join(tried) + "). Set OPUS_DLL or see voice/opus.py")


class Encoder:
    def __init__(self, rate=RATE, channels=1):
        L = lib()
        err = ctypes.c_int()
        self._p = L.opus_encoder_create(rate, channels, APPLICATION_VOIP, ctypes.byref(err))
        if err.value != OK or not self._p:
            raise OSError(f"opus_encoder_create failed ({err.value})")
        self.frame = rate * 40 // 1000

    def encode(self, pcm16):
        """One 40 ms frame of 16-bit samples (a sequence of ints or bytes) -> one Opus packet."""
        if isinstance(pcm16, (bytes, bytearray)):
            n = len(pcm16) // 2
            buf = (ctypes.c_int16 * n).from_buffer_copy(pcm16)
        else:
            n = len(pcm16)
            buf = (ctypes.c_int16 * n)(*[max(-32768, min(32767, int(v))) for v in pcm16])
        if n != self.frame:
            raise ValueError(f"need exactly {self.frame} samples, got {n}")
        out = ctypes.create_string_buffer(1500)
        k = lib().opus_encode(self._p, buf, n, out, 1500)
        if k < 0:
            raise OSError(f"opus_encode failed ({k})")
        return out.raw[:k]

    def __del__(self):
        try:
            if self._p:
                lib().opus_encoder_destroy(self._p)
        except Exception:
            pass


class Decoder:
    def __init__(self, rate=RATE, channels=1):
        L = lib()
        err = ctypes.c_int()
        self._p = L.opus_decoder_create(rate, channels, ctypes.byref(err))
        if err.value != OK or not self._p:
            raise OSError(f"opus_decoder_create failed ({err.value})")
        self.max = rate * 120 // 1000      # the longest Opus frame

    def decode(self, packet):
        """One Opus packet -> a list of 16-bit samples ([] for a bad packet)."""
        out = (ctypes.c_int16 * self.max)()
        k = lib().opus_decode(self._p, packet, len(packet), out, self.max, 0)
        return list(out[:k]) if k > 0 else []

    def __del__(self):
        try:
            if self._p:
                lib().opus_decoder_destroy(self._p)
        except Exception:
            pass


def available():
    try:
        lib()
        return True
    except OSError:
        return False


if __name__ == "__main__":
    print("libopus:", "found" if available() else "NOT found", file=sys.stderr)
