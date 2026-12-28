"
I am a Pass 2 LLVM-JIT-optimized pure-Smalltalk TimSort sorter for arbitrary Pharo `sortBlock`s (`sortBlock value: a value: b`).
I keep all hot cursors in local temporaries, evaluate `sortBlock` in a dedicated pure `#compare:to:` frame (so debugger Restart on `thisContext sender` re-evaluates only that single comparison), use `minRun = 32..64` (matching `TimSortSmalltalk`), use fixed 85-slot parallel run-stack arrays with zero per-run allocation, and maintain full `ifCurtailed:` permutation-preservation safety across both binary insertion sort and merges on process termination, exceptions, or non-local returns.
"
Class {
	#name : 'TimSortLLVMBlockSorter',
	#superclass : 'Object',
	#instVars : [
		'runStarts',
		'runLengths',
		'runPowers',
		'runCount',
		'minGallop',
		'arrayBuffer',
		'sortBlock',
		'curtailDst',
		'curtailNextA',
		'curtailRemB'
	],
	#category : 'TimSort-LLVM-Sorters',
	#package : 'TimSort-LLVM',
	#tag : 'Sorters'
}

{ #category : 'policy' }
TimSortLLVMBlockSorter class >> minimumRunLengthFor: anInteger [
	"Larger minRun (32..64) saves an entire merge level of block evaluations while binary insertion adds only ~1 comparison per element."

	| n r |
	n := anInteger.
	r := 0.
	[ n >= 64 ] whileTrue: [
		r := r bitOr: (n bitAnd: 1).
		n := n bitShift: -1 ].
	^ n + r
]

{ #category : 'initialization' }
TimSortLLVMBlockSorter >> initialize [

	super initialize.
	runStarts := Array new: 85.
	runLengths := Array new: 85.
	runPowers := Array new: 85.
	runCount := 0.
	minGallop := 7
]

{ #category : 'private - comparing' }
TimSortLLVMBlockSorter >> compare: a to: b [
	"Evaluate sortBlock in its own pure frame so debugger Restart on `thisContext sender` re-evaluates only this single comparison, and non-Boolean answers fail immediately."

	^ (sortBlock value: a value: b)
		  ifTrue: [ true ]
		  ifFalse: [ false ]
]

{ #category : 'private - buffers' }
TimSortLLVMBlockSorter >> ensureArrayBufferCapacity: needed [

	(arrayBuffer isNil or: [ arrayBuffer size < needed ]) ifTrue: [
		arrayBuffer := Array new: (needed max: 256) ].
	^ arrayBuffer
]

{ #category : 'private - policy' }
TimSortLLVMBlockSorter >> pushRunStart: startIndex length: runLength [

	runCount := runCount + 1.
	runStarts at: runCount put: startIndex.
	runLengths at: runCount put: runLength.
	runPowers at: runCount put: 0
]

{ #category : 'private - policy' }
TimSortLLVMBlockSorter >> foundNewRunOfLength: runLength first: firstIndex total: totalSize items: items [

	| prevStart prevLen a b power |
	runCount = 0 ifTrue: [ ^ self ].
	prevStart := runStarts at: runCount.
	prevLen := runLengths at: runCount.
	a := (prevStart - firstIndex) * 2 + prevLen.
	b := (prevStart + prevLen - firstIndex) * 2 + runLength.
	power := 0.
	[
	power := power + 1.
	a >= totalSize
		ifTrue: [
			a := a - totalSize.
			b := b - totalSize ]
		ifFalse: [ b >= totalSize ifTrue: [ ^ self collapseAbovePower: power in: items ] ].
	a := a bitShift: 1.
	b := b bitShift: 1 ] repeat
]

{ #category : 'private - policy' }
TimSortLLVMBlockSorter >> collapseAbovePower: power in: items [

	[ runCount > 1 and: [ (runPowers at: runCount - 1) > power ] ] whileTrue: [
		self mergeAt: runCount - 1 in: items ].
	runPowers at: runCount put: power
]

{ #category : 'private - policy' }
TimSortLLVMBlockSorter >> mergeForceCollapseIn: items [

	| n |
	[ runCount > 1 ] whileTrue: [
		n := runCount - 1.
		(n > 1 and: [ (runLengths at: n - 1) < (runLengths at: n + 1) ]) ifTrue: [
			n := n - 1 ].
		self mergeAt: n in: items ]
]

{ #category : 'private - helpers' }
TimSortLLVMBlockSorter >> reverseItems: items from: start to: stop [

	| lo hi tmp |
	lo := start.
	hi := stop.
	[ lo < hi ] whileTrue: [
		tmp := items at: lo.
		items at: lo put: (items at: hi).
		items at: hi put: tmp.
		lo := lo + 1.
		hi := hi - 1 ]
]

{ #category : 'private - helpers' }
TimSortLLVMBlockSorter >> replaceItems: items from: start to: stop with: src startingAt: index [

	items class == Array ifTrue: [
		^ items replaceFrom: start to: stop with: src startingAt: index ].
	0 to: stop - start do: [ :k | items at: start + k put: (src at: index + k) ]
]

{ #category : 'private - helpers' }
TimSortLLVMBlockSorter >> moveItems: items from: src to: dst count: size [

	dst < src ifTrue: [
		^ self replaceItems: items from: dst to: dst + size - 1 with: items startingAt: src ].
	size - 1 to: 0 by: -1 do: [ :k | items at: dst + k put: (items at: src + k) ]
]

{ #category : 'private - runs' }
TimSortLLVMBlockSorter >> countRunIn: items at: start limit: limit [

	| n eq prev cur |
	n := 1.
	prev := items at: start.
	[ n < limit ] whileTrue: [
		cur := items at: start + n.
		(self compare: prev to: cur) ifFalse: [
			n > 1 ifTrue: [
				(self compare: prev to: (items at: start)) ifFalse: [ ^ n ].
				self reverseItems: items from: start to: start + n - 1 ].
			n := n + 1.
			prev := cur.
			eq := 0.
			[ n < limit ] whileTrue: [
				cur := items at: start + n.
				(self compare: prev to: cur)
					ifFalse: [
						eq > 0 ifTrue: [
							self reverseItems: items from: start + n - eq - 1 to: start + n - 1.
							eq := 0 ].
						prev := cur.
						n := n + 1 ]
					ifTrue: [
						(self compare: cur to: prev)
							ifFalse: [
								eq > 0 ifTrue: [
									self reverseItems: items from: start + n - eq - 1 to: start + n - 1 ].
								self reverseItems: items from: start to: start + n - 1.
								prev := items at: start + n - 1.
								[ n < limit ] whileTrue: [
									cur := items at: start + n.
									(self compare: prev to: cur) ifFalse: [ ^ n ].
									prev := cur.
									n := n + 1 ].
								^ n ]
							ifTrue: [
								eq := eq + 1.
								prev := cur.
								n := n + 1 ] ] ].
			eq > 0 ifTrue: [
				self reverseItems: items from: start + n - eq - 1 to: start + n - 1 ].
			self reverseItems: items from: start to: start + n - 1.
			^ n ].
		prev := cur.
		n := n + 1 ].
	^ n
]

{ #category : 'private - insertion' }
TimSortLLVMBlockSorter >> binaryInsertionSort: items at: start count: size sorted: sortedSize [

	| isArr buf index stop pivot left right mid span m |
	isArr := items class == Array.
	isArr ifTrue: [ buf := self ensureArrayBufferCapacity: size + 1 ].
	index := sortedSize > 1
		         ifTrue: [ start + sortedSize ]
		         ifFalse: [ start + 1 ].
	stop := start + size - 1.
	[ index <= stop ] whileTrue: [
		pivot := items at: index.
		left := start.
		right := index.
		[ left < right ] whileTrue: [
			mid := (left + right) bitShift: -1.
			(self compare: (items at: mid) to: pivot)
				ifTrue: [ left := mid + 1 ]
				ifFalse: [ right := mid ] ].
		left < index ifTrue: [
			isArr
				ifTrue: [
					span := index - left + 1.
					buf at: 1 put: pivot.
					buf replaceFrom: 2 to: span with: items startingAt: left.
					items replaceFrom: left to: index with: buf startingAt: 1 ]
				ifFalse: [
					m := index.
					[
					[ m > left ] whileTrue: [
						items at: m put: (items at: m - 1).
						m := m - 1 ].
					items at: left put: pivot ] ifCurtailed: [ items at: m put: pivot ] ] ].
		index := index + 1 ]
]

{ #category : 'private - galloping' }
TimSortLLVMBlockSorter >> gallopLeft: key in: array from: base count: size hint: hint [

	| anchor lastOfs ofs maxOfs low high mid |
	anchor := base + hint.
	lastOfs := 0.
	ofs := 1.
	(self compare: key to: (array at: anchor))
		ifFalse: [
			maxOfs := size - hint.
			[ ofs < maxOfs and: [ (self compare: key to: (array at: anchor + ofs)) not ] ]
				whileTrue: [
					lastOfs := ofs.
					ofs := (ofs bitShift: 1) + 1 ].
			ofs > maxOfs ifTrue: [ ofs := maxOfs ].
			low := hint + lastOfs + 1.
			high := hint + ofs ]
		ifTrue: [
			maxOfs := hint + 1.
			[ ofs < maxOfs and: [ self compare: key to: (array at: anchor - ofs) ] ]
				whileTrue: [
					lastOfs := ofs.
					ofs := (ofs bitShift: 1) + 1 ].
			ofs > maxOfs ifTrue: [ ofs := maxOfs ].
			low := hint - ofs + 1.
			high := hint - lastOfs ].
	[ low < high ] whileTrue: [
		mid := low + ((high - low) bitShift: -1).
		(self compare: key to: (array at: base + mid))
			ifTrue: [ high := mid ]
			ifFalse: [ low := mid + 1 ] ].
	^ high
]

{ #category : 'private - galloping' }
TimSortLLVMBlockSorter >> gallopRight: key in: array from: base count: size hint: hint [

	| anchor lastOfs ofs maxOfs low high mid |
	anchor := base + hint.
	lastOfs := 0.
	ofs := 1.
	(self compare: (array at: anchor) to: key)
		ifFalse: [
			maxOfs := hint + 1.
			[ ofs < maxOfs and: [ (self compare: (array at: anchor - ofs) to: key) not ] ]
				whileTrue: [
					lastOfs := ofs.
					ofs := (ofs bitShift: 1) + 1 ].
			ofs > maxOfs ifTrue: [ ofs := maxOfs ].
			low := hint - ofs + 1.
			high := hint - lastOfs ]
		ifTrue: [
			maxOfs := size - hint.
			[ ofs < maxOfs and: [ self compare: (array at: anchor + ofs) to: key ] ]
				whileTrue: [
					lastOfs := ofs.
					ofs := (ofs bitShift: 1) + 1 ].
			ofs > maxOfs ifTrue: [ ofs := maxOfs ].
			low := hint + lastOfs + 1.
			high := hint + ofs ].
	[ low < high ] whileTrue: [
		mid := low + ((high - low) bitShift: -1).
		(self compare: (array at: base + mid) to: key)
			ifTrue: [ low := mid + 1 ]
			ifFalse: [ high := mid ] ].
	^ high
]

{ #category : 'private - merging' }
TimSortLLVMBlockSorter >> mergeLowItems: items buffer: buf startA: startA sizeA: sizeA startB: startB sizeB: sizeB [

	buf replaceFrom: 1 to: sizeA with: items startingAt: startA.
	curtailDst := startA.
	curtailNextA := 1.
	[
		self
			mergeLowBodyItems: items
			buffer: buf
			startA: startA
			sizeA: sizeA
			startB: startB
			sizeB: sizeB ] ifCurtailed: [
		| remA |
		remA := sizeA + 1 - curtailNextA.
		self
			replaceItems: items
			from: curtailDst
			to: curtailDst + remA - 1
			with: buf
			startingAt: curtailNextA ]
]

{ #category : 'private - merging' }
TimSortLLVMBlockSorter >> mergeLowBodyItems: items buffer: buf startA: startA sizeA: sizeA startB: startB sizeB: sizeB [

	| dst nextA remA nextB remB mg winsA winsB headA headB |
	dst := startA.
	nextA := 1.
	remA := sizeA.
	nextB := startB.
	remB := sizeB.
	items at: dst put: (items at: nextB).
	dst := dst + 1.
	nextB := nextB + 1.
	remB := remB - 1.
	curtailDst := dst.
	mg := minGallop.
	remB = 0 ifTrue: [
		self replaceItems: items from: dst to: dst + remA - 1 with: buf startingAt: nextA.
		^ self ].
	remA = 1 ifTrue: [
		self moveItems: items from: nextB to: dst count: remB.
		items at: dst + remB put: (buf at: nextA).
		^ self ].
	[
	winsA := 0.
	winsB := 0.
	headA := buf at: nextA.
	headB := items at: nextB.
	[
	curtailDst := dst.
	curtailNextA := nextA.
	(self compare: headA to: headB)
		ifFalse: [
			items at: dst put: headB.
			dst := dst + 1.
			nextB := nextB + 1.
			winsB := winsB + 1.
			winsA := 0.
			(remB := remB - 1) = 0 ifTrue: [
				self replaceItems: items from: dst to: dst + remA - 1 with: buf startingAt: nextA.
				minGallop := mg.
				^ self ].
			headB := items at: nextB ]
		ifTrue: [
			items at: dst put: headA.
			dst := dst + 1.
			nextA := nextA + 1.
			winsA := winsA + 1.
			winsB := 0.
			(remA := remA - 1) = 1 ifTrue: [
				self moveItems: items from: nextB to: dst count: remB.
				items at: dst + remB put: (buf at: nextA).
				minGallop := mg.
				^ self ].
			headA := buf at: nextA ].
	(winsA bitOr: winsB) < mg ] whileTrue.
	mg := mg + 1.
	[
	mg > 1 ifTrue: [ mg := mg - 1 ].
	curtailDst := dst.
	curtailNextA := nextA.
	winsA := self
		         gallopRight: (items at: nextB)
		         in: buf
		         from: nextA
		         count: remA
		         hint: 0.
	winsA > 0 ifTrue: [
		self replaceItems: items from: dst to: dst + winsA - 1 with: buf startingAt: nextA.
		dst := dst + winsA.
		nextA := nextA + winsA.
		(remA := remA - winsA) = 1 ifTrue: [
			self moveItems: items from: nextB to: dst count: remB.
			items at: dst + remB put: (buf at: nextA).
			minGallop := mg.
			^ self ].
		remA = 0 ifTrue: [
			minGallop := mg.
			^ self ] ].
	items at: dst put: (items at: nextB).
	dst := dst + 1.
	nextB := nextB + 1.
	(remB := remB - 1) = 0 ifTrue: [
		self replaceItems: items from: dst to: dst + remA - 1 with: buf startingAt: nextA.
		minGallop := mg.
		^ self ].
	curtailDst := dst.
	curtailNextA := nextA.
	winsB := self
		         gallopLeft: (buf at: nextA)
		         in: items
		         from: nextB
		         count: remB
		         hint: 0.
	winsB > 0 ifTrue: [
		self moveItems: items from: nextB to: dst count: winsB.
		dst := dst + winsB.
		nextB := nextB + winsB.
		(remB := remB - winsB) = 0 ifTrue: [
			self replaceItems: items from: dst to: dst + remA - 1 with: buf startingAt: nextA.
			minGallop := mg.
			^ self ] ].
	items at: dst put: (buf at: nextA).
	dst := dst + 1.
	nextA := nextA + 1.
	(remA := remA - 1) = 1 ifTrue: [
		self moveItems: items from: nextB to: dst count: remB.
		items at: dst + remB put: (buf at: nextA).
		minGallop := mg.
		^ self ].
	winsA >= 7 or: [ winsB >= 7 ] ] whileTrue.
	mg := mg + 1 ] repeat
]

{ #category : 'private - merging' }
TimSortLLVMBlockSorter >> mergeHighItems: items buffer: buf startA: startA sizeA: sizeA startB: startB sizeB: sizeB [

	buf replaceFrom: 1 to: sizeB with: items startingAt: startB.
	curtailDst := startB + sizeB - 1.
	curtailRemB := sizeB.
	[
		self
			mergeHighBodyItems: items
			buffer: buf
			startA: startA
			sizeA: sizeA
			startB: startB
			sizeB: sizeB ] ifCurtailed: [
		self
			replaceItems: items
			from: curtailDst - curtailRemB + 1
			to: curtailDst
			with: buf
			startingAt: 1 ]
]

{ #category : 'private - merging' }
TimSortLLVMBlockSorter >> mergeHighBodyItems: items buffer: buf startA: startA sizeA: sizeA startB: startB sizeB: sizeB [

	| dst nextA remA nextB remB mg winsA winsB headA headB |
	dst := startB + sizeB - 1.
	nextA := startA + sizeA - 1.
	remA := sizeA.
	nextB := sizeB.
	remB := sizeB.
	items at: dst put: (items at: nextA).
	dst := dst - 1.
	nextA := nextA - 1.
	remA := remA - 1.
	curtailDst := dst.
	mg := minGallop.
	remA = 0 ifTrue: [
		self replaceItems: items from: dst - remB + 1 to: dst with: buf startingAt: 1.
		^ self ].
	remB = 1 ifTrue: [
		self moveItems: items from: nextA - remA + 1 to: dst - remA + 1 count: remA.
		items at: dst - remA put: (buf at: nextB).
		^ self ].
	[
	winsA := 0.
	winsB := 0.
	headA := items at: nextA.
	headB := buf at: nextB.
	[
	curtailDst := dst.
	curtailRemB := remB.
	(self compare: headA to: headB)
		ifFalse: [
			items at: dst put: headA.
			dst := dst - 1.
			nextA := nextA - 1.
			winsA := winsA + 1.
			winsB := 0.
			(remA := remA - 1) = 0 ifTrue: [
				self replaceItems: items from: dst - remB + 1 to: dst with: buf startingAt: 1.
				minGallop := mg.
				^ self ].
			headA := items at: nextA ]
		ifTrue: [
			items at: dst put: headB.
			dst := dst - 1.
			nextB := nextB - 1.
			winsB := winsB + 1.
			winsA := 0.
			(remB := remB - 1) = 1 ifTrue: [
				self moveItems: items from: nextA - remA + 1 to: dst - remA + 1 count: remA.
				items at: dst - remA put: (buf at: nextB).
				minGallop := mg.
				^ self ].
			headB := buf at: nextB ].
	(winsA bitOr: winsB) < mg ] whileTrue.
	mg := mg + 1.
	[
	mg > 1 ifTrue: [ mg := mg - 1 ].
	curtailDst := dst.
	curtailRemB := remB.
	winsA := remA - (self
		          gallopRight: (buf at: nextB)
		          in: items
		          from: nextA - remA + 1
		          count: remA
		          hint: remA - 1).
	winsA > 0 ifTrue: [
		dst := dst - winsA.
		nextA := nextA - winsA.
		self moveItems: items from: nextA + 1 to: dst + 1 count: winsA.
		(remA := remA - winsA) = 0 ifTrue: [
			self replaceItems: items from: dst - remB + 1 to: dst with: buf startingAt: 1.
			minGallop := mg.
			^ self ] ].
	items at: dst put: (buf at: nextB).
	dst := dst - 1.
	nextB := nextB - 1.
	(remB := remB - 1) = 1 ifTrue: [
		self moveItems: items from: nextA - remA + 1 to: dst - remA + 1 count: remA.
		items at: dst - remA put: (buf at: nextB).
		minGallop := mg.
		^ self ].
	curtailDst := dst.
	curtailRemB := remB.
	winsB := remB - (self
		          gallopLeft: (items at: nextA)
		          in: buf
		          from: 1
		          count: remB
		          hint: remB - 1).
	winsB > 0 ifTrue: [
		dst := dst - winsB.
		nextB := nextB - winsB.
		self replaceItems: items from: dst + 1 to: dst + winsB with: buf startingAt: nextB + 1.
		(remB := remB - winsB) = 1 ifTrue: [
			self moveItems: items from: nextA - remA + 1 to: dst - remA + 1 count: remA.
			items at: dst - remA put: (buf at: nextB).
			minGallop := mg.
			^ self ].
		remB = 0 ifTrue: [
			minGallop := mg.
			^ self ] ].
	items at: dst put: (items at: nextA).
	dst := dst - 1.
	nextA := nextA - 1.
	(remA := remA - 1) = 0 ifTrue: [
		self replaceItems: items from: dst - remB + 1 to: dst with: buf startingAt: 1.
		minGallop := mg.
		^ self ].
	winsA >= 7 or: [ winsB >= 7 ] ] whileTrue.
	mg := mg + 1 ] repeat
]

{ #category : 'private - merging' }
TimSortLLVMBlockSorter >> mergeAt: index in: items [

	| startA sizeA startB sizeB placed buf |
	startA := runStarts at: index.
	sizeA := runLengths at: index.
	startB := runStarts at: index + 1.
	sizeB := runLengths at: index + 1.
	runLengths at: index put: sizeA + sizeB.
	index + 1 < runCount ifTrue: [
		runStarts at: index + 1 put: (runStarts at: index + 2).
		runLengths at: index + 1 put: (runLengths at: index + 2).
		runPowers at: index + 1 put: (runPowers at: index + 2) ].
	runCount := runCount - 1.
	placed := self
		          gallopRight: (items at: startB)
		          in: items
		          from: startA
		          count: sizeA
		          hint: 0.
	startA := startA + placed.
	sizeA := sizeA - placed.
	sizeA = 0 ifTrue: [ ^ self ].
	sizeB := self
		         gallopLeft: (items at: startA + sizeA - 1)
		         in: items
		         from: startB
		         count: sizeB
		         hint: sizeB - 1.
	sizeB = 0 ifTrue: [ ^ self ].
	sizeA <= sizeB
		ifTrue: [
			buf := self ensureArrayBufferCapacity: sizeA.
			self
				mergeLowItems: items
				buffer: buf
				startA: startA
				sizeA: sizeA
				startB: startB
				sizeB: sizeB ]
		ifFalse: [
			buf := self ensureArrayBufferCapacity: sizeB.
			self
				mergeHighItems: items
				buffer: buf
				startA: startA
				sizeA: sizeA
				startB: startB
				sizeB: sizeB ]
]

{ #category : 'sorting' }
TimSortLLVMBlockSorter >> sort: items from: start to: stop with: aSortBlock [

	| total curStart remaining minRun length forced |
	total := stop - start + 1.
	total < 2 ifTrue: [ ^ items ].
	sortBlock := aSortBlock.
	runCount := 0.
	minGallop := 7.
	minRun := self class minimumRunLengthFor: total.
	curStart := start.
	remaining := total.
	[
	length := self countRunIn: items at: curStart limit: remaining.
	length < minRun ifTrue: [
		forced := remaining min: minRun.
		self
			binaryInsertionSort: items
			at: curStart
			count: forced
			sorted: length.
		length := forced ].
	self
		foundNewRunOfLength: length
		first: start
		total: total
		items: items.
	self pushRunStart: curStart length: length.
	curStart := curStart + length.
	(remaining := remaining - length) > 0 ] whileTrue.
	self mergeForceCollapseIn: items.
	sortBlock := nil.
	^ items
]
