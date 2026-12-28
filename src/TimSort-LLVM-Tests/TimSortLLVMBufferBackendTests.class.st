"
I run the full upstream `TimSortBufferTests` suite with `TimSort testHook: #backend value: TimSortLLVMBackend`.
"
Class {
	#name : 'TimSortLLVMBufferBackendTests',
	#superclass : 'TimSortBufferTests',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'testing' }
TimSortLLVMBufferBackendTests class >> isAbstract [

	^ false
]

{ #category : 'building suites' }
TimSortLLVMBufferBackendTests class >> testParameters [

	^ ParametrizedTestMatrix new
		  forSelector: #backendName addOptions: #( #llvm );
		  yourself
]

{ #category : 'accessing' }
TimSortLLVMBufferBackendTests >> backendObject [

	^ TimSortLLVMBackend
]

{ #category : 'running' }
TimSortLLVMBufferBackendTests >> setUp [

	TimSort testHook: #pluginMissing value: true.
	super setUp
]
