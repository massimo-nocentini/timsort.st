"
I verify package structure, pure vanilla Smalltalk rules, `<llvmAot>` pragma hygiene, VM fast-entry argument and permanent-pinning bytecode limits, FNV-1a bytecode hash uniqueness, `<llvmAotVectorize>` loop vectorization metadata, and live `LLVMOrcEngine` compilation of `TimSort-LLVM`.
"
Class {
	#name : 'TimSortLLVMHygieneTests',
	#superclass : 'TestCase',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'accessing' }
TimSortLLVMHygieneTests class >> defaultTimeLimit [

	^ 120 seconds
]

{ #category : 'helpers' }
TimSortLLVMHygieneTests >> aotKernels [

	^ self llvmPackageMethods select: [ :method |
		  method pragmas anySatisfy: [ :p |
			  #( #llvmAot #llvmAot: ) includes: p selector ] ]
]

{ #category : 'helpers' }
TimSortLLVMHygieneTests >> llvmPackage [

	^ 'TimSort-LLVM' asPackage
]

{ #category : 'helpers' }
TimSortLLVMHygieneTests >> llvmPackageMethods [

	^ self llvmPackage methods
]

{ #category : 'tests - baseline' }
TimSortLLVMHygieneTests >> testBaselineDefinesLLVMPackagesAndPreservesDefault [

	| version llvmPkg llvmTestsPkg llvmGroup llvmTestsGroup defaultGroup |
	version := BaselineOfTimSort project version.
	llvmPkg := version packages detect: [ :p | p name = 'TimSort-LLVM' ] ifNone: [ nil ].
	llvmTestsPkg := version packages detect: [ :p | p name = 'TimSort-LLVM-Tests' ] ifNone: [ nil ].
	llvmGroup := version groups detect: [ :g | g name = 'LLVM' ] ifNone: [ nil ].
	llvmTestsGroup := version groups detect: [ :g | g name = 'LLVMTests' ] ifNone: [ nil ].
	defaultGroup := version groups detect: [ :g | g name = 'default' ] ifNone: [ nil ].

	self assert: llvmPkg notNil.
	self assert: llvmPkg requires asSet equals: #( 'TimSort' 'TimSort-Smalltalk' ) asSet.
	self assert: llvmTestsPkg notNil.
	self assert: llvmTestsPkg requires asSet equals: #( 'TimSort-LLVM' 'TimSort-Tests' ) asSet.
	self assert: llvmGroup notNil.
	self assert: llvmGroup includes asArray equals: #( 'TimSort-LLVM' ).
	self assert: llvmTestsGroup notNil.
	self assert: llvmTestsGroup includes asArray equals: #( 'TimSort-LLVM-Tests' ).
	self assert: defaultGroup notNil.
	self
		assert: defaultGroup includes asSet
		equals: #( 'Core' 'Tests' 'FFI' 'FFITests' 'Smalltalk' 'SmalltalkTests' ) asSet
]

{ #category : 'tests - contract' }
TimSortLLVMHygieneTests >> testBackendProtocolAndCoroutineStubs [

	| requiredSelectors |
	requiredSelectors := #(
		#sortObjects:from:to:descending:stringClasses:
		#sortBuffer:kind:from:to:descending:
		#argSort:kind:into:from:to:descending:stringClasses:
		#sort:from:to:with:
		#coroutinesAvailable
		#blockSortNew:descending:
		#blockSortNext:answer:
		#blockSortPermutation:into:
		#blockSortFree:
		#blockSortLive
		#compileWithLLVMOrc ).
	requiredSelectors do: [ :sel |
		self
			assert: (TimSortLLVMBackend respondsTo: sel)
			description: 'TimSortLLVMBackend class must respond to ' , sel printString ].

	self deny: TimSortLLVMBackend coroutinesAvailable.
	self assert: TimSortLLVMBackend blockSortLive equals: 0.
	{
		(TimSortLLVMBackend blockSortNew: 4 descending: false).
		(TimSortLLVMBackend blockSortNext: 1 answer: 0).
		(TimSortLLVMBackend blockSortPermutation: 1 into: (Array new: 4)).
		(TimSortLLVMBackend blockSortFree: 1) } do: [ :failure |
		self assert: failure timSortFailed.
		self assert: failure ec equals: #'unsupported operation' ]
]

{ #category : 'tests - hygiene' }
TimSortLLVMHygieneTests >> testNoUndeclaredsAndCleanExtensionPrefixes [

	| ownClasses undeclared badExtensions zinc |
	undeclared := self llvmPackageMethods select: [ :m | m usesUndeclareds ].
	self
		assert: undeclared isEmpty
		description: 'Undeclared variables in: ' , undeclared printString.

	zinc := self llvmPackageMethods select: [ :m |
		        m methodClass instanceSide name beginsWith: 'Zn' ].
	self assert: zinc isEmpty.

	ownClasses := self llvmPackage definedClasses asIdentitySet.
	badExtensions := self llvmPackage extensionMethods reject: [ :m |
		                 (ownClasses includes: m methodClass instanceSide)
			                 or: [ m selector beginsWith: 'timSort' ] ].
	self
		assert: badExtensions isEmpty
		description: 'Extension selectors must start with timSort: ' , badExtensions printString
]

{ #category : 'tests - hygiene' }
TimSortLLVMHygieneTests >> testPureVanillaSmalltalkRules [
	"Zero calls to TimSortPlugin / TimSortPrimitives / FFI, zero primitiveChangeClassTo:, zero valueWithReceiver:arguments:."

	| forbiddenSelectors forbiddenGlobals |
	forbiddenSelectors := #(
		#primitiveChangeClassTo:
		#valueWithReceiver:arguments:
		#ffiCall:
		#ffiCall:module:
		#ffiCall:options: ).
	forbiddenGlobals := #( #TimSortPrimitives #TimSortLibrary ).

	self llvmPackageMethods do: [ :method |
		forbiddenSelectors do: [ :sel |
			self
				deny: (method sendsSelector: sel)
				description: method printString , ' sends forbidden selector ' , sel printString ].
		forbiddenGlobals do: [ :globalName |
			self
				deny: (method literals anySatisfy: [ :lit |
					 (lit isVariableBinding and: [ lit key == globalName ])
						 or: [ lit == globalName ] ])
				description: method printString , ' references forbidden global ' , globalName printString ].
		self
			deny: (method primitive = 120)
			description: method printString , ' uses FFI primitive 120' ]
]

{ #category : 'tests - llvm kernels' }
TimSortLLVMHygieneTests >> testAotKernelPragmasLimitsAndUniqueHashes [

	| pragmaPlugin eligibilityClass decoderClass loweringClass kernels seenHashes |
	pragmaPlugin := Smalltalk globals at: #LLVMAOTPragmaPlugin ifAbsent: [ self skip: 'llvm.st not loaded' ].
	eligibilityClass := Smalltalk globals at: #LLVMAOTEligibility ifAbsent: [ self skip: 'llvm.st not loaded' ].
	decoderClass := Smalltalk globals at: #LLVMSistaDecoder ifAbsent: [ self skip: 'llvm.st not loaded' ].
	loweringClass := Smalltalk globals at: #LLVMAOTSliceLowering ifAbsent: [ self skip: 'llvm.st not loaded' ].

	kernels := self aotKernels.
	self assert: kernels notEmpty description: 'Expected <llvmAot> kernels in TimSort-LLVM'.
	self assert: kernels size equals: TimSortLLVMBackend kernels size.

	"Also ensure no method has orphan/malformed LLVM hint pragmas without <llvmAot>"
	self llvmPackageMethods do: [ :method |
		(method pragmas anySatisfy: [ :p | pragmaPlugin pragmaSelectors includes: p selector ])
			ifTrue: [
				| invalidReason hints |
				invalidReason := nil.
				hints := pragmaPlugin
					         aotHintsForMethod: method
					         ifInvalid: [ :msg | invalidReason := msg. nil ].
				self
					assert: invalidReason isNil
					description: method printString , ' has invalid LLVM pragma: ' , invalidReason asString.
				self assert: hints notNil ] ].

	seenHashes := Dictionary new.
	kernels do: [ :kernel |
		| elig dec artifact ir |
		"1. VM fast-entry argument count limit (opcodes 128..175 & 234 without extB: <= 7 args)"
		self
			assert: kernel numArgs <= 7
			description: kernel printString , ' exceeds VM fast-entry 7-arg limit: ' , kernel numArgs asString.

		"2. Pass 3 AOT eligibility & permanent-pinning 256-byte bytecode limit"
		elig := eligibilityClass check: kernel.
		self
			assert: elig isEligible
			description: kernel printString , ' ineligible for AOT: ' , elig reasons printString.
		self
			assert: elig bytecodeSize <= 256
			description: kernel printString , ' exceeds 256-byte pinning limit: ' , elig bytecodeSize asString.

		"3. Zero unconditional runtime-bailout opcodes (82 thisContext, 119 #class, 249 pushFullClosure)"
		dec := decoderClass decodeMethod: kernel.
		dec reachableInstructions do: [ :ins |
			self
				deny: (#( 82 119 249 ) includes: ins opcode)
				description: kernel printString , ' contains runtime-bailout opcode ' , ins opcode asString
					, ' at pc ' , ins pc asString ].

		"4. 100% permanentPin (flags = 15) and real vectorization on every <llvmAotVectorize> kernel"
		artifact := loweringClass lowerMethod: kernel.
		self
			assert: artifact flags = 15
			description: kernel printString , ' lacks permanentPin flags=15 (got flags=' , artifact flags asString , ')'.
		(pragmaPlugin isVectorizeMethod: kernel) ifTrue: [
			ir := artifact irString.
			self
				assert: (ir includesSubstring: 'llvm.loop.vectorize.enable')
				description: kernel printString , ' carries <llvmAotVectorize> but did not emit a vectorized loop' ].

		"5. Globally unique 64-bit FNV-1a bytecode hash across all kernels"
		self
			deny: (seenHashes includesKey: elig contentHash)
			description: 'FNV-1a bytecode hash collision (' , elig contentHashHex , ') between '
				, kernel printString , ' and ' , (seenHashes at: elig contentHash ifAbsent: [ '' ]) asString.
		seenHashes at: elig contentHash put: kernel printString ]
]

{ #category : 'tests - llvm kernels' }
TimSortLLVMHygieneTests >> testCompileWithLLVMOrcInstallsAllKernelsCleanlyAndIdempotently [

	| engine kernels summary1 summary2 |
	engine := TimSortLLVMBackend orcEngine.
	engine ifNil: [ self skip: 'LLVMOrcPlugin not available in this VM' ].

	kernels := TimSortLLVMBackend kernels.
	self assert: kernels notEmpty.

	summary1 := TimSortLLVMBackend compileWithLLVMOrc.
	self assert: (summary1 isKindOf: Dictionary).
	self assert: (summary1 at: #available) equals: true.
	self assert: (summary1 at: #failed) isEmpty.
	self assert: (summary1 at: #installed) size equals: kernels size.
	self assert: ((summary1 at: #milliseconds) isNumber and: [ (summary1 at: #milliseconds) >= 0 ]).

	"Every kernel must simultaneously be installed in LLVMOrcEngine (zero collisions/displacements)"
	kernels do: [ :kernel |
		self
			assert: (engine isMethodInstalled: kernel)
			description: kernel printString , ' has no live AOT slot after compileWithLLVMOrc' ].

	"Second call must be idempotent"
	summary2 := TimSortLLVMBackend compileWithLLVMOrc.
	self assert: (summary2 at: #available) equals: true.
	self assert: (summary2 at: #failed) isEmpty.
	self assert: (summary2 at: #installed) size equals: kernels size
]
