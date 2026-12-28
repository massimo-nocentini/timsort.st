"
I am the `TimSortLLVMIndexSorter` for `SmallInteger` or `WordArray` keys (including IEEE-754 order-preserving float keys).
When a key and position fit in 32 bits I sort in a `WordArray`; up to 60 bits in a single `SmallInteger` pass; otherwise I split into high bits + low-bit tie refinement (at most 2 levels).
"
Class {
	#name : 'TimSortLLVMIntegerRanks',
	#superclass : 'TimSortLLVMIndexSorter',
	#instVars : [
		'keys',
		'shift'
	],
	#category : 'TimSort-LLVM-Indices',
	#package : 'TimSort-LLVM',
	#tag : 'Indices'
}

{ #category : 'instance creation' }
TimSortLLVMIntegerRanks class >> on: keys offset: offset count: count descending: aBoolean [

	^ self new setKeys: keys offset: offset count: count descending: aBoolean
]

{ #category : 'initialization' }
TimSortLLVMIntegerRanks >> setKeys: aCollection offset: anInteger count: anotherInteger descending: aBoolean [

	self setOffset: anInteger count: anotherInteger descending: aBoolean.
	keys := aCollection
]

{ #category : 'private' }
TimSortLLVMIntegerRanks >> sortRun [

	| isArr end ok |
	isArr := keys class == Array.
	end := isArr
		       ifTrue: [ TimSortLLVMCodec endOfRunIn: keys from: 1 to: count descending: descending ]
		       ifFalse: [ TimSortLLVMCodec endOfRunInWords: keys from: 1 to: count descending: descending ].
	end = count ifTrue: [
		1 to: count do: [ :k | indices at: k put: offset + k ].
		^ true ].
	end := 8 min: count.
	(isArr
		 ifTrue: [ TimSortLLVMCodec endOfRunIn: keys from: 1 to: end descending: descending not ]
		 ifFalse: [ TimSortLLVMCodec endOfRunInWords: keys from: 1 to: end descending: descending not ]) = end
		ifFalse: [ ^ false ].
	ok := isArr
		      ifTrue: [ TimSortLLVMCodec isReversed: keys from: 1 to: count descending: descending into: indices indices: true ]
		      ifFalse: [ TimSortLLVMCodec isReversedWords: keys from: 1 to: count descending: descending into: indices indices: true ].
	ok ifFalse: [ ^ false ].
	offset > 0 ifTrue: [ 1 to: count do: [ :k | indices at: k put: (indices at: k) + offset ] ].
	^ true
]

{ #category : 'private' }
TimSortLLVMIntegerRanks >> sortAll [

	| range least greatest rankBits ranks packed |
	range := keys isArray
		         ifTrue: [ TimSortLLVMCodec rangeOf: keys from: 1 to: count into: (Array new: 2) ]
		         ifFalse: [ #( 0 16rFFFFFFFF ) ].
	least := range first.
	greatest := range last.
	shift := (greatest - least) highBit + indexBits - 60 max: 0.
	ranks := keys.
	shift > 0 ifTrue: [
		shift := shift + 1.
		ranks := TimSortLLVMCodec shift: keys by: shift into: (Array new: count) count: count.
		least := least bitShift: shift negated.
		greatest := greatest bitShift: shift negated ].
	rankBits := (greatest - least) highBit.
	packed := self sortIndicesBy: ranks base: (descending ifTrue: [ greatest ] ifFalse: [ least ]) bits: rankBits.
	shift > 0 ifTrue: [ self addTiesOf: packed count: count bits: indexBits from: 1 depth: 0 ]
]

{ #category : 'private' }
TimSortLLVMIntegerRanks >> ranksFrom: first to: last depth: depth [

	| mask |
	mask := (1 bitShift: shift) - 1.
	^ (first to: last) collect: [ :k |
		  | low |
		  low := (keys at: (indices at: k) - offset) bitAnd: mask.
		  descending
			  ifTrue: [ mask - low ]
			  ifFalse: [ low ] ]
]

{ #category : 'private' }
TimSortLLVMIntegerRanks >> depthAfter: depth [

	^ depth + 1
]

{ #category : 'private' }
TimSortLLVMIntegerRanks >> isRank: anInteger finalAt: depth [

	^ depth > 0
]
