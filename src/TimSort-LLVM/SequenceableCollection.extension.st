Extension { #name : 'SequenceableCollection' }

{ #category : '*TimSort-LLVM' }
SequenceableCollection >> timSortReplaceFrom: start to: stop with: replacement startingAt: repStart [
	"Element-by-element bulk copy fallback when primitive 105 does not apply (e.g. different format or non-ArrayedCollection such as OrderedCollection or Text)."

	| repOff |
	repOff := repStart - start.
	start to: stop do: [ :i |
		self at: i put: (replacement at: repOff + i) ].
	^ self
]
