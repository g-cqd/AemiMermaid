internal import AemiMermaidScene
internal import AemiMermaidSyntax

extension FlowLayoutRun {
    /// The smallest sum of squares fit of positions `target` to a non-decreasing sequence, by pooling adjacent violators: a stack of blocks, each a sum and a count.
    /// O(n).
    private static func pool(_ target: [Double]) -> [Double] {
        var sums: [Double] = []
        var counts: [Int] = []
        for value in target {
            sums.append(value)
            counts.append(1)
            while sums.count > 1,
                sums[sums.count - 2] / Double(counts[counts.count - 2]) > sums[sums.count - 1]
                    / Double(counts[counts.count - 1])
            {
                let sum = sums.removeLast()
                let count = counts.removeLast()
                sums[sums.count - 1] += sum
                counts[counts.count - 1] += count
            }
        }
        var result: [Double] = []
        result.reserveCapacity(target.count)
        for (sum, count) in zip(sums, counts) {
            result.append(contentsOf: repeatElement(sum / Double(count), count: count))
        }
        return result
    }

    private func gap(_ left: Int32, _ right: Int32) -> Int32 {
        Int32(left >= Int32(graph.realCount) || right >= Int32(graph.realCount) ? 1 : metrics.nodeGap)
    }

    /// Puts the nodes of one rank where they are nearest their neighbours' centres without touching: the fit of `pool` to the wanted positions, less the room each
    /// node's predecessors need.
    private mutating func fit(_ rank: Int, towards neighbours: [[Int32]]) {
        let layer = graph.layers[rank]
        guard !layer.isEmpty else { return }
        var offset: [Int32] = [0]
        for index in 1 ..< layer.count {
            offset.append(offset[index - 1] + graph.sizeB[Int(layer[index - 1])] + gap(layer[index - 1], layer[index]))
        }
        var wanted: [Double] = []
        for (index, node) in layer.enumerated() {
            let near = neighbours[Int(node)]
            let size = Double((graph.sizeB[Int(node)] - 1) / 2)
            let desired: Double
            if near.isEmpty {
                desired = Double(graph.posB[Int(node)])
            } else {
                var sum = 0.0
                for other in near { sum += Double(graph.center(other)) }
                desired = sum / Double(near.count) - size
            }
            wanted.append(desired - Double(offset[index]))
        }
        let fitted = Self.pool(wanted)
        var previousEnd = Int32.min
        for (index, node) in layer.enumerated() {
            var place = Int32(fitted[index].rounded()) + offset[index]
            if index > 0 { place = Swift.max(place, previousEnd + gap(layer[index - 1], node)) }
            graph.posB[Int(node)] = place
            previousEnd = place + graph.sizeB[Int(node)]
        }
    }

    /// Phase 5: horizontal coordinate assignment via Brandes–Köpf (default) or Isotonic PAV.
    mutating func placeNodes() {
        switch options.placement {
            case .brandesKopf: placeNodesBrandesKopf()
            case .isotonicPAV: placeNodesIsotonicPAV()
        }
        fitExtent()
    }

    private mutating func placeNodesIsotonicPAV() {
        for layer in graph.layers {
            var cursor: Int32 = 0
            for (index, node) in layer.enumerated() {
                if index > 0 { cursor += gap(layer[index - 1], node) }
                graph.posB[Int(node)] = cursor
                cursor += graph.sizeB[Int(node)]
            }
        }
        for pass in 0 ..< 8 {
            if pass % 2 == 0 {
                for rank in 1 ..< Swift.max(1, graph.layers.count) { fit(rank, towards: graph.upper) }
            } else {
                for rank in (0 ..< Swift.max(0, graph.layers.count - 1)).reversed() { fit(rank, towards: graph.lower) }
            }
        }
    }

    /// Brandes–Köpf (GD 2001) linear-time horizontal coordinate assignment:
    /// computes 4 biased alignments (top-down/bottom-up × left-to-right/right-to-left) protecting inner
    /// virtual-to-virtual edge segments (type-1 conflicts), aligns each to the smallest-width bounding box,
    /// takes the average of the two middle coordinates per node, and enforces exact non-overlapping cell gaps.
    private mutating func placeNodesBrandesKopf() {
        let count = graph.count
        guard count > 0, !graph.layers.isEmpty else { return }

        // Ensure positions within each layer are current.
        for layer in graph.layers {
            for (i, node) in layer.enumerated() { graph.position[Int(node)] = Int32(i) }
        }

        // Step 1: Mark type-1 conflicts (non-inner segment crossing an inner virtual->virtual segment).
        let realCount = graph.realCount
        let isVirtual: (Int32) -> Bool = { Int($0) >= realCount }
        var type1Conflicts = Set<UInt64>()
        if graph.layers.count >= 4 {
            for r in 1 ..< (graph.layers.count - 2) {
                var k0 = 0
                var l = 0
                let nextLayer = graph.layers[r + 1]
                for (l1, v) in nextLayer.enumerated() {
                    let isInnerEnd: Bool = {
                        guard isVirtual(v), graph.upper[Int(v)].count == 1 else { return false }
                        return isVirtual(graph.upper[Int(v)][0])
                    }()
                    if l1 == nextLayer.count - 1 || isInnerEnd {
                        let k1 =
                            isInnerEnd ? Int(graph.position[Int(graph.upper[Int(v)][0])]) : graph.layers[r].count - 1
                        while l <= l1 {
                            let cur = nextLayer[l]
                            for u in graph.upper[Int(cur)] {
                                let k = Int(graph.position[Int(u)])
                                if k < k0 || k > k1 {
                                    type1Conflicts.insert((UInt64(u) << 32) | UInt64(cur))
                                }
                            }
                            l += 1
                        }
                        k0 = k1
                    }
                }
            }
        }

        // Step 2: Run all 4 directional alignments (down/up × left/right) storing node center coordinates.
        let directions: [(down: Bool, left: Bool)] = [
            (true, true), (true, false), (false, true), (false, false)
        ]
        var layouts: [[Double]] = []
        layouts.reserveCapacity(4)
        var widths: [Double] = []
        var mins: [Double] = []
        var maxs: [Double] = []

        for dir in directions {
            let centers = bkSingleDirection(down: dir.down, left: dir.left, conflicts: type1Conflicts)
            var lo = Double.infinity
            var hi = -Double.infinity
            for i in 0 ..< count {
                let halfL = Double((graph.sizeB[i] - 1) / 2)
                let halfR = Double(graph.sizeB[i] - 1) - halfL
                lo = Swift.min(lo, centers[i] - halfL)
                hi = Swift.max(hi, centers[i] + halfR)
            }
            layouts.append(centers)
            mins.append(lo)
            maxs.append(hi)
            widths.append(hi - lo)
        }

        // Step 3: Align all 4 layouts to the minimum-width layout and average the 2 middle coordinates.
        var minWidthIdx = 0
        for d in 1 ..< 4 where widths[d] < widths[minWidthIdx] { minWidthIdx = d }
        let targetLo = mins[minWidthIdx]
        let targetHi = maxs[minWidthIdx]

        for d in 0 ..< 4 {
            let shift = directions[d].left ? (targetLo - mins[d]) : (targetHi - maxs[d])
            if shift != 0 {
                for i in 0 ..< count { layouts[d][i] += shift }
            }
        }

        var balancedCenter = [Double](repeating: 0, count: count)
        for i in 0 ..< count {
            var vals = [layouts[0][i], layouts[1][i], layouts[2][i], layouts[3][i]]
            vals.sort()
            balancedCenter[i] = 0.5 * (vals[1] + vals[2])
        }

        // Step 4: Snap centers to integer cells and enforce strict non-overlapping layer separation via PAV.
        for layer in graph.layers where !layer.isEmpty {
            var offset: [Int32] = [0]
            for idx in 1 ..< layer.count {
                offset.append(offset[idx - 1] + graph.sizeB[Int(layer[idx - 1])] + gap(layer[idx - 1], layer[idx]))
            }
            var wanted: [Double] = []
            wanted.reserveCapacity(layer.count)
            for (idx, node) in layer.enumerated() {
                let half = Double((graph.sizeB[Int(node)] - 1) / 2)
                wanted.append((balancedCenter[Int(node)] - half) - Double(offset[idx]))
            }
            let fitted = Self.pool(wanted)
            var previousEnd = Int32.min
            for (idx, node) in layer.enumerated() {
                var place = Int32(fitted[idx].rounded()) + offset[idx]
                if idx > 0 { place = Swift.max(place, previousEnd + gap(layer[idx - 1], node)) }
                graph.posB[Int(node)] = place
                previousEnd = place + graph.sizeB[Int(node)]
            }
        }
    }

    /// Computes one Brandes–Köpf directional alignment + horizontal compaction, returning node center coordinates.
    private func bkSingleDirection(
        down: Bool,
        left: Bool,
        conflicts: Set<UInt64>
    ) -> [Double] {
        let n = graph.count
        var root = Array(0 ..< n)
        var align = Array(0 ..< n)

        let layerIndices: [Int] =
            down
            ? Array(0 ..< graph.layers.count)
            : Array((0 ..< graph.layers.count).reversed())

        // Vertical alignment (choose median neighbor respecting monotonicity and type-1 conflicts).
        for step in 1 ..< layerIndices.count {
            let r = layerIndices[step]
            let layer = graph.layers[r]
            let prevCount = graph.layers[layerIndices[step - 1]].count
            var limit = left ? -1 : prevCount
            let orderIndices: [Int] =
                left
                ? Array(0 ..< layer.count)
                : Array((0 ..< layer.count).reversed())

            for idx in orderIndices {
                let v = Int(layer[idx])
                let neighbors = (down ? graph.upper[v] : graph.lower[v])
                    .sorted { graph.position[Int($0)] < graph.position[Int($1)] }
                let d = neighbors.count
                guard d > 0 else { continue }
                let mLo = (d - 1) / 2
                let mHi = d / 2
                let medians: [Int] =
                    left
                    ? (mLo == mHi ? [mLo] : [mLo, mHi])
                    : (mLo == mHi ? [mHi] : [mHi, mLo])

                for m in medians {
                    guard align[v] == v else { break }
                    let u = Int(neighbors[m])
                    let key = down ? ((UInt64(u) << 32) | UInt64(v)) : ((UInt64(v) << 32) | UInt64(u))
                    guard !conflicts.contains(key) else { continue }
                    let posU = Int(graph.position[u])
                    let ok = left ? (posU > limit) : (posU < limit)
                    if ok {
                        align[u] = v
                        root[v] = root[u]
                        align[v] = root[v]
                        limit = posU
                    }
                }
            }
        }

        // Horizontal compaction using block-graph longest paths (topological propagation over blocks).
        // Each block is identified by its root `r = root[v]`; within each layer, adjacent nodes `(a, b)` in
        // sweep order constrain `center(root[b]) >= center(root[a]) + requiredCenterDist(a, b)`.
        var blockRoots: [Int] = []
        var isRoot = [Bool](repeating: false, count: n)
        for v in 0 ..< n where root[v] == v {
            isRoot[v] = true
            blockRoots.append(v)
        }

        // Build DAG edges between block roots: `predBlock -> succBlock` with minimum separation distance.
        var blockOut = [[(to: Int, dist: Double)]](repeating: [], count: n)
        var inDeg = [Int](repeating: 0, count: n)

        for layer in graph.layers where layer.count >= 2 {
            let seq: [Int32] = left ? layer : layer.reversed()
            for i in 0 ..< (seq.count - 1) {
                let a = Int(seq[i])
                let b = Int(seq[i + 1])
                let ra = root[a]
                let rb = root[b]
                if ra == rb { continue }
                let halfA = Double(graph.sizeB[a]) * 0.5
                let halfB = Double(graph.sizeB[b]) * 0.5
                let sep = halfA + halfB + Double(gap(left ? seq[i] : seq[i + 1], left ? seq[i + 1] : seq[i]))
                blockOut[ra].append((rb, sep))
                inDeg[rb] += 1
            }
        }

        // Kahn topological relaxation for block positions.
        var blockX = [Double](repeating: 0, count: n)
        var queue = blockRoots.filter { inDeg[$0] == 0 }
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            for edge in blockOut[u] {
                let cand = blockX[u] + edge.dist
                if cand > blockX[edge.to] { blockX[edge.to] = cand }
                inDeg[edge.to] -= 1
                if inDeg[edge.to] == 0 { queue.append(edge.to) }
            }
        }

        var centers = [Double](repeating: 0, count: n)
        for v in 0 ..< n {
            let x = blockX[root[v]]
            centers[v] = left ? x : -x
        }
        return centers
    }

    /// Moves every node so the leftmost is at 0 along the order axis, and sets how far the chart reaches.
    mutating func fitExtent() {
        let low = graph.posB.min() ?? 0
        for node in 0 ..< graph.count { graph.posB[node] -= low }
        var high: Int32 = 0
        for node in 0 ..< graph.count { high = Swift.max(high, graph.posB[node] + graph.sizeB[node]) }
        // A node that points at itself loops out beside its far side, which may be the last node's.
        extent.b = high + (graph.chains.contains { $0.count >= 2 && $0[0] == $0[$0.count - 1] } ? 2 : 0)
    }
}
