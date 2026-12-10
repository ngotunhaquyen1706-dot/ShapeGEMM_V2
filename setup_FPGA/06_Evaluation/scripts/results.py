"""Run-scoped checkpoint and strict paired timing reduction."""
import json
import math
import os
import statistics
import tempfile
from pathlib import Path


def checkpoint(directory, seal, key, record):
    if len(seal) != 64 or any(c not in "0123456789abcdef" for c in seal):
        raise ValueError("expected run seal SHA256")
    from prepare_e4_inputs import digest
    path = Path(directory) / seal / (digest(key) + ".json")
    path.parent.mkdir(parents=True, exist_ok=True)
    value = {"seal": seal, "key": key, "record": record}
    content = json.dumps(value, allow_nan=False, sort_keys=True)
    if path.exists():
        if json.loads(path.read_text(encoding="utf-8")) != json.loads(content):
            raise ValueError("checkpoint conflict")
        return
    fd, temp_name = tempfile.mkstemp(dir=path.parent, suffix=".tmp")
    temporary = Path(temp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        try:
            os.link(temporary, path)
        except FileExistsError:
            if json.loads(path.read_text(encoding="utf-8")) != json.loads(content):
                raise ValueError("checkpoint conflict") from None
    finally:
        temporary.unlink(missing_ok=True)


def paired_prefill(fixtures, records):
    """Require each sealed timing fixture to have five valid repeats per mode."""
    by_id = {f["fixture_id"]: f for f in fixtures}
    if len(by_id) != len(fixtures) or len(by_id) != 12 or any(sum(f["actual_n"] == n for f in fixtures) != 4
                              for n in (512, 1024, 2048)):
        raise ValueError("invalid timing cohort")
    expected = {(fid, mode, repeat) for fid in by_id for mode in ("H0", "H1") for repeat in range(5)}
    values = {}
    for row in records:
        key = row["fixture_id"], row["mode"], row["repeat_id"]
        ms = row["prefill_total_ms"]
        if (key not in expected or key in values or row["status"] != "pass" or
                row["actual_n"] != by_id[key[0]]["actual_n"] or
                row["input_sha256"] != by_id[key[0]]["input_sha256"] or
                not math.isfinite(ms) or ms <= 0):
            raise ValueError(f"invalid timing repeat {key}")
        values[key] = ms
    if values.keys() != expected:
        raise ValueError("incomplete timing repeats")
    pairs = []
    for fid, fixture in by_id.items():
        h0, h1 = (statistics.median(values[fid, mode, i] for i in range(5)) for mode in ("H0", "H1"))
        n = fixture["actual_n"]
        pairs.append(dict(fixture_id=fid, n=n, h0_ms=h0, h1_ms=h1,
                          h0_tokens_s=1000 * n / h0, h1_tokens_s=1000 * n / h1, speedup=h0 / h1))
    return pairs

