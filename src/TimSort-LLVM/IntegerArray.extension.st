Extension { #name : 'IntegerArray' }

{ #category : '*TimSort-LLVM' }
IntegerArray >> timSortReplaceFrom: start to: stop with: replacement startingAt: repStart [
	"Copy raw 32-bit words via VM primitive 105 (primitiveStringReplace), which supports any two instSpec=10 buffers (IntegerArray or WordArray). IntegerArray does not define a <primitive: 105> override on replaceFrom:to:with:startingAt: in Pharo."

	<primitive: 105>
	^ self replaceFrom: start to: stop with: replacement startingAt: repStart
]
