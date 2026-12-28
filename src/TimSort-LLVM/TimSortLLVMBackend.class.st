"
I am a pure vanilla Smalltalk backend for `TimSort`, accelerated with declarative `llvm.st` pragmas (`<llvmAot>`, `<llvmAotVectorize>`, `<llvmBranchless>`, `<llvmAotType:as:>`) and live LLVM ORC compilation.
I use zero custom C plugins, zero `primitiveChangeClassTo:` bit-punning, zero reflection hacks, and only `*TimSort-LLVM` `timSortReplaceFrom:to:with:startingAt:` (`<primitive: 105>`) collection extensions.

```smalltalk
TimSortLLVMBackend compileWithLLVMOrc.
TimSort testHook: #backend value: TimSortLLVMBackend.
TimSort sort: #( 3 1 2 ) copy. ""#(1 2 3)""
```

## Architecture
- **`WordArray`, `IntegerArray`, 32-bit-range `SmallInteger` `Array`, `DoubleByteArray`**: sorted via `TimSortLLVMWordSorter` (branchless 4-element sorting network + dual-ended pairwise merges + 2x-unrolled batched branchless merges + vectorized sorted-run probes).
- **`ByteArray`**: sorted directly via `TimSortLLVMByteSorter` (zero copy to `WordArray`, 4x smaller cache footprint, vectorized `countOfBytes:` run probe).
- **`Float64Array`, `Float` `Array`, `Float32Array`**: `SmallFloat64`-range slices sort directly in unboxed `Float64Array` via `TimSortLLVMFloat64Sorter` (zero double-to-key encode/decode, zero GC write barriers, exact `-0.0`/`+0.0` stability), while `BoxedFloat64` (`1e100`..`1.79e308`), subnormal, `+-Infinity`, and `NaN`-payload slices sort via `TimSortLLVMFloatRanks` (2-level IEEE-754 `(uHi32, uLo32)` ranks with bit-exact NaN payload preservation).
- **Large-range `SmallInteger` `Array`, `DoubleWordArray` (`< 2^60`)**: sorted directly via `TimSortLLVMSmallIntegerSorter`.
- **Strings & `argSort:`**: adaptive-radix multi-level packed `(rank << indexBits) | position` sorting (`TimSortLLVMStringRanks`, `TimSortLLVMIntegerRanks`, `TimSortLLVMFloatRanks`) with automatic common-prefix skipping.
- **`sort:from:to:with:`**: recognizes clean `[ :a :b | a <= b ]`, `[ :a :b | a >= b ]`, `[ :a :b | a key <= b key ]`, and `[ :a :b | a key >= b key ]` blocks by bytecodes to route numeric, string, and `Association` collections into the native LLVM engines, and uses `TimSortLLVMBlockSorter` (temp-resident Pass 2 JIT loops with `minRun = 32..64` and `ifCurtailed:` safety) for arbitrary user blocks.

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
	(self
		 failureForObjects: anArray
		 from: start
		 to: stop
		 descending: aBoolean
		 classes: classes) ifNotNil: [ :failure | ^ failure ].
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
	(first == SmallFloat64 or: [ first == BoxedFloat64 ]) ifTrue: [
		(self trySortFloatObjects: anArray from: start count: count descending: aBoolean) ifTrue: [
			^ anArray ] ].
	((self includesByteStrings: classes) and: [
		 self sortRunOfStrings: anArray from: start to: stop descending: aBoolean ]) ifTrue: [ ^ anArray ].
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
	(self
		 failureForBuffer: aBuffer
		 kind: kind
		 from: start
		 to: stop
		 descending: aBoolean) ifNotNil: [ :failure | ^ failure ].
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
	(self
		 failureForArgSort: keys
		 kind: kindOrNil
		 into: perm
		 from: start
		 to: stop
		 descending: aBoolean
		 classes: classes) ifNotNil: [ :failure | ^ failure ].
	count := stop - start + 1.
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

	(TimSort canModify: aCollection) ifFalse: [ ^ aCollection ].
	TimSort check: aCollection from: start to: stop.
	stop - start < 1 ifTrue: [ ^ aCollection ].
	aCollection timSortItemsDo: [ :items :offset |
		self
			sortItems: items
			from: start + offset
			to: stop + offset
			with: aSortBlock ].
	^ aCollection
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
	(OSEnvironment current at: 'PHARO_LLVM_ORC' ifAbsent: [ '1' ]) = '0' ifTrue: [ ^ nil ].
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
TimSortLLVMBackend class >> failureForObjects: anArray from: start to: stop descending: aBoolean classes: classes [

	anArray class == Array ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(start isInteger and: [ stop isInteger ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(self isValidStringClasses: classes) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	anArray isReadOnlyObject ifTrue: [ ^ TimSortFailure on: #'no modification' ].
	^ (start >= 1 and: [ stop <= anArray size and: [ start <= (stop + 1) ] ]) ifFalse: [
		  TimSortFailure on: #'bad index' ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> failureForBuffer: aBuffer kind: kind from: start to: stop descending: aBoolean [

	(kind isInteger and: [ (TimSort kindOf: aBuffer) = kind ]) ifFalse: [
		^ TimSortFailure on: #'bad argument' ].
	(start isInteger and: [ stop isInteger ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	aBuffer isReadOnlyObject ifTrue: [ ^ TimSortFailure on: #'no modification' ].
	^ (start >= 1 and: [ stop <= aBuffer size and: [ start <= (stop + 1) ] ]) ifFalse: [
		  TimSortFailure on: #'bad index' ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> failureForArgSort: keys kind: kindOrNil into: perm from: start to: stop descending: aBoolean classes: classes [

	kindOrNil
		ifNil: [ keys class == Array ifFalse: [ ^ TimSortFailure on: #'bad argument' ] ]
		ifNotNil: [
			(kindOrNil isInteger and: [ (TimSort kindOf: keys) = kindOrNil ]) ifFalse: [
				^ TimSortFailure on: #'bad argument' ] ].
	perm class == Array ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(start isInteger and: [ stop isInteger ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	(self isValidStringClasses: classes) ifFalse: [ ^ TimSortFailure on: #'bad argument' ].
	perm isReadOnlyObject ifTrue: [ ^ TimSortFailure on: #'no modification' ].
	(start >= 1 and: [ stop <= keys size and: [ start <= (stop + 1) ] ]) ifFalse: [
		^ TimSortFailure on: #'bad index' ].
	^ (perm == keys or: [ perm size ~= (stop - start + 1) ]) ifTrue: [
		  TimSortFailure on: #'bad argument' ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> isValidStringClasses: classes [

	classes ifNil: [ ^ true ].
	(classes class == Array and: [ classes size = 4 ]) ifFalse: [ ^ false ].
	1 to: 4 do: [ :i | (classes at: i) isBehavior ifFalse: [ ^ false ] ].
	^ true
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> includesByteStrings: classes [

	^ classes isNil or: [
		  (classes identityIncludes: ByteString) and: [ classes identityIncludes: ByteSymbol ] ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> isExactlyComparable: aNumber with: anotherNumber [

	^ { aNumber. anotherNumber } allSatisfy: [ :each |
		  (each class == SmallInteger or: [ each class == SmallFloat64 ]) and: [
			  each between: -9007199254740992 and: 9007199254740992 ] ]
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> hasSameNonZeroSignIn: aFloatBuffer at: firstIndex and: lastIndex [

	| firstVal lastVal |
	firstVal := aFloatBuffer at: firstIndex.
	lastVal := aFloatBuffer at: lastIndex.
	^ (firstVal > 0.0 and: [ lastVal > 0.0 ]) or: [
		  firstVal < 0.0 and: [ lastVal < 0.0 ] ]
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
TimSortLLVMBackend class >> keyOrderOf: aSortBlock [

	((self is: aSortBlock compiledAs: [ :a :b | a key <= b key ]) and: [
		 (aSortBlock compiledBlock literalAt: 1) == #key ]) ifTrue: [ ^ false ].
	((self is: aSortBlock compiledAs: [ :a :b | a key >= b key ]) and: [
		 (aSortBlock compiledBlock literalAt: 1) == #key ]) ifTrue: [ ^ true ].
	^ nil
]

{ #category : 'private - checking' }
TimSortLLVMBackend class >> is: aSortBlock compiledAs: aBlock [

	| code reference offset |
	(aSortBlock isBlock and: [
		 aSortBlock numArgs = 2 and: [
			 aSortBlock numCopiedValues = 0 and: [ aSortBlock respondsTo: #compiledBlock ] ] ])
		ifFalse: [ ^ false ].
	code := aSortBlock compiledBlock.
	reference := aBlock compiledBlock.
	(code numArgs = 2 and: [
		 code numTemps = reference numTemps and: [
			 code endPC - code initialPC = (reference endPC - reference initialPC) ] ]) ifFalse: [ ^ false ].
	offset := code initialPC - reference initialPC.
	^ (reference initialPC to: reference endPC) allSatisfy: [ :pc | (reference at: pc) = (code at: pc + offset) ]
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> sortItems: items from: start to: stop with: aSortBlock [

	| descending count first |
	count := stop - start + 1.
	items class == Array ifTrue: [
		(descending := self naturalOrderOf: aSortBlock) ifNotNil: [
			first := (items at: start) class.
			(first == SmallInteger and: [
				 (TimSortLLVMCodec indexIn: items from: start to: stop ofOtherThan: SmallInteger) > stop ])
				ifTrue: [
					(self sortRunOf: items from: start to: stop descending: descending) ifTrue: [ ^ items ].
					^ self sortIntegers: items from: start count: count descending: descending ].
			(first == SmallFloat64 or: [ first == BoxedFloat64 ]) ifTrue: [
				(self trySortFloatObjects: items from: start count: count descending: descending) ifTrue: [
					^ items ] ].
			(self areStrings: items from: start to: stop classes: TimSort stringClasses) ifTrue: [
				(self sortRunOfStrings: items from: start to: stop descending: descending) ifTrue: [ ^ items ].
				^ self sortStrings: items from: start count: count descending: descending ] ].
		(descending := self keyOrderOf: aSortBlock) ifNotNil: [
			(self trySortAssociations: items from: start count: count descending: descending) ifTrue: [
				^ items ] ] ].
	^ self sort: items from: start to: stop comparingWith: aSortBlock
]

{ #category : 'private - objects' }
TimSortLLVMBackend class >> trySortAssociations: anArray from: start count: count descending: aBoolean [

	| stop keys sorter indices sorted |
	stop := start + count - 1.
	(TimSortLLVMCodec indexIn: anArray from: start to: stop ofOtherThan: Association) > stop
		ifFalse: [ ^ false ].
	keys := Array new: count.
	1 to: count do: [ :k | keys at: k put: (anArray at: start + k - 1) key ].
	sorter := self
		          indexSorterOfObjects: keys
		          from: 1
		          count: count
		          descending: aBoolean
		          classes: TimSort stringClasses.
	sorter ifNil: [ ^ false ].
	indices := sorter sortInto: (Array new: count).
	start > 1 ifTrue: [
		1 to: count do: [ :k | indices at: k put: (indices at: k) + start - 1 ] ].
	sorted := TimSortLLVMCodec permute: anArray by: indices into: (Array new: count) count: count.
	anArray replaceFrom: start to: stop with: sorted startingAt: 1.
	^ true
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
	"Sort SmallFloat64 elements directly inside an unboxed Float64Array, preserving -0.0/+0.0 order; fall back to 2-level IEEE-754 ranks for subnormal/infinite SmallFloat64s or block sorter when NaN is present."

	| floats hasZero origCopy sorted |
	floats := TimSortLLVMCodec putFloats: anArray from: start into: (Float64Array new: count) count: count.
	hasZero := TimSortLLVMCodec scanDoubles: floats count: count.
	hasZero < 0 ifTrue: [
		(self trySortFloatObjects: anArray from: start count: count descending: aBoolean) ifTrue: [
			^ anArray ].
		^ self
			  sort: anArray
			  from: start
			  to: start + count - 1
			  comparingWith: (TimSortPortBackend sortBlockFor: anArray from: start to: start + count - 1 descending: aBoolean) ].
	hasZero > 0 ifTrue: [
		origCopy := (Float64Array new: count) timSortReplaceFrom: 1 to: count with: floats startingAt: 1 ].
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
TimSortLLVMBackend class >> trySortFloatObjects: anArray from: start count: count descending: aBoolean [
	"Sort homogeneous non-NaN Float objects (SmallFloat64 and/or BoxedFloat64), preserving == slot identity on duplicate BoxedFloat64s and -0.0/+0.0; decline (false) if any non-Float or NaN is present."

	| stop ranker indices sorted |
	stop := start + count - 1.
	((anArray at: start) class == SmallFloat64 and: [
		 (TimSortLLVMCodec indexIn: anArray from: start to: stop ofOtherThan: SmallFloat64) > stop ])
		ifTrue: [
			| floats hasZero origCopy |
			floats := TimSortLLVMCodec putFloats: anArray from: start into: (Float64Array new: count) count: count.
			hasZero := TimSortLLVMCodec scanDoubles: floats count: count.
			hasZero >= 0 ifTrue: [
				(self sortRunOf: anArray from: start to: stop descending: aBoolean) ifTrue: [ ^ true ].
				hasZero > 0 ifTrue: [
					origCopy := (Float64Array new: count) timSortReplaceFrom: 1 to: count with: floats startingAt: 1 ].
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
				anArray replaceFrom: start to: stop with: sorted startingAt: 1.
				^ true ] ].
	ranker := TimSortLLVMFloatRanks
		          onFloatObjects: anArray
		          from: start
		          count: count
		          descending: aBoolean.
	ranker ifNil: [ ^ false ].
	indices := ranker sortInto: (Array new: count).
	sorted := TimSortLLVMCodec permute: anArray by: indices into: (Array new: count) count: count.
	anArray replaceFrom: start to: stop with: sorted startingAt: 1.
	^ true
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
	"IntegerArray sort via WordArray + SIMD sign flip + vectorized sorted-run probe + atomic primitive 105 commit."

	| words reversed |
	words := WordArray new: count.
	words replaceFrom: 1 to: count with: aBuffer startingAt: start.
	TimSortLLVMCodec flipSigns: words count: count.
	(TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean) ifTrue: [ ^ aBuffer ].
	reversed := TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean not.
	reversed ifFalse: [
		TimSortLLVMWordSorter sort: words count: count.
		reversed := aBoolean ].
	reversed ifTrue: [
		words := TimSortLLVMCodec reverseWords: words into: (WordArray new: count) count: count ].
	TimSortLLVMCodec flipSigns: words count: count.
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: words startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortUInt16: aBuffer from: start count: count descending: aBoolean [

	| words reversed out |
	words := WordArray new: count.
	1 to: count do: [ :i | words at: i put: (aBuffer at: start + i - 1) ].
	(TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean) ifTrue: [ ^ aBuffer ].
	reversed := TimSortLLVMCodec isWordRun: words from: 1 to: count descending: aBoolean not.
	reversed ifFalse: [
		TimSortLLVMWordSorter sort: words count: count.
		reversed := aBoolean ].
	reversed ifTrue: [
		words := TimSortLLVMCodec reverseWords: words into: (WordArray new: count) count: count ].
	out := aBuffer class new: count.
	1 to: count do: [ :i | out at: i put: (words at: i) ].
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1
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
	out := aBuffer class new: count.
	aBoolean
		ifTrue: [ 1 to: count do: [ :i | out at: count - i + 1 put: (keys at: i) ] ]
		ifFalse: [ 1 to: count do: [ :i | out at: i put: (keys at: i) ] ].
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortDoubles: aBuffer from: start count: count descending: aBoolean [
	"Direct unboxed Float64Array TimSort using primitive 105 extension + vectorized sorted-run probe + exact -0.0/+0.0 stability + zero-bailout 2-level IEEE-754 rank fallback for BoxedFloat64/subnormals/Infinities/NaNs."

	| stop work hasZero origCopy out |
	stop := start + count - 1.
	(TimSortLLVMCodec isDoubleRun: aBuffer from: start to: stop descending: aBoolean) ifTrue: [ ^ aBuffer ].
	work := Float64Array new: count.
	((TimSortLLVMCodec isDoubleRun: aBuffer from: start to: stop descending: aBoolean not) and: [
		 self hasSameNonZeroSignIn: aBuffer at: start and: stop ]) ifTrue: [
		TimSortLLVMCodec reverseDoubles: aBuffer from: start into: work count: count.
		^ aBuffer timSortReplaceFrom: start to: stop with: work startingAt: 1 ].
	work timSortReplaceFrom: 1 to: count with: aBuffer startingAt: start.
	hasZero := TimSortLLVMCodec scanDoubles: work count: count.
	hasZero < 0 ifTrue: [
		^ self
			  sortSpecialDoubles: work
			  into: aBuffer
			  from: start
			  count: count
			  descending: aBoolean ].
	hasZero > 0 ifTrue: [
		origCopy := (Float64Array new: count) timSortReplaceFrom: 1 to: count with: work startingAt: 1 ].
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
	^ aBuffer timSortReplaceFrom: start to: stop with: out startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortSpecialDoubles: work into: aBuffer from: start count: count descending: aBoolean [
	"Sort work (1..count) containing BoxedFloat64, subnormals, +-Infinity, and/or NaNs via 2-level IEEE-754 (uHi32, uLo32) ranks and commit atomically into aBuffer (start..start+count-1), preserving signaling/payload NaN bits."

	| ranker indices out vals |
	ranker := TimSortLLVMFloatRanks
		          onFloatBuffer: work
		          from: 1
		          count: count
		          descending: aBoolean.
	ranker ifNil: [
		^ TimSortPortBackend
			  sortBuffer: aBuffer
			  kind: TimSort kindFloat64
			  from: start
			  to: start + count - 1
			  descending: aBoolean ].
	indices := ranker sortInto: (Array new: count).
	out := Float64Array new: count.
	ranker hasNaN
		ifTrue: [
			1 to: count do: [ :k | out basicAt: k put: (work basicAt: (indices at: k)) ] ]
		ifFalse: [
			vals := ranker values.
			1 to: count do: [ :k | out at: k put: (vals at: (indices at: k)) ] ].
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortSingles: aBuffer from: start count: count descending: aBoolean [
	"Widen Float32Array to Float64Array, sort directly via TimSortLLVMFloat64Sorter, and narrow back; use raw 32-bit IEEE-754 rank permutation when NaNs/Infinities/subnormals are present so signaling NaN payload bits are preserved."

	| work hasZero origCopy out |
	work := Float64Array new: count.
	TimSortLLVMCodec widenFloat32: aBuffer from: start into: work count: count.
	hasZero := TimSortLLVMCodec scanDoubles: work count: count.
	hasZero < 0 ifTrue: [
		^ self sortSpecialSingles: aBuffer from: start count: count descending: aBoolean ].
	hasZero > 0 ifTrue: [
		origCopy := (Float64Array new: count) timSortReplaceFrom: 1 to: count with: work startingAt: 1 ].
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
		^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1 ].
	out := Float32Array new: count.
	TimSortLLVMCodec
		narrowFloat64: work
		into: out
		from: (aBoolean ifTrue: [ count ] ifFalse: [ 1 ])
		step: (aBoolean ifTrue: [ -1 ] ifFalse: [ 1 ])
		count: count.
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - buffers' }
TimSortLLVMBackend class >> sortSpecialSingles: aBuffer from: start count: count descending: aBoolean [

	| rawWords uKeys indices out |
	rawWords := WordArray new: count.
	uKeys := TimSortLLVMFloatRanks
		         float32RankWordsOf: aBuffer
		         from: start
		         count: count
		         intoRaw: rawWords.
	indices := (TimSortLLVMIntegerRanks on: uKeys offset: 0 count: count descending: aBoolean)
		           sortInto: (Array new: count).
	out := WordArray new: count.
	1 to: count do: [ :k | out at: k put: (rawWords at: (indices at: k)) ].
	^ aBuffer timSortReplaceFrom: start to: start + count - 1 with: out startingAt: 1
]

{ #category : 'private - keys' }
TimSortLLVMBackend class >> indexSorterOfObjects: keys from: start count: count descending: aBoolean classes: classes [

	| stop offset first integers |
	stop := start + count - 1.
	offset := start - 1.
	first := (keys at: start) class.
	(first == SmallInteger and: [
		 (TimSortLLVMCodec indexIn: keys from: start to: stop ofOtherThan: SmallInteger) > stop ])
		ifTrue: [
			integers := (Array new: count) replaceFrom: 1 to: count with: keys startingAt: start.
			^ TimSortLLVMIntegerRanks on: integers offset: offset count: count descending: aBoolean ].
	(first == SmallFloat64 and: [
		 (TimSortLLVMCodec indexIn: keys from: start to: stop ofOtherThan: SmallFloat64) > stop ])
		ifTrue: [
			integers := TimSortLLVMCodec floatKeysOf: keys from: start count: count.
			integers ifNotNil: [
				^ TimSortLLVMIntegerRanks on: integers offset: offset count: count descending: aBoolean ] ].
	(first == SmallFloat64 or: [ first == BoxedFloat64 ]) ifTrue: [
		^ TimSortLLVMFloatRanks
			  onFloatObjects: keys
			  from: start
			  count: count
			  descending: aBoolean ].
	^ (self areStrings: keys from: start to: stop classes: classes) ifTrue: [
		  TimSortLLVMStringRanks on: keys offset: offset count: count descending: aBoolean ]
]

{ #category : 'private - keys' }
TimSortLLVMBackend class >> indexSorterOfBuffer: keys kind: kind from: start count: count descending: aBoolean [

	| integers |
	kind = TimSort kindFloat64 ifTrue: [
		integers := TimSortLLVMCodec floatKeysOf: keys from: start count: count.
		integers ifNotNil: [
			^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ].
		^ TimSortLLVMFloatRanks
			  onFloatBuffer: keys
			  from: start
			  count: count
			  descending: aBoolean ].
	kind = TimSort kindFloat32 ifTrue: [
		integers := TimSortLLVMFloatRanks
			            float32RankWordsOf: keys
			            from: start
			            count: count
			            intoRaw: nil.
		^ TimSortLLVMIntegerRanks on: integers offset: start - 1 count: count descending: aBoolean ].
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
