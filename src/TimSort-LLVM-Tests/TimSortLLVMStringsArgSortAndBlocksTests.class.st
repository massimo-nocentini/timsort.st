"
I unit-test and differentially verify `TimSortLLVMBackend` against `TimSortPortBackend` and `TimSortSmalltalk` on:
- Strings (`ByteString`, `ByteSymbol`, `WideString`, `WideSymbol`, empty strings, NUL bytes, long common prefixes >= 7..100 bytes, ties preserving `==`, subranges, ascending & descending);
- `argSort:kind:into:from:to:descending:stringClasses:` across object arrays (32-bit & 61-bit `SmallInteger`s, `Float`s with `-0.0`/`0.0`, exact numbers beyond `2^53`, strings, fractions) and all numeric buffer types (including `Float64Array` & `Float32Array` with NaNs and `-0.0`);
- `sort:from:to:with:` across clean natural/key sortBlocks (`[ :a :b | a <= b ]`, `[ :a :b | a >= b ]`, `[ :a :b | a key <= b key ]`, `[ :a :b | a key >= b key ]`), `Association` subclasses, custom blocks, strict `<` blocks, `OrderedCollection`/`Text`/buffers, subranges, read-only retry, and permutation preservation under exception, non-local return, and `Process >> #terminate`.
"
Class {
	#name : 'TimSortLLVMStringsArgSortAndBlocksTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'accessing' }
TimSortLLVMStringsArgSortAndBlocksTests class >> defaultTimeLimit [

	^ 120 seconds
]

{ #category : 'asserting' }
TimSortLLVMStringsArgSortAndBlocksTests >> assertArgSortArrayDifferential: keys [

	| n |
	n := keys size.
	#( false true ) do: [ :desc |
		| actual expected |
		actual := TimSortLLVMBackend
			          argSort: keys
			          kind: nil
			          into: (Array new: n)
			          from: 1
			          to: n
			          descending: desc
			          stringClasses: TimSort stringClasses.
		expected := TimSortPortBackend
			            argSort: keys
			            kind: nil
			            into: (Array new: n)
			            from: 1
			            to: n
			            descending: desc
			            stringClasses: TimSort stringClasses.
		self assert: actual equals: expected ].

	n >= 6 ifTrue: [
		| subN |
		subN := n - 4.
		#( false true ) do: [ :desc |
			| actual expected |
			actual := TimSortLLVMBackend
				          argSort: keys
				          kind: nil
				          into: (Array new: subN)
				          from: 3
				          to: n - 2
				          descending: desc
				          stringClasses: TimSort stringClasses.
			expected := TimSortPortBackend
				            argSort: keys
				            kind: nil
				            into: (Array new: subN)
				            from: 3
				            to: n - 2
				            descending: desc
				            stringClasses: TimSort stringClasses.
			self assert: actual equals: expected ] ]
]

{ #category : 'asserting' }
TimSortLLVMStringsArgSortAndBlocksTests >> assertArgSortBufferDifferential: aBuffer [

	| kind n |
	kind := TimSort kindOf: aBuffer.
	self assert: kind notNil.
	n := aBuffer size.
	#( false true ) do: [ :desc |
		| actual expected |
		actual := TimSortLLVMBackend
			          argSort: aBuffer
			          kind: kind
			          into: (Array new: n)
			          from: 1
			          to: n
			          descending: desc
			          stringClasses: nil.
		expected := TimSortPortBackend
			            argSort: aBuffer
			            kind: kind
			            into: (Array new: n)
			            from: 1
			            to: n
			            descending: desc
			            stringClasses: nil.
		self assert: actual equals: expected ].

	n >= 6 ifTrue: [
		| subN |
		subN := n - 4.
		#( false true ) do: [ :desc |
			| actual expected |
			actual := TimSortLLVMBackend
				          argSort: aBuffer
				          kind: kind
				          into: (Array new: subN)
				          from: 3
				          to: n - 2
				          descending: desc
				          stringClasses: nil.
			expected := TimSortPortBackend
				            argSort: aBuffer
				            kind: kind
				            into: (Array new: subN)
				            from: 3
				            to: n - 2
				            descending: desc
				            stringClasses: nil.
			self assert: actual equals: expected ] ]
]

{ #category : 'asserting' }
TimSortLLVMStringsArgSortAndBlocksTests >> assertArrayDifferential: anArray [

	| n |
	#( false true ) do: [ :desc |
		| actual expected |
		actual := TimSortLLVMBackend
			          sortObjects: anArray copy
			          from: 1
			          to: anArray size
			          descending: desc
			          stringClasses: TimSort stringClasses.
		expected := TimSortPortBackend
			            sortObjects: anArray copy
			            from: 1
			            to: anArray size
			            descending: desc
			            stringClasses: TimSort stringClasses.
		self assertIdenticalSlots: actual to: expected ].

	n := anArray size.
	n >= 5 ifTrue: [
		#( false true ) do: [ :desc |
			| actual expected |
			actual := TimSortLLVMBackend
				          sortObjects: anArray copy
				          from: 2
				          to: n - 1
				          descending: desc
				          stringClasses: TimSort stringClasses.
			expected := TimSortPortBackend
				            sortObjects: anArray copy
				            from: 2
				            to: n - 1
				            descending: desc
				            stringClasses: TimSort stringClasses.
			self assertIdenticalSlots: actual to: expected ] ]
]

{ #category : 'asserting' }
TimSortLLVMStringsArgSortAndBlocksTests >> assertIdenticalSlots: actual to: expected [

	self assert: actual class identicalTo: expected class.
	self assert: actual size equals: expected size.
	1 to: expected size do: [ :i |
		(actual at: i) == (expected at: i) ifFalse: [
			self fail: 'Slot ' , i asString , ' differs by identity: '
				, (actual at: i) printString , ' vs ' , (expected at: i) printString ] ]
]

{ #category : 'helpers' }
TimSortLLVMStringsArgSortAndBlocksTests >> helperNonLocalReturnOn: anArray [

	TimSortLLVMBackend
		sort: anArray
		from: 1
		to: anArray size
		with: [ :a :b | ^ #escaped ].
	^ #completed
]

{ #category : 'helpers' }
TimSortLLVMStringsArgSortAndBlocksTests >> random [

	^ Random seed: 20261228
]

{ #category : 'tests - strings' }
TimSortLLVMStringsArgSortAndBlocksTests >> testAllFourStringClassesAndEqualCrossClassStability [

	| random cross |
	random := self random.
	cross := {
		         'abc'.
		         #abc.
		         'abc' asWideString.
		         #abd.
		         'abc' copy.
		         TimSortTestData wideSymbol.
		         'ab'.
		         'abc' asWideString.
		         'a' , (String with: (Character value: 945)).
		         ''.
		         #''.
		         '' asWideString }.
	self assertArrayDifferential: cross.
	self assertArrayDifferential: cross reversed.
	10 timesRepeat: [ self assertArrayDifferential: (cross copy shuffleBy: random) ].

	#( 0 1 2 5 16 33 65 257 1000 ) do: [ :n |
		| base |
		base := TimSortTestData strings: n random: random.
		TimSortTestData shapes do: [ :shape |
			self assertArrayDifferential:
				(TimSortTestData shaped: base copy shape: shape random: random) ] ]
]

{ #category : 'tests - argsort' }
TimSortLLVMStringsArgSortAndBlocksTests >> testArgSortOnAllNumericBufferKindsIncludingNaNsAndSignedZeros [

	| random f64 f32 classes |
	random := self random.
	f64 := Float64Array new: 10.
	f64 at: 1 put: 3.0.
	f64 basicAt: 2 put: 16r7FF0000000000001.
	f64 at: 3 put: -0.0.
	f64 at: 4 put: 0.0.
	f64 basicAt: 5 put: 16rFFF8000000000009.
	f64 at: 6 put: -1.5.
	f64 at: 7 put: Float negativeInfinity.
	f64 at: 8 put: 3.0.
	f64 at: 9 put: -0.0.
	f64 at: 10 put: Float infinity.
	self assertArgSortBufferDifferential: f64.

	f32 := Float32Array new: 9.
	f32 at: 1 put: 2.0.
	f32 basicAt: 2 put: 16rFFC00000.
	f32 at: 3 put: -0.0.
	f32 at: 4 put: 0.0.
	f32 basicAt: 5 put: 16r7F800001.
	f32 at: 6 put: -4.0.
	f32 at: 7 put: 2.0.
	f32 at: 8 put: Float infinity.
	f32 at: 9 put: Float negativeInfinity.
	self assertArgSortBufferDifferential: f32.

	classes := (#( #ByteArray #DoubleByteArray #WordArray #Bitmap #IntegerArray #DoubleWordArray #Float32Array #Float64Array )
		            collect: [ :n | Smalltalk globals at: n ifAbsent: [ nil ] ])
		           reject: #isNil.
	classes do: [ :cls |
		| helper |
		helper := TimSortLLVMNumbersAndBuffersTests new.
		#( 0 1 2 16 33 65 260 ) do: [ :n |
			#( #random #sorted #reversed #fewUnique ) do: [ :shape |
				self assertArgSortBufferDifferential:
					(helper makeBuffer: cls size: n shape: shape random: random) ] ] ]
]

{ #category : 'tests - argsort' }
TimSortLLVMStringsArgSortAndBlocksTests >> testArgSortOnObjectArraysAcrossNumbersExactBeyond2To53StringsAndMixed [

	| random smi61 floats shortStrings longStrings |
	random := self random.

	"Empty and singleton"
	self assertArgSortArrayDifferential: #(  ).
	self assertArgSortArrayDifferential: #( 42 ).

	"32-bit SmallIntegers across shapes"
	#( 2 15 33 65 400 ) do: [ :n |
		| arr |
		arr := (1 to: n) collect: [ :i | (random nextInteger: 50) - 25 ].
		TimSortTestData shapes do: [ :shape |
			self assertArgSortArrayDifferential:
				(TimSortTestData shaped: arr copy shape: shape random: random) ] ].

	"61-bit SmallInteger extremes (outside 32-bit Packed28 range)"
	smi61 := {
		         SmallInteger maxVal.
		         SmallInteger minVal.
		         0.
		         SmallInteger maxVal.
		         -1.
		         1.
		         SmallInteger minVal.
		         (1 bitShift: 50).
		         (1 bitShift: 50) negated }.
	self assertArgSortArrayDifferential: smi61.

	"Floats with -0.0, +0.0, Infinities, and BoxedFloat64s"
	floats := { 1.5. -0.0. 0.0. -1.5. 1.0e200. -1.0e200. -0.0. 0.0. Float infinity. Float negativeInfinity. 1.5 }.
	self assertArgSortArrayDifferential: floats.

	"Exact mixed numbers beyond 2^53 and general numbers"
	#( 10 65 400 ) do: [ :n |
		self assertArgSortArrayDifferential: (TimSortTestData exactNumbers: n random: random).
		self assertArgSortArrayDifferential: (TimSortTestData numbers: n random: random) ].

	"Short and long-prefix ByteStrings + 4-class mixed strings"
	shortStrings := (1 to: 300) collect: [ :i | (random nextInteger: 100000) printString ].
	self assertArgSortArrayDifferential: shortStrings.
	longStrings := (1 to: 200) collect: [ :i |
		               'commonPrefix12345_' , ((random nextInteger: 30) printString) ].
	self assertArgSortArrayDifferential: longStrings.
	self assertArgSortArrayDifferential: (TimSortTestData strings: 300 random: random)
]

{ #category : 'tests - strings' }
TimSortLLVMStringsArgSortAndBlocksTests >> testByteStringsNullBytesLongPrefixesTiesAndShapes [

	| random nulEdge longPrefix shortNums |
	random := self random.
	nulEdge := {
		           ''.
		           '' copy.
		           (String with: Character null).
		           (String with: Character null) copy.
		           (String with: Character null with: Character null).
		           'abc'.
		           'abc' copy.
		           'abc' , (String with: Character null).
		           'abcdef'.
		           'abcdef' copy.
		           'abcdef' , (String with: Character null).
		           'abcdef' , (String with: Character null with: $a).
		           'abcdef' , (String with: Character null with: Character null).
		           'B'.
		           'a'.
		           (String with: (Character value: 255)).
		           (String with: (Character value: 128)) }.
	self assertArrayDifferential: nulEdge.
	self assertArrayDifferential: nulEdge reversed.
	10 timesRepeat: [ self assertArrayDifferential: (nulEdge copy shuffleBy: random) ].

	"Long common prefixes (> 6 bytes, > 32 bytes) with duplicate distinct instances"
	longPrefix := (1 to: 400) collect: [ :i |
		              | pfx |
		              pfx := (i odd
			                      ifTrue: [ 'prefix_seven_' ]
			                      ifFalse: [ 'very_long_shared_prefix_exceeding_thirty_two_bytes_0123456789_' ]).
		              (pfx , ((random nextInteger: 25) printString)) copy ].
	TimSortTestData shapes do: [ :shape |
		self assertArrayDifferential:
			(TimSortTestData shaped: longPrefix copy shape: shape random: random) ].

	"TSBench-style numeric printStrings <= 6 chars across sizes and shapes"
	#( 0 1 2 15 32 33 64 65 300 1200 ) do: [ :n |
		shortNums := (1 to: n) collect: [ :i | ((random nextInteger: 999999) - 1) printString ].
		TimSortTestData shapes do: [ :shape |
			self assertArrayDifferential:
				(TimSortTestData shaped: shortNums copy shape: shape random: random) ] ]
]

{ #category : 'tests - sort blocks' }
TimSortLLVMStringsArgSortAndBlocksTests >> testSortWithBlockExceptionNonLocalReturnTerminateAndReadOnlySafety [

	| random original arr count sem proc ro retry |
	random := self random.
	original := (1 to: 250) asArray shuffleBy: random.

	"1. Exception mid-sort preserves exact multiset permutation"
	arr := original copy.
	count := 0.
	self
		should: [
			TimSortLLVMBackend
				sort: arr
				from: 1
				to: arr size
				with: [ :a :b |
					(count := count + 1) = 120 ifTrue: [ ZeroDivide signal ].
					a <= b ] ]
		raise: ZeroDivide.
	self assert: count equals: 120.
	self assert: arr asBag equals: original asBag.

	"2. Non-local return mid-sort preserves permutation"
	arr := original copy.
	self assert: (self helperNonLocalReturnOn: arr) equals: #escaped.
	self assert: arr asBag equals: original asBag.

	"3. Process>>terminate while blocked inside sortBlock preserves permutation"
	arr := original copy.
	sem := Semaphore new.
	count := 0.
	proc := [
		        TimSortLLVMBackend
			        sort: arr
			        from: 1
			        to: arr size
			        with: [ :a :b |
				        (count := count + 1) = 90 ifTrue: [ sem wait ].
				        a <= b ] ] forkAt: Processor activePriority + 1.
	self deny: proc isTerminated.
	proc terminate.
	self assert: proc isTerminated.
	self assert: arr asBag equals: original asBag.

	"4. Non-boolean answer raises Error and preserves permutation"
	arr := #( 4 1 3 2 ) copy.
	self
		should: [ TimSortLLVMBackend sort: arr from: 1 to: 4 with: [ :a :b | nil ] ]
		raise: Error.
	self assert: arr asBag equals: #( 1 2 3 4 ) asBag.

	"5. Resumable Warning completes cleanly"
	arr := original copy.
	count := 0.
	[
		TimSortLLVMBackend
			sort: arr
			from: 1
			to: arr size
			with: [ :a :b |
				(count := count + 1) \\ 25 = 0 ifTrue: [ Warning signal: 'w' ].
				a <= b ] ]
		on: Warning
		do: [ :w | w resume: nil ].
	self assert: arr equals: (original copy sort: [ :a :b | a <= b ]).

	"6. Read-only ModificationForbidden and retry"
	ro := #( 3 1 2 ) copy beReadOnlyObject; yourself.
	self
		should: [ TimSortLLVMBackend sort: ro from: 1 to: 3 with: [ :a :b | a <= b ] ]
		raise: ModificationForbidden.
	self assert: ro equals: #( 3 1 2 ).
	retry := [ :blk |
		         blk
			         on: ModificationForbidden
			         do: [ :e |
				         e object beWritableObject.
				         e retryModification ] ].
	retry value: [ TimSortLLVMBackend sort: ro from: 1 to: 3 with: [ :a :b | a <= b ] ].
	self assert: ro equals: #( 1 2 3 )
]

{ #category : 'tests - sort blocks' }
TimSortLLVMStringsArgSortAndBlocksTests >> testSortWithCleanAndCustomBlocksCollectionsAndStrictOrder [

	| random ints floats nanFloats strings assocs subAssocs weakAssocs calls oc text f64 |
	random := self random.

	#( 0 1 2 15 33 65 400 ) do: [ :n |
		ints := (1 to: n) collect: [ :i | (random nextInteger: (n + 5)) - 2 ].
		floats := (1 to: n) collect: [ :i |
			          (random nextInteger: 5) = 1
				          ifTrue: [ #( -0.0 0.0 ) atRandom: random ]
				          ifFalse: [ ((random nextInteger: 40) - 20) / 4.0 ] ].
		strings := (1 to: n) collect: [ :i | ((random nextInteger: 10000) - 1) printString ].
		assocs := (1 to: n) collect: [ :i | (random nextInteger: 15) -> i ].

		{
			(ints -> [ :a :b | a <= b ]).
			(ints -> [ :a :b | a >= b ]).
			(floats -> [ :a :b | a <= b ]).
			(floats -> [ :a :b | a >= b ]).
			(strings -> [ :a :b | a <= b ]).
			(strings -> [ :a :b | a >= b ]).
			(strings -> [ :a :b | a size <= b size ]).
			(assocs -> [ :a :b | a key <= b key ]).
			(assocs -> [ :a :b | a key >= b key ]) } do: [ :pair |
			| data blk actual expected |
			data := pair key.
			blk := pair value.
			actual := TimSortLLVMBackend sort: data copy from: 1 to: data size with: blk.
			expected := data copy sort: blk.
			self assertIdenticalSlots: actual to: expected ] ].

	"Subrange Association key sort preserves prefix/suffix and == identity"
	subAssocs := (1 to: 50) collect: [ :i | (random nextInteger: 10) -> i ].
	self
		assertIdenticalSlots: (TimSortLLVMBackend sort: subAssocs copy from: 8 to: 42 with: [ :a :b | a key <= b key ])
		to: (TimSortSmalltalk sort: subAssocs copy from: 8 to: 42 by: [ :a :b | a key <= b key ]).

	"NaN inside Float Array with [ :a :b | a <= b ] must match TimSortSmalltalk"
	nanFloats := { 3.0. Float nan. -0.0. 1.0. 0.0. Float nan. -2.0 }.
	self
		assertIdenticalSlots: (TimSortLLVMBackend sort: nanFloats copy from: 1 to: nanFloats size with: [ :a :b | a <= b ])
		to: (TimSortSmalltalk sort: nanFloats copy by: [ :a :b | a <= b ]).

	"Exact beyond 2^53 with Pharo's plain [ :a :b | a <= b ] must match TimSortSmalltalk with that exact block"
	ints := { (1 bitShift: 53) + 1. ((1 bitShift: 53) + 1) asFloat. (1 bitShift: 53) }.
	self
		assertIdenticalSlots: (TimSortLLVMBackend sort: ints copy from: 1 to: 3 with: [ :a :b | a <= b ])
		to: (TimSortSmalltalk sort: ints copy by: [ :a :b | a <= b ]).

	"WeakKeyAssociation subclass must NOT be mis-treated as plain ivar-0 Association"
	weakAssocs := {
		              (WeakKeyAssociation key: 'b' copy value: 1).
		              (WeakKeyAssociation key: 'a' copy value: 2).
		              (WeakKeyAssociation key: 'b' copy value: 3) }.
	self
		assertIdenticalSlots: (TimSortLLVMBackend sort: weakAssocs copy from: 1 to: 3 with: [ :a :b | a key <= b key ])
		to: (weakAssocs copy sort: [ :a :b | a key <= b key ]).

	"Strict < comparator matches TimSortSmalltalk"
	assocs := (1 to: 200) collect: [ :i | (random nextInteger: 6) -> i ].
	self
		assertIdenticalSlots: (TimSortLLVMBackend sort: assocs copy from: 1 to: 200 with: [ :a :b | a key < b key ])
		to: (TimSortSmalltalk sort: assocs copy by: [ :a :b | a key < b key ]).

	"Sorted and reversed inputs evaluate capturing block exactly n - 1 times"
	calls := 0.
	TimSortLLVMBackend sort: (1 to: 500) asArray from: 1 to: 500 with: [ :a :b | calls := calls + 1. a <= b ].
	self assert: calls equals: 499.
	calls := 0.
	TimSortLLVMBackend sort: (500 to: 1 by: -1) asArray from: 1 to: 500 with: [ :a :b | calls := calls + 1. a <= b ].
	self assert: calls equals: 499.

	"OrderedCollection, Text, Float64Array, and subranges"
	oc := OrderedCollection withAll: #( 99 88 5 3 4 1 ).
	oc removeFirst: 2.
	TimSortLLVMBackend sort: oc from: 1 to: oc size with: [ :a :b | a >= b ].
	self assert: oc asArray equals: #( 5 4 3 1 ).

	text := 'hello' copy asText.
	TimSortLLVMBackend sort: text from: 1 to: text size with: [ :a :b | a >= b ].
	self assert: text string equals: 'ollhe'.

	f64 := Float64Array withAll: #( 1.5 -2.0 3.0 -0.5 ).
	TimSortLLVMBackend sort: f64 from: 2 to: 4 with: [ :a :b | a abs <= b abs ].
	self assert: f64 asArray equals: #( 1.5 -0.5 -2.0 3.0 )
]
