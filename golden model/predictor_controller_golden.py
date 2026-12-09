"""Transaction-level reference for predictor_controller."""

from d4_golden import classify
from threshold_golden import keep, threshold_num


def predict(scores_by_query, lambda_q14, delta_q12):
    result = [[False] * 64 for _ in range(len(scores_by_query))]
    for i, scores in enumerate(scores_by_query):
        protected = [scores[0], scores[max(i-1, 0)], scores[i]]
        threshold = threshold_num(protected, lambda_q14, delta_q12)
        for j, score in enumerate(scores[:i+1]):
            causal, mandatory, _ = classify(i, j)
            result[i][j] = keep(score, threshold, causal, mandatory)
    return result
