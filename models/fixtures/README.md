# Model fixtures

## `ranking-placeholder-v0.mlmodel`

Bundled Core ML **placeholder** for advisory review-queue ranking.

- **Not** trained on customer data.
- Encodes the existing deterministic blend: `score = confidence + semantic_cosine`.
- Rebuild / re-hash: `python3 clients/apple/Scripts/compile_ranking_placeholder_model.py`
- Runtime: `KSeFCoreML` hash-verifies, `MLModel.compileModel`, scores features; on
  missing/corrupt/unloadable artifact the coordinator falls back to
  `DeterministicCandidateReranker`.

`ponytail:` ceiling = synthetic linear weights. Upgrade = offline train on labeled
review outcomes (or Create ML tabular ranker), replace artifact + manifests, pass
SPDX/eval gates — **do not** claim learned ranking quality until then.

## `stub-embedding-v0.bin`

Legacy synthetic bytes for SHA-256 pipeline smoke. Kept for
`scripts/verify_model_manifest.sh` coverage of non-graph fixtures. Ranking no
longer loads this file at runtime.

## Licensed / trained model download

When a redistribution-compatible trained Core ML model is approved:

1. Place `.mlmodel` / `.mlmodelc` / `.mlpackage` under `models/fixtures/` (gitignored weights OK).
2. Update `models/manifests/*.json` with real `sha256`, SPDX, evaluation version.
3. Sync into `KSeFCoreML` Resources via the compile script (or copy + re-hash).
4. Swap stub embedder / placeholder scorer for the trained providers after eval gates.
