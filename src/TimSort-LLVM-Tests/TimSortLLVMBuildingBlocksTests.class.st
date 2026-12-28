"
I unit-test the low-level building blocks of `TimSort-LLVM`:
- `*TimSort-LLVM` primitive-105 bulk-copy extensions (`timSortReplaceFrom:to:with:startingAt:`) across `Float64Array`, `Float32Array`, `IntegerArray`, `DoubleByteArray`, `DoubleWordArray`, `WeakArray`, and `Text`;
- PowerSort merge-tree node power (`TimSortLLVMBaseSorter class >> #powerOf:mid:to:count:`) and minimum run length (`TimSortLLVMBlockSorter class >> #minimumRunLengthFor:`) against reference C / `TimSortSmalltalkSorter`;
- Vectorized and scalar run-scanning & reversal kernels (`TimSortLLVMCodec`);
- 4-element branchless sorting networks (`sortFours:`), binary insertion (`insertInto:`), and galloping boundaries (`gallopUp:` / `gallopDown:`) across `TimSortLLVMWordSorter`, `TimSortLLVMByteSorter`, `TimSortLLVMFloat64Sorter`, and `TimSortLLVMSmallIntegerSorter`;
- Two-level IEEE-754 `(uHi32, uLo32)` rank sorting (`TimSortLLVMFloatRanks`) on `BoxedFloat64` ties differing only in `uLo`, `-0.0`/`+0.0`, and signaling/quiet `NaN` payloads.
"
Class {
	#name : 'TimSortLLVMBuildingBlocksTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'tests - extensions' }
TimSortLLVMBuildingBlocksTests >> testTimSortReplacePrimitiveAcrossBuffersAndCollections [

	| f64Src f64Dst f32Src f32Dst i32Src i32Dst u16Src u16Dst u64Src u64Dst weak text |
	"Float64Array: must preserve signaling NaN bits and -0.0 vs +0.0 bits"
	f64Src := Float64Array new: 4.
	f64Src basicAt: 1 put: 16r7FF0000000000001. "signaling NaN"
	f64Src at: 2 put: -0.0.
	f64Src at: 3 put: 0.0.
	f64Src at: 4 put: -42.5.
	f64Dst := Float64Array new: 6.
	self assert: (f64Dst timSortReplaceFrom: 2 to: 5 with: f64Src startingAt: 1) identicalTo: f64Dst.
	1 to: 4 do: [ :i |
		self assert: (f64Dst basicAt: i + 1) equals: (f64Src basicAt: i) ].

	"Float32Array: must preserve signaling/negative NaN payload bits"
	f32Src := Float32Array new: 3.
	f32Src basicAt: 1 put: 16rFFC00000.
	f32Src basicAt: 2 put: 16r7F800001.
	f32Src at: 3 put: -0.0.
	f32Dst := Float32Array new: 5.
	f32Dst timSortReplaceFrom: 2 to: 4 with: f32Src startingAt: 1.
	1 to: 3 do: [ :i |
		self assert: (f32Dst basicAt: i + 1) equals: (f32Src basicAt: i) ].

	"IntegerArray: signed 32-bit bulk copy"
	i32Src := IntegerArray withAll: #( -2147483648 -1 0 2147483647 ).
	i32Dst := IntegerArray new: 6.
	i32Dst timSortReplaceFrom: 2 to: 5 with: i32Src startingAt: 1.
	self assert: i32Dst asArray equals: #( 0 -2147483648 -1 0 2147483647 0 ).

	"DoubleByteArray and DoubleWordArray bulk copy"
	u16Src := DoubleByteArray withAll: #( 0 1 65535 ).
	u16Dst := DoubleByteArray new: 5.
	u16Dst timSortReplaceFrom: 2 to: 4 with: u16Src startingAt: 1.
	self assert: u16Dst asArray equals: #( 0 0 1 65535 0 ).

	u64Src := DoubleWordArray withAll: { 0. 1. (2 raisedTo: 63) }.
	u64Dst := DoubleWordArray new: 5.
	u64Dst timSortReplaceFrom: 2 to: 4 with: u64Src startingAt: 1.
	self assert: u64Dst asArray equals: { 0. 0. 1. (2 raisedTo: 63). 0 }.

	"WeakArray and Text fallback safety when replacing from an Array buffer"
	weak := WeakArray withAll: #( #x #y #z #w ).
	weak timSortReplaceFrom: 2 to: 3 with: #( #a #b #c ) startingAt: 2.
	self assert: (Array withAll: weak) equals: #( #x #b #c #w ).

	text := 'abcd' copy asText.
	text timSortReplaceFrom: 2 to: 3 with: { $Z. $Y } startingAt: 1.
	self assert: text string equals: 'aZYd'
]

{ #category : 'tests - policy' }
TimSortLLVMBuildingBlocksTests >> testBlockSorterMinimumRunLengthMatchesReferenceC [

	#(
		(0 0) (1 1) (2 2) (31 31) (63 63) (64 32) (65 33) (127 64)
		(128 32) (129 33) (255 64) (256 32) (257 33) (1000 63)
		(1024 32) (4095 64) (4096 32) (4097 33) (10000 40)
		(65535 64) (65536 32) (100000 49) (1000000 62)
		(1048576 32) (123456789 59) ) do: [ :pair |
		self
			assert: (TimSortLLVMBlockSorter minimumRunLengthFor: pair first)
			equals: pair second ]
]

{ #category : 'tests - policy' }
TimSortLLVMBuildingBlocksTests >> testBaseSorterPowerSortNodePowerMatchesReferenceC [

	#(
		(0 32 32 1000 5) (32 32 40 1000 4) (0 500 500 1000 1) (0 1 1 2 1)
		(0 10 90 100 1) (90 5 5 100 4) (0 64 64 100000 11) (1000 64 64 100000 10)
		(99800 100 100 100000 10) (12345 678 9012 30000 1)
		(0 1 1 1000000 20) (999998 1 1 1000000 20) ) do: [ :spec |
		| offset lenA lenB total expected start mid end |
		offset := spec at: 1.
		lenA := spec at: 2.
		lenB := spec at: 3.
		total := spec at: 4.
		expected := spec at: 5.
		start := offset + 1.
		mid := start + lenA.
		end := mid + lenB.
		self
			assert: (TimSortLLVMBaseSorter powerOf: start mid: mid to: end count: total)
			equals: expected ]
]

{ #category : 'tests - runs' }
TimSortLLVMBuildingBlocksTests >> testRunScanningAndReversalKernels [

	| arr target words bytes doubles |
	arr := #( 99 1 2 2 5 5 7 3 88 ) copy.
	self assert: (TimSortLLVMCodec endOfRunIn: arr from: 2 to: 8 descending: false) equals: 7.

	"Stable reversal of descending run with equal subruns preserves original arrival indices"
	arr := #( 5 5 4 3 3 3 1 ).
	target := Array new: arr size.
	self assert: (TimSortLLVMCodec isReversed: arr from: 1 to: 7 descending: false into: target indices: true).
	self assert: target equals: #( 7 4 5 6 3 1 2 ).

	words := WordArray withAll: (1 to: 40) asArray.
	self assert: (TimSortLLVMCodec isWordRun: words from: 1 to: 40 descending: false).
	self deny: (TimSortLLVMCodec isWordRun: words from: 1 to: 40 descending: true).

	bytes := ByteArray withAll: (40 to: 1 by: -1) asArray.
	self assert: (TimSortLLVMCodec isByteRun: bytes from: 1 to: 40 descending: true).
	self deny: (TimSortLLVMCodec isByteRun: bytes from: 1 to: 40 descending: false).

	doubles := Float64Array withAll: { -1.0e200. -1.5. -0.0. 0.0. 1.0e-200. 1.0e200. Float infinity }.
	self assert: (TimSortLLVMCodec isDoubleRun: doubles from: 1 to: doubles size descending: false).
	self deny: (TimSortLLVMCodec isDoubleRun: doubles from: 1 to: doubles size descending: true)
]

{ #category : 'tests - kernels' }
TimSortLLVMBuildingBlocksTests >> testSortingNetworkInsertAndGallopingKernels [

	| arr buf |
	arr := #( 99 40 10 30 20 80 50 70 60 -99 ) copy.
	buf := Array new: 8.
	TimSortLLVMSmallIntegerSorter sortFours: 8 of: arr from: 2 into: buf.
	self assert: buf equals: #( 10 20 30 40 50 60 70 80 ).

	"Binary insertion preserves sentinel bounds"
	arr := #( 999 30 10 20 20 5 40 15 -999 ) copy.
	TimSortLLVMSmallIntegerSorter insertInto: arr from: 2 sorted: 2 to: 8.
	self assert: arr equals: #( 999 5 10 15 20 20 30 40 -999 ).

	"gallopUp: finds first index > key; gallopDown: finds last index < key"
	arr := #( 10 20 20 20 20 30 40 40 50 ).
	self assert: (TimSortLLVMSmallIntegerSorter gallopUp: 5 in: arr from: 1 to: 10) equals: 1.
	self assert: (TimSortLLVMSmallIntegerSorter gallopUp: 20 in: arr from: 1 to: 10) equals: 6.
	self assert: (TimSortLLVMSmallIntegerSorter gallopUp: 55 in: arr from: 1 to: 10) equals: 10.
	self assert: (TimSortLLVMSmallIntegerSorter gallopDown: 20 in: arr from: 1 to: 10) equals: 1.
	self assert: (TimSortLLVMSmallIntegerSorter gallopDown: 40 in: arr from: 1 to: 10) equals: 6
]

{ #category : 'tests - floats' }
TimSortLLVMBuildingBlocksTests >> testTwoLevelFloatRanksPreservesStabilityZeroSignsAndNaNPayloads [

	| buf ranker ascPerm descPerm |
	"Construct Float64Array with BoxedFloat64 ties differing ONLY in low 32-bit mantissa word uLo, +-0.0, and 2 distinct signaling NaNs"
	buf := Float64Array new: 8.
	buf basicAt: 1 put: 16r54B0000000000005. "+big, uLo=5"
	buf basicAt: 2 put: 16r7FF0000000000002. "signaling NaN #1"
	buf basicAt: 3 put: 16r54B0000000000001. "+big, uLo=1 (same uHi as slot 1)"
	buf basicAt: 4 put: 16r8000000000000000. "-0.0"
	buf basicAt: 5 put: 16rD4B0000000000001. "-big, mag uLo=1"
	buf basicAt: 6 put: 16r0000000000000000. "+0.0"
	buf basicAt: 7 put: 16r7FF0000000000009. "signaling NaN #2"
	buf basicAt: 8 put: 16rD4B0000000000005. "-big, mag uLo=5 (more negative than slot 5)"

	ranker := TimSortLLVMFloatRanks onFloatBuffer: buf from: 1 count: 8 descending: false.
	self assert: ranker hasNaN.
	ascPerm := ranker sortInto: (Array new: 8).
	self assert: ascPerm equals: #( 8 5 4 6 3 1 2 7 ).

	ranker := TimSortLLVMFloatRanks onFloatBuffer: buf from: 1 count: 8 descending: true.
	descPerm := ranker sortInto: (Array new: 8).
	self assert: descPerm equals: #( 2 7 1 3 4 6 5 8 )
]
