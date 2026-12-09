"""Fixed-point Max-Mean threshold and KEEP comparison reference."""

def threshold_num(protected_scores, lambda_q14: int, delta_q12: int) -> int:
    if len(protected_scores) != 3:
        raise ValueError("exactly three protected scores are required")
    s = sum(protected_scores)
    m = max(protected_scores)
    return (16384 * s + lambda_q14 * (3 * m - s)
            - 49152 * delta_q12)


def keep(score: int, threshold: int, causal: bool, mandatory: bool) -> bool:
    return causal and (mandatory or score * 49152 >= threshold)
