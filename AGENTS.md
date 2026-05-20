# Private Nim Compiler Fork Contract

This repository is a private compiler fork for the local nimlsp/nimlangserver
toolchain. It is not the default compiler for business projects on this
machine.

## Scope

Allowed purpose:

- support `/home/junknet/linege/nim-src/langserver`
- support nimsuggest protocol/latency work for agent-native LSP/MCP flows
- support opt-in VM trace instrumentation for macro/compile-time debugging

Out of scope:

- replacing `/usr/bin/nim` globally
- silently changing business project compiler semantics
- using dirty source without rebuilding and verifying the compiler binary

## Current Change Groups

Keep private fork changes split by intent:

1. `nimsuggest` lazy project/file compilation for agent latency.
2. `nimsuggest` protocol/output contract fixes.
3. Unknown-location diagnostic noise suppression.
4. `vmtrace` opt-in macro/VM instrumentation via `NIM_VM_TRACE`.

Do not mix langserver changes into this repository. The langserver fork has its
own contract in `/home/junknet/linege/nim-src/langserver/AGENTS.md`.

## Verification

Minimum verification after compiler source changes:

```sh
cd /home/junknet/linege/nim-src/Nim
./scripts/verify_nimlsp_fork.sh
```

This builds `compiler/nim.nim`, verifies `NIM_VM_TRACE`, builds `nimsuggest`,
and runs the focused `nimsuggest/tests/tchk1.nim` tester path.

After changing nimsuggest behavior, also run the langserver side:

```sh
cd /home/junknet/linege/nim-src/langserver
./build.sh
source ./env.sh
nim c -r tests/tmcp_index.nim
```

## Binary Discipline

`bin/nim` and `bin/nimsuggest` are products of this fork. If source changes
compiler or nimsuggest internals, rebuild the binary before calling the fork
stable.

Never infer binary behavior from source timestamps alone. Run the verification
script and record the exact branch/commit used.
