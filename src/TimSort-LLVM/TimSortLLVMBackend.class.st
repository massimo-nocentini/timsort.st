"
I am a pure vanilla Smalltalk backend for `TimSort`, accelerated with declarative `llvm.st` pragmas (`<llvmAot>`, `<llvmAotVectorize>`, `<llvmBranchless>`, `<llvmAotType:as:>`) and live LLVM ORC compilation.
I use zero custom C plugins, zero `primitiveChangeClassTo:` bit-punning, zero reflection hacks, and zero core class extensions.

```smalltalk
TimSortLLVMBackend compileWithLLVMOrc.
TimSort testHook: #backend value: TimSortLLVMBackend.
TimSort sort: #( 3 1 2 ) copy. ""#(1 2 3)""
```

## Architecture
- **`WordArray`, `IntegerArray`, 32-bit-range `SmallInteger` `Array`, `DoubleByteArray`**: sorted via `TimSortLLVMWordSorter` (branchless 4-element sorting network + dual-ended pairwise merges + 2x-unrolled batched branchless merges + vectorized sorted-run probes).
- **`ByteArray`**: sorted directly via `TimSortLLVMByteSorter` (zero copy to `WordArray`, 4x smaller cache footprint, vectorized `countOfBytes:` run probe).
- **`Float64Array`, `SmallFloat64` `Array`, `Float32Array`**: sorted directly in unboxed `Float64Array` via `TimSortLLVMFloat64Sorter` (zero double-to-key encode/decode, zero GC write barriers, exact `-0.0`/`+0.0` stability, clean fallback for NaN/Infinity/boxed-range doubles).
- **Large-range `SmallInteger` `Array`, `DoubleWordArray` (`< 2^60`)**: sorted directly via `TimSortLLVMSmallIntegerSorter`.
- **Strings & `argSort:`**: adaptive-radix multi-level packed `(rank << indexBits) | position` sorting (`TimSortLLVMStringRanks`, `TimSortLLVMIntegerRanks`) with automatic common-prefix skipping.
- **`sort:from:to:with:`**: recognizes `[ :a :b | a <= b ]` / `[ :a :b | a >= b ]` by bytecodes to route numeric/string arrays into the native LLVM engines, and uses `TimSortLLVMBlockSorter` (temp-resident Pass 2 JIT loops with `minRun = 32..64` and `ifCurtailed:` safety) for arbitrary user blocks.

Every `<llvmAot>` kernel stays <= 256 bytecodes and <= 7 arguments with a unique bytecode hash so 100% of kernels are permanently pinned in ORC (`pipelineMode: 'default'`).
"
Class {
	#name : 'TimSortLLVMBackend',
	#superclass : 'Object',
	#category : 'TimSort-LLVM-Backend',
	#package : 'TimSort-LLVM',
	#tag : 'Backend'
}

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> sortObjects: anArray from: start to: stop descending: aBoolean stringClasses: classes [

	| count first |
	(self failureFor: anArray from: start to: stop) ifNotNil: [ :failure | ^ failure ].
	count := stop - start + 1.
	count < 2 ifTrue: [ ^ anArray ].
	first := (anArray at: start) class.
	(first == SmallInteger or: [ first == SmallFloat64 ]) ifTrue: [
		((self isExactlyComparable: (anArray at: start) with: (anArray at: stop)) and: [
			 self sortRunOf: anArray from: start to: stop descending: aBoolean ]) ifTrue: [ ^ anArray ].
		(TimSortLLVMCodec indexIn: anArray from: start to: stop ofOtherThan: first) > stop ifTrue: [
			^ first == SmallInteger
				  ifTrue: [ self sortIntegers: anArray from: start count: count descending: aBoolean ]
				  ifFalse: [ self sortFloats: anArray from: start count: count descending: aBoolean ] ] ].
	(self sortRunOfStrings: anArray from: start to: stop descending: aBoolean) ifTrue: [ ^ anArray ].
	(self areStrings: anArray from: start to: stop classes: classes) ifTrue: [
		^ self sortStrings: anArray from: start count: count descending: aBoolean ].
	^ self
		  sort: anArray
		  from: start
		  to: stop
		  comparingWith: (TimSortPortBackend sortBlockFor: anArray from: start to: stop descending: aBoolean)
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> sortBuffer: aBuffer kind: kind from: start to: stop descending: aBoolean [

	| count |
	(self failureFor: aBuffer from: start to: stop) ifNotNil: [ :failure | ^ failure ].
	(TimSort kindOf: aBuffer) = kind ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	count := stop - start + 1.
	count < 2 ifTrue: [ ^ aBuffer ].
	kind = TimSort kindFloat64 ifTrue: [ ^ self sortDoubles: aBuffer from: start count: count descending: aBoolean ].
	kind = TimSort kindFloat32 ifTrue: [ ^ self sortSingles: aBuffer from: start count: count descending: aBoolean ].
	kind = TimSort kindUInt8 ifTrue: [ ^ self sortBytes: aBuffer from: start count: count descending: aBoolean ].
	kind = TimSort kindUInt32 ifTrue: [ ^ self sortUInt32: aBuffer from: start count: count descending: aBoolean ].
	kind = TimSort kindInt32 ifTrue: [ ^ self sortInt32: aBuffer from: start count: count descending: aBoolean ].
	kind = TimSort kindUInt16 ifTrue: [ ^ self sortUInt16: aBuffer from: start count: count descending: aBoolean ].
	^ self sortLongs: aBuffer from: start count: count descending: aBoolean
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> argSort: keys kind: kindOrNil into: perm from: start to: stop descending: aBoolean stringClasses: classes [

	| count sorter |
	(self failureForIndices: perm from: start to: stop) ifNotNil: [ :failure | ^ failure ].
	count := stop - start + 1.
	(keys == perm or: [ perm size ~= count or: [ kindOrNil notNil and: [ (TimSort kindOf: keys) ~= kindOrNil ] ] ])
		ifTrue: [ ^ TimSortFailure on: #'bad argument' ].
	(start < 1 or: [ stop > keys size ]) ifTrue: [ ^ TimSortFailure on: #'bad index' ].
	count < 2 ifTrue: [
		count = 1 ifTrue: [ perm at: 1 put: start ].
		^ perm ].
	sorter := kindOrNil
		          ifNil: [ self indexSorterOfObjects: keys from: start count: count descending: aBoolean classes: classes ]
		          ifNotNil: [ self indexSorterOfBuffer: keys kind: kindOrNil from: start count: count descending: aBoolean ].
	sorter ifNotNil: [ ^ sorter sortInto: perm ].
	^ TimSortPortBackend
		  argSort: keys
		  kind: kindOrNil
		  into: perm
		  from: start
		  to: stop
		  descending: aBoolean
		  stringClasses: classes
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> sort: aCollection from: start to: stop with: aSortBlock [

	| descending first count |
	(stop > start and: [ aCollection class == Array and: [ (descending := self naturalOrderOf: aSortBlock) notNil ] ]) ifTrue: [
		count := stop - start + 1.
		first := (aCollection at: start) class.
		((first == SmallInteger or: [ first == SmallFloat64 ]) and: [
			 (TimSortLLVMCodec indexIn: aCollection from: start to: stop ofOtherThan: first) > stop ]) ifTrue: [
			(self sortRunOf: aCollection from: start to: stop descending: descending) ifTrue: [ ^ aCollection ].
			^ first == SmallInteger
				  ifTrue: [ self sortIntegers: aCollection from: start count: count descending: descending ]
				  ifFalse: [ self sortFloats: aCollection from: start count: count descending: descending ] ].
		(self areStrings: aCollection from: start to: stop classes: TimSort stringClasses) ifTrue: [
			(self sortRunOfStrings: aCollection from: start to: stop descending: descending) ifTrue: [ ^ aCollection ].
			^ self sortStrings: aCollection from: start count: count descending: descending ] ].
	^ self sort: aCollection from: start to: stop comparingWith: aSortBlock
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> coroutinesAvailable [

	^ false
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> blockSortNew: n descending: aBoolean [

	^ TimSortFailure on: #'unsupported operation'
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> blockSortNext: id answer: anInteger [

	^ TimSortFailure on: #'unsupported operation'
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> blockSortPermutation: id into: perm [

	^ TimSortFailure on: #'unsupported operation'
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> blockSortFree: id [

	^ TimSortFailure on: #'unsupported operation'
]

{ #category : 'backend protocol' }
TimSortLLVMBackend class >> blockSortLive [

	^ 0
]

{ #category : 'compiling' }
TimSortLLVMBackend class >> kernelClasses [

	^ {
		  TimSortLLVMBaseSorter class.
		  TimSortLLVMWordSorter class.
		  TimSortLLVMByteSorter class.
		  TimSortLLVMFloat64Sorter class.
		  TimSortLLVMSmallIntegerSorter class.
		  TimSortLLVMCodec class }
]

{ #category : 'compiling' }
TimSortLLVMBackend class >> kernels [

	^ self kernelClasses flatCollect: [ :class |
		  (class methods select: [ :method | method hasPragmaNamed: #llvmAot ])
			  asSortedCollection: [ :a :b | a selector <= b selector ] ]
]

{ #category : 'compiling' }
TimSortLLVMBackend class >> compileWithLLVMOrc [
	"Compile and install all <llvmAot> kernels at O3 using pipelineMode 'default' (idempotent)."

	| summary engine start mode |
	summary := Dictionary newFromPairs: {
			           #available. false.
			           #installed. OrderedCollection new.
			           #failed. OrderedCollection new.
			           #milliseconds. 0 }.
	start := Time millisecondClockValue.
	engine := self orcEngine ifNil: [ ^ summary ].
	summary at: #available put: true.
	mode := engine pipelineMode.
	[
	engine pipelineMode: 'default'.
	self kernels do: [ :method |
		[
		(engine isMethodInstalled: method) ifFalse: [ engine compileAndInstall: method optLevel: 3 ].
		(summary at: #installed) add: method ]
			on: Error
			do: [ :error | (summary at: #failed) add: method -> error messageText ] ] ] ensure: [ engine pipelineMode: mode ].
	summary at: #milliseconds put: Time millisecondClockValue - start.
	^ summary
]

{ #category : 'compiling' }
TimSortLLVMBackend class >> orcEngine [

	| engine |
	(self environment at: #LLVMCompiler ifAbsent: [ nil ]) ifNotNil: [ :compiler | compiler install ].
	engine := (self environment at: #LLVMOrcEngine ifAbsent: [ ^ nil ]) default.
	^ [
	  engine enable.
	  engine isEnabled
		  ifTrue: [ engine ]
		  ifFalse: [ nil ] ]
		  on: Error
		  do: [ :error | nil ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> failureFor: aCollection from: start to: stop [

	aCollection isReadOnlyObject ifTrue: [ ^ TimSortFailure on: #'no modification' ].
	^ (start >= 1 and: [ stop <= aCollection size and: [ start <= (stop + 1) ] ]) ifFalse: [
		  TimSortFailure on: #'bad index' ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> failureForIndices: perm from: start to: stop [

	perm isReadOnlyObject ifTrue: [ ^ TimSortFailure on: #'no modification' ].
	^ perm isArray ifFalse: [ TimSortFailure on: #'bad argument' ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> isExactlyComparable: aNumber with: anotherNumber [

	^ { aNumber. anotherNumber } allSatisfy: [ :each |
		  (each class == SmallInteger or: [ each class == SmallFloat64 ]) and: [
			  each between: -9007199254740992 and: 9007199254740992 ] ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> areStrings: anArray from: start to: stop classes: classes [

	| stringClasses |
	stringClasses := classes ifNil: [ TimSort stringClasses ].
	^ TimSortLLVMCodec are: anArray from: start to: stop instancesOf: stringClasses
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> naturalOrderOf: aSortBlock [

	(self is: aSortBlock compiledAs: [ :a :b | a <= b ]) ifTrue: [ ^ false ].
	(self is: aSortBlock compiledAs: [ :a :b | a >= b ]) ifTrue: [ ^ true ].
	^ nil
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> is: aSortBlock compiledAs: aBlock [

	| code reference offset |
	aSortBlock class == aBlock class ifFalse: [ ^ false ].
	code := aSortBlock compiledBlock.
	reference := aBlock compiledBlock.
	(code numArgs = 2 and: [
		 code numTemps = reference numTemps and: [
			 code endPC - code initialPC = (reference endPC - reference initialPC) ] ]) ifFalse: [ ^ false ].
	offset := code initialPC - reference initialPC.
	^ (reference initialPC to: reference endPC) allSatisfy: [ :pc | (reference at: pc) = (code at: pc + offset) ]
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sort: aCollection from: start to: stop comparingWith: aSortBlock [

	^ TimSortLLVMBlockSorter new sort: aCollection from: start to: stop with: aSortBlock
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortRunOf: anArray from: start to: stop descending: aBoolean [

	| end count sorted |
	(TimSortLLVMCodec endOfRunIn: anArray from: start to: stop descending: aBoolean) = stop ifTrue: [ ^ true ].
	end := start + 8 min: stop.
	(TimSortLLVMCodec endOfRunIn: anArray from: start to: end descending: aBoolean not) = end ifFalse: [ ^ false ].
	count := stop - start + 1.
	sorted := Array new: count.
	(TimSortLLVMCodec isReversed: anArray from: start to: stop descending: aBoolean into: sorted indices: false) ifFalse: [ ^ false ].
	anArray replaceFrom: start to: stop with: sorted startingAt: 1.
	^ true
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortRunOfStrings: anArray from: start to: stop descending: aBoolean [

	| count sorted |
	(TimSortLLVMCodec isByteStringRun: anArray from: start to: stop descending: aBoolean) ifTrue: [ ^ true ].
	(TimSortLLVMCodec isByteStringRun: anArray from: start to: stop descending: aBoolean not) ifFalse: [ ^ false ].
	count := stop - start + 1.
	sorted := TimSortLLVMCodec reverseByteStrings: anArray from: start to: stop into: (Array new: count) indices: false.
	anArray replaceFrom: start to: stop with: sorted startingAt: 1.
	^ true
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortIntegers: anArray from: start count: count descending: aBoolean [

	| words base range sorted |
	words := WordArray new: count.
	base := -2147483648.
	(TimSortLLVMCodec put: anArray from: start minus: base into: words count: count) ifFalse: [
		range := TimSortLLVMCodec rangeOf: anArray from: start to: start + count - 1 into: (Array new: 2).
		base := range first.
		(range last - base <= 16rFFFFFFFF and: [
			 TimSortLLVMCodec put: anArray from: start minus: base into: words count: count ]) ifFalse: [
			^ self sortLargeIntegers: anArray from: start count: count descending: aBoolean ] ].
	TimSortLLVMWordSorter sort: words count: count.
	sorted := Array new: count.
	TimSortLLVMCodec
		put: words
		plus: base
		into: sorted
		from: (aBoolean ifTrue: [ count ] ifFalse: [ 1 ])
		step: (aBoolean ifTrue: [ -1 ] ifFalse: [ 1 ])
		count: count.
	^ anArray replaceFrom: start to: start + count - 1 with: sorted startingAt: 1
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortLargeIntegers: anArray from: start count: count descending: aBoolean [

	| integers |
	integers := Array new: count.
	integers replaceFrom: 1 to: count with: anArray startingAt: start.
	TimSortLLVMSmallIntegerSorter sort: integers count: count.
	aBoolean ifTrue: [
		| reversed |
		reversed := Array new: count.
		TimSortLLVMCodec isReversed: integers from: 1 to: count descending: true into: reversed indices: false.
		integers := reversed ].
	^ anArray replaceFrom: start to: start + count - 1 with: integers startingAt: 1
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortFloats: anArray from: start count: count descending: aBoolean [
	"Sort SmallFloat64 elements directly inside an unboxed Float64Array, preserving -0.0/+0.0 order."

	| floats hasZero origCopy sorted |
	floats := TimSortLLVMCodec putFloats: anArray from: start into: (Float64Array new: count) count: count.
	hasZero := TimSortLLVMCodec scanDoubles: floats count: count.
	hasZero < 0 ifTrue: [
		^ self
			  sort: anArray
			  from: start
			  to: start + count - 1
			  comparingWith: (TimSortPortBackend sortBlockFor: anArray from: start to: start + count - 1 descending: aBoolean) ].
	hasZero > 0 ifTrue: [
		origCopy := TimSortLLVMCodec copyDoubles: floats into: (Float64Array new: count) count: count ].
	TimSortLLVMFloat64Sorter sort: floats count: count.
	sorted := TimSortLLVMCodec
		          takeFloats: floats
		          into: (Array new: count)
		          from: (aBoolean ifTrue: [ count ] ifFalse: [ 1 ])
		          step: (aBoolean ifTrue: [ -1 ] ifFalse: [ 1 ])
		          count: count.
	hasZero > 0 ifTrue: [
		TimSortLLVMCodec
			restoreZeroSignsFrom: origCopy
			count: count
			into: sorted
			ascending: floats
			descending: aBoolean ].
	^ anArray replaceFrom: start to: start + count - 1 with: sorted startingAt: 1
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortStrings: anArray from: start count: count descending: aBoolean [

	| indices sorted |
	indices := (TimSortLLVMStringRanks on: anArray offset: start - 1 count: count descending: aBoolean) sortInto: (Array new: count).
	sorted := TimSortLLVMCodec permute: anArray by: indices into: (Array new: count) count: count.
	^ anArray replaceFrom: start to: start + count - 1 with: sorted startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortBytes: aBuffer from: start count: count descending: aBoolean [
	"Direct ByteArray TimSort: zero widening to WordArray, vectorized sorted-run probe, atomic replaceFrom: commit."

	| stop bytes |
	stop := start + count - 1.
	(TimSortLLVMCodec isByteRun: aBuffer from: start to: stop descending: aBoolean) ifTrue: [ ^ aBuffer ].
	bytes := ByteArray new: count.
	bytes replaceFrom: 1 to: count with: aBuffer startingAt: start.
	(TimSortLLVMCodec isByteRun: bytes from: 1 to: count descending: aBoolean not)
		ifTrue: [
			bytes := TimSortLLVMCodec reverseBytes: bytes into: (ByteArray new: count) count: count ]
		ifFalse: [
			TimSortLLVMByteSorter sort: bytes count: count.
			aBoolean ifTrue: [
				bytes := TimSortLLVMCodec reverseBytes: bytes into: (ByteArray new: count) count: count ] ].
	^ aBuffer replaceFrom: start to: stop with: bytes startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortUInt32: aBuffer from: start count: count descending: aBoolean [

	| stop words |
	stop := start + count - 1.
	(TimSortLLVMCodec isWordRun: aBuffer from: start to: stop descending: aBoolean) ifTrue: [ ^ aBuffer ].
	words := WordArray new: count.
	words replaceFrom: 1 to: count with: aBuffer startingAt: start.
	(TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean not)
		ifTrue: [
			words := TimSortLLVMCodec reverseWords: words into: (WordArray new: count) count: count ]
		ifFalse: [
			TimSortLLVMWordSorter sort: words count: count.
			aBoolean ifTrue: [
				words := TimSortLLVMCodec reverseWords: words into: (WordArray new: count) count: count ] ].
	^ aBuffer replaceFrom: start to: stop with: words startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortInt32: aBuffer from: start count: count descending: aBoolean [
	"Vanilla Smalltalk IntegerArray sort: primitive WordArray copy-in + SIMD sign flip + vectorized sorted-run probe."

	| words reversed |
	words := WordArray new: count.
	words replaceFrom: 1 to: count with: aBuffer startingAt: start.
	TimSortLLVMCodec flipSigns: words count: count.
	(TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean) ifTrue: [ ^ aBuffer ].
	reversed := TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean not.
	reversed ifFalse: [
		TimSortLLVMWordSorter sort: words count: count.
		reversed := aBoolean ].
	[
	reversed
		ifTrue: [ self writeWords: words intoInt32: aBuffer from: start + count - 1 step: -1 count: count ]
		ifFalse: [ self writeWords: words intoInt32: aBuffer from: start step: 1 count: count ] ] valueUnpreemptively.
	^ aBuffer
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> writeWords: words intoInt32: aBuffer from: first step: step count: count [

	| i dst bias |
	bias := 16r80000000.
	dst := first.
	i := 1.
	[ i <= count ] whileTrue: [
		aBuffer at: dst put: (words at: i) - bias.
		dst := dst + step.
		i := i + 1 ]
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortUInt16: aBuffer from: start count: count descending: aBoolean [

	| words reversed |
	words := WordArray new: count.
	1 to: count do: [ :i | words at: i put: (aBuffer at: start + i - 1) ].
	(TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean) ifTrue: [ ^ aBuffer ].
	reversed := TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean not.
	reversed ifFalse: [
		TimSortLLVMWordSorter sort: words count: count.
		reversed := aBoolean ].
	reversed ifTrue: [
		words := TimSortLLVMCodec reverseWords: words into: (WordArray new: count) count: count ].
	[
	1 to: count do: [ :i | aBuffer at: start + i - 1 put: (words at: i) ] ] valueUnpreemptively.
	^ aBuffer
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortLongs: aBuffer from: start count: count descending: aBoolean [

	| keys out |
	keys := Array new: count.
	1 to: count do: [ :i |
		| v |
		v := aBuffer at: start + i - 1.
		v class == SmallInteger ifFalse: [
			^ TimSortPortBackend sortBuffer: aBuffer kind: TimSort kindUInt64 from: start to: start + count - 1 descending: aBoolean ].
		keys at: i put: v ].
	TimSortLLVMSmallIntegerSorter sort: keys count: count.
	out := DoubleWordArray new: count.
	aBoolean
		ifTrue: [ 1 to: count do: [ :i | out at: count - i + 1 put: (keys at: i) ] ]
		ifFalse: [ 1 to: count do: [ :i | out at: i put: (keys at: i) ] ].
	^ aBuffer replaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortDoubles: aBuffer from: start count: count descending: aBoolean [
	"Direct unboxed Float64Array TimSort: zero bit-punning, zero key encoding, exact -0.0/+0.0 stability."

	| stop work hasZero origCopy out |
	stop := start + count - 1.
	(TimSortLLVMCodec isDoubleRun: aBuffer from: start to: stop descending: aBoolean) ifTrue: [ ^ aBuffer ].
	work := Float64Array new: count.
	((TimSortLLVMCodec isDoubleRun: aBuffer from: start to: stop descending: aBoolean not) and: [
		 (aBuffer at: start) * (aBuffer at: stop) > 0.0 ]) ifTrue: [
		TimSortLLVMCodec reverseDoubles: aBuffer from: start into: work count: count.
		self commitDoubles: work into: aBuffer at: start count: count.
		^ aBuffer ].
	(start = 1 and: [ count = aBuffer size ])
		ifTrue: [ TimSortLLVMCodec copyDoubles: aBuffer into: work count: count ]
		ifFalse: [ TimSortLLVMCodec copyDoubles: aBuffer from: start into: work at: 1 count: count ].
	hasZero := TimSortLLVMCodec scanDoubles: work count: count.
	hasZero < 0 ifTrue: [
		^ TimSortPortBackend sortBuffer: aBuffer kind: TimSort kindFloat64 from: start to: stop descending: aBoolean ].
	hasZero > 0 ifTrue: [
		origCopy := TimSortLLVMCodec copyDoubles: work into: (Float64Array new: count) count: count ].
	TimSortLLVMFloat64Sorter sort: work count: count.
	aBoolean
		ifTrue: [
			out := Float64Array new: count.
			TimSortLLVMCodec reverseDoubles: work from: 1 into: out count: count ]
		ifFalse: [ out := work ].
	hasZero > 0 ifTrue: [
		TimSortLLVMCodec
			restoreZeroSignsFrom: origCopy
			count: count
			into: out
			ascending: work
			descending: aBoolean ].
	self commitDoubles: out into: aBuffer at: start count: count.
	^ aBuffer
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> commitDoubles: src into: dst at: start count: count [

	[
	(start = 1 and: [ count = dst size ])
		ifTrue: [ TimSortLLVMCodec copyDoubles: src into: dst count: count ]
		ifFalse: [ TimSortLLVMCodec copyDoubles: src from: 1 into: dst at: start count: count ] ] valueUnpreemptively
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortSingles: aBuffer from: start count: count descending: aBoolean [
	"Widen Float32Array to Float64Array, sort directly via TimSortLLVMFloat64Sorter, and narrow back (zero bit-punning)."

	| work hasZero origCopy out |
	work := Float64Array new: count.
	TimSortLLVMCodec widenFloat32: aBuffer from: start into: work count: count.
	hasZero := TimSortLLVMCodec scanDoubles: work count: count.
	hasZero < 0 ifTrue: [
		^ TimSortPortBackend sortBuffer: aBuffer kind: TimSort kindFloat32 from: start to: start + count - 1 descending: aBoolean ].
	hasZero > 0 ifTrue: [
		origCopy := TimSortLLVMCodec copyDoubles: work into: (Float64Array new: count) count: count ].
	TimSortLLVMFloat64Sorter sort: work count: count.
	hasZero > 0 ifTrue: [
		| oriented |
		aBoolean
			ifTrue: [
				oriented := Float64Array new: count.
				TimSortLLVMCodec reverseDoubles: work from: 1 into: oriented count: count ]
			ifFalse: [ oriented := work ].
		TimSortLLVMCodec
			restoreZeroSignsFrom: origCopy
			count: count
			into: oriented
			ascending: work
			descending: aBoolean.
		out := Float32Array new: count.
		TimSortLLVMCodec narrowFloat64: oriented into: out from: 1 step: 1 count: count.
		^ aBuffer replaceFrom: start to: start + count - 1 with: out startingAt: 1 ].
	out := Float32Array new: count.
	TimSortLLVMCodec
		narrowFloat64: work
		into: out
		from: (aBoolean ifTrue: [ count ] ifFalse: [ 1 ])
		step: (aBoolean ifTrue: [ -1 ] ifFalse: [ 1 ])
		count: count.
	^ aBuffer replaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - keys' }
TimSortLLVMBackend class >> indexSorterOfObjects: keys from: start count: count descending: aBoolean classes: classes [

	| stop offset first integers |
	stop := start + count - 1.
	offset := start - 1.
	first := (keys at: start) class.
	(first == SmallInteger or: [ first == SmallFloat64 ]) ifTrue: [
		(TimSortLLVMCodec indexIn: keys from: start to: stop ofOtherThan: first) > stop ifFalse: [ ^ nil ].
		integers := first == SmallInteger
			            ifTrue: [ (Array new: count) replaceFrom: 1 to: count with: keys startingAt: start ]
			            ifFalse: [ TimSortLLVMCodec floatKeysOf: keys from: start count: count ].
		^ integers ifNotNil: [ TimSortLLVMIntegerRanks on: integers offset: offset count: count descending: aBoolean ] ].
	^ (self areStrings: keys from: start to: stop classes: classes) ifTrue: [
		  TimSortLLVMStringRanks on: keys offset: offset count: count descending: aBoolean ]
]

{ #category : 'private - keys' }
TimSortLLVMBackend class >> indexSorterOfBuffer: keys kind: kind from: start count: count descending: aBoolean [

	| integers |
	(kind = TimSort kindFloat64 or: [ kind = TimSort kindFloat32 ]) ifTrue: [
		integers := TimSortLLVMCodec floatKeysOf: keys from: start count: count.
		^ integers ifNotNil: [ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ] ].
	kind = TimSort kindUInt64 ifTrue: [
		integers := Array new: count.
		1 to: count do: [ :i |
			| v |
			v := keys at: start + i - 1.
			v class == SmallInteger ifFalse: [ ^ nil ].
			integers at: i put: v ].
		^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ].
	kind = TimSort kindUInt8 ifTrue: [
		integers := WordArray new: count.
		1 to: count do: [ :i | integers at: i put: (keys at: start + i - 1) ].
		^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ].
	kind = TimSort kindUInt16 ifTrue: [
		integers := WordArray new: count.
		1 to: count do: [ :i | integers at: i put: (keys at: start + i - 1) ].
		^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ].
	integers := WordArray new: count.
	integers replaceFrom: 1 to: count with: keys startingAt: start.
	kind = TimSort kindInt32 ifTrue: [ TimSortLLVMCodec flipSigns: integers count: count ].
	^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean
]
