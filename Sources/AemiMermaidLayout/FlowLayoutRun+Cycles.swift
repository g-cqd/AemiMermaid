internal import AemiMermaidSyntax

extension FlowLayoutRun {
    /// Phase 1: breaks directed cycles via either Eades–Lin–Smyth Greedy-FAS (default) or DFS back-edge reversal.
    mutating func breakCycles() {
        switch options.cycleBreaking {
            case .greedyFAS: breakCyclesGreedyFAS()
            case .dfs: breakCyclesDFS()
        }
    }

    /// State for O(V + E) bucketed Eades–Lin–Smyth Greedy FAS.
    private struct GreedyFASState {
        let outAdj: [[Int]]
        let inAdj: [[Int]]
        let offset: Int
        var outDeg: [Int]
        var inDeg: [Int]
        var alive: [Bool]
        var remaining: Int
        var sources: [Int] = []
        var sinks: [Int] = []
        var buckets: [[Int]]
        var maxBucket = 0

        init(nodeCount n: Int, edges: [FlowEdge]) {
            var oAdj = [[Int]](repeating: [], count: n)
            var iAdj = [[Int]](repeating: [], count: n)
            var oDeg = [Int](repeating: 0, count: n)
            var iDeg = [Int](repeating: 0, count: n)
            for edge in edges where edge.from != edge.to {
                let u = Int(edge.from)
                let v = Int(edge.to)
                oAdj[u].append(v)
                iAdj[v].append(u)
                oDeg[u] += 1
                iDeg[v] += 1
            }
            self.outAdj = oAdj
            self.inAdj = iAdj
            self.outDeg = oDeg
            self.inDeg = iDeg
            self.alive = [Bool](repeating: true, count: n)
            self.remaining = n
            let maxDeg = Swift.max(oDeg.max() ?? 0, iDeg.max() ?? 0)
            self.offset = maxDeg
            self.buckets = [[Int]](repeating: [], count: 2 * maxDeg + 1)
            for u in stride(from: n - 1, through: 0, by: -1) {
                if oDeg[u] == 0 {
                    sinks.append(u)
                } else if iDeg[u] == 0 {
                    sources.append(u)
                } else {
                    pushBucket(u)
                }
            }
        }

        mutating func pushBucket(_ node: Int) {
            let b = outDeg[node] - inDeg[node] + offset
            buckets[b].append(node)
            if b > maxBucket { maxBucket = b }
        }

        mutating func remove(_ u: Int) {
            alive[u] = false
            remaining -= 1
            for v in outAdj[u] where alive[v] {
                inDeg[v] -= 1
                if inDeg[v] == 0, outDeg[v] > 0 { sources.append(v) } else if outDeg[v] > 0 { pushBucket(v) }
            }
            for p in inAdj[u] where alive[p] {
                outDeg[p] -= 1
                if outDeg[p] == 0 { sinks.append(p) } else if inDeg[p] > 0 { pushBucket(p) }
            }
        }

        mutating func popHighestDelta() -> Int? {
            while maxBucket >= 0 {
                while let u = buckets[maxBucket].popLast() {
                    if alive[u], outDeg[u] > 0, inDeg[u] > 0, outDeg[u] - inDeg[u] + offset == maxBucket {
                        return u
                    }
                }
                maxBucket -= 1
            }
            return alive.firstIndex(of: true)
        }
    }

    /// Eades–Lin–Smyth (1993) linear-time Greedy Feedback Arc Set: iteratively peels sources into `left`,
    /// sinks into `right`, and removes the node maximizing `outDeg - inDeg` into `left`. Any edge pointing
    /// backward in the resulting linear ordering `left + right.reversed()` is reversed.
    ///
    /// Guarantees `<= |E|/2 - |V|/6` reversed edges (and reverses 0 edges on any DAG).
    private mutating func breakCyclesGreedyFAS() {
        let n = diagram.nodes.count
        let edges = diagram.edges
        graph.reversed = [Bool](repeating: false, count: edges.count)
        guard n > 1, !edges.isEmpty else { return }

        var state = GreedyFASState(nodeCount: n, edges: edges)
        var leftOrder: [Int] = []
        var rightOrder: [Int] = []
        leftOrder.reserveCapacity(n)
        rightOrder.reserveCapacity(n)

        while state.remaining > 0 {
            while let s = state.sinks.popLast() {
                guard state.alive[s] else { continue }
                rightOrder.append(s)
                state.remove(s)
            }
            while let s = state.sources.popLast() {
                guard state.alive[s] else { continue }
                if state.outDeg[s] == 0 { rightOrder.append(s) } else { leftOrder.append(s) }
                state.remove(s)
            }
            guard state.remaining > 0, let picked = state.popHighestDelta() else { break }
            leftOrder.append(picked)
            state.remove(picked)
        }

        var orderPos = [Int](repeating: 0, count: n)
        for (pos, u) in (leftOrder + rightOrder.reversed()).enumerated() { orderPos[u] = pos }
        for (index, edge) in edges.enumerated() where edge.from != edge.to {
            if orderPos[Int(edge.from)] > orderPos[Int(edge.to)] { graph.reversed[index] = true }
        }
    }

    /// Classic DFS back-edge reversal. O(nodes + edges).
    private mutating func breakCyclesDFS() {
        let nodeCount = diagram.nodes.count
        let edges = diagram.edges
        graph.reversed = [Bool](repeating: false, count: edges.count)
        var start = [Int](repeating: 0, count: nodeCount + 1)
        for edge in edges where edge.from != edge.to { start[Int(edge.from) + 1] += 1 }
        for node in 0 ..< nodeCount { start[node + 1] += start[node] }
        var fill = start
        var out = [Int32](repeating: 0, count: start[nodeCount])
        for (index, edge) in edges.enumerated() where edge.from != edge.to {
            out[fill[Int(edge.from)]] = Int32(index)
            fill[Int(edge.from)] += 1
        }
        var color = [UInt8](repeating: 0, count: nodeCount)
        var next = start
        var stack: [Int32] = []
        for root in 0 ..< nodeCount where color[root] == 0 {
            color[root] = 1
            stack.append(Int32(root))
            while let node = stack.last {
                let u = Int(node)
                if next[u] < start[u + 1] {
                    let edge = Int(out[next[u]])
                    next[u] += 1
                    let v = Int(edges[edge].to)
                    if color[v] == 1 {
                        graph.reversed[edge] = true
                    } else if color[v] == 0 {
                        color[v] = 1
                        stack.append(Int32(v))
                    }
                } else {
                    color[u] = 2
                    stack.removeLast()
                }
            }
        }
    }
}
