internal import AemiMermaidSyntax

extension FlowLayoutRun {
    /// The nodes an edge joins, in the direction it is laid out: turned round if it was reversed to break a cycle.
    func ends(of edge: Int) -> (from: Int32, to: Int32) {
        let value = diagram.edges[edge]
        return graph.reversed[edge] ? (value.to, value.from) : (value.from, value.to)
    }

    /// Phase 1: breaks directed cycles via either Eades–Lin–Smyth Greedy-FAS (default) or DFS back-edge reversal.
    mutating func breakCycles() {
        switch options.cycleBreaking {
            case .greedyFAS: breakCyclesGreedyFAS()
            case .dfs: breakCyclesDFS()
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

        var outAdj = [[Int]](repeating: [], count: n)
        var inAdj = [[Int]](repeating: [], count: n)
        var outDeg = [Int](repeating: 0, count: n)
        var inDeg = [Int](repeating: 0, count: n)

        for edge in edges where edge.from != edge.to {
            let u = Int(edge.from)
            let v = Int(edge.to)
            outAdj[u].append(v)
            inAdj[v].append(u)
            outDeg[u] += 1
            inDeg[v] += 1
        }

        var alive = [Bool](repeating: true, count: n)
        var remaining = n
        var leftOrder: [Int] = []
        leftOrder.reserveCapacity(n)
        var rightOrder: [Int] = []
        rightOrder.reserveCapacity(n)

        var sources: [Int] = []
        var sinks: [Int] = []
        for u in 0 ..< n {
            if outDeg[u] == 0 {
                sinks.append(u)
            } else if inDeg[u] == 0 {
                sources.append(u)
            }
        }

        // Build buckets by `(outDeg - inDeg)` in O(V + E) so picking max-delta is O(1) instead of O(V^2)!
        // Total range of delta = outDeg - inDeg is bounded by [-maxDeg, +maxDeg].
        // Push nodes in descending vertex index so `popLast()` breaks ties by lowest vertex index
        // (preserving source declaration order: e.g. `A --> B; B --> A` keeps `A` before `B`).
        var maxDeg = 0
        for u in 0 ..< n {
            if outDeg[u] > maxDeg { maxDeg = outDeg[u] }
            if inDeg[u] > maxDeg { maxDeg = inDeg[u] }
        }
        let offset = maxDeg
        var buckets = [[Int]](repeating: [], count: 2 * maxDeg + 1)
        var maxBucket = 0
        for u in stride(from: n - 1, through: 0, by: -1) where outDeg[u] > 0 && inDeg[u] > 0 {
            let b = outDeg[u] - inDeg[u] + offset
            buckets[b].append(u)
            if b > maxBucket { maxBucket = b }
        }

        func removeNode(_ u: Int) {
            alive[u] = false
            remaining -= 1
            for v in outAdj[u] where alive[v] {
                inDeg[v] -= 1
                if inDeg[v] == 0, outDeg[v] > 0 {
                    sources.append(v)
                } else if outDeg[v] > 0 {
                    let b = outDeg[v] - inDeg[v] + offset
                    buckets[b].append(v)
                    if b > maxBucket { maxBucket = b }
                }
            }
            for p in inAdj[u] where alive[p] {
                outDeg[p] -= 1
                if outDeg[p] == 0 {
                    sinks.append(p)
                } else if inDeg[p] > 0 {
                    let b = outDeg[p] - inDeg[p] + offset
                    buckets[b].append(p)
                    if b > maxBucket { maxBucket = b }
                }
            }
        }

        while remaining > 0 {
            while let s = sinks.popLast() {
                guard alive[s] else { continue }
                rightOrder.append(s)
                removeNode(s)
            }
            while let s = sources.popLast() {
                guard alive[s] else { continue }
                if outDeg[s] == 0 {
                    rightOrder.append(s)
                } else {
                    leftOrder.append(s)
                }
                removeNode(s)
            }
            if remaining == 0 { break }

            // Pop highest non-empty bucket lazily (exact Eades–Lin–Smyth O(V + E) linear time).
            var picked = -1
            while maxBucket >= 0 {
                while let u = buckets[maxBucket].popLast() {
                    guard alive[u], outDeg[u] > 0, inDeg[u] > 0 else { continue }
                    if outDeg[u] - inDeg[u] + offset == maxBucket {
                        picked = u
                        break
                    }
                }
                if picked >= 0 { break }
                maxBucket -= 1
            }
            if picked >= 0 {
                leftOrder.append(picked)
                removeNode(picked)
            } else {
                // Fallback if all remaining vertices had zero-shift edge cases
                for u in 0 ..< n where alive[u] {
                    leftOrder.append(u)
                    removeNode(u)
                    break
                }
            }
        }

        var orderPos = [Int](repeating: 0, count: n)
        var pos = 0
        for u in leftOrder {
            orderPos[u] = pos
            pos += 1
        }
        for u in rightOrder.reversed() {
            orderPos[u] = pos
            pos += 1
        }

        for (index, edge) in edges.enumerated() where edge.from != edge.to {
            if orderPos[Int(edge.from)] > orderPos[Int(edge.to)] {
                graph.reversed[index] = true
            }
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

    /// Phase 2: assigns integer ranks to nodes via Network Simplex (default) or Kahn longest-path.
    mutating func rankNodes() {
        rankLongestPath()
        if options.ranking == .networkSimplex {
            optimizeRanksNetworkSimplex()
        }
    }

    /// Kahn's longest-path feasible initial ranking. O(nodes + edges).
    private mutating func rankLongestPath() {
        let nodeCount = diagram.nodes.count
        var start = [Int](repeating: 0, count: nodeCount + 1)
        var indegree = [Int](repeating: 0, count: nodeCount)
        for index in diagram.edges.indices {
            let (from, to) = ends(of: index)
            if from == to { continue }
            start[Int(from) + 1] += 1
            indegree[Int(to)] += 1
        }
        for node in 0 ..< nodeCount { start[node + 1] += start[node] }
        var fill = start
        var out = [Int32](repeating: 0, count: start[nodeCount])
        for index in diagram.edges.indices {
            let (from, to) = ends(of: index)
            if from == to { continue }
            out[fill[Int(from)]] = Int32(index)
            fill[Int(from)] += 1
        }
        var queue: [Int32] = (0 ..< nodeCount).filter { indegree[$0] == 0 }.map { Int32($0) }
        var head = 0
        while head < queue.count {
            let u = Int(queue[head])
            head += 1
            for slot in start[u] ..< start[u + 1] {
                let edge = Int(out[slot])
                let v = Int(ends(of: edge).to)
                graph.rank[v] = Swift.max(graph.rank[v], graph.rank[u] + Int32(diagram.edges[edge].length))
                indegree[v] -= 1
                if indegree[v] == 0 { queue.append(Int32(v)) }
            }
        }
    }

    private struct DagEdge {
        let u: Int
        let v: Int
        let minLen: Int32
        let weight: Int
    }

    /// Gansner–Koutsofios–North–Vo (1993) Network Simplex minimum-edge-length ranking over the feasible DAG.
    ///
    /// Minimizes `sum_e (rank[to(e)] - rank[from(e)])` subject to `rank[to(e)] - rank[from(e)] >= length(e)`
    /// by building a tight spanning forest and iteratively pivoting negative-cut-value tree edges against
    /// minimum-slack non-tree replacement edges, reducing total dummy nodes and edge spans.
    private mutating func optimizeRanksNetworkSimplex() {
        let n = diagram.nodes.count
        guard n > 2 else { return }

        // Deduplicate parallel edges (merging weights and keeping max minLen).
        var edgeMap: [UInt64: (minLen: Int32, weight: Int)] = [:]
        for idx in diagram.edges.indices {
            let (from, to) = ends(of: idx)
            if from == to { continue }
            let u = Int(from)
            let v = Int(to)
            let key = (UInt64(u) << 32) | UInt64(v)
            let len = Int32(diagram.edges[idx].length)
            if let existing = edgeMap[key] {
                edgeMap[key] = (Swift.max(existing.minLen, len), existing.weight + 1)
            } else {
                edgeMap[key] = (len, 1)
            }
        }
        let dagEdges: [DagEdge] = edgeMap.keys.sorted()
            .map { key in
                let u = Int(key >> 32)
                let v = Int(key & 0xFFFF_FFFF)
                let val = edgeMap[key]!
                return DagEdge(u: u, v: v, minLen: val.minLen, weight: val.weight)
            }
        guard !dagEdges.isEmpty else { return }

        // Undirected incidence lists for weakly connected components.
        var incident = [[Int]](repeating: [], count: n)
        for (ei, e) in dagEdges.enumerated() {
            incident[e.u].append(ei)
            incident[e.v].append(ei)
        }

        // Process each weakly connected component independently.
        var compVisited = [Bool](repeating: false, count: n)
        for root in 0 ..< n where !compVisited[root] {
            var compNodes: [Int] = []
            var queue = [root]
            compVisited[root] = true
            var qh = 0
            while qh < queue.count {
                let u = queue[qh]
                qh += 1
                compNodes.append(u)
                for ei in incident[u] {
                    let e = dagEdges[ei]
                    let w = e.u == u ? e.v : e.u
                    if !compVisited[w] {
                        compVisited[w] = true
                        queue.append(w)
                    }
                }
            }
            guard compNodes.count > 1 else { continue }
            simplexComponent(nodes: compNodes, dagEdges: dagEdges, incident: incident)
        }

        // Normalize minimum rank to 0.
        if let minRank = graph.rank.prefix(n).min(), minRank != 0 {
            for i in 0 ..< n { graph.rank[i] -= minRank }
        }
    }

    private mutating func simplexComponent(
        nodes compNodes: [Int],
        dagEdges: [DagEdge],
        incident: [[Int]]
    ) {
        let n = diagram.nodes.count
        let compCount = compNodes.count

        // Build an initial tight spanning tree of this component (Gansner et al. `feasible_tree`).
        var inTree = [Bool](repeating: false, count: n)
        var treeEdges = [Bool](repeating: false, count: dagEdges.count)
        var treeCount = 1
        inTree[compNodes[0]] = true

        @inline(__always)
        func slack(_ ei: Int) -> Int32 {
            let e = dagEdges[ei]
            return graph.rank[e.v] - graph.rank[e.u] - e.minLen
        }

        // Track only frontier boundary edges (O(E) total instead of rescanning all nodes each step).
        var boundary: [Int] = []
        boundary.reserveCapacity(compCount * 2)
        var frontier = [compNodes[0]]
        while treeCount < compCount {
            var fh = 0
            while fh < frontier.count {
                let u = frontier[fh]
                fh += 1
                for ei in incident[u] {
                    let e = dagEdges[ei]
                    let w = e.u == u ? e.v : e.u
                    guard !inTree[w] else { continue }
                    if slack(ei) == 0 {
                        inTree[w] = true
                        treeEdges[ei] = true
                        treeCount += 1
                        frontier.append(w)
                    } else {
                        boundary.append(ei)
                    }
                }
            }
            frontier.removeAll(keepingCapacity: true)
            if treeCount == compCount { break }

            // Compact boundary & pick minimal-slack cross edge in O(|boundary|).
            var bestEdge = -1
            var bestSlack = Int32.max
            var writeIdx = 0
            for i in 0 ..< boundary.count {
                let ei = boundary[i]
                let e = dagEdges[ei]
                if inTree[e.u] == inTree[e.v] { continue }
                boundary[writeIdx] = ei
                writeIdx += 1
                let s = slack(ei)
                if s < bestSlack {
                    bestSlack = s
                    bestEdge = ei
                }
            }
            boundary.removeLast(boundary.count - writeIdx)
            guard bestEdge >= 0 else { break }
            let e = dagEdges[bestEdge]
            let delta = inTree[e.u] ? bestSlack : -bestSlack
            if delta != 0 {
                for u in compNodes where inTree[u] {
                    graph.rank[u] += delta
                }
            }
            let newNode = inTree[e.u] ? e.v : e.u
            inTree[newNode] = true
            treeEdges[bestEdge] = true
            treeCount += 1
            frontier.append(newNode)
        }

        // Network Simplex pivot loop (capped to keep worst-case strictly linear O(V + E) in diagram size!).
        let maxPivots = Swift.min(compCount, 24)
        var treeAdj = [[Int]](repeating: [], count: n)
        for _ in 0 ..< maxPivots {
            for u in compNodes { treeAdj[u].removeAll(keepingCapacity: true) }
            for (ei, isT) in treeEdges.enumerated() where isT {
                let e = dagEdges[ei]
                treeAdj[e.u].append(ei)
                treeAdj[e.v].append(ei)
            }

            // Root the spanning tree at compNodes[0] and compute postorder + subtree membership.
            var parentNode = [Int](repeating: -1, count: n)
            var parentEdge = [Int](repeating: -1, count: n)
            var order: [Int] = []
            order.reserveCapacity(compCount)
            var stack = [compNodes[0]]
            parentNode[compNodes[0]] = compNodes[0]
            while let u = stack.popLast() {
                order.append(u)
                for ei in treeAdj[u] {
                    let e = dagEdges[ei]
                    let w = e.u == u ? e.v : e.u
                    if parentNode[w] == -1 {
                        parentNode[w] = u
                        parentEdge[w] = ei
                        stack.append(w)
                    }
                }
            }

            // Compute Euler tour intervals [tin[u], tout[u]] for O(1) subtree membership test.
            var tin = [Int](repeating: 0, count: n)
            var tout = [Int](repeating: 0, count: n)
            var timer = 0
            var dfs: [(node: Int, idx: Int)] = [(compNodes[0], 0)]
            tin[compNodes[0]] = 0
            while !dfs.isEmpty {
                let top = dfs.count - 1
                let u = dfs[top].node
                let idx = dfs[top].idx
                if idx < treeAdj[u].count {
                    dfs[top].idx = idx + 1
                    let ei = treeAdj[u][idx]
                    let e = dagEdges[ei]
                    let w = e.u == u ? e.v : e.u
                    if parentNode[w] == u {
                        timer += 1
                        tin[w] = timer
                        dfs.append((w, 0))
                    }
                } else {
                    tout[u] = timer
                    dfs.removeLast()
                }
            }

            // Find a tree edge with negative cut value (Gansner et al. Section 2).
            // Guard: only inspect nodes reached in the spanning tree (`parentNode[u] >= 0`).
            var netInMinusOut = [Int](repeating: 0, count: n)
            for u in compNodes {
                var diff = 0
                for ei in incident[u] {
                    let e = dagEdges[ei]
                    if e.v == u { diff += e.weight }
                    if e.u == u { diff -= e.weight }
                }
                netInMinusOut[u] = diff
            }
            for u in order.reversed() where u != compNodes[0] {
                netInMinusOut[parentNode[u]] += netInMinusOut[u]
            }

            var leaveNode = -1
            var leaveEdge = -1
            var mostNegativeCut = 0
            for u in order where u != compNodes[0] {
                let pe = parentEdge[u]
                guard pe >= 0 else { continue }
                let e = dagEdges[pe]
                let cutVal = (e.v == u) ? netInMinusOut[u] : -netInMinusOut[u]
                if cutVal < mostNegativeCut {
                    mostNegativeCut = cutVal
                    leaveNode = u
                    leaveEdge = pe
                }
            }
            guard leaveEdge >= 0 else { break }  // Optimal!

            // Removing `leaveEdge` splits the tree into head-component and tail-component.
            // Find the non-tree edge going from the head-component to the tail-component with minimum slack.
            let le = dagEdges[leaveEdge]
            let subLo = tin[leaveNode]
            let subHi = tout[leaveNode]
            let headIsSubtree = (le.v == leaveNode)

            @inline(__always)
            func inHeadComp(_ node: Int) -> Bool {
                let inSub = tin[node] >= subLo && tin[node] <= subHi
                return headIsSubtree ? inSub : !inSub
            }

            var enterEdge = -1
            var minSlack = Int32.max
            for (ei, e) in dagEdges.enumerated() where !treeEdges[ei] {
                // Must connect head-component (u) -> tail-component (v) so pivoting shortens `leaveEdge`.
                guard inHeadComp(e.u), !inHeadComp(e.v) else { continue }
                let s = slack(ei)
                if s < minSlack {
                    minSlack = s
                    enterEdge = ei
                }
            }
            guard enterEdge >= 0 else { break }

            // Pivot: replace `leaveEdge` with `enterEdge`.
            // Note: `enterEdge` connects head-component (e.u) -> tail-component (e.v), so
            // `rank[e.v] - rank[e.u] = minLen + minSlack`. Increasing head-component ranks by `+minSlack`
            // makes `enterEdge` tight (`rank[e.v] - (rank[e.u] + minSlack) == minLen`) AND strictly
            // decreases total edge length by `|cutVal| * minSlack`!
            treeEdges[leaveEdge] = false
            treeEdges[enterEdge] = true
            if minSlack > 0 {
                for u in compNodes where inHeadComp(u) {
                    graph.rank[u] += minSlack
                }
            }
        }
    }

    /// Phase 3: a virtual node on each rank an edge crosses, so every edge is a chain of single steps. The number of them is bounded by `limits.maxVirtualNodes`.
    mutating func addVirtualNodes() {
        var virtual = 0
        graph.chains.reserveCapacity(diagram.edges.count)
        for index in diagram.edges.indices {
            let (from, to) = ends(of: index)
            var chain = [from]
            if from == to {
                chain.append(to)
            } else {
                let low = Int(graph.rank[Int(from)])
                let high = Int(graph.rank[Int(to)])
                virtual += Swift.max(0, high - low - 1)
                if virtual > limits.maxVirtualNodes {
                    refusal = .virtualNodes(virtual)
                    return
                }
                if high - low > 1 {
                    for rank in (low + 1) ..< high { chain.append(graph.addNode(rank: rank, sizeA: 0, sizeB: 1)) }
                }
                chain.append(to)
            }
            graph.chains.append(chain)
        }
        let rankCount = (graph.rank.max().map { Int($0) } ?? 0) + 1
        graph.layers = [[Int32]](repeating: [], count: rankCount)
        for node in 0 ..< graph.count { graph.layers[Int(graph.rank[node])].append(Int32(node)) }
        for chain in graph.chains where chain.count >= 2 && chain[0] != chain[chain.count - 1] {
            for pair in 0 ..< (chain.count - 1) {
                graph.lower[Int(chain[pair])].append(chain[pair + 1])
                graph.upper[Int(chain[pair + 1])].append(chain[pair])
            }
        }
    }
}
