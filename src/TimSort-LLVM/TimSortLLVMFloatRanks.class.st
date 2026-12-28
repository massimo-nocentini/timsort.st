"
I am the two-level IEEE-754 `(uHi32, uLo32)` `TimSortLLVMIndexSorter` for full-range 64-bit `Float64Array` buffers (including `BoxedFloat64` `1e100`..`1.7976931348623157e308`, subnormals `Float fminDenormalized`, `+-Infinity`, `-0.0`/`+0.0`, and quiet/signaling/negative `NaN` payloads) and homogeneous `Float` object `Array`s mixing `SmallFloat64` and `BoxedFloat64`.
I also provide 1-pass 32-bit `WordArray` rank extraction for `Float32Array` preserving raw 32-bit signaling-`NaN` payloads.
"
Class {
	#name : 'TimSortLLVMFloatRanks',
	#superclass : 'TimSortLLVMIndexSorter',
	#instVars : [
		'uHiWords',
		'uLoWords',
		'values',
		'hasNaN'
	],
	#category : 'TimSort-LLVM-Indices',
	#package : 'TimSort-LLVM',
	#tag : 'Indices'
}

{ #category : 'instance creation' }
TimSortLLVMFloatRanks class >> float32RankWordsOf: aFloat32Array from: start count: count intoRaw: rawWordsOrNil [
	"Map count raw 32-bit binary32 words of aFloat32Array to order-preserving unsigned 32-bit keys (-0.0 == +0.0, all NaNs == 16rFFFFFFFF after +Infinity), optionally saving the raw 32-bit words into rawWordsOrNil."

	| uKeys |
	uKeys := WordArray new: count.
	1 to: count do: [ :k |
		| w mag uKey |
		w := aFloat32Array basicAt: start + k - 1.
		rawWordsOrNil ifNotNil: [ rawWordsOrNil at: k put: w ].
		mag := w bitAnd: 16r7FFFFFFF.
		uKey := mag > 16r7F800000
			        ifTrue: [ 16rFFFFFFFF ]
			        ifFalse: [
				        mag = 0
					        ifTrue: [ 16r80000000 ]
					        ifFalse: [
						        w >= 16r80000000
							        ifTrue: [ w bitXor: 16rFFFFFFFF ]
							        ifFalse: [ w bitOr: 16r80000000 ] ] ].
		uKeys at: k put: uKey ].
	^ uKeys
]

{ #category : 'instance creation' }
TimSortLLVMFloatRanks class >> onFloatBuffer: aFloat64Array from: start count: count descending: aBoolean [
	"Build a 2-level IEEE-754 rank sorter over start..start+count-1 of aFloat64Array (NaNs ordered after all numbers ascending, first descending, equal to each other; -0.0 equal to +0.0), or nil if count exceeds 60-bit SmallInteger packing capacity."

	| hiWords loWords vals seenNaN |
	count <= 16r10000000 ifFalse: [ ^ nil ].
	hiWords := WordArray new: count.
	loWords := WordArray new: count.
	vals := Array new: count.
	seenNaN := false.
	1 to: count do: [ :k |
		| f hi lo magHi uHi uLo |
		f := aFloat64Array at: start + k - 1.
		vals at: k put: f.
		hi := f basicAt: 1.
		lo := f basicAt: 2.
		magHi := hi bitAnd: 16r7FFFFFFF.
		(magHi > 16r7FF00000 or: [ magHi = 16r7FF00000 and: [ lo ~= 0 ] ])
			ifTrue: [
				seenNaN := true.
				uHi := 16rFFFFFFFF.
				uLo := 0 ]
			ifFalse: [
				(magHi = 0 and: [ lo = 0 ])
					ifTrue: [
						uHi := 16r80000000.
						uLo := 0 ]
					ifFalse: [
						hi >= 16r80000000
							ifTrue: [
								uHi := hi bitXor: 16rFFFFFFFF.
								uLo := lo bitXor: 16rFFFFFFFF ]
							ifFalse: [
								uHi := hi bitOr: 16r80000000.
								uLo := lo ] ] ].
		hiWords at: k put: uHi.
		loWords at: k put: uLo ].
	^ self new
		  setUHi: hiWords
		  uLo: loWords
		  values: vals
		  hasNaN: seenNaN
		  offset: start - 1
		  count: count
		  descending: aBoolean
]

{ #category : 'instance creation' }
TimSortLLVMFloatRanks class >> onFloatObjects: anArray from: start count: count descending: aBoolean [
	"Build a 2-level IEEE-754 rank sorter over start..start+count-1 of anArray when all elements are non-NaN Float instances (SmallFloat64 and/or BoxedFloat64); answer nil if any non-Float or NaN is present."

	| hiWords loWords |
	count <= 16r10000000 ifFalse: [ ^ nil ].
	hiWords := WordArray new: count.
	loWords := WordArray new: count.
	1 to: count do: [ :k |
		| f cls hi lo magHi uHi uLo |
		f := anArray at: start + k - 1.
		cls := f class.
		(cls == SmallFloat64 or: [ cls == BoxedFloat64 ]) ifFalse: [ ^ nil ].
		hi := f basicAt: 1.
		lo := f basicAt: 2.
		magHi := hi bitAnd: 16r7FFFFFFF.
		(magHi > 16r7FF00000 or: [ magHi = 16r7FF00000 and: [ lo ~= 0 ] ]) ifTrue: [ ^ nil ].
		(magHi = 0 and: [ lo = 0 ])
			ifTrue: [
				uHi := 16r80000000.
				uLo := 0 ]
			ifFalse: [
				hi >= 16r80000000
					ifTrue: [
						uHi := hi bitXor: 16rFFFFFFFF.
						uLo := lo bitXor: 16rFFFFFFFF ]
					ifFalse: [
						uHi := hi bitOr: 16r80000000.
						uLo := lo ] ].
		hiWords at: k put: uHi.
		loWords at: k put: uLo ].
	^ self new
		  setUHi: hiWords
		  uLo: loWords
		  values: nil
		  hasNaN: false
		  offset: start - 1
		  count: count
		  descending: aBoolean
]

{ #category : 'private' }
TimSortLLVMFloatRanks >> depthAfter: depth [

	^ depth + 1
]

{ #category : 'accessing' }
TimSortLLVMFloatRanks >> hasNaN [

	^ hasNaN
]

{ #category : 'private' }
TimSortLLVMFloatRanks >> isRank: anInteger finalAt: depth [

	depth > 0 ifTrue: [ ^ true ].
	^ descending
		  ifTrue: [ anInteger = 0 ]
		  ifFalse: [ anInteger = 16rFFFFFFFF ]
]

{ #category : 'private' }
TimSortLLVMFloatRanks >> ranksFrom: first to: last depth: depth [

	^ (first to: last) collect: [ :k |
		  | lo |
		  lo := uLoWords at: (indices at: k) - offset.
		  descending
			  ifTrue: [ 16rFFFFFFFF - lo ]
			  ifFalse: [ lo ] ]
]

{ #category : 'initialization' }
TimSortLLVMFloatRanks >> setUHi: hiWords uLo: loWords values: valsOrNil hasNaN: nanBoolean offset: anInteger count: anotherInteger descending: aBoolean [

	self setOffset: anInteger count: anotherInteger descending: aBoolean.
	uHiWords := hiWords.
	uLoWords := loWords.
	values := valsOrNil.
	hasNaN := nanBoolean
]

{ #category : 'private' }
TimSortLLVMFloatRanks >> sortAll [

	| packed |
	packed := self
		          sortIndicesBy: uHiWords
		          base: (descending ifTrue: [ 16rFFFFFFFF ] ifFalse: [ 0 ])
		          bits: 32.
	self addTiesOf: packed count: count bits: indexBits from: 1 depth: 0
]

{ #category : 'private' }
TimSortLLVMFloatRanks >> sortRun [

	^ false
]

{ #category : 'accessing' }
TimSortLLVMFloatRanks >> values [

	^ values
]
