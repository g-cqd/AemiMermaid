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

    /// Snaps desired left-edge coordinates of `layer` to non-overlapping integer cells via isotonic PAV.
    private mutating func snapLayer(_ layer: [Int32], desiredLefts: [Double]) {
        guard !layer.isEmpty else { return }
        var offset: [Int32] = [0]
        for index in 1 ..< layer.count {
            offset.append(offset[index - 1] + graph.sizeB[Int(layer[index - 1])] + gap(layer[index - 1], layer[index]))
        }
        var wanted: [Double] = []
        wanted.reserveCapacity(layer.count)
        for index in 0 ..< layer.count {
            wanted.append(desiredLefts[index] - Double(offset[index]))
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

    /// Puts the nodes of one rank where they are nearest their neighbours' centres without touching.
    private mutating func fit(_ rank: Int, towards neighbours: [[Int32]]) {
        let layer = graph.layers[rank]
        let desired = layer.map { node -> Double in
            let near = neighbours[Int(node)]
            let size = Double((graph.sizeB[Int(node)] - 1) / 2)
            guard !near.isEmpty else { return Double(graph.posB[Int(node)]) }
            var sum = 0.0
            for other in near { sum += Double(graph.center(other)) }
            return sum / Double(near.count) - size
        }
        snapLayer(layer, desiredLefts: desired)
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
    /// Marks Brandes–Köpf type-1 conflicts (non-inner segment crossing an inner virtual→virtual segment).
    private func findType1Conflicts() -> Set<UInt64> {
        guard graph.layers.count >= 4 else { return [] }
        let realCount = graph.realCount
        let isVirtual: (Int32) -> Bool = { Int($0) >= realCount }
        var conflicts = Set<UInt64>()
        for r in 1 ..< (graph.layers.count - 2) {
            var k0 = 0
            var l = 0
            let nextLayer = graph.layers[r + 1]
            for (l1, v) in nextLayer.enumerated() {
                let isInnerEnd = isVirtual(v) && graph.upper[Int(v)].count == 1 && isVirtual(graph.upper[Int(v)][0])
                guard l1 == nextLayer.count - 1 || isInnerEnd else { continue }
                let k1 = isInnerEnd ? Int(graph.position[Int(graph.upper[Int(v)][0])]) : graph.layers[r].count - 1
                while l <= l1 {
                    let cur = nextLayer[l]
                    for u in graph.upper[Int(cur)] {
                        let k = Int(graph.position[Int(u)])
                        if k < k0 || k > k1 { conflicts.insert((UInt64(u) << 32) | UInt64(cur)) }
                    }
                    l += 1
                }
                k0 = k1
            }
        }
        return conflicts
    }

    /// Combines the 4 directional Brandes–Köpf layouts by aligning to the narrowest width and averaging the two medians.
    private func balanceBrandesKopfLayouts(_ layouts: [[Double]], leftFlags: [Bool]) -> [Double] {
        let count = graph.count
        var mins = [Double](repeating: 0, count: 4)
        var maxs = [Double](repeating: 0, count: 4)
        var minWidthIdx = 0
        var minWidth = Double.infinity
        for d in 0 ..< 4 {
            var lo = Double.infinity
            var hi = -Double.infinity
            for i in 0 ..< count {
                let halfL = Double((graph.sizeB[i] - 1) / 2)
                let halfR = Double(graph.sizeB[i] - 1) - halfL
                lo = Swift.min(lo, layouts[d][i] - halfL)
                hi = Swift.max(hi, layouts[d][i] + halfR)
            }
            mins[d] = lo
            maxs[d] = hi
            if hi - lo < minWidth {
                minWidth = hi - lo
                minWidthIdx = d
            }
        }
        let targetLo = mins[minWidthIdx]
        let targetHi = maxs[minWidthIdx]
        let shifts = (0 ..< 4).map { d in leftFlags[d] ? (targetLo - mins[d]) : (targetHi - maxs[d]) }
        var balanced = [Double](repeating: 0, count: count)
        for i in 0 ..< count {
            var vals = [
                layouts[0][i] + shifts[0], layouts[1][i] + shifts[1],
                layouts[2][i] + shifts[2], layouts[3][i] + shifts[3]
            ]
            vals.sort()
            balanced[i] = 0.5 * (vals[1] + vals[2])
        }
        return balanced
    }

    /// virtual-to-virtual edge segments (type-1 conflicts), aligns each to the smallest-width bounding box,
    /// takes the average of the two middle coordinates per node, and enforces exact non-overlapping cell gaps.
    private mutating func placeNodesBrandesKopf() {
        let count = graph.count
        guard count > 0, !graph.layers.isEmpty else { return }
        for layer in graph.layers {
            for (i, node) in layer.enumerated() { graph.position[Int(node)] = Int32(i) }
        }
        let type1Conflicts = findType1Conflicts()
        let directions: [(down: Bool, left: Bool)] = [(true, true), (true, false), (false, true), (false, false)]
        let layouts = directions.map { bkSingleDirection(down: $0.down, left: $0.left, conflicts: type1Conflicts) }
        let balancedCenter = balanceBrandesKopfLayouts(layouts, leftFlags: directions.map(\.left))
        for layer in graph.layers {
            let desired = layer.map { node in
                balancedCenter[Int(node)] - Double((graph.sizeB[Int(node)] - 1) / 2)
            }
            snapLayer(layer, desiredLefts: desired)
        }
    }

    /// Brandes–Köpf vertical alignment pass choosing median neighbors respecting monotonicity and type-1 conflicts.
    private func bkVerticalAlign(down: Bool, left: Bool, conflicts: Set<UInt64>) -> [Int] {
        let n = graph.count
        var root = Array(0 ..< n)
        var align = Array(0 ..< n)
        let layerIndices: [Int] = down ? Array(0 ..< graph.layers.count) : Array((0 ..< graph.layers.count).reversed())

        for step in 1 ..< layerIndices.count {
            let layer = graph.layers[layerIndices[step]]
            var limit = left ? -1 : graph.layers[layerIndices[step - 1]].count
            let orderIndices: [Int] = left ? Array(0 ..< layer.count) : Array((0 ..< layer.count).reversed())

            for idx in orderIndices {
                let v = Int(layer[idx])
                let neighbors = (down ? graph.upper[v] : graph.lower[v])
                    .sorted { graph.position[Int($0)] < graph.position[Int($1)] }
                guard !neighbors.isEmpty else { continue }
                let mLo = (neighbors.count - 1) / 2
                let mHi = neighbors.count / 2
                let medians: [Int] =
                    mLo == mHi ? [mLo] : (left ? [mLo, mHi] : [mHi, mLo])

                for m in medians where align[v] == v {
                    let u = Int(neighbors[m])
                    let key = down ? ((UInt64(u) << 32) | UInt64(v)) : ((UInt64(v) << 32) | UInt64(u))
                    let posU = Int(graph.position[u])
                    guard !conflicts.contains(key), left ? (posU > limit) : (posU < limit) else { continue }
                    align[u] = v
                    root[v] = root[u]
                    align[v] = root[v]
                    limit = posU
                }
            }
        }
        return root
    }

    /// Computes one Brandes–Köpf directional alignment + horizontal compaction, returning node center coordinates.
    private func bkSingleDirection(down: Bool, left: Bool, conflicts: Set<UInt64>) -> [Double] {
        let n = graph.count
        let root = bkVerticalAlign(down: down, left: left, conflicts: conflicts)
        var blockOut = [[(to: Int, dist: Double)]](repeating: [], count: n)
        var inDeg = [Int](repeating: 0, count: n)

        for layer in graph.layers where layer.count >= 2 {
            let seq: [Int32] = left ? layer : layer.reversed()
            for i in 0 ..< (seq.count - 1) {
                let a = Int(seq[i])
                let b = Int(seq[i + 1])
                guard root[a] != root[b] else { continue }
                let sep =
                    Double(graph.sizeB[a] + graph.sizeB[b]) * 0.5
                    + Double(gap(left ? seq[i] : seq[i + 1], left ? seq[i + 1] : seq[i]))
                blockOut[root[a]].append((root[b], sep))
                inDeg[root[b]] += 1
            }
        }

        var blockX = [Double](repeating: 0, count: n)
        var queue = (0 ..< n).filter { root[$0] == $0 && inDeg[$0] == 0 }
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            for edge in blockOut[u] {
                blockX[edge.to] = Swift.max(blockX[edge.to], blockX[u] + edge.dist)
                inDeg[edge.to] -= 1
                if inDeg[edge.to] == 0 { queue.append(edge.to) }
            }
        }
        return (0 ..< n).map { left ? blockX[root[$0]] : -blockX[root[$0]] }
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
