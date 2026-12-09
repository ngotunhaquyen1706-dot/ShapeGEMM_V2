"""Reference classification for the D4 mandatory causal keep rule."""

def classify(query_block: int, key_block: int):
    if not (0 <= query_block < 64 and 0 <= key_block < 64):
        raise ValueError("block indices must be in [0, 63]")
    causal = key_block <= query_block
    mandatory = causal and (
        query_block < 3 or key_block in {0, query_block, query_block - 1}
    )
    return causal, mandatory, causal and not mandatory
