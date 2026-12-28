"
I run randomized differential tests (1,000 object subrange sorts, 300 buffer + argSort subrange sorts, and inconsistent/lying/random sortBlock comparison-count & permutation trace tests) verifying 100% equivalence of `TimSortLLVMBackend` with `TimSortPortBackend` and `TimSortSmalltalk`.
"
Class {
	#name : 'TimSortLLVMDifferentialGateTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'accessing' }
TimSortLLVMDifferentialGateTests class >> defaultTimeLimit [

	^ 120 seconds
]

{ #category : 'helpers' }
TimSortLLVMDifferentialGateTests >> assert: actual sameAs: expected [

	self assert: actual size equals: expected size.
	1 to: expected size do: [ :i |
		(actual at: i) == (expected at: i) ifFalse: [
			self fail: 'slot ' , i printString ] ]
]

{ #category : 'helpers' }
TimSortLLVMDifferentialGateTests >> random [

	^ Random seed: 20261118
]

{ #category : 'tests' }
TimSortLLVMDifferentialGateTests >> testArgSortsAndBuffersDifferential [

	| random classes |
	random := self random.
	classes := {
		           Float64Array.
		           Float32Array.
		           IntegerArray.
		           WordArray.
		           DoubleByteArray.
		           ByteArray.
		           DoubleWordArray }.
	300 timesRepeat: [
		| class kind n buffer start stop descending a b keys |
		class := classes atRandom: random.
		kind := TimSort kindOf: (class new: 0).
		n := random nextInteger: 200.
		buffer := class new: n.
		1 to: n do: [ :i |
			buffer at: i put: ((kind = TimSort kindFloat64 or: [ kind = TimSort kindFloat32 ])
					 ifTrue: [
						 (random nextInteger: 5) = 1
							 ifTrue: [ Float nan ]
							 ifFalse: [ ((random nextInteger: 21) - 11) / 2.0 ] ]
					 ifFalse: [ random nextInteger: 50 ]) ].
		start := random nextInteger: n.
		stop := start - 1 + (random nextInteger: n - start + 2) - 1.
		descending := random next < 0.5.

		a := TimSortLLVMBackend
			     sortBuffer: buffer copy
			     kind: kind
			     from: start
			     to: stop
			     descending: descending.
		b := TimSortPortBackend
			     sortBuffer: buffer copy
			     kind: kind
			     from: start
			     to: stop
			     descending: descending.
		1 to: buffer basicSize do: [ :i |
			self assert: (a basicAt: i) equals: (b basicAt: i) ].

		a := TimSortLLVMBackend
			     argSort: buffer
			     kind: kind
			     into: (Array new: stop - start + 1)
			     from: start
			     to: stop
			     descending: descending
			     stringClasses: TimSort stringClasses.
		b := TimSortPortBackend
			     argSort: buffer
			     kind: kind
			     into: (Array new: stop - start + 1)
			     from: start
			     to: stop
			     descending: descending
			     stringClasses: nil.
		self assert: a equals: b.

		keys := TimSortTestData numbers: n random: random.
		a := TimSortLLVMBackend
			     argSort: keys
			     kind: nil
			     into: (Array new: stop - start + 1)
			     from: start
			     to: stop
			     descending: descending
			     stringClasses: TimSort stringClasses.
		b := TimSortPortBackend
			     argSort: keys
			     kind: nil
			     into: (Array new: stop - start + 1)
			     from: start
			     to: stop
			     descending: descending
			     stringClasses: nil.
		self assert: a equals: b ]
]

{ #category : 'tests' }
TimSortLLVMDifferentialGateTests >> testInconsistentAndLyingSortBlocksMatchExactTrace [

	| random |
	random := self random.
	#( 2 3 10 33 64 65 100 300 1000 3000 ) do: [ :n |
		| items seed lieA lieB countA countB |
		items := (1 to: n) collect: [ :i | (random nextInteger: n // 4 + 1) -> i ].
		self
			assert: (TimSortLLVMBackend sort: items copy from: 1 to: n with: [ :a :b | a key < b key ])
			sameAs: (TimSortSmalltalk sort: items copy by: [ :a :b | a key < b key ]).
		self
			assert: (TimSortLLVMBackend
					 sort: items copy
					 from: 1
					 to: n
					 with: [ :a :b | (a value * 7919 + (b value * 104729)) \\ 3 ~= 0 ])
			sameAs: (TimSortSmalltalk
					 sort: items copy
					 by: [ :a :b | (a value * 7919 + (b value * 104729)) \\ 3 ~= 0 ]).
		seed := random nextInteger: 1000000.
		lieA := Random seed: seed.
		lieB := Random seed: seed.
		countA := countB := 0.
		self
			assert: (TimSortLLVMBackend
					 sort: items copy
					 from: 1
					 to: n
					 with: [ :a :b |
						 countA := countA + 1.
						 lieA next < 0.5 ])
			sameAs: (TimSortSmalltalk
					 sort: items copy
					 by: [ :a :b |
						 countB := countB + 1.
						 lieB next < 0.5 ]).
		self assert: countA equals: countB.
		lieA := Random seed: seed.
		lieB := Random seed: seed.
		self
			assert: (TimSortLLVMBackend
					 sort: items copy
					 from: 1
					 to: n
					 with: [ :a :b |
						 (lieA nextInteger: 50) = 1
							 ifTrue: [ a key > b key ]
							 ifFalse: [ a key <= b key ] ])
			sameAs: (TimSortSmalltalk
					 sort: items copy
					 by: [ :a :b |
						 (lieB nextInteger: 50) = 1
							 ifTrue: [ a key > b key ]
							 ifFalse: [ a key <= b key ] ]) ]
]

{ #category : 'tests' }
TimSortLLVMDifferentialGateTests >> testRandomObjectsDifferential [

	| random |
	random := self random.
	1000 timesRepeat: [
		| n items start stop descending |
		n := random nextInteger: 120.
		items := (random nextInteger: 3) = 1
			         ifTrue: [ TimSortTestData numbers: n random: random ]
			         ifFalse: [
				         (random nextInteger: 2) = 1
					         ifTrue: [ TimSortTestData strings: n random: random ]
					         ifFalse: [ (1 to: n) collect: [ :i | ((random nextInteger: 99999) - 1) printString ] ] ].
		start := random nextInteger: n.
		stop := start - 1 + (random nextInteger: n - start + 2) - 1.
		descending := random next < 0.5.
		self
			assert: (TimSortLLVMBackend
					 sortObjects: items copy
					 from: start
					 to: stop
					 descending: descending
					 stringClasses: TimSort stringClasses)
			sameAs: (TimSortPortBackend
					 sortObjects: items copy
					 from: start
					 to: stop
					 descending: descending
					 stringClasses: nil) ]
]
