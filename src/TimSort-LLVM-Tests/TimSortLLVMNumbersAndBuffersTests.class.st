"
I unit-test and differentially verify `TimSortLLVMBackend` against `TimSortPortBackend` on `SmallInteger` arrays (32-bit and 61-bit), `SmallFloat64` / `BoxedFloat64` object arrays (including `-0.0` vs `+0.0` `==` stability and `NaN` among objects), exact `Integer` vs `Float` comparisons beyond `2^53`, `LargeInteger` / `Fraction` / `ScaledDecimal` mixed arrays, and all numeric buffer types (`ByteArray`, `DoubleByteArray`, `WordArray`, `Bitmap`, `IntegerArray`, `DoubleWordArray`, `Float32Array`, `Float64Array`) including quiet/signaling `NaN` payload preservation, subranges, raw backend failure codes, and `TimSort` facade read-only `ModificationForbidden` retry.
"
Class {
	#name : 'TimSortLLVMNumbersAndBuffersTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'accessing' }
TimSortLLVMNumbersAndBuffersTests class >> defaultTimeLimit [

	^ 120 seconds
]

{ #category : 'asserting' }
TimSortLLVMNumbersAndBuffersTests >> assertArrayDifferential: anArray [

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
TimSortLLVMNumbersAndBuffersTests >> assertBufferDifferential: aBuffer [

	| kind n |
	kind := TimSort kindOf: aBuffer.
	self assert: kind notNil.
	#( false true ) do: [ :desc |
		| actual expected |
		actual := TimSortLLVMBackend
			          sortBuffer: aBuffer copy
			          kind: kind
			          from: 1
			          to: aBuffer size
			          descending: desc.
		expected := TimSortPortBackend
			            sortBuffer: aBuffer copy
			            kind: kind
			            from: 1
			            to: aBuffer size
			            descending: desc.
		self assertSameBits: actual as: expected ].

	n := aBuffer size.
	n >= 6 ifTrue: [
		#( false true ) do: [ :desc |
			| actual expected |
			actual := TimSortLLVMBackend
				          sortBuffer: aBuffer copy
				          kind: kind
				          from: 3
				          to: n - 2
				          descending: desc.
			expected := TimSortPortBackend
				            sortBuffer: aBuffer copy
				            kind: kind
				            from: 3
				            to: n - 2
				            descending: desc.
			self assertSameBits: actual as: expected ] ]
]

{ #category : 'asserting' }
TimSortLLVMNumbersAndBuffersTests >> assertIdenticalSlots: actual to: expected [

	self assert: actual class identicalTo: expected class.
	self assert: actual size equals: expected size.
	1 to: expected size do: [ :i |
		(actual at: i) == (expected at: i) ifFalse: [
			self fail: 'Slot ' , i asString , ' differs by identity: '
				, (actual at: i) printString , ' vs ' , (expected at: i) printString ] ]
]

{ #category : 'asserting' }
TimSortLLVMNumbersAndBuffersTests >> assertSameBits: actual as: expected [

	self assert: actual class identicalTo: expected class.
	self assert: actual basicSize equals: expected basicSize.
	1 to: expected basicSize do: [ :i |
		(actual basicAt: i) = (expected basicAt: i) ifFalse: [
			self fail: 'Raw word ' , i asString , ' differs in ' , expected class name
				, ': ' , (actual basicAt: i) printString , ' vs ' , (expected basicAt: i) printString ] ]
]

{ #category : 'helpers' }
TimSortLLVMNumbersAndBuffersTests >> bufferClasses [

	^ (#( #ByteArray #DoubleByteArray #WordArray #Bitmap #IntegerArray #DoubleWordArray #Float32Array #Float64Array )
		   collect: [ :name | Smalltalk globals at: name ifAbsent: [ nil ] ])
		  reject: #isNil
]

{ #category : 'helpers' }
TimSortLLVMNumbersAndBuffersTests >> makeBuffer: aClass size: n shape: shape random: random [

	| kind raw shaped buf val |
	kind := TimSort kindOf: (aClass new: 0).
	n = 0 ifTrue: [ ^ aClass new: 0 ].

	shape == #constant ifTrue: [
		buf := aClass new: n.
		val := (kind = TimSort kindFloat64 or: [ kind = TimSort kindFloat32 ])
			       ifTrue: [ -0.0 ]
			       ifFalse: [ 42 ].
		1 to: n do: [ :i | buf at: i put: val ].
		^ buf ].

	raw := (1 to: n) collect: [ :i |
		       kind = TimSort kindUInt8
			       ifTrue: [ random nextInteger: 256 ]
			       ifFalse: [
				       kind = TimSort kindUInt16
					       ifTrue: [ (random nextInteger: 65536) - 1 ]
					       ifFalse: [
						       kind = TimSort kindUInt32
							       ifTrue: [
								       (random nextInteger: 4) = 1
									       ifTrue: [ #( 0 1 2147483647 2147483648 4294967295 ) atRandom: random ]
									       ifFalse: [ (random nextInteger: 100000) - 1 ] ]
							       ifFalse: [
								       kind = TimSort kindInt32
									       ifTrue: [
										       (random nextInteger: 4) = 1
											       ifTrue: [ #( -2147483648 -1 0 1 2147483647 ) atRandom: random ]
											       ifFalse: [ (random nextInteger: 100001) - 50001 ] ]
									       ifFalse: [
										       kind = TimSort kindUInt64
											       ifTrue: [
												       (random nextInteger: 3) = 1
													       ifTrue: [
														       {
															       0.
															       1.
															       (2 raisedTo: 60) - 1.
															       2 raisedTo: 60.
															       2 raisedTo: 63.
															       (2 raisedTo: 64) - 1 } atRandom: random ]
													       ifFalse: [ random nextInteger: 1000000 ] ]
											       ifFalse: [
												       "Float32 / Float64"
												       (random nextInteger: 4) = 1
													       ifTrue: [
														       {
															       Float nan.
															       Float infinity.
															       Float negativeInfinity.
															       -0.0.
															       0.0.
															       1.0e-30.
															       -1.0e30 } atRandom: random ]
													       ifFalse: [ ((random nextInteger: 201) - 101) / 4.0 ] ] ] ] ] ] ].
	kind = TimSort kindUInt8 ifTrue: [
		raw := raw collect: [ :v | v - 1 ] ].
	shaped := shape == #random
		          ifTrue: [ raw ]
		          ifFalse: [
			          ((kind = TimSort kindFloat64 or: [ kind = TimSort kindFloat32 ]) and: [
				           raw anySatisfy: #isNaN ])
				          ifTrue: [ raw ]
				          ifFalse: [ TimSortTestData shaped: raw shape: shape random: random ] ].
	buf := aClass new: n.
	1 to: n do: [ :i | buf at: i put: (shaped at: i) ].
	^ buf
]

{ #category : 'helpers' }
TimSortLLVMNumbersAndBuffersTests >> random [

	^ Random seed: 20261227
]

{ #category : 'tests - buffers' }
TimSortLLVMNumbersAndBuffersTests >> testAllNumericBufferKindsAcrossShapesSubrangesAndExtremes [

	| random |
	random := self random.
	self bufferClasses do: [ :cls |
		#( 0 1 2 3 16 32 33 64 65 257 1025 ) do: [ :n |
			#( #random #sorted #reversed #constant #fewUnique #nearlySorted ) do: [ :shape |
				self assertBufferDifferential:
					(self makeBuffer: cls size: n shape: shape random: random) ] ] ]
]

{ #category : 'tests - objects' }
TimSortLLVMNumbersAndBuffersTests >> testExactMixedNumericArraysBeyond2To53AndGeneralNumbers [

	| random nonNorm |
	random := self random.
	self assertArrayDifferential: TimSortTestData edgeNumbers.
	self assertArrayDifferential: TimSortTestData edgeNumbers reversed.
	5 timesRepeat: [
		self assertArrayDifferential: (TimSortTestData edgeNumbers shuffleBy: random) ].

	#( 2 10 64 65 300 1000 ) do: [ :n |
		self assertArrayDifferential: (TimSortTestData exactNumbers: n random: random).
		self assertArrayDifferential: (TimSortTestData numbers: n random: random) ].

	"Fractions, ScaledDecimals, and non-normalized LargePositiveInteger"
	self assertArrayDifferential: ((1 to: 200) collect: [ :i |
			 | r |
			 r := random nextInteger: 3.
			 r = 1
				 ifTrue: [ ((random nextInteger: 30) - 15) / (random nextInteger: 9) ]
				 ifFalse: [
					 r = 2
						 ifTrue: [ ((random nextInteger: 400) / 10) asScaledDecimal: 2 ]
						 ifFalse: [ (random nextInteger: 30) - 15 ] ] ]).

	nonNorm := LargePositiveInteger new: 8.
	nonNorm at: 1 put: 5.
	self assertArrayDifferential: { 7. nonNorm. 5. 5.0. 3. 6 }
]

{ #category : 'tests - buffers' }
TimSortLLVMNumbersAndBuffersTests >> testFloat64AndFloat32BufferNaNPayloadsAndSignedZeros [

	| f64 f32 |
	f64 := Float64Array new: 14.
	f64 at: 1 put: 0.0.
	f64 basicAt: 2 put: 16r7FF0000000000001. "signaling NaN #1"
	f64 at: 3 put: -0.0.
	f64 at: 4 put: 42.5.
	f64 basicAt: 5 put: 16rFFF8000000000042. "negative quiet NaN #2"
	f64 at: 6 put: Float negativeInfinity.
	f64 at: 7 put: 0.0.
	f64 at: 8 put: -0.0.
	f64 basicAt: 9 put: 16r7FF8000000000005. "quiet NaN #3"
	f64 at: 10 put: Float fminDenormalized.
	f64 at: 11 put: Float fminDenormalized negated.
	f64 at: 12 put: Float infinity.
	f64 basicAt: 13 put: 16r7FF0000000000099. "signaling NaN #4"
	f64 at: 14 put: -1.25.
	self assertBufferDifferential: f64.

	f32 := Float32Array new: 12.
	f32 at: 1 put: 3.0.
	f32 basicAt: 2 put: 16rFFC00000. "negative quiet NaN"
	f32 at: 3 put: -0.0.
	f32 at: 4 put: 0.0.
	f32 basicAt: 5 put: 16r7F800001. "signaling NaN"
	f32 at: 6 put: Float negativeInfinity.
	f32 at: 7 put: -1.0.
	f32 at: 8 put: -0.0.
	f32 basicAt: 9 put: 16r7FC00042. "quiet NaN with payload"
	f32 at: 10 put: Float infinity.
	f32 at: 11 put: 0.0.
	f32 basicAt: 12 put: 16rFF800007. "negative signaling NaN"
	self assertBufferDifferential: f32
]

{ #category : 'tests - objects' }
TimSortLLVMNumbersAndBuffersTests >> testFloatObjectArraysPreserveSignedZeroIdentityAndOrder [

	| random floats pool b1 b2 dupBoxed nanArray |
	random := self random.
	pool := {
		        -0.0.
		        0.0.
		        -0.0.
		        0.0.
		        -1.5.
		        1.5.
		        Float infinity.
		        Float negativeInfinity.
		        Float fminDenormalized.
		        Float fminDenormalized negated.
		        1.0e300.
		        -1.0e300.
		        1.0e-300.
		        -1.0e-300 }.
	#( 0 1 2 5 16 33 64 65 200 800 ) do: [ :n |
		floats := (1 to: n) collect: [ :i |
			          (random nextInteger: 3) = 1
				          ifTrue: [ pool atRandom: random ]
				          ifFalse: [ ((random nextInteger: 41) - 21) / 4.0 ] ].
		TimSortTestData shapes do: [ :shape |
			self assertArrayDifferential:
				(TimSortTestData shaped: floats copy shape: shape random: random) ] ].

	"Distinct equal BoxedFloat64 instances must preserve exact == slot identity"
	b1 := 1.0e200 * 10.0.
	b2 := 1.0e200 * 10.0.
	self deny: b1 == b2.
	dupBoxed := { 5.0e300. b1. 1.5. b2. -1.0e300 }.
	self assertArrayDifferential: dupBoxed.

	"NaN inside an object Array follows Pharo's inconsistent <= / >= TimSort behavior identically to TimSortPortBackend"
	nanArray := { 3.0. Float nan. -0.0. 1.0. 0.0. Float nan. 0.5. -2.0 }.
	self assertArrayDifferential: nanArray
]

{ #category : 'tests - safety' }
TimSortLLVMNumbersAndBuffersTests >> testReadOnlyAndBoundsChecksOnBackendAndFacade [

	| roArr roBuf failure retry |
	roArr := #( 3 1 2 ) copy beReadOnlyObject; yourself.
	failure := TimSortLLVMBackend
		           sortObjects: roArr
		           from: 1
		           to: 3
		           descending: false
		           stringClasses: TimSort stringClasses.
	self assert: failure timSortFailed.
	self assert: failure ec equals: #'no modification'.
	self assert: roArr equals: #( 3 1 2 ).

	roBuf := (Float64Array withAll: #( 3.0 1.0 2.0 )) beReadOnlyObject; yourself.
	failure := TimSortLLVMBackend
		           sortBuffer: roBuf
		           kind: TimSort kindFloat64
		           from: 1
		           to: 3
		           descending: false.
	self assert: failure timSortFailed.
	self assert: failure ec equals: #'no modification'.
	self assert: roBuf asArray equals: #( 3.0 1.0 2.0 ).

	failure := TimSortLLVMBackend
		           sortObjects: #( 3 1 2 ) copy
		           from: 0
		           to: 2
		           descending: false
		           stringClasses: nil.
	self assert: failure timSortFailed.
	self assert: failure ec equals: #'bad index'.

	failure := TimSortLLVMBackend
		           sortBuffer: (ByteArray withAll: #( 3 1 2 ))
		           kind: TimSort kindUInt8
		           from: 1
		           to: 4
		           descending: false.
	self assert: failure timSortFailed.
	self assert: failure ec equals: #'bad index'.

	"Through TimSort facade with TimSortLLVMBackend hooked in: ModificationForbidden + retryModification and SubscriptOutOfBounds"
	[
	TimSort testHook: #backend value: TimSortLLVMBackend.
	self should: [ TimSort sort: roArr ] raise: ModificationForbidden.
	self assert: roArr equals: #( 3 1 2 ).
	self should: [ TimSort sortBuffer: roBuf ] raise: ModificationForbidden.
	self assert: roBuf asArray equals: #( 3.0 1.0 2.0 ).

	retry := [ :block |
		         block
			         on: ModificationForbidden
			         do: [ :err |
				         err object beWritableObject.
				         err retryModification ] ].
	retry value: [ TimSort sort: roArr ].
	self assert: roArr equals: #( 1 2 3 ).
	retry value: [ TimSort sortBuffer: roBuf ].
	self assert: roBuf asArray equals: #( 1.0 2.0 3.0 ).

	self should: [ TimSort sort: #( 3 1 2 ) copy from: 0 to: 2 descending: false ] raise: SubscriptOutOfBounds.
	self should: [ TimSort sortBuffer: (ByteArray withAll: #( 3 1 2 )) from: 1 to: 4 descending: false ] raise: SubscriptOutOfBounds ]
		ensure: [ TimSort testHook: #backend value: nil ]
]

{ #category : 'tests - objects' }
TimSortLLVMNumbersAndBuffersTests >> testSmallIntegerArraysAcrossShapesRangesAnd61BitExtremes [

	| random extremes |
	random := self random.
	#( 0 1 2 3 15 31 32 33 64 65 256 1500 ) do: [ :n |
		| base |
		base := (1 to: n) collect: [ :i |
			        (random nextInteger: (n // 2 + 3)) - (n // 4) ].
		TimSortTestData shapes do: [ :shape |
			self assertArrayDifferential:
				(TimSortTestData shaped: base copy shape: shape random: random) ] ].

	"Full 61-bit signed SmallInteger extremes"
	extremes := {
		            SmallInteger maxVal.
		            SmallInteger minVal.
		            0.
		            -1.
		            1.
		            SmallInteger maxVal - 1.
		            SmallInteger minVal + 1.
		            SmallInteger maxVal.
		            SmallInteger minVal.
		            (1 bitShift: 53) + 1.
		            ((1 bitShift: 53) + 1) negated }.
	self assertArrayDifferential: extremes.
	self assertArrayDifferential: extremes reversed.
	10 timesRepeat: [
		self assertArrayDifferential: (extremes copy shuffleBy: random) ]
]
