"
I run the full upstream `TimSortBlockTests` suite directly exercising `TimSortLLVMBackend class >> #sort:from:to:with:` (including nested sorts, debugger frame restart, process termination at any moment, two interleaved processes, garbage collections, resumed warnings, non-local returns, and errors).
"
Class {
	#name : 'TimSortLLVMBlockBackendTests',
	#superclass : 'TimSortBlockTests',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'testing' }
TimSortLLVMBlockBackendTests class >> isAbstract [

	^ false
]

{ #category : 'building suites' }
TimSortLLVMBlockBackendTests class >> testParameters [

	^ ParametrizedTestMatrix new
		  forSelector: #backendName addOptions: #( #smalltalk );
		  yourself
]

{ #category : 'accessing' }
TimSortLLVMBlockBackendTests >> backendObject [

	^ TimSortLLVMBackend
]

{ #category : 'running' }
TimSortLLVMBlockBackendTests >> setUp [

	TimSort testHook: #pluginMissing value: true.
	super setUp
]

{ #category : 'helpers' }
TimSortLLVMBlockBackendTests >> sort: aCollection from: start to: stop with: aBlock [

	^ TimSortLLVMBackend
		  sort: aCollection
		  from: start
		  to: stop
		  with: aBlock
]

{ #category : 'helpers' }
TimSortLLVMBlockBackendTests >> sort: aCollection with: aBlock [

	^ TimSortLLVMBackend
		  sort: aCollection
		  from: 1
		  to: aCollection size
		  with: aBlock
]
