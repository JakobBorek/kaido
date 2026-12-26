"""The mean of several trained states that go back to the same one: what only one of them has picked up by chance fades, what all have learned stays.

    python3 research/tune/average.py OUT_FOLDER TRAINED_FOLDER TRAINED_FOLDER …      needs mlx
"""
import os, shutil, sys
import mlx.core as mx

out, folders = sys.argv[1], sys.argv[2:]
states = [mx.load(f"{f}/adapters.safetensors") for f in folders]
assert all(set(s) == set(states[0]) for s in states), "they don't have the same parts"
os.makedirs(out, exist_ok=True)
mean = {name: sum(s[name].astype(mx.float32) for s in states) / len(states) for name in states[0]}
mx.save_safetensors(f"{out}/adapters.safetensors", {name: value.astype(states[0][name].dtype) for name, value in mean.items()})
shutil.copy(f"{folders[0]}/adapter_config.json", f"{out}/adapter_config.json")
apart = max(float(mx.abs(states[0][n] - mean[n]).max() / (mx.abs(mean[n]).max() + 1e-9)) for n in mean)
print(f"{len(mean)} parts, the first is at most {apart:.0%} away from the mean")
