"""Takes out of a GGUF model what the app can't use, without changing a single weight that stays.

    python3 research/slim/slim.py IN.gguf OUT.gguf      needs llama.cpp's gguf-py on PYTHONPATH

1. The dictionary is in the file twice, for reading and for writing, though the model was made with one for both
   (`tie_word_embeddings`). The more exact one stays.
2. Words in scripts that the app's speech recognition doesn't know: Chinese, Japanese, Korean, Arabic, Hebrew, Thai and the
   Indian ones. Latin, Greek and Cyrillic stay. Every character can still be written, from its bytes, only slower. Text in the
   scripts that stay is cut into the same pieces as before, so the answers are the same.
"""
import re, sys
import numpy as np
from gguf import GGUFReader, GGUFValueType, GGUFWriter

source, target = sys.argv[1], sys.argv[2]
reader = GGUFReader(source)
value = lambda key: reader.fields[key].contents()
tokens, kinds, merges = (value(f"tokenizer.ggml.{k}") for k in ("tokens", "token_type", "merges"))

# Words are written in a code of their own, one printable sign for each byte.
bytes_ = list(range(33, 127)) + list(range(161, 173)) + list(range(174, 256))
signs, extra = bytes_[:], 0
for byte in range(256):
    if byte not in bytes_:
        bytes_.append(byte); signs.append(256 + extra); extra += 1
code = {chr(sign): byte for byte, sign in zip(bytes_, signs)}

def is_foreign(sign):
    c = ord(sign)
    return (0x590 <= c < 0x1200 and not 0x10A0 <= c < 0x1100) or 0x1780 <= c < 0x1D00 and not 0x1C80 <= c < 0x1C90 \
        or 0x2E80 <= c < 0xD800 or 0xF900 <= c < 0xFB00 or 0xFB1D <= c < 0xFE00 or 0xFE70 <= c < 0xFFF0 or c >= 0x20000

def stays(index):
    if kinds[index] == 5: return False  # unused
    if kinds[index] != 1: return True   # special
    try: text = bytes(code[sign] for sign in tokens[index]).decode("utf8")
    except (KeyError, UnicodeDecodeError): return True  # a part of a character
    return not any(map(is_foreign, text))

kept = [i for i in range(len(tokens)) if stays(i)]
place = {old: new for new, old in enumerate(kept)}
names = {tokens[i] for i in kept}
def lasts(merge):
    a, b = merge.split(" ", 1)
    return a in names and b in names and a + b in names
kept_merges = [m for m in merges if lasts(m)]
print(f"words {len(tokens)} -> {len(kept)}, rules {len(merges)} -> {len(kept_merges)}")

writer = GGUFWriter(target, value("general.architecture"))
for key, field in reader.fields.items():
    if key.startswith("GGUF.") or key == "general.architecture": continue
    kind = field.types[0]
    if key == "tokenizer.ggml.tokens": writer.add_array(key, [tokens[i] for i in kept])
    elif key == "tokenizer.ggml.token_type": writer.add_array(key, [int(kinds[i]) for i in kept])
    elif key == "tokenizer.ggml.merges": writer.add_array(key, kept_merges)
    elif key == "tokenizer.ggml.scores": writer.add_array(key, [float(field.contents()[i]) for i in kept])
    elif re.fullmatch(r"tokenizer\.ggml\.\w*token_id", key): writer.add_key_value(key, place[field.contents()], kind)
    elif key.endswith(".vocab_size"): writer.add_key_value(key, len(kept), kind)
    elif kind == GGUFValueType.ARRAY: writer.add_key_value(key, field.contents(), kind, field.types[-1])
    else: writer.add_key_value(key, field.contents(), kind)

tensors = {t.name: t for t in reader.tensors}
words = "token_embd.weight"
best = "output.weight" if "output.weight" in tensors else words
data = {}
for name, tensor in tensors.items():
    if name == "output.weight": continue
    picked = tensors[best] if name == words else tensor
    data[name] = np.asarray(picked.data[kept]) if name == words else picked.data
    writer.add_tensor(name, data[name], raw_shape=data[name].shape, raw_dtype=picked.tensor_type)
writer.write_header_to_file(); writer.write_kv_data_to_file(); writer.write_tensors_to_file(progress=False); writer.close()
