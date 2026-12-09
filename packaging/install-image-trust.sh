#!/bin/bash
# Make Mutsu OS updates signature-checked.
#
# CI signs every pushed image with cosign (SIGNING_SECRET, see build.yml);
# this teaches the installed system to check those signatures: the public
# key, a sigstore lookup rule for each Mutsu repository, and a policy.json
# entry that accepts ghcr.io/markymark5127/mutsu-os (and its NVIDIA variant,
# mutsu-os-nvidia) only when signed by that key.
# Without it the base image's policy falls back to insecureAcceptAnything
# for any docker:// image that isn't Universal Blue's.
#
# Usage: install-image-trust.sh <cosign.pub>
set -euo pipefail

key_src=${1:?usage: install-image-trust.sh <cosign.pub>}
# Every variant is signed with the same key (build.yml). Keep this list in
# step with MUTSU_IMAGES in mutsu-update-backend.
repos=(ghcr.io/markymark5127/mutsu-os ghcr.io/markymark5127/mutsu-os-nvidia)
key=/etc/pki/containers/mutsu-os.pub
policy=/etc/containers/policy.json

grep -q 'BEGIN PUBLIC KEY' "$key_src"
install -Dm0644 "$key_src" "$key"

install -d /etc/containers/registries.d
{
  echo 'docker:'
  for repo in "${repos[@]}"; do
    printf '  %s:\n    use-sigstore-attachments: true\n' "$repo"
  done
} > /etc/containers/registries.d/mutsu-os.yaml

python3 - "$policy" "$key" "${repos[@]}" <<'EOF'
import json, sys
path, key, *repos = sys.argv[1:]
with open(path, encoding="utf-8") as fh:
    policy = json.load(fh)
docker = policy.setdefault("transports", {}).setdefault("docker", {})
for repo in repos:
    docker[repo] = [{
        "type": "sigstoreSigned",
        "keyPaths": [key],
        "signedIdentity": {"type": "matchRepository"},
    }]
with open(path, "w", encoding="utf-8") as fh:
    json.dump(policy, fh, indent=4)
    fh.write("\n")
EOF

# The whole point: Mutsu images must not be accepted unsigned.
python3 - "$policy" "${repos[@]}" <<'EOF'
import json, sys
path, *repos = sys.argv[1:]
docker = json.load(open(path, encoding="utf-8"))["transports"]["docker"]
for repo in repos:
    assert docker[repo][0]["type"] == "sigstoreSigned", (repo, docker[repo])
EOF
