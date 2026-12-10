"""Independent offline reductions for E4."""
import math


def oracle_row(query_block, mask, tile_mass, row_loss):
    if len(tile_mass) != query_block + 1 or len(row_loss) != 32 or mask >> (query_block + 1):
        raise ValueError("invalid causal oracle geometry")
    if not all(math.isfinite(x) and x >= 0 for x in (*tile_mass, *row_loss)):
        raise ValueError("invalid mass")
    mandatory = {0, query_block, max(0, query_block - 1)}
    kept = {j for j in range(query_block + 1) if mask & (1 << j)}
    if not mandatory <= kept:
        raise ValueError("mandatory block omitted")
    optional = set(range(query_block + 1)) - mandatory
    selected = kept & optional
    oracle = set(sorted(optional, key=lambda j: (-tile_mass[j], j))[:len(selected)])
    top = max(range(len(tile_mass)), key=lambda j: tile_mass[j])
    return dict(tp=len(selected & oracle), tn=len(optional - (selected | oracle)),
                fp=len(selected - oracle), fn=len(oracle - selected),
                mass_loss_sum=sum(row_loss), row_count=len(row_loss),
                top_block_miss_count=int(top not in kept),
                severe_gt_050_count=sum(loss > 0.5 for loss in row_loss))


def prefill_energy(samples, start_ns, end_ns, tokens):
    """Integrate watts over a prefill bracketed by monotonic timestamped samples."""
    if not samples or not samples[0][0] <= start_ns < end_ns <= samples[-1][0] or tokens <= 0:
        raise ValueError("power samples do not bracket prefill")
    if any(not math.isfinite(watts) or watts < 0 for _, watts in samples):
        raise ValueError("invalid power")
    energy = 0.0
    for (a, wa), (b, wb) in zip(samples, samples[1:]):
        if a >= b:
            raise ValueError("power timestamps must strictly increase")
        left, right = max(a, start_ns), min(b, end_ns)
        if left < right:
            p0 = wa + (wb - wa) * (left - a) / (b - a)
            p1 = wa + (wb - wa) * (right - a) / (b - a)
            energy += (p0 + p1) * 0.5 * (right - left) * 1e-9
    return energy, energy / tokens, energy / ((end_ns - start_ns) * 1e-9)

