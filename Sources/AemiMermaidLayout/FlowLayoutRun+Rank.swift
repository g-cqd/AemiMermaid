internal import AemiMermaidSyntax

extension FlowLayoutRun {
    /// The nodes an edge joins, in the direction it is laid out: turned round if it was reversed to break a cycle.
    func ends(of edge: Int) -> (from: Int32, to: Int32) {
        let value = diagram.edges[edge]
        return graph.reversed[edge] ? (value.to, value.from) : (value.from, value.to)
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
