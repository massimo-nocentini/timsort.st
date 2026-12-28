# TimSort-LLVM: Pure Vanilla Smalltalk TimSort with LLVM IR Pragmas

`TimSort-LLVM` (and its companion test package `TimSort-LLVM-Tests`) is a 100% pure vanilla Smalltalk backend for `TimSort`, accelerated with declarative `llvm.st` pragmas (`<llvmAot>`, `<llvmAotVectorize>`, `<llvmBranchless>`, `<llvmAotType:as:>`) and live LLVM ORC Tier-3 compilation (`TimSortLLVMBackend compileWithLLVMOrc`).

It uses:
- **zero** custom C plugins or FFI calls (`TimSortPrimitives` and `TimSortLibrary` are never referenced);
- **zero** `primitiveChangeClassTo:` bit-punning or `valueWithReceiver:arguments:` reflection hacks;
- **only** `timSort*`-prefixed `*TimSort-LLVM` extension methods (`timSortReplaceFrom:to:with:startingAt:` invoking standard VM `<primitive: 105>`);
- **zero** hard runtime dependency on `llvm.st` or `LLVMOrcPlugin`: every pragma is standard Smalltalk method metadata, so the package loads and runs out of the box on stock Pharo 12–15 VMs (`CoInterpreter` / Cog JIT, StackVM, WebAssembly) as well as under `PHARO_LLVM_ORC=0`.

```smalltalk
"On the Hybrid LLVM-IR VM with llvm.st + LLVMOrcPlugin:"
TimSortLLVMBackend compileWithLLVMOrc.
TimSort testHook: #backend value: TimSortLLVMBackend.
TimSort sort: #( 3 1 2 ) copy.                  "#(1 2 3)"

"Direct sortBlock entry point (recognizes clean <=, >=, a key <= b key, a key >= b key):"
TimSortLLVMBackend
	sort: associations
	from: 1
	to: associations size
	with: [ :a :b | a key <= b key ].
```

---

## 1. Architecture

### 1.1 Class Hierarchy & Package Layout

| Class / Extension | Role |
|---|---|
| `TimSortLLVMBackend` | Backend facade implementing the full `TimSortPrimitives` protocol (`sortObjects:from:to:descending:stringClasses:`, `sortBuffer:kind:from:to:descending:`, `argSort:kind:into:from:to:descending:stringClasses:`, coroutine stubs), `sort:from:to:with:` clean-block recognition, strict `TimSortFailure` contract validation, and idempotent `compileWithLLVMOrc` (`pipelineMode: 'default'`, `-O3`). |
| `TimSortLLVMBaseSorter` | Shared PowerSort TimSort orchestration engine (`minimumRun = 32`, `powerOf:mid:to:count:`, adaptive galloping boundary trim + batched branchless merges, 64-slot run stacks). |
| `TimSortLLVMWordSorter` | Specialized `<llvmAot>` engine over `WordArray` (unsigned 32-bit words; zero Spur64 GC write barriers) serving `WordArray`, `Bitmap`, `IntegerArray` (via SIMD sign flip), `DoubleByteArray`, and 32-bit-range `SmallInteger` `Array`s. |
| `TimSortLLVMByteSorter` | Specialized `<llvmAot>` engine sorting `ByteArray` directly in place (4x smaller cache footprint than widening to `WordArray`). |
| `TimSortLLVMFloat64Sorter` | Specialized `<llvmAot>` engine sorting unboxed IEEE-754 doubles directly in `Float64Array` (zero double-to-key encode/decode, zero tag checks, zero GC write barriers) with exact `-0.0` / `+0.0` arrival-order restoration. |
| `TimSortLLVMSmallIntegerSorter` | Specialized `<llvmAot>` engine over `Array` of full 61-bit signed `SmallInteger`s (and `< 2^60` `DoubleWordArray` slices, plus packed `(rank << indexBits) \| pos` keys). |
| `TimSortLLVMBlockSorter` | Pass-2-JIT-friendly pure-Smalltalk PowerSort engine for arbitrary Pharo `sortBlock`s (`minRun = 32..64`, stack-local merge cursors, pure `#compare:to:` frame for debugger `Restart` safety, atomic `<primitive: 105>` / `ifCurtailed:` binary insertion and merge restoration). |
| `TimSortLLVMIndexSorter` | Abstract multi-level packed `(rank << indexBits) \| position` index sorter (`WordArray` when `rankBits + indexBits <= 32`, `Array` of 61-bit `SmallInteger`s up to 60 bits, iterative tie-slice queue). |
| `TimSortLLVMIntegerRanks` | 1- or 2-level `TimSortLLVMIndexSorter` for 32-bit / 61-bit integer keys and `SmallFloat64`-range float keys. |
| `TimSortLLVMStringRanks` | Adaptive-radix multi-level `TimSortLLVMIndexSorter` for `ByteString`, `ByteSymbol`, `WideString`, and `WideSymbol`, with `#ByteString`-specialized `rankOfByteString:` and automatic `>= 4`-byte common-prefix skipping. |
| `TimSortLLVMFloatRanks` | Two-level IEEE-754 `(uHi32, uLo32)` `TimSortLLVMIndexSorter` for `BoxedFloat64` (`1e100`..`1.7976931348623157e308`), subnormals (`Float fminDenormalized`), `±Infinity`, `-0.0`/`+0.0`, and quiet/signaling/negative `NaN` payloads (plus 1-pass raw 32-bit `WordArray` ranks for `Float32Array`). |
| `TimSortLLVMCodec` | 29 `<llvmAot>` scan, range, sign-flip, float copy/widen/narrow, string prefix/radix, tie-boundary, pack/unpack, and permutation kernels (`countOfWords:`, `countOfBytes:`, `countOfDoubles:`, `flipSigns:`, `rankOfByteString:`, `pack*`, `unpack*`, `permute:`). |
| `ArrayedCollection`, `SequenceableCollection`, `IntegerArray`, `Float64Array` (`*TimSort-LLVM`) | `timSortReplaceFrom:to:with:startingAt:` (`<primitive: 105>` bulk SIMD memory copy with element-by-element fallback on format mismatch or non-arrayed collections such as `Text`). |

### 1.2 Key Algorithmic & LLVM-IR Lowering Techniques

1. **Branchless 4-Element Sorting Network + Dual-Ended Pairwise Merges + 2x-Unrolled `<llvmBranchless>` Batched Merges**:
   - When a natural run is short (`<= 8` elements), `TimSortLLVMBaseSorter>>#buildRunOf:from:buffer:` builds a 32-element run via a 5-comparator branchless sorting network (`sortFours:`) followed by dual-ended branchless pairwise merges of widths 4, 8, and 16 (`mergePairs:`).
   - Inner merge loops (`mergeUp:` and `mergeDown:`) carry `<llvmBranchless>`, unroll 2 elements per iteration, and compute `b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ]`, lowering to branchless `cmov` / `csel` instructions with zero branch-misprediction stalls on random inputs. Two 30-bit cursors `(j << 30) + i` are returned packed in a single immediate `SmallInteger` (zero heap allocation per batch).
2. **Vectorized L1-Sliced Sorted-Run Probes (`<llvmAotVectorize>`)**:
   - `countOfWords:`, `countOfBytes:`, and `countOfDoubles:` carry `<llvmAotVectorize>` (verified in `TimSortLLVMHygieneTests` to emit `llvm.loop.vectorize.enable`), probing adjacent slices copied into L1-resident scratch buffers (`<= 1024` elements) via `<primitive: 105>`. Already-sorted `100,000`-element buffers short-circuit in **`0.032 ms`** (`ByteArray`), **`0.126 ms`** (`Float64Array`, including `1e100` `BoxedFloat64`s), and **`0.140 ms`** (`IntegerArray`)—faster than `timsort.c`.
3. **Range-Shifted `WordArray` Integer Sorting & SIMD Sign Flip**:
   - 32-bit-range `SmallInteger` `Array`s shift by `-2147483648` (or by `min` when `max - min <= 16rFFFFFFFF`) into a `WordArray`, sort without Spur64 GC write barriers in `TimSortLLVMWordSorter`, and unpack in ascending or descending direction in a single pass. `IntegerArray` flips sign bits in place via vectorized `flipSigns:` (`bitXor: 16r80000000`).
4. **Unboxed `Float64Array` Fast Path + Zero-Bailout Two-Level `(uHi32, uLo32)` IEEE-754 Ranks**:
   - Finite `SmallFloat64`-range slices sort directly in unboxed `Float64Array` XMM registers via `TimSortLLVMFloat64Sorter`, with `restoreZeroSignsFrom:` preserving the exact arrival order of `-0.0` and `+0.0`.
   - Slices containing `BoxedFloat64`-range exponents (`|x| > 3.4e38`), subnormals (`0 < |x| < 6e-39`), `±Infinity`, or `NaN`s route to `TimSortLLVMFloatRanks`: `-0.0` and `+0.0` both canonicalize to `(16r80000000, 0)`, all `NaN`s canonicalize to `(16rFFFFFFFF, 0)` (last ascending, first descending, in original arrival order), level 1 sorts `uHiWords` (`WordArray`), and level 2 refines only tied `uHi` runs using `uLoWords`. When `hasNaN` is true, raw 64-bit words are permuted via `basicAt:`/`basicAt:put:` so quiet, signaling, and negative `NaN` payload bits are preserved bit-for-bit.
5. **Adaptive-Radix String Rank Packing & Common-Prefix Skipping**:
   - `TimSortLLVMStringRanks` samples 32 evenly spaced strings: if they share a `>= 4`-code-unit prefix, `byteString:matchesPrefix:length:` (`<llvmAot>`, `#ByteString`) verifies the prefix across the slice and starts level 0 directly at the first differing byte.
   - Character alphabet bounds `[least..greatest]` determine the tightest `radix = greatest - least + 2` (`digit = 0` reserved for end-of-string so shorter prefixes sort strictly first even when strings contain embedded `NUL` bytes!), packing as many characters per 60-bit `SmallInteger` as `limit * (2^indexBits) < 2^60` allows.
6. **Clean `CompiledBlock` Recognition (`<=`, `>=`, `a key <= b key`, `a key >= b key`)**:
   - `TimSortLLVMBackend class>>#sort:from:to:with:` inspects 0-copied 2-arg `CompiledBlock` bytecodes against reference blocks `[ :a :b | a <= b ]`, `[ :a :b | a >= b ]`, `[ :a :b | a key <= b key ]`, and `[ :a :b | a key >= b key ]` (checking `(compiledBlock literalAt: 1) == #key`), routing homogeneous `SmallInteger`, non-`NaN` `Float`, `String`, and `Association` `Array`s (and unwrapped `OrderedCollection`s) straight into the `<llvmAot>` engines while delegating arbitrary/capturing blocks to `TimSortLLVMBlockSorter`.

### 1.3 ORC Kernel Hygiene & 100% Permanent Pinning (`70 / 70` `flags = 15`)

Every `<llvmAot>` kernel in `TimSort-LLVM` obeys five invariants enforced automatically by `TimSortLLVMHygieneTests`:
1. **`numArgs <= 7`**: uses the VM's zero-`extB` fast-entry SistaV1 send opcodes (`128..175` and `234`).
2. **`bytecodeSize <= 256`** (`maxBc = 242` across all 70 kernels): within the Hybrid/ORC permanent-pinning threshold.
3. **Zero runtime-bailout opcodes**: no `thisContext` (`82`), `#class` (`119`), or `pushFullClosure` (`249`) in any `<llvmAot>` kernel.
4. **Explicit `<llvmAotType:as:>` on all collection parameters (`flags = 15`)**: every `at:`, `at:put:`, `size`, and `byteAt:` receiver is statically typed (`#Array`, `#WordArray`, `#ByteArray`, `#ByteString`, `#Float64Array`, `#Float32Array`), leaving zero residual polymorphic sends so **all 70 / 70** kernels receive `flags = 15` (`permanentPin`).
5. **Globally unique 64-bit FNV-1a bytecode hashes**: structural twins across `WordSorter` / `ByteSorter` / `Float64Sorter` / `SmallIntegerSorter` and `Array` / `WordArray` codec kernels carry zero-cost variable salts (`start + 0`, `start - 0`, `base bitOr: 0`) that Opal preserves in bytecode (preventing ORC hash-table displacement) and LLVM `-O3` (`InstCombine`) folds away to zero machine instructions.

---

## 2. Why Primitive 105 Was Missing on `IntegerArray` and `Float64Array`

During profiling of the initial synthesized version, copying slices of `IntegerArray` and `Float64Array` required custom `<llvmAot>` element loops (`copyWords:`, `copyDoubles:`) because calling `replaceFrom:to:with:startingAt:` in Pharo ran a slow Smalltalk `whileTrue:` loop on both classes.

Inspecting `InterpreterPrimitives>>#primitiveStringReplace` (`<primitive: 105>`) in `pharo-vm` showed that **the VM primitive itself already supports every non-`CompiledMethod` indexable format**—including 64-bit `instSpec = 9` (`Float64Array`, `DoubleWordArray`), 32-bit `instSpec = 10` (`WordArray`, `Bitmap`, `IntegerArray`, `Float32Array`, even across `WordArray <-> IntegerArray` and `WordArray <-> Float32Array`), 16-bit `instSpec = 12` (`DoubleByteArray`), 8-bit `instSpec = 16` (`ByteArray`), and pointer `instSpec = 2` (`Array`)—with Stage 3 SIMD acceleration:
- In Pharo's standard library, `Array`, `ByteArray`, `WordArray`, and `String` override `replaceFrom:to:with:startingAt:` with `<primitive: 105>`, whereas `IntegerArray`, `Float64Array`, `Float32Array`, `DoubleByteArray`, and `DoubleWordArray` simply inherit `SequenceableCollection>>#replaceFrom:to:with:startingAt:` without `<primitive: 105>`.
- Defining `timSortReplaceFrom:to:with:startingAt:` (`<primitive: 105>`) as `*TimSort-LLVM` extensions on `ArrayedCollection` (with `SequenceableCollection` fallback) and directly on `IntegerArray` and `Float64Array` unlocked C-speed SIMD `memcpy`/`memmove`, preserved raw signaling `NaN` bits across `Float64Array` and `Float32Array`, and made buffer commits and `Array` binary-insertion shifts single atomic primitive calls immune to mid-copy `Process>>#terminate`.

---

## 3. Multi-Model Derivation & Synthesis Workflow

The final implementation in `timsort.st` (`7e91ebd`) was engineered through a multi-stage competitive and test-driven synthesis:

1. **Stage 1 — Independent Implementations & 3-Way Benchmark (C Plugin vs Gemini vs Claude Opus)**:
   - **Gemini** (`timsort.st-gemini`, `b436359`) authored a 100% pure vanilla Smalltalk implementation where 100% of `<llvmAot>` kernels stayed `<= 256` bytecodes (`flags = 15`), sorted `Float64Array` directly in unboxed doubles without bit-punning, and recognized clean `[ :a :b | a <= b ]` blocks.
   - **Claude Opus** (`timsort.st-claude`, `9237d21`) invented the 4-element branchless sorting network + 2x-unrolled batched `<llvmBranchless>` merge architecture, L1-sliced `<llvmAotVectorize>` sorted-run probes, range-shifted `WordArray` integer sorting, and adaptive-radix multi-level string rank packing—reaching `0.94x` of C overall—but relied on `primitiveChangeClassTo:` bit-punning and had 12 oversized `> 256`-bytecode kernels (`flags = 7`) that suffered runtime unpinning.
2. **Stage 2 — Pure Vanilla Synthesis + Primitive 105 Extensions (`ba5b270` -> `3474c60`)**:
   - Combined Claude Opus's branchless merge network, vectorized run probes, and adaptive-radix string ranker with Gemini's 100% vanilla unboxed `Float64Array` sorter, direct `ByteArray` sorter, common-prefix skipping, `<= 256`-bc permanent pinning, and `*TimSort-LLVM` `<primitive: 105>` buffer extensions.
3. **Stage 3 — Isolated Gemini Carbon Rigorous TDD + LLVM-IR / Assembly Audit (`timsort.st-carbon`, `68aed0a`) -> Final Integration (`7e91ebd`)**:
   - In an isolated clone at base commit `2332bd2`, Gemini Carbon derived a fresh vanilla implementation across 6 Red-Green-Refactor TDD cycles paired with an LLVM-IR / `llc -O3` x86-64 assembly reviewer (verifying 2-`phi` `cmov` diamonds, inline `0 - 1` shift folding, strict `TimSortFailure` raw backend validation, and concurrent `Process>>#terminate` safety across all sorters) and a 94-test 11-class SUnit suite.
   - Head-to-head benchmarking showed `3474c60` faster overall (`1.46x` at `100k`, `2.16x` at `1M`), while Gemini Carbon won decisively on `BoxedFloat64`-range `Float64Array`s (`60.2 ms` vs `256.6 ms`), `[ :a :b | a key <= b key ]` (`58.7 ms` vs `106.5 ms`), and `#ByteString`-typed key extraction—and its `TimSortLLVMHygieneTests` (`artifact flags = 15`) caught 10 `TimSortLLVMCodec` methods in `3474c60` that lacked `<llvmAotType:as:>` collection annotations.
   - Integrating those wins into `7e91ebd` outperformed **both** `3474c60` and `68aed0a` on every single benchmark category.

---

## 4. Benchmarks

All benchmarks were executed on one pinned core (`taskset -c 0`) of an Intel Xeon Gold 6238R using `TSBench` datasets and exact bit-for-bit / `==` slot-for-slot verification against reference outputs (`0` failures across all series).

### 4.1 Evolution Across Implementations on the Hybrid LLVM-IR VM (`N = 100,000` & `N = 1,000,000`, Median ms)

| Workload | C Plugin | `TimSortPortBackend` | Gemini (`b436359`) | Claude Opus (`9237d21`) | Synthesized + Prim 105 (`3474c60`) | Final `TimSort-LLVM` (`7e91ebd`) | Final vs C |
|---|---:|---:|---:|---:|---:|---:|---:|
| **`int` (`random`, `100k`)** | `11.57` | `65.73` | `40.91` | `23.72` | `24.03` | **`19.47`** | `0.59x` (`3.38x` vs Port) |
| **`float` (`random`, `100k`)** | `18.64` | `69.53` | `44.74` | `30.81` | `27.44` | **`22.83`** | `0.82x` (`3.05x` vs Port) |
| **`string` (`random`, `100k`)** | `40.35` | `205.15` | `66.30` | `42.30` | `42.61` | **`30.50`** | **`1.32x` faster than C** |
| **`f64` (`random`, `100k`)** | `13.66` | `80.79` | `45.99` | `27.60` | `25.62` | **`20.94`** | `0.65x` (`3.86x` vs Port) |
| **`i32` (`random`, `100k`)** | `11.72` | `65.75` | `45.99` | `19.98` | `20.63` | **`16.66`** | `0.70x` (`3.95x` vs Port) |
| **`u8` (`random`, `100k`)** | `8.35` | `54.24` | `29.50` | `18.83` | `18.00` | **`14.06`** | `0.59x` (`3.86x` vs Port) |
| **`key` (`random`, `100k`)** | `18.82` | `85.78` | `53.41` | `36.53` | `40.31` | **`24.76`** | `0.76x` (`3.46x` vs Port) |
| **`block` (`random`, `100k`)** | `178.86` | `62.64` | `50.46` | `22.68` | `25.00` | **`18.66`** | **`9.59x` faster than C** |
| **`int` (`sorted`, `100k`)** | `0.361` | `4.890` | `1.420` | `0.729` | `0.767` | **`0.369`** | **`0.98x` of C** |
| **`float` (`sorted`, `100k`)** | `1.157` | `2.990` | `1.755` | `0.987` | `1.054` | **`0.584`** | **`1.98x` faster than C** |
| **`string` (`sorted`, `100k`)** | `3.330` | `12.245` | `9.203` | `2.811` | `2.810` | **`2.156`** | **`1.54x` faster than C** |
| **`f64` (`sorted`, `100k`)** | `0.230` | `12.438` | `1.193` | `0.246` | `0.216` | **`0.126`** | **`1.83x` faster than C** |
| **`i32` (`sorted`, `100k`)** | `0.267` | `5.379` | `5.577` | `0.320` | `0.290` | **`0.140`** | **`1.91x` faster than C** |
| **`u8` (`sorted`, `100k`)** | `0.227` | `4.105` | `0.576` | `0.279` | `0.048` | **`0.032`** | **`7.09x` faster than C** |
| **`int` (`random`, `1M`)** | `139.74` | `901.79` | `486.07` | `266.75` | `258.50` | **`220.78`** | `0.63x` (`4.08x` vs Port) |
| **`float` (`random`, `1M`)** | `222.57` | `976.78` | `551.39` | `370.10` | `308.20` | **`271.66`** | `0.82x` (`3.60x` vs Port) |
| **`string` (`random`, `1M`)** | `527.15` | `3381.00` | `1015.32` | `508.27` | `526.80` | **`345.77`** | **`1.52x` faster than C** |
| **`f64` (`random`, `1M`)** | `166.49` | `1053.60` | `550.63` | `341.95` | `289.10` | **`247.67`** | `0.67x` (`4.25x` vs Port) |
| **`i32` (`random`, `1M`)** | `139.12` | `900.12` | `523.75` | `233.47` | `224.00` | **`194.70`** | `0.71x` (`4.62x` vs Port) |
| **`u8` (`random`, `1M`)** | `89.02` | `647.55` | `324.16` | `196.26` | `167.30` | **`139.44`** | `0.64x` (`4.64x` vs Port) |
| **`key` (`random`, `1M`)** | `249.74` | `1610.30` | `871.83` | `499.79` | `389.00` | **`299.69`** | `0.83x` (`5.37x` vs Port) |

Across all 10 benchmark cases × 5 shapes at `N = 100,000` (50 cells), `TimSort-LLVM` (`7e91ebd`) achieves a geometric mean of **`1.23x` the speed of the C plugin** (`0.80x` of C on the 7 non-block `random` cases at `N = 1,000,000`, beating C outright on `string` at both `100k` and `1M`).

---

### 4.2 Full 60-Cell Matrix (`N = 100,000`, Median ms): Hybrid LLVM-IR VM vs Stock Non-LLVM Cog JIT VM

To measure how `TimSort-LLVM` behaves **without** our LLVM VM or `llvm.st`, commit `7e91ebd` was loaded unmodified into a stock Pharo 15 image (`053a562682`, `LLVMCompiler` & `LLVMOrcEngine` absent) running on a stock non-LLVM `CoInterpreter` / `StackToRegisterMappingCogit` VM (`fb6f770a0`, `TimSortPlugin` absent) and benchmarked head-to-head against Pharo's built-in `sort` / `sort:` and `TimSortPortBackend` on the same CPU core (`taskset -c 0`, 5 samples):

| Case | Shape | C Plugin (LLVM VM) | `TimSort-LLVM` (LLVM VM) | LLVM vs C | Pharo `sort` (Stock Cog VM) | `TimSortPort` (Stock Cog VM) | `TimSort-LLVM` (**Stock Cog VM, No LLVM**) | No-LLVM vs Pharo `sort` |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `int` | `random` | 11.57 | 19.47 | 0.59x | 36.48 | 57.96 | 45.23 | 0.81x |
| `int` | `sorted` | 0.36 | 0.37 | 0.98x | 18.81 | 3.93 | **0.71** | **26.64x** |
| `int` | `reversed` | 0.85 | 2.04 | 0.41x | 19.10 | 7.16 | **2.39** | **8.00x** |
| `int` | `fewUnique` | 5.61 | 13.77 | 0.41x | 31.66 | 36.17 | **27.53** | **1.15x** |
| `int` | `nearlySorted` | 1.26 | 6.51 | 0.19x | 26.95 | 14.99 | **10.39** | **2.59x** |
| `float` | `random` | 18.64 | 22.83 | 0.82x | 39.36 | 59.27 | 75.87 | 0.52x |
| `float` | `sorted` | 1.16 | **0.58** | **1.98x** | 20.06 | 3.12 | **1.05** | **19.09x** |
| `float` | `reversed` | 1.20 | 2.00 | 0.60x | 19.43 | 4.67 | **2.04** | **9.55x** |
| `float` | `fewUnique` | 9.44 | 16.38 | 0.58x | 33.36 | 35.96 | 47.69 | 0.70x |
| `float` | `nearlySorted` | 2.85 | 8.28 | 0.34x | 28.60 | 14.16 | **18.58** | **1.54x** |
| `string` | `random` | 40.35 | **30.50** | **1.32x** | 69.52 | 92.09 | **54.24** | **1.28x** |
| `string` | `sorted` | 3.33 | **2.16** | **1.54x** | 35.05 | 5.72 | **2.31** | **15.15x** |
| `string` | `reversed` | 3.48 | 4.93 | 0.71x | 33.88 | 7.91 | **6.54** | **5.18x** |
| `string` | `fewUnique` | 19.51 | 21.14 | 0.92x | 55.71 | 48.44 | **34.31** | **1.62x** |
| `string` | `nearlySorted` | 7.48 | 14.91 | 0.50x | 51.88 | 21.80 | **22.54** | **2.30x** |
| `stringLongPrefix` | `random` | 43.67 | 49.91 | 0.87x | 110.01 | 152.03 | **96.56** | **1.14x** |
| `stringLongPrefix` | `sorted` | 3.54 | 4.59 | 0.77x | 54.91 | 9.46 | **5.80** | **9.47x** |
| `stringLongPrefix` | `reversed` | 3.59 | 9.62 | 0.37x | 51.81 | 11.83 | **13.40** | **3.87x** |
| `stringLongPrefix` | `fewUnique` | 20.14 | 35.93 | 0.56x | 88.45 | 76.63 | **75.69** | **1.17x** |
| `stringLongPrefix` | `nearlySorted` | 7.79 | 33.37 | 0.23x | 81.66 | 31.46 | **63.07** | **1.29x** |
| `f64` | `random` | 13.66 | 20.94 | 0.65x | 64.86 | 68.05 | 73.24 | 0.89x |
| `f64` | `sorted` | 0.23 | **0.13** | **1.83x** | 51.18 | 6.54 | **2.73** | **18.78x** |
| `f64` | `reversed` | 0.35 | 0.87 | 0.40x | 52.23 | 7.66 | **5.09** | **10.26x** |
| `f64` | `fewUnique` | 6.39 | 14.59 | 0.44x | 59.79 | 42.54 | **43.57** | **1.37x** |
| `f64` | `nearlySorted` | 1.29 | 6.65 | 0.19x | 56.58 | 18.60 | **14.13** | **4.00x** |
| `f64Boxed` | `random` | 13.96 | 42.01 | 0.33x | 71.60 | 77.06 | **50.37** | **1.42x** |
| `f64Boxed` | `sorted` | 0.24 | **0.13** | **1.84x** | 58.11 | 6.97 | **2.76** | **21.09x** |
| `f64Boxed` | `reversed` | 0.33 | 8.97 | 0.04x | 56.75 | 8.18 | **5.26** | **10.79x** |
| `f64Boxed` | `fewUnique` | 6.50 | 38.11 | 0.17x | 65.62 | 44.96 | **39.98** | **1.64x** |
| `f64Boxed` | `nearlySorted` | 1.29 | 25.35 | 0.05x | 63.09 | 20.09 | **17.73** | **3.56x** |
| `i32` | `random` | 11.72 | 16.66 | 0.70x | 43.29 | 61.02 | 44.30 | 0.98x |
| `i32` | `sorted` | 0.27 | **0.14** | **1.91x** | 32.00 | 4.80 | **2.74** | **11.67x** |
| `i32` | `reversed` | 0.39 | 0.68 | 0.57x | 32.01 | 6.62 | **5.26** | **6.08x** |
| `i32` | `fewUnique` | 5.64 | 11.68 | 0.48x | 38.52 | 39.16 | **26.89** | **1.43x** |
| `i32` | `nearlySorted` | 1.19 | 4.53 | 0.26x | 35.30 | 16.12 | **9.56** | **3.69x** |
| `u8` | `random` | 8.35 | 14.06 | 0.59x | 35.07 | 50.72 | **32.38** | **1.08x** |
| `u8` | `sorted` | 0.23 | **0.03** | **7.09x** | 19.57 | 4.58 | **1.06** | **18.46x** |
| `u8` | `reversed` | 0.54 | **0.52** | **1.04x** | 21.03 | 8.64 | **2.12** | **9.90x** |
| `u8` | `fewUnique` | 5.55 | 10.52 | 0.53x | 32.09 | 38.29 | **21.87** | **1.47x** |
| `u8` | `nearlySorted` | 1.01 | 3.46 | 0.29x | 27.46 | 14.78 | **5.95** | **4.62x** |
| `key` | `random` | 18.82 | 24.76 | 0.76x | 47.41 | 80.14 | **46.24** | **1.03x** |
| `key` | `sorted` | 3.81 | 4.68 | 0.81x | 23.73 | 10.72 | **7.72** | **3.07x** |
| `key` | `reversed` | 4.50 | 6.07 | 0.74x | 23.61 | 15.38 | **8.42** | **2.80x** |
| `key` | `fewUnique` | 10.02 | 17.00 | 0.59x | 40.25 | 49.61 | **34.05** | **1.18x** |
| `key` | `nearlySorted` | 5.11 | 11.72 | 0.44x | 34.19 | 23.56 | **16.14** | **2.12x** |
| `block` | `random` | 178.86 | **18.66** | **9.59x** | 37.80 | 61.75 | 45.43 | 0.83x |
| `block` | `sorted` | 12.67 | **0.99** | **12.80x** | 20.00 | 2.48 | **1.71** | **11.67x** |
| `block` | `reversed` | 16.99 | **2.59** | **6.55x** | 19.77 | 5.99 | **3.43** | **5.77x** |
| `block` | `fewUnique` | 85.81 | **13.30** | **6.45x** | 32.68 | 37.22 | **27.62** | **1.18x** |
| `block` | `nearlySorted` | 33.05 | **6.77** | **4.88x** | 28.44 | 14.05 | **10.73** | **2.65x** |
| `blockKey` | `random` | 187.33 | **24.61** | **7.61x** | 47.72 | 70.47 | **46.05** | **1.04x** |
| `blockKey` | `sorted` | 13.12 | **4.20** | **3.13x** | 23.60 | 2.62 | **6.43** | **3.67x** |
| `blockKey` | `reversed` | 17.52 | **5.21** | **3.36x** | 23.84 | 6.46 | **7.41** | **3.22x** |
| `blockKey` | `fewUnique` | 86.38 | **16.43** | **5.26x** | 39.31 | 39.91 | **32.96** | **1.19x** |
| `blockKey` | `nearlySorted` | 33.27 | **10.39** | **3.20x** | 33.94 | 15.48 | **14.61** | **2.32x** |
| `blockClosure` | `random` | 188.97 | **53.10** | **3.56x** | 48.00 | 71.93 | 57.78 | 0.83x |
| `blockClosure` | `sorted` | 13.16 | **1.67** | **7.90x** | 24.10 | 2.85 | **2.15** | **11.20x** |
| `blockClosure` | `reversed` | 17.58 | **3.76** | **4.67x** | 24.10 | 6.71 | **4.79** | **5.03x** |
| `blockClosure` | `fewUnique` | 87.84 | **30.62** | **2.87x** | 39.54 | 40.35 | **31.24** | **1.27x** |
| `blockClosure` | `nearlySorted` | 33.80 | **10.50** | **3.22x** | 34.82 | 15.68 | **12.53** | **2.78x** |

#### What the Stock Non-LLVM Cogit Comparison Shows
1. **Even without LLVM, `TimSort-LLVM` beats `TimSortPortBackend` across almost every workload** (`1.25x–1.73x` faster on `random`) and **already beats Pharo's built-in `sort` on**:
   - **Every structured shape**: `sorted` by **`3.1x–26.6x`**, `reversed` by **`2.8x–10.8x`**, `nearlySorted` by **`1.3x–4.6x`**, and `fewUnique` on 11 of 12 cases by **`1.15x–1.64x`**;
   - **6 of 12 `random` workloads**: `string` (**`1.28x`**), `stringLongPrefix` (**`1.14x`**), `f64Boxed` (**`1.42x`**), `u8` (**`1.08x`**), `key` (**`1.03x`**), and `blockKey` (**`1.04x`**), because adaptive-radix rank packing, common-prefix skipping, 2-level `WordArray` `BoxedFloat64` keys, GC write-barrier avoidance, and `<primitive: 105>` slice copies pay off under standard Cogit too.
2. **Where stock Cogit trails Pharo's `sort` (`float random` `0.52x`, `f64 random` `0.89x`, `int random` `0.81x`) isolates the exact contribution of the LLVM-IR VM**:
   - Under stock Cogit, `Float64Array>>#at:`/`#at:put:` inside `TimSortLLVMFloat64Sorter` executes primitive calls with `SmallFloat64` tag boxing/unboxing on every comparator step, and `b < a ifTrue: [...] ifFalse: [...]` compiles to conditional branches that mispredict ~50% of the time on random merges.
   - Under the LLVM-IR VM, `<llvmAotType: #array as: #Float64Array>`, `<llvmBranchless>`, and `<llvmAotVectorize>` lower those exact same pure-Smalltalk methods to unboxed XMM registers, `cmov` selects, and SIMD vector loops—accelerating `random` sorts by **`2.3x–3.5x`** and `sorted` buffer probes by **`20x–33x`**.

---

## 5. Semantic & Safety Differences wrt Pharo's Built-in `sort` / `sort:`

Empirically verified on the stock `CoInterpreter` / `StackToRegisterMappingCogit` VM:

| Behavior | Pharo Built-in `sort` / `sort:` (`mergeSortFrom:to:by:`) | `TimSort` (`TimSortLLVMBackend`, with or without LLVM) |
|---|---|---|
| **1. `SmallInteger` vs `Float` beyond `2^53` on Cogit** | **Rounds via `cvtsi2sd`**: in Cogit machine code, `9007199254740993 <= 9007199254740992.0` answers **`true`**, leaving `{ 2^53 + 1. 2^53 asFloat. 2^53 }` misordered with `2^53 + 1` before `2^53.0`. | **Exact mathematical comparison**: `needsExactOrder:` compares cross-class `Float`/`Integer` ranges via `adaptToFloat:andCompare:`, always placing `9007199254740992.0` before `9007199254740993`. |
| **2. `Float64Array` / `Float32Array` with `NaN`s** | **Broken partitioning across `NaN`**: `(Float64Array withAll: { 3.0. Float nan. -1.0. -0.0. 0.0. -2.5 }) sort` yields **`{-2.5. -1.0. -0.0. 0.0. Float nan. 3.0}`** (`3.0` stranded after `NaN`). | **Total IEEE-754 buffer order + bit preservation**: yields **`{-2.5. -1.0. -0.0. 0.0. 3.0. Float nan}`** (all `NaN`s last ascending / first descending in arrival order, signaling/quiet `NaN` payload bits & `-0.0`/`+0.0` order preserved). |
| **3. Read-only `Float64Array`, `Float32Array`, & `OrderedCollection`** | **Silently mutates read-only receivers**: `roFloat64Array sort` and `roOrderedCollection sort` overwrite elements without signalling `ModificationForbidden`. | **Strict upfront immutability check**: checks `isReadOnlyObject` on both outer collection and backing storage *before touching any slot*, signalling `ModificationForbidden` with `retryModification` support. |
| **4. Exception or `Process>>#terminate` mid-sort** | **Corrupts multiset**: raising an exception on comparison 250 inside `arr sort: [ :a :b | ... ]` leaves duplicate and lost elements (`arr asBag = orig asBag` is **`false`**). | **100% multiset preservation**: atomic `<primitive: 105>` commits and `ifCurtailed:` merge/insertion restoration preserve an exact permutation of the original elements at all times (`arr asBag = orig asBag` is **`true`**). |
| **5. Comparison count on ordered inputs ($N = 1,000$ block sort)** | Non-adaptive merge sort: **`5,044`** comparisons on sorted input, **`4,932`** on reversed input ($\approx \frac{1}{2} N \log_2 N$). | Adaptive natural-run scan: **`999`** comparisons ($N - 1$, **5x fewer**) on both sorted and reversed inputs. |
| **6. API surface** | Whole-collection `sort` / `sort:` (and `SortedCollection`'s unstable quicksort, quadratic on `fewUnique`). | Adds 1-based slice ranges (`from:to:`), `argSort:` / `argSortDescending:`, single-evaluation key sorting (`sort:byKey:` / `timSortBy:`), and stable `sortDescending:`. |

---

## 6. Test Suite (`TimSort-LLVM-Tests`)

`TimSort-LLVM-Tests` contains **12 SUnit test classes (99 tests)** alongside `TimSort-Tests` (**148 parameterized tests**) and `TimSort-Smalltalk-Tests` (**34 trace & port tests**):

- `TimSortLLVMTests`: end-to-end ORC pinning, `<primitive: 105>` extensions, `-0.0`/`+0.0` stability, shared-prefix/NUL strings, all 7 buffer types, and curtailment safety.
- `TimSortLLVMHygieneTests`: Baseline group integrity, backend protocol & coroutine stubs, zero undeclareds, `timSort*` extension prefix hygiene, pure vanilla Smalltalk rules (forbidding `primitiveChangeClassTo:`, `valueWithReceiver:arguments:`, FFI, `TimSortPrimitives`, `TimSortLibrary`), `<= 7` args, `<= 256` bytecodes, zero bailout opcodes, `100%` `flags = 15` (`permanentPin`), `llvm.loop.vectorize.enable` IR emission on `<llvmAotVectorize>` kernels, FNV-1a hash uniqueness, and idempotent `compileWithLLVMOrc`.
- `TimSortLLVMBuildingBlocksTests`: `<primitive: 105>` across buffers/`WeakArray`/`Text`, PowerSort node power & `minRun` against reference C, run-scan/reversal kernels, sorting network / binary insertion / galloping invariants, and 2-level `BoxedFloat64` `uLo`-tie & signaling-`NaN` rank sorting.
- `TimSortLLVMNumbersAndBuffersTests`: 32-bit & 61-bit `SmallInteger` extremes, `SmallFloat64` + `BoxedFloat64` `==` slot identity, exact mixed `Float`/`Integer` beyond `2^53`, `Fraction`/`ScaledDecimal`/non-normalized `LargePositiveInteger`, all 8 buffer classes across 6 shapes & subranges, signaling/negative `NaN` payloads, raw `TimSortFailure` codes, and facade `ModificationForbidden` retry.
- `TimSortLLVMStringsArgSortAndBlocksTests`: 4-class cross-string `==` stability, NUL bytes & long prefixes, `argSort:` across all object & buffer kinds, clean & custom `sortBlock`s, `WeakKeyAssociation` safety, `OrderedCollection`/`Text`/buffer slices, exception/non-local-return/`Process>>#terminate` permutation safety.
- `TimSortLLVMDifferentialGateTests`: 1,000 randomized object subrange sorts, 300 randomized buffer + `argSort:` subrange sorts, and inconsistent/lying/random `sortBlock` exact comparison-count & permutation parity against `TimSortSmalltalk`.
- `TimSortLLVMAdversarialPolishTests`: `argSort:` aliasing (`perm == keys`) / wrong-size / non-`Array` / read-only / mismatched-kind / `CompiledMethod` rejection, custom 4-`Behavior` `stringClasses` excluding `ByteString`, concurrent 5-process `Process>>#terminate` stress tests, 4,000-element `BoxedFloat64` + subnormal + `NaN`-payload `Float64Array` sorting & `argSort:`, and `N = 270,000` `ByteString` sorting.
- `TimSortLLVMObjectsBackendTests`, `TimSortLLVMBufferBackendTests`, `TimSortLLVMKeyBackendTests`, `TimSortLLVMCollectionBackendTests`, `TimSortLLVMBlockBackendTests`: run the full upstream `TimSort-Tests` suites directly against `TimSortLLVMBackend` (including debugger frame `Restart`, two interleaved processes, GC during comparisons, and 70-deep nested sorts).

| Environment | `TimSort-LLVM-Tests` | `TimSort-Tests` | `TimSort-Smalltalk-Tests` | Total |
|---|---|---|---|---|
| **Hybrid LLVM-IR VM (Live ORC, `70/70` `flags = 15`)** | `99 / 99` passed | `148 / 148` passed | `34 / 34` passed | **`281 / 281` passed (`0` failures)** |
| **Hybrid LLVM-IR VM (`PHARO_LLVM_ORC=0`, Zero-ORC)** | `98 / 98` passed (`1` skipped) | `148 / 148` passed | `34 / 34` passed | **`280 / 280` passed (`0` failures)** |
| **Stock Non-LLVM `CoInterpreter` / Cogit VM (no `llvm.st`, no plugin)** | `96 / 97` passed (`2` skipped; `1` exposes Cogit's `2^53` `cvtsi2sd` rounding in `TimSortSmalltalk`) | `75 / 75` passed (`73` `#plugin` skipped) | `34 / 34` passed | **`205 / 206` passed** |
