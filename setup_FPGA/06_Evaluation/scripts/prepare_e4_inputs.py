"""Select E4 cohorts from verified records exported by the sealed replay contract."""
import hashlib
import json

CONTEXTS = (512, 1024, 2048)
QUALITY = {"pg19": 16, "qasper": 5, "govreport": 5, "ruler": 5}


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)
                          .encode("utf-8")).hexdigest()


def source(record):
    return record["cluster_id"] if record["dataset"] == "ruler" else record["source_id"]


def rank(dataset, identifier, cap=None):
    parts = ("42", dataset, identifier) if cap is None else ("42", dataset, str(cap), identifier)
    return hashlib.sha256("|".join(parts).encode("utf-8")).hexdigest(), identifier


def checked_index(records):
    result = {}
    seen = set()
    for row in records:
        ids = row["input_ids"]
        cap = row["context_cap"]
        dataset = row["dataset"]
        identifier = row["fixture_id"]
        key = dataset, cap, source(row)
        if (dataset not in QUALITY or not identifier or cap not in CONTEXTS or
                row["actual_n"] != cap or len(ids) != cap or
                any(type(token) is not int or token < 0 for token in ids) or
                digest(ids) != row["input_sha256"] or key in result or identifier in seen):
            raise ValueError(f"invalid/duplicate sealed fixture {identifier}")
        seen.add(identifier)
        result[key] = row
    return result


def select(replay, e3):
    replay = checked_index(replay)
    e3 = checked_index(e3)
    diagnostics, quality, timing = [], [], []
    for dataset, count in QUALITY.items():
        replay_sources = [{ident for ds, cap, ident in replay if ds == dataset and cap == n} for n in CONTEXTS]
        if len(replay_sources[0]) != 3 or not all(s == replay_sources[0] for s in replay_sources):
            raise ValueError(f"{dataset}: exact three sealed diagnostic sources required at each cap")
        diagnostic_sources = sorted(replay_sources[0], key=lambda ident: rank(dataset, ident))
        quality_sources = [{ident for ds, cap, ident in e3 if ds == dataset and cap == n} for n in CONTEXTS]
        if dataset in ("pg19", "ruler"):
            if not all(s == quality_sources[0] for s in quality_sources):
                raise ValueError(f"{dataset}: inconsistent source families across E3 caps")
            cross_cap = sorted(quality_sources[0], key=lambda ident: rank(dataset, ident))[:count]
        for i, n in enumerate(CONTEXTS):
            diagnostics.extend(replay[dataset, n, ident] for ident in diagnostic_sources)
            timing.append(replay[dataset, n, diagnostic_sources[0]])
            selected = cross_cap if dataset in ("pg19", "ruler") else sorted(
                quality_sources[i], key=lambda ident: rank(dataset, ident, n))[:count]
            if len(selected) != count:
                raise ValueError(f"{dataset}: insufficient sealed E3 cases")
            quality.extend(e3[dataset, n, ident] for ident in selected)
    return diagnostics, quality, timing

