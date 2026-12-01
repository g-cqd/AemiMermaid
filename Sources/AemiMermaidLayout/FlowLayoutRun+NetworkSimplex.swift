internal import AemiMermaidSyntax

extension FlowLayoutRun {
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
    mutating func optimizeRanksNetworkSimplex() {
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
        let dagEdges: [DagEdge] = edgeMap.sorted { $0.key < $1.key }
            .map { entry in
                DagEdge(
                    u: Int(entry.key >> 32),
                    v: Int(entry.key & 0xFFFF_FFFF),
                    minLen: entry.value.minLen,
                    weight: entry.value.weight
                )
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
        var treeEdges = buildTightSpanningTree(
            compNodes: compNodes,
            dagEdges: dagEdges,
            incident: incident,
            nodeCount: n
        )
        let maxPivots = Swift.min(compNodes.count, 24)
        var treeAdj = [[Int]](repeating: [], count: n)
        for _ in 0 ..< maxPivots {
            guard
                simplexPivot(
                    compNodes: compNodes,
                    dagEdges: dagEdges,
                    incident: incident,
                    treeEdges: &treeEdges,
                    treeAdj: &treeAdj
                )
            else { break }
        }
    }

    private mutating func buildTightSpanningTree(
        compNodes: [Int],
        dagEdges: [DagEdge],
        incident: [[Int]],
        nodeCount n: Int
    ) -> [Bool] {
        var inTree = [Bool](repeating: false, count: n)
        var treeEdges = [Bool](repeating: false, count: dagEdges.count)
        var treeCount = 1
        inTree[compNodes[0]] = true

        var boundary: [Int] = []
        boundary.reserveCapacity(compNodes.count * 2)
        var frontier = [compNodes[0]]

        while treeCount < compNodes.count {
            var fh = 0
            while fh < frontier.count {
                let u = frontier[fh]
                fh += 1
                for ei in incident[u] {
                    let e = dagEdges[ei]
                    let w = e.u == u ? e.v : e.u
                    guard !inTree[w] else { continue }
                    if graph.rank[e.v] - graph.rank[e.u] - e.minLen == 0 {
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
            if treeCount == compNodes.count { break }
            guard
                let (bestEdge, bestSlack) = pickMinSlackBoundaryEdge(
                    boundary: &boundary,
                    dagEdges: dagEdges,
                    inTree: inTree
                )
            else { break }
            let e = dagEdges[bestEdge]
            let delta = inTree[e.u] ? bestSlack : -bestSlack
            if delta != 0 {
                for u in compNodes where inTree[u] { graph.rank[u] += delta }
            }
            let newNode = inTree[e.u] ? e.v : e.u
            inTree[newNode] = true
            treeEdges[bestEdge] = true
            treeCount += 1
            frontier.append(newNode)
        }
        return treeEdges
    }

    private func pickMinSlackBoundaryEdge(
        boundary: inout [Int],
        dagEdges: [DagEdge],
        inTree: [Bool]
    ) -> (edge: Int, slack: Int32)? {
        var bestEdge = -1
        var bestSlack = Int32.max
        var writeIdx = 0
        for i in 0 ..< boundary.count {
            let ei = boundary[i]
            let e = dagEdges[ei]
            if inTree[e.u] == inTree[e.v] { continue }
            boundary[writeIdx] = ei
            writeIdx += 1
            let s = graph.rank[e.v] - graph.rank[e.u] - e.minLen
            if s < bestSlack {
                bestSlack = s
                bestEdge = ei
            }
        }
        boundary.removeLast(boundary.count - writeIdx)
        return bestEdge >= 0 ? (bestEdge, bestSlack) : nil
    }

    private struct SpanningTreeTopology {
        let order: [Int]
        let parentNode: [Int]
        let parentEdge: [Int]
        let tin: [Int]
        let tout: [Int]
    }

    private func buildTreeTopology(
        root: Int,
        compCount: Int,
        nodeCount n: Int,
        dagEdges: [DagEdge],
        treeAdj: [[Int]]
    ) -> SpanningTreeTopology {
        var parentNode = [Int](repeating: -1, count: n)
        var parentEdge = [Int](repeating: -1, count: n)
        var order: [Int] = []
        order.reserveCapacity(compCount)
        var stack = [root]
        parentNode[root] = root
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

        var tin = [Int](repeating: 0, count: n)
        var tout = [Int](repeating: 0, count: n)
        var timer = 0
        var dfs: [(node: Int, idx: Int)] = [(root, 0)]
        while !dfs.isEmpty {
            let top = dfs.count - 1
            let u = dfs[top].node
            let idx = dfs[top].idx
            if idx < treeAdj[u].count {
                dfs[top].idx = idx + 1
                let e = dagEdges[treeAdj[u][idx]]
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
        return SpanningTreeTopology(
            order: order,
            parentNode: parentNode,
            parentEdge: parentEdge,
            tin: tin,
            tout: tout
        )
    }

    private func findLeaveEdge(
        compNodes: [Int],
        dagEdges: [DagEdge],
        incident: [[Int]],
        topology: SpanningTreeTopology
    ) -> (node: Int, edge: Int)? {
        let root = compNodes[0]
        var netInMinusOut = [Int](repeating: 0, count: diagram.nodes.count)
        for u in compNodes {
            var diff = 0
            for ei in incident[u] {
                let e = dagEdges[ei]
                if e.v == u { diff += e.weight }
                if e.u == u { diff -= e.weight }
            }
            netInMinusOut[u] = diff
        }
        for u in topology.order.reversed() where u != root {
            netInMinusOut[topology.parentNode[u]] += netInMinusOut[u]
        }

        var leaveNode = -1
        var leaveEdge = -1
        var mostNegativeCut = 0
        for u in topology.order where u != root {
            let pe = topology.parentEdge[u]
            guard pe >= 0 else { continue }
            let cutVal = (dagEdges[pe].v == u) ? netInMinusOut[u] : -netInMinusOut[u]
            if cutVal < mostNegativeCut {
                mostNegativeCut = cutVal
                leaveNode = u
                leaveEdge = pe
            }
        }
        return leaveEdge >= 0 ? (leaveNode, leaveEdge) : nil
    }

    private mutating func simplexPivot(
        compNodes: [Int],
        dagEdges: [DagEdge],
        incident: [[Int]],
        treeEdges: inout [Bool],
        treeAdj: inout [[Int]]
    ) -> Bool {
        for u in compNodes { treeAdj[u].removeAll(keepingCapacity: true) }
        for (ei, isT) in treeEdges.enumerated() where isT {
            let e = dagEdges[ei]
            treeAdj[e.u].append(ei)
            treeAdj[e.v].append(ei)
        }
        let topology = buildTreeTopology(
            root: compNodes[0],
            compCount: compNodes.count,
            nodeCount: diagram.nodes.count,
            dagEdges: dagEdges,
            treeAdj: treeAdj
        )
        guard
            let (leaveNode, leaveEdge) = findLeaveEdge(
                compNodes: compNodes,
                dagEdges: dagEdges,
                incident: incident,
                topology: topology
            )
        else { return false }

        let subLo = topology.tin[leaveNode]
        let subHi = topology.tout[leaveNode]
        let headIsSubtree = (dagEdges[leaveEdge].v == leaveNode)
        let inHeadComp: (Int) -> Bool = { node in
            let inSub = topology.tin[node] >= subLo && topology.tin[node] <= subHi
            return headIsSubtree ? inSub : !inSub
        }

        var enterEdge = -1
        var minSlack = Int32.max
        for (ei, e) in dagEdges.enumerated() where !treeEdges[ei] {
            guard inHeadComp(e.u), !inHeadComp(e.v) else { continue }
            let s = graph.rank[e.v] - graph.rank[e.u] - e.minLen
            if s < minSlack {
                minSlack = s
                enterEdge = ei
            }
        }
        guard enterEdge >= 0 else { return false }

        treeEdges[leaveEdge] = false
        treeEdges[enterEdge] = true
        if minSlack > 0 {
            for u in compNodes where inHeadComp(u) { graph.rank[u] += minSlack }
        }
        return true
    }
}
