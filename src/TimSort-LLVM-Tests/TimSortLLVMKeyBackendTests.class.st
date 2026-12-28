"
I run the full upstream `TimSortKeyTests` suite with `TimSort testHook: #backend value: TimSortLLVMBackend`.
"
Class {
	#name : 'TimSortLLVMKeyBackendTests',
	#superclass : 'TimSortKeyTests',
	#category : 'TimSort-LLVM-Tests',
	#package : 'TimSort-LLVM-Tests'
}

{ #category : 'testing' }
TimSortLLVMKeyBackendTests class >> isAbstract [

	^ false
]

{ #category : 'building suites' }
TimSortLLVMKeyBackendTests class >> testParameters [

	^ ParametrizedTestMatrix new
		  forSelector: #backendName addOptions: #( #llvm );
		  yourself
]

{ #category : 'accessing' }
TimSortLLVMKeyBackendTests >> backendObject [

	^ TimSortLLVMBackend
]

{ #category : 'running' }
TimSortLLVMKeyBackendTests >> setUp [

	TimSort testHook: #pluginMissing value: true.
	super setUp
]
