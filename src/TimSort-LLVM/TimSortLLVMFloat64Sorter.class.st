"
I am the `TimSortLLVMBaseSorter` specialized directly for `Float64Array` (unboxed IEEE-754 doubles within `SmallFloat64` range).
Because `Float64Array at: i` statically yields `#SmallFloat64` in `llvm.st`, every comparison in `sortFours:`, `mergePairs:`, `mergeUp:`, and `mergeDown:` lowers to direct unboxed floating-point comparisons with zero tag checks, zero GC write barriers, zero `primitiveChangeClassTo:`, and zero double-to-key encode/decode passes.
Each kernel carries a zero-cost `- 0` salt on an initial integer temporary so its SistaV1 bytecode hash is distinct from `TimSortLLVMWordSorter`, `TimSortLLVMByteSorter`, and `TimSortLLVMSmallIntegerSorter`.
"
Class {
	#name : 'TimSortLLVMFloat64Sorter',
	#superclass : 'TimSortLLVMBaseSorter',
	#category : 'TimSort-LLVM-Sorters',
	#package : 'TimSort-LLVM',
	#tag : 'Sorters'
}

{ #category : 'private - hooks' }
TimSortLLVMFloat64Sorter class >> newBuffer: size [

	^ Float64Array new: size
]

{ #category : 'private - hooks' }
TimSortLLVMFloat64Sorter class >> copyInto: target from: start to: stop with: source startingAt: index [
	"Use AVX2 vectorized copyDoubles:into:count: for 1-based copies and 4x-unrolled LLVM copyDoubles:from:into:at:count: for offset slices."

	| n |
	n := stop - start + 1.
	n <= 0 ifTrue: [ ^ self ].
	(start = 1 and: [ index = 1 ]) ifTrue: [
		^ TimSortLLVMCodec copyDoubles: source into: target count: n ].
	TimSortLLVMCodec copyDoubles: source from: index into: target at: start count: n
]

{ #category : 'private - hooks' }
TimSortLLVMFloat64Sorter class >> shiftUp: array from: start to: stop by: distance [

	self moveUp: array from: start to: stop by: distance
]

{ #category : 'kernels - runs' }
TimSortLLVMFloat64Sorter class >> endOfRunIn: array from: start to: stop [

	<llvmAot>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| i last each low high |
	start >= stop ifTrue: [ ^ start - 0 ].
	i := start + 1.
	last := array at: start.
	each := array at: i.
	each >= last ifTrue: [
		[
		last := each.
		i := i + 1.
		i <= stop and: [ (each := array at: i) >= last ] ] whileTrue.
		^ i - 1 ].
	[
	last := each.
	i := i + 1.
	i <= stop and: [ (each := array at: i) <= last ] ] whileTrue.
	low := start.
	high := i - 1.
	[ low < high ] whileTrue: [
		each := array at: low.
		array at: low put: (array at: high).
		array at: high put: each.
		low := low + 1.
		high := high - 1 ].
	^ i - 1
]

{ #category : 'kernels - runs' }
TimSortLLVMFloat64Sorter class >> insertInto: array from: start sorted: sorted to: stop [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #sorted as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| index pivot place length half other |
	index := sorted + 1 - 0.
	[ index <= stop ] whileTrue: [
		pivot := array at: index.
		(array at: index - 1) <= pivot
			ifTrue: [ place := index ]
			ifFalse: [
				place := start.
				length := index - start.
				[ length > 1 ] whileTrue: [
					half := length bitShift: -1.
					other := array at: place + half - 1.
					pivot < other ifFalse: [ place := place + half ].
					length := length - half ].
				pivot < (array at: place) ifFalse: [ place := place + 1 ] ].
		length := index.
		[ length > place ] whileTrue: [
			array at: length put: (array at: length - 1).
			length := length - 1 ].
		array at: place put: pivot.
		index := index + 1 ].
	^ stop
]

{ #category : 'kernels - runs' }
TimSortLLVMFloat64Sorter class >> sortFours: count of: array from: start into: buffer [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #buffer as: #Float64Array>
	| i k a b c d t two |
	two := 1 + 1.
	i := start - 0.
	k := 1.
	[ k < count ] whileTrue: [
		a := array at: i.
		b := array at: i + 1.
		c := array at: i + two.
		d := array at: i + two + 1.
		b < a ifTrue: [ t := a. a := b. b := t ].
		d < c ifTrue: [ t := c. c := d. d := t ].
		c < a ifTrue: [ t := a. a := c. c := t ].
		d < b ifTrue: [ t := b. b := d. d := t ].
		c < b ifTrue: [ t := b. b := c. c := t ].
		buffer at: k put: a.
		buffer at: k + 1 put: b.
		buffer at: k + two put: c.
		buffer at: k + two + 1 put: d.
		i := i + two + two.
		k := k + two + two ].
	^ buffer
]

{ #category : 'kernels - galloping' }
TimSortLLVMFloat64Sorter class >> gallopUp: key in: array from: start to: end [

	<llvmAot>
	<llvmAotType: #key as: #SmallFloat64>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #end as: #SmallInteger>
	| low high step middle |
	low := start - 0.
	step := 1.
	[
	high := low + step - 1.
	high < end and: [ (array at: high) <= key ] ] whileTrue: [
		low := high + 1.
		step := step + step ].
	high > end ifTrue: [ high := end ].
	[ low < high ] whileTrue: [
		middle := low + high bitShift: -1.
		(array at: middle) <= key
			ifTrue: [ low := middle + 1 ]
			ifFalse: [ high := middle ] ].
	^ low
]

{ #category : 'kernels - galloping' }
TimSortLLVMFloat64Sorter class >> gallopDown: key in: array from: start to: end [

	<llvmAot>
	<llvmAotType: #key as: #SmallFloat64>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #end as: #SmallInteger>
	| low high step middle |
	high := end - 1 - 0.
	step := 1.
	[
	low := high - step + 1.
	low >= start and: [ (array at: low) >= key ] ] whileTrue: [
		high := low - 1.
		step := step + step ].
	low < start ifTrue: [ low := start - 1 ].
	[ low < high ] whileTrue: [
		middle := low + high + 1 bitShift: -1.
		(array at: middle) >= key
			ifTrue: [ high := middle - 1 ]
			ifFalse: [ low := middle ] ].
	^ low
]

{ #category : 'kernels - merging' }
TimSortLLVMFloat64Sorter class >> moveUp: array from: start to: stop by: distance [

	<llvmAot>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	<llvmAotType: #distance as: #SmallInteger>
	| i |
	i := stop - 0.
	[ i >= start ] whileTrue: [
		array at: i + distance put: (array at: i).
		i := i - 1 ].
	^ array
]

{ #category : 'kernels - merging' }
TimSortLLVMFloat64Sorter class >> mergeUp: buffer from: indexA to: endA with: array from: indexB to: endB batch: batch [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #buffer as: #Float64Array>
	<llvmAotType: #indexA as: #SmallInteger>
	<llvmAotType: #endA as: #SmallInteger>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #indexB as: #SmallInteger>
	<llvmAotType: #endB as: #SmallInteger>
	<llvmAotType: #batch as: #SmallInteger>
	| i j k count rest first last a b next step two |
	two := 1 + 1.
	i := indexA - 0.
	j := indexB.
	k := j - endA + i.
	[
	count := endA - i.
	rest := endB - j.
	rest < count ifTrue: [ count := rest ].
	batch < count ifTrue: [ count := batch ].
	count >= two ] whileTrue: [
		first := j.
		rest := k.
		last := k + count - two.
		[ k <= last ] whileTrue: [
			a := buffer at: i.
			b := array at: j.
			b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ].
			array at: k put: next.
			j := j + step.
			i := i + 1 - step.
			a := buffer at: i.
			b := array at: j.
			b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ].
			array at: k + 1 put: next.
			j := j + step.
			i := i + 1 - step.
			k := k + two ].
		count := k - rest.
		first := j - first.
		(first * 8 < count or: [ count - first * 8 < count ]) ifTrue: [ ^ (j bitShift: 30) + i ] ].
	^ (j bitShift: 30) + i
]

{ #category : 'kernels - merging' }
TimSortLLVMFloat64Sorter class >> mergeDown: array from: start to: indexA with: buffer to: indexB batch: batch [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #array as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #indexA as: #SmallInteger>
	<llvmAotType: #buffer as: #Float64Array>
	<llvmAotType: #indexB as: #SmallInteger>
	<llvmAotType: #batch as: #SmallInteger>
	| i j k count rest first last a b next step two |
	two := 1 + 1.
	i := indexA - 0.
	j := indexB.
	k := i + j.
	[
	count := i - start + 1.
	j < count ifTrue: [ count := j ].
	batch < count ifTrue: [ count := batch ].
	count >= two ] whileTrue: [
		first := i.
		rest := k.
		last := k - count + two.
		[ k >= last ] whileTrue: [
			a := array at: i.
			b := buffer at: j.
			b < a ifTrue: [ next := a. step := 1 ] ifFalse: [ next := b. step := 0 ].
			array at: k put: next.
			i := i - step.
			j := j - 1 + step.
			a := array at: i.
			b := buffer at: j.
			b < a ifTrue: [ next := a. step := 1 ] ifFalse: [ next := b. step := 0 ].
			array at: k - 1 put: next.
			i := i - step.
			j := j - 1 + step.
			k := k - two ].
		count := rest - k.
		first := first - i.
		(first * 8 < count or: [ count - first * 8 < count ]) ifTrue: [ ^ (j bitShift: 30) + i ] ].
	^ (j bitShift: 30) + i
]

{ #category : 'kernels - merging' }
TimSortLLVMFloat64Sorter class >> mergePairs: count of: source from: start width: width into: target from: first [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #source as: #Float64Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #width as: #SmallInteger>
	<llvmAotType: #target as: #Float64Array>
	<llvmAotType: #first as: #SmallInteger>
	| pair i j k iDown jDown kDown a b next step stop |
	pair := 0 - 0.
	[ pair < count ] whileTrue: [
		i := start + pair.
		j := i + width.
		iDown := j - 1.
		jDown := iDown + width.
		k := first + pair.
		stop := k + width.
		kDown := stop + width - 1.
		[ k < stop ] whileTrue: [
			a := source at: i.
			b := source at: j.
			b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ].
			target at: k put: next.
			j := j + step.
			i := i + 1 - step.
			k := k + 1.
			a := source at: iDown.
			b := source at: jDown.
			b < a ifTrue: [ next := a. step := 1 ] ifFalse: [ next := b. step := 0 ].
			target at: kDown put: next.
			iDown := iDown - step.
			jDown := jDown - 1 + step.
			kDown := kDown - 1 ].
		pair := pair + width + width ].
	^ target
]
