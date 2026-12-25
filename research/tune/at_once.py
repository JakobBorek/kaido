"""Reads a whole sentence at once where mlx-lm walks through it word by word.

Three of four layers of this family of models keep a memory S, a matrix for each head. With every word t it fades by g, and what's
missing about the word's key k is written into it; then the word reads it with its q:

    S = g S;    d = beta (v - S k);    S = S + d k';    y = S q

For training, mlx-lm runs that as a loop and keeps every S for the way back: 1 to 2 MB for each word, layer and example, so 400 words
don't fit into 16 GB. But S is only the sum of the d k' so far, each faded by all the g since then. Put in, the loop is one triangular
system for all d together, and y a product like in any other attention:

    (1 + beta L) d = beta v,   L[t,s] = fade(t,s) k_t.k_s  for s < t
    y[t] = sum over s <= t of  fade(t,s) q_t.k_s d_s

Same numbers, a few products of matrices, and the memory of words squared, which is little for pages of a few hundred words.
"""
import mlx.core as mx
import mlx.nn as nn


def gated_delta_at_once(q, k, v, a, b, A_log, dt_bias, state=None, mask=None, *, lower_bound=None, allow_neg_eigval=False, **_):
    assert state is None and mask is None and lower_bound is None and not allow_neg_eigval, "only for training on whole sentences"
    kind, words = q.dtype, q.shape[1]
    many = v.shape[2] // k.shape[2]
    turn = lambda x: x.astype(mx.float32).transpose(0, 2, 1, 3)
    q, k, v = turn(q), turn(k), turn(v)
    if many > 1: q, k = mx.repeat(q, many, 1), mx.repeat(k, many, 1)
    beta = mx.sigmoid(b.astype(mx.float32)).transpose(0, 2, 1)[..., None]
    fading = -mx.exp(A_log.astype(mx.float32)) * nn.softplus(a.astype(mx.float32) + dt_bias.astype(mx.float32))
    since = mx.cumsum(fading, axis=1).transpose(0, 2, 1)
    until = mx.tri(words, words, 0, dtype=mx.bool_)
    fade = mx.where(until, mx.exp(mx.minimum(since[..., None] - since[..., None, :], 0)), 0)
    keys = k.swapaxes(-1, -2)
    system = mx.eye(words) + beta * mx.tril(fade * (k @ keys), -1)
    right = beta * v
    # The inverse only has to be right, not to be learned through: one exact step after it carries the whole learning signal.
    inverse = mx.stop_gradient(mx.linalg.tri_inv(mx.stop_gradient(system), upper=False, stream=mx.cpu))
    found = mx.stop_gradient(inverse @ right)
    written = found + inverse @ (right - system @ found)
    y = (fade * (q @ keys)) @ written
    return y.transpose(0, 2, 1, 3).astype(kind), None


if __name__ == "__main__":
    import time
    from mlx_lm.models.gated_delta import gated_delta_ops, compute_g, normalize_qk
    mx.random.seed(3)
    for B, T, Hk, Hv in ((2, 7, 4, 4), (2, 90, 4, 8), (1, 300, 8, 8)):
        n = lambda *s: mx.random.normal(s)
        q, k, v, a, b = n(B, T, Hk, 128), n(B, T, Hk, 128), n(B, T, Hv, 128), n(B, T, Hv) - 3, n(B, T, Hv)
        A_log, dt = mx.log(mx.random.uniform(0.05, 6, (Hv,))), n(Hv) - 4; want = n(B, T, Hv, 128)
        def loop(q, k, v, a, b):
            q, k = normalize_qk(q, k, inv_scale=128**-0.5, eps=1e-6)
            return (gated_delta_ops(q, k, v, compute_g(A_log, a, dt), mx.sigmoid(b))[0] * want).sum()
        def once(q, k, v, a, b):
            q, k = normalize_qk(q, k, inv_scale=128**-0.5, eps=1e-6)
            return (gated_delta_at_once(q, k, v, a, b, A_log, dt)[0] * want).sum()
        t = time.time(); x, gx = mx.value_and_grad(loop, argnums=(0, 1, 2, 3, 4))(q, k, v, a, b); mx.eval(x, gx); t1 = time.time() - t; m1 = mx.get_peak_memory(); mx.reset_peak_memory()
        t = time.time(); y, gy = mx.value_and_grad(once, argnums=(0, 1, 2, 3, 4))(q, k, v, a, b); mx.eval(y, gy); t2 = time.time() - t; m2 = mx.get_peak_memory(); mx.reset_peak_memory()
        off = [float((mx.abs(i - j).max() / mx.abs(i).max())) for i, j in zip(gx, gy)]
        print(f"{T} words: result {float(x):.4f} / {float(y):.4f}, signals differ at most {max(off):.1e} of their size | {t1:.2f}s, {m1/1e6:.0f} MB -> {t2:.2f}s, {m2/1e6:.0f} MB")
