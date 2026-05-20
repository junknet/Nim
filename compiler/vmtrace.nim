#
#           VM event trace
#
# Experimental instrumentation: dump every reentrant op (sem callback,
# file read, process exec, macrocache, reflection) that the VM performs
# while expanding macros / running compile-time code.
#
# Enable by exporting NIM_VM_TRACE=/abs/path/file.jsonl before running
# nim / nimsuggest. When the env var is unset every proc here is a no-op.
#
# Event format: one JSON object per line. Fields kept short so the file
# stays grep-friendly:
#   t   trace kind (begin/end/op)
#   k   op kind (slurp/gorge/getImpl/bindSym/getType/cache/...)
#   e   expansion id (0 means top-level / outside macro)
#   m   current macro symbol name (only on begin)
#   a   argument fingerprint (only on begin)
#   p   primary payload string (path / cmd / sym name / cache key)
#   s   secondary payload string (resolved sym name / module / hash)
#   r   result fingerprint (for ops with a return value)

import std/[algorithm, os, strutils]
when defined(nimPreviewSlimSystem):
  import std/[syncio, formatfloat]
import ast, lineinfos

type
  VmTraceKind* = enum
    vtBeginExpansion = "begin"
    vtEndExpansion = "end"
    vtSlurp = "slurp"
    vtGorge = "gorge"
    vtGetImpl = "getImpl"
    vtGetImplTransf = "getImplTransf"
    vtBindSym = "bindSym"
    vtDynBindSym = "dynBindSym"
    vtGetType = "getType"
    vtCacheInc = "cacheInc"
    vtCacheSeqAdd = "cacheSeqAdd"
    vtCacheTabPut = "cacheTabPut"
    vtCacheRead = "cacheRead"

var
  traceEnabled = false
  traceFile: File
  expansionCounter: int = 0
  expansionStack: seq[int] = @[]
  initialized = false

proc initTraceImpl() =
  initialized = true
  let path = getEnv("NIM_VM_TRACE")
  if path.len == 0:
    return
  try:
    traceFile = open(path, fmAppend)
    traceEnabled = true
  except IOError, OSError:
    traceEnabled = false

proc ensureInit() {.inline.} =
  if not initialized:
    initTraceImpl()

proc isOn*(): bool {.inline.} =
  ensureInit()
  traceEnabled

proc currentExpansion(): int {.inline.} =
  if expansionStack.len == 0: 0 else: expansionStack[^1]

proc escapeJson(s: string): string =
  result = newStringOfCap(s.len + 4)
  for c in s:
    case c
    of '"': result.add "\\\""
    of '\\': result.add "\\\\"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    of '\t': result.add "\\t"
    of '\x00'..'\x08', '\x0b', '\x0c', '\x0e'..'\x1f':
      result.add "\\u00"
      result.add toHex(ord(c), 2)
    else: result.add c

proc writeLine(parts: varargs[string]) =
  if traceFile.isNil: return
  for p in parts:
    traceFile.write(p)
  traceFile.write("\n")
  traceFile.flushFile()

proc beginExpansion*(macroName, argFingerprint: string; info: TLineInfo): int =
  ensureInit()
  inc expansionCounter
  let id = expansionCounter
  let parent = currentExpansion()
  expansionStack.add id
  if not traceEnabled: return id
  writeLine(
    "{\"t\":\"begin\",\"e\":", $id,
    ",\"parent\":", $parent,
    ",\"m\":\"", escapeJson(macroName),
    "\",\"a\":\"", escapeJson(argFingerprint),
    "\",\"line\":", $info.line.int,
    ",\"col\":", $info.col.int,
    "}"
  )
  return id

proc endExpansion*(id: int) =
  if expansionStack.len > 0 and expansionStack[^1] == id:
    discard expansionStack.pop()
  if not traceEnabled: return
  writeLine("{\"t\":\"end\",\"e\":", $id, "}")

proc emit*(kind: VmTraceKind; p: string = ""; s: string = ""; r: string = "") =
  ensureInit()
  if not traceEnabled: return
  writeLine(
    "{\"t\":\"op\",\"k\":\"", $kind,
    "\",\"e\":", $currentExpansion(),
    ",\"p\":\"", escapeJson(p),
    "\",\"s\":\"", escapeJson(s),
    "\",\"r\":\"", escapeJson(r), "\"}"
  )

proc symFingerprint*(s: PSym): string =
  if s.isNil: return ""
  result = s.name.s
  if s.owner != nil and s.owner.name != nil:
    result.add "@"
    result.add s.owner.name.s
  result.add "#"
  result.add $s.itemId.module
  result.add ":"
  result.add $s.itemId.item

proc mixFingerprint(h: var uint64; s: string) =
  for c in s:
    h = (h xor uint64(ord(c))) * 1099511628211'u64

proc digestStrings(items: var seq[string]): string =
  items.sort()
  var h = 14695981039346656037'u64
  for item in items:
    h.mixFingerprint(item)
    h.mixFingerprint("\n")
  result = $items.len
  result.add ":"
  result.add toHex(h, 16)

proc scopeFingerprint*(s: PScope): string =
  if s.isNil: return "<nil>"
  result = ""
  var cur = s
  var first = true
  while cur != nil:
    var syms: seq[string] = @[]
    for sym in cur.symbols.data:
      if sym != nil:
        syms.add symFingerprint(sym)

    var privateSyms: seq[string] = @[]
    for sym in cur.allowPrivateAccess:
      if sym != nil:
        privateSyms.add symFingerprint(sym)

    if not first:
      result.add ">"
    first = false
    result.add "d="
    result.add $cur.depthLevel
    result.add ";s="
    result.add digestStrings(syms)
    if privateSyms.len > 0:
      result.add ";p="
      result.add digestStrings(privateSyms)
    cur = cur.parent

proc nodeFingerprint*(n: PNode): string =
  if n.isNil: return "<nil>"
  result = $n.kind
  case n.kind
  of nkSym:
    result.add ":"
    result.add symFingerprint(n.sym)
  of nkIdent:
    result.add ":"
    if n.ident != nil: result.add n.ident.s
  of nkStrLit..nkTripleStrLit:
    result.add ":\""
    let v = n.strVal
    if v.len > 40:
      result.add v[0..39]
      result.add "..."
    else:
      result.add v
    result.add "\""
  of nkIntLit..nkUInt64Lit:
    result.add ":"
    result.add $n.intVal
  of nkFloatLit..nkFloat128Lit:
    result.add ":"
    result.add $n.floatVal
  of nkCharLit:
    result.add ":"
    result.add $n.intVal
  of nkOpenSymChoice, nkClosedSymChoice, nkOpenSym:
    let l = n.safeLen
    result.add "/"
    result.add $l
    result.add ":"
    for i in 0..<l:
      if i > 0:
        result.add ","
      result.add nodeFingerprint(n[i])
  of nkNone, nkEmpty, nkNilLit, nkType:
    discard
  else:
    let l = n.safeLen
    if l > 0:
      result.add "/"
      result.add $l
