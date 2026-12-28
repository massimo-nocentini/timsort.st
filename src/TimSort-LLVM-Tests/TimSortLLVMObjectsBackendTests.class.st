"
I run the full upstream `TimSortObjectsTests` suite with `TimSort testHook: #backend value: TimSortLLVMBackend`.
"
Class {
	#name : 'TimSortLLVMObjectsBackendTests',
	#superclass : 'TimSortObjectsTests',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'testing' }
TimSortLLVMObjectsBackendTests class >> isAbstract [

	^ false
]

{ #category : 'building suites' }
TimSortLLVMObjectsBackendTests class >> testParameters [

	^ ParametrizedTestMatrix new
		  forSelector: #backendName addOptions: #( #llvm );
		  yourself
]

{ #category : 'accessing' }
TimSortLLVMObjectsBackendTests >> backendObject [

	^ TimSortLLVMBackend
]

{ #category : 'running' }
TimSortLLVMObjectsBackendTests >> setUp [

	TimSort testHook: #pluginMissing value: true.
	super setUp
]
