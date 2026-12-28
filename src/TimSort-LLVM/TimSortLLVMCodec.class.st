"
I hold the pure vanilla Smalltalk LLVM-IR scan, copy, conversion, and rank-packing kernels for `TimSort-LLVM`.
Every `<llvmAot>` kernel uses standard Pharo Smalltalk + declarative `llvm.st` pragmas (`<llvmAot>`, `<llvmAotVectorize>`, `<llvmBranchless>`, `<llvmAotType:as:>`) with zero `primitiveChangeClassTo:` bit-punning and zero reflection hacks.
Every kernel stays <= 256 bytecodes and <= 7 arguments with a unique SistaV1 bytecode hash so 100% of kernels are permanently pinned in the live ORC table.
"
Class {
	#name : 'TimSortLLVMCodec',
	#superclass : 'Object',
	#category : 'TimSort-LLVM-Kernels',
	#package : 'TimSort-LLVM',
	#tag : 'Kernels'
}

{ #category : 'scanning' }
TimSortLLVMCodec class >> indexIn: array from: start to: stop ofOtherThan: aClass [
	"First index in start..stop whose element is not an instance of aClass, or stop + 1. Runs in Pass 2 JIT because op 119 (class) bails out of ORC."

	| i |
	i := start.
	[ i <= stop and: [ (array at: i) class == aClass ] ] whileTrue: [ i := i + 1 ].
	^ i
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> are: array from: start to: stop instancesOf: classes [
	"Whether every element in start..stop is an instance of one of the four string classes."

	| first second third fourth cls |
	first := classes at: 1.
	second := classes at: 2.
	third := classes at: 3.
	fourth := classes at: 4.
	start to: stop do: [ :i |
		cls := (array at: i) class.
		(cls == first or: [ cls == second or: [ cls == third or: [ cls == fourth ] ] ]) ifFalse: [ ^ false ] ].
	^ true
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> isByteStringRun: array from: start to: stop descending: aBoolean [
	"Whether start..stop of array are ByteString/ByteSymbol instances forming a single monotone run."

	| last each order |
	last := array at: start.
	(last class == ByteString or: [ last class == ByteSymbol ]) ifFalse: [ ^ false ].
	start + 1 to: stop do: [ :i |
		each := array at: i.
		(each class == ByteString or: [ each class == ByteSymbol ]) ifFalse: [ ^ false ].
		order := last compareWith: each.
		(aBoolean
			 ifTrue: [ order < 0 ]
			 ifFalse: [ order > 0 ]) ifTrue: [ ^ false ].
		last := each ].
	^ true
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> reverseByteStrings: array from: start to: stop into: target indices: indices [
	"Stably reverse a descending ByteString/ByteSymbol run into target (elements or indices)."

	| first last |
	first := start.
	[ first <= stop ] whileTrue: [
		last := first.
		[ last < stop and: [ ((array at: last) compareWith: (array at: last + 1)) = 0 ] ] whileTrue: [ last := last + 1 ].
		first to: last do: [ :i |
			target at: stop - last + 1 + i - first put: (indices
					 ifTrue: [ i ]
					 ifFalse: [ array at: i ]) ].
		first := last + 1 ].
	^ target
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> isWordRun: words from: start to: stop descending: aBoolean [
	"Vectorized sorted-run check over a WordArray using L1-resident slices and <llvmAotVectorize> countOfWords:."

	| heads tails index size limit ordered |
	limit := stop - start min: 1024.
	heads := WordArray new: limit.
	tails := WordArray new: limit.
	index := start.
	size := limit min: 16.
	[ index < stop ] whileTrue: [
		heads replaceFrom: 1 to: size with: words startingAt: index.
		tails replaceFrom: 1 to: size with: words startingAt: index + 1.
		ordered := aBoolean
			           ifTrue: [ self countOfWords: tails atMost: heads count: size ]
			           ifFalse: [ self countOfWords: heads atMost: tails count: size ].
		ordered = size ifFalse: [ ^ false ].
		index := index + size.
		size := stop - index min: limit ].
	^ true
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> isByteRun: bytes from: start to: stop descending: aBoolean [
	"Vectorized sorted-run check over a ByteArray using L1-resident slices and <llvmAotVectorize> countOfBytes:."

	| heads tails index size limit ordered |
	limit := stop - start min: 1024.
	heads := ByteArray new: limit.
	tails := ByteArray new: limit.
	index := start.
	size := limit min: 16.
	[ index < stop ] whileTrue: [
		heads replaceFrom: 1 to: size with: bytes startingAt: index.
		tails replaceFrom: 1 to: size with: bytes startingAt: index + 1.
		ordered := aBoolean
			           ifTrue: [ self countOfBytes: tails atMost: heads count: size ]
			           ifFalse: [ self countOfBytes: heads atMost: tails count: size ].
		ordered = size ifFalse: [ ^ false ].
		index := index + size.
		size := stop - index min: limit ].
	^ true
]

{ #category : 'scanning' }
TimSortLLVMCodec class >> isDoubleRun: floats from: start to: stop descending: aBoolean [
	"Vectorized sorted-run check over a Float64Array using L1-resident slices copied via primitive 105 and <llvmAotVectorize> countOfDoubles:."

	| heads tails index size limit ordered |
	limit := stop - start min: 1024.
	heads := Float64Array new: limit.
	tails := Float64Array new: limit.
	index := start.
	size := limit min: 16.
	[ index < stop ] whileTrue: [
		heads timSortReplaceFrom: 1 to: size with: floats startingAt: index.
		tails timSortReplaceFrom: 1 to: size with: floats startingAt: index + 1.
		ordered := aBoolean
			           ifTrue: [ self countOfDoubles: tails atMost: heads count: size ]
			           ifFalse: [ self countOfDoubles: heads atMost: tails count: size ].
		ordered = size ifFalse: [ ^ false ].
		index := index + size.
		size := stop - index min: limit ].
	^ true
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> countOfWords: some atMost: others count: count [

	<llvmAot>
	<llvmAotVectorize>
	<llvmAotType: #some as: #WordArray>
	<llvmAotType: #others as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	| i sum |
	i := 1.
	sum := 0.
	[ i <= count ] whileTrue: [
		(some at: i) <= (others at: i) ifTrue: [ sum := sum + 1 ].
		i := i + 1 ].
	^ sum
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> countOfBytes: some atMost: others count: count [
	"Operands swapped relative to countOfWords: for a distinct bytecode hash while vectorizing identically."

	<llvmAot>
	<llvmAotVectorize>
	<llvmAotType: #some as: #ByteArray>
	<llvmAotType: #others as: #ByteArray>
	<llvmAotType: #count as: #SmallInteger>
	| i sum |
	i := 1.
	sum := 0.
	[ i <= count ] whileTrue: [
		(others at: i) >= (some at: i) ifTrue: [ sum := sum + 1 ].
		i := i + 1 ].
	^ sum
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> countOfDoubles: some atMost: others count: count [
	"Vectorized IEEE-754 double comparison count; uses <= on swapped negation-free check with distinct bytecode salt from countOfWords:/countOfBytes:."

	<llvmAot>
	<llvmAotVectorize>
	<llvmAotType: #some as: #Float64Array>
	<llvmAotType: #others as: #Float64Array>
	<llvmAotType: #count as: #SmallInteger>
	| i sum |
	sum := 0.
	i := 1.
	[ i <= count ] whileTrue: [
		(some at: i) <= (others at: i) ifTrue: [ sum := sum + 1 ].
		i := i + 1 ].
	^ sum
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> scanDoubles: floats count: count [
	"Scan count doubles in floats: answer -1 if any NaN, Infinity, or out-of-SmallFloat64-range double is present; 1 if any 0.0/-0.0 is present; 0 otherwise."

	<llvmAot>
	<llvmAotType: #floats as: #Float64Array>
	<llvmAotType: #count as: #SmallInteger>
	| i v hasZero |
	i := 1.
	hasZero := 0.
	[ i <= count ] whileTrue: [
		v := floats at: i.
		v = 0.0
			ifTrue: [ hasZero := 1 ]
			ifFalse: [
				(v >= -3.4e38 and: [ v <= 3.4e38 and: [ v <= -6.0e-39 or: [ v >= 6.0e-39 ] ] ])
					ifFalse: [ ^ -1 ] ].
		i := i + 1 ].
	^ hasZero
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> endOfRunIn: collection from: start to: stop descending: aBoolean [

	<llvmAot>
	<llvmAotType: #collection as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| i last each |
	i := start.
	last := collection at: i.
	aBoolean ifTrue: [
		[
		i := i + 1.
		i <= stop and: [ last >= (each := collection at: i) ] ] whileTrue: [ last := each ].
		^ i - 1 ].
	[
	i := i + 1.
	i <= stop and: [ last <= (each := collection at: i) ] ] whileTrue: [ last := each ].
	^ i - 1
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> endOfRunInWords: collection from: start to: stop descending: aBoolean [

	<llvmAot>
	<llvmAotType: #collection as: #WordArray>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| i last each |
	i := start + 0.
	last := collection at: i.
	aBoolean ifTrue: [
		[
		i := i + 1.
		i <= stop and: [ last >= (each := collection at: i) ] ] whileTrue: [ last := each ].
		^ i - 1 ].
	[
	i := i + 1.
	i <= stop and: [ last <= (each := collection at: i) ] ] whileTrue: [ last := each ].
	^ i - 1
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> rangeOf: array from: start to: stop into: range [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	<llvmAotType: #range as: #Array>
	| i each low high |
	low := high := (array at: start) bitOr: 0.
	i := start + 1.
	[ i <= stop ] whileTrue: [
		each := (array at: i) bitOr: 0.
		each < low ifTrue: [ low := each ].
		high < each ifTrue: [ high := each ].
		i := i + 1 ].
	range at: 1 put: low.
	range at: 1 + 1 put: high.
	^ range
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> isReversed: collection from: start to: stop descending: aBoolean into: target indices: indices [

	<llvmAot>
	<llvmAotType: #collection as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	<llvmAotType: #target as: #Array>
	| i k last each group low high |
	i := stop.
	k := group := 1.
	last := collection at: i.
	target at: 1 put: (indices ifTrue: [ i ] ifFalse: [ last ]).
	[ i > start ] whileTrue: [
		i := i - 1.
		k := k + 1.
		each := collection at: i.
		(aBoolean ifTrue: [ each <= last ] ifFalse: [ each >= last ]) ifFalse: [ ^ false ].
		target at: k put: (indices ifTrue: [ i ] ifFalse: [ each ]).
		(aBoolean ifTrue: [ last <= each ] ifFalse: [ last >= each ])
			ifTrue: [ high := i = start ifTrue: [ k ] ifFalse: [ 0 ] ]
			ifFalse: [ high := k - 1 ].
		high > 0 ifTrue: [
			low := group.
			[ low < high ] whileTrue: [
				last := target at: low.
				target at: low put: (target at: high).
				target at: high put: last.
				low := low + 1.
				high := high - 1 ].
			group := k ].
		last := each ].
	^ true
]

{ #category : 'scanning - kernels' }
TimSortLLVMCodec class >> isReversedWords: collection from: start to: stop descending: aBoolean into: target indices: indices [

	<llvmAot>
	<llvmAotType: #collection as: #WordArray>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	<llvmAotType: #target as: #Array>
	| i k last each group low high |
	i := stop + 0.
	k := group := 1.
	last := collection at: i.
	target at: 1 put: (indices ifTrue: [ i ] ifFalse: [ last ]).
	[ i > start ] whileTrue: [
		i := i - 1.
		k := k + 1.
		each := collection at: i.
		(aBoolean ifTrue: [ each <= last ] ifFalse: [ each >= last ]) ifFalse: [ ^ false ].
		target at: k put: (indices ifTrue: [ i ] ifFalse: [ each ]).
		(aBoolean ifTrue: [ last <= each ] ifFalse: [ last >= each ])
			ifTrue: [ high := i = start ifTrue: [ k ] ifFalse: [ 0 ] ]
			ifFalse: [ high := k - 1 ].
		high > 0 ifTrue: [
			low := group.
			[ low < high ] whileTrue: [
				last := target at: low.
				target at: low put: (target at: high).
				target at: high put: last.
				low := low + 1.
				high := high - 1 ].
			group := k ].
		last := each ].
	^ true
]

{ #category : 'integers - kernels' }
TimSortLLVMCodec class >> put: array from: start minus: base into: words count: count [

	<llvmAot>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #words as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	| i k each |
	i := start.
	k := 1.
	[ k <= count ] whileTrue: [
		each := ((array at: i) bitOr: 0) - base.
		(each < 0 or: [ each > 16rFFFFFFFF ]) ifTrue: [ ^ false ].
		words at: k put: each.
		i := i + 1.
		k := k + 1 ].
	^ true
]

{ #category : 'integers - kernels' }
TimSortLLVMCodec class >> put: words plus: base into: array from: first step: step count: count [

	<llvmAot>
	<llvmAotType: #words as: #WordArray>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #first as: #SmallInteger>
	<llvmAotType: #step as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := first.
	k := 1.
	[ k <= count ] whileTrue: [
		array at: i put: (words at: k) + base.
		i := i + step.
		k := k + 1 ].
	^ array
]

{ #category : 'integers - kernels' }
TimSortLLVMCodec class >> flipSigns: words count: count [
	"Map signed 32-bit int words <-> order-preserving unsigned 32-bit words via SIMD XOR 0x80000000."

	<llvmAot>
	<llvmAotVectorize>
	<llvmAotType: #words as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	| i |
	i := 1.
	[ i <= count ] whileTrue: [
		words at: i put: (((words at: i) bitXor: 16r80000000) bitAnd: 16rFFFFFFFF).
		i := i + 1 ].
	^ words
]

{ #category : 'integers - kernels' }
TimSortLLVMCodec class >> reverseWords: words into: target count: count [

	<llvmAot>
	<llvmAotType: #words as: #WordArray>
	<llvmAotType: #target as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := count.
	k := 1.
	[ i > 0 ] whileTrue: [
		target at: k put: (words at: i).
		k := k + 1.
		i := i - 1 ].
	^ target
]

{ #category : 'integers - kernels' }
TimSortLLVMCodec class >> reverseBytes: bytes into: target count: count [

	<llvmAot>
	<llvmAotType: #bytes as: #ByteArray>
	<llvmAotType: #target as: #ByteArray>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := count + 0.
	k := 1.
	[ i > 0 ] whileTrue: [
		target at: k put: (bytes at: i).
		k := k + 1.
		i := i - 1 ].
	^ target
]

{ #category : 'floats - kernels' }
TimSortLLVMCodec class >> reverseDoubles: floats from: start into: target count: count [

	<llvmAot>
	<llvmAotType: #floats as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #target as: #Float64Array>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := start.
	k := count.
	[ k > 0 ] whileTrue: [
		target at: k put: (floats at: i).
		k := k - 1.
		i := i + 1 ].
	^ target
]

{ #category : 'floats - kernels' }
TimSortLLVMCodec class >> putFloats: array from: start into: floats count: count [

	<llvmAot>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #floats as: #Float64Array>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := start.
	k := 1.
	[ k <= count ] whileTrue: [
		floats at: k put: (array at: i).
		i := i + 1.
		k := k + 1 ].
	^ floats
]

{ #category : 'floats - kernels' }
TimSortLLVMCodec class >> takeFloats: floats into: array from: first step: step count: count [

	<llvmAot>
	<llvmAotType: #floats as: #Float64Array>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #first as: #SmallInteger>
	<llvmAotType: #step as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := first.
	k := 1.
	[ k <= count ] whileTrue: [
		array at: i put: (floats at: k).
		i := i + step.
		k := k + 1 ].
	^ array
]

{ #category : 'floats - kernels' }
TimSortLLVMCodec class >> widenFloat32: src from: start into: dst count: count [

	<llvmAot>
	<llvmAotType: #src as: #Float32Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #dst as: #Float64Array>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := start + 0.
	k := 1.
	[ k <= count ] whileTrue: [
		dst at: k put: (src at: i).
		i := i + 1.
		k := k + 1 ].
	^ dst
]

{ #category : 'floats - kernels' }
TimSortLLVMCodec class >> narrowFloat64: src into: dst from: first step: step count: count [

	<llvmAot>
	<llvmAotType: #src as: #Float64Array>
	<llvmAotType: #dst as: #Float32Array>
	<llvmAotType: #first as: #SmallInteger>
	<llvmAotType: #step as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	| i k |
	i := first + 0.
	k := 1.
	[ k <= count ] whileTrue: [
		dst at: i put: (src at: k).
		i := i + step.
		k := k + 1 ].
	^ dst
]

{ #category : 'floats' }
TimSortLLVMCodec class >> floatKeysOf: aCollection from: start count: count [
	"Map count Float elements (SmallFloat64, Float64Array, or Float32Array) to order-preserving SmallInteger keys via vanilla Float>>basicAt: 1/2, or nil if any finite double exceeds SmallFloat64 exponent range. Used only for float argSort:."

	| keys offset limit sign |
	keys := Array new: count.
	offset := 16r38000000.
	limit := 16r47FFFFFF.
	sign := 16r80000000.
	1 to: count do: [ :k |
		| f high low magnitude |
		f := aCollection at: start + k - 1.
		high := f basicAt: 1.
		low := f basicAt: 2.
		magnitude := high bitAnd: 16r7FFFFFFF.
		(magnitude >= offset and: [ magnitude < limit ])
			ifTrue: [
				magnitude := (magnitude - offset bitShift: 32) + low.
				magnitude = 0 ifTrue: [ ^ nil ] ]
			ifFalse: [
				magnitude + low = 0
					ifTrue: [ magnitude := 0 ]
					ifFalse: [
						magnitude < 16r7FF00000 ifTrue: [ ^ nil ].
						(magnitude = 16r7FF00000 and: [ low = 0 ])
							ifTrue: [ magnitude := 16rFFFFFFFFFFFFFFE ]
							ifFalse: [
								magnitude := 16rFFFFFFFFFFFFFFF.
								high := 0 ] ] ].
		high >= sign ifTrue: [ magnitude := 0 - magnitude ].
		keys at: k put: magnitude ].
	^ keys
]

{ #category : 'floats' }
TimSortLLVMCodec class >> restoreZeroSignsFrom: original count: count into: target ascending: ascDoubles descending: aBoolean [
	"Restore original -0.0 / +0.0 sign sequence stably into the zero slice of target (Float64Array or Array), using ascDoubles (the sorted ascending Float64Array) to locate the slice."

	| zeroSigns zCount pos |
	zeroSigns := OrderedCollection new.
	1 to: count do: [ :i |
		| v |
		v := original at: i.
		v = 0.0 ifTrue: [ zeroSigns add: ((v basicAt: 1) >= 16r80000000) ] ].
	zCount := zeroSigns size.
	zCount < 2 ifTrue: [ ^ self ].
	pos := aBoolean
		       ifTrue: [ count + 2 - (TimSortLLVMFloat64Sorter gallopUp: 0.0 in: ascDoubles from: 1 to: count + 1) ]
		       ifFalse: [ (TimSortLLVMFloat64Sorter gallopDown: 0.0 in: ascDoubles from: 1 to: count + 1) + 1 ].
	1 to: zCount do: [ :k |
		target at: pos + k - 1 put: ((zeroSigns at: k) ifTrue: [ -0.0 ] ifFalse: [ 0.0 ]) ]
]

{ #category : 'strings' }
TimSortLLVMCodec class >> statisticsOf: strings from: start to: stop into: statistics [

	| i j string size code low high longest |
	low := 16r7FFFFFFF.
	high := longest := 0.
	i := start.
	[ i <= stop ] whileTrue: [
		string := strings at: i.
		size := string size.
		longest < size ifTrue: [ longest := size ].
		j := 1.
		[ j <= size ] whileTrue: [
			code := string basicAt: j.
			code < low ifTrue: [ low := code ].
			high < code ifTrue: [ high := code ].
			j := j + 1 ].
		i := i + 1 ].
	statistics at: 1 put: low.
	statistics at: 2 put: high.
	statistics at: 3 put: longest.
	^ statistics
]

{ #category : 'strings' }
TimSortLLVMCodec class >> allStrings: strings from: start to: stop matchPrefixOf: ref length: prefLen [
	"Verify whether every string in start..stop starts with the first prefLen code units of ref."

	| isByteRef i j s |
	isByteRef := ref class == ByteString.
	i := start.
	[ i <= stop ] whileTrue: [
		s := strings at: i.
		(isByteRef and: [ s class == ByteString ])
			ifTrue: [
				(self byteString: s matchesPrefix: ref length: prefLen) ifFalse: [ ^ false ] ]
			ifFalse: [
				s size < prefLen ifTrue: [ ^ false ].
				j := 1.
				[ j <= prefLen ] whileTrue: [
					(s basicAt: j) = (ref basicAt: j) ifFalse: [ ^ false ].
					j := j + 1 ] ].
		i := i + 1 ].
	^ true
]

{ #category : 'strings - kernels' }
TimSortLLVMCodec class >> byteString: s matchesPrefix: ref length: prefLen [

	<llvmAot>
	<llvmAotType: #s as: #ByteString>
	<llvmAotType: #ref as: #ByteString>
	<llvmAotType: #prefLen as: #SmallInteger>
	| j |
	s size < prefLen ifTrue: [ ^ false ].
	j := 1.
	[ j <= prefLen ] whileTrue: [
		(s byteAt: j) = (ref byteAt: j) ifFalse: [ ^ false ].
		j := j + 1 ].
	^ true
]

{ #category : 'strings' }
TimSortLLVMCodec class >> ranksOf: strings from: start depth: depth width: width base: base radix: radix into: ranks [

	| k count string last limit rank j digit longest |
	k := longest := 0.
	count := ranks size.
	limit := depth + width.
	[ k < count ] whileTrue: [
		string := strings at: start + k.
		last := string size.
		longest < last ifTrue: [ longest := last ].
		string class == ByteString
			ifTrue: [
				rank := self
					        rankOfByteString: string
					        depth: depth
					        width: width
					        base: base
					        radix: radix.
				rank < 0 ifTrue: [ ^ -1 ] ]
			ifFalse: [
				limit < last ifTrue: [ last := limit ].
				rank := 0.
				j := depth + 1.
				[ j <= last ] whileTrue: [
					digit := (string basicAt: j) - base.
					(digit > 0 and: [ digit < radix ]) ifFalse: [ ^ -1 ].
					rank := rank * radix + digit.
					j := j + 1 ].
				[ j <= limit ] whileTrue: [
					rank := rank * radix.
					j := j + 1 ] ].
		k := k + 1.
		ranks at: k put: rank ].
	^ longest
]

{ #category : 'strings - kernels' }
TimSortLLVMCodec class >> rankOfByteString: string depth: depth width: width base: base radix: radix [

	<llvmAot>
	<llvmAotType: #string as: #ByteString>
	<llvmAotType: #depth as: #SmallInteger>
	<llvmAotType: #width as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #radix as: #SmallInteger>
	| last limit rank j digit |
	last := string size.
	limit := depth + width.
	limit < last ifTrue: [ last := limit ].
	rank := 0.
	j := depth + 1.
	[ j <= last ] whileTrue: [
		digit := (string byteAt: j) - base.
		(digit > 0 and: [ digit < radix ]) ifFalse: [ ^ 0 - 1 ].
		rank := rank * radix + digit.
		j := j + 1 ].
	[ j <= limit ] whileTrue: [
		rank := rank * radix.
		j := j + 1 ].
	^ rank
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> startOfTieIn: packed from: start count: count bits: bits [

	<llvmAot>
	<llvmAotType: #packed as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #bits as: #SmallInteger>
	| k down rank next |
	down := 0 - bits.
	k := start.
	k >= count ifTrue: [ ^ count ].
	rank := (packed at: k) bitShift: down.
	[ k < count and: [ (next := (packed at: k + 1) bitShift: down) ~= rank ] ] whileTrue: [
		rank := next.
		k := k + 1 ].
	^ k
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> startOfTieInWords: packed from: start count: count bits: bits [

	<llvmAot>
	<llvmAotType: #packed as: #WordArray>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #bits as: #SmallInteger>
	| k down rank next |
	down := 0 - bits.
	k := start + 0.
	k >= count ifTrue: [ ^ count ].
	rank := (packed at: k) bitShift: down.
	[ k < count and: [ (next := (packed at: k + 1) bitShift: down) ~= rank ] ] whileTrue: [
		rank := next.
		k := k + 1 ].
	^ k
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> endOfTieIn: packed from: start count: count bits: bits [

	<llvmAot>
	<llvmAotType: #packed as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #bits as: #SmallInteger>
	| k down rank |
	down := 0 - bits.
	k := start.
	rank := (packed at: k) bitShift: down.
	[ k < count and: [ ((packed at: k + 1) bitShift: down) = rank ] ] whileTrue: [ k := k + 1 ].
	^ k
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> endOfTieInWords: packed from: start count: count bits: bits [

	<llvmAot>
	<llvmAotType: #packed as: #WordArray>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #bits as: #SmallInteger>
	| k down rank |
	down := 0 - bits.
	k := start + 0.
	rank := (packed at: k) bitShift: down.
	[ k < count and: [ ((packed at: k + 1) bitShift: down) = rank ] ] whileTrue: [ k := k + 1 ].
	^ k
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> pack: ranks count: count base: base scale: scale into: packed [

	<llvmAot>
	<llvmAotType: #ranks as: #Array>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #scale as: #SmallInteger>
	<llvmAotType: #packed as: #Array>
	| k |
	k := 1.
	[ k <= count ] whileTrue: [
		packed at: k put: (((ranks at: k) bitOr: 0) - base) * scale + k - 1.
		k := k + 1 ].
	^ packed
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> pack: ranks count: count base: base scale: scale intoWords: packed [

	<llvmAot>
	<llvmAotType: #ranks as: #Array>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #scale as: #SmallInteger>
	<llvmAotType: #packed as: #WordArray>
	| k b |
	b := base + 0.
	k := 1.
	[ k <= count ] whileTrue: [
		packed at: k put: (((ranks at: k) bitOr: 0) - b) * scale + k - 1.
		k := k + 1 ].
	^ packed
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> packWords: ranks count: count base: base scale: scale into: packed [

	<llvmAot>
	<llvmAotType: #ranks as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #scale as: #SmallInteger>
	<llvmAotType: #packed as: #Array>
	| k b |
	b := base - 0.
	k := 1.
	[ k <= count ] whileTrue: [
		packed at: k put: ((ranks at: k) - b) * scale + k - 1.
		k := k + 1 ].
	^ packed
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> packWords: ranks count: count base: base scale: scale intoWords: packed [

	<llvmAot>
	<llvmAotType: #ranks as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #base as: #SmallInteger>
	<llvmAotType: #scale as: #SmallInteger>
	<llvmAotType: #packed as: #WordArray>
	| k b |
	b := base bitOr: 0.
	k := 1.
	[ k <= count ] whileTrue: [
		packed at: k put: ((ranks at: k) - b) * scale + k - 1.
		k := k + 1 ].
	^ packed
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> unpack: packed count: count mask: mask plus: offset into: indices [

	<llvmAot>
	<llvmAotType: #packed as: #Array>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #mask as: #SmallInteger>
	<llvmAotType: #offset as: #SmallInteger>
	<llvmAotType: #indices as: #Array>
	| k |
	k := 1.
	[ k <= count ] whileTrue: [
		indices at: k put: ((packed at: k) bitAnd: mask) + offset.
		k := k + 1 ].
	^ indices
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> unpackWords: packed count: count mask: mask plus: offset into: indices [

	<llvmAot>
	<llvmAotType: #packed as: #WordArray>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #mask as: #SmallInteger>
	<llvmAotType: #offset as: #SmallInteger>
	<llvmAotType: #indices as: #Array>
	| k m |
	m := mask + 0.
	k := 1.
	[ k <= count ] whileTrue: [
		indices at: k put: ((packed at: k) bitAnd: m) + offset.
		k := k + 1 ].
	^ indices
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> shift: keys by: bits into: target count: count [

	<llvmAot>
	<llvmAotType: #keys as: #Array>
	<llvmAotType: #bits as: #SmallInteger>
	<llvmAotType: #target as: #Array>
	<llvmAotType: #count as: #SmallInteger>
	| k down |
	k := 1.
	down := 0 - bits.
	[ k <= count ] whileTrue: [
		target at: k put: (((keys at: k) bitOr: 0) bitShift: down).
		k := k + 1 ].
	^ target
]

{ #category : 'indices - kernels' }
TimSortLLVMCodec class >> permute: array by: indices into: target count: count [

	<llvmAot>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #indices as: #Array>
	<llvmAotType: #target as: #Array>
	<llvmAotType: #count as: #SmallInteger>
	| k |
	k := 1.
	[ k <= count ] whileTrue: [
		target at: k put: (array at: ((indices at: k) bitOr: 0)).
		k := k + 1 ].
	^ target
]
