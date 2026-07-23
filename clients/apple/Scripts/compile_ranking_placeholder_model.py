#!/usr/bin/env python3
"""Compile the advisory ranking placeholder Core ML model.

ponytail: ceiling = synthetic linear weights (score = confidence + semantic),
not trained on customer data. Upgrade = offline train on labeled review
outcomes (or Create ML tabular ranker), replace artifact, re-hash manifests,
and pass SPDX + eval gates before claiming learned quality.

Usage:
  python3 clients/apple/Scripts/compile_ranking_placeholder_model.py

Requires: coremltools (install in a venv). Does not need Apple Silicon natives
for protobuf emit; runtime compile happens via MLModel.compileModel on device.
"""

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
FIXTURE = ROOT / "models/fixtures/ranking-placeholder-v0.mlmodel"
MANIFEST = ROOT / "models/manifests/ranking-placeholder-v0.json"
PKG_RES = (
    ROOT
    / "clients/apple/Packages/KSeFKit/Sources/KSeFCoreML/Resources"
)


def build_spec_bytes() -> bytes:
    try:
        from coremltools.models import datatypes
        from coremltools.models.neural_network import NeuralNetworkBuilder
        import numpy as np
    except ImportError as exc:  # pragma: no cover
        raise SystemExit(
            "coremltools required. Example:\n"
            "  python3 -m venv .venv-coreml && source .venv-coreml/bin/activate\n"
            "  pip install 'coremltools>=7,<10'\n"
            "  python3 clients/apple/Scripts/compile_ranking_placeholder_model.py"
        ) from exc

    # Same feature blend the stub reranker already uses: confidence + cosine.
    builder = NeuralNetworkBuilder(
        input_features=[("features", datatypes.Array(2))],
        output_features=[("score", datatypes.Array(1))],
        disable_rank5_shape_mapping=True,
    )
    w = np.array([[1.0, 1.0]], dtype=np.float32)
    b = np.array([0.0], dtype=np.float32)
    builder.add_inner_product(
        name="rank_linear",
        W=w,
        b=b,
        input_channels=2,
        output_channels=1,
        has_bias=True,
        input_name="features",
        output_name="score",
    )
    spec = builder.spec
    spec.description.metadata.shortDescription = (
        "ponytail: synthetic linear placeholder (score=confidence+semantic); "
        "NOT trained on customer data. Upgrade: offline train on labeled review "
        "outcomes / Create ML tabular ranker, then replace artifact + eval gates."
    )
    spec.description.metadata.author = "KSeFolio"
    spec.description.metadata.license = "Apache-2.0"
    spec.description.metadata.versionString = "0.0.1"
    return spec.SerializeToString()


def write_manifest(sha256: str, size: int) -> dict:
    return {
        "manifestVersion": 1,
        "model_id": "ranking-placeholder-v0",
        "version": "0.0.1",
        "framework": "CoreML",
        "sha256": sha256,
        "artifactPath": "models/fixtures/ranking-placeholder-v0.mlmodel",
        "artifactSizeBytes": size,
        "minimumOS": {"iOS": "26.0", "macOS": "26.0"},
        "supportedHardware": ["cpu"],
        "inputOutputSchema": {
            "input": "float32[2] = [confidence_0_100, semantic_cosine]",
            "output": (
                "float32[1] score = 1.0*confidence + 1.0*semantic "
                "(placeholder linear)"
            ),
        },
        "languages": ["pl", "en"],
        "licenseSPDX": "Apache-2.0",
        "sourceRepository": "https://github.com/ksefolio/ksef",
        "trainingDataStatement": (
            "No customer training data. Synthetic deterministic weights "
            "mirroring the stub blend formula."
        ),
        "evaluationDatasetVersion": "synthetic-placeholder-2026-07-22",
        "qualityMetrics": {
            "note": "Infrastructure only. Does not claim learned ranking quality."
        },
        "privacyClassification": "on-device-local",
        "releaseStatus": "placeholder",
        "intendedUse": "Advisory review-queue display ordering; never settlements.",
        "limitations": [
            "Not trained on customer or production review labels.",
            "Weights encode the existing deterministic blend (confidence + semantic).",
            (
                "Replace after offline training + SPDX/eval gates before claiming "
                "learned quality."
            ),
        ],
    }


def main() -> int:
    data = build_spec_bytes()
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_bytes(data)
    sha = hashlib.sha256(data).hexdigest()
    doc = write_manifest(sha, len(data))
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(doc, indent=2) + "\n")
    PKG_RES.mkdir(parents=True, exist_ok=True)
    shutil.copy2(FIXTURE, PKG_RES / "ranking-placeholder-v0.mlmodel")
    (PKG_RES / "model-manifest.json").write_text(json.dumps(doc, indent=2) + "\n")
    print(f"wrote {FIXTURE} ({len(data)} bytes)")
    print(f"sha256 {sha}")
    print(f"updated {MANIFEST}")
    print(f"synced {PKG_RES}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
