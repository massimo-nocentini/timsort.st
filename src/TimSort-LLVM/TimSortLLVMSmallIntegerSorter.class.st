"
I am the `TimSortLLVMBaseSorter` specialized for an `Array` of arbitrary 61-bit `SmallInteger`s.
Each loaded element uses `bitOr: 0` so the AOT type analyzer statically proves `#SmallInteger` and emits unboxed integer comparisons without polymorphic fallbacks.
"
Class {
	#name : 'TimSortLLVMSmallIntegerSorter',
	#superclass : 'TimSortLLVMBaseSorter',
	#category : 'TimSort-LLVM-Sorters',
	#package : 'TimSort-LLVM',
	#tag : 'Sorters'
}

{ #category : 'private - hooks' }
TimSortLLVMSmallIntegerSorter class >> newBuffer: size [

	^ Array new: size
]

{ #category : 'kernels - runs' }
TimSortLLVMSmallIntegerSorter class >> endOfRunIn: array from: start to: stop [

	<llvmAot>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| i last each low high |
	start >= stop ifTrue: [ ^ start ].
	i := start + 1.
	last := (array at: start) bitOr: 0.
	each := (array at: i) bitOr: 0.
	each >= last ifTrue: [
		[
		last := each.
		i := i + 1.
		i <= stop and: [ (each := (array at: i) bitOr: 0) >= last ] ] whileTrue.
		^ i - 1 ].
	[
	last := each.
	i := i + 1.
	i <= stop and: [ (each := (array at: i) bitOr: 0) <= last ] ] whileTrue.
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
TimSortLLVMSmallIntegerSorter class >> insertInto: array from: start sorted: sorted to: stop [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #sorted as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	| index pivot place length half other |
	index := sorted + 1.
	[ index <= stop ] whileTrue: [
		pivot := (array at: index) bitOr: 0.
		((array at: index - 1) bitOr: 0) <= pivot
			ifTrue: [ place := index ]
			ifFalse: [
				place := start.
				length := index - start.
				[ length > 1 ] whileTrue: [
					half := length bitShift: -1.
					other := (array at: place + half - 1) bitOr: 0.
					pivot < other ifFalse: [ place := place + half ].
					length := length - half ].
				pivot < ((array at: place) bitOr: 0) ifFalse: [ place := place + 1 ] ].
		length := index.
		[ length > place ] whileTrue: [
			array at: length put: (array at: length - 1).
			length := length - 1 ].
		array at: place put: pivot.
		index := index + 1 ].
	^ stop
]

{ #category : 'kernels - runs' }
TimSortLLVMSmallIntegerSorter class >> sortFours: count of: array from: start into: buffer [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #buffer as: #Array>
	| i k a b c d t two |
	two := 1 + 1.
	i := start.
	k := 1.
	[ k < count ] whileTrue: [
		a := (array at: i) bitOr: 0.
		b := (array at: i + 1) bitOr: 0.
		c := (array at: i + two) bitOr: 0.
		d := (array at: i + two + 1) bitOr: 0.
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
TimSortLLVMSmallIntegerSorter class >> gallopUp: key in: array from: start to: end [

	<llvmAot>
	<llvmAotType: #key as: #SmallInteger>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #end as: #SmallInteger>
	| low high step middle |
	low := start.
	step := 1.
	[
	high := low + step - 1.
	high < end and: [ ((array at: high) bitOr: 0) <= key ] ] whileTrue: [
		low := high + 1.
		step := step + step ].
	high > end ifTrue: [ high := end ].
	[ low < high ] whileTrue: [
		middle := low + high bitShift: -1.
		((array at: middle) bitOr: 0) <= key
			ifTrue: [ low := middle + 1 ]
			ifFalse: [ high := middle ] ].
	^ low
]

{ #category : 'kernels - galloping' }
TimSortLLVMSmallIntegerSorter class >> gallopDown: key in: array from: start to: end [

	<llvmAot>
	<llvmAotType: #key as: #SmallInteger>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #end as: #SmallInteger>
	| low high step middle |
	high := end - 1.
	step := 1.
	[
	low := high - step + 1.
	low >= start and: [ ((array at: low) bitOr: 0) >= key ] ] whileTrue: [
		high := low - 1.
		step := step + step ].
	low < start ifTrue: [ low := start - 1 ].
	[ low < high ] whileTrue: [
		middle := low + high + 1 bitShift: -1.
		((array at: middle) bitOr: 0) >= key
			ifTrue: [ high := middle - 1 ]
			ifFalse: [ low := middle ] ].
	^ low
]

{ #category : 'kernels - merging' }
TimSortLLVMSmallIntegerSorter class >> moveUp: array from: start to: stop by: distance [

	<llvmAot>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #stop as: #SmallInteger>
	<llvmAotType: #distance as: #SmallInteger>
	| i |
	i := stop.
	[ i >= start ] whileTrue: [
		array at: i + distance put: ((array at: i) bitOr: 0).
		i := i - 1 ].
	^ array
]

{ #category : 'kernels - merging' }
TimSortLLVMSmallIntegerSorter class >> mergeUp: buffer from: indexA to: endA with: array from: indexB to: endB batch: batch [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #buffer as: #Array>
	<llvmAotType: #indexA as: #SmallInteger>
	<llvmAotType: #endA as: #SmallInteger>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #indexB as: #SmallInteger>
	<llvmAotType: #endB as: #SmallInteger>
	<llvmAotType: #batch as: #SmallInteger>
	| i j k count rest first last a b next step two |
	two := 1 + 1.
	i := indexA.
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
			a := (buffer at: i) bitOr: 0.
			b := (array at: j) bitOr: 0.
			b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ].
			array at: k put: next.
			j := j + step.
			i := i + 1 - step.
			a := (buffer at: i) bitOr: 0.
			b := (array at: j) bitOr: 0.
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
TimSortLLVMSmallIntegerSorter class >> mergeDown: array from: start to: indexA with: buffer to: indexB batch: batch [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #array as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #indexA as: #SmallInteger>
	<llvmAotType: #buffer as: #Array>
	<llvmAotType: #indexB as: #SmallInteger>
	<llvmAotType: #batch as: #SmallInteger>
	| i j k count rest first last a b next step two |
	two := 1 + 1.
	i := indexA.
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
			a := (array at: i) bitOr: 0.
			b := (buffer at: j) bitOr: 0.
			b < a ifTrue: [ next := a. step := 1 ] ifFalse: [ next := b. step := 0 ].
			array at: k put: next.
			i := i - step.
			j := j - 1 + step.
			a := (array at: i) bitOr: 0.
			b := (buffer at: j) bitOr: 0.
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
TimSortLLVMSmallIntegerSorter class >> mergePairs: count of: source from: start width: width into: target from: first [

	<llvmAot>
	<llvmBranchless>
	<llvmAotType: #count as: #SmallInteger>
	<llvmAotType: #source as: #Array>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #width as: #SmallInteger>
	<llvmAotType: #target as: #Array>
	<llvmAotType: #first as: #SmallInteger>
	| pair i j k iDown jDown kDown a b next step stop |
	pair := 0.
	[ pair < count ] whileTrue: [
		i := start + pair.
		j := i + width.
		iDown := j - 1.
		jDown := iDown + width.
		k := first + pair.
		stop := k + width.
		kDown := stop + width - 1.
		[ k < stop ] whileTrue: [
			a := (source at: i) bitOr: 0.
			b := (source at: j) bitOr: 0.
			b < a ifTrue: [ next := b. step := 1 ] ifFalse: [ next := a. step := 0 ].
			target at: k put: next.
			j := j + step.
			i := i + 1 - step.
			k := k + 1.
			a := (source at: iDown) bitOr: 0.
			b := (source at: jDown) bitOr: 0.
			b < a ifTrue: [ next := a. step := 1 ] ifFalse: [ next := b. step := 0 ].
			target at: kDown put: next.
			iDown := iDown - step.
			jDown := jDown - 1 + step.
			kDown := kDown - 1 ].
		pair := pair + width + width ].
	^ target
]
