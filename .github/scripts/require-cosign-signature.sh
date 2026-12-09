#!/usr/bin/env bash
# Fail unless REPO@DIGEST carries a cosign signature made with KEY, checked
# the way installed systems check it (packaging/install-image-trust.sh):
# the signed payload must name exactly this digest and this repository.
#
# Usage: require-cosign-signature.sh <repo> <sha256:digest> <cosign.pub>
# Needs GH_TOKEN and GITHUB_ACTOR for the registry.
set -euo pipefail

repo=${1:?repo}; digest=${2:?digest}; key=${3:?key}
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if ! skopeo copy --quiet --src-creds "${GITHUB_ACTOR}:${GH_TOKEN}" \
    "docker://${repo}:${digest/:/-}.sig" "dir:${work}/sig"; then
  echo "::error::${repo}@${digest} has no cosign signature; signed systems would refuse it"
  exit 1
fi

python3 - "${work}/sig" "$digest" "$repo" "$key" <<'PY'
import base64, json, pathlib, subprocess, sys
root, digest, repo, key = pathlib.Path(sys.argv[1]), *sys.argv[2:]
for layer in json.loads((root / "manifest.json").read_text())["layers"]:
    blob = root / layer["digest"].split(":", 1)[1]
    critical = json.loads(blob.read_bytes())["critical"]
    if (critical["image"]["docker-manifest-digest"], critical["identity"]["docker-reference"]) != (digest, repo):
        continue
    sig = root / "signature"
    sig.write_bytes(base64.b64decode(layer["annotations"]["dev.cosignproject.cosign/signature"]))
    if subprocess.run(["openssl", "dgst", "-sha256", "-verify", key, "-signature", str(sig), str(blob)],
                      capture_output=True).returncode == 0:
        sys.exit(0)
print(f"::error::{repo}@{digest} is not signed by {key}")
sys.exit(1)
PY
