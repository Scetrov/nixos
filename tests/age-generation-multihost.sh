#!/usr/bin/env bash
set -euo pipefail
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/bin" "$root/files/secrets"
# This deliberately fake agenix stores only the harmless fixture content.
printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' 'if [ "$1" = "-d" ]; then' '  command cat "$2"' 'else' '  command cat > "$4"' 'fi' > "$root/bin/agenix"
chmod 700 "$root/bin/agenix"
printf '%s\n' '[all]' 'first ansible_connection=local' 'habiki ansible_connection=local' > "$root/inventory"
AGE_GENERATION_FIXTURE="$root" ansible-playbook -i "$root/inventory" tests/age-generation-multihost.yml
