"""Trains a model of the Holo 3.1 family on this Mac, with the examples from make_examples.py.

    python3 research/tune/train.py MODEL_FOLDER EXAMPLES_FOLDER OUT_FOLDER

    needs mlx-lm. ROUNDS (2): how often each example is seen. RATE (2e-4). SPACE (1600): words in one step, less when memory is short.
    MINUTES: stops after that long, and saves. RANK (16). LAYERS (all): only the last so many learn, and nothing has to be worked out back
    to the ones before. MIND=1 saves memory for time. FROM: starts with what an earlier OUT_FOLDER has learned.

    It saves itself every five minutes and when it's asked to stop (kill -TERM), and the same command goes on at that step.
    Never pause it with kill -STOP: afterwards the graphics chip has let go of its memory, and it crashes.

What comes out is an add-on of a few dozen MB, not a new model. Two things make it fit into 16 GB: the memory layers read a page at once
(at_once.py), and only the words of the answer are worked out to the end, some 20 of the 400, each of which has 248,320 candidates.
"""
import hashlib, json, math, os, random, signal, sys, time
import mlx.core as mx
import mlx.nn as nn
import mlx.optimizers as optim
from mlx.utils import tree_flatten, tree_map, tree_unflatten
import mlx_lm.models.qwen3_5 as family
from mlx_lm import load
from mlx_lm.tuner.trainer import grad_checkpoint
from mlx_lm.tuner.utils import linear_to_lora_layers, load_adapters
from at_once import gated_delta_at_once

by_word = family.gated_delta_update
# Worked out a second time on the way back, which is cheap, in place of keeping ten tables of words by words for each layer.
again = mx.checkpoint(lambda *a: gated_delta_at_once(*a)[0])

def at_once(q, k, v, a, b, A_log, dt_bias, state=None, mask=None, *, use_kernel=True, **other):
    if use_kernel: return by_word(q, k, v, a, b, A_log, dt_bias, state, mask, use_kernel=True, **other)
    assert state is None and mask is None
    return again(q, k, v, a, b, A_log, dt_bias), None

family.gated_delta_update = at_once

# What llama.cpp can take as an add-on. The in_proj parts of the memory layers can't be converted (its issue 33843).
KEYS = ["self_attn.q_proj", "self_attn.k_proj", "self_attn.v_proj", "self_attn.o_proj", "linear_attn.out_proj", "mlp.gate_proj", "mlp.up_proj", "mlp.down_proj"]
setting = lambda name, other: type(other)(os.environ.get(name, other))

def read(tokenizer, path):
    """Each example as numbers, and where its answer begins."""
    out = []
    for line in open(path):
        m = json.loads(line)["messages"]
        whole = tokenizer.apply_chat_template(m, tokenize=False)
        start = tokenizer.apply_chat_template(m[:-1], tokenize=False, add_generation_prompt=True, enable_thinking=False)
        assert whole.startswith(start), "the page isn't what the app would send"
        a, b = (tokenizer.encode(t, add_special_tokens=False) for t in (start, whole[len(start):].rstrip("\n")))
        out.append((a + b, len(a)))
    return out

def steps(examples, space, order):
    """Examples of about the same length together, so little is filled up."""
    ranked = sorted(range(len(examples)), key=lambda i: (len(examples[i][0]) + order.randint(0, 24)))
    groups, now = [], []
    for i in ranked:
        longest = max(len(examples[j][0]) for j in now + [i])
        if now and longest * (len(now) + 1) > space: groups.append(now); now = []
        now.append(i)
    groups.append(now); order.shuffle(groups)
    return groups

def pack(examples, group):
    width = -(-max(len(examples[i][0]) for i in group) // 32) * 32
    x, rows, places, wanted = [], [], [], []
    for row, i in enumerate(group):
        words, start = examples[i]; x.append(words + [0] * (width - len(words)))
        for place in range(start, len(words)): rows.append(row); places.append(place - 1); wanted.append(words[place])
    return mx.array(x), mx.array(rows), mx.array(places), mx.array(wanted)

def answers(model, x, rows, places):
    return model.model.embed_tokens.as_linear(model.model(x)[rows, places]).astype(mx.float32)

def loss(model, x, rows, places, wanted):
    return nn.losses.cross_entropy(answers(model, x, rows, places), wanted, reduction="mean")

def exam(model, examples, space):
    """The part of answers that would be written exactly right, word for word."""
    right = total = 0
    for group in steps(examples, space, random.Random(1)):
        x, rows, places, wanted = pack(examples, group)
        good = mx.argmax(answers(model, x, rows, places), -1) == wanted; mx.eval(good)
        rows, good = rows.tolist(), good.tolist()
        for row in range(len(group)): total += 1; right += all(g for r, g in zip(rows, good) if r == row)
    return right / total

def main():
    folder, data, out = sys.argv[1:4]; begin = time.time()
    rounds, rate, space, minutes, rank = setting("ROUNDS", 2.0), setting("RATE", 2e-4), setting("SPACE", 1600), setting("MINUTES", 1e9), setting("RANK", 16)
    mx.random.seed(5); mx.set_cache_limit(1 << 30)
    model, tokenizer = load(folder); model.freeze()
    config = {"fine_tune_type": "lora", "num_layers": setting("LAYERS", len(model.layers)), "lora_parameters": {"keys": KEYS, "rank": rank, "scale": 2.0, "dropout": 0.0}}
    # What this run is about. Only the same run can be gone on with.
    about = [folder, rounds, rate, space, rank, config["num_layers"], os.environ.get("FROM"), hashlib.sha256(open(f"{data}/train.jsonl", "rb").read()).hexdigest()]
    try: done = json.load(open(f"{out}/progress.json")); done = done["step"] if done["about"] == about else 0
    except (OSError, ValueError, KeyError): done = 0
    if before := out if done else os.environ.get("FROM"): load_adapters(model, before)
    else: linear_to_lora_layers(model, config["num_layers"], config["lora_parameters"])
    model.train()
    if os.environ.get("MIND"): grad_checkpoint(model.layers[0])
    train, check = read(tokenizer, f"{data}/train.jsonl"), read(tokenizer, f"{data}/valid.jsonl"); check = check[:setting("CHECK", 80)]
    order = random.Random(5); plan = [g for r in range(math.ceil(rounds)) for g in steps(train, space, order)]
    plan = plan[:max(1, round(len(plan) * rounds / math.ceil(rounds)))]
    warm = max(1, len(plan) // 20)
    speed = optim.join_schedules([optim.linear_schedule(rate / 20, rate, warm), optim.cosine_decay(rate, max(1, len(plan) - warm), rate / 20)], [warm])
    # Without the correction, which is off in MLX, the first steps are three times as large as they should be, and nothing is learned.
    learner = optim.AdamW(learning_rate=speed, weight_decay=0.01, bias_correction=True); step = nn.value_and_grad(model, loss)
    if done: learner.state = tree_unflatten(list(mx.load(f"{out}/learner.safetensors").items()))
    size = sum(v.size for _, v in tree_flatten(model.trainable_parameters()))
    print(f"{len(train)} examples, {len(plan)} steps, {size / 1e6:.1f} million numbers to learn, ready after {time.time() - begin:.0f}s" + (f", goes on after step {done}" if done else ""), flush=True)
    def save(step):
        """Each file is complete or the old one, also when the power goes in the middle, and the step is written last."""
        os.makedirs(out, exist_ok=True)
        with open(f"{out}/adapter_config.json", "w") as f: json.dump(config, f, indent=1)
        for name, tree in (("adapters", model.trainable_parameters()), ("learner", learner.state)):
            mx.save_safetensors(f"{out}/new.safetensors", dict(tree_flatten(tree))); os.replace(f"{out}/new.safetensors", f"{out}/{name}.safetensors")
        with open(f"{out}/new.json", "w") as f: json.dump({"step": step, "about": about}, f)
        os.replace(f"{out}/new.json", f"{out}/progress.json")
    asked = []; signal.signal(signal.SIGTERM, lambda *_: asked.append(True))
    begin = shown = saved = time.time(); some, words, seen = [], 0, 0; every = setting("SHOW", max(1, len(plan) // 25))
    for n, group in enumerate(plan, 1):
        if n <= done: continue
        batch = pack(train, group); value, grads = step(model, *batch); grads, _ = optim.clip_grad_norm(grads, 1.0)
        learner.update(model, grads); mx.eval(model.trainable_parameters(), learner.state, value)
        some.append(value.item()); words += batch[0].size; seen += len(group)
        if n % every == 0 or n == len(plan):
            now = time.time(); left = (now - begin) / (n - done) * (len(plan) - n)
            print(f"step {n}/{len(plan)}  off by {sum(some) / len(some):.3f}  {words / (now - shown):.0f} words/s  {(now - begin) / seen:.2f}s an example  {mx.get_peak_memory() / 1e9:.1f} GB  {left / 60:.0f} min left", flush=True)
            shown, some, words = now, [], 0
        if n % max(1, len(plan) // 4) == 0 and n < len(plan) and not os.environ.get("QUICK"): save(n); print(f"   whole answers right: {exam(model, check, space):.0%}", flush=True); shown = time.time()
        if asked: save(n); print(f"asked to stop, saved at step {n}", flush=True); sys.exit(75)
        if time.time() - saved > 300: save(n); saved = time.time()
        if time.time() - begin > minutes * 60: print("time is up", flush=True); break
    else: n = len(plan)
    save(n)
    if not os.environ.get("QUICK"): print(f"whole answers right at the end: {exam(model, check, space):.0%}, after {(time.time() - begin) / 60:.0f} min", flush=True)

if __name__ == "__main__": main()
