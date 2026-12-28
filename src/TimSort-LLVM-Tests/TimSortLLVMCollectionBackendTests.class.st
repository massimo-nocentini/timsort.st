"
I run the full upstream `TimSortCollectionTests` suite with `TimSort testHook: #backend value: TimSortLLVMBackend`.
"
Class {
	#name : 'TimSortLLVMCollectionBackendTests',
	#superclass : 'TimSortCollectionTests',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'testing' }
TimSortLLVMCollectionBackendTests class >> isAbstract [

	^ false
]

{ #category : 'building suites' }
TimSortLLVMCollectionBackendTests class >> testParameters [

	^ ParametrizedTestMatrix new
		  forSelector: #backendName addOptions: #( #llvm );
		  yourself
]

{ #category : 'accessing' }
TimSortLLVMCollectionBackendTests >> backendObject [

	^ TimSortLLVMBackend
]

{ #category : 'running' }
TimSortLLVMCollectionBackendTests >> setUp [

	TimSort testHook: #pluginMissing value: true.
	super setUp
]
