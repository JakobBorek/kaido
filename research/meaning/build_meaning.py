"""Makes the small file with which the app tells what a sentence is about.

    python3 research/meaning/build_meaning.py granite-embedding-107m-multilingual-Q8_0.gguf build/runtime/meaning.bin
    needs numpy and llama.cpp's gguf-py on PYTHONPATH

From Granite Embedding 107M Multilingual (IBM, Apache 2.0). Nine tenths of that model are a dictionary of 250,000 words, one row of
384 numbers each. Kept are the 100,000 most frequent ones in Latin, Greek and Cyrillic letters, with 4 bits a number. Any other word
is put together from shorter pieces. The six layers stay as they are, with 8 bits.
"""
import struct, sys
import numpy as np
from gguf import GGUFReader
from gguf.quants import dequantize

KEPT, POSITIONS, GROUP = 100_000, 128, 32
reader = GGUFReader(sys.argv[1])
tensors = {t.name: t for t in reader.tensors}
full = lambda name: dequantize(tensors[name].data, tensors[name].tensor_type).astype(np.float32)
tokens = reader.fields["tokenizer.ggml.tokens"].contents()
scores = reader.fields["tokenizer.ggml.scores"].contents()

def is_ours(word):
    return all(c < 0x530 and not 0x250 <= c < 0x370 or 0x1E00 <= c < 0x2C00 for c in map(ord, word.replace("\u2581", "")))

ours = [i for i in range(4, 250_001) if is_ours(tokens[i])]
kept = sorted(set(ours[:KEPT]) | {i for i in ours if len(tokens[i]) == 1}, key=lambda i: tokens[i].encode())
words = [tokens[i].encode() for i in kept]
rows = full("token_embd.weight")[kept + [0, 2, 3]]  # after the words: start, end, unknown

def packed(matrix, top, kind):
    """Groups of 32 numbers with one scale each."""
    groups = matrix.reshape(matrix.shape[0], -1, GROUP)
    scale = (np.abs(groups).max(-1) / top).astype(np.float16)
    steps = np.divide(groups, scale[..., None].astype(np.float32), out=np.zeros_like(groups), where=scale[..., None] > 0)
    return scale, np.clip(np.round(steps), -top, top).astype(kind)

with open(sys.argv[2], "wb") as out:
    def put(array):
        out.write(np.ascontiguousarray(array).tobytes()); out.write(b"\0" * (-out.tell() % 64))
    out.write(struct.pack("<8s8I", b"MEANING1", len(words), rows.shape[1], 6, 12, 1536, POSITIONS, max(len(w.decode()) for w in words), 0))
    out.write(b"\0" * (-out.tell() % 64))
    put(np.cumsum([0] + [len(w) for w in words]).astype(np.uint32))
    put(np.frombuffer(b"".join(words), np.uint8))
    put(np.array([scores[i] for i in kept], np.float32))
    scale, steps = packed(rows, 7, np.int8)
    put(scale)
    steps = (steps + 8).astype(np.uint8).reshape(len(rows), -1)
    put(steps[:, 0::2] | steps[:, 1::2] << 4)
    put(full("position_embd.weight")[:POSITIONS] + full("token_types.weight")[0])
    put(full("token_embd_norm.weight")); put(full("token_embd_norm.bias"))
    for layer in range(6):
        for name in ("attn_q", "attn_k", "attn_v", "attn_output", "ffn_up", "ffn_down"):
            scale, steps = packed(full(f"blk.{layer}.{name}.weight"), 127, np.int8)
            put(scale); put(steps); put(full(f"blk.{layer}.{name}.bias"))
        for name in ("attn_output_norm", "layer_output_norm"):
            put(full(f"blk.{layer}.{name}.weight")); put(full(f"blk.{layer}.{name}.bias"))
    print(f"{len(words)} words, {out.tell() / 1e6:.1f} MB")
