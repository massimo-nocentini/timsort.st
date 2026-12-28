Extension { #name : 'ArrayedCollection' }

{ #category : '*TimSort-LLVM' }
ArrayedCollection >> timSortReplaceFrom: start to: stop with: replacement startingAt: repStart [
	"Invoke VM primitive 105 (primitiveStringReplace, SIMD-accelerated across pointer, byte, 16-bit, 32-bit, and 64-bit formats including Float64Array, Float32Array, IntegerArray, DoubleByteArray, and DoubleWordArray), falling back to element-wise at:/at:put: on format mismatch."

	<primitive: 105>
	^ super
		  timSortReplaceFrom: start
		  to: stop
		  with: replacement
		  startingAt: repStart
]
