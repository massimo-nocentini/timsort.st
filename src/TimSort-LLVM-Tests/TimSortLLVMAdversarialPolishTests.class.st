"
I test adversarial edge cases, strict backend contract validation, concurrent `Process >> #terminate` multiset preservation across all sorters, `BoxedFloat64`-range & subnormal `Float64Array` sorting, and multi-level `> 6`-char & `N > 262,143` `ByteString` sorting in `TimSort-LLVM`.
"
Class {
	#name : 'TimSortLLVMAdversarialPolishTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'accessing' }
TimSortLLVMAdversarialPolishTests class >> defaultTimeLimit [

	^ 120 seconds
]

{ #category : 'asserting' }
TimSortLLVMAdversarialPolishTests >> assertFailure: anObject ec: expectedSymbol [

	self
		assert: anObject timSortFailed
		description: 'Expected TimSortFailure(' , expectedSymbol printString , '), got ' , anObject printString.
	self assert: anObject ec equals: expectedSymbol
]

{ #category : 'asserting' }
TimSortLLVMAdversarialPolishTests >> assertIdenticalSlots: actual to: expected [

	self assert: actual class identicalTo: expected class.
	self assert: actual size equals: expected size.
	1 to: expected size do: [ :i |
		(actual at: i) == (expected at: i) ifFalse: [
			self fail: 'Slot ' , i asString , ' differs by identity' ] ]
]

{ #category : 'asserting' }
TimSortLLVMAdversarialPolishTests >> assertSameBits: actual as: expected [

	self assert: actual class identicalTo: expected class.
	self assert: actual basicSize equals: expected basicSize.
	1 to: expected basicSize do: [ :i |
		(actual basicAt: i) = (expected basicAt: i) ifFalse: [
			self fail: 'Raw word ' , i asString , ' differs in ' , expected class name ] ]
]

{ #category : 'helpers' }
TimSortLLVMAdversarialPolishTests >> random [

	^ Random seed: 20261229
]

{ #category : 'tests - contract' }
TimSortLLVMAdversarialPolishTests >> testArgSortAliasingSizeKindBooleanReadOnlyAndStringClassesValidation [

	| floatKeys smiKeys buf method boxed large roPerm |
	"1. perm == keys on Float array must fail with #'bad argument' and leave keys untouched"
	floatKeys := { 3.0. 1.0. 2.0 }.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: floatKeys
				 kind: nil
				 into: floatKeys
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.
	self assert: floatKeys equals: #( 3.0 1.0 2.0 ).

	"2. perm == keys on mixed 32-bit / 61-bit SmallInteger array must fail with #'bad argument' and leave keys untouched"
	smiKeys := { -10. (1 bitShift: 50). -5 }.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: smiKeys
				 kind: nil
				 into: smiKeys
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.
	self assert: smiKeys equals: { -10. (1 bitShift: 50). -5 }.

	"3. perm size ~= count (both larger and smaller) and non-Array perm must fail with #'bad argument'"
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (Array new: 4)
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (Array new: 2)
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (OrderedCollection new: 3)
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (WeakArray new: 3)
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad argument'.

	"4. Read-only perm must fail with #'no modification'"
	roPerm := (Array new: 3) beReadOnlyObject; yourself.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: roPerm
				 from: 1
				 to: 3
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'no modification'.

	"5. Out-of-bounds range must fail with #'bad index'"
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (Array new: 2)
				 from: 0
				 to: 1
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad index'.
	self
		assertFailure: (TimSortLLVMBackend
				 argSort: #( 30 10 20 )
				 kind: nil
				 into: (Array new: 2)
				 from: 3
				 to: 4
				 descending: false
				 stringClasses: TimSort stringClasses)
		ec: #'bad index'.

	"6. Mismatched kindOrNil on buffers, CompiledMethod, BoxedFloat64, LargeInteger"
	buf := Float64Array withAll: #( 3.0 1.0 2.0 ).
	method := Object >> #printString.
	boxed := 1.0e300 * 2.
	large := 1 bitShift: 100.
	{
		[ TimSortLLVMBackend argSort: buf kind: nil into: (Array new: 3) from: 1 to: 3 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: buf kind: TimSort kindUInt8 into: (Array new: 3) from: 1 to: 3 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: TimSort kindUInt8 into: (Array new: 3) from: 1 to: 3 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: method kind: TimSort kindUInt8 into: (Array new: 2) from: 1 to: 2 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: boxed kind: TimSort kindUInt32 into: (Array new: 2) from: 1 to: 2 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: large kind: TimSort kindUInt8 into: (Array new: 2) from: 1 to: 2 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: nil into: (Array new: 3) from: 1 to: 3 descending: nil stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: nil into: (Array new: 3) from: 1 to: 3 descending: 0 stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: nil into: (Array new: 3) from: 1.0 to: 3 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: nil into: (Array new: 3) from: 1 to: 3 descending: false stringClasses: #( 1 2 3 4 ) ].
		[ TimSortLLVMBackend argSort: #( 3 1 2 ) kind: nil into: (Array new: 3) from: 1 to: 3 descending: false stringClasses: #(  ) ] }
		do: [ :blk | self assertFailure: blk value ec: #'bad argument' ].
	self assert: buf asArray equals: #( 3.0 1.0 2.0 )
]

{ #category : 'tests - contract' }
TimSortLLVMAdversarialPolishTests >> testSortBufferAndSortObjectsValidationAndStringClasses [

	| buf arr method bytecodes boxed large strings customClasses |
	buf := Float64Array withAll: #( 3.0 1.0 2.0 ).
	arr := #( 3 1 2 ) copy.
	method := Object >> #printString.
	bytecodes := (method initialPC to: method endPC) collect: [ :k | method at: k ].
	boxed := 1.0e300 * 2.
	large := 1 bitShift: 100.

	{
		[ TimSortLLVMBackend sortBuffer: buf kind: TimSort kindUInt8 from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat32 from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: buf kind: 0 from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: buf kind: 9 from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: buf kind: nil from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: arr kind: TimSort kindUInt64 from: 1 to: 3 descending: false ].
		[ TimSortLLVMBackend sortBuffer: method kind: TimSort kindUInt8 from: method initialPC to: method endPC descending: false ].
		[ TimSortLLVMBackend sortBuffer: boxed kind: TimSort kindUInt32 from: 1 to: 2 descending: false ].
		[ TimSortLLVMBackend sortBuffer: large kind: TimSort kindUInt8 from: 1 to: 2 descending: false ].
		[ TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat64 from: 1 to: 3 descending: 1 ].
		[ TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat64 from: 1 to: 3 descending: nil ].
		[ TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat64 from: 1.0 to: 3 descending: false ].
		[ TimSortLLVMBackend sortObjects: arr from: 1 to: 3 descending: nil stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend sortObjects: arr from: 1 to: 3 descending: 0 stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend sortObjects: arr from: 1.0 to: 3 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend sortObjects: arr from: 1 to: 3 descending: false stringClasses: #( 1 2 3 4 ) ].
		[ TimSortLLVMBackend sortObjects: arr from: 1 to: 3 descending: false stringClasses: #(  ) ].
		[ TimSortLLVMBackend sortObjects: arr from: 1 to: 3 descending: false stringClasses: 'notAnArray' ].
		[ TimSortLLVMBackend sortObjects: (WeakArray with: 'b' with: 'a') from: 1 to: 2 descending: false stringClasses: TimSort stringClasses ].
		[ TimSortLLVMBackend sortObjects: (OrderedCollection withAll: #( 2 1 )) from: 1 to: 2 descending: false stringClasses: TimSort stringClasses ] }
		do: [ :blk | self assertFailure: blk value ec: #'bad argument' ].

	self assert: buf asArray equals: #( 3.0 1.0 2.0 ).
	self assert: arr equals: #( 3 1 2 ).
	self assert: ((method initialPC to: method endPC) collect: [ :k | method at: k ]) equals: bytecodes.

	"Valid 4-Behavior stringClasses excluding ByteString must still sort cleanly via natural order without crashing or failing"
	customClasses := { WideString. WideSymbol. WideString. WideSymbol }.
	strings := { 'b' copy. 'a' copy. 'c' copy. 'a' copy }.
	self
		assertIdenticalSlots: (TimSortLLVMBackend
				 sortObjects: strings copy
				 from: 1
				 to: 4
				 descending: false
				 stringClasses: customClasses)
		to: (TimSortPortBackend
				 sortObjects: strings copy
				 from: 1
				 to: 4
				 descending: false
				 stringClasses: customClasses).
	self
		assert: (TimSortLLVMBackend
				 argSort: strings
				 kind: nil
				 into: (Array new: 4)
				 from: 1
				 to: 4
				 descending: false
				 stringClasses: customClasses)
		equals: #( 2 4 1 3 )
]

{ #category : 'tests - safety' }
TimSortLLVMAdversarialPolishTests >> testConcurrentProcessTerminatePreservesMultisetAcrossAllSorters [

	| random n smiOrig smiSorted f64Orig f64Sorted i32Orig i32Sorted strOrig strSorted blkOrig blkSorted |
	random := self random.
	n := 40000.

	smiOrig := ((1 to: n) collect: [ :i | (random nextInteger: n) - (n // 2) ]) asArray.
	smiSorted := smiOrig sorted.

	f64Orig := Float64Array new: n.
	1 to: n do: [ :i | f64Orig at: i put: ((random nextInteger: n) / 17.0) - 1000.0 ].
	f64Sorted := f64Orig asArray sorted.

	i32Orig := IntegerArray new: n.
	1 to: n do: [ :i | i32Orig at: i put: (random nextInteger: 1000000) - 500000 ].
	i32Sorted := i32Orig asArray sorted.

	strOrig := ((1 to: n) collect: [ :i | 'pfx_' , ((random nextInteger: n) printString) ]) asArray.
	strSorted := strOrig sorted.

	blkOrig := ((1 to: 2000) collect: [ :i | (random nextInteger: 1000) ]) asArray.
	blkSorted := blkOrig sorted.

	1 to: 6 do: [ :trial |
		| smiWork f64Work i32Work strWork blkWork procs |
		smiWork := smiOrig copy.
		f64Work := f64Orig copy.
		i32Work := i32Orig copy.
		strWork := strOrig copy.
		blkWork := blkOrig copy.

		procs := {
			         ([ TimSortLLVMBackend
					        sortObjects: smiWork
					        from: 1
					        to: n
					        descending: trial even
					        stringClasses: TimSort stringClasses ] forkAt: Processor userBackgroundPriority).
			         ([ TimSortLLVMBackend
					        sortBuffer: f64Work
					        kind: TimSort kindFloat64
					        from: 1
					        to: n
					        descending: trial even ] forkAt: Processor userBackgroundPriority).
			         ([ TimSortLLVMBackend
					        sortBuffer: i32Work
					        kind: TimSort kindInt32
					        from: 1
					        to: n
					        descending: trial even ] forkAt: Processor userBackgroundPriority).
			         ([ TimSortLLVMBackend
					        sortObjects: strWork
					        from: 1
					        to: n
					        descending: trial even
					        stringClasses: TimSort stringClasses ] forkAt: Processor userBackgroundPriority).
			         ([ | c |
				        c := 0.
				        TimSortLLVMBackend
					        sort: blkWork
					        from: 1
					        to: blkWork size
					        with: [ :a :b |
						        (c := c + 1) \\ 17 = 0 ifTrue: [ Processor yield ].
						        a <= b ] ] forkAt: Processor userBackgroundPriority) }.
		(Delay forMilliseconds: trial) wait.
		procs do: #terminate.

		smiWork sorted = smiSorted ifFalse: [ self fail: 'SmallInteger Array multiset corrupted on terminate' ].
		f64Work asArray sorted = f64Sorted ifFalse: [ self fail: 'Float64Array multiset corrupted on terminate' ].
		i32Work asArray sorted = i32Sorted ifFalse: [ self fail: 'IntegerArray multiset corrupted on terminate' ].
		strWork sorted = strSorted ifFalse: [ self fail: 'ByteString Array multiset corrupted on terminate' ].
		blkWork sorted = blkSorted ifFalse: [ self fail: 'sort:with: multiset corrupted on terminate' ] ]
]

{ #category : 'tests - float64' }
TimSortLLVMAdversarialPolishTests >> testBoxedFloat64RangeAndSubnormalFloat64ArrayAndArgSort [

	| random pool n buf |
	random := self random.
	pool := {
		        1.0e100.
		        -1.0e100.
		        1.0e250.
		        -1.0e250.
		        1.7976931348623157e308.
		        -1.7976931348623157e308.
		        1.0e-310.
		        -1.0e-310.
		        Float fminDenormalized.
		        Float fminDenormalized negated.
		        -0.0.
		        0.0.
		        Float infinity.
		        Float negativeInfinity.
		        1.5.
		        -1.5 }.
	n := 4000.
	buf := Float64Array new: n.
	1 to: n do: [ :i |
		| r |
		r := random nextInteger: 10.
		r = 1
			ifTrue: [ buf basicAt: i put: 16r7FF8000000000000 + i ]
			ifFalse: [
				r <= 6
					ifTrue: [ buf at: i put: (pool atRandom: random) * (1.0 + ((i \\ 7) * 1.0e-12)) ]
					ifFalse: [ buf at: i put: (pool atRandom: random) ] ] ].

	#( false true ) do: [ :desc |
		| actual expected actualPerm expectedPerm |
		actual := TimSortLLVMBackend
			          sortBuffer: buf copy
			          kind: TimSort kindFloat64
			          from: 1
			          to: n
			          descending: desc.
		expected := TimSortPortBackend
			            sortBuffer: buf copy
			            kind: TimSort kindFloat64
			            from: 1
			            to: n
			            descending: desc.
		self assertSameBits: actual as: expected.

		actualPerm := TimSortLLVMBackend
			              argSort: buf
			              kind: TimSort kindFloat64
			              into: (Array new: n)
			              from: 1
			              to: n
			              descending: desc
			              stringClasses: TimSort stringClasses.
		expectedPerm := TimSortPortBackend
			                argSort: buf
			                kind: TimSort kindFloat64
			                into: (Array new: n)
			                from: 1
			                to: n
			                descending: desc
			                stringClasses: nil.
		self assert: actualPerm equals: expectedPerm ]
]

{ #category : 'tests - strings' }
TimSortLLVMAdversarialPolishTests >> testByteStringsBeyond6CharsAndBeyond262kElements [

	| random longStrings bigN bigStrings actualPerm expectedPerm |
	random := self random.

	"1. Multi-level shared prefixes (4, 6, 8, 12, 28 bytes) + embedded NULs + ties"
	longStrings := (1 to: 3000) collect: [ :i |
		               | pfx |
		               pfx := #( 'abcd' 'abcdef' 'abcdefgh' 'abcdefghijkl' 'shared_prefix_28_bytes_0000_' )
			                      at: i \\ 5 + 1.
		               (pfx , ((random nextInteger: 40) printString)
		                , (i \\ 11 = 0
				                 ifTrue: [ String with: Character null with: (Character value: i \\ 5) ]
				                 ifFalse: [ '' ])) copy ].
	#( false true ) do: [ :desc |
		self
			assertIdenticalSlots: (TimSortLLVMBackend
					 sortObjects: longStrings copy
					 from: 1
					 to: longStrings size
					 descending: desc
					 stringClasses: TimSort stringClasses)
			to: (TimSortPortBackend
					 sortObjects: longStrings copy
					 from: 1
					 to: longStrings size
					 descending: desc
					 stringClasses: nil).
		actualPerm := TimSortLLVMBackend
			              argSort: longStrings
			              kind: nil
			              into: (Array new: longStrings size)
			              from: 1
			              to: longStrings size
			              descending: desc
			              stringClasses: TimSort stringClasses.
		expectedPerm := TimSortPortBackend
			                argSort: longStrings
			                kind: nil
			                into: (Array new: longStrings size)
			                from: 1
			                to: longStrings size
			                descending: desc
			                stringClasses: nil.
		self assert: actualPerm equals: expectedPerm ].

	"2. N = 270,000 (> 262,143 Packed18 index limit) with 1..7 digit ByteStrings"
	bigN := 270000.
	bigStrings := Array new: bigN.
	1 to: bigN do: [ :i |
		bigStrings at: i put: ((random nextInteger: 10000000) - 1) printString ].
	#( false true ) do: [ :desc |
		| sorted prev |
		sorted := TimSortLLVMBackend
			          sortObjects: bigStrings copy
			          from: 1
			          to: bigN
			          descending: desc
			          stringClasses: TimSort stringClasses.
		prev := sorted at: 1.
		2 to: bigN do: [ :k |
			| cur |
			cur := sorted at: k.
			desc
				ifTrue: [ self assert: prev >= cur ]
				ifFalse: [ self assert: prev <= cur ].
			prev := cur ] ]
]
