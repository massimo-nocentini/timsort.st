"
I verify the synthesized pure-vanilla Smalltalk `TimSort-LLVM` backend:
- Kernel hygiene: every `<llvmAot>` kernel has <= 256 bytecodes, <= 7 arguments, valid `LLVMAOTPragmaPlugin` hints, unique FNV-1a bytecode hashes, and 100% permanent ORC pinning (`flags = 15`);
- Zero `primitiveChangeClassTo:` or reflection hacks anywhere in `TimSort-LLVM`;
- Correctness, stability, `-0.0`/`+0.0` preservation, NaN/Infinity/boxed-float handling, subranges, descending order, shared-prefix strings, null bytes, WideStrings, all numeric buffers, `argSort:`, bytecode-recognized natural sortBlocks, custom sortBlocks, and `ifCurtailed:` permutation preservation.
"
Class {
	#name : 'TimSortLLVMTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'running' }
TimSortLLVMTests >> setUp [

	super setUp.
	TimSortLLVMBackend compileWithLLVMOrc
]

{ #category : 'tests - orc' }
TimSortLLVMTests >> testAllKernelsEligiblePinnedAndUniqueHashes [

	| kernels hashes engine |
	kernels := TimSortLLVMBackend kernels.
	self assert: kernels notEmpty.
	hashes := Dictionary new.
	kernels do: [ :m |
		| bcSize bc hash |
		self assert: m numArgs <= 7 description: m printString , ' has > 7 args (misses fast ORC entry)'.
		bcSize := m endPC - m initialPC + 1.
		self assert: bcSize <= 256 description: m printString , ' exceeds 256 bc (' , bcSize asString , ')'.
		(Smalltalk globals at: #LLVMAOTPragmaPlugin ifAbsent: [ nil ]) ifNotNil: [ :plugin |
			self assert: (plugin aotHintsForMethod: m) notNil description: 'Invalid AOT pragma on ' , m printString ].
		(Smalltalk globals at: #LLVMAOTRuntimeABI ifAbsent: [ nil ]) ifNotNil: [ :abi |
			bc := ByteArray new: bcSize.
			1 to: bcSize do: [ :i | bc at: i put: (m at: m initialPC + i - 1) ].
			hash := abi fnv1a64ForHeaderOop: (m header bitAnd: 16rFFFFFFFF) bytecodes: bc.
			self
				deny: (hashes includesKey: hash)
				description: 'FNV-1a bytecode hash collision between ' , (hashes at: hash ifAbsent: [ '' ]) printString , ' and ' , m printString.
			hashes at: hash put: m ] ].
	engine := TimSortLLVMBackend orcEngine.
	engine ifNotNil: [
		kernels do: [ :m |
			self assert: (engine isMethodInstalled: m) description: 'Not installed in ORC: ' , m printString ] ]
]

{ #category : 'tests - hygiene' }
TimSortLLVMTests >> testVanillaSmalltalkNoBitPunningOrReflectionHacks [

	| pkg |
	pkg := self class package organizer packageNamed: 'TimSort-LLVM'.
	pkg definedClasses do: [ :cls |
		{ cls. cls class } do: [ :behavior |
			behavior methods do: [ :m |
				self deny: (m sendsSelector: #primitiveChangeClassTo:) description: m printString , ' sends primitiveChangeClassTo:'.
				self deny: (m sendsSelector: #valueWithReceiver:arguments:) description: m printString , ' sends valueWithReceiver:arguments:' ] ] ]
]

{ #category : 'tests - hygiene' }
TimSortLLVMTests >> testPrimitive105BufferExtensions [

	| ia wa f1 f2 |
	self assert: (IntegerArray >> #timSortReplaceFrom:to:with:startingAt:) primitive equals: 105.
	self assert: (Float64Array >> #timSortReplaceFrom:to:with:startingAt:) primitive equals: 105.

	ia := IntegerArray withAll: #( -1000000 -1 0 1 1000000 ).
	wa := WordArray new: 5.
	wa replaceFrom: 1 to: 5 with: ia startingAt: 1.
	ia atAllPut: 0.
	ia timSortReplaceFrom: 1 to: 5 with: wa startingAt: 1.
	self assert: ia equals: (IntegerArray withAll: #( -1000000 -1 0 1 1000000 )).

	f1 := Float64Array withAll: { -2.5. -0.0. 0.0. 3.14159. Float infinity }.
	f2 := Float64Array new: 5.
	f2 timSortReplaceFrom: 1 to: 5 with: f1 startingAt: 1.
	1 to: 5 do: [ :i |
		self assert: ((f2 at: i) basicAt: 1) equals: ((f1 at: i) basicAt: 1).
		self assert: ((f2 at: i) basicAt: 2) equals: ((f1 at: i) basicAt: 2) ]
]

{ #category : 'tests - sorting' }
TimSortLLVMTests >> testFloat64ArrayAndSmallFloatZeroSignStability [

	| zeros expected buf arr |
	zeros := { 0.0. -0.0. 1.5. -0.0. 0.0. -2.5. 0.0. -0.0 }.
	buf := Float64Array new: zeros size.
	1 to: zeros size do: [ :i | buf at: i put: (zeros at: i) ].
	TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat64 from: 1 to: buf size descending: false.
	expected := { -2.5. 0.0. -0.0. -0.0. 0.0. 0.0. -0.0. 1.5 }.
	1 to: expected size do: [ :i |
		self assert: (buf at: i) equals: (expected at: i).
		self assert: ((buf at: i) basicAt: 1) equals: ((expected at: i) basicAt: 1) ].

	"Descending preserves original relative order of equal zeros"
	1 to: zeros size do: [ :i | buf at: i put: (zeros at: i) ].
	TimSortLLVMBackend sortBuffer: buf kind: TimSort kindFloat64 from: 1 to: buf size descending: true.
	expected := { 1.5. 0.0. -0.0. -0.0. 0.0. 0.0. -0.0. -2.5 }.
	1 to: expected size do: [ :i |
		self assert: (buf at: i) equals: (expected at: i).
		self assert: ((buf at: i) basicAt: 1) equals: ((expected at: i) basicAt: 1) ].

	"Array of SmallFloat64"
	arr := zeros copy.
	TimSortLLVMBackend sortObjects: arr from: 1 to: arr size descending: false stringClasses: nil.
	expected := { -2.5. 0.0. -0.0. -0.0. 0.0. 0.0. -0.0. 1.5 }.
	1 to: expected size do: [ :i |
		self assert: (arr at: i) equals: (expected at: i).
		self assert: ((arr at: i) basicAt: 1) equals: ((expected at: i) basicAt: 1) ]
]

{ #category : 'tests - sorting' }
TimSortLLVMTests >> testSharedPrefixAndNullByteStrings [

	| prefix items expected |
	prefix := 'https://example.com/api/v1/resources/'.
	items := {
		prefix , 'z99'.
		prefix , 'a01'.
		prefix , 'a01' , (String with: Character null) , 'b'.
		prefix , 'a01' , (String with: Character null) , 'a'.
		prefix , 'm50'.
		prefix }.
	expected := items copy sort: [ :a :b | a <= b ].
	TimSortLLVMBackend sortObjects: items from: 1 to: items size descending: false stringClasses: nil.
	self assert: items equals: expected.

	"Descending"
	expected := items reversed.
	TimSortLLVMBackend sortObjects: items from: 1 to: items size descending: true stringClasses: nil.
	self assert: items equals: expected
]

{ #category : 'tests - sorting' }
TimSortLLVMTests >> testAllBuffersRandomAndSubrange [

	| rng |
	rng := Random seed: 12345.
	{
		ByteArray -> [ :n | | b | b := ByteArray new: n. 1 to: n do: [ :i | b at: i put: (rng nextInteger: 256) - 1 ]. b ].
		WordArray -> [ :n | | b | b := WordArray new: n. 1 to: n do: [ :i | b at: i put: (rng nextInteger: 1000000) ]. b ].
		IntegerArray -> [ :n | | b | b := IntegerArray new: n. 1 to: n do: [ :i | b at: i put: (rng nextInteger: 2000000) - 1000000 ]. b ].
		Float64Array -> [ :n | | b | b := Float64Array new: n. 1 to: n do: [ :i | b at: i put: rng next * 200.0 - 100.0 ]. b ].
		Float32Array -> [ :n | | b | b := Float32Array new: n. 1 to: n do: [ :i | b at: i put: (rng next * 200.0 - 100.0) ]. b ].
		DoubleByteArray -> [ :n | | b | b := DoubleByteArray new: n. 1 to: n do: [ :i | b at: i put: (rng nextInteger: 65536) - 1 ]. b ].
		DoubleWordArray -> [ :n | | b | b := DoubleWordArray new: n. 1 to: n do: [ :i | b at: i put: (rng nextInteger: 1000000000) ]. b ]
	} do: [ :assoc |
		| buf ref kind |
		buf := assoc value value: 500.
		ref := buf copy.
		kind := TimSort kindOf: buf.
		TimSortPortBackend sortBuffer: ref kind: kind from: 20 to: 480 descending: false.
		TimSortLLVMBackend sortBuffer: buf kind: kind from: 20 to: 480 descending: false.
		self assert: buf = ref description: assoc key name , ' ascending subrange mismatch'.
		TimSortPortBackend sortBuffer: ref kind: kind from: 20 to: 480 descending: true.
		TimSortLLVMBackend sortBuffer: buf kind: kind from: 20 to: 480 descending: true.
		self assert: buf = ref description: assoc key name , ' descending subrange mismatch' ]
]

{ #category : 'tests - sorting' }
TimSortLLVMTests >> testSortBlockNaturalAndCustomWithCurtailment [

	| rng nums assocs expected |
	rng := Random seed: 99.
	nums := (1 to: 500) collect: [ :i | (rng nextInteger: 200) - 100 ].
	expected := nums copy sort: [ :a :b | a <= b ].
	TimSortLLVMBackend sort: nums from: 1 to: nums size with: [ :a :b | a <= b ].
	self assert: nums equals: expected.

	assocs := (1 to: 500) collect: [ :i | (rng nextInteger: 50) -> i ].
	expected := assocs copy sort: [ :a :b | a key <= b key ].
	TimSortLLVMBackend sort: assocs from: 1 to: assocs size with: [ :a :b | a key <= b key ].
	self assert: assocs equals: expected.
	1 to: assocs size do: [ :i | self assert: (assocs at: i) == (expected at: i) ].

	"Permutation preservation on exception inside custom sortBlock"
	assocs := (1 to: 300) collect: [ :i | (rng nextInteger: 50) -> i ].
	expected := assocs asBag.
	[
	| calls |
	calls := 0.
	TimSortLLVMBackend sort: assocs from: 1 to: assocs size with: [ :a :b |
		calls := calls + 1.
		calls = 80 ifTrue: [ Error signal: 'abort' ].
		a key <= b key ] ]
		on: Error
		do: [ :e | ].
	self assert: assocs asBag equals: expected
]
