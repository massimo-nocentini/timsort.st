"
I am the `TimSortLLVMIndexSorter` for strings of `TimSort class>>stringClasses`.
I combine adaptive-radix multi-level rank packing (turning repeated `memcmp` pointer chasing into contiguous integer TimSort) with automatic common-prefix skipping so datasets with long shared prefixes (URLs, file paths, identifiers) skip straight to the first differing characters on level 0.
"
Class {
	#name : 'TimSortLLVMStringRanks',
	#superclass : 'TimSortLLVMIndexSorter',
	#instVars : [
		'strings',
		'base',
		'radix',
		'width',
		'limit',
		'longest',
		'prefixLength'
	],
	#category : 'TimSort-LLVM-Indices',
	#package : 'TimSort-LLVM',
	#tag : 'Indices'
}

{ #category : 'instance creation' }
TimSortLLVMStringRanks class >> on: anArray offset: offset count: count descending: aBoolean [

	^ self new setStrings: anArray offset: offset count: count descending: aBoolean
]

{ #category : 'initialization' }
TimSortLLVMStringRanks >> setStrings: anArray offset: anInteger count: anotherInteger descending: aBoolean [

	| sample |
	self setOffset: anInteger count: anotherInteger descending: aBoolean.
	strings := anArray.
	prefixLength := 0.
	sample := (1 to: 32) collect: [ :k | strings at: offset + 1 + (count - 1 * (k - 1) // 31) ].
	self detectCommonPrefixIn: sample.
	self digitsOf: sample from: 1 to: 32
]

{ #category : 'initialization' }
TimSortLLVMStringRanks >> detectCommonPrefixIn: sample [
	"If all 32 sampled strings share a prefix >= 4 chars, verify across the whole range and start level 0 at that offset."

	| ref pref |
	ref := sample first.
	pref := ref size.
	pref < 4 ifTrue: [ ^ self ].
	2 to: sample size do: [ :k |
		| s lim j |
		s := sample at: k.
		lim := pref min: s size.
		j := 1.
		[ j <= lim and: [ (ref basicAt: j) = (s basicAt: j) ] ] whileTrue: [ j := j + 1 ].
		pref := j - 1.
		pref < 4 ifTrue: [ ^ self ] ].
	(TimSortLLVMCodec
		 allStrings: strings
		 from: offset + 1
		 to: offset + count
		 matchPrefixOf: ref
		 length: pref) ifTrue: [ prefixLength := pref ]
]

{ #category : 'initialization' }
TimSortLLVMStringRanks >> digitsOf: anArray from: start to: stop [

	| statistics least greatest maxRem |
	statistics := TimSortLLVMCodec statisticsOf: anArray from: start to: stop into: (Array new: 3).
	greatest := statistics second.
	least := statistics first min: greatest.
	base := least - 1.
	radix := greatest - base + 1.
	maxRem := (statistics third - prefixLength) max: 1.
	width := 1.
	limit := radix.
	[ width < maxRem and: [ (limit * radix) highBit + indexBits <= 60 ] ] whileTrue: [
		width := width + 1.
		limit := limit * radix ]
]

{ #category : 'private' }
TimSortLLVMStringRanks >> ranksOf: anArray from: start count: size depth: depth [

	| ranks |
	ranks := Array new: size.
	[
	longest := TimSortLLVMCodec
		           ranksOf: anArray
		           from: start
		           depth: depth
		           width: width
		           base: base
		           radix: radix
		           into: ranks.
	longest < 0 ] whileTrue: [ self digitsOf: strings from: offset + 1 to: offset + count ].
	^ ranks
]

{ #category : 'private' }
TimSortLLVMStringRanks >> sortRun [

	(TimSortLLVMCodec isByteStringRun: strings from: offset + 1 to: offset + count descending: descending) ifTrue: [
		1 to: count do: [ :k | indices at: k put: offset + k ].
		^ true ].
	(TimSortLLVMCodec isByteStringRun: strings from: offset + 1 to: offset + count descending: descending not) ifFalse: [ ^ false ].
	TimSortLLVMCodec reverseByteStrings: strings from: offset + 1 to: offset + count into: indices indices: true.
	^ true
]

{ #category : 'private' }
TimSortLLVMStringRanks >> sortAll [

	| ranks packed |
	ranks := self ranksOf: strings from: offset + 1 count: count depth: prefixLength.
	packed := self
		          sortIndicesBy: ranks
		          base: (descending ifTrue: [ limit - 1 ] ifFalse: [ 0 ])
		          bits: (limit - 1) highBit.
	longest > (prefixLength + width) ifTrue: [
		self addTiesOf: packed count: count bits: indexBits from: 1 depth: prefixLength ]
]

{ #category : 'private' }
TimSortLLVMStringRanks >> ranksFrom: first to: last depth: depth [

	| ranks |
	ranks := self
		         ranksOf: ((first to: last) collect: [ :k | strings at: (indices at: k) ])
		         from: 1
		         count: last - first + 1
		         depth: depth.
	^ descending
		  ifTrue: [ ranks collect: [ :rank | limit - 1 - rank ] ]
		  ifFalse: [ ranks ]
]

{ #category : 'private' }
TimSortLLVMStringRanks >> depthAfter: depth [

	^ depth + width
]

{ #category : 'private' }
TimSortLLVMStringRanks >> isRank: anInteger finalAt: depth [

	| digits |
	longest <= (depth + width) ifTrue: [ ^ true ].
	digits := descending
		          ifTrue: [ limit - 1 - anInteger ]
		          ifFalse: [ anInteger ].
	^ digits \\ radix = 0
]
