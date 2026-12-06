#!/usr/bin/env bash
# Downloads the int8 SignWriting ONNX models (74 MB) into packages/signwriting_mt/assets and verifies them. Only the
# engine test needs this: the app downloads the same files itself, from Settings.
#
# The files are not in git. They are attached to a release of this repository (default tag: models-v1) and can be
# rebuilt from upstream with tools/signwriting_export (see packages/signwriting_mt/README.md).
#
#   scripts/fetch_signwriting_models.sh
#   SIGNBRIDGE_MODELS_TAG=models-v2 scripts/fetch_signwriting_models.sh
set -euo pipefail

repo="${SIGNBRIDGE_MODELS_REPO:-SignBridgeApp/SignBridge}"
tag="${SIGNBRIDGE_MODELS_TAG:-models-v1}"
dest="$(cd "$(dirname "$0")/.." && pwd)/packages/signwriting_mt/assets"

for name in encoder.onnx decoder.onnx; do
  if [ -f "$dest/$name" ] && (cd "$dest" && sha256sum --check --ignore-missing --status models.sha256 2>/dev/null); then
    continue
  fi
  echo "Downloading $name from $repo@$tag"
  curl --fail --location --silent --show-error -o "$dest/$name" "https://github.com/$repo/releases/download/$tag/$name"
done

(cd "$dest" && sha256sum --check models.sha256)
