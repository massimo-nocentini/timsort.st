Extension { #name : 'Float64Array' }

{ #category : '*TimSort-LLVM' }
Float64Array >> timSortReplaceFrom: start to: stop with: replacement startingAt: repStart [
	"Copy raw 64-bit IEEE-754 doubles via VM primitive 105 (primitiveStringReplace), which supports instSpec=9 buffers directly. Float64Array does not define a <primitive: 105> override on replaceFrom:to:with:startingAt: in Pharo."

	<primitive: 105>
	^ self replaceFrom: start to: stop with: replacement startingAt: repStart
]
