"
I am the abstract pure-Smalltalk TimSort engine shared by the four specialized LLVM-IR array sorters:

- `TimSortLLVMWordSorter` (`WordArray`, unsigned 32-bit integers);
- `TimSortLLVMByteSorter` (`ByteArray`, unsigned 8-bit bytes, sorted directly with 4x smaller cache footprint);
- `TimSortLLVMFloat64Sorter` (`Float64Array`, unboxed IEEE-754 doubles sorted directly without bit-punning or key encoding);
- `TimSortLLVMSmallIntegerSorter` (`Array` of arbitrary 61-bit `SmallInteger`s).

## Algorithm
- Natural run detection (`endOfRunIn:from:to:`), reversing descending runs in place.
- Short run extension (`extendRunOf:from:to:count:buffer:`): branchless binary insertion (`insertInto:`) when the natural run already shows order (`length > 7`) or few elements remain (`<= 8`), otherwise a branchless 4-element sorting network (`sortFours:`) followed by dual-ended branchless pairwise merges (`mergePairs:` widths 4, 8, 16) to build a 32-element run with zero unpredictable branches.
- Powersort merge policy (`powerOf:mid:to:count:`) with fixed 64-slot run stacks and `collapse:` at the end.
- Galloping trim at both ends of every merge (`gallopUp:` / `gallopDown:`), followed by adaptive batched 2x-unrolled branchless merges (`mergeUp:` / `mergeDown:`) starting at batch 16 so nearly-sorted data enters galloping quickly while random data scales up to 256-element branchless batches.

Every `<llvmAot>` kernel stays <= 256 bytecodes and <= 7 arguments with a unique bytecode hash so 100% of kernels are permanently pinned in the live ORC table.
"
Class {
	#name : 'TimSortLLVMBaseSorter',
	#superclass : 'Object',
	#category : 'TimSort-LLVM-Sorters',
	#package : 'TimSort-LLVM',
	#tag : 'Sorters'
}

{ #category : 'testing' }
TimSortLLVMBaseSorter class >> isAbstract [

	^ self == TimSortLLVMBaseSorter
]

{ #category : 'sorting' }
TimSortLLVMBaseSorter class >> sort: array count: count [
	"Sort the first count elements of array ascending, in place, and answer array"

	| end |
	count < 2 ifTrue: [ ^ array ].
	end := self endOfRunIn: array from: 1 to: count.
	end = count ifFalse: [ self sortRunsOf: array count: count from: end ].
	^ array
]

{ #category : 'sorting' }
TimSortLLVMBaseSorter class >> sortRunsOf: array count: count from: firstEnd [
	"Powersort main loop: discover natural runs left-to-right and merge according to optimal powersort tree depths"

	| buffer starts powers top end next power gallop |
	buffer := self newBuffer: (count // 2 max: self minimumRun).
	starts := Array new: 64.
	powers := Array new: 64.
	gallop := self initialGallop.
	top := 1.
	starts at: 1 put: 1.
	end := self extendRunOf: array from: 1 to: firstEnd count: count buffer: buffer.
	[ end < count ] whileTrue: [
		next := end + 1.
		end := self endOfRunIn: array from: next to: count.
		end := self extendRunOf: array from: next to: end count: count buffer: buffer.
		power := self powerOf: (starts at: top) mid: next to: end + 1 count: count.
		[ top > 1 and: [ (powers at: top - 1) > power ] ] whileTrue: [
			gallop := self merge: array from: (starts at: top - 1) mid: (starts at: top) to: next - 1 buffer: buffer gallop: gallop.
			top := top - 1 ].
		powers at: top put: power.
		top := top + 1.
		starts at: top put: next ].
	starts at: top + 1 put: count + 1.
	self collapse: array starts: starts top: top buffer: buffer gallop: gallop.
	^ array
]

{ #category : 'sorting' }
TimSortLLVMBaseSorter class >> extendRunOf: array from: start to: end count: count buffer: buffer [
	"Extend run start..end to minimumRun elements using binary insertion when mostly ordered, or sorting network + pairwise merges on random runs"

	| forced |
	forced := start + self minimumRun - 1.
	end >= forced ifTrue: [ ^ end ].
	forced > count ifTrue: [ ^ self insertInto: array from: start sorted: end to: count ].
	^ (forced - end <= 8 or: [ end - start > 7 ])
		  ifTrue: [ self insertInto: array from: start sorted: end to: forced ]
		  ifFalse: [ self buildRunOf: array from: start buffer: buffer ]
]

{ #category : 'sorting' }
TimSortLLVMBaseSorter class >> buildRunOf: array from: start buffer: buffer [
	"Sort 32 elements from start via 4-element branchless sorting network + widths 4, 8, 16 dual-ended merges"

	self sortFours: 32 of: array from: start into: buffer.
	self mergePairs: 32 of: buffer from: 1 width: 4 into: array from: start.
	self mergePairs: 32 of: array from: start width: 8 into: buffer from: 1.
	self mergePairs: 32 of: buffer from: 1 width: 16 into: array from: start.
	^ start + 31
]

{ #category : 'sorting' }
TimSortLLVMBaseSorter class >> collapse: array starts: starts top: height buffer: buffer gallop: initialGallop [
	"Merge all remaining runs on the stack into a single sorted run"

	| top run gallop |
	top := height.
	gallop := initialGallop.
	[ top > 1 ] whileTrue: [
		run := top - 1.
		(run > 1 and: [ (starts at: run) - (starts at: run - 1) < ((starts at: top + 1) - (starts at: top)) ]) ifTrue: [
			run := run - 1 ].
		gallop := self merge: array from: (starts at: run) mid: (starts at: run + 1) to: (starts at: run + 2) - 1 buffer: buffer gallop: gallop.
		run + 1 to: top do: [ :r | starts at: r put: (starts at: r + 1) ].
		top := top - 1 ]
]

{ #category : 'policy' }
TimSortLLVMBaseSorter class >> minimumRun [

	^ 32
]

{ #category : 'policy' }
TimSortLLVMBaseSorter class >> initialGallop [
	"Batch size 64 matches full 2x-unrolled branchless merge throughput while halving rapidly to 0 on ordered runs"

	^ 64
]

{ #category : 'policy' }
TimSortLLVMBaseSorter class >> gallop: batch after: winsA and: winsB [

	^ (winsA > 7 or: [ winsB > 7 ])
		  ifTrue: [ batch > 16 ifTrue: [ batch // 2 ] ifFalse: [ 0 ] ]
		  ifFalse: [ (batch * 2 max: 16) min: 256 ]
]

{ #category : 'policy' }
TimSortLLVMBaseSorter class >> maximumSize [
	"Two 30-bit indices are returned packed in a single SmallInteger from mergeUp:/mergeDown:"

	^ 16r3FFFFFFF
]

{ #category : 'policy' }
TimSortLLVMBaseSorter class >> powerOf: start mid: mid to: end count: count [
	"Powersort node power for the boundary mid between [start..mid-1] and [mid..end-1] over count elements"

	<llvmAot>
	<llvmAotType: #start as: #SmallInteger>
	<llvmAotType: #mid as: #SmallInteger>
	<llvmAotType: #end as: #SmallInteger>
	<llvmAotType: #count as: #SmallInteger>
	| power a b |
	a := start + mid - 1 - 1.
	b := mid + end - 1 - 1.
	power := 1.
	[ a >= count or: [ b < count ] ] whileTrue: [
		a >= count ifTrue: [
			a := a - count.
			b := b - count ].
		a := a + a.
		b := b + b.
		power := power + 1 ].
	^ power
]

{ #category : 'merging' }
TimSortLLVMBaseSorter class >> merge: array from: start mid: mid to: stop buffer: buffer gallop: gallop [
	"Trim elements already in place via galloping, then merge the shorter run through buffer"

	| low high |
	low := self gallopUp: (array at: mid) in: array from: start to: mid.
	low = mid ifTrue: [ ^ gallop ].
	high := self gallopDown: (array at: mid - 1) in: array from: mid to: stop + 1.
	^ mid - low <= (high - mid + 1)
		  ifTrue: [ self mergeLow: array from: low mid: mid to: high + 1 buffer: buffer gallop: gallop ]
		  ifFalse: [ self mergeHigh: array from: low mid: mid to: high buffer: buffer gallop: gallop ]
]

{ #category : 'merging' }
TimSortLLVMBaseSorter class >> mergeLow: array from: start mid: mid to: endB buffer: buffer gallop: initialGallop [
	"Merge A (start..mid-1, copied to buffer) with B (mid..endB-1) upwards into array"

	| i endA j next winsA winsB gallop |
	gallop := initialGallop.
	endA := mid - start + 1.
	self copyInto: buffer from: 1 to: endA - 1 with: array startingAt: start.
	i := 1.
	j := mid.
	[ i < endA and: [ j < endB ] ] whileTrue: [
		(gallop >= 2 and: [ i + 1 < endA and: [ j + 1 < endB ] ]) ifTrue: [
			next := self mergeUp: buffer from: i to: endA with: array from: j to: endB batch: gallop.
			i := next bitAnd: 16r3FFFFFFF.
			j := next bitShift: -30 ].
		(i < endA and: [ j < endB ]) ifTrue: [
			[
			next := self gallopUp: (array at: j) in: buffer from: i to: endA.
			winsA := next - i.
			winsA > 0 ifTrue: [
				self copyInto: array from: j - endA + i to: j - endA + next - 1 with: buffer startingAt: i.
				i := next ].
			winsB := 0.
			i < endA ifTrue: [
				next := self gallopUp: (buffer at: i) in: array from: j to: endB.
				winsB := next - j.
				winsB > 0 ifTrue: [
					self copyInto: array from: j - endA + i to: next - endA + i - 1 with: array startingAt: j.
					j := next ] ].
			gallop := self gallop: gallop after: winsA and: winsB.
			(winsA > 7 or: [ winsB > 7 ]) and: [ i < endA and: [ j < endB ] ] ] whileTrue ] ].
	i < endA ifTrue: [
		self copyInto: array from: j - endA + i to: j - 1 with: buffer startingAt: i ].
	^ gallop
]

{ #category : 'merging' }
TimSortLLVMBaseSorter class >> mergeHigh: array from: start mid: mid to: stop buffer: buffer gallop: initialGallop [
	"Merge A (start..mid-1) with B (mid..stop, copied to buffer) downwards into array"

	| i j next winsA winsB gallop |
	gallop := initialGallop.
	j := stop - mid + 1.
	self copyInto: buffer from: 1 to: j with: array startingAt: mid.
	i := mid - 1.
	[ i >= start and: [ j > 0 ] ] whileTrue: [
		(gallop >= 2 and: [ i > start and: [ j > 1 ] ]) ifTrue: [
			next := self mergeDown: array from: start to: i with: buffer to: j batch: gallop.
			i := next bitAnd: 16r3FFFFFFF.
			j := next bitShift: -30 ].
		(i >= start and: [ j > 0 ]) ifTrue: [
			[
			next := self gallopDown: (array at: i) in: buffer from: 1 to: j + 1.
			winsB := j - next.
			winsB > 0 ifTrue: [
				self copyInto: array from: i + next + 1 to: i + j with: buffer startingAt: next + 1.
				j := next ].
			winsA := 0.
			j > 0 ifTrue: [
				next := self gallopDown: (buffer at: j) in: array from: start to: i + 1.
				winsA := i - next.
				winsA > 0 ifTrue: [
					self shiftUp: array from: next + 1 to: i by: j.
					i := next ] ].
			gallop := self gallop: gallop after: winsA and: winsB.
			(winsA > 7 or: [ winsB > 7 ]) and: [ i >= start and: [ j > 0 ] ] ] whileTrue ] ].
	j > 0 ifTrue: [
		self copyInto: array from: i + 1 to: i + j with: buffer startingAt: 1 ].
	^ gallop
]

{ #category : 'private - hooks' }
TimSortLLVMBaseSorter class >> newBuffer: size [

	self subclassResponsibility
]

{ #category : 'private - hooks' }
TimSortLLVMBaseSorter class >> copyInto: target from: start to: stop with: source startingAt: index [
	"Vanilla Smalltalk range copy for collections that implement primitive replaceFrom:to:with:startingAt:"

	target replaceFrom: start to: stop with: source startingAt: index
]

{ #category : 'private - hooks' }
TimSortLLVMBaseSorter class >> shiftUp: array from: start to: stop by: distance [
	"Move start..stop upwards by distance slots safely despite overlap"

	| first last |
	distance < 16 ifTrue: [ ^ self moveUp: array from: start to: stop by: distance ].
	last := stop.
	[ last >= start ] whileTrue: [
		first := last - distance + 1 max: start.
		self copyInto: array from: first + distance to: last + distance with: array startingAt: first.
		last := first - 1 ]
]
