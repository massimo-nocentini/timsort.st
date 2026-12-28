"
I sort element indices stably by multi-level packed `(rank << indexBits) | position` integers.
When `rankBits + indexBits <= 32`, I pack into a `WordArray` and use `TimSortLLVMWordSorter` (zero write barrier); otherwise I pack into an `Array` of `SmallInteger`s and use `TimSortLLVMSmallIntegerSorter`.
Any ties that cannot be resolved at the first level are queued iteratively and refined at deeper levels.
"
Class {
	#name : 'TimSortLLVMIndexSorter',
	#superclass : 'Object',
	#instVars : [
		'offset',
		'count',
		'descending',
		'indexBits',
		'indices',
		'ties'
	],
	#category : 'TimSort-LLVM-Indices',
	#package : 'TimSort-LLVM',
	#tag : 'Indices'
}

{ #category : 'testing' }
TimSortLLVMIndexSorter class >> isAbstract [

	^ self == TimSortLLVMIndexSorter
]

{ #category : 'initialization' }
TimSortLLVMIndexSorter >> setOffset: anInteger count: anotherInteger descending: aBoolean [

	offset := anInteger.
	count := anotherInteger.
	descending := aBoolean.
	indexBits := (count - 1) highBit.
	ties := OrderedCollection new
]

{ #category : 'sorting' }
TimSortLLVMIndexSorter >> sortInto: anArray [

	indices := anArray.
	self sortRun ifTrue: [ ^ anArray ].
	self sortAll.
	[ ties isEmpty ] whileFalse: [
		| tie |
		tie := ties removeLast.
		self sortTieFrom: tie first to: tie second depth: tie third ].
	^ anArray
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> sortRun [

	self subclassResponsibility
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> sortAll [

	self subclassResponsibility
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> ranksFrom: first to: last depth: depth [

	self subclassResponsibility
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> depthAfter: depth [

	self subclassResponsibility
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> isRank: anInteger finalAt: depth [

	self subclassResponsibility
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> sortIndicesBy: ranks base: base bits: rankBits [

	| packed scale signedScale |
	scale := 1 bitShift: indexBits.
	signedScale := descending
		               ifTrue: [ scale negated ]
		               ifFalse: [ scale ].
	packed := (rankBits + indexBits <= 32
		           ifTrue: [ WordArray ]
		           ifFalse: [ Array ]) new: count.
	ranks class == Array
		ifTrue: [
			packed class == Array
				ifTrue: [ TimSortLLVMCodec pack: ranks count: count base: base scale: signedScale into: packed ]
				ifFalse: [ TimSortLLVMCodec pack: ranks count: count base: base scale: signedScale intoWords: packed ] ]
		ifFalse: [
			packed class == Array
				ifTrue: [ TimSortLLVMCodec packWords: ranks count: count base: base scale: signedScale into: packed ]
				ifFalse: [ TimSortLLVMCodec packWords: ranks count: count base: base scale: signedScale intoWords: packed ] ].
	packed class == Array
		ifTrue: [
			TimSortLLVMSmallIntegerSorter sort: packed count: count.
			TimSortLLVMCodec unpack: packed count: count mask: scale - 1 plus: offset + 1 into: indices ]
		ifFalse: [
			TimSortLLVMWordSorter sort: packed count: count.
			TimSortLLVMCodec unpackWords: packed count: count mask: scale - 1 plus: offset + 1 into: indices ].
	^ packed
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> sortTieFrom: first to: last depth: depth [

	| size bits packed old mask |
	size := last - first + 1.
	bits := (size - 1) highBit.
	mask := (1 bitShift: bits) - 1.
	old := indices copyFrom: first to: last.
	packed := Array new: size.
	TimSortLLVMCodec
		pack: (self ranksFrom: first to: last depth: depth)
		count: size
		base: 0
		scale: mask + 1
		into: packed.
	TimSortLLVMSmallIntegerSorter sort: packed count: size.
	1 to: size do: [ :k | indices at: first + k - 1 put: (old at: ((packed at: k) bitAnd: mask) + 1) ].
	self addTiesOf: packed count: size bits: bits from: first depth: depth
]

{ #category : 'private' }
TimSortLLVMIndexSorter >> addTiesOf: packed count: size bits: bits from: first depth: depth [

	| isArr start end |
	isArr := packed class == Array.
	start := 1.
	[
	start := isArr
		         ifTrue: [ TimSortLLVMCodec startOfTieIn: packed from: start count: size bits: bits ]
		         ifFalse: [ TimSortLLVMCodec startOfTieInWords: packed from: start count: size bits: bits ].
	start < size ] whileTrue: [
		end := isArr
			       ifTrue: [ TimSortLLVMCodec endOfTieIn: packed from: start count: size bits: bits ]
			       ifFalse: [ TimSortLLVMCodec endOfTieInWords: packed from: start count: size bits: bits ].
		(self isRank: ((packed at: start) bitShift: bits negated) finalAt: depth) ifFalse: [
			ties addLast: { first + start - 1. first + end - 1. self depthAfter: depth } ].
		start := end + 1 ]
]
