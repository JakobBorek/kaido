"""Turns what train.py learned into an add-on for llama.cpp.

    python3 research/tune/to_gguf.py MODEL_FOLDER TRAINED_FOLDER OUT.gguf      needs mlx and llama.cpp's gguf-py on PYTHONPATH

A trained matrix is the old one plus B x A, with a few numbers in between. llama.cpp keeps the two apart as well, each lying on its side.
In the memory layers it has the heads in another order (`_reorder_v_heads` in its conversion/qwen.py), and what goes in follows that.
"""
import json, re, sys
import mlx.core as mx
import numpy as np
from gguf import GGUFWriter

folder, trained, out = sys.argv[1:4]
shape = json.load(open(f"{folder}/config.json")); shape = shape.get("text_config", shape)
how = json.load(open(f"{trained}/adapter_config.json"))["lora_parameters"]
names = {"self_attn.q_proj": "attn_q", "self_attn.k_proj": "attn_k", "self_attn.v_proj": "attn_v", "self_attn.o_proj": "attn_output",
         "linear_attn.out_proj": "ssm_out", "mlp.gate_proj": "ffn_gate", "mlp.up_proj": "ffn_up", "mlp.down_proj": "ffn_down"}
keys, values, width = shape["linear_num_key_heads"], shape["linear_num_value_heads"], shape["linear_value_head_dim"]
order = np.arange(values * width).reshape(keys, values // keys, width).transpose(1, 0, 2).reshape(-1)

writer = GGUFWriter(out, "qwen35")
writer.add_string("general.type", "adapter")
writer.add_string("adapter.type", "lora")
writer.add_float32("adapter.lora.alpha", float(how["scale"] * how["rank"]))
count = 0
for name, value in sorted(mx.load(f"{trained}/adapters.safetensors").items()):
    layer, part, side = re.fullmatch(r".*layers\.(\d+)\.(.+)\.lora_([ab])", name).groups()
    value = np.array(value.astype(mx.float32)).T
    if side == "a" and part == "linear_attn.out_proj": value = value[:, order]
    writer.add_tensor(f"blk.{layer}.{names[part]}.weight.lora_{side}", np.ascontiguousarray(value).astype(np.float16)); count += 1
writer.write_header_to_file(); writer.write_kv_data_to_file(); writer.write_tensors_to_file(); writer.close()
print(f"{count} parts")
