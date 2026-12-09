"""Integer arithmetic reference for the 64-element representative dot."""

def dot_product(query_codes, key_codes):
    if len(query_codes) != 64 or len(key_codes) != 64:
        raise ValueError("dot product inputs must each have 64 lanes")
    if any(not -128 <= x <= 127 for x in query_codes + key_codes):
        raise ValueError("inputs must be signed INT8")
    return sum(a * b for a, b in zip(query_codes, key_codes))
