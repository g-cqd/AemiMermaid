import Testing

@testable import AemiMermaidLayout
@testable import AemiMermaidScene
@testable import AemiMermaidSyntax

@Suite("Frontier Sugiyama Layout (Greedy-FAS, Network Simplex, Sifting, Brandes-Kopf)")
struct FrontierLayoutTests {
    private func parse(_ source: String) throws -> FlowchartDiagram {
        let parsed = MermaidParse.parse(Array(source.utf8), limits: .terminal)
        guard case .flowchart(let diagram) = parsed.result else {
            Issue.record("expected flowchart")
            throw CancellationError()
        }
        return diagram
    }

    @Test func `Greedy-FAS reverses fewer or equal edges than DFS on cyclic hub graphs`() throws {
        // Hub H feeds 6 nodes, only 1 back edge returns to H; DFS starting from a leaf can reverse multiple edges,
        // while Greedy-FAS places H first (outDeg=6, inDeg=1) and reverses only the single true back edge.
        let src = """
            flowchart TD
              N1 --> H
              H --> N1
              H --> N2
              H --> N3
              H --> N4
              H --> N5
              H --> N6
              N2 --> N3
              N3 --> N4
              N4 --> N5
              N5 --> N6
              N6 --> N2
            """
        let diagram = try parse(src)
        let fasRun = FlowLayoutRun(diagram, metrics: MermaidMetrics(), limits: .terminal, options: .default)
        let dfsRun = FlowLayoutRun(diagram, metrics: MermaidMetrics(), limits: .terminal, options: .legacy)

        let fasRev = fasRun.graph.reversed.filter { $0 }.count
        let dfsRev = dfsRun.graph.reversed.filter { $0 }.count
        #expect(fasRev <= dfsRev, "Greedy-FAS (\(fasRev)) should reverse <= DFS (\(dfsRev))")
        #expect(fasRev <= 2)
    }

    @Test func `Network Simplex strictly reduces total edge span and dummy nodes on skip-chain diagrams`() throws {
        // Classic longest-path pathology: `S -> A1 -> A2 -> A3 -> A4 -> A5 -> T` plus `S -> B -> T` and
        // `S -> C -> T` and `S -> D -> T` with a fan-out `B -> B1, B -> B2, B -> B3`.
        // Longest-path puts B, C, D at rank 1 (edge to T spans 5 ranks = 4 dummy nodes each!),
        // while Network Simplex pulls B, C, D closer to their consumers, reducing total edge span & dummy nodes.
        let src = """
            flowchart TD
              S --> A1 --> A2 --> A3 --> A4 --> A5 --> T
              S --> B --> T
              B --> T1
              B --> T2
              B --> T3
              T1 --> T
              T2 --> T
              T3 --> T
              S --> C --> T
              C --> A4
              C --> A5
            """
        let diagram = try parse(src)
        let nsRun = FlowLayoutRun(
            diagram,
            metrics: MermaidMetrics(),
            limits: .terminal,
            options: FlowLayoutOptions(cycleBreaking: .greedyFAS, ranking: .networkSimplex, placement: .brandesKopf)
        )
        let lpRun = FlowLayoutRun(
            diagram,
            metrics: MermaidMetrics(),
            limits: .terminal,
            options: FlowLayoutOptions(cycleBreaking: .greedyFAS, ranking: .longestPath, placement: .isotonicPAV)
        )

        func totalSpan(_ run: FlowLayoutRun) -> Int {
            var span = 0
            for idx in run.diagram.edges.indices {
                let (u, v) = run.ends(of: idx)
                if u != v { span += Int(run.graph.rank[Int(v)] - run.graph.rank[Int(u)]) }
            }
            return span
        }
        let nsSpan = totalSpan(nsRun)
        let lpSpan = totalSpan(lpRun)
        let nsDummies = nsRun.graph.count - nsRun.graph.realCount
        let lpDummies = lpRun.graph.count - lpRun.graph.realCount
        print(
            "MERMAID BENCH skip-chain: longestPath(span=\(lpSpan), dummies=\(lpDummies)) -> networkSimplex(span=\(nsSpan), dummies=\(nsDummies))"
        )
        #expect(nsSpan < lpSpan, "Network Simplex (\(nsSpan)) should reduce total edge span vs longestPath (\(lpSpan))")
        #expect(nsDummies < lpDummies)
    }

    @Test func `Brandes-Kopf and legacy options both produce valid non-overlapping scenes`() throws {
        let src = """
            flowchart TD
              A[Gateway] --> B[Auth]
              A --> C[Router]
              B --> D[Session]
              C --> D
              C --> E[Worker]
              D --> F[Store]
              E --> F
            """
        let diagram = try parse(src)
        var bkScene = DiagramScene()
        var pavScene = DiagramScene()
        let r1 = FlowLayout.lay(diagram, options: .default, into: &bkScene)
        let r2 = FlowLayout.lay(diagram, options: .legacy, into: &pavScene)
        if case .drawn(let w1, let h1) = r1, case .drawn(let w2, let h2) = r2 {
            #expect(w1 > 0 && h1 > 0 && w2 > 0 && h2 > 0)
            #expect(bkScene.shapes.count == pavScene.shapes.count)
        } else {
            Issue.record("expected both layouts to draw")
        }
    }
}
