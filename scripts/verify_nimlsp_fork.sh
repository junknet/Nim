#!/usr/bin/env sh
set -eu

repo_root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$repo_root"

echo "[verify] build compiler/nim.nim"
./bin/nim c --hints:off --warnings:off compiler/nim.nim
cp compiler/nim bin/nim

tmpdir="$(mktemp -d)"
cleanup() {
  rm -rf "$tmpdir"
}
trap cleanup EXIT INT TERM

cat > "$tmpdir/vmtrace_probe.nim" <<'NIM'
import macros

macro defineVmTraceProbe(): untyped =
  quote do:
    let vmTraceProbeValue = 1

defineVmTraceProbe()
NIM

trace_file="$tmpdir/vmtrace.jsonl"
echo "[verify] vmtrace probe"
NIM_VM_TRACE="$trace_file" ./compiler/nim c --hints:off --warnings:off "$tmpdir/vmtrace_probe.nim"
if [ ! -s "$trace_file" ]; then
  echo "vmtrace probe failed: empty trace file" >&2
  exit 1
fi

echo "[verify] build nimsuggest"
./compiler/nim c --hints:off --warnings:off -o:bin/nimsuggest nimsuggest/nimsuggest.nim

echo "[verify] nimsuggest focused tester"
printf 'chk %s\nquit\n' "$(pwd)/nimsuggest/tests/tchk1.nim" |
  ./bin/nimsuggest --tester nimsuggest/tests/tchk1.nim >/tmp/nimlsp_fork_tchk1.out
if ! grep -q "identifier expected" /tmp/nimlsp_fork_tchk1.out; then
  echo "nimsuggest tchk1 probe failed" >&2
  sed -n '1,120p' /tmp/nimlsp_fork_tchk1.out >&2
  exit 1
fi
rm -f /tmp/nimlsp_fork_tchk1.out

echo "[verify] ok"
