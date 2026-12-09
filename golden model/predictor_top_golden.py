"""End-to-end integer predictor reference for precomputed representatives."""

from dot_product_golden import dot_product
from score_reconstruction_golden import reconstruct_score
from predictor_controller_golden import predict


def run(query_reps, key_reps, lambda_q14, delta_q12):
    if len(query_reps) != len(key_reps) or not query_reps:
        raise ValueError("query and key representative sets must have equal nonzero size")
    scores = []
    for q in query_reps:
        row = []
        for k in key_reps:
            row.append(reconstruct_score(dot_product(q.codes, k.codes), q.scale, k.scale))
        scores.append(row)
    return predict(scores, lambda_q14, delta_q12)
