#!/usr/bin/env bash
# Run with bash tests/pod-containers.sh; no Kubernetes cluster is needed.
set -euo pipefail

kubetail="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/kubetail"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/kubectl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    config\ view*) printf '%s\n' default ;;
    get\ pods*--field-selector=*)
        printf '%s' 'db.v1 dbav1 side-db.v1 simple'
        ;;
    get\ pods*)
        printf '%s' 'dbav1 other \nside-db.v1 side \ndb.v1 service init \nsimple app \n'
        ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/kubectl"
# kubetail signals its process group on exit. Isolate it from this test.
export TERM=xterm
run() {
    # Job control isolates the child in Bash on Linux and macOS.
    set -m
    KUBECTL_BIN="$tmp/kubectl" bash "$kubetail" "$@" -k false -d > "$tmp/output" &
    wait "$!" 2>/dev/null || :
    set +m
    sed -n '/^Will tail /,$p' "$tmp/output"
}

[[ "$(run '^db[.]v1$' -e regex)" == $'Will tail 2 logs...\ndb.v1 service\ndb.v1 init' ]]
[[ "$(run '^simple$' -e regex)" == $'Will tail 1 logs...\nsimple' ]]
[[ "$(run '^db[.]v1$' -e regex -c service)" == $'Will tail 1 logs...\ndb.v1' ]]
